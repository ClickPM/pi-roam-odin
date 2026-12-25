// Unit tests for the Odin Data Plane v1 (`/x/clickpm.odin/stream`):
// - Client frame parsing and schema validation (`sub`, `unsub`, `call`)
// - Handshake ordering (`hello` guaranteed first even under pipelined client messages)
// - Principal guard (`4403` for non-person connections)
// - Subscription lifecycle, incremental `ops` streaming, `unsub`, and socket `close` zero-leak cleanup
// - Durable `ConversationView` + `LiveState` -> `append_thinking` / `append_text` / `upsert_entry` / `set_run`

import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { forbidden } from "@earendil-works/pi-roam/v1";
import type { ConversationView } from "@earendil-works/pi-roam/v1/web";
import {
	type CallMethod,
	type CallParamsMap,
	type CallResultMap,
	diffInboxSnapshot,
	diffSessionsSnapshot,
	diffTerminalsSnapshot,
	diffTranscriptSnapshot,
	parseClientFrame,
	parseUnifiedDiffHunks,
	type ServerFrame,
	type TopicName,
	type TopicParamsMap,
} from "../protocol.ts";
import {
	buildSessionInfoSnapshot,
	buildTranscriptSnapshot,
	handleOdinStream,
	inferLanguageFromPath,
	type StreamBackend,
	type StreamSocketLike,
	type SubscriptionEmitter,
	truncateUtf8,
} from "../stream.ts";

class FakeStreamSocket implements StreamSocketLike {
	readonly OPEN = 1;
	readyState = 1;
	readonly sent: ServerFrame[] = [];
	closedWith: { readonly code?: number; readonly reason?: string } | undefined;

	#onMessage: ((data: Buffer | ArrayBuffer | Buffer[] | string, isBinary: boolean) => void) | undefined;
	readonly #onClose: Array<() => void> = [];

	send(data: string): void {
		this.sent.push(JSON.parse(data) as ServerFrame);
	}

