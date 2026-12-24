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
	type PiRoamPrincipal,
	Question,
	type Reference,
	RequestInbox,
	Workspace,
} from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import type { Things } from "@earendil-works/pi-roam/v1/server";
import { AgentConversation, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import type { InboxListSnap, SessionsListSnap, SnapFrame, TopicName, TranscriptEntriesSnap } from "../protocol.ts";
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
					default:
						throw forbidden(`Unhandled contract in fixture test: ${Type.name}`);
				}
			},
		} as unknown as Ctx<PiRoamPrincipal>;

		const backend = createChordStreamBackend(mockCtx, {
			things: { pi: async () => "ws_root" } as unknown as Reference<typeof Things>,
			serverCtx: () => undefined,
			machineKeep: () => undefined,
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
	});
});
