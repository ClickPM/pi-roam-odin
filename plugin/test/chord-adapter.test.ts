// Integration tests for `plugin/server.ts` (`OdinBridge.ticket` & `/x/clickpm.odin/stream`)
// and `createChordStreamBackend` (`plugin/stream.ts`): verifies principal enforcement, ticket
// minting via `SignIns.urlToken` (never `owner-link`), all 7 subscription topics, all 6 RPC
// calls, and zero leaked Chord references on `unsub` / disconnect.

import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
	ArchivedList,
	BACKGROUND_CONTEXT,
	ChordError,
	type Contract,
	type Ctx,
	type FacetHost,
	type FacetSelf,
	forbidden,
	ManagedThingsList,
	MyMarks,
	type PiRoamPrincipal,
	PluginError,
	Question,
	type Reference,
	Request,
	RequestInbox,
	ThingsList,
	Workspace,
} from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import { ControlPlugins } from "@earendil-works/pi-roam/v1/control";
import { Machines } from "@earendil-works/pi-roam/v1/environments";
import { Files, FolderListing } from "@earendil-works/pi-roam/v1/files";
import { INPUT_ENTRY } from "@earendil-works/pi-roam/v1/harness";
import { MyPreferences } from "@earendil-works/pi-roam/v1/preferences";
import { ModelProvider, type ProviderId, SessionModels } from "@earendil-works/pi-roam/v1/providers";
import type { InterfaceHolder, Things } from "@earendil-works/pi-roam/v1/server";
import type { MachineKeep } from "@earendil-works/pi-roam/v1/server/environments";
import {
	AgentConversation,
	AgentKind,
	ConversationChoice,
	SessionWorkspace,
} from "@earendil-works/pi-roam/v1/sessions";
import { Vcs } from "@earendil-works/pi-roam/v1/vcs";
import { OdinBridge, STREAM_ROUTE } from "../contract.ts";
import type {
	GitDiffSnap,
	GitStatusSnap,
	HomeOverviewSnap,
	InboxListSnap,
	ModelsListSnap,
	PreferencesSnap,
	SessionInfoSnap,
	SettingsOverviewSnap,
	StreamOp,
} from "../protocol.ts";
import serverFacet from "../server.ts";
import { createChordStreamBackend, FILES_READ_MAX_BYTES } from "../stream.ts";

class FakeWatch<T> {
	value: T;
	stopped = false;
	#listener:
		| ((
				call: { readonly kind: "value"; readonly value: T } | { readonly kind: "failed"; readonly error: unknown },
		  ) => Promise<void>)
		| undefined;
	readonly #closed = Promise.withResolvers<{
		readonly kind: "stopped" | "ended" | "failed";
		readonly error?: unknown;
	}>();

	constructor(initial: T) {
		this.value = initial;
	}

	get closed(): Promise<{ readonly kind: "stopped" | "ended" | "failed"; readonly error?: unknown }> {
		return this.#closed.promise;
	}

	start(
		listener: (
			call: { readonly kind: "value"; readonly value: T } | { readonly kind: "failed"; readonly error: unknown },
		) => Promise<void>,
	): void {
		this.#listener = listener;
	}

	async push(next: T): Promise<void> {
		this.value = next;
		await this.#listener?.({ kind: "value", value: next });
	}

	async fail(error: unknown): Promise<void> {
		await this.#listener?.({ kind: "failed", error });
	}

	end(
		end: { readonly kind: "ended" } | { readonly kind: "failed"; readonly error: unknown } = { kind: "ended" },
	): void {
		if (this.stopped) return;
		this.stopped = true;
		this.#listener = undefined;
		this.#closed.resolve(end);
	}

	async stop(): Promise<{ readonly kind: "stopped" }> {
		if (!this.stopped) {
			this.stopped = true;
			this.#listener = undefined;
			this.#closed.resolve({ kind: "stopped" });
		}
		return { kind: "stopped" };
	}
}

function makeWatchable<T>(initial: T) {
	const watches: FakeWatch<T>[] = [];
	let current = initial;
	return {
		get value(): T {
			return current;
		},
		watches,
		async watch(context?: { readonly abortSignal?: AbortSignal }) {
			const w = new FakeWatch(current);
			watches.push(w);
			const sig = context?.abortSignal;
			if (sig !== undefined) {
				if (sig.aborted) {
					w.end({ kind: "ended" });
				} else {
					sig.addEventListener("abort", () => w.end({ kind: "ended" }), { once: true });
				}
			}
			return w;
		},
		async update(next: T) {
			current = next;
			for (const w of watches) {
				if (!w.stopped) await w.push(next);
			}
		},
		async fail(error: unknown) {
			for (const w of watches) {
				if (!w.stopped) await w.fail(error);
			}
		},
		end(end: { readonly kind: "ended" } | { readonly kind: "failed"; readonly error: unknown } = { kind: "ended" }) {
			for (const w of watches) {
				if (!w.stopped) w.end(end);
			}
		},
	};
}

describe("OdinBridge.ticket & STREAM_ROUTE", () => {
	it("mints single-use 60s stream tickets bound to ctx.principal.signIn on /x/clickpm.odin/stream", async () => {
		assert.equal(STREAM_ROUTE, "/x/clickpm.odin/stream");

		let servedFactory: ((...args: unknown[]) => unknown) | undefined;
		const urlTokenCalls: unknown[] = [];

		const host: FacetHost<PiRoamPrincipal> = {
			serve: (Type: { readonly name: string }, impl: unknown) => {
				if (Type.name === OdinBridge.name) {
					servedFactory = impl as (...args: unknown[]) => unknown;
				}
			},
			references: () => {
				throw new Error("unused");
			},
			principalKey: () => "pk",
		};
		const facetSelf: FacetSelf = { contribute: () => {} };

		serverFacet.setup(host, facetSelf);
		assert.ok(servedFactory !== undefined, "Expected OdinBridge to be served");

		const objectSelf = {
			get: () => ({
				urlToken: async (args: unknown) => {
					urlTokenCalls.push(args);
					return { url: "/x/clickpm.odin/stream?pi-roam-token=once_tok_1" };
				},
			}),
		};
		const instance = servedFactory({}, { kind: "person", person: "per_1", name: "Alice" }, {}, objectSelf) as {
			ticket: (args: Record<string, never>, ctx: Ctx<PiRoamPrincipal>) => Promise<{ url: string }>;
		};

		// Rejects missing signIn or non-person principal.
		await assert.rejects(
			instance.ticket({}, {
				...BACKGROUND_CONTEXT,
				principal: { kind: "person", person: "per_1", name: "Alice" },
			} as unknown as Ctx<PiRoamPrincipal>),
		);

		// Mints single-use ticket for signed-in person.
		const res = await instance.ticket({}, {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_99" },
		} as unknown as Ctx<PiRoamPrincipal>);

		assert.equal(res.url, "/x/clickpm.odin/stream?pi-roam-token=once_tok_1");
		assert.deepEqual(urlTokenCalls, [{ signIn: "si_99", path: "/x/clickpm.odin/stream", lasts: "once" }]);
	});
});

