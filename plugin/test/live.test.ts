// The data plane against a real Pi (`live-pi.ts`): every topic answers, every method works once, and each refusal is
// upstream's. The S3 frames here are the shared fixtures the Odin parser is tested on.

import assert from "node:assert/strict";
import { mkdir, unlink, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { describe, it } from "node:test";
import { BACKGROUND_CONTEXT, type SessionId } from "@earendil-works/pi-roam/v1";
import { AgentConversation, ROOT_MAIN } from "@earendil-works/pi-roam/v1/sessions";
import { callAnswer } from "@earendil-works/pi-roam/v1/testing";
import type { ConversationView } from "@earendil-works/pi-roam/v1/web";
import type { TranscriptEntry } from "../protocol.ts";
import { type LiveClient, type LivePi, livePi, matchesFixture } from "./live-pi.ts";

const ask = (input: object): string =>
	callAnswer("codemode", {
		code: `return await tools.pi__things__workspace__ask(${JSON.stringify(input)});`,
	});

/** A run that goes on until the test writes `go` in the session's folder. */
const HOLD = callAnswer("bash", { command: "while [ ! -e go ]; do sleep 0.05; done" });

async function withPi(script: Parameters<typeof livePi>[0], run: (pi: LivePi) => Promise<void>): Promise<void> {
	const pi = await livePi(script);
	try {
		await run(pi);
		assert.deepEqual(pi.server.errors, []);
	} finally {
		await pi.close();
	}
}

/** A session whose first message `text` was answered and whose run ended. */
async function answered(client: LiveClient, text: string): Promise<string> {
	const { id } = await client.call("sessions.create", { text });
	const transcript = await client.sub("transcript.entries", { session: id });
	if (transcript.snap.run === "busy") await transcript.op("set_run", ({ run }) => run !== "busy");
	transcript.close();
	return id;
}

async function folderOf(client: LiveClient, session: string): Promise<string> {
	const info = await client.sub("session.info", { session });
	info.close();
	assert.ok(info.snap.overview.workingDir);
	return info.snap.overview.workingDir;
}

describe("the data plane on a real Pi", () => {
	it("answers every topic to the owner, and names who is signed in", async () => {
		await withPi(["Hello."], async ({ ann, pi, provider }) => {
			const hello = await ann.hello();
			assert.deepEqual([hello.rootWorkspace, hello.userName], [pi, "Ann"]);

			// O1: nobody held the model list before this session was made.
			const session = await answered(ann, "Hi");
			const transcript = await ann.sub("transcript.entries", { session });
			assert.equal(transcript.snap.run, "idle");
			assert.equal(transcript.snap.runError, undefined);
			assert.deepEqual(
				transcript.snap.entries.map(({ role, text, author }) => [role, text, author]),
				[
					["user", "Hi", "Ann"],
					["assistant", "Hello.", undefined],
				],
			);

			// O2: the root's providers and things, which upstream gives by its real id only.
			const settings = await ann.sub("settings.overview");
			assert.ok(settings.snap.things.length > 0);
			assert.ok((settings.snap.plugins ?? []).some(({ id, state }) => id === "clickpm.odin" && state === "loaded"));
			assert.deepEqual(
				settings.snap.providers?.map(({ id, name }) => [id, name]),
				[[provider, "Faux"]],
			);
			const read = await settings.op(
				"replace_settings",
				({ providers }) => providers?.[0]?.status !== undefined && providers[0].modelsCount !== undefined,
			);
			assert.deepEqual(read.providers, [
				{ id: provider, name: "Faux", connected: true, status: "signedIn", modelsCount: 2 },
			]);

			const info = await ann.sub("session.info", { session });
			const { overview } = info.snap;
			assert.deepEqual([overview.model, overview.thinking], ["faux-1", "medium"]);
			assert.ok(overview.contextTokens !== undefined && overview.contextTokens > 0);
			// One request so far, so what it used is what the context holds.
			assert.equal(overview.contextTokens, overview.tokensUsed);
			// R2: tokensLimit and billing arrive asynchronously via replace_session_info without delaying initial snap.
			const infoWithFacts = await info.op(
				"replace_session_info",
				({ overview: next }) => next.tokensLimit !== undefined && next.billing !== undefined,
			);
			assert.equal(infoWithFacts.overview.tokensLimit, 128_000);
			assert.equal(infoWithFacts.overview.billing, "api-key");

			const sessions = await ann.sub("sessions.list");
			assert.deepEqual(
				sessions.snap.rows.map(({ id, run }) => [id, run]),
				[[session, "idle"]],
			);
			const home = await ann.sub("home.overview");
			assert.equal(home.snap.globalThingsState, undefined);
			assert.ok(home.snap.globalThings.length > 0);
			assert.deepEqual((await ann.sub("inbox.list")).snap, { waiting: [], unreadCount: 0, history: [] });
			assert.deepEqual((await ann.sub("preferences")).snap, { language: null });
			assert.equal((await ann.sub("git.status", { session })).snap.state, "noRepository");
			assert.equal((await ann.sub("git.diff", { session })).snap.state, "noRepository");
			assert.deepEqual((await ann.sub("terminals.list", { session })).snap, { session, rows: [] });
			const files = await ann.sub("files.tree", { session });
			assert.deepEqual([files.snap.state, files.snap.entries], [undefined, []]);
		});
	});

	it("runs the methods S1 and S2 shipped", async () => {
		await withPi(["Hello.", HOLD, "Done."], async ({ ann }) => {
			const session = await answered(ann, "Hi");
			const folder = await folderOf(ann, session);
			await writeFile(join(folder, "note.txt"), "kept\n");
			assert.equal((await ann.call("files.read", { session, path: "note.txt" })).content, "kept\n");

			const transcript = await ann.sub("transcript.entries", { session });
			assert.deepEqual(await ann.call("transcript.send", { session, text: "Wait" }), { ok: true });
			await transcript.op("upsert_entry", ({ entry }) => entry.toolName === "bash");
			assert.deepEqual(await ann.call("transcript.stop", { session }), { ok: true });
			assert.equal((await transcript.op("set_run", ({ run }) => run !== "busy")).run, "stopped");

			const terminals = await ann.sub("terminals.list", { session });
			const terminal = await ann.call("terminals.create", { session, title: "Build" });
			await terminals.op("upsert_terminal", ({ row }) => row.id === terminal.id);
			assert.deepEqual(await ann.call("terminals.close", { session, terminal: terminal.id }), { ok: true });

			const sessions = await ann.sub("sessions.list");
			await ann.call("sessions.pin", { session, pinned: true });
			await sessions.op("upsert_session", ({ row }) => row.pinned === true);
			await ann.call("sessions.archive", { session, archived: true });
			await sessions.op("upsert_session", ({ row }) => row.archived === true);
			await ann.call("sessions.archive", { session, archived: false });
			await sessions.op("upsert_session", ({ row }) => row.pinned === true && row.archived !== true);

			const preferences = await ann.sub("preferences");
			await ann.call("preferences.set_language", { language: "zh-Hans" });
			await preferences.op("replace_preferences", ({ language }) => language === "zh-Hans");

			const settings = await ann.sub("settings.overview");
			assert.equal((await ann.call("settings.toggle_plugin", { id: "pi.git", enabled: false })).ok, true);
			assert.equal((await ann.call("settings.apply_plugins", {})).ok, true);
			await settings.op(
				"replace_settings",
				({ plugins }) => plugins?.some(({ id, state }) => id === "pi.git" && state === "off") === true,
			);
			await ann.refused("unavailable", "inbox.undo", { id: "any" });
		});
	});

	it("lists models, switches to one, and runs with it", async () => {
		await withPi(["Hello."], async ({ ann, provider, join }) => {
			const session = await answered(ann, "Hi");
			const models = await ann.sub("models.list", { session });
			await matchesFixture(
				"models.list.json",
				models.frame,
				{ [session]: "ses_live", [provider]: "prov_faux" },
				{ subId: "s1" },
			);

			const chosen = { provider, model: "faux-thinking", thinking: "high" } as const;
			assert.deepEqual(await ann.call("session.set_model", { session, ...chosen }), { ok: true });
			await models.op("replace_models", ({ current }) => current?.model === "faux-thinking");
			const info = await ann.sub("session.info", { session });
			assert.deepEqual([info.snap.overview.model, info.snap.overview.thinking], ["faux-thinking", "high"]);

			// T1: changing only thinking on the same model keeps tokensLimit and billing on every frame.
			await info.op(
				"replace_session_info",
				({ overview }) => overview.tokensLimit === 128_000 && overview.billing === "api-key",
			);
			const beforeThinkingOps = info.ops().length;
			assert.deepEqual(
				await ann.call("session.set_model", { session, provider, model: "faux-thinking", thinking: "low" }),
				{ ok: true },
			);
			await info.op("replace_session_info", ({ overview }) => overview.thinking === "low");
			const thinkingOps = info
				.ops()
				.slice(beforeThinkingOps)
				.filter((op) => op.op === "replace_session_info");
			assert.ok(thinkingOps.length > 0);
			for (const op of thinkingOps) {
				assert.equal(op.overview.tokensLimit, 128_000);
				assert.equal(op.overview.billing, "api-key");
			}

			await ann.call("transcript.send", { session, text: "Again" });
			await info.op("replace_session_info", ({ trace }) =>
				trace.some(({ step }) => step === "assistant:faux-thinking"),
			);

			assert.match(
				await ann.refused("forbidden", "session.set_model", { session, ...chosen, model: "none" }),
				/not offered/,
			);
			await ann.refused("invalid_params", "session.set_model", { session, ...chosen, thinking: "huge" });

			const vic = await join("Vic", "viewer");
			const seen = await vic.sub("models.list", { session });
			assert.deepEqual([seen.snap.canSet, seen.snap.providers.length], [false, 1]);
			await vic.refused("forbidden", "session.set_model", { session, ...chosen });
		});
	});

	it("runs the next message with the newly selected model after switching", async () => {
		await withPi(["First reply.", "Second reply."], async ({ ann, provider }) => {
			const session = await answered(ann, "First turn");
			const info = await ann.sub("session.info", { session });
			assert.equal(info.snap.overview.model, "faux-1");
			assert.ok(info.snap.trace.some(({ step }) => step === "assistant:faux-1"));
			assert.ok(!info.snap.trace.some(({ step }) => step === "assistant:faux-thinking"));

			const models = await ann.sub("models.list", { session });
			assert.equal(models.snap.current?.model, "faux-1");

			assert.deepEqual(
				await ann.call("session.set_model", {
					session,
					provider,
					model: "faux-thinking",
					thinking: "medium",
				}),
				{ ok: true },
			);
			await models.op("replace_models", ({ current }) => current?.model === "faux-thinking");

			const transcript = await ann.sub("transcript.entries", { session });
			assert.deepEqual(await ann.call("transcript.send", { session, text: "Second turn" }), { ok: true });
			await transcript.op(
				"upsert_entry",
				({ entry }) => entry.role === "assistant" && entry.text === "Second reply.",
			);
			if (transcript.snap.run === "busy") {
				await transcript.op("set_run", ({ run }) => run !== "busy");
			}

			const updated = await info.op("replace_session_info", ({ trace }) =>
				trace.some(({ step }) => step === "assistant:faux-thinking"),
			);
			assert.equal(updated.overview.model, "faux-thinking");
			const assistantSteps = updated.trace
				.filter(({ step }) => step.startsWith("assistant:"))
				.map(({ step }) => step);
			assert.deepEqual(assistantSteps, ["assistant:faux-1", "assistant:faux-thinking"]);
		});
	});

	it("shows queued messages apart from the transcript, and withdraws one", async () => {
		await withPi(["Hello.", HOLD, "Done."], async ({ ann, join: joinPi }) => {
			const session = await answered(ann, "Hi");
			const folder = await folderOf(ann, session);
			const transcript = await ann.sub("transcript.entries", { session });
			await ann.call("transcript.send", { session, text: "Wait" });
			await transcript.op("upsert_entry", ({ entry }) => entry.toolName === "bash");
			await ann.call("transcript.send", { session, text: "Then this", mode: "follow-up" });
			const pat = await joinPi("Pat", "participant");
			await pat.call("transcript.send", { session, text: "No, that", mode: "steer" });
			const { queue } = await transcript.op("set_queue", (op) => op.queue.length === 2);
			assert.deepEqual(
				queue.map(({ item: _item, ...rest }) => rest),
				[
					{ mode: "follow-up", text: "Then this", author: "Ann", mine: true },
					{ mode: "steer", text: "No, that", author: "Pat", mine: false },
				],
			);

			const busy = await ann.sub("transcript.entries", { session });
			assert.ok(busy.snap.usage !== undefined && (busy.snap.usage.contextTokens ?? 0) > 0);
			assert.equal(typeof busy.snap.usage.costUsd, "number");
			const numbered = busy.snap.queue?.map((queued, i) => ({ ...queued, item: i + 1 }));
			await matchesFixture(
				"transcript.entries.queue.json",
				{ ...busy.frame, data: { ...busy.snap, queue: numbered } },
				Object.fromEntries([
					[session, "ses_live"],
					...busy.snap.entries.map(({ id }, i): [string, string] => [id, `entry_live_${i + 1}`]),
				]),
				{ subId: "s2", createdAt: 1_766_563_100_000, contextTokens: 3376, cacheHitRate: 0.99 },
			);

			const [mine, theirs] = queue;
			await ann.refused("forbidden", "transcript.withdraw", { session, item: theirs!.item });
			assert.deepEqual(await ann.call("transcript.withdraw", { session, item: mine!.item }), {
				result: "withdrawn",
				text: "Then this",
			});
			assert.deepEqual(await ann.call("transcript.withdraw", { session, item: mine!.item }), { result: "gone" });
			await transcript.op("set_queue", (op) => op.queue.length === 1 && op.queue[0]!.item === theirs!.item);
			await ann.refused("invalid_params", "transcript.withdraw", { session, item: "1" });
			const vic = await joinPi("Vic", "viewer");
			await vic.refused("forbidden", "transcript.withdraw", { session, item: theirs!.item });

			// Delivered: the queue empties and the message is an entry, with nothing of the withdrawn one.
			await writeFile(join(folder, "go"), "");
			await transcript.op("set_queue", (op) => op.queue.length === 0);
			await transcript.op("upsert_entry", ({ entry }) => entry.role === "user" && entry.text === "No, that");
			const after = await ann.sub("transcript.entries", { session });
			assert.ok(!after.snap.entries.some(({ text }) => text === "Then this"));
		});
	});

	it("never sends a withdrawn follow-up in any subsequent agent request", async () => {
		const withdrawnText = "WITHDRAWN_FOLLOW_UP_SHOULD_NOT_DELIVER";
		await withPi(["Hello.", HOLD, "After hold.", "Next reply."], async ({ ann, server }) => {
			const session = await answered(ann, "Hi");
			const folder = await folderOf(ann, session);
			const transcript = await ann.sub("transcript.entries", { session });

			await ann.call("transcript.send", { session, text: "Start hold" });
			await transcript.op("upsert_entry", ({ entry }) => entry.toolName === "bash");

			await ann.call("transcript.send", { session, text: withdrawnText, mode: "follow-up" });
			const queuedOp = await transcript.op("set_queue", (op) =>
				op.queue.some((q) => q.mine && q.text === withdrawnText),
			);
			const queued = queuedOp.queue.find((q) => q.mine && q.text === withdrawnText)!;
			assert.deepEqual(await ann.call("transcript.withdraw", { session, item: queued.item }), {
				result: "withdrawn",
				text: withdrawnText,
			});
			await transcript.op("set_queue", (op) => op.queue.length === 0);

			await writeFile(join(folder, "go"), "");
			await transcript.op("upsert_entry", ({ entry }) => entry.role === "assistant" && entry.text === "After hold.");
			await transcript.op("set_run", ({ run }) => run !== "busy");

			await ann.call("transcript.send", { session, text: "Follow-on turn" });
			await transcript.op("upsert_entry", ({ entry }) => entry.role === "assistant" && entry.text === "Next reply.");
			await transcript.op("set_run", ({ run }) => run !== "busy");

			// Check every committed entry and model message sent to the agent after withdrawal.
			const allModelPayloads: string[] = await server.host.root(async (ctx) => {
				const conv = await ctx.get(AgentConversation, { session: session as SessionId, conversation: ROOT_MAIN });
				try {
					assert.ok(conv.view !== undefined, "conversation must expose view");
					const watch = await conv.view.watch(ctx);
					const viewVal = watch.value as ConversationView | null | undefined;
					void watch.stop();
					return (viewVal?.entries ?? []).map((e) => JSON.stringify(e));
				} finally {
					conv.release();
				}
			}, BACKGROUND_CONTEXT);
			for (const payload of allModelPayloads) {
				assert.ok(!payload.includes(withdrawnText), `Withdrawn follow-up leaked into agent entry: ${payload}`);
			}
			transcript.close();
		});
	});

	it("stop returns caller's own queued messages in order and leaves others' in upstream returned", async () => {
		await withPi(["Hello.", HOLD, "After."], async ({ ann, join: joinPi, server }) => {
			const session = await answered(ann, "Hi");
			const transcript = await ann.sub("transcript.entries", { session });
			const pat = await joinPi("Pat", "participant");

			await ann.call("transcript.send", { session, text: "Hold run" });
			await transcript.op("upsert_entry", ({ entry }) => entry.toolName === "bash");

			await ann.call("transcript.send", { session, text: "Ann queued first", mode: "follow-up" });
			await pat.call("transcript.send", { session, text: "Pat queued middle", mode: "steer" });
			await ann.call("transcript.send", { session, text: "Ann queued second", mode: "follow-up" });
			await transcript.op("set_queue", (op) => op.queue.length === 3);

			const stopRes = await ann.call("transcript.stop", { session });
			assert.deepEqual(stopRes, {
				ok: true,
				returned: ["Ann queued first", "Ann queued second"],
			});
			await transcript.op("set_run", ({ run }) => run !== "busy");

			const readReturned = async (
				client: LiveClient,
				wantAtLeast: number,
			): Promise<readonly { readonly said: string }[]> => {
				const host = await server.client(client.principal, BACKGROUND_CONTEXT);
				return host.root(async (ctx) => {
					const conv = await ctx.get(AgentConversation, {
						session: session as SessionId,
						conversation: ROOT_MAIN,
					});
					try {
						assert.ok(conv.returned !== undefined, "conversation must expose returned");
						const watch = await conv.returned.watch(ctx);
						try {
							const deadline = Date.now() + 10_000;
							for (;;) {
								const rows = (watch.value ?? []) as readonly { readonly said: string }[];
								if (rows.length >= wantAtLeast || wantAtLeast === 0) return rows;
								if (Date.now() >= deadline) return rows;
								await new Promise((r) => setTimeout(r, 25));
							}
						} finally {
							void watch.stop();
						}
					} finally {
						conv.release();
					}
				}, BACKGROUND_CONTEXT);
			};

			// Ann's own queued messages were withdrawn before abort -> upstream `returned` for Ann is empty!
			const annReturned = await readReturned(ann, 0);
			assert.deepEqual(annReturned, []);

			// Pat's queued message was untouched by Ann's pre-abort withdraw -> upstream `abort` placed it in Pat's `returned`!
			const patReturned = await readReturned(pat, 1);
			assert.deepEqual(
				patReturned.map(({ said }) => said),
				["Pat queued middle"],
			);
			transcript.close();
		});
	});

	it("carries a question whole, answers it, and tells how requests ended", async () => {
		const script = [
			ask({ question: "Which colour?", choices: ["red", "blue"], why: "I need a colour." }),
			ask({ question: "Which name?" }),
			"Asked.",
		];
		await withPi(script, async ({ ann, ownerName, join }) => {
			const inbox = await ann.sub("inbox.list");
			const { id: session } = await ann.call("sessions.create", { text: "Ask me", title: "Paint" });
			const colour = await inbox.op("upsert_inbox", ({ item }) => item.question === "Which colour?");
			const name = await inbox.op("upsert_inbox", ({ item }) => item.question === "Which name?");
			const transcript = await ann.sub("transcript.entries", { session });
			const entry = (id: string | undefined): TranscriptEntry | undefined =>
				transcript.snap.entries.find((each) => each.id === id);
			assert.equal(entry(colour.item.anchor?.entryId)?.toolName, "codemode");
			assert.notEqual(colour.item.anchor?.entryId, name.item.anchor?.entryId);

			await ann.refused("invalid", "inbox.respond", { id: colour.item.id, decision: "approve", note: "green" });
			const vic = await join("Vic", "viewer");
			await vic.refused("forbidden", "inbox.respond", { id: colour.item.id, decision: "approve", note: "red" });
			await ann.call("inbox.respond", { id: colour.item.id, decision: "approve", note: "red" });
			const colourSettled = await inbox.op(
				"upsert_history",
				({ item }) => item.id === colour.item.id && item.outcome === "resolved",
			);
			assert.equal(colourSettled.item.why, "I need a colour.");
			assert.equal(colourSettled.item.by, ownerName);
			assert.equal(colourSettled.item.answer, "red");
			assert.deepEqual(colourSettled.item.anchor, colour.item.anchor);
			// The session goes away with its open question: nobody decided it.
			await ann.call("sessions.archive", { session, archived: true });
			await inbox.op("upsert_history", ({ item }) => item.id === name.item.id && item.outcome === "closed");

			const settled = await ann.sub("inbox.list");
			await matchesFixture(
				"inbox.list.closed.json",
				settled.frame,
				{
					[session]: "ses_live",
					[colour.item.id]: "req_colour",
					[name.item.id]: "req_name",
					[ownerName]: "Ann",
					...(colour.item.anchor?.entryId ? { [colour.item.anchor.entryId]: "tool_live_colour" } : {}),
					...(name.item.anchor?.entryId ? { [name.item.anchor.entryId]: "tool_live_name" } : {}),
				},
				{ subId: "s3", resolvedAt: 1_766_559_000_000 },
			);
		});
	});

	it("delivers verbatim choice and free-text answers to the agent's next request", async () => {
		const freeTextAnswer = "  发布说明 🚀 中文测试  ";
		const script = [
			ask({ question: "Choose release mode", choices: ["Canary", "Blue-Green"], why: "Select rollout strategy" }),
			"Waiting for choice.",
			ask({ question: "Enter release note" }),
			"Waiting for note.",
			"All done.",
		];
		await withPi(script, async ({ ann, ownerName, server }) => {
			const inbox = await ann.sub("inbox.list");
			const { id: session } = await ann.call("sessions.create", { text: "Ask both", title: "Release" });
			const transcript = await ann.sub("transcript.entries", { session });

			// 1. Choice question arrives; wait until agent finishes turn and waits for answer
			const q1 = await inbox.op("upsert_inbox", ({ item }) => item.question === "Choose release mode");
			assert.deepEqual(q1.item.choices, ["Canary", "Blue-Green"]);
			assert.equal(q1.item.canAnswer, true);
			await transcript.op(
				"upsert_entry",
				({ entry }) => entry.role === "assistant" && entry.text === "Waiting for choice.",
			);

			await ann.call("inbox.respond", { id: q1.item.id, decision: "approve", note: "Blue-Green" });
			const h1 = await inbox.op(
				"upsert_history",
				({ item }) => item.id === q1.item.id && item.outcome === "resolved",
			);
			assert.equal(h1.item.by, ownerName);
			assert.equal(h1.item.answer, "Blue-Green");

			// Wait for the agent's next request (q2) triggered by q1's delivered reply
			const q2 = await inbox.op("upsert_inbox", ({ item }) => item.question === "Enter release note");
			assert.equal(q2.item.choices, undefined);
			await transcript.op(
				"upsert_entry",
				({ entry }) => entry.role === "assistant" && entry.text === "Waiting for note.",
			);

			// 2. Answer free-text question with Chinese, emoji, and leading/trailing spaces verbatim
			await ann.call("inbox.respond", { id: q2.item.id, decision: "approve", note: freeTextAnswer });
			const h2 = await inbox.op(
				"upsert_history",
				({ item }) => item.id === q2.item.id && item.outcome === "resolved",
			);
			assert.equal(h2.item.by, ownerName);
			assert.equal(h2.item.answer, freeTextAnswer);

			// Wait for the agent's next request ("All done.") triggered by q2's delivered reply
			await transcript.op("upsert_entry", ({ entry }) => entry.role === "assistant" && entry.text === "All done.");
			if (transcript.snap.run === "busy") {
				await transcript.op("set_run", ({ run }) => run !== "busy");
			}

			// Verify both delivered question replies in the conversation's model messages sent to the agent's next requests
			const modelReplies: string[] = await server.host.root(async (ctx) => {
				const conv = await ctx.get(AgentConversation, { session: session as SessionId, conversation: ROOT_MAIN });
				try {
					assert.ok(conv.view !== undefined, "conversation must expose view");
					const watch = await conv.view.watch(ctx);
					const viewVal = watch.value as ConversationView | null | undefined;
					const entries = viewVal?.entries ?? [];
					void watch.stop();
					return entries
						.filter((e) => e.kind === "pi.things.reply")
						.map((e) => {
							const first = e.model?.[0] as { readonly content?: unknown } | undefined;
							const text =
								typeof first?.content === "string"
									? first.content
									: Array.isArray(first?.content)
										? first.content
												.map((p: { readonly text?: unknown }) =>
													typeof p?.text === "string" ? p.text : "",
												)
												.join("")
										: "";
							return text;
						});
				} finally {
					conv.release();
				}
			}, BACKGROUND_CONTEXT);

			const prefix = "Question status update (JSON): ";
			const parsedReplies = modelReplies
				.filter((text) => text.startsWith(prefix))
				.map(
					(text) =>
						JSON.parse(text.slice(prefix.length)) as {
							request: string;
							status: string;
							answer?: { text: string };
						},
				);
			const reply1 = parsedReplies.find((r) => r.request === q1.item.id);
			const reply2 = parsedReplies.find((r) => r.request === q2.item.id);
			assert.deepEqual(reply1, { request: q1.item.id, status: "resolved", answer: { text: "Blue-Green" } });
			assert.deepEqual(reply2, { request: q2.item.id, status: "resolved", answer: { text: freeTextAnswer } });

			transcript.close();
			inbox.close();
		});
	});

	it("compacts a session once there is something to compact, and measures its context as it goes", async () => {
		await withPi(["Read.", "Read too.", "Both were long."], async ({ ann, join }) => {
			const session = await answered(ann, "Hi");
			assert.match(await ann.refused("invalid", "session.compact", { session }), /nothing to compact/);
			const transcript = await ann.sub("transcript.entries", { session });
			const info = await ann.sub("session.info", { session });
			for (const page of ["first", "second"]) {
				await ann.call("transcript.send", { session, text: `${page} ${"page ".repeat(20_000)}` });
				await transcript.op("upsert_entry", ({ entry }) => entry.role === "user" && entry.text.startsWith(page));
			}
			await transcript.op("upsert_entry", ({ entry }) => entry.text === "Both were long.");
			const full = await info.op("replace_session_info", ({ overview }) => (overview.contextTokens ?? 0) > 55_000);

			const vic = await join("Vic", "viewer");
			await vic.refused("forbidden", "session.compact", { session });
			await ann.refused("invalid_params", "session.compact", { session, instructions: 1 });
			assert.deepEqual(await ann.call("session.compact", { session, instructions: "Keep the names." }), {
				ok: true,
			});
			await transcript.op(
				"upsert_entry",
				({ entry }) => entry.role === "system" && entry.text !== "" && entry.text !== "Context compacted",
			);
			const compacted = (await ann.sub("session.info", { session })).snap.overview;
			assert.ok(compacted.contextTokens !== undefined);
			assert.ok(compacted.contextTokens < full.overview.contextTokens!);
			assert.ok(compacted.tokensUsed! > compacted.contextTokens, "what was used stays used");
		});
	});

	it("renames a session", async () => {
		await withPi(["Hello."], async ({ ann, join }) => {
			const { id: session } = await ann.call("sessions.create", { title: "Draft" });
			const sessions = await ann.sub("sessions.list");
			assert.deepEqual(await ann.call("sessions.rename", { session, title: "  Release notes " }), { ok: true });
			await sessions.op("upsert_session", ({ row }) => row.title === "Release notes");
			await ann.refused("invalid_params", "sessions.rename", { session, title: "  " });
			await ann.refused("invalid_params", "sessions.rename", { session, title: "x".repeat(201) });
			const vic = await join("Vic", "viewer");
			await vic.refused("forbidden", "sessions.rename", { session, title: "Mine" });
		});
	});

	it("says why a run failed", async () => {
		await withPi("no provider", async ({ ann }) => {
			const session = await answered(ann, "Hi");
			const failed = await ann.sub("transcript.entries", { session });
			assert.ok(failed.snap.usage !== undefined && (failed.snap.usage.contextTokens ?? 0) > 0);
			assert.equal(failed.snap.usage.costUsd, 0);
			const names = { [session]: "ses_live", [failed.snap.entries[0]!.id]: "entry_live_1" };
			await matchesFixture("transcript.entries.failed.json", failed.frame, names, {
				subId: "s2",
				createdAt: 1_766_563_100_000,
				contextTokens: 24,
			});
			const models = await ann.sub("models.list", { session });
			assert.deepEqual(models.snap, { session, current: null, canSet: true, providers: [] });
		});
	});

	it("reports committed usage, async models.list billing, and session.dock on a real Pi", async () => {
		await withPi(["First answer.", "Second answer."], async ({ ann }) => {
			const session = await answered(ann, "Hello");
			const transcript = await ann.sub("transcript.entries", { session });
			assert.ok(transcript.snap.usage !== undefined);
			assert.ok((transcript.snap.usage.contextTokens ?? 0) > 0);
			assert.equal(typeof transcript.snap.usage.costUsd, "number");
			const initialContext = transcript.snap.usage.contextTokens!;

			// Send a second message and verify committed usage updates via set_usage.
			await ann.call("transcript.send", { session, text: "Follow-up message for usage check" });
			const nextUsageOp = await transcript.op(
				"set_usage",
				({ usage }) => (usage.contextTokens ?? 0) > initialContext,
			);
			assert.ok((nextUsageOp.usage.contextTokens ?? 0) > initialContext);
			assert.equal(typeof nextUsageOp.usage.costUsd, "number");
			if (nextUsageOp.usage.cacheHitRate !== undefined) {
				assert.ok(nextUsageOp.usage.cacheHitRate >= 0 && nextUsageOp.usage.cacheHitRate <= 1);
			}
			transcript.close();

			// models.list delivers current.billing asynchronously without delaying initial snap.
			const models = await ann.sub("models.list", { session });
			assert.equal(models.snap.current?.billing, undefined);
			const withBilling = await models.op("replace_models", ({ current }) => current?.billing !== undefined);
			assert.equal(withBilling.current?.billing, "api-key");
			models.close();

			// session.dock answers on a real Pi with subagents and elevations counts.
			const dock = await ann.sub("session.dock", { session });
			assert.equal(dock.snap.session, session);
			assert.deepEqual(dock.snap.subagents, { total: 0, running: 0, failed: 0 });
			assert.equal(dock.snap.elevations, 0);
			dock.close();
		});
	});

	it("searches files, sends file mentions without leaking body into entry text, and reports unreadMentions (S6-C C4)", async () => {
		const secretBody = "SECRET_MENTION_FILE_BODY_9911";
		await withPi(["Ready.", "Read it.", "Missing file noted."], async ({ ann }) => {
			const session = await answered(ann, "Hello");
			const folder = await folderOf(ann, session);
			await mkdir(join(folder, "src"), { recursive: true });
			await writeFile(join(folder, "notes.txt"), `${secretBody}\n`);
			await writeFile(join(folder, "src", "main.odin"), "package main\n");
			await writeFile(join(folder, "gone.txt"), "will be removed\n");

			// 1. Search finds both files and directories; verify fixture with sanitized machine & folder path.
			const searchAllFrame = await ann.tryCall("files.search", { session, query: "" });
			assert.equal(searchAllFrame.kind, "result", `${searchAllFrame.code} ${searchAllFrame.message}`);
			const searchAll = searchAllFrame.data as {
				readonly files: readonly {
					readonly label: string;
					readonly machine: string;
					readonly path: string;
					readonly kind: "file" | "directory";
				}[];
			};
			const notesItem = searchAll.files.find((f) => f.label === "notes.txt");
			const srcDir = searchAll.files.find((f) => f.label === "src/" && f.kind === "directory");
			const goneItem = searchAll.files.find((f) => f.label === "gone.txt");
			assert.ok(notesItem !== undefined, `expected notes.txt in ${JSON.stringify(searchAll.files)}`);
			assert.ok(srcDir !== undefined, `expected src/ directory in ${JSON.stringify(searchAll.files)}`);
			assert.ok(goneItem !== undefined, `expected gone.txt in ${JSON.stringify(searchAll.files)}`);
			assert.equal(notesItem.path, join(folder, "notes.txt"));
			assert.equal(srcDir.path, join(folder, "src"));

			await matchesFixture(
				"files.search.json",
				searchAllFrame,
				{
					[folder]: "/work",
					[notesItem.machine]: "mach_live",
				},
				{ callId: "c1" },
			);

			// 2. Send a message mentioning an existing file: entry text stays verbatim, no file body, no unreadMentions.
			const transcript = await ann.sub("transcript.entries", { session });
			const msg1 = "Please check @notes.txt today";
			const at1 = msg1.indexOf("@notes.txt");
			assert.deepEqual(
				await ann.call("transcript.send", {
					session,
					text: msg1,
					mentions: [{ at: at1, label: notesItem.label, machine: notesItem.machine, path: notesItem.path }],
				}),
				{ ok: true },
			);
			const u1 = await transcript.op("upsert_entry", ({ entry }) => entry.role === "user" && entry.text === msg1);
			assert.equal(u1.entry.text, msg1);
			assert.ok(!u1.entry.text.includes(secretBody));
			assert.equal(u1.entry.unreadMentions, undefined);
			await transcript.op("upsert_entry", ({ entry }) => entry.role === "assistant" && entry.text === "Read it.");
			await transcript.op("set_run", ({ run }) => run === "idle");
			transcript.close();

			// 3. Delete gone.txt and mention it: entry carries unreadMentions: ["gone.txt"].
			await unlink(join(folder, "gone.txt"));
			const t2 = await ann.sub("transcript.entries", { session });
			const msg2 = "Also inspect @gone.txt please";
			const at2 = msg2.indexOf("@gone.txt");
			assert.deepEqual(
				await ann.call("transcript.send", {
					session,
					text: msg2,
					mentions: [{ at: at2, label: goneItem.label, machine: goneItem.machine, path: goneItem.path }],
				}),
				{ ok: true },
			);
			const u2 = await t2.op("upsert_entry", ({ entry }) => entry.role === "user" && entry.text === msg2);
			assert.deepEqual(u2.entry.unreadMentions, ["gone.txt"]);
			await t2.op("upsert_entry", ({ entry }) => entry.role === "assistant" && entry.text === "Missing file noted.");
			await t2.op("set_run", ({ run }) => run === "idle");
			t2.close();

			const fresh = await ann.sub("transcript.entries", { session });
			assert.equal(fresh.snap.run, "idle");
			const names: Record<string, string> = { [session]: "ses_live" };
			fresh.snap.entries.forEach(({ id }, i) => {
				names[id] = `entry_live_${i + 1}`;
			});
			await matchesFixture("transcript.entries.mentions.json", fresh.frame, names, {
				subId: "s2",
				createdAt: 1_766_563_100_000,
				contextTokens: 320,
				cacheHitRate: 0.5,
			});
			fresh.close();
		});
	});
});