	close(code?: number, reason?: string): void {
		if (this.readyState !== this.OPEN) return;
		this.readyState = 3;
		this.closedWith = { code, reason };
		for (const fn of this.#onClose.splice(0)) fn();
	}

	on(
		event: "message",
		listener: (data: Buffer | ArrayBuffer | Buffer[] | string, isBinary: boolean) => void,
	): unknown {
		if (event === "message") this.#onMessage = listener;
		return this;
	}

	once(event: "close", listener: () => void): unknown {
		if (event === "close") this.#onClose.push(listener);
		return this;
	}

	receiveText(raw: string): void {
		this.#onMessage?.(Buffer.from(raw, "utf8"), false);
	}

	receiveBinary(bytes: Uint8Array): void {
		this.#onMessage?.(Buffer.from(bytes), true);
	}

	simulateClientDisconnect(): void {
		this.close(1000, "normal");
	}
}

function tick(): Promise<void> {
	return new Promise((resolve) => setTimeout(resolve, 0));
}

describe("parseClientFrame", () => {
	it("rejects malformed JSON and non-object payloads with structured error frames", () => {
		const badJson = parseClientFrame("{not-json");
		assert.equal(badJson.ok, false);
		if (!badJson.ok) assert.equal(badJson.error.code, "invalid_json");

		const arrayJson = parseClientFrame("[1,2,3]");
		assert.equal(arrayJson.ok, false);
		if (!arrayJson.ok) assert.equal(arrayJson.error.code, "invalid_frame");

		const unknownKind = parseClientFrame(JSON.stringify({ kind: "ping", callId: "c9" }));
		assert.equal(unknownKind.ok, false);
		if (!unknownKind.ok) {
			assert.equal(unknownKind.error.code, "invalid_frame");
			assert.equal(unknownKind.error.callId, "c9");
		}
	});

	it("validates all 10 subscription topics (§2.3–§2.4) and rejects unknown topics or invalid params", () => {
		const okSessions = parseClientFrame(
			JSON.stringify({ kind: "sub", subId: "s1", topic: "sessions.list", params: { workspace: "root" } }),
		);
		assert.equal(okSessions.ok, true);

		const okTranscript = parseClientFrame(
			JSON.stringify({ kind: "sub", subId: "s2", topic: "transcript.entries", params: { session: "ses_1" } }),
		);
		assert.equal(okTranscript.ok, true);

		for (const topic of ["inbox.list", "home.overview", "settings.overview", "preferences"] as const) {
			const parsed = parseClientFrame(JSON.stringify({ kind: "sub", subId: `sub_${topic}`, topic }));
			assert.equal(parsed.ok, true);
		}

		for (const topic of ["files.tree", "git.status", "git.diff", "session.info", "terminals.list"] as const) {
			const ok = parseClientFrame(
				JSON.stringify({ kind: "sub", subId: `sub_${topic}`, topic, params: { session: "ses_1" } }),
			);
			assert.equal(ok.ok, true);

			const missingSession = parseClientFrame(JSON.stringify({ kind: "sub", subId: "s_err", topic, params: {} }));
			assert.equal(missingSession.ok, false);
			if (!missingSession.ok) {
				assert.equal(missingSession.error.code, "invalid_params");
				assert.equal(missingSession.error.subId, "s_err");
			}
		}

		for (const scope of ["uncommitted", "branch"] as const) {
			const okStatus = parseClientFrame(
				JSON.stringify({ kind: "sub", subId: "s_gs", topic: "git.status", params: { session: "ses_1", scope } }),
			);
			assert.equal(okStatus.ok, true);
			const okDiff = parseClientFrame(
				JSON.stringify({
					kind: "sub",
					subId: "s_gd",
					topic: "git.diff",
					params: { session: "ses_1", path: "plugin/stream.ts", commit: "abc1234", scope },
				}),
			);
			assert.equal(okDiff.ok, true);
		}

		for (const topic of ["git.status", "git.diff"] as const) {
			const badScope = parseClientFrame(
				JSON.stringify({ kind: "sub", subId: "s_bad_scope", topic, params: { session: "ses_1", scope: "all" } }),
			);
			assert.equal(badScope.ok, false);
			if (!badScope.ok) assert.equal(badScope.error.code, "invalid_params");
		}

		const badGitDiff = parseClientFrame(
			JSON.stringify({
				kind: "sub",
				subId: "s_diff_bad",
				topic: "git.diff",
				params: { session: "ses_1", commit: 42 },
			}),
		);
		assert.equal(badGitDiff.ok, false);
		if (!badGitDiff.ok) assert.equal(badGitDiff.error.code, "invalid_params");

		const badTopic = parseClientFrame(JSON.stringify({ kind: "sub", subId: "s99", topic: "unknown.topic" }));
		assert.equal(badTopic.ok, false);
		if (!badTopic.ok) {
			assert.equal(badTopic.error.code, "unknown_topic");
			assert.equal(badTopic.error.subId, "s99");
		}
	});

	it("validates all 12 RPC call methods (§2.3–§2.4) and parameter constraints", () => {
		const validCalls = [
			{
				kind: "call",
				callId: "c1",
				method: "transcript.send",
				params: { session: "s1", text: "Hi", mode: "steer" },
			},
			{ kind: "call", callId: "c2", method: "transcript.stop", params: { session: "s1" } },
			{ kind: "call", callId: "c3", method: "sessions.create", params: { projectId: "p1", text: "Build it" } },
			{ kind: "call", callId: "c4", method: "sessions.pin", params: { session: "s1", pinned: true } },
			{ kind: "call", callId: "c5", method: "sessions.archive", params: { session: "s1", archived: false } },
			{ kind: "call", callId: "c6", method: "inbox.respond", params: { id: "req_1", decision: "approve" } },
			{ kind: "call", callId: "c7", method: "inbox.undo", params: { id: "req_1" } },
			{ kind: "call", callId: "c8", method: "files.read", params: { session: "s1", path: "README.md" } },
			{ kind: "call", callId: "c9", method: "terminals.create", params: { session: "s1", title: "Build" } },
			{ kind: "call", callId: "c10", method: "terminals.close", params: { session: "s1", terminal: "term_1" } },
			{
				kind: "call",
				callId: "c11",
				method: "settings.toggle_plugin",
				params: { id: "clickpm.odin", enabled: true },
			},
			{ kind: "call", callId: "c12", method: "settings.apply_plugins", params: {} },
			{ kind: "call", callId: "c13", method: "preferences.set_language", params: { language: "zh-Hans" } },
			{ kind: "call", callId: "c14", method: "preferences.set_language", params: { language: "en" } },
			{ kind: "call", callId: "c15", method: "preferences.set_language", params: { language: null } },
		];
		for (const raw of validCalls) {
			const res = parseClientFrame(JSON.stringify(raw));
			assert.equal(res.ok, true, `Expected valid call for ${raw.method}`);
		}

		const invalidCalls = [
			{
				kind: "call",
				callId: "c_blank",
				method: "transcript.send",
				params: { session: "s1", text: "   " },
			},
			{ kind: "call", callId: "c_fr", method: "files.read", params: { session: "s1" } },
			{ kind: "call", callId: "c_tc", method: "terminals.close", params: { session: "s1" } },
			{ kind: "call", callId: "c_iu", method: "inbox.undo", params: {} },
			{ kind: "call", callId: "c_tp", method: "settings.toggle_plugin", params: { id: "p", enabled: "yes" } },
			{ kind: "call", callId: "c_lang_de", method: "preferences.set_language", params: { language: "de" } },
			{ kind: "call", callId: "c_lang_empty", method: "preferences.set_language", params: { language: "" } },
			{ kind: "call", callId: "c_lang_missing", method: "preferences.set_language", params: {} },
			{ kind: "call", callId: "c_lang_num", method: "preferences.set_language", params: { language: 42 } },
		];
		for (const raw of invalidCalls) {
			const res = parseClientFrame(JSON.stringify(raw));
			assert.equal(res.ok, false, `Expected invalid params for ${raw.method}`);
			if (!res.ok) {
				assert.equal(res.error.code, "invalid_params");
				assert.equal(res.error.callId, raw.callId);
			}
		}

		const badMethod = parseClientFrame(JSON.stringify({ kind: "call", callId: "c_bad", method: "sessions.drop" }));
		assert.equal(badMethod.ok, false);
		if (!badMethod.ok) {
			assert.equal(badMethod.error.code, "unknown_method");
			assert.equal(badMethod.error.callId, "c_bad");
		}
	});

	it("R3: validates models.list and the four S3 call methods with boundary values", () => {
		assert.equal(
			parseClientFrame(
				JSON.stringify({ kind: "sub", subId: "sm1", topic: "models.list", params: { session: "s1" } }),
			).ok,
			true,
		);
		const badModelsSub = parseClientFrame(
			JSON.stringify({ kind: "sub", subId: "sm_bad", topic: "models.list", params: {} }),
		);
		assert.equal(badModelsSub.ok, false);
		if (!badModelsSub.ok) {
			assert.equal(badModelsSub.error.code, "invalid_params");
			assert.equal(badModelsSub.error.subId, "sm_bad");
		}

		// T4: transcript.withdraw requires item >= 1 (matching upstream Withdraw int({ min: 1 })).
		const withdrawOne = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "cw1",
				method: "transcript.withdraw",
				params: { session: "s1", item: 1 },
			}),
		);
		assert.equal(withdrawOne.ok, true);
		if (withdrawOne.ok && withdrawOne.frame.kind === "call") {
			assert.deepEqual(withdrawOne.frame.params, { session: "s1", item: 1 });
		}
		for (const badItem of [0, -1, 1.5, Number.NaN, "1", null]) {
			const res = parseClientFrame(
				JSON.stringify({
					kind: "call",
					callId: "cw_bad",
					method: "transcript.withdraw",
					params: { session: "s1", item: badItem },
				}),
			);
			assert.equal(res.ok, false, `Expected invalid_params for withdraw item=${String(badItem)}`);
			if (!res.ok) assert.equal(res.error.code, "invalid_params");
		}

		// session.set_model: accepts all 7 thinking levels, rejects unknown thinking or missing fields.
		for (const thinking of ["off", "minimal", "low", "medium", "high", "xhigh", "max"]) {
			const ok = parseClientFrame(
				JSON.stringify({
					kind: "call",
					callId: `cm_${thinking}`,
					method: "session.set_model",
					params: { session: "s1", provider: "prov_1", model: "m1", thinking },
				}),
			);
			assert.equal(ok.ok, true, `Expected valid thinking=${thinking}`);
		}
		for (const badParams of [
			{ session: "s1", provider: "prov_1", model: "m1", thinking: "ultra" },
			{ session: "s1", provider: "prov_1", model: "m1", thinking: "" },
			{ session: "s1", provider: "", model: "m1", thinking: "low" },
			{ session: "s1", provider: "prov_1", model: "", thinking: "low" },
			{ provider: "prov_1", model: "m1", thinking: "low" },
		]) {
			const res = parseClientFrame(
				JSON.stringify({ kind: "call", callId: "cm_bad", method: "session.set_model", params: badParams }),
			);
			assert.equal(res.ok, false);
			if (!res.ok) assert.equal(res.error.code, "invalid_params");
		}

		// session.compact: whitespace-only instructions normalize to omitted; non-string fails.
		const compactBlank = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "cc_blank",
				method: "session.compact",
				params: { session: "s1", instructions: "   \t\n  " },
			}),
		);
		assert.equal(compactBlank.ok, true);
		if (compactBlank.ok && compactBlank.frame.kind === "call") {
			assert.deepEqual(compactBlank.frame.params, { session: "s1" });
			assert.equal("instructions" in compactBlank.frame.params, false);
		}
		const compactText = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "cc_ok",
				method: "session.compact",
				params: { session: "s1", instructions: "Keep decisions" },
			}),
		);
		assert.equal(compactText.ok, true);
		if (compactText.ok && compactText.frame.kind === "call") {
			assert.deepEqual(compactText.frame.params, { session: "s1", instructions: "Keep decisions" });
		}
		const compactBad = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "cc_bad",
				method: "session.compact",
				params: { session: "s1", instructions: 42 },
			}),
		);
		assert.equal(compactBad.ok, false);

		// sessions.rename: 200-char title passes (and trims whitespace), 201-char and blank fail.
		const rename200 = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "cr_200",
				method: "sessions.rename",
				params: { session: "s1", title: `  ${"a".repeat(200)}  ` },
			}),
		);
		assert.equal(rename200.ok, true);
		if (rename200.ok && rename200.frame.kind === "call") {
			assert.deepEqual(rename200.frame.params, { session: "s1", title: "a".repeat(200) });
		}
		for (const badTitle of ["a".repeat(201), "   ", "", 123]) {
			const res = parseClientFrame(
				JSON.stringify({
					kind: "call",
					callId: "cr_bad",
					method: "sessions.rename",
					params: { session: "s1", title: badTitle },
				}),
			);
			assert.equal(res.ok, false, `Expected invalid_params for rename title length=${String(badTitle).length}`);
			if (!res.ok) assert.equal(res.error.code, "invalid_params");
		}
	});
});

