// Unit tests for the Odin Data Plane v1 (`/x/clickpm.odin/stream`):
// - Client frame parsing and schema validation (`sub`, `unsub`, `call`)
// - Handshake ordering (`hello` guaranteed first even under pipelined client messages)
// - Principal guard (`4403` for non-person connections)
// - Subscription lifecycle, incremental `ops` streaming, `unsub`, and socket `close` zero-leak cleanup
// - Durable `ConversationView` + `LiveState` -> `append_thinking` / `append_text` / `upsert_entry` / `set_run`

import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { forbidden } from "@earendil-works/p4/v1";
import type { ConversationView } from "@earendil-works/p4/v1/web";
import {
	type CallMethod,
	type CallParamsMap,
	type CallResultMap,
	diffInboxSnapshot,
	diffSessionsSnapshot,
	diffTerminalsSnapshot,
	diffTranscriptSnapshot,
	parseClientFrame,
	type ServerFrame,
	type TopicName,
	type TopicParamsMap,
} from "../protocol.ts";
import {
	buildTranscriptSnapshot,
	handleOdinStream,
	type StreamBackend,
	type StreamSocketLike,
	type SubscriptionEmitter,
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

	it("validates all 7 subscription topics and rejects unknown topics or invalid params", () => {
		const okSessions = parseClientFrame(
			JSON.stringify({ kind: "sub", subId: "s1", topic: "sessions.list", params: { workspace: "root" } }),
		);
		assert.equal(okSessions.ok, true);

		const okTranscript = parseClientFrame(
			JSON.stringify({ kind: "sub", subId: "s2", topic: "transcript.entries", params: { session: "ses_1" } }),
		);
		assert.equal(okTranscript.ok, true);

		for (const topic of ["inbox.list", "settings.overview"] as const) {
			const parsed = parseClientFrame(JSON.stringify({ kind: "sub", subId: `sub_${topic}`, topic }));
			assert.equal(parsed.ok, true);
		}

		for (const topic of ["files.tree", "git.status", "terminals.list"] as const) {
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

		const badTopic = parseClientFrame(JSON.stringify({ kind: "sub", subId: "s99", topic: "unknown.topic" }));
		assert.equal(badTopic.ok, false);
		if (!badTopic.ok) {
			assert.equal(badTopic.error.code, "unknown_topic");
			assert.equal(badTopic.error.subId, "s99");
		}
	});

	it("validates all 6 RPC call methods and parameter constraints", () => {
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
		];
		for (const raw of validCalls) {
			const res = parseClientFrame(JSON.stringify(raw));
			assert.equal(res.ok, true, `Expected valid call for ${raw.method}`);
		}

		const blankSend = parseClientFrame(
			JSON.stringify({
				kind: "call",
				callId: "c_blank",
				method: "transcript.send",
				params: { session: "s1", text: "   " },
			}),
		);
		assert.equal(blankSend.ok, false);
		if (!blankSend.ok) {
			assert.equal(blankSend.error.code, "invalid_params");
			assert.equal(blankSend.error.callId, "c_blank");
		}

		const badMethod = parseClientFrame(JSON.stringify({ kind: "call", callId: "c_bad", method: "sessions.drop" }));
		assert.equal(badMethod.ok, false);
		if (!badMethod.ok) {
			assert.equal(badMethod.error.code, "unknown_method");
			assert.equal(badMethod.error.callId, "c_bad");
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
			p4: "1.10.x",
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
			},
			{ waiting: [], unreadCount: 0 },
		);
		assert.deepEqual(inboxOps, [{ op: "remove_inbox", id: "r1", unreadCount: 0 }]);

		const termOps = diffTerminalsSnapshot(
			{ session: "s1", rows: [{ id: "t1", title: "zsh", running: true }] },
			{ session: "s1", rows: [{ id: "t1", title: "zsh", running: false }] },
		);
		assert.deepEqual(termOps, [{ op: "upsert_terminal", row: { id: "t1", title: "zsh", running: false } }]);
	});
});