describe("createChordStreamBackend principal wiring & zero-leak teardown", () => {
	it("wires all 7 subscription topics, all 6 RPC calls, and releases every Chord reference on unsub", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		const rootChildren = makeWatchable({
			rows: [
				{
					workspace: "proj_1",
					kind: Project.name,
					name: "Odin Engine",
					leaf: false,
					presence: { kind: "present" },
				},
				{
					workspace: "ses_1",
					kind: SessionWorkspace.name,
					name: "Fix titlebar",
					leaf: true,
					presence: {
						kind: "present",
						touchedAt: 5000,
						attention: "none",
						summary: { run: "idle", busy: 0, answeredAt: 4000, main: "1" },
						access: { private: false, count: 0 },
						marks: { "pi.coding.pinned": true, "pi.sessions.read-at": 3000 },
					},
				},
			],
		});
		const projChildren = makeWatchable({ rows: [] });
		const archivedRows = makeWatchable({
			rows: [
				{
					workspace: "ses_arch",
					kind: SessionWorkspace.name,
					name: "Old spike",
					parent: "ws_root",
					archivedAt: 1000,
				},
			],
		});
		const inboxRevision = makeWatchable("rev_1");
		const managedThings = makeWatchable({
			rows: [
				{
					thing: "th_1",
					kind: "pi.providers.anthropic",
					name: "Anthropic",
					hidden: false,
					available: true,
					blocked: null,
				},
			],
		});

		const submittedMessages: unknown[] = [];
		let abortedRuns = 0;
		const markWrites: unknown[] = [];
		const archiveWrites: unknown[] = [];
		const requestAnswers: unknown[] = [];
		const requestDeclines: unknown[] = [];

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name: {
						const wsId = (params.workspace as string) || "ws_root";
						if (wsId === "proj_1") {
							return trackRef(
								{
									info: makeWatchable({
										present: true,
										workspace: "proj_1",
										name: "Odin Engine",
										parent: "ws_root",
									}),
									children: projChildren,
									makeWorkspace: async () => ({ workspace: "ses_created" }),
									archiveWorkspace: async (args: unknown) => {
										archiveWrites.push({ on: "proj_1", args });
										return { archived: true };
									},
								},
								["present", "make", "move"],
							);
						}
						if (wsId === "ses_1") {
							return trackRef(
								{
									info: makeWatchable({
										present: true,
										workspace: "ses_1",
										name: "Fix titlebar",
										parent: "proj_1",
									}),
									children: makeWatchable({ rows: [] }),
									activity: makeWatchable({
										touchedAt: 5000,
										attention: "none",
										summary: { run: "idle", main: "1" },
									}),
								},
								["present"],
							);
						}
						if (wsId === "ses_arch") {
							throw forbidden("Archived workspace");
						}
						return trackRef(
							{
								info: makeWatchable({ present: true, workspace: "ws_root", name: "Click Pi", parent: null }),
								children: rootChildren,
								makeWorkspace: async () => ({ workspace: "ses_created" }),
								archiveWorkspace: async (args: unknown) => {
									archiveWrites.push({ on: "ws_root", args });
									return { archived: false };
								},
							},
							["present", "make", "move"],
						);
					}
					case ArchivedList.name:
						return trackRef({ list: archivedRows, more: async () => null });
					case AgentConversation.name:
						return trackRef(
							{
								view: makeWatchable({
									conversation: { id: 1 },
									entries: [],
									docs: {},
								}),
								submit: async (args: unknown) => {
									submittedMessages.push(args);
									return null;
								},
								abort: async () => {
									abortedRuns++;
									return null;
								},
							},
							["read", "send", "stop"],
						);
					case RequestInbox.name:
						return trackRef({
							revision: inboxRevision,
							count: async () => 1,
							actionablePage: async () => ({
								rows: [
									{
										request: "req_1",
										type: Question.name,
										workspace: "ses_1",
										place: "Fix titlebar",
										why: "Need confirmation",
										description: "Deploy to staging?",
										raisedAt: 9000,
									},
								],
							}),
						});
					case Request.name:
						return trackRef(
							{
								read: async () => ({
									request: "req_1",
									type: Question.name,
									workspace: "ses_1",
									input: { question: "Deploy?", choices: ["Yes", "No"] },
								}),
								answer: async (args: unknown) => {
									requestAnswers.push(args);
									return null;
								},
								decline: async (args: unknown) => {
									requestDeclines.push(args);
									return null;
								},
							},
							["view", "respond"],
						);
					case MyMarks.name:
						return trackRef({
							set: async (args: unknown) => {
								markWrites.push(args);
								return null;
							},
						});
					case ManagedThingsList.name:
						return trackRef({ list: managedThings });
					case ControlPlugins.name:
						throw forbidden("Not owner");
					case ThingsList.name:
						return trackRef({
							list: makeWatchable({
								rows: [{ thing: "ag_1", kind: AgentKind.name, implements: "" }],
							}),
						});
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case FolderListing.name:
						return trackRef({
							entries: makeWatchable({
								rows: [
									{ name: "src", path: "/repo/src", kind: "directory", size: 0, modified: 1, bucket: 0 },
									{
										name: "README.md",
										path: "/repo/README.md",
										kind: "file",
										size: 420,
										modified: 1,
										bucket: 1,
									},
								],
							}),
							status: makeWatchable({ kind: "read", count: 2 }),
							refresh: async () => null,
						});
					case Vcs.name:
						return trackRef({
							stack: async () => ({
								kind: "repository",
								stack: {
									root: "/repo",
									backend: "git",
									branch: "feat/p1-plugin-stream",
									base: { name: "main", revision: "abc" },
									revisions: [
										{ revision: "working", kind: "working", short: "", title: "", author: "", at: 1 },
									],
									cut: false,
								},
							}),
							files: async () => ({
								files: [
									{ path: "plugin/server.ts", status: "modified", additions: 50, deletions: 5, binary: false },
								],
								folders: [],
								cut: false,
							}),
						});
					case Machines.name:
						return trackRef({ machines: makeWatchable({ rows: [] }) });
					default:
						throw forbidden(`Unhandled contract in mock: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Fallback Pi",
		});

		const abort = new AbortController();
		const hello = await backend.hello(abort.signal);
		assert.deepEqual(hello, { piName: "Click Pi", rootWorkspace: "ws_root", userName: "Alice" });
		assert.equal(openRefs, 0, "hello must release its temporary Workspace ref");

		// Subscribe all 7 topics and verify their initial snapshots, then dispose and verify openRefs === 0!
		const snaps: Record<string, unknown> = {};
		const cleanups: Array<() => void> = [];
		const subTopics: Array<[string, Record<string, unknown>]> = [
			["sessions.list", { workspace: "root" }],
			["transcript.entries", { session: "ses_1" }],
			["inbox.list", {}],
			["files.tree", { session: "ses_1" }],
			["git.status", { session: "ses_1" }],
			["terminals.list", { session: "ses_1" }],
			["settings.overview", {}],
		];
		for (const [idx, [topic, params]] of subTopics.entries()) {
			const cleanup = await backend.subscribe(
				`sub_${idx}`,
				topic as never,
				params as never,
				{
					emitSnap: (data) => {
						snaps[topic] = data;
					},
					emitOps: () => {},
					emitError: (code, msg) => {
						throw new Error(`Unexpected sub error on ${topic}: ${code} ${msg}`);
					},
				},
				abort.signal,
			);
			cleanups.push(cleanup);
		}

		assert.equal((snaps["sessions.list"] as { projects: unknown[] }).projects.length, 1);
		assert.equal((snaps["sessions.list"] as { rows: Array<{ unread?: boolean; pinned?: boolean }> }).rows.length, 2);
		const liveRow = (
			snaps["sessions.list"] as { rows: Array<{ id: string; unread?: boolean; pinned?: boolean }> }
		).rows.find((r) => r.id === "ses_1");
		assert.equal(liveRow?.pinned, true);
		assert.equal(liveRow?.unread, true);
		assert.equal((snaps["inbox.list"] as { unreadCount: number }).unreadCount, 1);
		assert.equal((snaps["files.tree"] as { entries: unknown[] }).entries.length, 2);
		assert.equal((snaps["git.status"] as { branch?: string }).branch, "feat/p1-plugin-stream");
		assert.deepEqual(snaps["terminals.list"], { session: "ses_1", state: "unavailable", rows: [] });
		assert.equal((snaps["settings.overview"] as { things: unknown[] }).things.length, 1);

		for (const fn of cleanups) fn();
		assert.equal(openRefs, 0, "Every subscription must release all Chord references on unsub");

		// Execute all 6 RPC calls and verify 0 leaked references.
		await backend.call("transcript.send", { session: "ses_1", text: "Ship it", mode: "chat" }, abort.signal);
		assert.equal((submittedMessages[0] as { to?: string; whenBusy: string }).to, "people");
		assert.equal((submittedMessages[0] as { whenBusy: string }).whenBusy, "followUp");

		await backend.call("transcript.stop", { session: "ses_1" }, abort.signal);
		assert.equal(abortedRuns, 1);

		const created = await backend.call(
			"sessions.create",
			{ projectId: "proj_1", title: "Phase 1", text: "Hello" },
			abort.signal,
		);
		assert.deepEqual(created, {
			id: "ses_created",
			route: "/w/ws_root/proj_1/ses_created?app=pi.coding.app",
		});

		await backend.call("sessions.pin", { session: "ses_1", pinned: true }, abort.signal);
		assert.equal((markWrites[0] as { mark: string }).mark, "pi.coding.pinned");

		await backend.call("sessions.archive", { session: "ses_1", archived: true }, abort.signal);
		await backend.call("sessions.archive", { session: "ses_arch", archived: false }, abort.signal);
		assert.equal(archiveWrites.length, 2);

		await backend.call("inbox.respond", { id: "req_1", decision: "approve", note: "Yes" }, abort.signal);
		assert.deepEqual(requestAnswers[0], { answer: { text: "Yes" } });

		await backend.call("inbox.respond", { id: "req_1", decision: "reject", note: "Not now" }, abort.signal);
		assert.deepEqual(requestDeclines[0], { why: "Not now" });

		assert.equal(openRefs, 0, "Every RPC call must release all Chord references");
	});

	it("wires all Phase 3 §2.4 topics & RPC methods with binary/size guards, owner checks, deprecated inbox.undo, and zero leaked refs", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		const currentTime = 100_000;
		let isOwner = true;
		let applyCalls = 0;
		const switchCalls: unknown[] = [];

		let actionableInboxRows = [
			{
				request: "req_1",
				type: Question.name,
				workspace: "ses_1",
				place: "Phase 3",
				why: "Approve rollout?",
				description: "Rollout bridge",
				raisedAt: 90_000,
				outcome: null,
			},
		];
		let closedInboxRows: Array<Record<string, unknown>> = [];
		const inboxRevision = makeWatchable("rev_1");

		const sessionActivity = makeWatchable({
			touchedAt: 1000,
			attention: "none",
			summary: { run: "idle", main: "1" },
		});
		const rootInfo = makeWatchable({ present: true, workspace: "ws_root", name: "Mac mini Pi", parent: null });
		const globalThingsList = makeWatchable({
			rows: [
				{
					thing: "th_dev",
					kind: "pi.environments.this-device",
					implements: "pi.environments.machine",
					name: "This device",
					hidden: false,
					available: true,
					letIn: true,
					blocked: null,
				},
			],
		});
		const managedThings = makeWatchable({
			rows: [
				{
					thing: "prov_anthropic",
					kind: "pi.providers.anthropic",
					implements: ModelProvider.name,
					name: "Anthropic",
					hidden: false,
					available: true,
					blocked: null,
				},
			],
		});
		const pluginRows = makeWatchable({
			rows: [
				{
					plugin: "clickpm.odin",
					root: "/plugins",
					origin: "yours",
					rootRequired: false,
					manifest: { name: "clickpm.odin", title: "Odin Remastered bridge" },
					warnings: 0,
					needs: 0,
					state: { kind: "changed" },
					switch: { kind: "free", on: true, from: "app" },
				},
				{
					plugin: "pi.coding",
					root: "/builtin",
					origin: "earendil",
					rootRequired: true,
					manifest: { name: "pi.coding", title: "Coding" },
					warnings: 0,
					needs: 0,
					state: { kind: "loaded" },
					switch: { kind: "required", why: { kind: "base" } },
				},
			],
		});
		const toApplyCount = makeWatchable(1);
		const lastApplyRecord = makeWatchable<unknown>(null);
		const failingPlugins = makeWatchable({
			rows: [{ plugin: "clickpm.odin", hostKey: "server", host: { kind: "server" }, lines: ["warn: stale build"] }],
		});

		const keptTerminals: Array<{ id: string; tag: unknown; exitCode: number | null }> = [];
		let detachedCount = 0;

		const fakeFileMap = new Map<
			string,
			{ kind: "text"; text: string; size: number } | { kind: "download"; size: number }
		>([
			["/repo/src/main.ts", { kind: "text", text: "export const ok = true;\n", size: 24 }],
			["/repo/assets/logo.png", { kind: "download", size: 4096 }],
			["/repo/raw.bin", { kind: "text", text: "ABC\0DEF", size: 7 }],
			[
				"/repo/huge.txt",
				{ kind: "text", text: "x".repeat(FILES_READ_MAX_BYTES + 10_000), size: FILES_READ_MAX_BYTES + 10_000 },
			],
		]);

		let patchText = [
			"diff --git a/plugin/stream.ts b/plugin/stream.ts",
			"--- a/plugin/stream.ts",
			"+++ b/plugin/stream.ts",
			"@@ -1,2 +1,3 @@",
			" line1",
			"-line2",
			"+line2-updated",
			"+line3",
		].join("\n");

		const convView = makeWatchable({
			conversation: { id: 1 },
			entries: [
				{
					id: 1,
					conversationId: 1,
					kind: "pi.system",
					model: [{ role: "system", content: "System prompt text", timestamp: 100 }],
				},
				{
					id: 2,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							model: "claude-opus-4-6",
							durationMs: 310,
							stopReason: "stop",
							usage: {
								input: 1000,
								output: 250,
								cacheRead: 0,
								cacheWrite: 0,
								totalTokens: 1250,
								cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
							},
							content: [{ type: "text", text: "Ready." }],
							timestamp: 200,
						},
					],
				},
			],
			docs: {
				"pi.usage": {
					models: {
						"anthropic/claude-opus-4-6": {
							input: 1000,
							output: 250,
							cacheRead: 0,
							cacheWrite: 0,
							totalTokens: 1250,
							cost: { input: 0.01, output: 0.02, cacheRead: 0, cacheWrite: 0, total: 0.03 },
						},
					},
					tools: {},
				},
				"pi.live": {
					run: { taskId: 5, inputs: [1], turns: 1 },
					tools: [],
				},
			},
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name: {
						const wsId = (params.workspace as string) || "ws_root";
						if (wsId === "ses_1") {
							return trackRef(
								{
									info: makeWatchable({
										present: true,
										workspace: "ses_1",
										name: "Phase 3",
										parent: "ws_root",
									}),
									activity: sessionActivity,
								},
								["present"],
							);
						}
						return trackRef({ info: rootInfo }, ["present"]);
					}
					case RequestInbox.name:
						return trackRef({
							revision: inboxRevision,
							count: async () => actionableInboxRows.length,
							actionablePage: async () => ({ rows: actionableInboxRows }),
							page: async (args: { closed: boolean }) => ({
								rows: args.closed ? closedInboxRows : actionableInboxRows,
							}),
						});
					case Request.name: {
						const reqId = params.request as string;
						const base: Record<string, unknown> = {
							read: async () => ({
								request: reqId,
								type: Question.name,
								workspace: "ses_1",
								input: { question: "Approve?", choices: ["Yes", "No"] },
								outcome:
									reqId === "req_old" ? { request: reqId, kind: "declined", at: currentTime - 10_000 } : null,
							}),
							answer: async () => {
								actionableInboxRows = [];
								closedInboxRows = [
									{
										request: reqId,
										type: Question.name,
										workspace: "ses_1",
										place: "Phase 3",
										why: "Approve rollout?",
										description: "Rollout bridge",
										raisedAt: 90_000,
										outcome: { request: reqId, kind: "resolved", at: currentTime },
									},
								];
								return null;
							},
							decline: async () => {
								actionableInboxRows = [];
								closedInboxRows = [
									{
										request: reqId,
										type: Question.name,
										workspace: "ses_1",
										place: "Phase 3",
										why: "Approve rollout?",
										description: "Rollout bridge",
										raisedAt: 90_000,
										outcome: { request: reqId, kind: "declined", at: currentTime },
									},
								];
								return null;
							},
						};
						return trackRef(base, ["view", "respond"]);
					}
					case ThingsList.name: {
						if (params.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({
									rows: [{ thing: "ag_1", kind: AgentKind.name, implements: "", name: "Agent" }],
								}),
							});
						}
						if (params.kind === "") {
							return trackRef({ list: globalThingsList });
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					}
					case AgentKind.contract.name:
						return trackRef({
							model: makeWatchable({ provider: "prov_anthropic", model: "claude-opus-4-6", thinking: "high" }),
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
							subagents: makeWatchable({
								rows: [
									{
										conversation: "2",
										name: "Track 2 Verifier",
										model: null,
										location: null,
										run: { kind: "busy" },
										lastActivityAt: 100,
										forked: false,
									},
								],
							}),
						});
					case AgentConversation.name:
						return trackRef({ view: convView }, ["read", "send", "stop"]);
					case Vcs.name:
						return trackRef({
							stack: async () => ({
								kind: "repository",
								stack: {
									root: "/repo",
									backend: "git",
									branch: "feat/p3-plugin-full",
									base: { name: "main", revision: "90363a5" },
									revisions: [
										{
											revision: "working",
											kind: "working",
											short: "",
											title: "",
											author: "Alice",
											at: 50_000,
										},
										{
											revision: "abc123456789",
											kind: "commit",
											short: "abc1234",
											title: "Add §2.4 stream topics",
											author: "Alice",
											at: 49_000,
										},
									],
									cut: false,
								},
							}),
							files: async () => ({
								files: [
									{ path: "plugin/stream.ts", status: "modified", additions: 2, deletions: 1, binary: false },
								],
								folders: [],
								cut: false,
							}),
							patch: async () => ({ text: patchText, cut: false }),
						});
					case Files.name:
						return trackRef({
							read: async ({ path }: { path: string }) => {
								const found = fakeFileMap.get(path);
								if (found === undefined) throw forbidden(`Missing mock file: ${path}`);
								return found;
							},
						});
					case Machines.name:
						return trackRef({
							machines: makeWatchable({
								rows: [{ machine: "mach_1", access: "use" }],
							}),
						});
					case ManagedThingsList.name:
						return trackRef({ list: managedThings });
					case SessionModels.name:
						return trackRef(
							{
								complete: makeWatchable(true),
								listed: makeWatchable({ rows: [{ provider: "prov_anthropic", name: "Anthropic", at: 0 }] }),
								list: async () => [
									{
										provider: "prov_anthropic",
										name: "Anthropic",
										providerName: "Anthropic",
										models: [
											{
												model: "claude-opus-4-6",
												name: "Claude Opus 4.6",
												reasoning: true,
												contextWindow: 200_000,
												cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
											},
											{
												model: "claude-sonnet-4-6",
												name: "Claude Sonnet 4.6",
												reasoning: true,
												contextWindow: 200_000,
												cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
											},
										],
									},
								],
							},
							["worker"],
						);
					case ControlPlugins.name: {
						if (!isOwner) throw forbidden("Owner only");
						return trackRef({
							plugins: pluginRows,
							toApply: toApplyCount,
							lastApply: lastApplyRecord,
							failing: failingPlugins,
							switch: async (req: { plugins: string[]; on: boolean }) => {
								switchCalls.push(req);
								if (req.plugins[0] === "pi.coding") {
									return {
										kind: "refused",
										refusals: [{ kind: "required", plugin: "pi.coding", why: { kind: "base" } }],
									};
								}
								await toApplyCount.update(2);
								return { kind: "delivered", switched: [], sources: [], record: null, states: [] };
							},
							apply: async () => {
								applyCalls++;
								await toApplyCount.update(0);
								await lastApplyRecord.update({
									seq: 1,
									appliedAt: Date.now(),
									steps: [],
									stopped: null,
									restartNeeded: [],
									comparison: { kind: "compared" },
								});
								return { seq: 1 };
							},
						});
					}
					default:
						throw forbidden(`Unhandled contract in Phase 3 mock: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const fakeKeep: MachineKeep = {
			reach: async () =>
				({
					home: "/Users/alice",
					platform: "posix",
					terminals: {
						list: async () => keptTerminals,
						open: async (opts: { keep?: { tag?: unknown } }) => {
							const keptId = `kept_${keptTerminals.length + 1}`;
							keptTerminals.push({ id: keptId, tag: opts.keep?.tag, exitCode: null });
							return {
								kept: keptId,
								detach: () => {
									detachedCount++;
								},
							};
						},
						close: async (_scope: string, id: string) => {
							const idx = keptTerminals.findIndex((t) => t.id === id);
							if (idx >= 0) keptTerminals.splice(idx, 1);
						},
					},
				}) as never,
			status: () => "ready",
		};

		const providerInfoWatch = makeWatchable({
			providerType: "anthropic",
			providerName: "Anthropic",
			method: "api_key" as const,
			status: "signedIn" as const,
			catalog: { kind: "listed" as const },
		});

		const backend = createChordStreamBackend(mockCtx, {
			things: {
				pi: async () => "ws_root",
				answerOf: async () => ({
					thing: "mach_1",
					kind: "pi.environments.this-device",
					implements: "pi.environments.machine",
					ticks: ["use"],
				}),
			} as unknown as Reference<typeof Things>,
			asModelProvider: (async () => trackRef({ info: providerInfoWatch }) as never) as InterfaceHolder<
				typeof ModelProvider
			>,
			serverCtx: () => mockCtx,
			machineKeep: () => fakeKeep,
			fallbackPiName: () => "Fallback Pi",
		});

		const abort = new AbortController();

		// 1. Extended `inbox.list` (`history` + `upsert_history`) + `inbox.undo` (5s window & error guards)
		let inboxSnap: InboxListSnap | undefined;
		const inboxOps: StreamOp[] = [];
		const unsubInbox = await backend.subscribe(
			"s_inbox",
			"inbox.list",
			{},
			{
				emitSnap: (d) => {
					inboxSnap = d;
				},
				emitOps: (ops) => inboxOps.push(...ops),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(inboxSnap?.waiting.length, 1);
		assert.deepEqual(inboxSnap?.history, []);

		await backend.call("inbox.respond", { id: "req_1", decision: "reject", note: "Wait" }, abort.signal);
		await inboxRevision.update("rev_2");
		assert.ok(inboxOps.some((op) => op.op === "remove_inbox" && op.id === "req_1"));
		assert.ok(
			inboxOps.some((op) => op.op === "upsert_history" && op.item.id === "req_1" && op.item.decision === "rejected"),
		);

		// Deprecated `inbox.undo` always returns `unavailable`.
		await assert.rejects(
			backend.call("inbox.undo", { id: "req_1" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "unavailable",
		);
		unsubInbox();

		// 2. `git.diff` topic + live `replace_diff` update
		let diffSnap: GitDiffSnap | undefined;
		const diffOps: StreamOp[] = [];
		const unsubDiff = await backend.subscribe(
			"s_diff",
			"git.diff",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					diffSnap = d;
				},
				emitOps: (ops) => diffOps.push(...ops),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(diffSnap?.branch, "feat/p3-plugin-full");
		assert.equal(diffSnap?.baseBranch, "main");
		assert.equal(diffSnap?.path, "plugin/stream.ts");
		assert.equal(diffSnap?.commits.length, 2);
		assert.equal(diffSnap?.hunks.length, 1);
		assert.equal(diffSnap?.hunks[0]?.lines.filter((l) => l.kind === "add").length, 2);

		patchText = patchText.replace("+line3", "+line3-v2");
		await sessionActivity.update({ touchedAt: 2000, attention: "none", summary: { run: "idle", main: "1" } });
		assert.ok(diffOps.some((op) => op.op === "replace_diff"));
		unsubDiff();

		// 3. `session.info` topic (R2: initial snap does not wait on model facts; tokensLimit arrives in replace_session_info)
		let infoSnap: SessionInfoSnap | undefined;
		const infoInitOps: StreamOp[] = [];
		const unsubInfo = await backend.subscribe(
			"s_info",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					infoSnap = d;
				},
				emitOps: (o) => infoInitOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 10));
		const lastInfoOp = infoInitOps.at(-1);
		const settledInfo =
			lastInfoOp?.op === "replace_session_info"
				? {
						session: "ses_1",
						overview: lastInfoOp.overview,
						trace: lastInfoOp.trace,
						prompt: lastInfoOp.prompt,
						tasks: lastInfoOp.tasks,
					}
				: infoSnap;
		assert.equal(settledInfo?.overview.model, "claude-opus-4-6");
		assert.equal(settledInfo?.overview.thinking, "high");
		assert.equal(settledInfo?.overview.tokensUsed, 1250);
		assert.equal(settledInfo?.overview.tokensLimit, 200_000);
		assert.equal(settledInfo?.overview.costUsd, 0.03);
		assert.equal(settledInfo?.overview.workingDir, "/repo");
		assert.equal(settledInfo?.overview.branch, "feat/p3-plugin-full");
		assert.equal(settledInfo?.prompt, "System prompt text");
		assert.equal(settledInfo?.trace.length, 1);
		assert.equal(settledInfo?.tasks.length, 2);
		unsubInfo();

		// 4. `home.overview` topic
		let homeSnap: HomeOverviewSnap | undefined;
		const homeOps: StreamOp[] = [];
		const unsubHome = await backend.subscribe(
			"s_home",
			"home.overview",
			{},
			{
				emitSnap: (d) => {
					homeSnap = d;
				},
				emitOps: (ops) => homeOps.push(...ops),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(homeSnap?.piName, "Mac mini Pi");
		assert.ok((homeSnap?.apps.length ?? 0) >= 3);
		assert.equal(homeSnap?.apps.find((a) => a.id === "pi.chrome.inbox")?.route, "/-/~inbox?app=pi.coding.app");
		assert.equal(homeSnap?.apps.find((a) => a.id === "pi.chrome.settings")?.route, "/at/w/ws_root/settings");
		assert.equal(homeSnap?.globalThings.length, 1);
		await rootInfo.update({ present: true, workspace: "ws_root", name: "Renamed Pi", parent: null });
		assert.ok(homeOps.some((op) => op.op === "replace_home" && op.piName === "Renamed Pi"));
		unsubHome();

		// 5. Extended `settings.overview` (`plugins`, `providers`) + owner-only RPCs
		let settingsSnap: SettingsOverviewSnap | undefined;
		const unsubSettings = await backend.subscribe(
			"s_settings",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					settingsSnap = d;
				},
				emitOps: (ops) => {
					for (const op of ops) {
						if (op.op === "replace_settings") {
							const { op: _op, ...rest } = op;
							settingsSnap = rest;
						}
					}
				},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(settingsSnap?.plugins?.length, 2);
		assert.equal(settingsSnap?.plugins?.[0]?.source, "yours");
		assert.equal(settingsSnap?.plugins?.[0]?.pending, true);
		assert.deepEqual(settingsSnap?.plugins?.[0]?.errors, ["warn: stale build"]);
		assert.equal(settingsSnap?.plugins?.[1]?.source, "builtin");
		assert.equal(settingsSnap?.providers?.length, 1);
		assert.equal(settingsSnap?.providers?.[0]?.connected, true);
		assert.equal(settingsSnap?.providers?.[0]?.modelsCount, 2);
		unsubSettings();

		// Owner plugin toggle & apply succeed; required plugin toggle refused with `forbidden`.
		const toggleOk = await backend.call(
			"settings.toggle_plugin",
			{ id: "clickpm.odin", enabled: false },
			abort.signal,
		);
		assert.deepEqual(toggleOk, { ok: true, pendingApply: 2 });
		assert.deepEqual(switchCalls[0], { plugins: ["clickpm.odin"], on: false });

		await assert.rejects(
			backend.call("settings.toggle_plugin", { id: "pi.coding", enabled: false }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);

		const applyOk = await backend.call("settings.apply_plugins", {}, abort.signal);
		assert.deepEqual(applyOk, { ok: true });
		assert.equal(applyCalls, 1);

		// Non-owner is denied `settings.toggle_plugin` and `settings.apply_plugins` with `forbidden`.
		isOwner = false;
		await assert.rejects(
			backend.call("settings.toggle_plugin", { id: "clickpm.odin", enabled: true }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		await assert.rejects(
			backend.call("settings.apply_plugins", {}, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		isOwner = true;

		// 6. `files.read`: text + language, binary guards (`download` & NUL bytes), and 512 KiB size bound
		const textFile = await backend.call("files.read", { session: "ses_1", path: "src/main.ts" }, abort.signal);
		assert.deepEqual(textFile, {
			path: "src/main.ts",
			content: "export const ok = true;\n",
			language: "typescript",
			binary: false,
			size: 24,
		});

		const pngFile = await backend.call(
			"files.read",
			{ session: "ses_1", path: "/repo/assets/logo.png" },
			abort.signal,
		);
		assert.equal(pngFile.binary, true);
		assert.equal(pngFile.content, "");
		assert.equal(pngFile.size, 4096);

		const nulFile = await backend.call("files.read", { session: "ses_1", path: "/repo/raw.bin" }, abort.signal);
		assert.equal(nulFile.binary, true);
		assert.equal(nulFile.content, "");

		const hugeFile = await backend.call("files.read", { session: "ses_1", path: "/repo/huge.txt" }, abort.signal);
		assert.equal(hugeFile.binary, false);
		assert.equal(Buffer.byteLength(hugeFile.content, "utf8"), FILES_READ_MAX_BYTES);
		assert.equal(hugeFile.size, FILES_READ_MAX_BYTES + 10_000);

		// 7. `terminals.create` & `terminals.close` with immediate `terminals.list` live updates
		const termOps: StreamOp[] = [];
		const unsubTerms = await backend.subscribe(
			"s_terms",
			"terminals.list",
			{ session: "ses_1" },
			{
				emitSnap: () => {},
				emitOps: (ops) => termOps.push(...ops),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		const createdTerm = await backend.call("terminals.create", { session: "ses_1", title: "Tests" }, abort.signal);
		assert.equal(createdTerm.title, "Tests");
		assert.equal(detachedCount, 1);
		await new Promise((r) => setTimeout(r, 10));
		assert.ok(termOps.some((op) => op.op === "upsert_terminal" && op.row.id === createdTerm.id));

		const closedTerm = await backend.call(
			"terminals.close",
			{ session: "ses_1", terminal: createdTerm.id },
			abort.signal,
		);
		assert.deepEqual(closedTerm, { ok: true });
		await new Promise((r) => setTimeout(r, 10));
		assert.ok(termOps.some((op) => op.op === "remove_terminal" && op.id === createdTerm.id));

		await assert.rejects(
			backend.call("terminals.close", { session: "ses_1", terminal: "term_missing" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "invalid",
		);
		unsubTerms();

		// 8. Non-owner `settings.overview` omits `plugins` cleanly while still streaming `things` and `providers`.
		isOwner = false;
		let nonOwnerSettings: SettingsOverviewSnap | undefined;
		const unsubNonOwnerSettings = await backend.subscribe(
			"s_settings_nonowner",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					nonOwnerSettings = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(nonOwnerSettings?.plugins, undefined);
		assert.equal(nonOwnerSettings?.things.length, 1);
		assert.equal(nonOwnerSettings?.providers?.length, 1);
		unsubNonOwnerSettings();
		isOwner = true;

		// 9. `git.diff` with explicit `commit` + `path` and live `session.info` `replace_session_info` op.
		let commitDiffSnap: GitDiffSnap | undefined;
		const unsubCommitDiff = await backend.subscribe(
			"s_diff_commit",
			"git.diff",
			{ session: "ses_1", path: "plugin/stream.ts", commit: "abc1234" },
			{
				emitSnap: (d) => {
					commitDiffSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(commitDiffSnap?.path, "plugin/stream.ts");
		assert.equal(commitDiffSnap?.hunks.length, 1);
		unsubCommitDiff();

		const infoOps: StreamOp[] = [];
		const unsubInfoLive = await backend.subscribe(
			"s_info_live",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: () => {},
				emitOps: (ops) => infoOps.push(...ops),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await convView.update({
			...convView.value,
			docs: {
				...convView.value.docs,
				"pi.usage": {
					models: {
						"anthropic/claude-opus-4-6": {
							input: 2000,
							output: 500,
							cacheRead: 0,
							cacheWrite: 0,
							totalTokens: 2500,
							cost: { input: 0.02, output: 0.04, cacheRead: 0, cacheWrite: 0, total: 0.06 },
						},
					},
					tools: {},
				},
			},
		});
		assert.ok(infoOps.some((op) => op.op === "replace_session_info" && op.overview.tokensUsed === 2500));
		unsubInfoLive();
		await new Promise((r) => setTimeout(r, 10));

		assert.equal(openRefs, 0, "Every Phase 3 subscription and RPC call must release all Chord references");
	});

	it("returns safe structured empty fallbacks for git.diff and session.info when non-git or unauthorized", async () => {
		let openRefs = 0;
		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_2", name: "Bob", signIn: "si_2" },
			incarnation: "inc_2",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				if (Type.name === Vcs.name) {
					openRefs++;
					let released = false;
					return {
						stack: async () => ({ kind: "none" }),
						release() {
							if (!released) {
								released = true;
								openRefs--;
							}
						},
					};
				}
				if (Type.name === Request.name) {
					openRefs++;
					let released = false;
					return {
						granted: new Set(["view"]),
						read: async () => ({ request: "req_2", outcome: { request: "req_2", kind: "declined", at: 1000 } }),
						release() {
							if (!released) {
								released = true;
								openRefs--;
							}
						},
					};
				}
				throw forbidden(`Denied in minimal test: ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Fallback Pi",
		});

		const abort = new AbortController();
		let diffSnap: GitDiffSnap | undefined;
		const unsubDiff = await backend.subscribe(
			"s_diff_empty",
			"git.diff",
			{ session: "ses_1", path: "README.md" },
			{
				emitSnap: (d) => {
					diffSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.deepEqual(diffSnap, {
			session: "ses_1",
			state: "unavailable",
			error: "Denied in minimal test: pi.environments.machines",
			path: "README.md",
			commits: [],
			hunks: [],
		});
		unsubDiff();

		let infoSnap: SessionInfoSnap | undefined;
		const unsubInfo = await backend.subscribe(
			"s_info_empty",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					infoSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.deepEqual(infoSnap, { session: "ses_1", state: "unavailable", overview: {}, trace: [], tasks: [] });
		unsubInfo();

		// Deprecated `inbox.undo` always returns `unavailable` without reading `Request`.
		await assert.rejects(
			backend.call("inbox.undo", { id: "req_2" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "unavailable",
		);
		assert.equal(openRefs, 0);
	});

	it("enforces strict Question answers, rejects non-Question approvals, deprecates inbox.undo, and builds root-scoped Home routes with zero leaks", async () => {
		let openRefs = 0;
		let requestGets = 0;
		const answerCalls: Array<{ id: string; answer: unknown }> = [];
		const declineCalls: Array<{ id: string; args: unknown }> = [];

		const views: Record<string, Record<string, unknown>> = {
			req_q_choices: {
				request: "req_q_choices",
				type: Question.name,
				workspace: "ses_1",
				input: { question: "Target environment?", choices: ["Staging", "Production"] },
			},
			req_q_free: {
				request: "req_q_free",
				type: Question.name,
				workspace: "ses_1",
				input: { question: "Release note?" },
			},
			req_elev: {
				request: "req_elev",
				type: "pi.things.elevation",
				workspace: "ses_1",
				input: { workspace: "ses_1" },
			},
			req_signin: {
				request: "req_signin",
				type: "pi.mcp.sign-in",
				workspace: "ses_1",
				input: { server: "docs" },
			},
			req_unknown: {
				request: "req_unknown",
				type: "pi.custom.approval",
				workspace: "ses_1",
				input: {},
			},
		};

		const rootInfo = makeWatchable({
			present: true,
			workspace: "ws_custom_root",
			name: "Custom Pi",
			parent: null,
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Operator", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params: Record<string, unknown>) => {
				if (Type.name === Request.name) {
					requestGets++;
					const id = params.request as string;
					const view = views[id];
					if (view === undefined) throw forbidden(`Unknown request ${id}`);
					openRefs++;
					let released = false;
					return {
						granted: new Set(["view", "respond"]),
						read: async () => view,
						answer: async (args: { answer: unknown }) => {
							answerCalls.push({ id, answer: args.answer });
							return null;
						},
						decline: async (args: unknown) => {
							declineCalls.push({ id, args });
							return null;
						},
						release() {
							if (!released) {
								released = true;
								openRefs--;
							}
						},
					};
				}
				if (Type.name === Workspace.name) {
					openRefs++;
					let released = false;
					return {
						granted: new Set(["present"]),
						info: rootInfo,
						release() {
							if (!released) {
								released = true;
								openRefs--;
							}
						},
					};
				}
				if (Type.name === ThingsList.name || Type.name === ManagedThingsList.name) {
					openRefs++;
					let released = false;
					return {
						granted: new Set(),
						list: makeWatchable({ rows: [] }),
						release() {
							if (!released) {
								released = true;
								openRefs--;
							}
						},
					};
				}
				throw forbidden(`Unhandled contract: ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_fallback_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Fallback Pi",
		});

		const abort = new AbortController();

		// 1. Question with choices: exact match succeeds; mismatch and missing note fail with `invalid` without calling `answer`.
		await backend.call(
			"inbox.respond",
			{ id: "req_q_choices", decision: "approve", note: "Production" },
			abort.signal,
		);
		assert.deepEqual(answerCalls, [{ id: "req_q_choices", answer: { text: "Production" } }]);

		await assert.rejects(
			backend.call("inbox.respond", { id: "req_q_choices", decision: "approve", note: " Staging " }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "invalid",
		);
		await assert.rejects(
			backend.call("inbox.respond", { id: "req_q_choices", decision: "approve", note: "Other" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "invalid",
		);
		await assert.rejects(
			backend.call("inbox.respond", { id: "req_q_choices", decision: "approve" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "invalid",
		);
		assert.equal(answerCalls.length, 1);

		// 2. Question without choices: verbatim text succeeds; blank/whitespace/missing fails with `invalid`.
		await backend.call(
			"inbox.respond",
			{ id: "req_q_free", decision: "approve", note: "  Ship v1.2  " },
			abort.signal,
		);
		assert.deepEqual(answerCalls[1], { id: "req_q_free", answer: { text: "  Ship v1.2  " } });

		for (const badNote of [undefined, "", "   \t\n  "]) {
			await assert.rejects(
				backend.call(
					"inbox.respond",
					badNote === undefined
						? { id: "req_q_free", decision: "approve" }
						: { id: "req_q_free", decision: "approve", note: badNote },
					abort.signal,
				),
				(err: unknown) => (err as { code?: string }).code === "invalid",
			);
		}
		assert.equal(answerCalls.length, 2);

		// 3. Non-Question requests (`elevation`, `sign-in`, unknown): `approve` returns `unavailable` and NEVER calls `answer`.
		for (const id of ["req_elev", "req_signin", "req_unknown"]) {
			await assert.rejects(
				backend.call("inbox.respond", { id, decision: "approve", note: "ok" }, abort.signal),
				(err: unknown) => (err as { code?: string }).code === "unavailable",
			);
		}
		assert.equal(answerCalls.length, 2);

		// 4. `reject` works on all request types, with or without `note`.
		await backend.call("inbox.respond", { id: "req_q_choices", decision: "reject" }, abort.signal);
		await backend.call("inbox.respond", { id: "req_elev", decision: "reject", note: "Not needed" }, abort.signal);
		await backend.call("inbox.respond", { id: "req_signin", decision: "reject" }, abort.signal);
		await backend.call("inbox.respond", { id: "req_unknown", decision: "reject", note: "Declined" }, abort.signal);
		assert.deepEqual(declineCalls, [
			{ id: "req_q_choices", args: {} },
			{ id: "req_elev", args: { why: "Not needed" } },
			{ id: "req_signin", args: {} },
			{ id: "req_unknown", args: { why: "Declined" } },
		]);

		// 5. `inbox.undo` always returns `unavailable` without touching `Request`.
		const getsBeforeUndo = requestGets;
		await assert.rejects(
			backend.call("inbox.undo", { id: "req_q_choices" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "unavailable",
		);
		assert.equal(requestGets, getsBeforeUndo, "inbox.undo must not read Request");

		// 6. `home.overview` routes use resolved root workspace id and Appendix B Inbox address.
		let homeSnap: HomeOverviewSnap | undefined;
		const unsubHome = await backend.subscribe(
			"s_home_routes",
			"home.overview",
			{},
			{
				emitSnap: (d) => {
					homeSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(homeSnap?.apps.find((a) => a.id === "pi.chrome.inbox")?.route, "/-/~inbox?app=pi.coding.app");
		assert.equal(homeSnap?.apps.find((a) => a.id === "pi.chrome.settings")?.route, "/at/w/ws_custom_root/settings");
		unsubHome();

		assert.equal(openRefs, 0, "Zero leaked Chord references across all B1-B4 tests");
	});

	it("supports P1/P2 git scope (default/branch/uncommitted/commit override), noRepository, unavailable, folders, cut, and truncated with zero leaks", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		type StackMode = "with_working" | "no_working" | "none" | "offline";
		let stackMode: StackMode = "with_working";
		let patchCut = false;
		let bigPatch = false;
		let filesCut = false;
		let includeFolders = false;
		const sessionActivity = makeWatchable({
			touchedAt: 1000,
			attention: "none",
			summary: { run: "idle", main: "1" },
		});

		const recordedFileRanges: Array<{ from: string; to: string }> = [];
		const recordedPatchCalls: Array<{ range: { from: string; to: string }; path: string }> = [];

		const workingPatch = [
			"diff --git a/working.ts b/working.ts",
			"--- a/working.ts",
			"+++ b/working.ts",
			"@@ -1,1 +1,2 @@",
			" keep",
			"+dirty",
		].join("\n");
		const branchPatch = [
			"diff --git a/branch.ts b/branch.ts",
			"--- a/branch.ts",
			"+++ b/branch.ts",
			"@@ -1,1 +1,2 @@",
			" base",
			"+committed",
		].join("\n");

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef(
							{
								info: makeWatchable({
									present: true,
									workspace: "ses_1",
									name: "Session 1",
									parent: "ws_root",
								}),
								activity: sessionActivity,
							},
							["present"],
						);
					case ThingsList.name:
						return trackRef({
							list: makeWatchable({
								rows: [{ thing: "ag_1", kind: AgentKind.name, implements: "", name: "Agent" }],
							}),
						});
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable(stackMode === "offline" ? null : { machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case Vcs.name:
						return trackRef({
							stack: async () => {
								if (stackMode === "none") return { kind: "none" };
								const revisions =
									stackMode === "with_working"
										? [
												{
													revision: "rev_work",
													kind: "working",
													short: "",
													title: "",
													author: "Alice",
													at: 2000,
												},
												{
													revision: "rev_c2",
													kind: "commit",
													short: "c2c2c2c",
													title: "Commit 2",
													author: "Alice",
													at: 1500,
												},
												{
													revision: "rev_c1",
													kind: "commit",
													short: "c1c1c1c",
													title: "Commit 1",
													author: "Alice",
													at: 1000,
												},
											]
										: [
												{
													revision: "rev_c2",
													kind: "commit",
													short: "c2c2c2c",
													title: "Commit 2",
													author: "Alice",
													at: 1500,
												},
												{
													revision: "rev_c1",
													kind: "commit",
													short: "c1c1c1c",
													title: "Commit 1",
													author: "Alice",
													at: 1000,
												},
											];
								return {
									kind: "repository",
									stack: {
										root: "/repo",
										backend: "git",
										branch: "feat/s2b",
										base: { name: "main", revision: "rev_base" },
										revisions,
										cut: false,
									},
								};
							},
							files: async ({ range }: { range: { from: string; to: string } }) => {
								recordedFileRanges.push(range);
								const isWorkingOnly = range.from === "rev_work" && range.to === "rev_work";
								return {
									files: isWorkingOnly
										? [{ path: "working.ts", status: "modified", additions: 1, deletions: 0, binary: false }]
										: [
												{
													path: "branch.ts",
													status: "modified",
													additions: 5,
													deletions: 2,
													binary: false,
												},
												{
													path: "working.ts",
													status: "modified",
													additions: 1,
													deletions: 0,
													binary: false,
												},
											],
									folders: includeFolders ? [{ path: "dist/generated", files: 142 }] : [],
									cut: filesCut,
								};
							},
							patch: async ({ range, path }: { range: { from: string; to: string }; path: string }) => {
								recordedPatchCalls.push({ range, path });
								if (bigPatch) {
									const manyLines = Array.from({ length: 4_050 }, (_, i) => `+line_${i}`).join("\n");
									return {
										text: `diff --git a/${path} b/${path}\n@@ -1,1 +1,4050 @@\n${manyLines}\n`,
										cut: false,
									};
								}
								const text = path === "working.ts" ? workingPatch : branchPatch;
								return { text, cut: patchCut };
							},
						});
					default:
						throw forbidden(`Unhandled contract: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();

		// 1. Default scope (omitted) & explicit "branch" use full branch range [rev_c1..rev_work].
		let defaultSnap: GitStatusSnap | undefined;
		const unsubDef = await backend.subscribe(
			"s_def",
			"git.status",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					defaultSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		assert.deepEqual(recordedFileRanges.at(-1), { from: "rev_c1", to: "rev_work" });
		assert.equal(defaultSnap?.state, undefined);
		assert.equal(defaultSnap?.changedFiles.length, 2);
		unsubDef();

		let branchSnap: GitStatusSnap | undefined;
		const unsubBr = await backend.subscribe(
			"s_br",
			"git.status",
			{ session: "ses_1", scope: "branch" },
			{
				emitSnap: (d) => {
					branchSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		assert.deepEqual(recordedFileRanges.at(-1), { from: "rev_c1", to: "rev_work" });
		assert.equal(branchSnap?.changedFiles.length, 2);
		unsubBr();

		// 2. scope: "uncommitted" picks ONLY working revision [rev_work..rev_work] and carries folders/cut.
		includeFolders = true;
		filesCut = true;
		let uncommSnap: GitStatusSnap | undefined;
		const statusOps: StreamOp[] = [];
		const unsubUnc = await backend.subscribe(
			"s_unc",
			"git.status",
			{ session: "ses_1", scope: "uncommitted" },
			{
				emitSnap: (d) => {
					uncommSnap = d;
				},
				emitOps: (ops) => statusOps.push(...ops),
				emitError: () => {},
			},
			abort.signal,
		);
		assert.deepEqual(recordedFileRanges.at(-1), { from: "rev_work", to: "rev_work" });
		assert.equal(uncommSnap?.state, undefined);
		assert.deepEqual(
			uncommSnap?.changedFiles.map((f) => f.path),
			["working.ts"],
		);
		assert.deepEqual(uncommSnap?.folders, [{ path: "dist/generated", files: 142 }]);
		assert.equal(uncommSnap?.cut, true);

		// 3. No uncommitted changes (no working revision): returns empty list without falling back to branch!
		//    Also verifies sameGitSnap emits replace_git when folders/cut/state change!
		stackMode = "no_working";
		includeFolders = false;
		filesCut = false;
		await sessionActivity.update({ touchedAt: 2000, attention: "none", summary: { run: "idle", main: "1" } });
		const emptyUncOp = statusOps.at(-1);
		assert.equal(emptyUncOp?.op, "replace_git");
		if (emptyUncOp?.op === "replace_git") {
			assert.equal(emptyUncOp.state, undefined);
			assert.deepEqual(emptyUncOp.changedFiles, []);
			assert.equal(emptyUncOp.folders, undefined);
			assert.equal(emptyUncOp.cut, undefined);
		}

		// 4. Non-repository -> state: "noRepository"; Offline -> state: "unavailable".
		stackMode = "none";
		await sessionActivity.update({ touchedAt: 3000, attention: "none", summary: { run: "idle", main: "1" } });
		const noRepoOp = statusOps.at(-1);
		assert.equal(noRepoOp?.op, "replace_git");
		if (noRepoOp?.op === "replace_git") assert.equal(noRepoOp.state, "noRepository");

		stackMode = "offline";
		await sessionActivity.update({ touchedAt: 4000, attention: "none", summary: { run: "idle", main: "1" } });
		const offlineOp = statusOps.at(-1);
		assert.equal(offlineOp?.op, "replace_git");
		if (offlineOp?.op === "replace_git") assert.equal(offlineOp.state, "unavailable");
		unsubUnc();

		// 5. git.diff: scope="uncommitted" without path auto-selects working.ts; commit overrides scope;
		//    upstream patch.cut and line-limit both set truncated: true; state transitions push replace_diff.
		stackMode = "with_working";
		patchCut = true;
		let diffSnap: GitDiffSnap | undefined;
		const diffOps: StreamOp[] = [];
		const unsubDiffUnc = await backend.subscribe(
			"s_d_unc",
			"git.diff",
			{ session: "ses_1", scope: "uncommitted" },
			{
				emitSnap: (d) => {
					diffSnap = d;
				},
				emitOps: (ops) => diffOps.push(...ops),
				emitError: () => {},
			},
			abort.signal,
		);
		assert.equal(diffSnap?.path, "working.ts");
		assert.equal(diffSnap?.truncated, true);
		assert.deepEqual(recordedPatchCalls.at(-1)?.range, { from: "rev_work", to: "rev_work" });

		// Switching truncated true -> false pushes replace_diff (sameGitDiffSnap compares truncated).
		patchCut = false;
		await sessionActivity.update({ touchedAt: 5000, attention: "none", summary: { run: "idle", main: "1" } });
		const untruncOp = diffOps.at(-1);
		assert.equal(untruncOp?.op, "replace_diff");
		if (untruncOp?.op === "replace_diff") assert.equal(untruncOp.truncated, undefined);

		// Plugin line-cap (>4000 lines) sets truncated: true.
		bigPatch = true;
		await sessionActivity.update({ touchedAt: 6000, attention: "none", summary: { run: "idle", main: "1" } });
		const bigOp = diffOps.at(-1);
		assert.equal(bigOp?.op, "replace_diff");
		if (bigOp?.op === "replace_diff") assert.equal(bigOp.truncated, true);
		bigPatch = false;

		// Non-repo & offline states on git.diff
		stackMode = "none";
		await sessionActivity.update({ touchedAt: 7000, attention: "none", summary: { run: "idle", main: "1" } });
		const diffNoRepo = diffOps.at(-1);
		assert.equal(diffNoRepo?.op, "replace_diff");
		if (diffNoRepo?.op === "replace_diff") assert.equal(diffNoRepo.state, "noRepository");

		stackMode = "offline";
		await sessionActivity.update({ touchedAt: 8000, attention: "none", summary: { run: "idle", main: "1" } });
		const diffOffline = diffOps.at(-1);
		assert.equal(diffOffline?.op, "replace_diff");
		if (diffOffline?.op === "replace_diff") assert.equal(diffOffline.state, "unavailable");
		unsubDiffUnc();

		// commit + scope="uncommitted" together -> commit takes precedence!
		stackMode = "with_working";
		let diffCommitSnap: GitDiffSnap | undefined;
		const unsubDiffCommit = await backend.subscribe(
			"s_d_commit",
			"git.diff",
			{ session: "ses_1", scope: "uncommitted", commit: "c1c1c1c", path: "branch.ts" },
			{
				emitSnap: (d) => {
					diffCommitSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		assert.deepEqual(recordedPatchCalls.at(-1), { range: { from: "rev_c1", to: "rev_c1" }, path: "branch.ts" });
		assert.equal(diffCommitSnap?.path, "branch.ts");
		unsubDiffCommit();

		assert.equal(openRefs, 0, "Zero leaked Chord references across P1/P2 tests");
	});

	it("reads P3 provider sign-in status via thingAs, pushes live status changes, omits status on permission/uninstalled, and releases all refs", async () => {
		let openRefs = 0;
		const releasedProviders: string[] = [];
		const trackRef = <T extends Record<string, unknown>>(obj: T, label?: string): T & { release(): void } => {
			openRefs++;
			let released = false;
			return {
				...obj,
				release() {
					if (!released) {
						released = true;
						openRefs--;
						if (label !== undefined) releasedProviders.push(label);
					}
				},
			};
		};

		const anthropicInfo = makeWatchable({
			providerType: "anthropic",
			providerName: "Anthropic",
			method: "oauth" as const,
			status: "signedIn" as "signedIn" | "signInAgain",
			catalog: { kind: "listed" as const },
		});
		const managedThings = makeWatchable({
			rows: [
				{
					thing: "prov_ok",
					kind: "pi.providers.anthropic",
					implements: ModelProvider.name,
					name: "Anthropic",
					from: null,
					hidden: false,
					available: true,
					letIn: true,
					blocked: null,
				},
				{
					thing: "prov_denied",
					kind: "pi.providers.openai",
					implements: ModelProvider.name,
					name: "OpenAI (No Read)",
					from: null,
					hidden: false,
					available: true,
					letIn: true,
					blocked: null,
				},
				{
					thing: "prov_uninstalled",
					kind: "pi.providers.custom",
					implements: ModelProvider.name,
					name: "Removed Plugin Provider",
					from: null,
					hidden: false,
					available: true,
					letIn: true,
					blocked: null,
				},
			],
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				if (Type.name === ManagedThingsList.name) return trackRef({ list: managedThings });
				throw forbidden(`Denied: ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async ({ thing }) => {
			if (thing === ("prov_ok" as ProviderId)) {
				return trackRef({ info: anthropicInfo }, "prov_ok") as never;
			}
			if (thing === ("prov_denied" as ProviderId)) {
				throw forbidden("No Read tick on provider");
			}
			throw new PluginError("pi.things.uninstalled", "kind not installed");
		};

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			asModelProvider,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();
		let snap: SettingsOverviewSnap | undefined;
		const ops: StreamOp[] = [];
		const unsub = await backend.subscribe(
			"s_p3",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: (o) => ops.push(...o),
				emitError: () => {},
			},
			abort.signal,
		);

		// J5: Initial snap does not wait on providers; status arrives in replace_settings once provider holds settle.
		assert.equal(snap?.providers?.length, 3);
		await new Promise((r) => setTimeout(r, 10));
		const settledOp = ops.at(-1);
		assert.equal(settledOp?.op, "replace_settings");
		if (settledOp?.op === "replace_settings") {
			assert.deepEqual(settledOp.providers, [
				{ id: "prov_ok", name: "Anthropic", connected: true, status: "signedIn" },
				{ id: "prov_denied", name: "OpenAI (No Read)", connected: false },
				{ id: "prov_uninstalled", name: "Removed Plugin Provider", connected: false },
			]);
		}

		// Live sign-in expiration pushes replace_settings with status: "signInAgain", connected: false!
		await anthropicInfo.update({ ...anthropicInfo.value, status: "signInAgain" });
		const lastOp = ops.at(-1);
		assert.equal(lastOp?.op, "replace_settings");
		if (lastOp?.op === "replace_settings") {
			assert.deepEqual(lastOp.providers?.[0], {
				id: "prov_ok",
				name: "Anthropic",
				connected: false,
				status: "signInAgain",
			});
		}

		// Removing prov_ok from ManagedThingsList immediately releases its held ModelProvider ref!
		assert.deepEqual(releasedProviders, []);
		await managedThings.update({ rows: [managedThings.value.rows[1]!] });
		assert.deepEqual(releasedProviders, ["prov_ok"]);

		unsub();
		assert.equal(openRefs, 0, "Every ManagedThingsList and ModelProvider ref must be released");
	});

	it("supports P4 preferences subscription, live updates, set_language validation/versioning, and version 0 unavailable with zero leaks", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(obj: T): T & { release(): void } => {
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

		const currentPref = makeWatchable<{ version: number; value: unknown }>({ version: 2, value: null });
		const setCalls: Array<{ version: number; value: unknown }> = [];

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params: Record<string, unknown>) => {
				if (Type.name === MyPreferences.name) {
					assert.equal(params.key, "pi.chrome.language");
					return trackRef({
						current: currentPref,
						set: async (args: { version: number; value: unknown }) => {
							setCalls.push(args);
							await currentPref.update({ version: args.version, value: args.value });
							return null;
						},
					});
				}
				throw forbidden(`Unhandled contract: ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();

		// 1. Subscribe -> receives initial null, then live push when Classic updates to "zh-Hans" and "de".
		let prefSnap: PreferencesSnap | undefined;
		const prefOps: StreamOp[] = [];
		const prefErrors: Array<{ code: string; message: string }> = [];
		const unsubPref = await backend.subscribe(
			"s_pref",
			"preferences",
			{},
			{
				emitSnap: (d) => {
					prefSnap = d;
				},
				emitOps: (o) => prefOps.push(...o),
				emitError: (code, message) => prefErrors.push({ code, message }),
			},
			abort.signal,
		);
		assert.deepEqual(prefSnap, { language: null });

		await currentPref.update({ version: 2, value: "zh-Hans" });
		assert.deepEqual(prefOps.at(-1), { op: "replace_preferences", language: "zh-Hans" });

		await currentPref.update({ version: 2, value: "de" });
		assert.deepEqual(prefOps.at(-1), { op: "replace_preferences", language: "de" });

		// 2. Write via preferences.set_language uses current.version (2) and updates value cleanly.
		const setRes = await backend.call("preferences.set_language", { language: "en" }, abort.signal);
		assert.deepEqual(setRes, { ok: true });
		assert.deepEqual(setCalls.at(-1), { version: 2, value: "en" });
		assert.deepEqual(prefOps.at(-1), { op: "replace_preferences", language: "en" });

		const setNullRes = await backend.call("preferences.set_language", { language: null }, abort.signal);
		assert.deepEqual(setNullRes, { ok: true });
		assert.deepEqual(setCalls.at(-1), { version: 2, value: null });
		unsubPref();

		// 3. Unregistered preference (`version: 0`) -> BOTH subscribe and set_language return `unavailable` (never null)!
		await currentPref.update({ version: 0, value: null });
		await assert.rejects(
			backend.subscribe(
				"s_pref_unreg",
				"preferences",
				{},
				{ emitSnap: () => {}, emitOps: () => {}, emitError: () => {} },
				abort.signal,
			),
			(err: unknown) => (err as { code?: string }).code === "unavailable",
		);
		await assert.rejects(
			backend.call("preferences.set_language", { language: "zh-Hans" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "unavailable",
		);

		assert.equal(openRefs, 0, "Zero leaked Chord references across P4 preferences tests");
	});

	it("J5: initial settings.overview snap does not wait on providers, isolates unexpected provider failures, handles watch failed/closed, and releases all refs", async () => {
		let openRefs = 0;
		const releaseCounts = new Map<string, number>();
		const trackRef = <T extends Record<string, unknown>>(obj: T, label: string): T & { release(): void } => {
			openRefs++;
			let released = false;
			return {
				...obj,
				release() {
					if (!released) {
						released = true;
						openRefs--;
						releaseCounts.set(label, (releaseCounts.get(label) ?? 0) + 1);
					}
				},
			};
		};

		const goodInfo = makeWatchable({
			providerType: "anthropic",
			providerName: "Anthropic",
			method: "oauth" as const,
			status: "signedIn" as "signedIn" | "signInAgain",
			catalog: { kind: "listed" as const },
		});
		const slowInfo = makeWatchable({
			providerType: "google",
			providerName: "Google",
			method: "api_key" as const,
			status: "signedIn" as "signedIn" | "signInAgain",
			catalog: { kind: "listed" as const },
		});
		const slowResolver = Promise.withResolvers<{ info: typeof slowInfo; release(): void }>();
		let flakyShouldFail = true;
		let flakyAttempts = 0;
		const flakyInfo = makeWatchable({
			providerType: "openai",
			providerName: "OpenAI",
			method: "api_key" as const,
			status: "signedIn" as "signedIn" | "signInAgain",
			catalog: { kind: "listed" as const },
		});

		const baseRows = [
			{
				thing: "prov_good",
				kind: "pi.providers.anthropic",
				implements: ModelProvider.name,
				name: "Anthropic",
				from: null,
				hidden: false,
				available: true,
				letIn: true,
				blocked: null,
			},
			{
				thing: "prov_flaky",
				kind: "pi.providers.openai",
				implements: ModelProvider.name,
				name: "OpenAI",
				from: null,
				hidden: false,
				available: true,
				letIn: true,
				blocked: null,
			},
			{
				thing: "prov_slow",
				kind: "pi.providers.google",
				implements: ModelProvider.name,
				name: "Google",
				from: null,
				hidden: false,
				available: true,
				letIn: true,
				blocked: null,
			},
		];
		const managedThings = makeWatchable({ rows: baseRows });

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				if (Type.name === ManagedThingsList.name) return trackRef({ list: managedThings }, "managed");
				throw forbidden(`Denied: ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async ({ thing }) => {
			if (thing === ("prov_good" as ProviderId)) {
				return trackRef({ info: goodInfo }, "prov_good") as never;
			}
			if (thing === ("prov_flaky" as ProviderId)) {
				flakyAttempts++;
				if (flakyShouldFail) {
					// Unexpected non-Chord error must NOT fail the whole settings.overview subscription!
					throw new Error("unexpected provider failure");
				}
				return trackRef({ info: flakyInfo }, "prov_flaky") as never;
			}
			if (thing === ("prov_slow" as ProviderId)) {
				return (await slowResolver.promise) as never;
			}
			throw forbidden("unknown provider");
		};

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			asModelProvider,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();
		let snap: SettingsOverviewSnap | undefined;
		const ops: StreamOp[] = [];
		const errors: Array<{ code: string; message: string }> = [];

		// 1. Initial snap MUST arrive immediately without waiting on prov_slow, and MUST NOT fail on prov_flaky!
		const unsub = await backend.subscribe(
			"s_j5",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: (o) => ops.push(...o),
				emitError: (code, message) => errors.push({ code, message }),
			},
			abort.signal,
		);
		assert.equal(errors.length, 0);
		assert.ok(snap !== undefined, "Initial snap must emit without waiting for hanging provider");
		assert.equal(snap.providers?.length, 3);

		// Flush microtasks so prov_good resolves and pushes status while prov_flaky failed silently & prov_slow still hangs.
		await new Promise((r) => setTimeout(r, 10));
		const latestProviders = () => {
			const op = ops.at(-1);
			return op?.op === "replace_settings" ? op.providers : snap?.providers;
		};
		assert.deepEqual(latestProviders(), [
			{ id: "prov_good", name: "Anthropic", connected: true, status: "signedIn" },
			{ id: "prov_flaky", name: "OpenAI", connected: false },
			{ id: "prov_slow", name: "Google", connected: false },
		]);

		// 2. prov_good info watch emits `failed` -> status removed & pushed; subsequent `value` restores it!
		await goodInfo.fail(new Error("transient outage"));
		assert.deepEqual(latestProviders()?.[0], { id: "prov_good", name: "Anthropic", connected: false });
		await goodInfo.update({ ...goodInfo.value, status: "signedIn" });
		assert.deepEqual(latestProviders()?.[0], {
			id: "prov_good",
			name: "Anthropic",
			connected: true,
			status: "signedIn",
		});

		// 3. prov_good info watch closes (e.g. permission revoked) -> status removed, ref released, update pushed!
		goodInfo.end({ kind: "ended" });
		await new Promise((r) => setTimeout(r, 10));
		assert.deepEqual(latestProviders()?.[0], { id: "prov_good", name: "Anthropic", connected: false });
		assert.equal(releaseCounts.get("prov_good"), 1, "closed watch must immediately release provider ref");

		// 4. Next ManagedThingsList change retries prov_flaky (now succeeding) without hanging on prov_slow!
		flakyShouldFail = false;
		await managedThings.update({ rows: [...baseRows] });
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(flakyAttempts, 2, "failed provider must be retried on next list update");
		assert.deepEqual(latestProviders()?.[1], {
			id: "prov_flaky",
			name: "OpenAI",
			connected: true,
			status: "signedIn",
		});

		// 5. Unsubscribe while prov_slow is still pending, then resolve prov_slow late -> ref MUST still be released!
		unsub();
		slowResolver.resolve(trackRef({ info: slowInfo }, "prov_slow"));
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(releaseCounts.get("prov_slow"), 1, "late-resolving provider ref after unsub must be released");
		assert.equal(openRefs, 0, "Zero leaked Chord references after J5 test");
	});

	it("K1: files.tree refreshes cached listings, pushes post-snap status/error/total changes; terminals.list marks unavailable; files.read marks truncated", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(obj: T): T & { release(): void } => {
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

		let refreshCalls = 0;
		const entriesWatch = makeWatchable({
			rows: [{ name: "a.odin", path: "/repo/a.odin", kind: "file", size: 100, modified: 1, bucket: 1 }],
		});
		const statusWatch = makeWatchable<
			| { readonly kind: "reading" }
			| { readonly kind: "read"; readonly count: number }
			| { readonly kind: "failed"; readonly details: string }
		>({ kind: "read", count: 250 });
		let machineReachable = false;
		const machinesWatch = makeWatchable({ rows: [{ machine: "mach_1", access: "use" }] });
		const bigText = "x".repeat(FILES_READ_MAX_BYTES + 4096);

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params: Record<string, unknown>) => {
				switch (Type.name) {
					case ThingsList.name:
						if (params.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "ag_1", kind: AgentKind.name, implements: "" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case FolderListing.name:
						return trackRef({
							entries: entriesWatch,
							status: statusWatch,
							refresh: async () => {
								refreshCalls++;
								return null;
							},
						});
					case Files.name:
						return trackRef({
							read: async () => ({ kind: "text", text: bigText, size: bigText.length }),
						});
					case Machines.name:
						return trackRef({ machines: machinesWatch });
					default:
						throw forbidden(`Unhandled contract: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const mockKeep: MachineKeep = {
			reach: async () => {
				if (!machineReachable) throw new Error("machine offline");
				return {
					home: "/Users/alice",
					platform: "posix",
					terminals: {
						list: async () => [],
					},
				} as never;
			},
			status: () => (machineReachable ? "ready" : "unavailable"),
		};

		const backend = createChordStreamBackend(mockCtx, {
			things: {
				pi: async () => "ws_root",
				answerOf: async () => ({
					thing: "mach_1",
					kind: "pi.environments.this-device",
					implements: "pi.environments.machine",
					ticks: ["use"],
				}),
			} as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => mockKeep,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();

		// 1. files.tree on cached `read` calls `refresh()` once and reports `total: 250`.
		let filesSnap: unknown;
		const filesOps: StreamOp[] = [];
		const unsubFiles = await backend.subscribe(
			"s_k1_files",
			"files.tree",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					filesSnap = d;
				},
				emitOps: (o) => filesOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(refreshCalls, 1, "must call FolderListing.refresh once when opening cached read listing");
		assert.deepEqual(filesSnap, {
			session: "ses_1",
			path: "/repo",
			total: 250,
			entries: [{ name: "a.odin", path: "/repo/a.odin", kind: "file", size: 100 }],
		});

		// Post-snap status transition to `failed` pushes replace_tree with state="unavailable" & raw error.
		await statusWatch.update({ kind: "failed", details: "ENOENT: folder removed" });
		assert.deepEqual(filesOps.at(-1), {
			op: "replace_tree",
			path: "/repo",
			state: "unavailable",
			error: "ENOENT: folder removed",
			entries: [{ name: "a.odin", path: "/repo/a.odin", kind: "file", size: 100 }],
		});

		// Post-snap recovery back to `read` clears state/error and restores `total`.
		await statusWatch.update({ kind: "read", count: 1 });
		assert.deepEqual(filesOps.at(-1), {
			op: "replace_tree",
			path: "/repo",
			total: 1,
			entries: [{ name: "a.odin", path: "/repo/a.odin", kind: "file", size: 100 }],
		});
		unsubFiles();

		// 2. terminals.list when machine unreachable -> state: "unavailable"; when machine comes online with 0 terminals -> replace_terminals without state!
		let termSnap: unknown;
		const termOps: StreamOp[] = [];
		const unsubTerm = await backend.subscribe(
			"s_k1_term",
			"terminals.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					termSnap = d;
				},
				emitOps: (o) => termOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.deepEqual(termSnap, { session: "ses_1", state: "unavailable", rows: [] });

		machineReachable = true;
		await machinesWatch.update({ rows: [{ machine: "mach_1", access: "use" }] });
		assert.deepEqual(termOps.at(-1), { op: "replace_terminals", rows: [] });
		unsubTerm();

		// 3. files.read exceeding 512 KiB sets `truncated: true`.
		const readRes = await backend.call("files.read", { session: "ses_1", path: "/repo/big.txt" }, abort.signal);
		assert.equal(readRes.binary, false);
		assert.equal(readRes.truncated, true);
		assert.equal(readRes.size, bigText.length);
		assert.ok(Buffer.byteLength(readRes.content, "utf8") <= FILES_READ_MAX_BYTES);

		assert.equal(openRefs, 0, "Zero leaked Chord references across K1 tests");
	});

	it("L2/L3/L7/M1: tooLarge files, deferred slow directory snap (read/abort/fail/preserve total), git noFolder vs error, providers omission, globalThingsState, session.info state, plugin state/locked/refusals, and lastApply record checks with zero ref leaks", async (t) => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(obj: T, granted?: readonly string[]): T => {
			openRefs++;
			let released = false;
			return {
				...obj,
				...(granted !== undefined ? { granted: new Set(granted) } : {}),
				release() {
					if (!released) {
						released = true;
						openRefs--;
					}
				},
			};
		};

		// Mutable controls for scenarios
		let allowManagedThings = false;
		let allowHomeThings = false;
		let allowAgentAndConv = false;
		let gitLocationMode: "none" | "offline" | "ok" = "none";
		type TestFolderStatus =
			| { kind: "reading" }
			| { kind: "read"; count: number }
			| { kind: "failed"; details: string };
		type TestFolderEntries = {
			rows: Array<{
				name: string;
				path: string;
				kind: string;
				size: number;
				modified: number;
				bucket: number;
			}>;
		};
		let statusWatch = makeWatchable<TestFolderStatus>({ kind: "reading" });
		let entriesWatch = makeWatchable<TestFolderEntries>({ rows: [] });
		const lastApplyWatch = makeWatchable<unknown>(null);
		const toApplyCount = makeWatchable(1);
		let nextApplyMode: "ok" | "restart" | "failed_host" | "stopped" | "no_record" = "ok";
		let applySeq = 0;

		const pluginRows = makeWatchable({
			rows: [
				{
					plugin: "clickpm.odin",
					root: "/plugins/user",
					origin: "yours",
					rootRequired: false,
					manifest: { name: "clickpm.odin", title: "Pi Roam Remastered" },
					warnings: 0,
					needs: 0,
					state: { kind: "changed" },
					switch: { kind: "free", on: true, from: "app" },
				},
				{
					plugin: "pi.backup",
					root: "/plugins/builtin",
					origin: "earendil",
					rootRequired: true,
					manifest: { name: "pi.backup", title: "Backup" },
					warnings: 0,
					needs: 0,
					state: { kind: "loaded" },
					switch: { kind: "required", why: { kind: "base" } },
				},
				{
					plugin: "pi.locked",
					root: "/plugins/builtin",
					origin: "earendil",
					rootRequired: false,
					manifest: { name: "pi.locked", title: "Locked Plugin" },
					warnings: 0,
					needs: 0,
					state: { kind: "off" },
					switch: { kind: "locked", on: false, by: { kind: "base", reason: "policy" } },
				},
				{
					plugin: "pi.refused",
					root: "/plugins/user",
					origin: "yours",
					rootRequired: false,
					manifest: null,
					warnings: 0,
					needs: 0,
					state: { kind: "refused", reason: "invalid manifest" },
					switch: null,
				},
			],
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_s2d",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeWatchable({ name: "S2-D Pi" }),
							activity: makeWatchable(1),
						});
					case ThingsList.name: {
						if (params?.kind === AgentKind.name) {
							if (gitLocationMode === "ok") {
								return trackRef({
									list: makeWatchable({
										rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }],
									}),
								});
							}
							if (!allowAgentAndConv) throw forbidden("No agent read access");
							return trackRef({ list: makeWatchable({ rows: [] }) });
						}
						if (!allowHomeThings) throw forbidden("No global things access");
						return trackRef({ list: makeWatchable({ rows: [] }) });
					}
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case AgentConversation.name:
						if (!allowAgentAndConv) throw forbidden("No conversation read access");
						return trackRef({ view: makeWatchable(null) }, ["read"]);
					case Machines.name:
						if (gitLocationMode === "offline")
							throw new ChordError({ code: "unavailable", message: "daemon offline" });
						if (gitLocationMode === "none") return trackRef({ machines: makeWatchable({ rows: [] }) });
						return trackRef({ machines: makeWatchable({ rows: [{ machine: "mach_1", access: "use" }] }) });
					case Files.name:
						return trackRef({
							home: makeWatchable({ kind: "found", home: "/repo", scratch: "/repo/.scratch" }),
							read: async (args: { path: string }) => {
								if (args.path.endsWith("big.log")) {
									return { kind: "download", size: 1_572_864 };
								}
								return { kind: "download", size: 4096 };
							},
						});
					case FolderListing.name:
						return trackRef({
							entries: entriesWatch,
							status: statusWatch,
							refresh: async () => {},
						});
					case Vcs.name:
						return trackRef({
							stack: async () => {
								if (gitLocationMode === "offline") {
									throw new ChordError({ code: "unavailable", message: "machine offline" });
								}
								return { kind: "none" };
							},
						});
					case ManagedThingsList.name:
						if (!allowManagedThings) throw forbidden("Cannot read managed things");
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case ControlPlugins.name:
						return trackRef({
							plugins: pluginRows,
							toApply: toApplyCount,
							failing: makeWatchable({ rows: [] }),
							lastApply: lastApplyWatch,
							switch: async (req: { plugins: string[]; on: boolean }) => {
								if (req.plugins[0] === "plugin.dep") {
									return {
										kind: "refused",
										refusals: [{ kind: "also", on: ["plugin.core"], off: ["plugin.old"] }],
									};
								}
								if (req.plugins[0] === "plugin.blocked") {
									return {
										kind: "refused",
										refusals: [
											{
												kind: "blocked",
												plugin: "pi.base",
												through: ["plugin.mid"],
												reason: { kind: "required", why: { kind: "base" } },
											},
										],
									};
								}
								if (req.plugins[0] === "pi.backup") {
									return {
										kind: "refused",
										refusals: [{ kind: "required", plugin: "pi.backup", why: { kind: "base" } }],
									};
								}
								return { kind: "delivered", switched: [], sources: [], record: null, states: [] };
							},
							apply: async () => {
								applySeq++;
								const seq = applySeq;
								if (nextApplyMode === "no_record") return { seq };
								if (nextApplyMode === "ok") {
									await lastApplyWatch.update({
										seq,
										appliedAt: Date.now(),
										steps: [{ name: "server", hosts: [{ kind: "reloaded", host: "server", failed: [] }] }],
										stopped: null,
										restartNeeded: [],
										comparison: { kind: "compared" },
									});
								} else if (nextApplyMode === "restart") {
									await lastApplyWatch.update({
										seq,
										appliedAt: Date.now(),
										steps: [{ name: "server", hosts: [{ kind: "reloaded", host: "server", failed: [] }] }],
										stopped: null,
										restartNeeded: ["server/index.ts"],
										comparison: { kind: "compared" },
									});
								} else if (nextApplyMode === "failed_host") {
									await lastApplyWatch.update({
										seq,
										appliedAt: Date.now(),
										steps: [
											{
												name: "server",
												hosts: [
													{
														kind: "reloaded",
														host: "server",
														failed: [{ plugin: "clickpm.odin", lines: ["syntax error line 10"] }],
													},
												],
											},
										],
										stopped: null,
										restartNeeded: [],
										comparison: { kind: "compared" },
									});
								} else {
									await lastApplyWatch.update({
										seq,
										appliedAt: Date.now(),
										steps: [],
										stopped: { step: "build", lines: ["tsc failed"] },
										restartNeeded: [],
										comparison: { kind: "compared" },
									});
								}
								return { seq };
							},
						});
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "S2-D Pi",
		});
		const abort = new AbortController();

		// 1. L2: files.read returns tooLarge (no binary) for > 1 MiB download, binary for <= 1 MiB download
		gitLocationMode = "ok";
		const largeRes = await backend.call("files.read", { session: "ses_1", path: "/repo/big.log" }, abort.signal);
		assert.equal(largeRes.tooLarge, true);
		assert.equal(largeRes.binary, undefined);
		assert.equal(largeRes.size, 1_572_864);
		const smallBinRes = await backend.call("files.read", { session: "ses_1", path: "/repo/img.png" }, abort.signal);
		assert.equal(smallBinRes.binary, true);
		assert.equal(smallBinRes.tooLarge, undefined);

		// 2. L3: Slow directory defers snap while status=="reading", emits on "read", preserves total during subsequent "reading"
		let slowSnap: unknown;
		const slowOps: StreamOp[] = [];
		const subPromise = backend.subscribe(
			"s_l3_slow",
			"files.tree",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					slowSnap = d;
				},
				emitOps: (o) => slowOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 30));
		assert.equal(slowSnap, undefined, "L3: Must not emit empty snap while initial directory read is still reading");

		await entriesWatch.update({
			rows: [{ name: "mod.odin", path: "/repo/mod.odin", kind: "file", size: 42, modified: 1, bucket: 1 }],
		});
		await statusWatch.update({ kind: "read", count: 50 });
		const unsubSlow = await subPromise;
		assert.deepEqual(slowSnap, {
			session: "ses_1",
			path: "/repo",
			total: 50,
			entries: [{ name: "mod.odin", path: "/repo/mod.odin", kind: "file", size: 42 }],
		});
		// Let async `home` metadata push settle before testing subsequent `reading` transition (S7-A A1).
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(slowOps.length, 1);
		assert.equal(slowOps[0]?.op, "replace_tree");
		if (slowOps[0]?.op === "replace_tree") {
			assert.equal(slowOps[0].home, "/repo");
			assert.equal(slowOps[0].total, 50);
		}
		// Subsequent re-read (`reading`) must NOT wipe `total` or emit a snapshot dropping `total`
		const opsBeforeReread = slowOps.length;
		await statusWatch.update({ kind: "reading" });
		assert.equal(slowOps.length, opsBeforeReread, "L3: Re-reading must preserve previous total without clearing it");
		unsubSlow();

		// 2b. L3: Aborting while waiting on slow initial read finishes cleanly and releases refs
		statusWatch = makeWatchable<TestFolderStatus>({ kind: "reading" });
		entriesWatch = makeWatchable<TestFolderEntries>({ rows: [] });
		const cancelAbort = new AbortController();
		let cancelledSnap: unknown;
		const cancelPromise = backend.subscribe(
			"s_l3_cancel",
			"files.tree",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					cancelledSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			cancelAbort.signal,
		);
		await new Promise((r) => setTimeout(r, 15));
		cancelAbort.abort();
		const unsubCancelled = await cancelPromise;
		unsubCancelled();
		assert.equal(cancelledSnap, undefined, "L3: Cancelled slow directory must not emit snap");

		// 2c. L3: statusWatch failing while waiting finishes cleanly and emits unavailable with error
		statusWatch = makeWatchable<TestFolderStatus>({ kind: "reading" });
		entriesWatch = makeWatchable<TestFolderEntries>({ rows: [] });
		let failedWatchSnap: unknown;
		const failWatchPromise = backend.subscribe(
			"s_l3_fail",
			"files.tree",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					failedWatchSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 15));
		await statusWatch.fail(new Error("watch dropped"));
		const unsubFailWatch = await failWatchPromise;
		assert.deepEqual(failedWatchSnap, {
			session: "ses_1",
			path: "/repo",
			state: "unavailable",
			error: "watch dropped",
			entries: [],
		});
		unsubFailWatch();

		// 3. L7: git.status distinguishes `reason: "noFolder"` vs machine offline `error`
		gitLocationMode = "none";
		allowAgentAndConv = true;
		let gsNoFolder: GitStatusSnap | undefined;
		const unsubGs1 = await backend.subscribe(
			"s_l7_nofolder",
			"git.status",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					gsNoFolder = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(gsNoFolder?.state, "unavailable");
		assert.equal(gsNoFolder?.reason, "noFolder");
		unsubGs1();

		gitLocationMode = "offline";
		let gsOffline: GitStatusSnap | undefined;
		const unsubGs2 = await backend.subscribe(
			"s_l7_offline",
			"git.status",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					gsOffline = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(gsOffline?.state, "unavailable");
		assert.equal(gsOffline?.reason, undefined);
		assert.equal(gsOffline?.error, "daemon offline");
		unsubGs2();

		// 4. M1: settings.overview omits `providers` when ManagedThingsList unreadable; includes plugin `state` and `locked`
		allowManagedThings = false;
		let settingsSnap: SettingsOverviewSnap | undefined;
		const unsubSet = await backend.subscribe(
			"s_m1_set",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					settingsSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(settingsSnap?.providers, undefined, "M1: Must omit providers when ManagedThingsList is unreadable");
		assert.equal(settingsSnap?.plugins?.length, 4);
		assert.equal(settingsSnap?.plugins?.[0]?.state, "changed");
		assert.equal(settingsSnap?.plugins?.[0]?.locked, undefined);
		assert.equal(settingsSnap?.plugins?.[1]?.state, "loaded");
		assert.equal(settingsSnap?.plugins?.[1]?.locked, true);
		assert.equal(settingsSnap?.plugins?.[2]?.state, "off");
		assert.equal(settingsSnap?.plugins?.[2]?.locked, true);
		assert.equal(settingsSnap?.plugins?.[3]?.state, "refused");
		assert.equal(settingsSnap?.plugins?.[3]?.locked, true);
		unsubSet();

		// 5. M1: home.overview sets `globalThingsState: "unavailable"` when unauthorized
		allowHomeThings = false;
		allowManagedThings = false;
		let homeSnap: HomeOverviewSnap | undefined;
		const unsubHome = await backend.subscribe(
			"s_m1_home",
			"home.overview",
			{},
			{
				emitSnap: (d) => {
					homeSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(homeSnap?.globalThingsState, "unavailable");
		unsubHome();

		// 6. M1: session.info sets `state: "unavailable"` when both agent & conversation are unreadable
		gitLocationMode = "none";
		allowAgentAndConv = false;
		let sinfoSnap: SessionInfoSnap | undefined;
		const unsubSinfo = await backend.subscribe(
			"s_m1_sinfo",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					sinfoSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(sinfoSnap?.state, "unavailable");
		unsubSinfo();

		// 7. M1: settings.toggle_plugin refusals explain `also`, `blocked`, `required` without auto-switching
		await assert.rejects(
			backend.call("settings.toggle_plugin", { id: "plugin.dep", enabled: true }, abort.signal),
			(err: unknown) => {
				const msg = (err as Error).message;
				return msg.includes("plugin.core") && msg.includes("plugin.old");
			},
		);
		await assert.rejects(
			backend.call("settings.toggle_plugin", { id: "plugin.blocked", enabled: false }, abort.signal),
			(err: unknown) => {
				const msg = (err as Error).message;
				return msg.includes("pi.base") && msg.includes("plugin.mid");
			},
		);
		await assert.rejects(
			backend.call("settings.toggle_plugin", { id: "pi.backup", enabled: false }, abort.signal),
			(err: unknown) => (err as Error).message.includes("pi.backup"),
		);

		// 8. M1: settings.apply_plugins inspects lastApply for failure and restartNeeded
		nextApplyMode = "ok";
		assert.deepEqual(await backend.call("settings.apply_plugins", {}, abort.signal), { ok: true });
		nextApplyMode = "restart";
		assert.deepEqual(await backend.call("settings.apply_plugins", {}, abort.signal), {
			ok: true,
			restartNeeded: true,
		});
		nextApplyMode = "failed_host";
		await assert.rejects(backend.call("settings.apply_plugins", {}, abort.signal), (err: unknown) =>
			(err as Error).message.includes("clickpm.odin"),
		);
		nextApplyMode = "stopped";
		await assert.rejects(backend.call("settings.apply_plugins", {}, abort.signal), (err: unknown) =>
			(err as Error).message.includes("tsc failed"),
		);
		// N6: the previous record is not this apply's outcome, so a record that never arrives is not a success
		nextApplyMode = "no_record";
		t.mock.timers.enable({ apis: ["setTimeout"] });
		const applied = assert.rejects(
			backend.call("settings.apply_plugins", {}, abort.signal),
			(err: unknown) =>
				(err as { code?: string }).code === "unavailable" && (err as Error).message.includes("could not be read"),
		);
		for (let i = 0; i < 20; i++) await new Promise((resolve) => setImmediate(resolve));
		t.mock.timers.tick(5_000);
		await applied;
		t.mock.timers.reset();

		assert.equal(openRefs, 0, "Zero leaked Chord references across L2/L3/L7/M1 tests");
	});

	it("R1: latest model read wins across session.info, models.list, and settings.overview, and switching models clears stale model facts immediately", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		type OfferedRow = {
			provider: string;
			name: string;
			providerName: string;
			models: Array<{ model: string; name: string; reasoning: boolean; contextWindow: number }>;
		};

		// Controlled queues for SessionModels.list calls so we can resolve older calls AFTER newer ones.
		const sessionModelResolvers: Array<PromiseWithResolvers<OfferedRow[]>> = [];
		const settingsModelResolvers: Array<PromiseWithResolvers<OfferedRow[]>> = [];
		const billingResolvers = new Map<string, PromiseWithResolvers<"api_key" | "oauth">>();

		const agentModel = makeWatchable<{ provider: string; model: string; thinking: string } | null>({
			provider: "prov_a",
			model: "model-a",
			thinking: "low",
		});
		const modelsComplete = makeWatchable(true);
		const modelsListed = makeWatchable({ rows: [{ provider: "prov_a", name: "A", at: 0 }], moreAfter: false });
		const settingsListed = makeWatchable({ rows: [{ provider: "prov_a", name: "A", at: 0 }], moreAfter: false });
		const choiceModel = makeWatchable<{ provider: string; model: string; thinking: string } | null>({
			provider: "prov_a",
			model: "model-a",
			thinking: "low",
		});
		const managedThings = makeWatchable({
			rows: [
				{
					thing: "prov_a",
					kind: "pi.providers.anthropic",
					implements: ModelProvider.name,
					name: "ProvA",
					from: "ws_root",
					hidden: false,
					available: true,
					letIn: true,
					blocked: null,
				},
			],
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_r1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeWatchable({ present: true, workspace: "ws_root", name: "Pi", parent: null }),
							activity: makeWatchable({
								touchedAt: 1,
								attention: "none",
								summary: { run: "idle", main: "1" },
							}),
						});
					case ThingsList.name:
						if (params?.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef(
							{
								model: agentModel,
								location: makeWatchable(null),
								conversations: makeWatchable({ rows: [] }),
							},
							["configure"],
						);
					case AgentConversation.name:
						return trackRef({ view: makeWatchable({ entries: [], docs: {} }) }, ["read"]);
					case ConversationChoice.name:
						return trackRef({ model: choiceModel });
					case ManagedThingsList.name:
						return trackRef({ list: managedThings });
					case SessionModels.name: {
						if (params?.agents === "new") {
							return trackRef(
								{
									complete: makeWatchable(true),
									listed: settingsListed,
									list: () => {
										const p = Promise.withResolvers<OfferedRow[]>();
										settingsModelResolvers.push(p);
										return p.promise;
									},
								},
								["worker"],
							);
						}
						return trackRef(
							{
								complete: modelsComplete,
								listed: modelsListed,
								list: () => {
									const p = Promise.withResolvers<OfferedRow[]>();
									sessionModelResolvers.push(p);
									return p.promise;
								},
							},
							["worker"],
						);
					}
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async ({ thing }) => {
			let p = billingResolvers.get(thing);
			if (p === undefined) {
				p = Promise.withResolvers<"api_key" | "oauth">();
				billingResolvers.set(thing, p);
			}
			const method = await p.promise;
			return trackRef({
				info: makeWatchable({
					providerType: "anthropic",
					providerName: "Prov",
					method,
					status: "signedIn" as const,
					catalog: { kind: "listed" as const },
				}),
			}) as never;
		};

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			asModelProvider,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();

		// --- Part A: session.info refreshModelFacts ---
		let infoSnap: SessionInfoSnap | undefined;
		const infoOps: StreamOp[] = [];
		const infoSubPromise = backend.subscribe(
			"s_r1_info",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					infoSnap = d;
				},
				emitOps: (o) => infoOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		// Let initial model-a facts resolve so model-a starts with tokensLimit=100_000 & billing="api-key".
		await new Promise((r) => setTimeout(r, 10));
		sessionModelResolvers.shift()?.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [{ model: "model-a", name: "A", reasoning: false, contextWindow: 100_000 }],
			},
		]);
		billingResolvers.get("prov_a")?.resolve("api_key");
		const unsubInfo = await infoSubPromise;
		await new Promise((r) => setTimeout(r, 10));
		const latestInfo = (): SessionInfoSnap => {
			const op = infoOps.at(-1);
			if (op?.op === "replace_session_info") {
				return {
					session: "ses_1",
					...(op.state !== undefined ? { state: op.state } : {}),
					overview: op.overview,
					trace: op.trace,
					...(op.prompt !== undefined ? { prompt: op.prompt } : {}),
					tasks: op.tasks,
				};
			}
			return infoSnap!;
		};
		assert.equal(latestInfo().overview.model, "model-a");
		assert.equal(latestInfo().overview.tokensLimit, 100_000);
		assert.equal(latestInfo().overview.billing, "api-key");

		// Switch to model-b: while model-b's read is pending, stale model-a tokensLimit/billing MUST be omitted immediately!
		const pModelB = agentModel.update({ provider: "prov_b", model: "model-b", thinking: "medium" });
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(latestInfo().overview.model, "model-b");
		assert.equal(
			latestInfo().overview.tokensLimit,
			undefined,
			"R1: Switching model must omit previous model's tokensLimit before new facts arrive",
		);
		assert.equal(
			latestInfo().overview.billing,
			undefined,
			"R1: Switching model must omit previous model's billing before new facts arrive",
		);
		const modelBListResolver = sessionModelResolvers.shift()!;

		// Switch again to model-c BEFORE model-b's read finishes; resolve model-c first, then model-b late!
		const pModelC = agentModel.update({ provider: "prov_c", model: "model-c", thinking: "high" });
		await new Promise((r) => setTimeout(r, 10));
		const modelCListResolver = sessionModelResolvers.shift()!;
		modelCListResolver.resolve([
			{
				provider: "prov_c",
				name: "C",
				providerName: "C",
				models: [{ model: "model-c", name: "C", reasoning: true, contextWindow: 300_000 }],
			},
		]);
		billingResolvers.get("prov_c")?.resolve("api_key");
		await pModelC;
		assert.equal(latestInfo().overview.model, "model-c");
		assert.equal(latestInfo().overview.tokensLimit, 300_000);
		assert.equal(latestInfo().overview.billing, "api-key");

		// Now resolve stale model-b late: MUST NOT overwrite model-c's 300_000 / "api-key"!
		modelBListResolver.resolve([
			{
				provider: "prov_b",
				name: "B",
				providerName: "B",
				models: [{ model: "model-b", name: "B", reasoning: false, contextWindow: 200_000 }],
			},
		]);
		billingResolvers.get("prov_b")?.resolve("oauth");
		await pModelB;
		assert.equal(latestInfo().overview.model, "model-c");
		assert.equal(
			latestInfo().overview.tokensLimit,
			300_000,
			"R1: Stale model read must not overwrite newer tokensLimit",
		);
		assert.equal(latestInfo().overview.billing, "api-key", "R1: Stale model read must not overwrite newer billing");
		unsubInfo();

		// --- Part B: models.list refreshRows ---
		let modelsSnap: ModelsListSnap | undefined;
		const modelsOps: StreamOp[] = [];
		const modelsSubPromise = backend.subscribe(
			"s_r1_models",
			"models.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					modelsSnap = d;
				},
				emitOps: (o) => modelsOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 10));
		sessionModelResolvers.shift()!.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [{ model: "m0", name: "M0", reasoning: false, contextWindow: 64_000 }],
			},
		]);
		const unsubModels = await modelsSubPromise;
		assert.equal(modelsSnap?.providers[0]?.models.length, 1);

		const pListed1 = modelsListed.update({ rows: [{ provider: "prov_a", name: "A", at: 1 }], moreAfter: false });
		await new Promise((r) => setTimeout(r, 10));
		const rowsResolver1 = sessionModelResolvers.shift()!;
		const pListed2 = modelsListed.update({ rows: [{ provider: "prov_a", name: "A", at: 2 }], moreAfter: false });
		await new Promise((r) => setTimeout(r, 10));
		const rowsResolver2 = sessionModelResolvers.shift()!;

		// Newer read resolves first with 2 models, older read resolves second with 1 model.
		rowsResolver2.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [
					{ model: "m1", name: "M1", reasoning: false, contextWindow: 64_000 },
					{ model: "m2", name: "M2", reasoning: true, contextWindow: 128_000 },
				],
			},
		]);
		await pListed2;
		rowsResolver1.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [{ model: "m_old", name: "Old", reasoning: false, contextWindow: 32_000 }],
			},
		]);
		await pListed1;
		const lastModelsOp = modelsOps.at(-1);
		assert.equal(lastModelsOp?.op, "replace_models");
		if (lastModelsOp?.op === "replace_models") {
			assert.deepEqual(
				lastModelsOp.providers[0]?.models.map((m) => m.model),
				["m1", "m2"],
				"R1: Stale refreshRows result must not overwrite newer models.list",
			);
		}
		unsubModels();

		// --- Part C: settings.overview refreshProviderModelCounts ---
		let settingsSnap: SettingsOverviewSnap | undefined;
		const settingsOps: StreamOp[] = [];
		const unsubSettings = await backend.subscribe(
			"s_r1_settings",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					settingsSnap = d;
				},
				emitOps: (o) => settingsOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.ok(settingsSnap !== undefined);
		await new Promise((r) => setTimeout(r, 10));
		const countsResolver1 = settingsModelResolvers.shift()!;
		const pCounts2 = settingsListed.update({ rows: [{ provider: "prov_a", name: "A", at: 2 }], moreAfter: false });
		await new Promise((r) => setTimeout(r, 10));
		const countsResolver2 = settingsModelResolvers.shift()!;

		// Newer read resolves first with 4 models, older read resolves second with 1 model.
		countsResolver2.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [
					{ model: "m1", name: "1", reasoning: false, contextWindow: 64_000 },
					{ model: "m2", name: "2", reasoning: false, contextWindow: 64_000 },
					{ model: "m3", name: "3", reasoning: false, contextWindow: 64_000 },
					{ model: "m4", name: "4", reasoning: false, contextWindow: 64_000 },
				],
			},
		]);
		await pCounts2;
		countsResolver1.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [{ model: "m_old", name: "Old", reasoning: false, contextWindow: 64_000 }],
			},
		]);
		await new Promise((r) => setTimeout(r, 10));
		const lastSettingsOp = settingsOps.at(-1);
		assert.equal(lastSettingsOp?.op, "replace_settings");
		if (lastSettingsOp?.op === "replace_settings") {
			assert.equal(
				lastSettingsOp.providers?.[0]?.modelsCount,
				4,
				"R1: Stale refreshProviderModelCounts result must not overwrite newer modelsCount",
			);
		}
		unsubSettings();

		await new Promise((r) => setTimeout(r, 10));
		assert.equal(openRefs, 0, "Zero leaked Chord references across R1 test");
	});

	it("R2: session.info emits initial snap without waiting on slow model facts, then pushes them via replace_session_info", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		const modelsComplete = makeWatchable(false);
		const billingGate = Promise.withResolvers<"oauth">();

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_r2",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeWatchable({ present: true, workspace: "ws_root", name: "Pi", parent: null }),
							activity: makeWatchable({
								touchedAt: 1,
								attention: "none",
								summary: { run: "idle", main: "1" },
							}),
						});
					case ThingsList.name:
						if (params?.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef({
							model: makeWatchable({ provider: "prov_slow", model: "claude-opus", thinking: "high" }),
							location: makeWatchable(null),
							conversations: makeWatchable({ rows: [] }),
						});
					case AgentConversation.name:
						return trackRef({ view: makeWatchable({ entries: [], docs: {} }) }, ["read"]);
					case SessionModels.name:
						return trackRef(
							{
								complete: modelsComplete,
								listed: makeWatchable({ rows: [], moreAfter: false }),
								list: async () => [
									{
										provider: "prov_slow",
										name: "Slow",
										providerName: "Slow",
										models: [{ model: "claude-opus", name: "Opus", reasoning: true, contextWindow: 200_000 }],
									},
								],
							},
							["worker"],
						);
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async () => {
			const method = await billingGate.promise;
			return trackRef({
				info: makeWatchable({
					providerType: "anthropic",
					providerName: "Slow",
					method,
					status: "signedIn" as const,
					catalog: { kind: "listed" as const },
				}),
			}) as never;
		};

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			asModelProvider,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();
		let snap: SessionInfoSnap | undefined;
		const ops: StreamOp[] = [];
		const subPromise = backend.subscribe(
			"s_r2",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: (o) => ops.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);

		// Must resolve immediately while SessionModels.complete is still false and billingGate is unresolved!
		const race = await Promise.race([
			subPromise.then((unsub) => ({ kind: "resolved" as const, unsub })),
			new Promise<{ kind: "timed_out" }>((resolve) => setTimeout(() => resolve({ kind: "timed_out" }), 50)),
		]);
		assert.equal(race.kind, "resolved", "R2: session.info initial snap must not wait on slow model facts");
		assert.equal(snap?.overview.model, "claude-opus");
		assert.equal(snap?.overview.thinking, "high");
		assert.equal(snap?.overview.tokensLimit, undefined);
		assert.equal(snap?.overview.billing, undefined);

		// Once model facts finish, replace_session_info supplies tokensLimit and billing.
		await modelsComplete.update(true);
		billingGate.resolve("oauth");
		await new Promise((r) => setTimeout(r, 20));
		const lastOp = ops.at(-1);
		assert.equal(lastOp?.op, "replace_session_info");
		if (lastOp?.op === "replace_session_info") {
			assert.equal(lastOp.overview.tokensLimit, 200_000);
			assert.equal(lastOp.overview.billing, "subscription");
		}

		if (race.kind === "resolved") race.unsub();
		assert.equal(openRefs, 0, "Zero leaked Chord references across R2 test");
	});

	it("R3: models.list and S3 call methods release every reference on success, refusal, mid-subscribe cancel, and complete=false timeout", async (t) => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		let modelsMode: "ok" | "forbidden" | "never_complete" = "ok";
		let allowTicks = true;
		let withdrawResult: "withdrawn" | "gone" = "withdrawn";
		const compactCalls: unknown[] = [];
		const setModelCalls: unknown[] = [];
		const renameCalls: unknown[] = [];

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_r3_refs",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef(
							{
								info: makeWatchable({ present: true, workspace: "ses_1", name: "Demo", parent: "ws_root" }),
								activity: makeWatchable({
									touchedAt: 1,
									attention: "none",
									summary: { run: "idle", main: "1" },
								}),
								setName: async (args: unknown) => {
									renameCalls.push(args);
									return null;
								},
							},
							allowTicks ? ["rename"] : [],
						);
					case ThingsList.name:
						if (params?.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef(
							{
								model: makeWatchable({ provider: "prov_1", model: "m1", thinking: "low" }),
								location: makeWatchable(null),
								conversations: makeWatchable({ rows: [] }),
								setModel: async (args: unknown) => {
									setModelCalls.push(args);
									return null;
								},
							},
							allowTicks ? ["configure"] : [],
						);
					case AgentConversation.name:
						return trackRef(
							{
								view: makeWatchable({
									entries: [],
									docs: {
										"pi.inbox": {
											items: [
												{
													id: 7,
													mode: "followUp",
													content: "Queued note",
													entry: {
														kind: "pi.input",
														data: { author: { kind: "person", person: "per_1", name: "Alice" } },
													},
												},
											],
										},
									},
								}),
								withdraw: async () => withdrawResult,
								compact: async (args: unknown) => {
									compactCalls.push(args);
									return null;
								},
							},
							allowTicks ? ["read", "send", "configure"] : ["read"],
						);
					case ConversationChoice.name:
						return trackRef({ model: makeWatchable({ provider: "prov_1", model: "m1", thinking: "low" }) });
					case SessionModels.name: {
						if (modelsMode === "forbidden") throw forbidden("No model access");
						const complete = makeWatchable(modelsMode === "ok");
						return trackRef(
							{
								complete,
								listed: makeWatchable({ rows: [], moreAfter: false }),
								list: async () => [
									{
										provider: "prov_1",
										name: "Prov",
										providerName: "Prov",
										models: [{ model: "m1", name: "M1", reasoning: true, contextWindow: 128_000 }],
									},
								],
							},
							["worker"],
						);
					}
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();

		// 1. models.list success -> unsub releases all refs.
		let mSnap: ModelsListSnap | undefined;
		const unsubOk = await backend.subscribe(
			"s_m_ok",
			"models.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					mSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		assert.equal(mSnap?.partial, undefined);
		assert.equal(mSnap?.providers.length, 1);
		unsubOk();
		assert.equal(openRefs, 0, "models.list success must release all refs");

		// 2. models.list forbidden -> emits state="unavailable" & releases all refs.
		modelsMode = "forbidden";
		let mForbid: ModelsListSnap | undefined;
		const unsubForbid = await backend.subscribe(
			"s_m_forbid",
			"models.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					mForbid = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		assert.equal(mForbid?.state, "unavailable");
		assert.match(mForbid?.error ?? "", /No model access/);
		unsubForbid();
		assert.equal(openRefs, 0, "models.list refusal must release all refs");

		// 3. models.list cancelled mid-subscribe while complete stays false -> zero leaks and no snap/ops emitted.
		modelsMode = "never_complete";
		const cancelAc = new AbortController();
		let mCancelled: ModelsListSnap | undefined;
		const mCancelledOps: StreamOp[] = [];
		const cancelPromise = backend.subscribe(
			"s_m_cancel",
			"models.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					mCancelled = d;
				},
				emitOps: (o) => mCancelledOps.push(...o),
				emitError: () => {},
			},
			cancelAc.signal,
		);
		await new Promise((r) => setTimeout(r, 15));
		cancelAc.abort();
		const unsubCancel = await cancelPromise;
		unsubCancel();
		assert.equal(mCancelled, undefined, "R3/T5: Cancelled models.list subscription must not emit snap");
		assert.deepEqual(mCancelledOps, [], "R3/T5: Cancelled models.list subscription must not emit ops");
		assert.equal(openRefs, 0, "models.list mid-subscribe cancel must release all refs");

		// 4. models.list where complete stays false until 5s timeout -> emits partial:true & releases all refs.
		t.mock.timers.enable({ apis: ["setTimeout"] });
		let mPartial: ModelsListSnap | undefined;
		const partialPromise = backend.subscribe(
			"s_m_partial",
			"models.list",
			{ session: "ses_1" },
			{
				emitSnap: (d) => {
					mPartial = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		for (let i = 0; i < 20; i++) await new Promise((resolve) => setImmediate(resolve));
		t.mock.timers.tick(5_000);
		const unsubPartial = await partialPromise;
		t.mock.timers.reset();
		assert.equal(mPartial?.partial, true);
		assert.equal(mPartial?.providers.length, 1);
		unsubPartial();
		assert.equal(openRefs, 0, "models.list complete=false timeout must release all refs");

		// 5. Four S3 methods: success & refused -> zero leaked refs in every case.
		allowTicks = true;
		withdrawResult = "withdrawn";
		assert.deepEqual(await backend.call("transcript.withdraw", { session: "ses_1", item: 7 }, abort.signal), {
			result: "withdrawn",
			text: "Queued note",
		});
		withdrawResult = "gone";
		assert.deepEqual(await backend.call("transcript.withdraw", { session: "ses_1", item: 7 }, abort.signal), {
			result: "gone",
		});
		assert.deepEqual(
			await backend.call(
				"session.set_model",
				{ session: "ses_1", provider: "prov_1", model: "m1", thinking: "high" },
				abort.signal,
			),
			{ ok: true },
		);
		assert.deepEqual(
			await backend.call("session.compact", { session: "ses_1", instructions: "Keep facts" }, abort.signal),
			{ ok: true },
		);
		assert.deepEqual(await backend.call("session.compact", { session: "ses_1" }, abort.signal), { ok: true });
		assert.deepEqual(await backend.call("sessions.rename", { session: "ses_1", title: "New Name" }, abort.signal), {
			ok: true,
		});
		assert.equal(setModelCalls.length, 1);
		assert.equal(compactCalls.length, 2);
		assert.equal(renameCalls.length, 1);
		assert.equal(openRefs, 0, "S3 call methods success must release all refs");

		allowTicks = false;
		await assert.rejects(
			backend.call("transcript.withdraw", { session: "ses_1", item: 7 }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		await assert.rejects(
			backend.call(
				"session.set_model",
				{ session: "ses_1", provider: "prov_1", model: "m1", thinking: "low" },
				abort.signal,
			),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		await assert.rejects(
			backend.call("session.compact", { session: "ses_1" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		await assert.rejects(
			backend.call("sessions.rename", { session: "ses_1", title: "Denied" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		assert.equal(openRefs, 0, "S3 call methods refusal must release all refs");
	});

	it("T1: thinking-only change keeps tokensLimit/billing on every frame, preserves in-flight reads, and retries when previous facts were undefined", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		type OfferedRow = {
			provider: string;
			name: string;
			providerName: string;
			models: Array<{
				model: string;
				name: string;
				reasoning: boolean;
				contextWindow: number;
				cost: { input: number; output: number; cacheRead: number; cacheWrite: number };
			}>;
		};

		let listCalls = 0;
		let billingCalls = 0;
		const listResolvers: Array<PromiseWithResolvers<OfferedRow[]>> = [];
		const billingResolvers: Array<PromiseWithResolvers<"api_key" | "oauth" | undefined>> = [];

		const agentModel = makeWatchable<{ provider: string; model: string; thinking: string } | null>({
			provider: "prov_a",
			model: "model-a",
			thinking: "low",
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_t1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeWatchable({ present: true, workspace: "ses_1", name: "S1", parent: "ws_root" }),
							activity: makeWatchable({
								touchedAt: 1,
								attention: "none",
								summary: { run: "idle", main: "1" },
							}),
						});
					case ThingsList.name:
						if (params?.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef({
							model: agentModel,
							location: makeWatchable(null),
							conversations: makeWatchable({ rows: [] }),
						});
					case AgentConversation.name:
						return trackRef({ view: makeWatchable({ entries: [], docs: {} }) }, ["read"]);
					case SessionModels.name:
						return trackRef(
							{
								complete: makeWatchable(true),
								listed: makeWatchable({ rows: [{ provider: "prov_a", name: "A", at: 0 }], moreAfter: false }),
								list: () => {
									listCalls++;
									const p = Promise.withResolvers<OfferedRow[]>();
									listResolvers.push(p);
									return p.promise;
								},
							},
							["worker"],
						);
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async () => {
			billingCalls++;
			const p = Promise.withResolvers<"api_key" | "oauth" | undefined>();
			billingResolvers.push(p);
			const method = await p.promise;
			if (method === undefined) throw forbidden("No provider access");
			return trackRef({
				info: makeWatchable({
					providerType: "anthropic",
					providerName: "Prov",
					method,
					status: "signedIn" as const,
					catalog: { kind: "listed" as const },
				}),
			}) as never;
		};

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			asModelProvider,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});

		const abort = new AbortController();
		const ops: StreamOp[] = [];
		const unsub = await backend.subscribe(
			"s_t1",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: () => {},
				emitOps: (o) => ops.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);

		// 1. Change thinking WHILE initial read is still in flight -> in-flight read must NOT be discarded!
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(listCalls, 1);
		assert.equal(billingCalls, 1);
		const pInFlight = agentModel.update({ provider: "prov_a", model: "model-a", thinking: "medium" });
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(listCalls, 1, "T1: Thinking change while initial read is in flight must reuse it");
		assert.equal(billingCalls, 1, "T1: Thinking change while initial read is in flight must reuse it");
		listResolvers.shift()!.resolve([
			{
				provider: "prov_a",
				name: "A",
				providerName: "A",
				models: [
					{
						model: "model-a",
						name: "A",
						reasoning: true,
						contextWindow: 128_000,
						cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
					},
				],
			},
		]);
		billingResolvers.shift()!.resolve("api_key");
		await pInFlight;
		await new Promise((r) => setTimeout(r, 10));
		const settled = ops.at(-1);
		assert.equal(settled?.op, "replace_session_info");
		if (settled?.op === "replace_session_info") {
			assert.equal(settled.overview.thinking, "medium");
			assert.equal(settled.overview.tokensLimit, 128_000);
			assert.equal(settled.overview.billing, "api-key");
		}

		// 2. Change ONLY thinking after facts are loaded -> every emitted frame keeps tokensLimit & billing, no re-read.
		const beforeCount = ops.length;
		await agentModel.update({ provider: "prov_a", model: "model-a", thinking: "high" });
		await new Promise((r) => setTimeout(r, 10));
		const thinkingOps = ops.slice(beforeCount).filter((op) => op.op === "replace_session_info");
		assert.equal(thinkingOps.length, 1);
		for (const op of thinkingOps) {
			assert.equal(op.overview.thinking, "high");
			assert.equal(
				op.overview.tokensLimit,
				128_000,
				"T1: tokensLimit must not flicker to undefined on thinking change",
			);
			assert.equal(op.overview.billing, "api-key", "T1: billing must not flicker to undefined on thinking change");
		}
		assert.equal(listCalls, 1, "T1: Thinking-only change must not re-read SessionModels");
		assert.equal(billingCalls, 1, "T1: Thinking-only change must not re-read billing");

		// 3. Switch to model-b whose first read fails (returns undefined) -> thinking change is allowed to retry!
		const pModelB = agentModel.update({ provider: "prov_b", model: "model-b", thinking: "low" });
		await new Promise((r) => setTimeout(r, 10));
		// R1 preserved: switching model immediately omits old model-a numbers.
		const switchedOp = ops.at(-1);
		assert.equal(switchedOp?.op, "replace_session_info");
		if (switchedOp?.op === "replace_session_info") {
			assert.equal(switchedOp.overview.model, "model-b");
			assert.equal(switchedOp.overview.tokensLimit, undefined);
			assert.equal(switchedOp.overview.billing, undefined);
		}
		// Resolve first model-b read with empty models & refused billing (both undefined).
		// Note: T3 fast-path list() finds nothing, then complete=true resolves immediately and calls list() once more.
		listResolvers.shift()!.resolve([]);
		billingResolvers.shift()!.resolve(undefined);
		await new Promise((r) => setTimeout(r, 10));
		while (listResolvers.length > 0) listResolvers.shift()!.resolve([]);
		await pModelB;

		const retryPromise = agentModel.update({ provider: "prov_b", model: "model-b", thinking: "high" });
		await new Promise((r) => setTimeout(r, 10));
		assert.ok(listResolvers.length >= 1, "T1: Thinking change must allow retrying undefined tokensLimit");
		assert.ok(billingResolvers.length >= 1, "T1: Thinking change must allow retrying undefined billing");
		listResolvers.shift()!.resolve([
			{
				provider: "prov_b",
				name: "B",
				providerName: "B",
				models: [
					{
						model: "model-b",
						name: "B",
						reasoning: true,
						contextWindow: 256_000,
						cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
					},
				],
			},
		]);
		billingResolvers.shift()!.resolve("oauth");
		await retryPromise;
		const retriedOp = ops.at(-1);
		assert.equal(retriedOp?.op, "replace_session_info");
		if (retriedOp?.op === "replace_session_info") {
			assert.equal(retriedOp.overview.thinking, "high");
			assert.equal(retriedOp.overview.tokensLimit, 256_000);
			assert.equal(retriedOp.overview.billing, "subscription");
		}

		unsub();
		assert.equal(openRefs, 0, "Zero leaked Chord references across T1 test");
	});

	it("T2: models.list initial snap is non-empty when listed changes mid-wait, counts 5s once, and post-snap rereads do not starve or invert order", async (t) => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		type OfferedRow = {
			provider: string;
			name: string;
			providerName: string;
			models: Array<{
				model: string;
				name: string;
				reasoning: boolean;
				contextWindow: number;
				cost: { input: number; output: number; cacheRead: number; cacheWrite: number };
			}>;
		};
		const makeRow = (provider: string, model: string): OfferedRow => ({
			provider,
			name: provider,
			providerName: provider,
			models: [
				{
					model,
					name: model,
					reasoning: true,
					contextWindow: 128_000,
					cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
				},
			],
		});

		type ListedPage = {
			rows: Array<{ provider: string; name: string; at: number }>;
			moreAfter: boolean;
		};
		let currentRows: OfferedRow[] = [];
		let manualListQueue: Array<PromiseWithResolvers<OfferedRow[]>> | undefined;
		let completeWatch = makeWatchable<boolean>(false);
		let listedWatch = makeWatchable<ListedPage>({
			rows: [],
			moreAfter: false,
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_t2",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeWatchable({ present: true, workspace: "ses_1", name: "S1", parent: "ws_root" }),
							activity: makeWatchable({
								touchedAt: 1,
								attention: "none",
								summary: { run: "idle", main: "1" },
							}),
						});
					case ThingsList.name:
						if (params?.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef(
							{
								model: makeWatchable(null),
								location: makeWatchable(null),
								conversations: makeWatchable({ rows: [] }),
							},
							["configure"],
						);
					case ConversationChoice.name:
						return trackRef({ model: makeWatchable(null) });
					case SessionModels.name:
						return trackRef(
							{
								complete: completeWatch,
								listed: listedWatch,
								list: async () => {
									if (manualListQueue !== undefined) {
										const p = Promise.withResolvers<OfferedRow[]>();
										manualListQueue.push(p);
										return p.promise;
									}
									return currentRows;
								},
							},
							["worker"],
						);
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();
		const flushMicrotasks = async (): Promise<void> => {
			for (let i = 0; i < 20; i++) await new Promise((resolve) => setImmediate(resolve));
		};

		// Part A: `listed` changes while waiting for `complete`, then `complete` becomes true -> initial snap has latest rows (NOT empty!).
		t.mock.timers.enable({ apis: ["setTimeout"] });
		try {
			let snapA: ModelsListSnap | undefined;
			const subA = backend.subscribe(
				"s_t2_a",
				"models.list",
				{ session: "ses_1" },
				{
					emitSnap: (d) => {
						snapA = d;
					},
					emitOps: () => {},
					emitError: (c, m) => {
						throw new Error(`${c}: ${m}`);
					},
				},
				abort.signal,
			);
			await flushMicrotasks();
			currentRows = [makeRow("prov_1", "m1")];
			const pListedA = listedWatch.update({
				rows: [{ provider: "prov_1", name: "prov_1", at: 0 }],
				moreAfter: false,
			});
			t.mock.timers.tick(1_000);
			await flushMicrotasks();
			currentRows = [makeRow("prov_1", "m1"), makeRow("prov_2", "m2")];
			await completeWatch.update(true);
			const unsubA = await subA;
			await pListedA;
			assert.equal(snapA?.partial, undefined, "T2: Initial snap must not be partial once complete is true");
			assert.deepEqual(
				snapA?.providers.map((p) => p.provider),
				["prov_1", "prov_2"],
				"T2: Initial snap must carry latest rows instead of empty list",
			);
			unsubA();

			// Part B: `listed` changes at 2s and 4s while `complete` stays false -> total wait is still 5s from subscribe!
			completeWatch = makeWatchable<boolean>(false);
			listedWatch = makeWatchable<ListedPage>({ rows: [], moreAfter: false });
			currentRows = [];
			let snapB: ModelsListSnap | undefined;
			const getSnapB = (): ModelsListSnap | undefined => snapB;
			const subB = backend.subscribe(
				"s_t2_b",
				"models.list",
				{ session: "ses_1" },
				{
					emitSnap: (d) => {
						snapB = d;
					},
					emitOps: () => {},
					emitError: (c, m) => {
						throw new Error(`${c}: ${m}`);
					},
				},
				abort.signal,
			);
			await flushMicrotasks();
			t.mock.timers.tick(2_000);
			currentRows = [makeRow("prov_1", "m1")];
			const pListedB1 = listedWatch.update({
				rows: [{ provider: "prov_1", name: "prov_1", at: 0 }],
				moreAfter: false,
			});
			await flushMicrotasks();
			t.mock.timers.tick(2_000);
			currentRows = [makeRow("prov_1", "m1"), makeRow("prov_2", "m2")];
			const pListedB2 = listedWatch.update({
				rows: [
					{ provider: "prov_1", name: "prov_1", at: 0 },
					{ provider: "prov_2", name: "prov_2", at: 1 },
				],
				moreAfter: false,
			});
			await flushMicrotasks();
			assert.equal(getSnapB(), undefined, "T2: Must still wait until 5s total elapsed");
			// Only 1s left to reach 5s from subscribe start!
			t.mock.timers.tick(1_000);
			const unsubB = await subB;
			try {
				const finalSnapB = getSnapB();
				assert.equal(finalSnapB?.partial, true);
				assert.deepEqual(
					finalSnapB?.providers.map((p) => p.provider),
					["prov_1", "prov_2"],
					"T2: At 5s deadline, initial snap emits already-listed rows instead of empty list",
				);
			} finally {
				unsubB();
				await Promise.all([pListedB1, pListedB2]);
			}

			// Part C: Post-snap frequent changes while `complete` is still false must NOT wait 5s, must NOT starve, and must NOT invert order.
			const opsC: StreamOp[] = [];
			completeWatch = makeWatchable<boolean>(true);
			listedWatch = makeWatchable<ListedPage>({
				rows: [{ provider: "prov_1", name: "prov_1", at: 0 }],
				moreAfter: false,
			});
			currentRows = [makeRow("prov_1", "m1")];
			const unsubC = await backend.subscribe(
				"s_t2_c",
				"models.list",
				{ session: "ses_1" },
				{
					emitSnap: () => {},
					emitOps: (o) => opsC.push(...o),
					emitError: (c, m) => {
						throw new Error(`${c}: ${m}`);
					},
				},
				abort.signal,
			);
			// Flip complete=false and trigger rapid listed changes with manual list resolution (zero timer ticks needed!).
			manualListQueue = [];
			const pCompleteFalse = completeWatch.update(false);
			await flushMicrotasks();
			const r1 = manualListQueue.shift()!;
			const pListedNext = listedWatch.update({
				rows: [
					{ provider: "prov_1", name: "prov_1", at: 0 },
					{ provider: "prov_2", name: "prov_2", at: 1 },
				],
				moreAfter: false,
			});
			await flushMicrotasks();
			const r2 = manualListQueue.shift()!;
			// Resolve r1 while r2 is still pending -> r1 MUST still update UI (no starvation under frequent changes)!
			r1.resolve([makeRow("prov_1", "m1_v2")]);
			await pCompleteFalse;
			await flushMicrotasks();
			const afterR1 = opsC.at(-1);
			assert.equal(
				afterR1?.op,
				"replace_models",
				"T2: In-order read must publish even while a newer read is in flight",
			);
			if (afterR1?.op === "replace_models") {
				assert.equal(afterR1.providers[0]?.models[0]?.model, "m1_v2");
			}
			// Now resolve r2 -> updates to r2.
			r2.resolve([makeRow("prov_1", "m1_v2"), makeRow("prov_2", "m2")]);
			await pListedNext;
			await flushMicrotasks();
			const afterR2 = opsC.at(-1);
			assert.equal(afterR2?.op, "replace_models");
			if (afterR2?.op === "replace_models") {
				assert.deepEqual(
					afterR2.providers.map((p) => p.provider),
					["prov_1", "prov_2"],
				);
			}
			// Now launch r3 and r4, resolve r4 BEFORE r3 -> r3 must NOT overwrite r4!
			const p3 = listedWatch.update({ rows: [{ provider: "prov_3", name: "prov_3", at: 0 }], moreAfter: false });
			await flushMicrotasks();
			const r3 = manualListQueue.shift()!;
			const p4 = listedWatch.update({ rows: [{ provider: "prov_4", name: "prov_4", at: 0 }], moreAfter: false });
			await flushMicrotasks();
			const r4 = manualListQueue.shift()!;
			r4.resolve([makeRow("prov_4", "m4")]);
			await p4;
			r3.resolve([makeRow("prov_3", "m3")]);
			await p3;
			await flushMicrotasks();
			const afterR4 = opsC.at(-1);
			assert.equal(afterR4?.op, "replace_models");
			if (afterR4?.op === "replace_models") {
				assert.deepEqual(
					afterR4.providers.map((p) => p.provider),
					["prov_4"],
					"T2/R1: Older read finishing after newer read must be ignored",
				);
			}
			unsubC();
		} finally {
			t.mock.timers.reset();
		}

		assert.equal(openRefs, 0, "Zero leaked Chord references across T2 test");
	});

	it("T3: readContextWindow uses already-listed model immediately when complete is false, waits only when missing, and releases refs on both paths", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		let completeWatch = makeWatchable(false);
		let offeredRows: Array<{
			provider: string;
			name: string;
			providerName: string;
			models: Array<{
				model: string;
				name: string;
				reasoning: boolean;
				contextWindow: number;
				cost: { input: number; output: number; cacheRead: number; cacheWrite: number };
			}>;
		}> = [
			{
				provider: "prov_ready",
				name: "Ready",
				providerName: "Ready",
				models: [
					{
						model: "m-ready",
						name: "Ready",
						reasoning: false,
						contextWindow: 128_000,
						cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
					},
				],
			},
		];
		const agentModel = makeWatchable<{ provider: string; model: string; thinking: string } | null>({
			provider: "prov_ready",
			model: "m-ready",
			thinking: "low",
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_t3",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeWatchable({ present: true, workspace: "ses_1", name: "S1", parent: "ws_root" }),
							activity: makeWatchable({
								touchedAt: 1,
								attention: "none",
								summary: { run: "idle", main: "1" },
							}),
						});
					case ThingsList.name:
						if (params?.kind === AgentKind.name) {
							return trackRef({
								list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
							});
						}
						return trackRef({ list: makeWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef({
							model: agentModel,
							location: makeWatchable(null),
							conversations: makeWatchable({ rows: [] }),
						});
					case AgentConversation.name:
						return trackRef({ view: makeWatchable({ entries: [], docs: {} }) }, ["read"]);
					case SessionModels.name:
						return trackRef(
							{
								complete: completeWatch,
								listed: makeWatchable({ rows: [], moreAfter: false }),
								list: async () => offeredRows,
							},
							["worker"],
						);
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();

		// Path 1 (fast path): complete is FALSE (another provider is still loading), but current model IS already listed ->
		// tokensLimit must arrive immediately without waiting 5s!
		const opsFast: StreamOp[] = [];
		const unsubFast = await backend.subscribe(
			"s_t3_fast",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: () => {},
				emitOps: (o) => opsFast.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 30));
		const fastOp = opsFast.at(-1);
		assert.equal(fastOp?.op, "replace_session_info", "T3: Already-listed model must not wait for complete=true");
		if (fastOp?.op === "replace_session_info") {
			assert.equal(fastOp.overview.tokensLimit, 128_000);
		}
		unsubFast();
		assert.equal(openRefs, 0, "T3 fast path must release all refs");

		// Path 2 (slow path): current model is NOT listed yet while complete is false -> waits for complete, then finds it.
		completeWatch = makeWatchable(false);
		offeredRows = [];
		await agentModel.update({ provider: "prov_slow", model: "m-slow", thinking: "high" });
		const opsSlow: StreamOp[] = [];
		const unsubSlow = await backend.subscribe(
			"s_t3_slow",
			"session.info",
			{ session: "ses_1" },
			{
				emitSnap: () => {},
				emitOps: (o) => opsSlow.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 20));
		assert.equal(opsSlow.length, 0, "T3: Missing model waits for complete=true");
		offeredRows = [
			{
				provider: "prov_slow",
				name: "Slow",
				providerName: "Slow",
				models: [
					{
						model: "m-slow",
						name: "Slow",
						reasoning: true,
						contextWindow: 256_000,
						cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
					},
				],
			},
		];
		await completeWatch.update(true);
		await new Promise((r) => setTimeout(r, 20));
		const slowOp = opsSlow.at(-1);
		assert.equal(slowOp?.op, "replace_session_info");
		if (slowOp?.op === "replace_session_info") {
			assert.equal(slowOp.overview.tokensLimit, 256_000);
		}
		unsubSlow();
		assert.equal(openRefs, 0, "T3 slow path must release all refs");
	});

	it("B1: maps history why, asker, by, answer, and anchor per settledOf rules with UTF-16 surrogate-safe truncation", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(obj: T) => {
			openRefs++;
			let released = false;
			return {
				...obj,
				granted: new Set<string>(),
				release() {
					if (!released) {
						released = true;
						openRefs--;
					}
				},
			};
		};

		// 998 'a' + '😀' (2 UTF-16 units) + 'b' = 1001 UTF-16 units -> must truncate to 998 'a' + '…' (no lone surrogate!)
		const longWithEmojiAtBoundary = `${"a".repeat(998)}😀b`;
		const exact1000 = "x".repeat(1000);
		const closedRows = [
			// 1. Single named responder on Question -> uses responder's name and own answer (not outcome.result)
			{
				request: "h_one_person",
				type: Question.name,
				workspace: "ses_1",
				place: "Session One",
				asker: "Agent A",
				why: exact1000,
				description: "Pick one",
				raisedAt: 100,
				conversation: { session: "ses_1", key: "1", toolCall: "tc_1/c2" },
				outcome: {
					request: "h_one_person",
					kind: "resolved",
					at: 200,
					result: { text: "from-result" },
					answers: [
						{ person: "per_1", name: "Ann", answer: { text: "from-person" } },
						{ person: "per_2", name: "Vic", answer: null },
					],
				},
			},
			// 2. Fallback to row.answers when outcome.answers is omitted + UTF-16 truncation at emoji boundary
			{
				request: "h_fallback_answers",
				type: Question.name,
				workspace: "ses_1",
				place: "Session One",
				asker: "Agent B",
				why: longWithEmojiAtBoundary,
				description: "Long reply",
				raisedAt: 100,
				answers: [{ person: "per_1", name: "Ann", answer: { text: longWithEmojiAtBoundary } }],
				outcome: { request: "h_fallback_answers", kind: "resolved", at: 201 },
			},
			// 3. Multiple responders -> no `by`, uses `outcome.result`
			{
				request: "h_multi_person",
				type: Question.name,
				workspace: "ses_1",
				place: "Session One",
				asker: "Agent C",
				why: "",
				description: "Vote",
				raisedAt: 100,
				outcome: {
					request: "h_multi_person",
					kind: "resolved",
					at: 202,
					result: { text: "consensus" },
					answers: [
						{ person: "per_1", name: "Ann", answer: { text: "a" } },
						{ person: "per_2", name: "Vic", answer: { text: "b" } },
					],
				},
			},
			// 4. Non-question kind resolved -> keeps `by`, omits `answer` even if object has text
			{
				request: "h_non_question",
				type: "pi.things.elevation",
				workspace: "ses_1",
				place: "Session One",
				asker: "Agent D",
				why: "Needs admin",
				description: "Admin",
				raisedAt: 100,
				outcome: {
					request: "h_non_question",
					kind: "resolved",
					at: 203,
					result: { text: "should-not-parse" },
					answers: [{ person: "per_1", name: "Ann", answer: { text: "should-not-parse" } }],
				},
			},
			// 5. Declined with name vs without name
			{
				request: "h_declined_named",
				type: Question.name,
				workspace: "ses_1",
				place: "Session One",
				asker: "Agent E",
				why: "",
				description: "Declined 1",
				raisedAt: 100,
				outcome: { request: "h_declined_named", kind: "declined", at: 204, by: "per_2", name: "Vic" },
			},
			{
				request: "h_declined_anon",
				type: Question.name,
				workspace: "ses_1",
				place: "Session One",
				asker: "Agent E",
				why: "",
				description: "Declined 2",
				raisedAt: 100,
				outcome: { request: "h_declined_anon", kind: "declined", at: 205 },
			},
		];

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Ann", signIn: "si_1" },
			incarnation: "inc_b1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				if (Type.name === RequestInbox.name) {
					return trackRef({
						revision: makeWatchable("rev_1"),
						count: async () => 0,
						actionablePage: async () => ({ rows: [] }),
						page: async () => ({ rows: closedRows }),
					});
				}
				throw new Error(`Unexpected get: ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();
		let snap: InboxListSnap | undefined;
		const unsub = await backend.subscribe(
			"s_b1",
			"inbox.list",
			{},
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.ok(snap?.history !== undefined);
		const byId = new Map(snap.history.map((h) => [h.id, h]));

		const h1 = byId.get("h_one_person")!;
		assert.equal(h1.by, "Ann");
		assert.equal(h1.answer, "from-person");
		assert.equal(h1.why, exact1000);
		assert.equal(h1.asker, "Agent A");
		assert.deepEqual(h1.anchor, { session: "ses_1", conversation: "1", entryId: "tool_tc_1" });

		const h2 = byId.get("h_fallback_answers")!;
		assert.equal(h2.by, "Ann");
		assert.equal(h2.why, `${"a".repeat(998)}…`);
		assert.equal(h2.answer, `${"a".repeat(998)}…`);
		// Confirm no lone UTF-16 surrogates!
		assert.equal(h2.answer?.isWellFormed(), true);

		const h3 = byId.get("h_multi_person")!;
		assert.equal(h3.by, undefined);
		assert.equal(h3.answer, "consensus");

		const h4 = byId.get("h_non_question")!;
		assert.equal(h4.by, "Ann");
		assert.equal(h4.answer, undefined);

		const h5 = byId.get("h_declined_named")!;
		assert.equal(h5.by, "Vic");
		assert.equal(h5.answer, undefined);

		const h6 = byId.get("h_declined_anon")!;
		assert.equal(h6.by, undefined);

		unsub();
		assert.equal(openRefs, 0, "B1 test must release all Chord refs");
	});

	it("C1: transcript.stop checks stop permission first, withdraws own non-empty items before abort, and preserves text on stopError", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
			openRefs++;
			let released = false;
			return {
				...obj,
				granted: new Set(ticks),
				release: () => {
					if (!released) {
						released = true;
						openRefs--;
					}
				},
			};
		};

		let convTicks: string[] = ["read", "send", "stop"];
		let abortError: Error | undefined;
		const withdrawBehavior: Record<number, "withdrawn" | "gone" | "throw"> = {
			10: "withdrawn",
			12: "gone",
			14: "throw",
			15: "withdrawn",
		};
		let queueItems: unknown[] = [
			{
				id: 10,
				mode: "followUp",
				content: "First mine",
				entry: { kind: INPUT_ENTRY, data: { author: { kind: "person", person: "per_1", name: "Alice" } } },
			},
			{
				id: 11,
				mode: "steer",
				content: "Pat's message",
				entry: { kind: INPUT_ENTRY, data: { author: { kind: "person", person: "per_2", name: "Pat" } } },
			},
			{
				id: 12,
				mode: "followUp",
				content: "Already gone",
				entry: { kind: INPUT_ENTRY, data: { author: { kind: "person", person: "per_1", name: "Alice" } } },
			},
			{
				id: 13,
				mode: "followUp",
				content: "",
				entry: { kind: INPUT_ENTRY, data: { author: { kind: "person", person: "per_1", name: "Alice" } } },
			},
			{
				id: 14,
				mode: "followUp",
				content: "Throws on withdraw",
				entry: { kind: INPUT_ENTRY, data: { author: { kind: "person", person: "per_1", name: "Alice" } } },
			},
			{
				id: 15,
				mode: "steer",
				content: "Second mine",
				entry: { kind: INPUT_ENTRY, data: { author: { kind: "person", person: "per_1", name: "Alice" } } },
			},
		];
		const callOrder: string[] = [];

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_c1_stop",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef(
							{
								activity: makeWatchable({
									touchedAt: 1,
									attention: "none",
									summary: { run: "busy", main: "1" },
								}),
							},
							["read"],
						);
					case AgentConversation.name:
						return trackRef(
							{
								view: makeWatchable({
									entries: [],
									docs: { "pi.inbox": { items: queueItems } },
								}),
								withdraw: async (args: { readonly item: number }) => {
									callOrder.push(`withdraw:${args.item}`);
									const mode = withdrawBehavior[args.item] ?? "withdrawn";
									if (mode === "throw") throw forbidden("withdraw failed");
									return mode;
								},
								abort: async () => {
									callOrder.push("abort");
									if (abortError !== undefined) throw abortError;
									return null;
								},
							},
							convTicks,
						);
					default:
						throw forbidden(`Denied: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();

		// 1. Happy path: withdraws own non-empty items (10, 12, 14, 15) BEFORE abort; skips Pat (11) & empty (13);
		// skips gone (12) & failed withdraw (14) without blocking abort; returns withdrawn texts in queue order.
		const res1 = await backend.call("transcript.stop", { session: "ses_1" }, abort.signal);
		assert.deepEqual(res1, { ok: true, returned: ["First mine", "Second mine"] });
		assert.deepEqual(callOrder, ["withdraw:10", "withdraw:12", "withdraw:14", "withdraw:15", "abort"]);
		assert.equal(openRefs, 0, "C1 happy path must release all refs");

		// 2. No stop permission (even with send & read): throws forbidden WITHOUT withdrawing anything!
		callOrder.length = 0;
		convTicks = ["read", "send"];
		await assert.rejects(
			backend.call("transcript.stop", { session: "ses_1" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		assert.deepEqual(callOrder, [], "C1: must not withdraw without stop permission");
		assert.equal(openRefs, 0, "C1 no-stop must release all refs");

		// 3. Has stop permission but NO send permission: calls abort directly, no withdraw, no returned field.
		callOrder.length = 0;
		convTicks = ["read", "stop"];
		const resNoSend = await backend.call("transcript.stop", { session: "ses_1" }, abort.signal);
		assert.deepEqual(resNoSend, { ok: true });
		assert.deepEqual(callOrder, ["abort"]);
		assert.equal(openRefs, 0, "C1 no-send must release all refs");

		// 4. Withdrew messages, then abort fails: MUST return { ok: true, returned, stopError } instead of throwing!
		callOrder.length = 0;
		convTicks = ["read", "send", "stop"];
		abortError = forbidden("worker busy");
		const resStopErr = await backend.call("transcript.stop", { session: "ses_1" }, abort.signal);
		assert.deepEqual(resStopErr, {
			ok: true,
			returned: ["First mine", "Second mine"],
			stopError: "worker busy",
		});
		assert.equal(openRefs, 0, "C1 stopError must release all refs");

		// 5. Nothing withdrawn (queue empty or all gone), then abort fails: MUST throw error as usual!
		callOrder.length = 0;
		queueItems = [];
		abortError = forbidden("cannot abort");
		await assert.rejects(
			backend.call("transcript.stop", { session: "ses_1" }, abort.signal),
			(err: unknown) => (err as { code?: string }).code === "forbidden",
		);
		assert.deepEqual(callOrder, ["abort"]);
		assert.equal(openRefs, 0, "C1 empty-queue abort failure must release all refs");
	});

	it("S7-A A1: files.tree & files.list share paging/wait/link/error logic, files.tree pushes home/reach asynchronously, and files.info resolves links with zero ref leaks", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		const makeRows = (start: number, count: number) =>
			Array.from({ length: count }, (_, idx) => {
				const n = start + idx;
				return {
					name: `f_${String(n).padStart(4, "0")}.txt`,
					path: `/repo/big/f_${String(n).padStart(4, "0")}.txt`,
					kind: (n === 0 ? "symlink" : "file") as "symlink" | "file",
					size: 12,
					modified: 1,
					bucket: 1,
				};
			});

		let moreCalls = 0;
		let moreGate: ReturnType<typeof Promise.withResolvers<void>> | undefined;
		let listWaitMode = false;
		let listFailMode = false;
		let homeGate = Promise.withResolvers<{ kind: "found"; home: string; scratch: string }>();
		let reachValue: { kind: "use" } | { kind: "read"; folders: string[] } = {
			kind: "read",
			folders: ["/repo"],
		};
		let hiddenSeen: boolean | undefined;
		let infoResult: { kind: "file" | "directory"; path: string; size: number } | Error = {
			kind: "directory",
			path: "/repo/real_dir",
			size: 0,
		};

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Ann", signIn: "si_1" },
			incarnation: "inc_s7a_a1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case ThingsList.name:
						return trackRef({
							list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
						});
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case Files.name:
						return trackRef({
							home: {
								watch: async () => {
									const found = await homeGate.promise;
									return { value: found, start() {}, async stop() {} };
								},
							},
							access: makeWatchable(reachValue),
							info: async () => {
								if (infoResult instanceof Error) throw infoResult;
								return { name: "target", ...infoResult, modified: 1 };
							},
						});
					case FolderListing.name: {
						hiddenSeen = params?.hidden as boolean | undefined;
						if (listFailMode) {
							return trackRef({
								entries: makeWatchable({ rows: [], moreAfter: false }),
								status: makeWatchable({ kind: "failed", details: "EACCES: cannot list /repo/secret" }),
							});
						}
						if (listWaitMode) {
							const entriesW = makeWatchable({ rows: [] as ReturnType<typeof makeRows>, moreAfter: false });
							const statusW = makeWatchable<
								{ kind: "reading" } | { kind: "read"; count: number } | { kind: "failed"; details: string }
							>({ kind: "reading" });
							setTimeout(() => {
								void entriesW.update({ rows: makeRows(0, 2), moreAfter: false });
								void statusW.update({ kind: "read", count: 2 });
							}, 25);
							return trackRef({ entries: entriesW, status: statusW });
						}
						// Paged listing with 2500 total entries (200 per page) so paging caps at 2000.
						let loaded = 200;
						const entriesW = makeWatchable({ rows: makeRows(0, loaded), moreAfter: true });
						const statusW = makeWatchable({ kind: "read" as const, count: 2500 });
						return trackRef({
							entries: entriesW,
							status: statusW,
							more: async () => {
								moreCalls++;
								if (moreGate !== undefined) await moreGate.promise;
								loaded = Math.min(loaded + 200, 2500);
								await entriesW.update({ rows: makeRows(0, loaded), moreAfter: loaded < 2500 });
								return null;
							},
						});
					}
					default:
						throw forbidden(`Unhandled ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();

		// 1. files.tree pages up to 2000 entries while preserving total: 2500, marks symlink as kind:"file", link:true,
		// passes hidden:true, and does NOT wait for slow home/reach before emitting initial snap!
		let treeSnap: unknown;
		const treeOps: StreamOp[] = [];
		const unsubTree = await backend.subscribe(
			"s_a1",
			"files.tree",
			{ session: "ses_1", path: "/repo/big", hidden: true },
			{
				emitSnap: (d) => {
					treeSnap = d;
				},
				emitOps: (o) => treeOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(hiddenSeen, true);
		const snapObj = treeSnap as {
			total?: number;
			home?: string;
			reach?: string[];
			entries: Array<{ kind: string; link?: boolean }>;
		};
		assert.equal(snapObj.total, 2500);
		assert.equal(snapObj.entries.length, 2000);
		assert.equal(snapObj.entries[0]?.kind, "file");
		assert.equal(snapObj.entries[0]?.link, true);
		assert.equal(snapObj.entries[1]?.link, undefined);
		assert.equal(snapObj.home, undefined, "Initial snap must not wait on slow home");

		// Resolve slow home -> replace_tree delivers home + reach.
		homeGate.resolve({ kind: "found", home: "/Users/ann", scratch: "/Users/ann/.scratch" });
		await new Promise((r) => setTimeout(r, 20));
		const metaOp = treeOps.at(-1);
		assert.equal(metaOp?.op, "replace_tree");
		if (metaOp?.op === "replace_tree") {
			assert.equal(metaOp.home, "/Users/ann");
			assert.deepEqual(metaOp.reach, ["/repo"]);
		}
		unsubTree();
		assert.equal(openRefs, 0, "files.tree unsub must release all refs");

		// 2. files.list waits for initial "reading" to settle (never returns empty list while reading).
		listWaitMode = true;
		const listRes = await backend.call("files.list", { session: "ses_1", path: "/repo/wait" }, abort.signal);
		assert.equal(listRes.total, 2);
		assert.equal(listRes.entries.length, 2);
		assert.equal(listRes.entries[0]?.link, true);
		assert.equal(openRefs, 0);

		// 3. files.list propagates ReadFailure.details verbatim on failed read.
		listWaitMode = false;
		listFailMode = true;
		await assert.rejects(
			backend.call("files.list", { session: "ses_1", path: "/repo/secret" }, abort.signal),
			/EACCES: cannot list \/repo\/secret/,
		);
		assert.equal(openRefs, 0);

		// 4. Aborting files.list mid-paging stops fetching further pages and releases all refs.
		listFailMode = false;
		moreCalls = 0;
		moreGate = Promise.withResolvers<void>();
		const cancelList = new AbortController();
		const listPending = backend.call("files.list", { session: "ses_1", path: "/repo/big" }, cancelList.signal);
		await new Promise((r) => setTimeout(r, 15));
		assert.equal(moreCalls, 1);
		cancelList.abort();
		moreGate.resolve();
		await assert.rejects(listPending);
		assert.equal(moreCalls, 1, "Aborted files.list must not request any further pages");
		moreGate = undefined;
		assert.equal(openRefs, 0);

		// 5. files.info resolves symlink to dir or file and propagates error verbatim.
		homeGate = Promise.withResolvers();
		reachValue = { kind: "use" };
		assert.deepEqual(await backend.call("files.info", { session: "ses_1", path: "/repo/link" }, abort.signal), {
			path: "/repo/real_dir",
			kind: "dir",
		});
		infoResult = { kind: "file", path: "/repo/real_file.txt", size: 99 };
		assert.deepEqual(await backend.call("files.info", { session: "ses_1", path: "/repo/link" }, abort.signal), {
			path: "/repo/real_file.txt",
			kind: "file",
			size: 99,
		});
		infoResult = new ChordError({ code: "unavailable", message: "ENOENT: dangling symlink" });
		await assert.rejects(
			backend.call("files.info", { session: "ses_1", path: "/repo/dangling" }, abort.signal),
			/ENOENT: dangling symlink/,
		);
		assert.equal(openRefs, 0, "files.info must release all refs");
	});

	it("S7-A A2: git.status coalesces concurrent activity rereads, increments rev on identical content, stops after unsub, and git.patch forwards previous and cuts at line boundary", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		const activityWatch = makeWatchable({ touchedAt: 1, attention: "none", summary: { run: "idle", main: "1" } });
		let stackCalls = 0;
		let stackGate: ReturnType<typeof Promise.withResolvers<void>> | undefined;
		let lastPatchArgs: Record<string, unknown> | undefined;
		let patchText = "diff --git a/old.txt b/new.txt\n@@ -1 +1 @@\n-a\n+b\n";
		let patchUpstreamCut = false;

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Ann", signIn: "si_1" },
			incarnation: "inc_s7a_a2",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({ activity: activityWatch }, ["present"]);
					case ThingsList.name:
						return trackRef({
							list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
						});
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case Vcs.name:
						return trackRef({
							stack: async () => {
								stackCalls++;
								if (stackGate !== undefined) {
									const gate = stackGate;
									stackGate = undefined;
									await gate.promise;
								}
								return {
									kind: "repository",
									stack: {
										root: "/repo",
										backend: "git",
										branch: "feat/s7",
										base: { name: "main", revision: "base_1" },
										revisions: [
											{ revision: "WORK", kind: "working", short: "", title: "", author: "Ann", at: 200 },
											{
												revision: "c_1",
												kind: "commit",
												short: "1111111",
												title: "Init",
												author: "Ann",
												at: 100,
											},
										],
										cut: false,
									},
								};
							},
							files: async () => ({
								files: [
									{
										path: "new.txt",
										previous: "old.txt",
										status: "renamed",
										additions: 1,
										deletions: 1,
										binary: false,
									},
								],
								folders: [],
								cut: false,
							}),
							patch: async (args: Record<string, unknown>) => {
								lastPatchArgs = args;
								return { text: patchText, cut: patchUpstreamCut };
							},
						});
					default:
						throw forbidden(`Unhandled ${Type.name}: ${JSON.stringify(params)}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();

		let snap: GitStatusSnap | undefined;
		const ops: StreamOp[] = [];
		const unsub = await backend.subscribe(
			"s_git",
			"git.status",
			{ session: "ses_1", scope: "auto" },
			{
				emitSnap: (d) => {
					snap = d;
				},
				emitOps: (o) => ops.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		assert.equal(snap?.rev, 1);
		assert.equal(snap?.scope, "uncommitted");
		assert.equal(snap?.machine, "mach_1");
		assert.equal(snap?.root, "/repo");
		assert.deepEqual(snap?.range, { from: "WORK", to: "WORK" });
		assert.equal(snap?.changedFiles[0]?.previous, "old.txt");
		assert.equal(stackCalls, 1);

		// Idle: no spurious pushes.
		await new Promise((r) => setTimeout(r, 20));
		assert.equal(ops.length, 0);

		// Gate the next reread, trigger 3 activity events while in flight -> coalesces into 1 extra reread (rev 2, then rev 3)!
		const gate1 = Promise.withResolvers<void>();
		stackGate = gate1;
		const p1 = activityWatch.update({ touchedAt: 2, attention: "none", summary: { run: "idle", main: "1" } });
		await new Promise((r) => setTimeout(r, 10));
		assert.equal(stackCalls, 2);
		const p2 = activityWatch.update({ touchedAt: 3, attention: "none", summary: { run: "idle", main: "1" } });
		const p3 = activityWatch.update({ touchedAt: 4, attention: "none", summary: { run: "idle", main: "1" } });
		gate1.resolve();
		await Promise.all([p1, p2, p3]);
		assert.equal(stackCalls, 3, "Two activities during reread must coalesce into exactly one follow-up reread");
		assert.equal(ops.length, 2, "Identical content rereads must still push replace_git");
		assert.equal(ops[0]?.op === "replace_git" ? ops[0].rev : undefined, 2);
		assert.equal(ops[1]?.op === "replace_git" ? ops[1].rev : undefined, 3);

		// Unsub while a reread is in flight -> no further push when it resolves, and zero ref leaks.
		const gate2 = Promise.withResolvers<void>();
		stackGate = gate2;
		const p4 = activityWatch.update({ touchedAt: 5, attention: "none", summary: { run: "idle", main: "1" } });
		await new Promise((r) => setTimeout(r, 10));
		unsub();
		gate2.resolve();
		await p4;
		assert.equal(ops.length, 2, "Must not push after unsub");
		assert.equal(openRefs, 0, "git.status unsub must release all refs");

		// git.patch forwards previous and cuts cleanly at a line boundary when > 768 KiB.
		const patchRes = await backend.call(
			"git.patch",
			{
				session: "ses_1",
				machine: "mach_1",
				root: "/repo",
				from: "WORK",
				to: "WORK",
				path: "new.txt",
				previous: "old.txt",
			},
			abort.signal,
		);
		assert.equal(patchRes.text, patchText);
		assert.equal(patchRes.cut, undefined);
		assert.deepEqual(lastPatchArgs, {
			at: { machine: "mach_1", folder: "/repo" },
			range: { from: "WORK", to: "WORK" },
			path: "new.txt",
			previous: "old.txt",
		});

		// Huge patch (> 768 KiB) truncates at a newline boundary and sets cut: true.
		const bigLine = `+${"x".repeat(1000)}\n`;
		patchText = bigLine.repeat(900);
		patchUpstreamCut = false;
		const cutRes = await backend.call(
			"git.patch",
			{
				session: "ses_1",
				machine: "mach_1",
				root: "/repo",
				from: "WORK",
				to: "WORK",
				path: "big.txt",
			},
			abort.signal,
		);
		assert.equal(cutRes.cut, true);
		assert.ok(cutRes.text.endsWith("\n"), "Cut patch must end at a line boundary");
		assert.ok(Buffer.byteLength(JSON.stringify(cutRes), "utf8") <= 768 * 1024);
		assert.equal(openRefs, 0, "git.patch must release Vcs ref");
	});

	it("S7-B B2 & B6: files.tree sends access (use/read + empty reach) and git.status captures activity arriving during initial read", async () => {
		let openRefs = 0;
		const trackRef = <T extends Record<string, unknown>>(
			obj: T,
			ticks: readonly string[] = [],
		): T & { release(): void; granted: ReadonlySet<string> } => {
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

		const accessWatch = makeWatchable<{ kind: "use" } | { kind: "read"; folders: string[] }>({
			kind: "read",
			folders: [],
		});
		const activityWatch = makeWatchable({ touchedAt: 1, attention: "none", summary: { run: "idle", main: "1" } });
		let stackCalls = 0;
		const initialStackGate = Promise.withResolvers<void>();

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Ann", signIn: "si_1" },
			incarnation: "inc_s7b_b2_b6",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({ activity: activityWatch }, ["present"]);
					case ThingsList.name:
						return trackRef({
							list: makeWatchable({ rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }] }),
						});
					case AgentKind.contract.name:
						return trackRef({
							location: makeWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeWatchable({ rows: [] }),
						});
					case Files.name:
						return trackRef({
							home: makeWatchable({ kind: "found" as const, home: "/Users/ann", scratch: "/Users/ann/.s" }),
							access: accessWatch,
						});
					case FolderListing.name:
						return trackRef({
							entries: makeWatchable({ rows: [], moreAfter: false }),
							status: makeWatchable({ kind: "read" as const, count: 0 }),
						});
					case Vcs.name:
						return trackRef({
							stack: async () => {
								stackCalls++;
								if (stackCalls === 1) await initialStackGate.promise;
								return {
									kind: "repository",
									stack: {
										root: "/repo",
										backend: "git",
										branch: "main",
										base: null,
										revisions: [],
										cut: false,
									},
								};
							},
							files: async () => ({ files: [], folders: [], cut: false }),
						});
					default:
						throw forbidden(`Unhandled ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Pi",
		});
		const abort = new AbortController();

		// B2: files.tree emits access: "read" with reach: [] and updates to access: "use" without reach.
		const treeOps: StreamOp[] = [];
		const unsubTree = await backend.subscribe(
			"s_b2",
			"files.tree",
			{ session: "ses_1" },
			{
				emitSnap: () => {},
				emitOps: (o) => treeOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 20));
		const op1 = treeOps.at(-1) as { op: string; access?: string; reach?: string[] } | undefined;
		assert.equal(op1?.op, "replace_tree");
		assert.equal(op1?.access, "read");
		assert.deepEqual(op1?.reach, []);

		await accessWatch.update({ kind: "use" });
		await new Promise((r) => setTimeout(r, 10));
		const op2 = treeOps.at(-1) as { op: string; access?: string; reach?: string[] } | undefined;
		assert.equal(op2?.op, "replace_tree");
		assert.equal(op2?.access, "use");
		assert.equal(op2?.reach, undefined);
		unsubTree();

		// B6: activity arriving DURING initial git.status read triggers a follow-up replace_git (rev 2) after snap (rev 1).
		let gitSnap: GitStatusSnap | undefined;
		const gitOps: StreamOp[] = [];
		const subPromise = backend.subscribe(
			"s_b6",
			"git.status",
			{ session: "ses_1", scope: "auto" },
			{
				emitSnap: (d) => {
					gitSnap = d;
				},
				emitOps: (o) => gitOps.push(...o),
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 15));
		assert.equal(stackCalls, 1, "Initial stack() should be in flight");
		await activityWatch.update({ touchedAt: 2, attention: "none", summary: { run: "idle", main: "1" } });
		initialStackGate.resolve();
		const unsubGit = await subPromise;
		await new Promise((r) => setTimeout(r, 25));
		assert.equal(gitSnap?.rev, 1);
		assert.equal(stackCalls, 2, "B6: activity during initial read must trigger one follow-up reread");
		assert.equal(gitOps.length, 1, "B6: follow-up reread must emit replace_git");
		assert.equal(gitOps[0]?.op === "replace_git" ? gitOps[0].rev : undefined, 2);
		unsubGit();
		assert.equal(openRefs, 0, "All refs must be released");
	});
});
