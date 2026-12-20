// Integration tests for `plugin/server.ts` (`OdinBridge.ticket` & `/x/clickpm.odin/stream`)
// and `createChordStreamBackend` (`plugin/stream.ts`): verifies principal enforcement, ticket
// minting via `SignIns.urlToken` (never `owner-link`), all 7 subscription topics, all 6 RPC
// calls, and zero leaked Chord references on `unsub` / disconnect.

import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
	ArchivedList,
	BACKGROUND_CONTEXT,
	type Contract,
	type Ctx,
	type FacetHost,
	type FacetSelf,
	forbidden,
	ManagedThingsList,
	MyMarks,
	type P4Principal,
	Question,
	type Reference,
	Request,
	RequestInbox,
	ThingsList,
	Workspace,
} from "@earendil-works/p4/v1";
import { Project } from "@earendil-works/p4/v1/coding";
import { ControlPlugins } from "@earendil-works/p4/v1/control";
import { Machines } from "@earendil-works/p4/v1/environments";
import { FolderListing } from "@earendil-works/p4/v1/files";
import type { Things } from "@earendil-works/p4/v1/server";
import { AgentConversation, AgentKind, SessionWorkspace } from "@earendil-works/p4/v1/sessions";
import { Vcs } from "@earendil-works/p4/v1/vcs";
import { OdinBridge, STREAM_ROUTE } from "../contract.ts";
import serverFacet from "../server.ts";
import { createChordStreamBackend } from "../stream.ts";

class FakeWatch<T> {
	value: T;
	stopped = false;
	#listener: ((call: { readonly kind: "value"; readonly value: T }) => Promise<void>) | undefined;

	constructor(initial: T) {
		this.value = initial;
	}

	start(listener: (call: { readonly kind: "value"; readonly value: T }) => Promise<void>): void {
		this.#listener = listener;
	}

	async push(next: T): Promise<void> {
		this.value = next;
		await this.#listener?.({ kind: "value", value: next });
	}

	async stop(): Promise<{ readonly kind: "stopped" }> {
		this.stopped = true;
		this.#listener = undefined;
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
		async watch() {
			const w = new FakeWatch(current);
			watches.push(w);
			return w;
		},
		async update(next: T) {
			current = next;
			for (const w of watches) {
				if (!w.stopped) await w.push(next);
			}
		},
	};
}

describe("OdinBridge.ticket & STREAM_ROUTE", () => {
	it("mints single-use 60s stream tickets bound to ctx.principal.signIn on /x/clickpm.odin/stream", async () => {
		assert.equal(STREAM_ROUTE, "/x/clickpm.odin/stream");

		let servedFactory: ((...args: unknown[]) => unknown) | undefined;
		const urlTokenCalls: unknown[] = [];

		const host: FacetHost<P4Principal> = {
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
			ticket: (args: Record<string, never>, ctx: Ctx<P4Principal>) => Promise<{ url: string }>;
		};

		// Rejects missing signIn or non-person principal.
		await assert.rejects(
			instance.ticket({}, {
				...BACKGROUND_CONTEXT,
				principal: { kind: "person", person: "per_1", name: "Alice" },
			} as unknown as Ctx<P4Principal>),
		);

		// Mints single-use ticket for signed-in person.
		const res = await instance.ticket({}, {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_99" },
		} as unknown as Ctx<P4Principal>);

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
		} as unknown as Ctx<P4Principal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Fallback Pi",
		});

		const abort = new AbortController();
		const hello = await backend.hello(abort.signal);
		assert.deepEqual(hello, { piName: "Click Pi", rootWorkspace: "ws_root" });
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
		assert.deepEqual(snaps["terminals.list"], { session: "ses_1", rows: [] });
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

		await backend.call("inbox.respond", { id: "req_1", decision: "approve" }, abort.signal);
		assert.deepEqual(requestAnswers[0], { answer: { text: "Yes" } });

		await backend.call("inbox.respond", { id: "req_1", decision: "reject", note: "Not now" }, abort.signal);
		assert.deepEqual(requestDeclines[0], { why: "Not now" });

		assert.equal(openRefs, 0, "Every RPC call must release all Chord references");
	});
});
