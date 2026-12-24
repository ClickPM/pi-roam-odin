// Cross-end shared fixtures (S1-B5): generates `sessions.list`, `inbox.list`, and
// `transcript.entries` snapshots through the production Chord adapter (`createChordStreamBackend`)
// against upstream-conformant mock objects and asserts exact equality with the JSON `snap` frames
// loaded by Odin (`#load("../../plugin/test/fixtures/*.json")`).

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { describe, it } from "node:test";
import { fileURLToPath } from "node:url";
import {
	ArchivedList,
	BACKGROUND_CONTEXT,
	type Contract,
	type Ctx,
	forbidden,
	ManagedThingsList,
	type PiRoamPrincipal,
	Question,
	type Reference,
	RequestInbox,
	ThingsList,
	Workspace,
} from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import { Machines } from "@earendil-works/pi-roam/v1/environments";
import { Files, FolderListing } from "@earendil-works/pi-roam/v1/files";
import { MyPreferences } from "@earendil-works/pi-roam/v1/preferences";
import { ModelProvider, type ProviderId } from "@earendil-works/pi-roam/v1/providers";
import type { InterfaceHolder, Things } from "@earendil-works/pi-roam/v1/server";
import type { MachineKeep } from "@earendil-works/pi-roam/v1/server/environments";
import { AgentConversation, AgentKind, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import { Vcs } from "@earendil-works/pi-roam/v1/vcs";
import type {
	CallResultMap,
	FilesTreeSnap,
	GitDiffSnap,
	GitStatusSnap,
	InboxListSnap,
	PreferencesSnap,
	ResultFrame,
	SessionsListSnap,
	SettingsOverviewSnap,
	SnapFrame,
	TerminalsListSnap,
	TopicName,
	TranscriptEntriesSnap,
} from "../protocol.ts";
import { createChordStreamBackend } from "../stream.ts";

const FIXTURES_DIR = join(dirname(fileURLToPath(import.meta.url)), "fixtures");

class StaticWatch<T> {
	readonly value: T;
	stopped = false;

	constructor(initial: T) {
		this.value = initial;
	}

	start(_listener: (call: { readonly kind: "value"; readonly value: T }) => Promise<void>): void {}

	async stop(): Promise<{ readonly kind: "stopped" }> {
		this.stopped = true;
		return { kind: "stopped" };
	}
}

function makeStaticWatchable<T>(initial: T) {
	return {
		value: initial,
		async watch() {
			return new StaticWatch(initial);
		},
	};
}

function readFixtureFrame<T extends TopicName>(filename: string): SnapFrame<T> {
	const raw = readFileSync(join(FIXTURES_DIR, filename), "utf8");
	return JSON.parse(raw) as SnapFrame<T>;
}

function readResultFixtureFrame<M extends keyof CallResultMap>(filename: string): ResultFrame<M> {
	const raw = readFileSync(join(FIXTURES_DIR, filename), "utf8");
	return JSON.parse(raw) as ResultFrame<M>;
}

describe("Cross-end shared stream fixtures (S1-B5)", () => {
	it("matches adapter-generated snapshots for sessions.list, inbox.list, and transcript.entries with zero ref leaks", async () => {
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

		const rootChildren = makeStaticWatchable({
			rows: [
				{
					workspace: "proj_alpha",
					kind: Project.name,
					name: "Alpha Service",
					leaf: false,
					presence: { kind: "present" },
				},
				{
					workspace: "ses_ungrouped",
					kind: SessionWorkspace.name,
					name: "Release notes check",
					leaf: true,
					presence: {
						kind: "present",
						touchedAt: 1766560000000,
						attention: "none",
						summary: { run: "idle", busy: 0, answeredAt: 1766559500000, main: "1" },
						access: { private: false, count: 0 },
						marks: { "pi.sessions.read-at": 1766560000000 },
					},
				},
			],
		});

		const projectChildren = makeStaticWatchable({
			rows: [
				{
					workspace: "ses_alpha_1",
					kind: SessionWorkspace.name,
					name: "Refactor build pipeline",
					leaf: true,
					presence: {
						kind: "present",
						touchedAt: 1766563200000,
						attention: "none",
						summary: { run: "busy", busy: 1, answeredAt: 1766563150000, main: "1" },
						access: { private: false, count: 0 },
						marks: { "pi.coding.pinned": true, "pi.sessions.read-at": 1766563000000 },
					},
				},
			],
		});

		const archivedList = makeStaticWatchable({
			rows: [
				{
					workspace: "ses_archived_1",
					kind: SessionWorkspace.name,
					name: "Initial prototype",
					parent: "ws_root",
					archivedAt: 1766470000000,
				},
			],
		});

		const inboxWaitingRows = [
			{
				request: "req_question_1",
				type: Question.name,
				workspace: "ses_alpha_1",
				place: "Refactor build pipeline",
				why: "Choose a deployment target before running verification.",
				description: "Select target environment",
				input: {
					question: "Select target environment",
					choices: ["Staging", "Production"],
				},
				raisedAt: 1766563500000,
				outcome: null,
			},
			{
				request: "req_elevation_1",
				type: "pi.things.elevation",
				workspace: "ses_alpha_1",
				place: "Refactor build pipeline",
				why: "Needs temporary workspace admin access to update runner settings.",
				description: "Grant Admin access to Alpha Service",
				input: { workspace: "proj_alpha" },
				raisedAt: 1766563600000,
				outcome: null,
			},
		];

		const inboxClosedRows = [
			{
				request: "req_hist_approved",
				type: Question.name,
				workspace: "ses_alpha_1",
				place: "Refactor build pipeline",
				why: "Confirmed test suite target.",
				description: "Run integration tests?",
				raisedAt: 1766558500000,
				outcome: { request: "req_hist_approved", kind: "resolved", at: 1766559000000 },
			},
			{
				request: "req_hist_rejected",
				type: "pi.things.elevation",
				workspace: "ses_ungrouped",
				place: "Release notes check",
				why: "Declined temporary privilege request.",
				description: "Grant Admin access to workspace",
				raisedAt: 1766557500000,
				outcome: { request: "req_hist_rejected", kind: "declined", at: 1766558000000 },
			},
		];

		const conversationView = makeStaticWatchable({
			conversation: { id: 1 },
			entries: [
				{
					id: 1,
					conversationId: 1,
					kind: "pi.user",
					model: [
						{
							role: "user",
							content: "Verify the build configuration and run unit tests.",
							timestamp: 1766563100000,
						},
					],
				},
				{
					id: 2,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							timestamp: 1766563150000,
							content: [
								{ type: "thinking", thinking: "Checking build settings and running the test suite." },
								{ type: "text", text: "I verified the build settings and ran the unit test suite." },
								{
									type: "toolCall",
									id: "tc_1",
									name: "run_tests",
									arguments: { target: "unit" },
								},
							],
						},
					],
				},
				{
					id: 3,
					conversationId: 1,
					kind: "pi.tool-result",
					model: [
						{
							role: "toolResult",
							toolCallId: "tc_1",
							toolName: "run_tests",
							isError: false,
							content: [{ type: "text", text: "12 passed, 0 failed" }],
							timestamp: 1766563180000,
						},
					],
				},
			],
			docs: {
				"pi.live": {},
			},
		});

		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Operator", signIn: "si_1" },
			incarnation: "inc_1",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name: {
						const wsId = (params.workspace as string) || "ws_root";
						if (wsId === "proj_alpha") {
							return trackRef(
								{
									info: makeStaticWatchable({
										present: true,
										workspace: "proj_alpha",
										name: "Alpha Service",
										parent: "ws_root",
									}),
									children: projectChildren,
								},
								["present"],
							);
						}
						if (wsId === "ses_alpha_1") {
							return trackRef(
								{
									info: makeStaticWatchable({
										present: true,
										workspace: "ses_alpha_1",
										name: "Refactor build pipeline",
										parent: "proj_alpha",
									}),
									activity: makeStaticWatchable({
										touchedAt: 1766563200000,
										attention: "none",
										summary: { run: "busy", main: "1" },
									}),
								},
								["present"],
							);
						}
						return trackRef(
							{
								info: makeStaticWatchable({
									present: true,
									workspace: "ws_root",
									name: "Demo Pi",
									parent: null,
								}),
								children: rootChildren,
							},
							["present"],
						);
					}
					case ArchivedList.name:
						return trackRef({ list: archivedList, more: async () => null });
					case RequestInbox.name:
						return trackRef({
							revision: makeStaticWatchable("rev_1"),
							count: async () => inboxWaitingRows.length,
							actionablePage: async () => ({ rows: inboxWaitingRows }),
							page: async (args: { closed: boolean }) => ({
								rows: args.closed ? inboxClosedRows : inboxWaitingRows,
							}),
						});
					case AgentConversation.name:
						return trackRef({ view: conversationView }, ["read"]);
					case ThingsList.name:
						if (params.kind === AgentKind.name) {
							return trackRef({
								list: makeStaticWatchable({
									rows: [{ thing: "ag_1", kind: AgentKind.name, implements: "", name: "Agent" }],
								}),
							});
						}
						return trackRef({ list: makeStaticWatchable({ rows: [] }) });
					case AgentKind.contract.name:
						return trackRef({
							location: makeStaticWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeStaticWatchable({ rows: [] }),
						});
					case Vcs.name:
						return trackRef({
							stack: async () => ({
								kind: "repository",
								stack: {
									root: "/repo",
									backend: "git",
									branch: "feat/s2b",
									base: { name: "main", revision: "rev_base" },
									revisions: [
										{
											revision: "rev_work",
											kind: "working",
											short: "",
											title: "",
											author: "Operator",
											at: 1766563200000,
										},
										{
											revision: "rev_commit_1",
											kind: "commit",
											short: "abc1234",
											title: "Add change scope support",
											author: "Operator",
											at: 1766563100000,
										},
									],
									cut: false,
								},
							}),
							files: async () => ({
								files: [
									{ path: "plugin/stream.ts", status: "modified", additions: 18, deletions: 4, binary: false },
								],
								folders: [{ path: "dist/generated", files: 142 }],
								cut: true,
							}),
							patch: async () => ({
								text: [
									"diff --git a/plugin/stream.ts b/plugin/stream.ts",
									"--- a/plugin/stream.ts",
									"+++ b/plugin/stream.ts",
									"@@ -10,2 +10,3 @@",
									" const scope = params.scope;",
									"-return allRange;",
									"+return selectVcsRange(revisions, scope);",
									"+// uncommitted returns empty when clean",
								].join("\n"),
								cut: true,
							}),
						});
					case ManagedThingsList.name:
						return trackRef({
							list: makeStaticWatchable({
								rows: [
									{
										thing: "prov_anthropic",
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
										thing: "prov_openai",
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
										thing: "prov_private",
										kind: "pi.providers.google",
										implements: ModelProvider.name,
										name: "Google",
										from: null,
										hidden: false,
										available: true,
										letIn: true,
										blocked: null,
									},
								],
							}),
						});
					case MyPreferences.name:
						return trackRef({
							current: makeStaticWatchable({ version: 1, value: "zh-Hans" }),
							set: async () => null,
						});
					case FolderListing.name:
						if (params.path === "/repo/restricted") {
							return trackRef({
								entries: makeStaticWatchable({ rows: [] }),
								status: makeStaticWatchable({ kind: "failed", details: "EACCES: permission denied" }),
								refresh: async () => null,
							});
						}
						return trackRef({
							entries: makeStaticWatchable({
								rows: [
									{ name: "src", path: "/repo/src", kind: "directory", size: 0, modified: 1, bucket: 0 },
									{
										name: "README.md",
										path: "/repo/README.md",
										kind: "file",
										size: 1280,
										modified: 1,
										bucket: 1,
									},
								],
							}),
							status: makeStaticWatchable({ kind: "read", count: 245 }),
							refresh: async () => null,
						});
					case Files.name:
						return trackRef({
							read: async () => ({ kind: "text", text: "# Demo\nLine 2\n", size: 14 }),
						});
					case Machines.name:
						return trackRef({
							machines: makeStaticWatchable({
								rows: machinesAvailable ? [{ machine: "mach_1", access: "use" }] : [],
							}),
						});
					default:
						throw forbidden(`Unhandled contract in fixture test: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		let machinesAvailable = true;
		const mockKeep: MachineKeep = {
			reach: async () =>
				({
					home: "/Users/operator",
					platform: "posix",
					terminals: {
						list: async () => [
							{
								tag: {
									owner: { kind: "session", session: "ses_alpha_1" },
									terminal: "trm_1",
									number: 1,
									name: "zsh",
								},
								exitCode: null,
							},
							{
								tag: {
									owner: { kind: "session", session: "ses_alpha_1" },
									terminal: "trm_2",
									number: 2,
									name: "build",
								},
								exitCode: 0,
							},
						],
					},
				}) as never,
			status: () => (machinesAvailable ? "ready" : "unavailable"),
		};

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async ({ thing }) => {
			if (thing === ("prov_anthropic" as ProviderId)) {
				return trackRef({
					info: makeStaticWatchable({
						providerType: "anthropic",
						providerName: "Anthropic",
						method: "oauth" as const,
						status: "signedIn" as const,
						catalog: { kind: "listed" as const },
					}),
				}) as never;
			}
			if (thing === ("prov_openai" as ProviderId)) {
				return trackRef({
					info: makeStaticWatchable({
						providerType: "openai",
						providerName: "OpenAI",
						method: "api_key" as const,
						status: "signInAgain" as const,
						catalog: { kind: "listed" as const },
					}),
				}) as never;
			}
			throw forbidden("No Read tick");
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
			asModelProvider,
			serverCtx: () => undefined,
			machineKeep: () => (machinesAvailable ? mockKeep : undefined),
			fallbackPiName: () => "Demo Pi",
		});

		const abort = new AbortController();
		await backend.hello(abort.signal);

		let sessionsSnap: SessionsListSnap | undefined;
		const unsubSessions = await backend.subscribe(
			"s1",
			"sessions.list",
			{ workspace: "ws_root" },
			{
				emitSnap: (d) => {
					sessionsSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubSessions();

		let inboxSnap: InboxListSnap | undefined;
		const unsubInbox = await backend.subscribe(
			"s2",
			"inbox.list",
			{},
			{
				emitSnap: (d) => {
					inboxSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubInbox();

		let transcriptSnap: TranscriptEntriesSnap | undefined;
		const unsubTranscript = await backend.subscribe(
			"s3",
			"transcript.entries",
			{ session: "ses_alpha_1", conversation: "1" },
			{
				emitSnap: (d) => {
					transcriptSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubTranscript();

		let gitStatusSnap: GitStatusSnap | undefined;
		const unsubGitStatus = await backend.subscribe(
			"s4",
			"git.status",
			{ session: "ses_alpha_1", scope: "uncommitted" },
			{
				emitSnap: (d) => {
					gitStatusSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubGitStatus();

		let gitDiffSnap: GitDiffSnap | undefined;
		const unsubGitDiff = await backend.subscribe(
			"s5",
			"git.diff",
			{ session: "ses_alpha_1", scope: "uncommitted" },
			{
				emitSnap: (d) => {
					gitDiffSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubGitDiff();

		let settingsSnap: SettingsOverviewSnap | undefined;
		const unsubSettings = await backend.subscribe(
			"s6",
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
		unsubSettings();

		let preferencesSnap: PreferencesSnap | undefined;
		const unsubPreferences = await backend.subscribe(
			"s7",
			"preferences",
			{},
			{
				emitSnap: (d) => {
					preferencesSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubPreferences();

		let filesTreeSnap: FilesTreeSnap | undefined;
		const unsubFiles = await backend.subscribe(
			"s8",
			"files.tree",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					filesTreeSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubFiles();

		let filesUnavailSnap: FilesTreeSnap | undefined;
		const unsubFilesUnavail = await backend.subscribe(
			"s9",
			"files.tree",
			{ session: "ses_alpha_1", path: "/repo/restricted" },
			{
				emitSnap: (d) => {
					filesUnavailSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubFilesUnavail();

		let terminalsSnap: TerminalsListSnap | undefined;
		const unsubTerminals = await backend.subscribe(
			"s10",
			"terminals.list",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					terminalsSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubTerminals();

		machinesAvailable = false;
		let terminalsUnavailSnap: TerminalsListSnap | undefined;
		const unsubTerminalsUnavail = await backend.subscribe(
			"s11",
			"terminals.list",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					terminalsUnavailSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubTerminalsUnavail();

		const filesReadResult = await backend.call(
			"files.read",
			{ session: "ses_alpha_1", path: "/repo/README.md" },
			abort.signal,
		);

		assert.equal(openRefs, 0, "Fixture generation must release all Chord references");

		const sessionsFixture = readFixtureFrame<"sessions.list">("sessions.list.json");
		assert.equal(sessionsFixture.kind, "snap");
		assert.equal(sessionsFixture.topic, "sessions.list");
		assert.deepEqual(sessionsSnap, sessionsFixture.data);

		const inboxFixture = readFixtureFrame<"inbox.list">("inbox.list.json");
		assert.equal(inboxFixture.kind, "snap");
		assert.equal(inboxFixture.topic, "inbox.list");
		assert.deepEqual(inboxSnap, inboxFixture.data);

		const transcriptFixture = readFixtureFrame<"transcript.entries">("transcript.entries.json");
		assert.equal(transcriptFixture.kind, "snap");
		assert.equal(transcriptFixture.topic, "transcript.entries");
		assert.deepEqual(transcriptSnap, transcriptFixture.data);

		const gitStatusFixture = readFixtureFrame<"git.status">("git.status.json");
		assert.equal(gitStatusFixture.kind, "snap");
		assert.equal(gitStatusFixture.topic, "git.status");
		assert.deepEqual(gitStatusSnap, gitStatusFixture.data);

		const gitDiffFixture = readFixtureFrame<"git.diff">("git.diff.json");
		assert.equal(gitDiffFixture.kind, "snap");
		assert.equal(gitDiffFixture.topic, "git.diff");
		assert.deepEqual(gitDiffSnap, gitDiffFixture.data);

		const settingsFixture = readFixtureFrame<"settings.overview">("settings.overview.json");
		assert.equal(settingsFixture.kind, "snap");
		assert.equal(settingsFixture.topic, "settings.overview");
		assert.deepEqual(settingsSnap, settingsFixture.data);

		const preferencesFixture = readFixtureFrame<"preferences">("preferences.json");
		assert.equal(preferencesFixture.kind, "snap");
		assert.equal(preferencesFixture.topic, "preferences");
		assert.deepEqual(preferencesSnap, preferencesFixture.data);

		const filesTreeFixture = readFixtureFrame<"files.tree">("files.tree.json");
		assert.equal(filesTreeFixture.kind, "snap");
		assert.equal(filesTreeFixture.topic, "files.tree");
		assert.deepEqual(filesTreeSnap, filesTreeFixture.data);

		const filesUnavailFixture = readFixtureFrame<"files.tree">("files.tree.unavailable.json");
		assert.equal(filesUnavailFixture.kind, "snap");
		assert.equal(filesUnavailFixture.topic, "files.tree");
		assert.deepEqual(filesUnavailSnap, filesUnavailFixture.data);

		const terminalsFixture = readFixtureFrame<"terminals.list">("terminals.list.json");
		assert.equal(terminalsFixture.kind, "snap");
		assert.equal(terminalsFixture.topic, "terminals.list");
		assert.deepEqual(terminalsSnap, terminalsFixture.data);

		const terminalsUnavailFixture = readFixtureFrame<"terminals.list">("terminals.list.unavailable.json");
		assert.equal(terminalsUnavailFixture.kind, "snap");
		assert.equal(terminalsUnavailFixture.topic, "terminals.list");
		assert.deepEqual(terminalsUnavailSnap, terminalsUnavailFixture.data);

		const filesReadFixture = readResultFixtureFrame<"files.read">("files.read.json");
		assert.equal(filesReadFixture.kind, "result");
		assert.deepEqual(filesReadResult, filesReadFixture.data);
	});
});
