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
	NO_TIME,
	type PiRoamPrincipal,
	Question,
	type Reference,
	RequestInbox,
	SessionElevations,
	ThingsList,
	Workspace,
} from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import { ControlPlugins } from "@earendil-works/pi-roam/v1/control";
import { Machines } from "@earendil-works/pi-roam/v1/environments";
import { Files, FolderListing } from "@earendil-works/pi-roam/v1/files";
import { MyPreferences } from "@earendil-works/pi-roam/v1/preferences";
import { ModelProvider, type ProviderId, SessionModels } from "@earendil-works/pi-roam/v1/providers";
import type { InterfaceHolder, Things } from "@earendil-works/pi-roam/v1/server";
import type { MachineKeep } from "@earendil-works/pi-roam/v1/server/environments";
import { AgentConversation, AgentKind, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import { Vcs } from "@earendil-works/pi-roam/v1/vcs";
import type {
	CallResultMap,
	FilesTreeSnap,
	GitDiffSnap,
	GitStatusSnap,
	HomeOverviewSnap,
	InboxListSnap,
	PreferencesSnap,
	ResultFrame,
	SessionDockSnap,
	SessionInfoSnap,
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
				asker: "Refactor build pipeline's agent",
				why: "Choose a deployment target before running verification.",
				description: "Select target environment",
				input: {
					question: "Select target environment",
					choices: ["Staging", "Production"],
				},
				raisedAt: 1766563500000,
				expiresAt: 1767168300000,
				canAnswer: true,
				outcome: null,
				conversation: { session: "ses_alpha_1", key: "1", toolCall: "tc_ask/c1", entry: "12" },
			},
			{
				request: "req_elevation_1",
				type: "pi.things.elevation",
				workspace: "ses_alpha_1",
				place: "Refactor build pipeline",
				asker: "Refactor build pipeline's agent",
				why: "Needs temporary workspace admin access to update runner settings.",
				description: "Grant Admin access to Alpha Service",
				input: { workspace: "proj_alpha" },
				raisedAt: 1766563600000,
				expiresAt: 1767168400000,
				canAnswer: false,
				outcome: null,
			},
		];

		const inboxClosedRows = [
			{
				request: "req_hist_approved",
				type: Question.name,
				workspace: "ses_alpha_1",
				place: "Refactor build pipeline",
				asker: "Refactor build pipeline's agent",
				why: "Confirmed test suite target.",
				description: "Run integration tests?",
				raisedAt: 1766558500000,
				conversation: { session: "ses_alpha_1", key: "1", toolCall: "tc_tests/c1" },
				outcome: {
					request: "req_hist_approved",
					kind: "resolved",
					at: 1766559000000,
					result: { text: "Yes, run all" },
					answers: [{ person: "per_1", name: "Ann", answer: { text: "Yes, run all" } }],
				},
			},
			{
				request: "req_hist_rejected",
				type: "pi.things.elevation",
				workspace: "ses_ungrouped",
				place: "Release notes check",
				asker: "Release notes check's agent",
				why: "Declined temporary privilege request.",
				description: "Grant Admin access to workspace",
				raisedAt: 1766557500000,
				outcome: { request: "req_hist_rejected", kind: "declined", at: 1766558000000, by: "per_1", name: "Ann" },
			},
			{
				request: "req_hist_expired",
				type: Question.name,
				workspace: "ses_ungrouped",
				place: "Release notes check",
				asker: "Release notes check's agent",
				why: "",
				description: "Which release branch?",
				raisedAt: 1766556500000,
				outcome: { request: "req_hist_expired", kind: "expired", at: 1766557000000 },
			},
			{
				request: "req_hist_closed",
				type: Question.name,
				workspace: "ses_ungrouped",
				place: "Release notes check",
				asker: "Release notes check's agent",
				why: "",
				description: "Skip the changelog?",
				raisedAt: 1766555500000,
				outcome: { request: "req_hist_closed", kind: "closed", why: "withdrawn", at: 1766556000000 },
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

	it("matches adapter-generated S2-D fixtures (home.overview, settings.overview.plugins, session.info, files.read.too_large, git.status.unavailable) with zero ref leaks", async () => {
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

		let mode: "normal" | "unavail" = "normal";
		const mockCtx = {
			...BACKGROUND_CONTEXT,
			principal: { kind: "person", person: "per_1", name: "Alice", signIn: "si_1" },
			incarnation: "inc_s2d_fix",
			admittedOrigin: undefined,
			trace: async (_n: string, _a: unknown, fn: (c: unknown) => Promise<unknown>) => fn(mockCtx),
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				switch (Type.name) {
					case Workspace.name:
						return trackRef({
							info: makeStaticWatchable({ present: true, workspace: "ws_root", name: "Demo Pi", parent: null }),
							activity: makeStaticWatchable({
								touchedAt: 1766563200000,
								attention: "none",
								summary: { run: "idle", main: "1" },
							}),
						});
					case ThingsList.name: {
						if (params?.kind === AgentKind.name) {
							if (mode === "unavail") throw forbidden("No access");
							return trackRef({
								list: makeStaticWatchable({
									rows: [{ thing: "agt_1", kind: AgentKind.name, name: "Agent" }],
								}),
							});
						}
						if (mode === "unavail") throw forbidden("No global things");
						return trackRef({
							list: makeStaticWatchable({
								rows: [
									{
										thing: "prov_anthropic",
										kind: "pi.providers.anthropic",
										name: "Anthropic",
										hidden: false,
										available: true,
										letIn: true,
										blocked: null,
									},
									{
										thing: "tools_coding",
										kind: "pi.coding.tools",
										name: "Coding tools",
										hidden: false,
										available: true,
										letIn: true,
										blocked: null,
									},
								],
							}),
						});
					}
					case ManagedThingsList.name: {
						if (mode === "unavail") throw forbidden("No managed things");
						return trackRef({
							list: makeStaticWatchable({
								rows: [
									{
										thing: "prov_anthropic",
										kind: "pi.providers.anthropic",
										implements: ModelProvider.name,
										name: "Anthropic",
										from: "ws_root",
										hidden: false,
										available: true,
										letIn: true,
										blocked: null,
									},
								],
							}),
						});
					}
					case SessionModels.name:
						return trackRef(
							{
								complete: makeStaticWatchable(true),
								listed: makeStaticWatchable({
									rows: [{ provider: "prov_anthropic", name: "Anthropic", at: 0 }],
									moreAfter: false,
								}),
								list: async () => [
									{
										provider: "prov_anthropic",
										name: "Anthropic",
										providerName: "Anthropic",
										models: [
											{
												model: "claude-opus-5-6",
												name: "Claude Opus",
												reasoning: true,
												contextWindow: 1000000,
											},
											{
												model: "claude-sonnet-5-6",
												name: "Claude Sonnet",
												reasoning: true,
												contextWindow: 1000000,
											},
											{
												model: "claude-haiku-5-6",
												name: "Claude Haiku",
												reasoning: false,
												contextWindow: 200000,
											},
										],
									},
								],
							},
							["worker"],
						);
					case ControlPlugins.name:
						return trackRef({
							plugins: makeStaticWatchable({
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
										plugin: "pi.translations",
										root: "/plugins/builtin",
										origin: "earendil",
										rootRequired: false,
										manifest: { name: "pi.translations", title: "Translations" },
										warnings: 0,
										needs: 0,
										state: { kind: "off_pending" },
										switch: { kind: "free", on: false, from: "app" },
									},
								],
							}),
							toApply: makeStaticWatchable(1),
							failing: makeStaticWatchable({
								rows: [
									{
										plugin: "clickpm.odin",
										hostKey: "server",
										host: { kind: "server" },
										lines: ["build warning: check manifest"],
									},
								],
							}),
						});
					case AgentKind.contract.name:
						return trackRef({
							model: makeStaticWatchable({
								provider: "prov_anthropic",
								model: "claude-opus-5-6",
								thinking: "high",
							}),
							location: makeStaticWatchable({ machine: "mach_1", folder: "/repo" }),
							conversations: makeStaticWatchable({ rows: [] }),
						});
					case AgentConversation.name:
						if (mode === "unavail") throw forbidden("No conv access");
						return trackRef(
							{
								view: makeStaticWatchable({
									entries: [
										{
											id: 1,
											kind: "pi.user",
											model: [{ role: "system", content: "You are a helpful coding assistant." }],
										},
										{
											id: 2,
											kind: "pi.assistant",
											model: [
												{
													role: "assistant",
													model: "claude-opus-5-6",
													content: [{ type: "text", text: "Reading the file." }],
													durationMs: 1450,
													stopReason: "toolUse",
													usage: {
														input: 20000,
														output: 4800,
														cacheRead: 0,
														cacheWrite: 0,
														totalTokens: 24800,
														cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
													},
												},
											],
										},
										{
											id: 3,
											kind: "pi.tool-result",
											model: [
												{
													role: "toolResult",
													toolName: "read",
													content: [],
													durationMs: 120,
													isError: false,
												},
											],
										},
									],
									docs: {
										"pi.usage": {
											models: {
												"claude-opus-5-6": {
													input: 20000,
													output: 4800,
													cacheRead: 0,
													cacheWrite: 0,
													totalTokens: 24800,
													cost: { total: 0.37 },
												},
											},
										},
										"pi.live": {
											tools: [{ callId: "1", name: "odin test", status: "running" }],
										},
									},
								}),
							},
							["read"],
						);
					case Vcs.name:
						return trackRef({
							stack: async () => ({
								kind: "repository",
								stack: { branch: "feat/s2d", base: null, revisions: [] },
							}),
						});
					case Machines.name:
						return trackRef({ machines: makeStaticWatchable({ rows: [] }) });
					case Files.name:
						return trackRef({
							read: async () => ({ kind: "download", size: 1572864 }),
						});
					default:
						throw forbidden(`Unhandled: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const asModelProvider: InterfaceHolder<typeof ModelProvider> = async (_target) =>
			trackRef({
				info: makeStaticWatchable({
					providerType: "anthropic",
					providerName: "Anthropic",
					method: "api_key" as const,
					status: "signedIn" as const,
					catalog: { kind: "listed" as const },
				}),
			}) as unknown as Awaited<ReturnType<InterfaceHolder<typeof ModelProvider>>>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => mockCtx,
			machineKeep: () => undefined,
			fallbackPiName: () => "Demo Pi",
			asModelProvider,
		});
		const abort = new AbortController();
		await backend.hello(abort.signal);

		// 1. home.overview normal
		let homeSnap: HomeOverviewSnap | undefined;
		const unsubHome = await backend.subscribe(
			"s7",
			"home.overview",
			{},
			{
				emitSnap: (d) => {
					homeSnap = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		unsubHome();
		assert.deepEqual(homeSnap, readFixtureFrame<"home.overview">("home.overview.json").data);

		// 2. settings.overview.plugins
		let setSnap: SettingsOverviewSnap | undefined;
		const setOps: unknown[] = [];
		const unsubSet = await backend.subscribe(
			"s9",
			"settings.overview",
			{},
			{
				emitSnap: (d) => {
					setSnap = d;
				},
				emitOps: (ops) => {
					for (const op of ops) {
						if (op.op === "replace_settings") {
							setOps.push(op);
							setSnap = {
								...(op.pluginsCount !== undefined ? { pluginsCount: op.pluginsCount } : {}),
								...(op.pendingApply !== undefined ? { pendingApply: op.pendingApply } : {}),
								things: op.things,
								...(op.plugins !== undefined ? { plugins: op.plugins } : {}),
								...(op.providers !== undefined ? { providers: op.providers } : {}),
							};
						}
					}
				},
				emitError: () => {},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 15));
		unsubSet();
		assert.deepEqual(setSnap, readFixtureFrame<"settings.overview">("settings.overview.plugins.json").data);
		void setOps;

		// 3. session.info normal (R2: initial snap does not wait on model facts; tokensLimit/billing arrive via replace_session_info)
		let sinfoSnap: SessionInfoSnap | undefined;
		const unsubSinfo = await backend.subscribe(
			"s10",
			"session.info",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					sinfoSnap = d;
				},
				emitOps: (ops) => {
					for (const op of ops) {
						if (op.op === "replace_session_info") {
							sinfoSnap = {
								session: "ses_alpha_1",
								...(op.state !== undefined ? { state: op.state } : {}),
								overview: op.overview,
								trace: op.trace,
								...(op.prompt !== undefined ? { prompt: op.prompt } : {}),
								tasks: op.tasks,
							};
						}
					}
				},
				emitError: () => {},
			},
			abort.signal,
		);
		await new Promise((r) => setTimeout(r, 15));
		unsubSinfo();
		assert.deepEqual(sinfoSnap, readFixtureFrame<"session.info">("session.info.json").data);

		// 4. files.read.too_large
		const tooLargeRes = await backend.call(
			"files.read",
			{ session: "ses_alpha_1", path: "/repo/huge.log" },
			abort.signal,
		);
		assert.deepEqual(tooLargeRes, readResultFixtureFrame<"files.read">("files.read.too_large.json").data);

		// 5. unavailable variants (home.overview.unavailable, session.info.unavailable, git.status.unavailable)
		mode = "unavail";
		let homeUnavail: HomeOverviewSnap | undefined;
		const unsubHU = await backend.subscribe(
			"s8",
			"home.overview",
			{},
			{
				emitSnap: (d) => {
					homeUnavail = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		unsubHU();
		assert.deepEqual(homeUnavail, readFixtureFrame<"home.overview">("home.overview.unavailable.json").data);

		let sinfoUnavail: SessionInfoSnap | undefined;
		const unsubSU = await backend.subscribe(
			"s11",
			"session.info",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					sinfoUnavail = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		unsubSU();
		assert.deepEqual(sinfoUnavail, readFixtureFrame<"session.info">("session.info.unavailable.json").data);

		// git.status.unavailable with reason="noFolder": ThingsList returns empty agent list & Machines returns empty
		const noFolderCtx = {
			...mockCtx,
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				if (Type.name === ThingsList.name && params?.kind === AgentKind.name) {
					return trackRef({ list: makeStaticWatchable({ rows: [] }) });
				}
				return mockCtx.get(Type, params as never);
			},
		} as unknown as Ctx<PiRoamPrincipal>;
		const noFolderBackend = createChordStreamBackend(noFolderCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Demo Pi",
		});
		let gsUnavail: GitStatusSnap | undefined;
		const unsubGU = await noFolderBackend.subscribe(
			"s12",
			"git.status",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					gsUnavail = d;
				},
				emitOps: () => {},
				emitError: () => {},
			},
			abort.signal,
		);
		unsubGU();
		assert.deepEqual(gsUnavail, readFixtureFrame<"git.status">("git.status.unavailable.json").data);

		assert.equal(openRefs, 0, "S2-D fixture generation must release all Chord references");
	});

	it("matches adapter-generated S6-B fixtures (transcript.entries.usage, session.dock) with zero ref leaks", async () => {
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

		const conversationView = {
			conversation: { id: 1 },
			entries: [
				{
					id: 1,
					conversationId: 1,
					kind: "pi.sessions.chat",
					data: {
						said: "Audit the build cache and measure token usage.",
						sentAt: 1766563100000,
						author: { kind: "person", person: "p_ann", name: "Ann" },
					},
				},
				{
					id: 2,
					conversationId: 1,
					kind: "pi.assistant",
					model: [
						{
							role: "assistant",
							stopReason: "stop",
							content: [{ type: "text", text: "Cache hit rate is healthy and spend is recorded." }],
							usage: {
								input: 2000,
								output: 24000,
								cacheRead: 97000,
								cacheWrite: 1000,
								totalTokens: 124000,
								cost: { input: 0.05, output: 0.25, cacheRead: 0.05, cacheWrite: 0.02, total: 0.37 },
							},
							timestamp: 1766563150000,
						},
					],
				},
			],
			docs: {
				"pi.live": {},
				"pi.usage": {
					models: {
						"anthropic/claude-sonnet-4-6": {
							input: 2000,
							output: 24000,
							cacheRead: 97000,
							cacheWrite: 1000,
							totalTokens: 124000,
							cost: { input: 0.05, output: 0.25, cacheRead: 0.05, cacheWrite: 0.02, total: 0.37 },
						},
					},
					tools: {
						web_search: {
							input: 0,
							output: 0,
							cacheRead: 0,
							cacheWrite: 0,
							totalTokens: 0,
							cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0.05 },
						},
					},
				},
			},
		};

		const mockCtx = {
			principal: { kind: "person", person: "p_ann", name: "Ann", signIn: "si_1", owner: true },
			get: async (Type: Contract, params?: Record<string, unknown>) => {
				if (Type.name === Workspace.name) {
					return trackRef(
						{
							info: makeStaticWatchable({ workspace: "ws_root", name: "Demo Pi" }),
							activity: makeStaticWatchable({ summary: { main: "1" } }),
						},
						["present"],
					);
				}
				if (Type.name === AgentConversation.name) {
					return trackRef({ view: makeStaticWatchable(conversationView) }, ["read"]);
				}
				if (Type.name === ThingsList.name && params?.kind === AgentKind.name) {
					return trackRef({ list: makeStaticWatchable({ rows: [{ thing: "ag_alpha", kind: AgentKind.name }] }) });
				}
				if (Type.name === AgentKind.contract.name) {
					return trackRef({
						subagents: makeStaticWatchable({
							rows: [
								{
									conversation: "sub_1",
									name: "Explore code",
									run: { kind: "busy" },
									lastActivityAt: 1766563100000,
									forked: false,
								},
								{
									conversation: "sub_2",
									name: "Check tests",
									run: { kind: "idle" },
									lastActivityAt: NO_TIME,
									forked: false,
								},
								{
									conversation: "sub_3",
									name: "Lint check",
									run: { kind: "failed" },
									lastActivityAt: 1766563050000,
									forked: false,
								},
							],
						}),
					});
				}
				if (Type.name === SessionElevations.name) {
					return trackRef({
						elevations: makeStaticWatchable({
							rows: [{ workspace: "ws_1" }, { workspace: "ws_2" }],
						}),
					});
				}
				throw forbidden(`unexpected ${Type.name}`);
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
			fallbackPiName: () => "Demo Pi",
		});

		const abort = new AbortController();

		let usageSnap: TranscriptEntriesSnap | undefined;
		const unsubUsage = await backend.subscribe(
			"s20",
			"transcript.entries",
			{ session: "ses_alpha_1", conversation: "1" },
			{
				emitSnap: (d) => {
					usageSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubUsage();

		let dockSnap: SessionDockSnap | undefined;
		const unsubDock = await backend.subscribe(
			"s21",
			"session.dock",
			{ session: "ses_alpha_1" },
			{
				emitSnap: (d) => {
					dockSnap = d;
				},
				emitOps: () => {},
				emitError: (c, m) => {
					throw new Error(`${c}: ${m}`);
				},
			},
			abort.signal,
		);
		unsubDock();

		assert.equal(openRefs, 0, "S6-B fixture generation must release all Chord references");

		const usageFixture = readFixtureFrame<"transcript.entries">("transcript.entries.usage.json");
		assert.deepEqual(usageSnap, usageFixture.data);

		const dockFixture = readFixtureFrame<"session.dock">("session.dock.json");
		assert.deepEqual(dockSnap, dockFixture.data);
	});
});
