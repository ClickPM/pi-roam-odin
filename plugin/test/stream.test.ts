// Unit tests for the Odin Data Plane v1 (`/x/clickpm.odin/stream`):
// - Client frame parsing and schema validation (`sub`, `unsub`, `call`)
// - Handshake ordering (`hello` guaranteed first even under pipelined client messages)
// - Principal guard (`4403` for non-person connections)
// - Subscription lifecycle, incremental `ops` streaming, `unsub`, and socket `close` zero-leak cleanup
// - Durable `ConversationView` + `LiveState` -> `append_thinking` / `append_text` / `upsert_entry` / `set_run`

import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
	type Contract,
	type Ctx,
	epochOf,
	forbidden,
	NO_TIME,
	type PiRoamPrincipal,
	type Reference,
	SessionElevations,
	ThingsList,
	Workspace,
} from "@earendil-works/pi-roam/v1";
import { Files } from "@earendil-works/pi-roam/v1/files";
import { INPUT_ENTRY } from "@earendil-works/pi-roam/v1/harness";
import { type ModelProvider, type ProviderId, SessionModels } from "@earendil-works/pi-roam/v1/providers";
import type { InterfaceHolder, Things } from "@earendil-works/pi-roam/v1/server";
import {
	AgentConversation,
	AgentKind,
	ConversationChoice,
	type SubagentRow,
} from "@earendil-works/pi-roam/v1/sessions";
import type { ConversationView } from "@earendil-works/pi-roam/v1/web";
import { cacheHitRateOf, contextTokensOf, transcriptUsageOf, usageLedgerCostUsd } from "../context-tokens.ts";
import {
	type CallMethod,
	type CallParamsMap,
	type CallResultMap,
	diffInboxSnapshot,
	diffSessionsSnapshot,
	diffTerminalsSnapshot,
	diffTranscriptSnapshot,
	type ModelsListOp,
	type ModelsListSnap,
	parseClientFrame,
	parseUnifiedDiffHunks,
	type ServerFrame,
	type SessionDockOp,
	type SessionDockSnap,
	type TopicName,
	type TopicParamsMap,
	type TranscriptEntriesSnap,
	type TranscriptOp,
	validateAndSplitTranscriptMentions,
} from "../protocol.ts";
import {
	buildSessionInfoSnapshot,
	buildTranscriptSnapshot,
	createChordStreamBackend,
	handleOdinStream,
	inferLanguageFromPath,
	type StreamBackend,
	type StreamSocketLike,
	SUBAGENTS_SETTLE_MS,
	type SubscriptionEmitter,
	selectGitStatusRange,
	summarizeSubagents,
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
			{ op: "set_usage", usage: { contextTokens: 15, costUsd: 0 } },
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

	it("S6-B B7: computes usage fields accurately, omits unavailable ones, and emits no set_usage during streaming", async () => {
		// 1. Null view omits usage completely.
		const nullSnap = buildTranscriptSnapshot("ses_1", "1", null);
		assert.equal(nullSnap.usage, undefined);

		// 2. Empty committed view -> contextTokens: 0, cacheHitRate omitted, costUsd: 0.
		const emptyView = { conversation: { id: 1 }, entries: [], docs: {} } as unknown as ConversationView;
		assert.deepEqual(transcriptUsageOf(emptyView), { contextTokens: 0, costUsd: 0 });

		// 3. Partial window (`before` defined, no measured assistant & no head marker) -> contextTokens omitted.
		const partialView = {
			conversation: { id: 1 },
			before: 5,
			entries: [
				{ id: 5, conversationId: 1, kind: "pi.user", model: [{ role: "user", content: "Later", timestamp: 100 }] },
			],
			docs: {},
		} as unknown as ConversationView;
		assert.deepEqual(transcriptUsageOf(partialView), { costUsd: 0 });

		// 4. Zero cacheRead with positive prompt -> cacheHitRate === 0 (included, not omitted).
		//    costUsd only from docs["pi.usage"] (never estimated from view.entries).
		const zeroCacheView = {
			conversation: { id: 1 },
			entries: [
				{
					id: 1,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							stopReason: "stop",
							usage: {
								input: 500,
								output: 100,
								cacheRead: 0,
								cacheWrite: 0,
								totalTokens: 600,
								cost: { input: 0.01, output: 0.01, cacheRead: 0, cacheWrite: 0, total: 0.02 },
							},
							content: [{ type: "text", text: "Hi" }],
							timestamp: 200,
						},
					],
				},
			],
			docs: {},
		} as unknown as ConversationView;
		assert.deepEqual(transcriptUsageOf(zeroCacheView), { contextTokens: 600, cacheHitRate: 0, costUsd: 0 });

		// 5. cacheHitRate crosses head markers; costUsd sums both models & tools buckets.
		const compactedView = {
			conversation: { id: 1 },
			entries: [
				{
					id: 1,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							stopReason: "stop",
							usage: {
								input: 20,
								output: 50,
								cacheRead: 970,
								cacheWrite: 10,
								totalTokens: 1050,
								cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
							},
							content: [{ type: "text", text: "Before compact" }],
							timestamp: 200,
						},
					],
				},
				{
					id: 2,
					conversationId: 1,
					kind: "pi.compaction",
					head: 2,
					model: [{ role: "user", content: "Summary", timestamp: 300 }],
				},
			],
			docs: {
				"pi.usage": {
					models: {
						"anthropic/sonnet": {
							input: 100,
							output: 50,
							cacheRead: 900,
							cacheWrite: 0,
							totalTokens: 1050,
							cost: { input: 0.1, output: 0.2, cacheRead: 0.05, cacheWrite: 0, total: 0.35 },
						},
					},
					tools: {
						web_search: {
							input: 0,
							output: 0,
							cacheRead: 0,
							cacheWrite: 0,
							totalTokens: 0,
							cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0.07 },
						},
					},
				},
			},
		} as unknown as ConversationView;
		assert.equal(cacheHitRateOf(compactedView), 0.97);
		assert.ok(Math.abs(usageLedgerCostUsd(compactedView.docs?.["pi.usage"] as never) - 0.42) < 1e-9);
		assert.equal(contextTokensOf(compactedView), 2); // ceil("Summary".length / 3.5)

		// 6. Live subscription: streaming tokens (`pi.live`) emit append_text without emitting set_usage;
		//    committed assistant entry + updated ledger emits set_usage once.
		type Listener = (call: { readonly kind: "value"; readonly value: unknown }) => Promise<void>;
		let listener: Listener | undefined;
		let viewValue: ConversationView = {
			conversation: { id: 1 },
			entries: [
				{ id: 1, conversationId: 1, kind: "pi.user", model: [{ role: "user", content: "Go", timestamp: 100 }] },
			],
			docs: { "pi.live": { run: { taskId: 1, inputs: [1], turns: 1 } } },
		} as unknown as ConversationView;

		let openRefs = 0;
		const track = <T extends Record<string, unknown>>(obj: T, ticks: readonly string[] = []) => {
			openRefs++;
			let released = false;
			return {
				...obj,
				granted: new Set(ticks),
				release() {
					if (!released) {
						released = true;
						openRefs--;
					}
				},
			};
		};
		const mockCtx = {
			principal: { kind: "person", person: "p_ann", name: "Ann", signIn: "si_1", owner: true },
			get: async (Type: Contract) => {
				if (Type.name === Workspace.name) {
					return track(
						{
							activity: {
								async watch() {
									return { value: { summary: { main: "1" } }, start() {}, async stop() {} };
								},
							},
						},
						["present"],
					);
				}
				if (Type.name === AgentConversation.name) {
					return track(
						{
							view: {
								async watch() {
									return {
										value: viewValue,
										start(fn: Listener) {
											listener = fn;
										},
										async stop() {
											listener = undefined;
										},
									};
								},
							},
						},
						["read"],
					);
				}
				throw forbidden(`unexpected ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Demo",
		});

		let snap: TranscriptEntriesSnap | undefined;
		const receivedOps: TranscriptOp[] = [];
		const abort = new AbortController();
		const unsub = await backend.subscribe(
			"s_u",
			"transcript.entries",
			{ session: "ses_1", conversation: "1" },
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: (ops) => {
					receivedOps.push(...(ops as readonly TranscriptOp[]));
				},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);

		assert.deepEqual(snap?.usage, { contextTokens: 1, costUsd: 0 });

		// Stream two token chunks while committed entries & ledger are unchanged.
		for (const chunk of ["Hel", "Hello!"]) {
			viewValue = {
				...viewValue,
				docs: {
					"pi.live": {
						run: { taskId: 1, inputs: [1], turns: 1 },
						generation: {
							attempt: 1,
							message: { role: "assistant", content: [{ type: "text", text: chunk }], timestamp: 500 },
						},
					},
				},
			} as unknown as ConversationView;
			await listener?.({ kind: "value", value: viewValue });
		}
		assert.equal(
			receivedOps.some((op) => op.op === "set_usage"),
			false,
			"streaming deltas must never emit set_usage",
		);
		assert.equal(
			receivedOps.some((op) => op.op === "append_text"),
			true,
		);

		// Commit assistant response + usage ledger -> emits set_usage once.
		viewValue = {
			conversation: { id: 1 },
			entries: [
				...viewValue.entries,
				{
					id: 2,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							stopReason: "stop",
							usage: {
								input: 100,
								output: 20,
								cacheRead: 300,
								cacheWrite: 0,
								totalTokens: 420,
								cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
							},
							content: [{ type: "text", text: "Hello!" }],
							timestamp: 500,
						},
					],
				},
			],
			docs: {
				"pi.live": {},
				"pi.usage": {
					models: {
						"test/m": {
							input: 100,
							output: 20,
							cacheRead: 300,
							cacheWrite: 0,
							totalTokens: 420,
							cost: { input: 0.01, output: 0.01, cacheRead: 0.005, cacheWrite: 0, total: 0.025 },
						},
					},
					tools: {},
				},
			},
		} as unknown as ConversationView;
		await listener?.({ kind: "value", value: viewValue });

		const usageOps = receivedOps.filter(
			(op): op is Extract<TranscriptOp, { op: "set_usage" }> => op.op === "set_usage",
		);
		assert.equal(usageOps.length, 1);
		assert.deepEqual(usageOps[0]!.usage, { contextTokens: 420, cacheHitRate: 0.75, costUsd: 0.025 });

		unsub();
		assert.equal(openRefs, 0, "transcript.entries must release all refs");
	});

	it("S6-B B7: models.list delivers current.billing asynchronously without delaying initial snap and caches per provider", async () => {
		let openRefs = 0;
		const track = <T extends Record<string, unknown>>(obj: T, ticks: readonly string[] = []) => {
			openRefs++;
			let released = false;
			return {
				...obj,
				granted: new Set(ticks),
				release() {
					if (!released) {
						released = true;
						openRefs--;
					}
				},
			};
		};

		type ChoiceListener = (call: {
			readonly kind: "value";
			readonly value: { provider: ProviderId; model: string; thinking: string } | null;
		}) => Promise<void>;
		let choiceListener: ChoiceListener | undefined;
		let billingReads = 0;
		let resolveFirstBilling: (() => void) | undefined;
		const providerMethods: Record<string, "oauth" | "api_key" | "forbidden"> = {
			prov_1: "oauth",
			prov_2: "api_key",
			prov_3: "forbidden",
		};

		const mockCtx = {
			principal: { kind: "person", person: "p_ann", name: "Ann", signIn: "si_1", owner: true },
			get: async (Type: Contract) => {
				if (Type.name === SessionModels.name) {
					return track(
						{
							complete: {
								async watch() {
									return { value: true, start() {}, async stop() {} };
								},
							},
							listed: {
								async watch() {
									return { value: [], start() {}, async stop() {} };
								},
							},
							async list() {
								return [
									{
										provider: "prov_1" as ProviderId,
										name: "Claude",
										providerName: "anthropic",
										models: [
											{ model: "m1", name: "M1", reasoning: true, contextWindow: 200_000 },
											{ model: "m2", name: "M2", reasoning: true, contextWindow: 1_000_000 },
										],
									},
								];
							},
						},
						["worker"],
					);
				}
				if (Type.name === Workspace.name) {
					return track(
						{
							activity: {
								async watch() {
									return { value: { summary: { main: "1" } }, start() {}, async stop() {} };
								},
							},
						},
						["present"],
					);
				}
				if (Type.name === ConversationChoice.name) {
					return track({
						model: {
							async watch() {
								return {
									value: { provider: "prov_1" as ProviderId, model: "m1", thinking: "high" },
									start(fn: ChoiceListener) {
										choiceListener = fn;
									},
									async stop() {
										choiceListener = undefined;
									},
								};
							},
						},
					});
				}
				if (Type.name === ThingsList.name) {
					return track({
						list: {
							async watch() {
								return { value: { rows: [] }, start() {}, async stop() {} };
							},
						},
					});
				}
				throw forbidden(`unexpected ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Demo",
			asModelProvider: (async (params: { readonly thing: string }) => {
				billingReads++;
				const method = providerMethods[params.thing];
				if (method === "forbidden") throw forbidden("no access");
				if (params.thing === "prov_1") {
					await new Promise<void>((r) => {
						resolveFirstBilling = r;
					});
				}
				return track({
					info: {
						async watch() {
							return { value: { method }, start() {}, async stop() {} };
						},
					},
				});
			}) as unknown as InterfaceHolder<typeof ModelProvider>,
		});

		let snap: ModelsListSnap | undefined;
		const ops: ModelsListOp[] = [];
		const abort = new AbortController();
		const unsub = await backend.subscribe(
			"s_m",
			"models.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: (o) => {
					ops.push(...(o as readonly ModelsListOp[]));
				},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);

		// Initial snap emitted immediately while readBilling is still pending -> billing omitted.
		assert.ok(snap !== undefined);
		assert.equal(snap.current?.billing, undefined);
		assert.equal(billingReads, 1);

		// Resolve slow billing -> replace_models delivers billing: "subscription".
		resolveFirstBilling?.();
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(ops.at(-1)?.current?.billing, "subscription");

		// Switch model on SAME provider -> must NOT re-read billing and preserves "subscription".
		await choiceListener?.({
			kind: "value",
			value: { provider: "prov_1" as ProviderId, model: "m2", thinking: "low" },
		});
		assert.equal(billingReads, 1);
		assert.equal(ops.at(-1)?.current?.model, "m2");
		assert.equal(ops.at(-1)?.current?.billing, "subscription");

		// Switch to different provider -> immediately clears stale billing, then delivers "api-key".
		const beforeProv2 = ops.length;
		await choiceListener?.({
			kind: "value",
			value: { provider: "prov_2" as ProviderId, model: "m3", thinking: "off" },
		});
		assert.equal(ops[beforeProv2]?.current?.billing, undefined);
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(billingReads, 2);
		assert.equal(ops.at(-1)?.current?.billing, "api-key");

		// Switch to unreadable provider -> billing omitted cleanly.
		await choiceListener?.({
			kind: "value",
			value: { provider: "prov_3" as ProviderId, model: "m4", thinking: "off" },
		});
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(billingReads, 3);
		assert.equal(ops.at(-1)?.current?.billing, undefined);

		unsub();
		assert.equal(openRefs, 0, "models.list must release all refs");
	});

	it("S6-B B7: session.dock groups subagents, applies 1.5s settle delay, omits unreadable sources independently, and releases refs", async (t) => {
		// 1. Pure grouping rules (`summarizeSubagents`)
		const row = (name: string, kind: "busy" | "idle" | "failed" | "stopped", lastActivityAt: number): SubagentRow =>
			({
				conversation: `c_${name}`,
				name,
				run: { kind },
				lastActivityAt,
				forked: false,
			}) as unknown as SubagentRow;

		assert.deepEqual(
			summarizeSubagents([
				row("a", "busy", 1000),
				row("b", "idle", NO_TIME), // starting -> counts as running
				row("c", "idle", 2000), // done
				row("d", "stopped", 3000), // done
				row("e", "failed", 4000), // failed
			]),
			{ total: 5, running: 2, failed: 1 },
		);
		assert.deepEqual(summarizeSubagents([row("Search docs", "idle", NO_TIME)]), {
			total: 1,
			running: 1,
			failed: 0,
			name: "Search docs",
		});
		assert.deepEqual(summarizeSubagents([row("", "idle", 1000)]), {
			total: 1,
			running: 0,
			failed: 0,
		});
		assert.deepEqual(summarizeSubagents([]), { total: 0, running: 0, failed: 0 });

		// 2. Live subscribeSessionDock with fake timers for 1.5s settle rule + independent omission + cleanup.
		t.mock.timers.enable({ apis: ["setTimeout"] });
		try {
			let openRefs = 0;
			let activeWatches = 0;
			const trackRef = <T extends Record<string, unknown>>(obj: T) => {
				openRefs++;
				let released = false;
				return {
					...obj,
					release() {
						if (!released) {
							released = true;
							openRefs--;
						}
					},
				};
			};

			type SubListener = (call: {
				readonly kind: "value";
				readonly value: { rows: SubagentRow[] };
			}) => Promise<void>;
			type ElevListener = (call: { readonly kind: "value"; readonly value: { rows: unknown[] } }) => Promise<void>;
			let subListener: SubListener | undefined;
			let elevListener: ElevListener | undefined;
			const subRows: SubagentRow[] = [row("alpha", "busy", 1000), row("beta", "idle", NO_TIME)];
			const elevRows: unknown[] = [{ workspace: "ws_1" }];
			let forbidSubagents = false;
			let forbidElevations = false;

			const mockCtx = {
				principal: { kind: "person", person: "p_ann", name: "Ann", signIn: "si_1", owner: true },
				get: async (Type: Contract, params?: Record<string, unknown>) => {
					if (Type.name === ThingsList.name && params?.kind === AgentKind.name) {
						if (forbidSubagents) throw forbidden("no agent access");
						return trackRef({
							list: {
								async watch() {
									return {
										value: { rows: [{ thing: "ag_1", kind: AgentKind.name }] },
										start() {},
										async stop() {},
									};
								},
							},
						});
					}
					if (Type.name === AgentKind.contract.name) {
						return trackRef({
							subagents: {
								async watch() {
									activeWatches++;
									return {
										value: { rows: subRows },
										start(fn: SubListener) {
											subListener = fn;
										},
										async stop() {
											activeWatches--;
											subListener = undefined;
										},
									};
								},
							},
						});
					}
					if (Type.name === SessionElevations.name) {
						if (forbidElevations) throw forbidden("no elevation access");
						return trackRef({
							elevations: {
								async watch() {
									activeWatches++;
									return {
										value: { rows: elevRows },
										start(fn: ElevListener) {
											elevListener = fn;
										},
										async stop() {
											activeWatches--;
											elevListener = undefined;
										},
									};
								},
							},
						});
					}
					throw forbidden(`unexpected ${Type.name}`);
				},
			} as unknown as Ctx<PiRoamPrincipal>;

			const backend = createChordStreamBackend(mockCtx, {
				things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
				serverCtx: () => undefined,
				machineKeep: () => undefined,
				fallbackPiName: () => "Demo",
			});

			let snap: SessionDockSnap | undefined;
			const ops: SessionDockOp[] = [];
			const abort = new AbortController();
			const unsub = await backend.subscribe(
				"s_d",
				"session.dock",
				{ session: "ses_1" },
				{
					emitSnap: (d) => {
						snap = d;
					},
					emitOps: (o) => {
						ops.push(...(o as readonly SessionDockOp[]));
					},
					emitError: (c, m) => {
						throw new Error(`${c}: ${m}`);
					},
				},
				abort.signal,
			);

			assert.deepEqual(snap, {
				session: "ses_1",
				subagents: { total: 2, running: 2, failed: 0 },
				elevations: 1,
			});

			// Running drops 2 -> 0 (total stays 2): must hold for 1500 ms before pushing.
			await subListener?.({
				kind: "value",
				value: { rows: [row("alpha", "idle", 2000), row("beta", "stopped", 2000)] },
			});
			assert.equal(ops.length, 0);
			t.mock.timers.tick(SUBAGENTS_SETTLE_MS - 100);
			assert.equal(ops.length, 0);

			// Another subagent starts before 1500 ms expires -> cancels settle, never pushes running: 0.
			await subListener?.({
				kind: "value",
				value: { rows: [row("alpha", "busy", 3000), row("beta", "stopped", 2000)] },
			});
			assert.equal(ops.length, 1);
			assert.deepEqual(ops[0]!.subagents, { total: 2, running: 1, failed: 0 });
			t.mock.timers.tick(SUBAGENTS_SETTLE_MS + 500);
			assert.equal(ops.length, 1);

			// Running drops 1 -> 0 and an unchanged-count push arrives mid-settle -> must NOT postpone the 1500 ms timer (C3).
			await subListener?.({
				kind: "value",
				value: { rows: [row("alpha", "idle", 4000), row("beta", "failed", 4000)] },
			});
			assert.equal(ops.length, 1);
			t.mock.timers.tick(SUBAGENTS_SETTLE_MS - 500);
			assert.equal(ops.length, 1);
			// Same counts ({total: 2, running: 0, failed: 1}), only timestamp updated.
			await subListener?.({
				kind: "value",
				value: { rows: [row("alpha", "idle", 4500), row("beta", "failed", 4000)] },
			});
			assert.equal(ops.length, 1);
			t.mock.timers.tick(500);
			assert.equal(ops.length, 2);
			assert.deepEqual(ops[1]!.subagents, { total: 2, running: 0, failed: 1 });

			// Running rises 0 -> 1, then total drops to 0 -> total === 0 pushes IMMEDIATELY without waiting 1500 ms.
			await subListener?.({ kind: "value", value: { rows: [row("solo", "busy", 5000)] } });
			assert.equal(ops.length, 3);
			assert.deepEqual(ops[2]!.subagents, { total: 1, running: 1, failed: 0, name: "solo" });
			await subListener?.({ kind: "value", value: { rows: [] } });
			assert.equal(ops.length, 4);
			assert.deepEqual(ops[3]!.subagents, { total: 0, running: 0, failed: 0 });

			// Elevations update independently.
			await elevListener?.({ kind: "value", value: { rows: [{ workspace: "ws_1" }, { workspace: "ws_2" }] } });
			assert.equal(ops.length, 5);
			assert.equal(ops[4]!.elevations, 2);

			// Start a settle timer and unsubscribe before it fires -> timer must be cleared and refs/watches released.
			await subListener?.({ kind: "value", value: { rows: [row("solo", "busy", 6000)] } });
			await subListener?.({ kind: "value", value: { rows: [row("solo", "idle", 7000)] } });
			const opsBeforeUnsub = ops.length;
			unsub();
			t.mock.timers.tick(SUBAGENTS_SETTLE_MS * 2);
			assert.equal(ops.length, opsBeforeUnsub);
			assert.equal(openRefs, 0);
			assert.equal(activeWatches, 0);

			// Independent omission: subagents forbidden -> elevations still present; elevations forbidden -> subagents present; both -> empty object.
			forbidSubagents = true;
			forbidElevations = false;
			let onlyElevSnap: SessionDockSnap | undefined;
			const u1 = await backend.subscribe(
				"s_d1",
				"session.dock",
				{ session: "ses_1" },
				{
					emitSnap: (d) => {
						onlyElevSnap = d;
					},
					emitOps: () => {},
					emitError: () => {},
				},
				abort.signal,
			);
			u1();
			assert.deepEqual(onlyElevSnap, { session: "ses_1", elevations: 1 });

			forbidSubagents = false;
			forbidElevations = true;
			let onlySubSnap: SessionDockSnap | undefined;
			const u2 = await backend.subscribe(
				"s_d2",
				"session.dock",
				{ session: "ses_1" },
				{
					emitSnap: (d) => {
						onlySubSnap = d;
					},
					emitOps: () => {},
					emitError: () => {},
				},
				abort.signal,
			);
			u2();
			assert.deepEqual(onlySubSnap, { session: "ses_1", subagents: { total: 2, running: 2, failed: 0 } });

			forbidSubagents = true;
			forbidElevations = true;
			let emptyDockSnap: SessionDockSnap | undefined;
			const u3 = await backend.subscribe(
				"s_d3",
				"session.dock",
				{ session: "ses_1" },
				{
					emitSnap: (d) => {
						emptyDockSnap = d;
					},
					emitOps: () => {},
					emitError: () => {},
				},
				abort.signal,
			);
			u3();
			assert.deepEqual(emptyDockSnap, { session: "ses_1" });
			assert.equal(openRefs, 0);
			assert.equal(activeWatches, 0);
		} finally {
			t.mock.timers.reset();
		}
	});

	it("validates and splits transcript.send mentions (S6-C C4)", () => {
		// Undefined or empty mentions keep text intact.
		assert.deepEqual(validateAndSplitTranscriptMentions("hello", undefined), { ok: true, parts: ["hello"] });
		assert.deepEqual(validateAndSplitTranscriptMentions("hello", []), { ok: true, parts: ["hello"] });

		// Valid mention with emoji before it (UTF-16 surrogate pair = 2 units), spaces, and Chinese label.
		const text = "😀 查看 @设计 文档/说明.md 和 @src/main.odin 吧";
		const at1 = text.indexOf("@设计");
		const at2 = text.indexOf("@src/main.odin");
		assert.equal(at1, 6);
		const ok = validateAndSplitTranscriptMentions(text, [
			{ at: at1, label: "设计 文档/说明.md", machine: "m1", path: "/work/设计 文档/说明.md" },
			{ at: at2, label: "src/main.odin", machine: "m1", path: "/work/src/main.odin" },
		]);
		assert.equal(ok.ok, true);
		if (ok.ok) {
			assert.deepEqual(ok.parts, [
				"😀 查看 ",
				{
					kind: "mention",
					type: "pi.files.file",
					subject: { machine: "m1", path: "/work/设计 文档/说明.md" },
					label: "设计 文档/说明.md",
				},
				" 和 ",
				{
					kind: "mention",
					type: "pi.files.file",
					subject: { machine: "m1", path: "/work/src/main.odin" },
					label: "src/main.odin",
				},
				" 吧",
			]);
		}

		// Adjacent mentions emit no empty string parts.
		const adj = validateAndSplitTranscriptMentions("@a.md@b.md", [
			{ at: 0, label: "a.md", machine: "m1", path: "/work/a.md" },
			{ at: 5, label: "b.md", machine: "m1", path: "/work/b.md" },
		]);
		assert.equal(adj.ok, true);
		if (adj.ok) {
			assert.equal(adj.parts.length, 2);
		}

		// Wrong offset (e.g. off by 1 due to counting code points instead of UTF-16 units).
		const wrongAt = validateAndSplitTranscriptMentions("😀 @a.md", [
			{ at: 2, label: "a.md", machine: "m1", path: "/work/a.md" },
		]);
		assert.equal(wrongAt.ok, false);

		// Overlapping mentions.
		const overlap = validateAndSplitTranscriptMentions("@a@b", [
			{ at: 0, label: "a@b", machine: "m1", path: "/work/a@b" },
			{ at: 2, label: "b", machine: "m1", path: "/work/b" },
		]);
		assert.equal(overlap.ok, false);

		// Descending order.
		const reversed = validateAndSplitTranscriptMentions("@a.md @b.md", [
			{ at: 6, label: "b.md", machine: "m1", path: "/work/b.md" },
			{ at: 0, label: "a.md", machine: "m1", path: "/work/a.md" },
		]);
		assert.equal(reversed.ok, false);

		// Exactly 100 mentions accepted; 101 rejected.
		const makeMany = (n: number) => {
			let s = "";
			const ms: Array<{ at: number; label: string; machine: string; path: string }> = [];
			for (let i = 0; i < n; i++) {
				if (i > 0) s += " ";
				const label = `f${i}.txt`;
				ms.push({ at: s.length, label, machine: "m1", path: `/w/${label}` });
				s += `@${label}`;
			}
			return { s, ms };
		};
		const m100 = makeMany(100);
		assert.equal(validateAndSplitTranscriptMentions(m100.s, m100.ms).ok, true);
		const m101 = makeMany(101);
		assert.equal(validateAndSplitTranscriptMentions(m101.s, m101.ms).ok, false);

		// Wire parser rejects invalid files.search query and invalid mentions.
		const badSearch = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "c1",
				method: "files.search",
				params: { session: "s1", query: "x".repeat(201) },
			}),
		);
		assert.equal(badSearch.ok, false);
		const okEmptySearch = parseClientFrame(
			JSON.stringify({ kind: "call", callId: "c2", method: "files.search", params: { session: "s1", query: "" } }),
		);
		assert.equal(okEmptySearch.ok, true);
		const badSend = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "c3",
				method: "transcript.send",
				params: {
					session: "s1",
					text: "hello @a.md",
					mentions: [{ at: 0, label: "a.md", machine: "m1", path: "/w/a.md" }],
				},
			}),
		);
		assert.equal(badSend.ok, false);
	});

	it("cancels superseded files.search calls on the same socket and tracks unreadMentions (S6-C C4)", async () => {
		const socket = new FakeStreamSocket();
		let abortedFirst = false;
		let resolveFirst: ((v: CallResultMap["files.search"]) => void) | undefined;
		let resolveSecond: ((v: CallResultMap["files.search"]) => void) | undefined;

		const backend: StreamBackend = {
			hello: async () => ({ piName: "Demo", rootWorkspace: "ws_root" }),
			subscribe: async () => () => {},
			call: async <M extends CallMethod>(
				method: M,
				params: CallParamsMap[M],
				signal: AbortSignal,
			): Promise<CallResultMap[M]> => {
				assert.equal(method, "files.search");
				const q = (params as CallParamsMap["files.search"]).query;
				return (await new Promise<CallResultMap["files.search"]>((resolve) => {
					if (q === "first") {
						signal.addEventListener("abort", () => {
							abortedFirst = true;
						});
						resolveFirst = resolve;
					} else {
						resolveSecond = resolve;
					}
				})) as CallResultMap[M];
			},
		};

		await handleOdinStream(socket, "person", backend);
		socket.receiveText(
			JSON.stringify({
				kind: "call",
				callId: "fs1",
				method: "files.search",
				params: { session: "ses_1", query: "first" },
			}),
		);
		socket.receiveText(
			JSON.stringify({
				kind: "call",
				callId: "fs2",
				method: "files.search",
				params: { session: "ses_1", query: "second" },
			}),
		);

		assert.equal(abortedFirst, true);
		const afterCancel = socket.sent;
		assert.ok(afterCancel.some((f) => f.kind === "error" && f.callId === "fs1" && f.code === "cancelled"));

		// Late settlement of the cancelled search must NOT emit a duplicate frame.
		resolveFirst?.({ files: [{ label: "stale.ts", machine: "m1", path: "/w/stale.ts", kind: "file" }] });
		resolveSecond?.({ files: [{ label: "fresh.ts", machine: "m1", path: "/w/fresh.ts", kind: "file" }] });
		await new Promise((r) => setTimeout(r, 10));

		const allFrames = socket.sent;
		assert.equal(allFrames.filter((f) => "callId" in f && f.callId === "fs1").length, 1);
		const fs2Res = allFrames.find((f) => f.kind === "result" && f.callId === "fs2");
		assert.deepEqual(fs2Res, {
			kind: "result",
			callId: "fs2",
			data: { files: [{ label: "fresh.ts", machine: "m1", path: "/w/fresh.ts", kind: "file" }] },
		});
		socket.close();

		// unreadMentions: keeps only unavailable/failed in order, deduplicated; omits when none.
		const makeView = (mentions: ReadonlyArray<{ label: string; outcome: string }>): ConversationView =>
			({
				entries: [
					{
						id: 1,
						kind: INPUT_ENTRY,
						data: {
							author: { kind: "person", person: "p_1", name: "Ann" },
							mentions: mentions.map((m, i) => ({
								type: "pi.files.file",
								subject: { machine: "m1", path: `/w/${m.label}` },
								label: m.label,
								at: i,
								end: i + 1,
								blocks: 0,
								outcome: m.outcome,
							})),
						},
						model: [
							{
								role: "user",
								timestamp: 1000,
								content: [
									{ type: "text", text: "sender" },
									{ type: "text", text: "check @a.md @b.md" },
								],
							},
						],
					},
				],
				before: [],
				docs: {},
			}) as unknown as ConversationView;

		const snapUnread = buildTranscriptSnapshot(
			"ses_1",
			"1",
			makeView([
				{ label: "ok.md", outcome: "expanded" },
				{ label: "a.md", outcome: "unavailable" },
				{ label: "cut.md", outcome: "cut" },
				{ label: "b.md", outcome: "failed" },
				{ label: "a.md", outcome: "failed" },
				{ label: "over.md", outcome: "over" },
			]),
		);
		assert.deepEqual(snapUnread.entries[0]?.unreadMentions, ["a.md", "b.md"]);

		const snapAllOk = buildTranscriptSnapshot("ses_1", "1", makeView([{ label: "ok.md", outcome: "expanded" }]));
		assert.equal(snapAllOk.entries[0]?.unreadMentions, undefined);
		const diffOps = diffTranscriptSnapshot(snapAllOk, snapUnread);
		assert.equal(diffOps.length, 1);
		assert.equal(diffOps[0]?.op, "upsert_entry");
	});

	it("calls Files.search with appendedPath, caps at 20, handles no location, and releases refs (S6-C C4)", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(obj: T) => {
			openRefs++;
			let released = false;
			return {
				...obj,
				release() {
					if (!released) {
						released = true;
						openRefs--;
					}
				},
			};
		};

		let hasLocation = true;
		let folderPath = "C:\\work";
		let failSearch = false;
		const mockCtx = {
			principal: { kind: "person", person: "p_ann", name: "Ann", signIn: "si_1", owner: true },
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				if (Type.name === ThingsList.name && params?.kind === AgentKind.name) {
					return trackRef({
						list: {
							async watch() {
								return {
									value: { rows: [{ thing: "ag_1", kind: AgentKind.name }] },
									start() {},
									async stop() {},
								};
							},
						},
					});
				}
				if (Type.name === AgentKind.contract.name) {
					return trackRef({
						location: {
							value: hasLocation ? { machine: "m_win", folder: folderPath } : null,
						},
						conversations: {
							async watch() {
								return {
									value: { rows: [] },
									start() {},
									async stop() {},
								};
							},
						},
					});
				}
				if (Type.name === Files.name) {
					return trackRef({
						search: async () => {
							if (failSearch) throw new Error("disk error");
							const files = Array.from({ length: 25 }, (_, i) => ({
								path: i === 0 ? "src" : `src/file_${i}.ts`,
								kind: (i === 0 ? "directory" : "file") as "directory" | "file",
								score: 100 - i,
							}));
							return { files, partial: true };
						},
					});
				}
				throw forbidden(`unexpected ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Demo",
		});

		const abort = new AbortController();
		const res = await backend.call("files.search", { session: "ses_1", query: "src" }, abort.signal);
		assert.equal(res.partial, true);
		assert.equal(res.files.length, 20);
		assert.deepEqual(res.files[0], {
			label: "src/",
			machine: "m_win",
			path: "C:\\work\\src",
			kind: "directory",
		});
		assert.deepEqual(res.files[1], {
			label: "src/file_1.ts",
			machine: "m_win",
			path: "C:\\work\\src\\file_1.ts",
			kind: "file",
		});
		assert.equal(openRefs, 0);

		// POSIX folder joining.
		folderPath = "/work";
		const resPosix = await backend.call("files.search", { session: "ses_1", query: "src" }, abort.signal);
		assert.equal(resPosix.files[1]?.path, "/work/src/file_1.ts");
		assert.equal(openRefs, 0);

		// Error in search still releases ref.
		failSearch = true;
		await assert.rejects(() => backend.call("files.search", { session: "ses_1", query: "src" }, abort.signal));
		assert.equal(openRefs, 0);

		// No location returns empty files without error.
		failSearch = false;
		hasLocation = false;
		const emptyRes = await backend.call("files.search", { session: "ses_1", query: "" }, abort.signal);
		assert.deepEqual(emptyRes, { files: [] });
		assert.equal(openRefs, 0);
	});

	it("validates S7-A §2.8 client frames (files.tree hidden, files.list, files.info, git.status auto/commit, git.patch)", () => {
		const ft = parseClientFrame(
			JSON.stringify({ kind: "sub", subId: "s1", topic: "files.tree", params: { session: "ses_1", hidden: true } }),
		);
		assert.equal(ft.ok, true);
		if (ft.ok && ft.frame.kind === "sub") {
			assert.deepEqual(ft.frame.params, { session: "ses_1", hidden: true });
		}
		assert.equal(
			parseClientFrame(
				JSON.stringify({
					kind: "sub",
					subId: "s1",
					topic: "files.tree",
					params: { session: "ses_1", hidden: "yes" },
				}),
			).ok,
			false,
		);

		const fl = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "c1",
				method: "files.list",
				params: { session: "ses_1", path: "/repo/src", hidden: true },
			}),
		);
		assert.equal(fl.ok, true);
		if (fl.ok && fl.frame.kind === "call") {
			assert.deepEqual(fl.frame.params, { session: "ses_1", path: "/repo/src", hidden: true });
		}
		assert.equal(
			parseClientFrame(
				JSON.stringify({ kind: "call", callId: "c1", method: "files.list", params: { session: "ses_1" } }),
			).ok,
			false,
		);

		const fi = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "c2",
				method: "files.info",
				params: { session: "ses_1", path: "/repo/link" },
			}),
		);
		assert.equal(fi.ok, true);
		assert.equal(
			parseClientFrame(
				JSON.stringify({
					kind: "call",
					callId: "c2",
					method: "files.info",
					params: { session: "ses_1", path: "" },
				}),
			).ok,
			false,
		);

		const gs = parseClientFrame(
			JSON.stringify({
				kind: "sub",
				subId: "s2",
				topic: "git.status",
				params: { session: "ses_1", scope: "auto", commit: "c_abc" },
			}),
		);
		assert.equal(gs.ok, true);
		if (gs.ok && gs.frame.kind === "sub") {
			assert.deepEqual(gs.frame.params, { session: "ses_1", scope: "auto", commit: "c_abc" });
		}
		assert.equal(
			parseClientFrame(
				JSON.stringify({
					kind: "sub",
					subId: "s2",
					topic: "git.status",
					params: { session: "ses_1", scope: "bad" },
				}),
			).ok,
			false,
		);

		const gp = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "c3",
				method: "git.patch",
				params: {
					session: "ses_1",
					machine: "m1",
					root: "/repo",
					from: "rev1",
					to: "rev2",
					path: "b.txt",
					previous: "a.txt",
				},
			}),
		);
		assert.equal(gp.ok, true);
		if (gp.ok && gp.frame.kind === "call") {
			assert.deepEqual(gp.frame.params, {
				session: "ses_1",
				machine: "m1",
				root: "/repo",
				from: "rev1",
				to: "rev2",
				path: "b.txt",
				previous: "a.txt",
			});
		}
		assert.equal(
			parseClientFrame(
				JSON.stringify({
					kind: "call",
					callId: "c3",
					method: "git.patch",
					params: { session: "ses_1", machine: "m1", root: "/repo", from: "rev1", to: "rev2" },
				}),
			).ok,
			false,
		);
	});

	it("S7-A A2: selectGitStatusRange handles auto, uncommitted, branch, valid/stale commit, and empty repo", () => {
		const work = {
			revision: "WORK",
			kind: "working" as const,
			short: "",
			title: "",
			author: "Ann",
			at: epochOf(100),
		};
		const c2 = {
			revision: "rev_2",
			kind: "commit" as const,
			short: "2222222",
			title: "Second",
			author: "Ann",
			at: epochOf(90),
		};
		const c1 = {
			revision: "rev_1",
			kind: "commit" as const,
			short: "1111111",
			title: "First",
			author: "Ann",
			at: epochOf(80),
		};

		// 1. auto with working + commits -> uncommitted
		assert.deepEqual(selectGitStatusRange([work, c2, c1], "auto"), {
			scope: "uncommitted",
			range: { from: "WORK", to: "WORK" },
		});
		// 2. auto without working (commits only) -> branch
		assert.deepEqual(selectGitStatusRange([c2, c1], "auto"), {
			scope: "branch",
			range: { from: "rev_1", to: "rev_2" },
		});
		// 3. auto with ONLY working -> uncommitted
		assert.deepEqual(selectGitStatusRange([work], "auto"), {
			scope: "uncommitted",
			range: { from: "WORK", to: "WORK" },
		});
		// 4. valid commit overrides scope ("auto" or "uncommitted") and resolves to scope: "branch" + commit
		assert.deepEqual(selectGitStatusRange([work, c2, c1], "uncommitted", "rev_1"), {
			scope: "branch",
			commit: "rev_1",
			range: { from: "rev_1", to: "rev_1" },
		});
		assert.deepEqual(selectGitStatusRange([work, c2, c1], "auto", "rev_2"), {
			scope: "branch",
			commit: "rev_2",
			range: { from: "rev_2", to: "rev_2" },
		});
		// 5. stale commit not in revisions -> ignored, falls back to "branch"
		assert.deepEqual(selectGitStatusRange([work, c2, c1], "uncommitted", "rev_rebased_away"), {
			scope: "branch",
			range: { from: "rev_1", to: "WORK" },
		});
		// 6. empty repository -> range omitted
		assert.deepEqual(selectGitStatusRange([], "auto"), { scope: "branch" });
		assert.deepEqual(selectGitStatusRange([], "uncommitted"), { scope: "uncommitted" });
		assert.deepEqual(selectGitStatusRange([], "branch", "rev_missing"), { scope: "branch" });
		// 7. omitted scope -> "branch" (legacy default preserved)
		assert.deepEqual(selectGitStatusRange([work, c2, c1], undefined), {
			scope: "branch",
			range: { from: "rev_1", to: "WORK" },
		});
	});
});