describe("handleOdinStream", () => {
	it("closes immediately with 4403 forbidden when principal is not a person", async () => {
		const backend: StreamBackend = {
			hello: async () => ({ piName: "My Pi", rootWorkspace: "ws_root" }),
			subscribe: async () => () => {},
			call: async () => ({ ok: true }) as never,
		};

		for (const kind of [undefined, "agent", "server"]) {
			const socket = new FakeStreamSocket();
			await handleOdinStream(socket, kind, backend);
			assert.deepEqual(socket.closedWith, { code: 4403, reason: "forbidden" });
			assert.equal(socket.sent.length, 0);
		}
	});

	it("guarantees hello is frame #1 even when client pipelines sub/call before hello resolves", async () => {
		let releaseHello!: () => void;
		const helloGate = new Promise<void>((resolve) => {
			releaseHello = resolve;
		});

		const activeCleanups = new Map<string, number>();
		const emitters = new Map<string, SubscriptionEmitter<TopicName>>();
		const callsReceived: Array<{ method: CallMethod; params: unknown }> = [];

		const backend: StreamBackend = {
			hello: async () => {
				await helloGate;
				return { piName: "Click Pi", rootWorkspace: "ws_pi_01" };
			},
			subscribe: async <T extends TopicName>(
				subId: string,
				topic: T,
				_params: TopicParamsMap[T],
				emitter: SubscriptionEmitter<T>,
			) => {
				activeCleanups.set(subId, 0);
				emitters.set(subId, emitter as unknown as SubscriptionEmitter<TopicName>);
				if (topic === "sessions.list") {
					(emitter as SubscriptionEmitter<"sessions.list">).emitSnap({ projects: [], rows: [] });
				}
				return () => {
					activeCleanups.set(subId, (activeCleanups.get(subId) ?? 0) + 1);
				};
			},
			call: async <M extends CallMethod>(method: M, params: CallParamsMap[M]): Promise<CallResultMap[M]> => {
				callsReceived.push({ method, params });
				if (method === "transcript.stop") {
					throw forbidden("Cannot stop session.");
				}
				if (method === "sessions.create") {
					return { id: "ses_new", route: "/w/ws_pi_01/ses_new?app=pi.coding.app" } as CallResultMap[M];
				}
				return { ok: true } as CallResultMap[M];
			},
		};

		const socket = new FakeStreamSocket();
		const sessionPromise = handleOdinStream(socket, "person", backend);

		// Pipeline messages BEFORE `hello` resolves!
		socket.receiveText(JSON.stringify({ kind: "sub", subId: "s1", topic: "sessions.list" }));
		socket.receiveText(
			JSON.stringify({ kind: "call", callId: "c1", method: "sessions.create", params: { title: "Demo" } }),
		);
		assert.equal(socket.sent.length, 0);

		releaseHello();
		await sessionPromise;
		await tick();

		assert.equal(socket.sent[0]?.kind, "hello");
		assert.deepEqual(socket.sent[0], {
			kind: "hello",
			v: 1,
			p4: "1.11.x",
			piName: "Click Pi",
			rootWorkspace: "ws_pi_01",
		});
		assert.deepEqual(socket.sent[1], {
			kind: "snap",
			subId: "s1",
			topic: "sessions.list",
			data: { projects: [], rows: [] },
		});
		assert.deepEqual(socket.sent[2], {
			kind: "result",
			callId: "c1",
			data: { id: "ses_new", route: "/w/ws_pi_01/ses_new?app=pi.coding.app" },
		});

		// Push live ops while subscribed.
		emitters.get("s1")?.emitOps([
			{
				op: "upsert_session",
				row: { id: "ses_new", title: "Demo", run: "idle", updatedAt: 100 },
			},
		]);
		assert.equal(socket.sent.at(-1)?.kind, "ops");

		// Unsubscribing cleans up the watcher and suppresses any late ops.
		socket.receiveText(JSON.stringify({ kind: "unsub", subId: "s1" }));
		assert.equal(activeCleanups.get("s1"), 1);
		const countAfterUnsub = socket.sent.length;
		emitters.get("s1")?.emitOps([{ op: "remove_session", id: "ses_new" }]);
		assert.equal(socket.sent.length, countAfterUnsub);

		// ChordError `forbidden` maps to structured `error` frame with `code: "forbidden"`.
		socket.receiveText(
			JSON.stringify({ kind: "call", callId: "c2", method: "transcript.stop", params: { session: "ses_new" } }),
		);
		await tick();
		assert.deepEqual(socket.sent.at(-1), {
			kind: "error",
			callId: "c2",
			code: "forbidden",
			message: "Cannot stop session.",
		});

		// Subscribe two more topics and verify socket close disposes all remaining subscriptions (zero leaks!).
		socket.receiveText(JSON.stringify({ kind: "sub", subId: "s2", topic: "inbox.list" }));
		socket.receiveText(JSON.stringify({ kind: "sub", subId: "s3", topic: "settings.overview" }));
		await tick();
		assert.equal(activeCleanups.get("s2"), 0);
		assert.equal(activeCleanups.get("s3"), 0);

		socket.simulateClientDisconnect();
		assert.equal(activeCleanups.get("s2"), 1);
		assert.equal(activeCleanups.get("s3"), 1);
	});
});

describe("Incremental snapshot & transcript streaming diffs", () => {
	it("streams Durable ConversationView + LiveState as append_thinking, append_text, upsert_entry, and set_run ops", () => {
		const makeView = (entries: unknown[], live: Record<string, unknown>): ConversationView =>
			({
				conversation: { id: 1 },
				entries,
				docs: { "pi.live": live },
			}) as unknown as ConversationView;

		// 1. Initial idle snapshot with one user prompt.
		const snap0 = buildTranscriptSnapshot(
			"ses_1",
			"1",
			makeView(
				[
					{
						id: 1,
						conversationId: 1,
						kind: "pi.user",
						model: [{ role: "user", content: "Explain Odin bridge", timestamp: 1000 }],
					},
				],
				{},
			),
		);
		assert.equal(snap0.run, "idle");
		assert.equal(snap0.entries.length, 1);
		assert.equal(snap0.entries[0]?.role, "user");
		assert.equal(snap0.entries[0]?.text, "Explain Odin bridge");

		// 2. Run starts (`busy`), streaming assistant begins thinking.
		const snap1 = buildTranscriptSnapshot(
			"ses_1",
			"1",
			makeView(
				[
					{
						id: 1,
						conversationId: 1,
						kind: "pi.user",
						model: [{ role: "user", content: "Explain Odin bridge", timestamp: 1000 }],
					},
				],
				{
					run: { taskId: 10, inputs: [1], turns: 0 },
					generation: {
						attempt: 1,
						message: {
							role: "assistant",
							timestamp: 2000,
							content: [{ type: "thinking", thinking: "Checking " }],
						},
					},
				},
			),
		);
		const ops1 = diffTranscriptSnapshot(snap0, snap1);
		assert.deepEqual(ops1, [
			{ op: "set_run", run: "busy" },
			{
				op: "upsert_entry",
				entry: {
					id: "msg_2000",
					role: "assistant",
					text: "",
					thinking: "Checking ",
					createdAt: 2000,
				},
			},
		]);

		// 3. Thinking grows and first answer tokens stream -> `append_thinking` + `append_text`!
		const snap2 = buildTranscriptSnapshot(
			"ses_1",
			"1",
			makeView(
				[
					{
						id: 1,
						conversationId: 1,
						kind: "pi.user",
						model: [{ role: "user", content: "Explain Odin bridge", timestamp: 1000 }],
					},
				],
				{
					run: { taskId: 10, inputs: [1], turns: 0 },
					generation: {
						attempt: 1,
						message: {
							role: "assistant",
							timestamp: 2000,
							content: [
								{ type: "thinking", thinking: "Checking protocol." },
								{ type: "text", text: "Hello" },
							],
						},
					},
				},
			),
		);
		const ops2 = diffTranscriptSnapshot(snap1, snap2);
		assert.deepEqual(ops2, [
			{ op: "append_thinking", entryId: "msg_2000", delta: "protocol." },
			{ op: "append_text", entryId: "msg_2000", delta: "Hello" },
		]);

		// 4. Generation commits as `pi.assistant` with final suffix ", Odin!" and run settles idle -> seamless delta!
		const snap3 = buildTranscriptSnapshot(
			"ses_1",
			"1",
			makeView(
				[
					{
						id: 1,
						conversationId: 1,
						kind: "pi.user",
						model: [{ role: "user", content: "Explain Odin bridge", timestamp: 1000 }],
					},
					{
						id: 2,
						conversationId: 1,
						kind: "pi.assistant",
						model: [
							{
								role: "assistant",
								timestamp: 2000,
								content: [
									{ type: "thinking", thinking: "Checking protocol." },
									{ type: "text", text: "Hello, Odin!" },
								],
							},
						],
					},
				],
				{},
			),
		);
		const ops3 = diffTranscriptSnapshot(snap2, snap3);
		assert.deepEqual(ops3, [
			{ op: "set_run", run: "idle" },
			{ op: "append_text", entryId: "msg_2000", delta: ", Odin!" },
		]);
	});

	it("R3: diffs set_queue additions/removals/no-op/delivery order and runError set/clear transitions", () => {
		const base = {
			session: "ses_1",
			conversation: "1",
			run: "busy" as const,
			entries: [{ id: "e1", role: "user" as const, text: "Start", author: "Ann", createdAt: 1000 }],
		};

		// 1. Add queued item -> emits set_queue.
		const withOne = {
			...base,
			queue: [{ item: 1, mode: "follow-up" as const, text: "Next", author: "Ann", mine: true }],
		};
		assert.deepEqual(diffTranscriptSnapshot(base, withOne), [
			{ op: "set_queue", queue: [{ item: 1, mode: "follow-up", text: "Next", author: "Ann", mine: true }] },
		]);

		// 2. Identical queue -> emits nothing.
		assert.deepEqual(diffTranscriptSnapshot(withOne, { ...withOne, queue: [{ ...withOne.queue[0]! }] }), []);

		// 3. Remove queued item -> emits empty set_queue.
		assert.deepEqual(diffTranscriptSnapshot(withOne, base), [{ op: "set_queue", queue: [] }]);

		// 4. Delivered in same frame -> upsert_entry strictly BEFORE set_queue.
		const delivered = {
			...base,
			entries: [...base.entries, { id: "e2", role: "user" as const, text: "Next", author: "Ann", createdAt: 2000 }],
			queue: [],
		};
		const deliveredOps = diffTranscriptSnapshot(withOne, delivered);
		assert.deepEqual(
			deliveredOps.map((op) => op.op),
			["upsert_entry", "set_queue"],
		);

		// 5. Run fails with runError -> set_run carries runError; unchanged emits nothing; recovery omits runError.
		const failed = {
			...base,
			run: "failed" as const,
			runError: { reason: "no_model", detail: "No model is configured" },
		};
		assert.deepEqual(diffTranscriptSnapshot(base, failed), [
			{ op: "set_run", run: "failed", runError: { reason: "no_model", detail: "No model is configured" } },
		]);
		assert.deepEqual(
			diffTranscriptSnapshot(failed, {
				...failed,
				runError: { reason: "no_model", detail: "No model is configured" },
			}),
			[],
		);

		const recovered = { ...base, run: "busy" as const };
		const recoveryOps = diffTranscriptSnapshot(failed, recovered);
		assert.deepEqual(recoveryOps, [{ op: "set_run", run: "busy" }]);
		assert.equal("runError" in recoveryOps[0]!, false);
	});

	it("computes incremental diffs for sessions.list, inbox.list, and terminals.list", () => {
		const sessionOps = diffSessionsSnapshot(
			{
				projects: [
					{ id: "p1", name: "Old" },
					{ id: "p2", name: "Gone" },
				],
				rows: [{ id: "s1", title: "First", run: "idle", updatedAt: 1 }],
			},
			{
				projects: [{ id: "p1", name: "Renamed" }],
				rows: [{ id: "s1", title: "First", run: "busy", pinned: true, updatedAt: 2 }],
			},
		);
		assert.deepEqual(sessionOps, [
			{ op: "remove_project", id: "p2" },
			{ op: "upsert_project", project: { id: "p1", name: "Renamed" } },
			{
				op: "upsert_session",
				row: { id: "s1", title: "First", run: "busy", pinned: true, updatedAt: 2 },
			},
		]);

		const inboxOps = diffInboxSnapshot(
			{
				waiting: [{ id: "r1", sessionId: "s1", sessionTitle: "S1", kind: "q", title: "Approve?", createdAt: 10 }],
				unreadCount: 1,
				history: [],
			},
			{
				waiting: [],
				unreadCount: 0,
				history: [
					{
						id: "r1",
						sessionId: "s1",
						sessionTitle: "S1",
						kind: "q",
						title: "Approve?",
						decision: "approved",
						resolvedAt: 25,
					},
				],
			},
		);
		assert.deepEqual(inboxOps, [
			{ op: "remove_inbox", id: "r1", unreadCount: 0 },
			{
				op: "upsert_history",
				item: {
					id: "r1",
					sessionId: "s1",
					sessionTitle: "S1",
					kind: "q",
					title: "Approve?",
					decision: "approved",
					resolvedAt: 25,
				},
			},
		]);

		const termOps = diffTerminalsSnapshot(
			{ session: "s1", rows: [{ id: "t1", title: "zsh", running: true }] },
			{ session: "s1", rows: [{ id: "t1", title: "zsh", running: false }] },
		);
		assert.deepEqual(termOps, [{ op: "upsert_terminal", row: { id: "t1", title: "zsh", running: false } }]);
	});

	it("parses unified diffs into structured GitDiffHunk rows with line numbers and bounds", () => {
		const samplePatch = [
			"diff --git a/src/app.ts b/src/app.ts",
			"index 1111111..2222222 100644",
			"--- a/src/app.ts",
			"+++ b/src/app.ts",
			"@@ -10,3 +10,4 @@ export function run()",
			" const a = 1;",
			"-const b = 2;",
			"+const b = 3;",
			"+const c = 4;",
			"\\ No newline at end of file",
		].join("\n");

		const hunks = parseUnifiedDiffHunks(samplePatch);
		assert.deepEqual(hunks, [
			{
				header: "@@ -10,3 +10,4 @@ export function run()",
				lines: [
					{ kind: "ctx", oldLine: 10, newLine: 10, text: "const a = 1;" },
					{ kind: "del", oldLine: 11, text: "const b = 2;" },
					{ kind: "add", newLine: 11, text: "const b = 3;" },
					{ kind: "add", newLine: 12, text: "const c = 4;" },
				],
			},
		]);

		const capped = parseUnifiedDiffHunks(samplePatch, 2);
		assert.equal(capped[0]?.lines.length, 2);
	});

	it("builds SessionInfoSnap from Durable ConversationView, usage, system prompt, and live tasks", () => {
		const view = {
			conversation: { id: 1 },
			entries: [
				{
					id: 1,
					conversationId: 1,
					kind: "pi.system",
					model: [
						{
							role: "system",
							content: "You are Pi.",
							sections: { rules: "Never fork vendor/pi." },
							timestamp: 100,
						},
					],
				},
				{
					id: 2,
					conversationId: 1,
					kind: "pi.user",
					model: [{ role: "user", content: "Check status", timestamp: 200 }],
				},
				{
					id: 3,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							model: "claude-sonnet-4-6",
							durationMs: 420.4,
							stopReason: "stop",
							usage: {
								input: 1700,
								output: 300,
								cacheRead: 0,
								cacheWrite: 0,
								totalTokens: 2000,
								cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
							},
							content: [{ type: "text", text: "Done." }],
							timestamp: 300,
						},
					],
				},
				{
					id: 4,
					conversationId: 1,
					kind: "pi.tool-result",
					model: [
						{
							role: "toolResult",
							toolName: "bash",
							durationMs: 85,
							isError: false,
							content: [{ type: "text", text: "ok" }],
							timestamp: 350,
						},
					],
				},
			],
			docs: {
				"pi.usage": {
					models: {
						"anthropic/claude-sonnet-4-6": {
							input: 1200,
							output: 300,
							cacheRead: 500,
							cacheWrite: 0,
							totalTokens: 2000,
							cost: { input: 0.003, output: 0.004, cacheRead: 0.0005, cacheWrite: 0, total: 0.0075 },
						},
					},
					tools: {},
				},
				"pi.live": {
					run: { taskId: 7, inputs: [2], turns: 1 },
					tools: [{ callId: "tc_1", name: "bash", status: "running" }],
				},
			},
		} as unknown as ConversationView;

		const snap = buildSessionInfoSnapshot({
			session: "ses_1",
			model: { provider: "prov_1" as never, model: "claude-sonnet-4-6" as never, thinking: "high" },
			location: { machine: "mach_1" as never, folder: "/repo" as never },
			branch: "feat/p3-plugin-full",
			tokensLimit: 200_000,
			billing: "subscription",
			view,
		});

		assert.deepEqual(snap.overview, {
			model: "claude-sonnet-4-6",
			thinking: "high",
			tokensUsed: 2000,
			tokensLimit: 200_000,
			// The measured answer (2000) and the tool result after it ("ok": 1).
			contextTokens: 2001,
			billing: "subscription",
			costUsd: 0.0075,
			workingDir: "/repo",
			branch: "feat/p3-plugin-full",
		});
		assert.equal(snap.prompt, "You are Pi.\n\n[rules]\nNever fork vendor/pi.");
		assert.equal(snap.trace.length, 3);
		assert.deepEqual(snap.trace[1], {
			id: "entry_3",
			step: "assistant:claude-sonnet-4-6",
			ms: 420,
			status: "stop",
		});
		assert.equal(snap.tasks.length, 2);
		assert.equal(snap.tasks[0]?.status, "running");
	});

	it("truncates UTF-8 text on safe codepoint boundaries and infers file languages", () => {
		assert.equal(inferLanguageFromPath("/repo/odin/engine.odin"), "odin");
		assert.equal(inferLanguageFromPath("plugin/web.tsx"), "tsx");
		assert.equal(inferLanguageFromPath("Dockerfile"), "dockerfile");
		assert.equal(inferLanguageFromPath("README"), undefined);

		// 4-byte emoji surrogate pair must never be split mid-pair.
		const emojis = "😀😀😀";
		const cut = truncateUtf8(emojis, 6);
		assert.equal(cut, "😀");
		assert.equal(Buffer.byteLength(cut, "utf8"), 4);
	});

	it("B1: diffInboxSnapshot detects changes in history why, asker, by, answer, and anchor", () => {
		const base = {
			waiting: [],
			unreadCount: 0,
			history: [
				{
					id: "h1",
					sessionId: "ses_1",
					sessionTitle: "S1",
					kind: "pi.things.question",
					title: "Q1",
					decision: "approved" as const,
					outcome: "resolved" as const,
					why: "reason 1",
					asker: "Agent",
					by: "Ann",
					answer: "yes",
					anchor: { session: "ses_1", conversation: "1", entryId: "tool_1" },
					resolvedAt: 1000,
				},
			],
		};
		assert.deepEqual(diffInboxSnapshot(base, base), []);
		const changedFields = [
			{ why: "reason 2" },
			{ asker: "Subagent" },
			{ by: "Vic" },
			{ answer: "no" },
			{ anchor: { session: "ses_1", conversation: "1", entryId: "tool_2" } },
			{ anchor: undefined },
		] as const;
		for (const patch of changedFields) {
			const next = {
				...base,
				history: [{ ...base.history[0]!, ...patch }],
			};
			const ops = diffInboxSnapshot(base, next);
			assert.equal(ops.length, 1);
			assert.equal(ops[0]?.op, "upsert_history");
		}
	});
});
