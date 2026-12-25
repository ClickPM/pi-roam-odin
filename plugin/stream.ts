// Live `/x/clickpm.odin/stream` session controller and upstream Chord contract adapter.
// Strictly executes every subscription and RPC call under `ctx.principal` and releases all watches
// and Chord references on `unsub`, replacement `sub`, or WebSocket `close`.

import * as PiRoamV1 from "@earendil-works/pi-roam/v1";
import {
	type ApplyRecord,
	ArchivedList,
	type ArchivedRow,
	appendedPath,
	type ChildRow,
	ChordError,
	type Context,
	type Ctx,
	checkValue,
	compareText,
	epochOf,
	FolderPath,
	forbidden,
	idOf,
	invalid,
	isChordError,
	type JsonObject,
	type KindName,
	ManagedThingsList,
	MyMarks,
	NAME_MAX,
	NO_TIME,
	PI_WORKSPACE,
	type PiRoamPrincipal,
	Question,
	type Reference,
	Request,
	type RequestId,
	RequestInbox,
	type RequestView,
	SessionId,
	type SwitchRefusal,
	sessionOf,
	type ThingOrWorkspaceId,
	ThingsList,
	type TypedPath,
	until,
	uuidv7,
	Workspace,
	type WorkspaceId,
	withAbortSignal,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { CodingApp, Project } from "@earendil-works/pi-roam/v1/coding";
import { ControlPlugins, type FailingPlugin, type PluginEntry, recordFailed } from "@earendil-works/pi-roam/v1/control";
import { type MachineId, Machines } from "@earendil-works/pi-roam/v1/environments";
import {
	FILES_TEXT_MAX,
	Files,
	type FilesReach,
	type FolderEntry,
	FolderListing,
	type FolderRead,
	type HomeRead,
} from "@earendil-works/pi-roam/v1/files";
import * as HarnessV1 from "@earendil-works/pi-roam/v1/harness";
import {
	type ConversationKey,
	INPUT_ENTRY,
	inputAuthor,
	type Location,
	type ModelChoice,
	saidParts,
} from "@earendil-works/pi-roam/v1/harness";
import { MyPreferences } from "@earendil-works/pi-roam/v1/preferences";
import { InstructionsKind } from "@earendil-works/pi-roam/v1/prompt";
import {
	type ModelId,
	ModelProvider,
	type ProviderId,
	type ProviderRows,
	SessionModels,
} from "@earendil-works/pi-roam/v1/providers";
import {
	type AssistantMessage,
	callerOfPrincipal,
	type EntryRecord,
	type InterfaceHolder,
	type LiveState,
	type Things,
	type UsageState,
} from "@earendil-works/pi-roam/v1/server";
import {
	checkMachine,
	type MachineKeep,
	machineAnswer,
	reachMachine,
} from "@earendil-works/pi-roam/v1/server/environments";
import { nearestDefaults } from "@earendil-works/pi-roam/v1/server/sessions";
import {
	AgentConversation,
	AgentKind,
	type ChatData,
	ChatEntry,
	ConversationChoice,
	type ConversationInfo,
	ReadAt,
	ROOT_MAIN,
	type SendTo,
	type SessionSummary,
	SessionWorkspace,
	type SubagentRow,
	type WhenBusy,
} from "@earendil-works/pi-roam/v1/sessions";
import { TerminalId } from "@earendil-works/pi-roam/v1/terminals";
import { type Revision, Vcs, type VcsRange } from "@earendil-works/pi-roam/v1/vcs";
import type { ConversationView } from "@earendil-works/pi-roam/v1/web";
import { cacheHitRateOf, contextTokensOf, transcriptUsageOf, usageLedgerCostUsd } from "./context-tokens.ts";
import {
	type BillingKind,
	type CallMethod,
	type CallParamsMap,
	type CallResultMap,
	diffInboxSnapshot,
	diffSessionsSnapshot,
	diffTerminalsSnapshot,
	diffTranscriptSnapshot,
	errorFrameFromThrown,
	FILES_LIST_ENTRIES_MAX,
	FILES_LIST_MAX_JSON_BYTES,
	FILES_SEARCH_RESULTS_MAX,
	type FileSearchItem,
	type FilesAccessKind,
	type FilesTreeSnap,
	type FileTreeEntry,
	GIT_PATCH_MAX_JSON_BYTES,
	GIT_STATUS_MAX_JSON_BYTES,
	type GitChangedFile,
	type GitChangedFolder,
	type GitCommitSummary,
	type GitDiffSnap,
	type GitScope,
	type GitStatusCommit,
	type GitStatusScopeParam,
	type GitStatusSnap,
	type HomeAppEntry,
	type HomeGlobalThing,
	type HomeOverviewSnap,
	type InboxAnchor,
	type InboxHistoryItem,
	type InboxItem,
	type InboxListSnap,
	type ModelsListSnap,
	makeErrorFrame,
	P4_TARGET_RANGE,
	PROTOCOL_VERSION,
	type PreferencesSnap,
	type ProviderSignInStatus,
	parseClientFrame,
	parseUnifiedDiffHunksWithStatus,
	type QueuedInput,
	type RunError,
	type RunKind,
	type ServerFrame,
	type SessionDockSnap,
	type SessionDockSubagents,
	type SessionInfoOverview,
	type SessionInfoSnap,
	type SessionProject,
	type SessionRow,
	type SessionsListSnap,
	type SessionTaskItem,
	type SessionTraceStep,
	type SettingsOverviewSnap,
	type SettingsPlugin,
	type SettingsProvider,
	type SettingsThing,
	type StreamOp,
	type TerminalListItem,
	type TerminalsListSnap,
	type TopicName,
	type TopicParamsMap,
	type TopicSnapMap,
	type TranscriptEntriesSnap,
	type TranscriptEntry,
	type TranscriptUsage,
	validateAndSplitTranscriptMentions,
} from "./protocol.ts";

/** Minimal WebSocket handle surface (`ws` / Chord `WebSocketHandle`) so stream sessions are unit-testable. */
export interface StreamSocketLike {
	readonly readyState: number;
	readonly OPEN: number;
	send(data: string): void;
	close(code?: number, data?: string): void;
	on(event: "message", listener: (data: Buffer | ArrayBuffer | Buffer[] | string, isBinary: boolean) => void): unknown;
	once(event: "close", listener: () => void): unknown;
}

export type SubscriptionEmitter<T extends TopicName> = {
	emitSnap(data: TopicSnapMap[T]): void;
	emitOps(ops: readonly StreamOp[]): void;
	emitError(code: string, message: string): void;
};

export interface StreamBackend {
	hello(
		signal: AbortSignal,
	): Promise<{ readonly piName: string; readonly rootWorkspace: string; readonly userName?: string }>;
	subscribe<T extends TopicName>(
		subId: string,
		topic: T,
		params: TopicParamsMap[T],
		emitter: SubscriptionEmitter<T>,
		signal: AbortSignal,
	): Promise<() => void>;
	call<M extends CallMethod>(method: M, params: CallParamsMap[M], signal: AbortSignal): Promise<CallResultMap[M]>;
}

/** Max buffered bytes before we stop pushing frames to a stalled receiver. */
const PINNED_MARK_NAME = "pi.coding.pinned";
const LANGUAGE_PREFERENCE_KEY = "pi.chrome.language";
const TERMINALS_POLL_MS = 5_000;
/** Max UTF-8 bytes returned by `files.read` so JSON frames remain safely under Chord's 1 MiB limit. */
export const FILES_READ_MAX_BYTES = 512 * 1024;
const FILES_READ_MAX_JSON_BYTES = 768 * 1024;
const GIT_DIFF_MAX_PATCH_BYTES = 512 * 1024;
const SESSION_PROMPT_MAX_CHARS = 65_536;
const SESSION_TRACE_MAX = 100;

/**
 * Runs one `/x/clickpm.odin/stream` WebSocket session:
 * 1. Enforces `principalKind === "person"` (`4403` otherwise).
 * 2. Queues any pipelined client frames until `hello` is transmitted first.
 * 3. Multiplexes `sub`, `unsub`, and `call` frames with deterministic cleanup on `unsub` and `close`.
 */
export async function handleOdinStream(
	socket: StreamSocketLike,
	principalKind: string | undefined,
	backend: StreamBackend,
): Promise<void> {
	if (principalKind !== "person") {
		socket.close(4403, "forbidden");
		return;
	}

	let closed = false;
	let helloSent = false;
	const connAbort = new AbortController();
	const pendingRaw: Array<{
		readonly data: Buffer | ArrayBuffer | Buffer[] | string;
		readonly isBinary: boolean;
	}> = [];
	const subs = new Map<string, { readonly abort: AbortController; cleanup: (() => void) | undefined }>();
	let activeFileSearch: { readonly callId: string; readonly abort: AbortController } | undefined;

	const sendFrame = (frame: ServerFrame): void => {
		if (closed || socket.readyState !== socket.OPEN) return;
		socket.send(JSON.stringify(frame));
	};

	const stopSubscription = (subId: string): void => {
		const active = subs.get(subId);
		if (active === undefined) return;
		subs.delete(subId);
		active.abort.abort();
		const cleanup = active.cleanup;
		active.cleanup = undefined;
		cleanup?.();
	};

	const closeAll = (): void => {
		if (closed) return;
		closed = true;
		connAbort.abort();
		if (activeFileSearch !== undefined) {
			activeFileSearch.abort.abort();
			activeFileSearch = undefined;
		}
		for (const subId of [...subs.keys()]) {
			stopSubscription(subId);
		}
		pendingRaw.length = 0;
	};

	socket.once("close", closeAll);

	const processMessage = (data: Buffer | ArrayBuffer | Buffer[] | string, isBinary: boolean): void => {
		if (closed) return;
		if (isBinary) {
			sendFrame(makeErrorFrame("unsupported_binary", "Binary frames are not supported on v1 JSON stream."));
			return;
		}
		const text = decodeFrameText(data);
		const parsed = parseClientFrame(text);
		if (!parsed.ok) {
			sendFrame(parsed.error);
			return;
		}
		const frame = parsed.frame;
		switch (frame.kind) {
			case "unsub":
				stopSubscription(frame.subId);
				return;
			case "sub": {
				stopSubscription(frame.subId);
				const subAbort = new AbortController();
				const entry: { readonly abort: AbortController; cleanup: (() => void) | undefined } = {
					abort: subAbort,
					cleanup: undefined,
				};
				subs.set(frame.subId, entry);
				const emitter: SubscriptionEmitter<TopicName> = {
					emitSnap: (snapData) => {
						if (subAbort.signal.aborted || subs.get(frame.subId) !== entry) return;
						sendFrame({ kind: "snap", subId: frame.subId, topic: frame.topic, data: snapData });
					},
					emitOps: (ops) => {
						if (ops.length === 0 || subAbort.signal.aborted || subs.get(frame.subId) !== entry) return;
						sendFrame({ kind: "ops", subId: frame.subId, ops });
					},
					emitError: (code, message) => {
						if (subAbort.signal.aborted || subs.get(frame.subId) !== entry) return;
						sendFrame(makeErrorFrame(code, message, { subId: frame.subId }));
					},
				};
				void backend
					.subscribe(frame.subId, frame.topic, frame.params, emitter, subAbort.signal)
					.then((cleanup) => {
						if (subAbort.signal.aborted || subs.get(frame.subId) !== entry) {
							cleanup();
							return;
						}
						entry.cleanup = cleanup;
					})
					.catch((error: unknown) => {
						if (subAbort.signal.aborted || subs.get(frame.subId) !== entry) return;
						subs.delete(frame.subId);
						sendFrame(errorFrameFromThrown(error, { subId: frame.subId }));
					});
				return;
			}
			case "call": {
				if (frame.method === "files.search") {
					if (activeFileSearch !== undefined) {
						const prev = activeFileSearch;
						activeFileSearch = undefined;
						prev.abort.abort();
						sendFrame(
							makeErrorFrame("cancelled", "File search superseded by a newer query.", { callId: prev.callId }),
						);
					}
					const searchAbort = new AbortController();
					const entry = { callId: frame.callId, abort: searchAbort };
					activeFileSearch = entry;
					void backend
						.call("files.search", frame.params as CallParamsMap["files.search"], searchAbort.signal)
						.then((result) => {
							if (activeFileSearch === entry) activeFileSearch = undefined;
							if (connAbort.signal.aborted || searchAbort.signal.aborted) return;
							sendFrame({ kind: "result", callId: frame.callId, data: result });
						})
						.catch((error: unknown) => {
							if (activeFileSearch === entry) activeFileSearch = undefined;
							if (connAbort.signal.aborted || searchAbort.signal.aborted) return;
							sendFrame(errorFrameFromThrown(error, { callId: frame.callId }));
						});
					return;
				}
				void backend
					.call(frame.method, frame.params, connAbort.signal)
					.then((result) => {
						if (connAbort.signal.aborted) return;
						sendFrame({ kind: "result", callId: frame.callId, data: result });
					})
					.catch((error: unknown) => {
						if (connAbort.signal.aborted) return;
						sendFrame(errorFrameFromThrown(error, { callId: frame.callId }));
					});
				return;
			}
		}
	};

	socket.on("message", (data, isBinary) => {
		if (closed) return;
		if (!helloSent) {
			pendingRaw.push({ data, isBinary });
			return;
		}
		processMessage(data, isBinary);
	});

	try {
		const { piName, rootWorkspace, userName } = await backend.hello(connAbort.signal);
		if (closed || socket.readyState !== socket.OPEN) return;
		sendFrame({
			kind: "hello",
			v: PROTOCOL_VERSION,
			p4: P4_TARGET_RANGE,
			piName,
			rootWorkspace,
			...(userName !== undefined && userName !== "" ? { userName } : {}),
		});
		helloSent = true;
		const queued = pendingRaw.splice(0, pendingRaw.length);
		for (const item of queued) {
			if (closed) break;
			processMessage(item.data, item.isBinary);
		}
	} catch {
		if (!closed) {
			closeAll();
			socket.close(1011, "handshake failed");
		}
	}
}

function decodeFrameText(data: Buffer | ArrayBuffer | Buffer[] | string): string {
	if (typeof data === "string") return data;
	if (Array.isArray(data)) return Buffer.concat(data).toString("utf8");
	if (data instanceof ArrayBuffer) return new TextDecoder().decode(new Uint8Array(data));
	return Buffer.from(data.buffer, data.byteOffset, data.byteLength).toString("utf8");
}

export type ChordServerDeps = {
	readonly things: Reference<typeof Things>;
	readonly asModelProvider?: InterfaceHolder<typeof ModelProvider>;
	readonly serverCtx: () => Ctx<PiRoamPrincipal> | undefined;
	readonly machineKeep: () => MachineKeep | undefined;
	readonly fallbackPiName: () => string;
};

type BackendSharedState = {
	readonly inboxRefreshers: Set<() => void>;
	readonly terminalRefreshers: Map<string, Set<() => void>>;
};

/**
 * Creates the production `StreamBackend` bound to the WebSocket upgrade's `ctx` (`ctx.principal`).
 * Every workspace, transcript, inbox, file, VCS, terminal, home, and settings access runs as `ctx.principal`.
 */
export function createChordStreamBackend(ctx: Ctx<PiRoamPrincipal>, deps: ChordServerDeps): StreamBackend {
	let cachedRootId: WorkspaceId | undefined;
	const shared: BackendSharedState = {
		inboxRefreshers: new Set(),
		terminalRefreshers: new Map(),
	};

	const resolveRoot = async (subCtx: Context): Promise<{ piName: string; rootWorkspace: WorkspaceId }> => {
		try {
			const rootRef = await ctx.get(Workspace, { workspace: PI_WORKSPACE });
			try {
				const info = rootRef.info.value;
				cachedRootId = info.workspace;
				return { piName: info.name || deps.fallbackPiName(), rootWorkspace: info.workspace };
			} finally {
				rootRef.release();
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
			const pi = await deps.things.pi({}, subCtx);
			cachedRootId = pi;
			return { piName: deps.fallbackPiName(), rootWorkspace: pi };
		}
	};

	return {
		hello: async (signal) => {
			const subCtx = withAbortSignal(signal, ctx);
			const { piName, rootWorkspace } = await resolveRoot(subCtx);
			const userName = ctx.principal?.kind === "person" ? ctx.principal.name : undefined;
			return { piName, rootWorkspace, ...(userName !== undefined ? { userName } : {}) };
		},

		subscribe: async (subId, topic, params, emitter, signal) => {
			const subCtx = withAbortSignal(signal, ctx);
			switch (topic) {
				case "sessions.list":
					return subscribeSessionsList(
						ctx,
						subCtx,
						subId,
						params as TopicParamsMap["sessions.list"],
						cachedRootId,
						emitter as SubscriptionEmitter<"sessions.list">,
					);
				case "transcript.entries":
					return subscribeTranscriptEntries(
						ctx,
						subCtx,
						params as TopicParamsMap["transcript.entries"],
						emitter as SubscriptionEmitter<"transcript.entries">,
					);
				case "inbox.list":
					return subscribeInboxList(ctx, subCtx, shared, emitter as SubscriptionEmitter<"inbox.list">);
				case "files.tree":
					return subscribeFilesTree(
						ctx,
						subCtx,
						subId,
						params as TopicParamsMap["files.tree"],
						emitter as SubscriptionEmitter<"files.tree">,
					);
				case "git.status":
					return subscribeGitStatus(
						ctx,
						subCtx,
						subId,
						params as TopicParamsMap["git.status"],
						emitter as SubscriptionEmitter<"git.status">,
					);
				case "git.diff":
					return subscribeGitDiff(
						ctx,
						subCtx,
						params as TopicParamsMap["git.diff"],
						emitter as SubscriptionEmitter<"git.diff">,
					);
				case "session.info":
					return subscribeSessionInfo(
						ctx,
						subCtx,
						params as TopicParamsMap["session.info"],
						deps,
						emitter as SubscriptionEmitter<"session.info">,
					);
				case "home.overview":
					return subscribeHomeOverview(
						ctx,
						subCtx,
						deps,
						resolveRoot,
						emitter as SubscriptionEmitter<"home.overview">,
					);
				case "terminals.list":
					return subscribeTerminalsList(
						ctx,
						subCtx,
						params as TopicParamsMap["terminals.list"],
						deps,
						cachedRootId,
						shared,
						emitter as SubscriptionEmitter<"terminals.list">,
					);
				case "settings.overview":
					return subscribeSettingsOverview(
						ctx,
						subCtx,
						deps,
						resolveRoot,
						emitter as SubscriptionEmitter<"settings.overview">,
					);
				case "preferences":
					return subscribePreferences(ctx, subCtx, emitter as SubscriptionEmitter<"preferences">);
				case "models.list":
					return subscribeModelsList(
						ctx,
						subCtx,
						params as TopicParamsMap["models.list"],
						deps,
						emitter as SubscriptionEmitter<"models.list">,
					);
				case "session.dock":
					return subscribeSessionDock(
						ctx,
						subCtx,
						params as TopicParamsMap["session.dock"],
						emitter as SubscriptionEmitter<"session.dock">,
					);
			}
		},

		call: async <M extends CallMethod>(
			method: M,
			params: CallParamsMap[M],
			signal: AbortSignal,
		): Promise<CallResultMap[M]> => {
			const callCtx = withAbortSignal(signal, ctx);
			switch (method) {
				case "transcript.send":
					return (await callTranscriptSend(
						ctx,
						callCtx,
						params as CallParamsMap["transcript.send"],
					)) as CallResultMap[M];
				case "transcript.stop":
					return (await callTranscriptStop(
						ctx,
						callCtx,
						params as CallParamsMap["transcript.stop"],
					)) as CallResultMap[M];
				case "sessions.create":
					return (await callSessionsCreate(
						ctx,
						callCtx,
						params as CallParamsMap["sessions.create"],
						deps,
					)) as CallResultMap[M];
				case "sessions.pin":
					return (await callSessionsPin(
						ctx,
						callCtx,
						params as CallParamsMap["sessions.pin"],
					)) as CallResultMap[M];
				case "sessions.archive":
					return (await callSessionsArchive(
						ctx,
						callCtx,
						params as CallParamsMap["sessions.archive"],
					)) as CallResultMap[M];
				case "inbox.respond":
					return (await callInboxRespond(
						ctx,
						callCtx,
						params as CallParamsMap["inbox.respond"],
						shared,
					)) as CallResultMap[M];
				case "inbox.undo":
					throw new ChordError({
						code: "unavailable",
						message:
							"inbox.undo is deprecated: upstream request settlement is non-reversible and cannot be undone.",
					});
				case "files.read":
					return (await callFilesRead(ctx, callCtx, params as CallParamsMap["files.read"])) as CallResultMap[M];
				case "files.list":
					return (await callFilesList(ctx, callCtx, params as CallParamsMap["files.list"])) as CallResultMap[M];
				case "files.info":
					return (await callFilesInfo(ctx, callCtx, params as CallParamsMap["files.info"])) as CallResultMap[M];
				case "files.search":
					return (await callFilesSearch(
						ctx,
						callCtx,
						params as CallParamsMap["files.search"],
					)) as CallResultMap[M];
				case "git.patch":
					return (await callGitPatch(ctx, callCtx, params as CallParamsMap["git.patch"])) as CallResultMap[M];
				case "terminals.create":
					return (await callTerminalsCreate(
						ctx,
						callCtx,
						params as CallParamsMap["terminals.create"],
						deps,
						cachedRootId,
						shared,
					)) as CallResultMap[M];
				case "terminals.close":
					return (await callTerminalsClose(
						ctx,
						callCtx,
						params as CallParamsMap["terminals.close"],
						deps,
						cachedRootId,
						shared,
					)) as CallResultMap[M];
				case "settings.toggle_plugin":
					return (await callSettingsTogglePlugin(
						ctx,
						callCtx,
						params as CallParamsMap["settings.toggle_plugin"],
					)) as CallResultMap[M];
				case "settings.apply_plugins":
					return (await callSettingsApplyPlugins(ctx, callCtx)) as CallResultMap[M];
				case "preferences.set_language":
					return (await callPreferencesSetLanguage(
						ctx,
						callCtx,
						params as CallParamsMap["preferences.set_language"],
					)) as CallResultMap[M];
				case "transcript.withdraw":
					return (await callTranscriptWithdraw(
						ctx,
						callCtx,
						params as CallParamsMap["transcript.withdraw"],
					)) as CallResultMap[M];
				case "session.set_model":
					return (await callSessionSetModel(
						ctx,
						callCtx,
						params as CallParamsMap["session.set_model"],
					)) as CallResultMap[M];
				case "session.compact":
					return (await callSessionCompact(
						ctx,
						callCtx,
						params as CallParamsMap["session.compact"],
					)) as CallResultMap[M];
				case "sessions.rename":
					return (await callSessionsRename(
						ctx,
						callCtx,
						params as CallParamsMap["sessions.rename"],
					)) as CallResultMap[M];
			}
		},
	};
}

function isExpectedUnavailable(error: unknown): boolean {
	return (
		isChordError(error) &&
		(error.code === "forbidden" || error.code === "gone" || error.code === "unavailable" || error.code === "invalid")
	);
}

/** Convenience container tracking watches and references for one live subscription. */
class DisposerBag {
	#closed = false;
	readonly #cleanups: Array<() => void> = [];

	get closed(): boolean {
		return this.#closed;
	}

	add(fn: () => void): void {
		if (this.#closed) {
			fn();
			return;
		}
		this.#cleanups.push(fn);
	}

	addRef(ref: { release(): void }): void {
		this.add(() => ref.release());
	}

	addWatch(watch: { stop(): Promise<unknown> }): void {
		this.add(() => {
			void watch.stop();
		});
	}

	dispose = (): void => {
		if (this.#closed) return;
		this.#closed = true;
		while (this.#cleanups.length > 0) {
			const fn = this.#cleanups.pop();
			try {
				fn?.();
			} catch {
				// Best-effort teardown on socket close / unsub.
			}
		}
	};
}

// ---------------------------------------------------------------------------
// 1. `sessions.list`
// ---------------------------------------------------------------------------

type WatchedContainer = {
	readonly id: WorkspaceId;
	name: string;
	readonly isRoot: boolean;
	children: readonly ChildRow[];
	readonly stop: () => void;
};

async function subscribeSessionsList(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	subId: string,
	params: TopicParamsMap["sessions.list"],
	knownRootId: WorkspaceId | undefined,
	emitter: SubscriptionEmitter<"sessions.list">,
): Promise<() => void> {
	const bag = new DisposerBag();
	const asked =
		params.workspace === undefined || params.workspace === "" || params.workspace === "root"
			? PI_WORKSPACE
			: (params.workspace as WorkspaceId);

	const containers = new Map<WorkspaceId, WatchedContainer>();
	const pendingContainers = new Set<WorkspaceId>();
	let archivedRows: readonly ArchivedRow[] = [];
	let rootId: WorkspaceId | undefined = knownRootId;
	let initialEmitted = false;
	let currentSnap: SessionsListSnap = { projects: [], rows: [] };

	const buildSnapshot = (): SessionsListSnap => {
		const projectsMap = new Map<string, SessionProject>();
		const rowsMap = new Map<string, SessionRow>();

		for (const container of containers.values()) {
			if (!container.isRoot && container.id !== rootId) {
				projectsMap.set(container.id, { id: container.id, name: container.name });
			}
			for (const child of container.children) {
				if (child.kind === Project.name || (!child.leaf && child.kind !== SessionWorkspace.name)) {
					projectsMap.set(child.workspace, { id: child.workspace, name: child.name });
					continue;
				}
				if (child.kind !== SessionWorkspace.name) continue;
				const parentIsProject = !container.isRoot && container.id !== rootId;
				const row = mapChildToSessionRow(
					child,
					parentIsProject ? container.id : undefined,
					parentIsProject ? container.name : undefined,
				);
				rowsMap.set(row.id, row);
			}
		}

		for (const arch of archivedRows) {
			if (arch.kind === Project.name) {
				if (!projectsMap.has(arch.workspace)) {
					projectsMap.set(arch.workspace, { id: arch.workspace, name: arch.name, archived: true });
				}
			} else if (arch.kind === SessionWorkspace.name) {
				if (!rowsMap.has(arch.workspace)) {
					const parentProject = projectsMap.get(arch.parent);
					const hasProject = arch.parent !== rootId && parentProject !== undefined;
					rowsMap.set(arch.workspace, {
						id: arch.workspace,
						title: arch.name,
						...(hasProject ? { projectId: arch.parent, projectName: parentProject.name } : {}),
						archived: true,
						run: "idle",
						updatedAt: arch.archivedAt,
					});
				}
			}
		}

		const projects = [...projectsMap.values()].sort((a, b) => compareText(a.name, b.name));
		const rows = [...rowsMap.values()].sort((a, b) => b.updatedAt - a.updatedAt || compareText(a.title, b.title));
		return { projects, rows };
	};

	const publishChange = (): void => {
		if (!initialEmitted || bag.closed) return;
		const next = buildSnapshot();
		const ops = diffSessionsSnapshot(currentSnap, next);
		currentSnap = next;
		if (ops.length > 0) emitter.emitOps(ops);
	};

	const ensureContainerWatched = async (target: WorkspaceId, isRoot: boolean): Promise<void> => {
		if (bag.closed || containers.has(target) || pendingContainers.has(target)) return;
		pendingContainers.add(target);
		let wsRef: Reference<typeof Workspace> | undefined;
		try {
			wsRef = await ctx.get(Workspace, { workspace: target });
			const info = wsRef.info.value;
			const actualId = info.workspace;
			if (isRoot && asked === PI_WORKSPACE) rootId = actualId;
			if (bag.closed || containers.has(actualId)) {
				wsRef.release();
				return;
			}
			const infoWatch = await wsRef.info.watch(subCtx);
			const childrenWatch = await wsRef.children.watch(subCtx);
			if (bag.closed) {
				void infoWatch.stop();
				void childrenWatch.stop();
				wsRef.release();
				return;
			}
			const ref = wsRef;
			const stopContainer = (): void => {
				containers.delete(actualId);
				void infoWatch.stop();
				void childrenWatch.stop();
				ref.release();
			};
			const container: WatchedContainer = {
				id: actualId,
				name: infoWatch.value.name,
				isRoot,
				children: childrenWatch.value.rows,
				stop: stopContainer,
			};
			containers.set(actualId, container);
			bag.add(stopContainer);

			const syncSubContainers = async (rows: readonly ChildRow[]): Promise<void> => {
				const liveChildContainers = new Set<WorkspaceId>();
				const opens: Promise<void>[] = [];
				for (const child of rows) {
					if (!child.leaf && child.kind !== SessionWorkspace.name) {
						liveChildContainers.add(child.workspace);
						if (!containers.has(child.workspace)) {
							opens.push(ensureContainerWatched(child.workspace, false));
						}
					}
				}
				if (isRoot) {
					for (const [cid, entry] of [...containers.entries()]) {
						if (!entry.isRoot && !liveChildContainers.has(cid)) {
							entry.stop();
						}
					}
				}
				if (opens.length > 0) await Promise.all(opens);
			};

			await syncSubContainers(container.children);

			infoWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				container.name = call.value.name;
				publishChange();
			});

			childrenWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				container.children = call.value.rows;
				await syncSubContainers(call.value.rows);
				publishChange();
			});
		} catch (error) {
			wsRef?.release();
			if (!isExpectedUnavailable(error) && !bag.closed) throw error;
		} finally {
			pendingContainers.delete(target);
		}
	};

	try {
		await ensureContainerWatched(asked, true);

		try {
			const archivedRef = await ctx.get(ArchivedList, { workspace: asked, screen: `odin:${subId}` });
			bag.addRef(archivedRef);
			const archivedWatch = await archivedRef.list.watch(subCtx);
			bag.addWatch(archivedWatch);
			archivedRows = archivedWatch.value.rows;
			archivedWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				archivedRows = call.value.rows;
				publishChange();
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		if (!bag.closed) {
			currentSnap = buildSnapshot();
			initialEmitted = true;
			emitter.emitSnap(currentSnap);
		}
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function mapChildToSessionRow(
	child: ChildRow,
	projectId: string | undefined,
	projectName: string | undefined,
): SessionRow {
	if (child.presence.kind !== "present") {
		return {
			id: child.workspace,
			title: child.name,
			...(projectId !== undefined ? { projectId } : {}),
			...(projectName !== undefined ? { projectName } : {}),
			run: "idle",
			updatedAt: 0,
			mainConversation: ROOT_MAIN,
		};
	}
	const summary = child.presence.summary as Partial<SessionSummary> | null;
	const run: RunKind =
		summary?.run === "busy" || summary?.run === "failed" || summary?.run === "stopped" ? summary.run : "idle";
	const pinned = child.presence.marks[PINNED_MARK_NAME] === true;
	const readMark = child.presence.marks[ReadAt.name];
	const answeredAt = summary?.answeredAt;
	const unread = typeof readMark === "number" && typeof answeredAt === "number" && readMark < answeredAt;
	const mainConversation = typeof summary?.main === "string" ? summary.main : ROOT_MAIN;

	return {
		id: child.workspace,
		title: child.name,
		...(projectId !== undefined ? { projectId } : {}),
		...(projectName !== undefined ? { projectName } : {}),
		...(pinned ? { pinned: true } : {}),
		run,
		...(unread ? { unread: true } : {}),
		updatedAt: child.presence.touchedAt,
		mainConversation,
	};
}

// ---------------------------------------------------------------------------
// 2. `transcript.entries`
// ---------------------------------------------------------------------------

async function subscribeTranscriptEntries(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	params: TopicParamsMap["transcript.entries"],
	emitter: SubscriptionEmitter<"transcript.entries">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		const conversation =
			params.conversation !== undefined && params.conversation !== ""
				? (params.conversation as ConversationKey)
				: await resolveMainConversation(ctx, subCtx, session);

		let convRef: Reference<typeof AgentConversation>;
		try {
			convRef = await ctx.get(AgentConversation, { session, conversation });
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				emitter.emitSnap({ session, conversation, run: "idle", entries: [] });
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(convRef);

		const readable = withTicks(convRef, "read");
		if (readable === undefined) {
			emitter.emitError("forbidden", "Read access denied for transcript.");
			bag.dispose();
			return () => {};
		}

		const viewWatch = await readable.view.watch(subCtx);
		bag.addWatch(viewWatch);

		// Cache committed-state usage figures across streaming ticks so `pi.live` deltas never recompute or emit `set_usage`.
		const usageCache: {
			initialized: boolean;
			entries: readonly EntryRecord[] | undefined;
			entryCount: number;
			firstEntryId: number | undefined;
			lastEntryId: number | undefined;
			before: number | undefined;
			contextTokens: number | undefined;
			cacheHitRate: number | undefined;
			usageDoc: UsageState | undefined;
			costUsd: number;
			usage: TranscriptUsage | undefined;
		} = {
			initialized: false,
			entries: undefined,
			entryCount: 0,
			firstEntryId: undefined,
			lastEntryId: undefined,
			before: undefined,
			contextTokens: undefined,
			cacheHitRate: undefined,
			usageDoc: undefined,
			costUsd: 0,
			usage: undefined,
		};

		const resolveUsage = (view: ConversationView | null | undefined): TranscriptUsage | undefined => {
			if (!view) {
				usageCache.initialized = false;
				usageCache.entries = undefined;
				usageCache.usageDoc = undefined;
				usageCache.usage = undefined;
				return undefined;
			}
			const firstEntryId = view.entries[0]?.id;
			const lastEntryId = view.entries.at(-1)?.id;
			const entriesSame =
				usageCache.initialized &&
				(view.entries === usageCache.entries ||
					(view.entries.length === usageCache.entryCount &&
						firstEntryId === usageCache.firstEntryId &&
						lastEntryId === usageCache.lastEntryId &&
						view.before === usageCache.before));
			if (!entriesSame) {
				usageCache.entries = view.entries;
				usageCache.entryCount = view.entries.length;
				usageCache.firstEntryId = firstEntryId;
				usageCache.lastEntryId = lastEntryId;
				usageCache.before = view.before;
				usageCache.contextTokens = contextTokensOf(view);
				usageCache.cacheHitRate = cacheHitRateOf(view);
			}
			const usageDoc = view.docs?.["pi.usage"] as UsageState | undefined;
			const docSame = usageCache.initialized && usageDoc === usageCache.usageDoc;
			if (!docSame) {
				usageCache.usageDoc = usageDoc;
				usageCache.costUsd = usageLedgerCostUsd(usageDoc);
			}
			if (!usageCache.initialized || !entriesSame || !docSame) {
				const prev = usageCache.usage;
				if (
					prev === undefined ||
					prev.contextTokens !== usageCache.contextTokens ||
					prev.cacheHitRate !== usageCache.cacheHitRate ||
					prev.costUsd !== usageCache.costUsd
				) {
					usageCache.usage = {
						...(usageCache.contextTokens !== undefined ? { contextTokens: usageCache.contextTokens } : {}),
						...(usageCache.cacheHitRate !== undefined ? { cacheHitRate: usageCache.cacheHitRate } : {}),
						costUsd: usageCache.costUsd,
					};
				}
				usageCache.initialized = true;
			}
			return usageCache.usage;
		};

		const me = ctx.principal?.kind === "person" ? ctx.principal.person : undefined;
		const initialView = viewWatch.value as ConversationView | null;
		let currentSnap = buildTranscriptSnapshot(session, conversation, initialView, me, resolveUsage(initialView));
		emitter.emitSnap(currentSnap);

		viewWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			const nextView = call.value as ConversationView | null;
			const nextSnap = buildTranscriptSnapshot(session, conversation, nextView, me, resolveUsage(nextView));
			const ops = diffTranscriptSnapshot(currentSnap, nextSnap);
			currentSnap = nextSnap;
			if (ops.length > 0) emitter.emitOps(ops);
		});

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

/**
 * Pure mapper converting Durable's `ConversationView` (`entries` + `docs["pi.live"]`) into
 * `docs/protocol.md` §2.3/§2.6's `TranscriptEntriesSnap`.
 * Assistant streaming partials in `pi.live.generation.message` share deterministic IDs (`msg_<timestamp>`)
 * with their committed `pi.assistant` entries so `diffTranscriptSnapshot` emits `append_thinking` and
 * `append_text` token deltas and transitions seamlessly on commit.
 */
export function buildTranscriptSnapshot(
	session: string,
	conversation: string,
	view: ConversationView | null | undefined,
	me?: string,
	cachedUsage?: TranscriptUsage,
): TranscriptEntriesSnap {
	if (!view) {
		return { session, conversation, run: "idle", entries: [] };
	}
	const live = view.docs?.["pi.live"] as LiveState | undefined;
	const run = mapLiveRunState(live);
	const liveToolSlots = new Map((live?.tools ?? []).map((slot) => [slot.callId, slot]));

	const entries: TranscriptEntry[] = [];
	const toolIndexById = new Map<string, number>();
	const usedAssistantIds = new Set<string>();
	let committedAssistantTimestamp: number | undefined;

	for (const record of view.entries) {
		switch (record.kind) {
			case INPUT_ENTRY:
			case "pi.user":
			case ChatEntry.kind: {
				const parsed = extractUserTextAndTime(record);
				const author = authorNameOf(record);
				const unreadMentions = unreadMentionsOf(record);
				entries.push({
					id: `entry_${record.id}`,
					role: "user",
					text: parsed.text,
					...(author !== undefined ? { author } : {}),
					...(unreadMentions !== undefined ? { unreadMentions } : {}),
					createdAt: parsed.createdAt,
				});
				break;
			}
			case "pi.assistant": {
				const msg = record.model?.[0] as AssistantMessage | undefined;
				if (msg === undefined) break;
				const ts = typeof msg.timestamp === "number" ? msg.timestamp : 0;
				committedAssistantTimestamp = ts;
				const { text, thinking, toolCalls } = extractAssistantParts(msg);
				const baseId = ts > 0 ? `msg_${ts}` : `entry_${record.id}`;
				const assistantId = usedAssistantIds.has(baseId) ? `${baseId}_${record.id}` : baseId;
				usedAssistantIds.add(assistantId);

				if (text !== "" || thinking !== "" || toolCalls.length === 0) {
					entries.push({
						id: assistantId,
						role: "assistant",
						text,
						...(thinking !== "" ? { thinking } : {}),
						createdAt: ts,
					});
				}
				for (const call of toolCalls) {
					const toolId = `tool_${call.id}`;
					const slot = liveToolSlots.get(call.id);
					const toolEntry: TranscriptEntry = {
						id: toolId,
						role: "tool",
						text: slot?.output ?? summarizeToolArgs(call.arguments),
						toolName: call.name,
						toolStatus: slot?.status ?? "running",
						createdAt: ts,
					};
					toolIndexById.set(toolId, entries.length);
					entries.push(toolEntry);
				}
				break;
			}
			case "pi.tool-result": {
				const resultMsg = record.model?.[0] as
					| {
							readonly toolCallId?: string;
							readonly toolName?: string;
							readonly content?: unknown;
							readonly isError?: boolean;
							readonly timestamp?: number;
					  }
					| undefined;
				if (resultMsg === undefined) break;
				const callId = resultMsg.toolCallId;
				const toolId = callId !== undefined ? `tool_${callId}` : `entry_${record.id}`;
				const text = extractContentText(resultMsg.content);
				const status = resultMsg.isError === true ? "error" : "done";
				const existingIdx = toolIndexById.get(toolId);
				if (existingIdx !== undefined) {
					const prev = entries[existingIdx]!;
					entries[existingIdx] = {
						...prev,
						text: text !== "" ? text : prev.text,
						...(resultMsg.toolName !== undefined ? { toolName: resultMsg.toolName } : {}),
						toolStatus: status,
					};
				} else {
					toolIndexById.set(toolId, entries.length);
					entries.push({
						id: toolId,
						role: "tool",
						text,
						...(resultMsg.toolName !== undefined ? { toolName: resultMsg.toolName } : {}),
						toolStatus: status,
						createdAt: typeof resultMsg.timestamp === "number" ? resultMsg.timestamp : 0,
					});
				}
				break;
			}
			case "pi.compaction":
			case "pi.reset":
			case "pi.system": {
				const sysText = extractSystemEntryText(record);
				if (sysText !== "") {
					entries.push({
						id: `entry_${record.id}`,
						role: "system",
						text: sysText,
						createdAt: extractEntryTimestamp(record),
					});
				}
				break;
			}
			default:
				break;
		}
	}

	// Append the in-flight streaming assistant generation if it hasn't committed yet.
	const streaming = live?.generation?.message as unknown as AssistantMessage | undefined;
	if (streaming !== undefined) {
		const ts = typeof streaming.timestamp === "number" ? streaming.timestamp : 0;
		const alreadyCommitted = ts > 0 && committedAssistantTimestamp === ts && usedAssistantIds.has(`msg_${ts}`);
		if (!alreadyCommitted) {
			const { text, thinking, toolCalls } = extractAssistantParts(streaming);
			const streamId = ts > 0 ? `msg_${ts}` : "msg_live";
			if (text !== "" || thinking !== "") {
				entries.push({
					id: streamId,
					role: "assistant",
					text,
					...(thinking !== "" ? { thinking } : {}),
					createdAt: ts,
				});
			}
			for (const call of toolCalls) {
				const toolId = `tool_${call.id}`;
				if (!toolIndexById.has(toolId)) {
					const slot = liveToolSlots.get(call.id);
					toolIndexById.set(toolId, entries.length);
					entries.push({
						id: toolId,
						role: "tool",
						text: slot?.output ?? summarizeToolArgs(call.arguments),
						toolName: call.name,
						toolStatus: slot?.status ?? "running",
						createdAt: ts,
					});
				}
			}
		}
	}

	const runError = run === "failed" ? runErrorOf(live) : undefined;
	const queue = readQueue(view, me);
	const usage = cachedUsage ?? transcriptUsageOf(view);
	return {
		session,
		conversation,
		run,
		...(runError !== undefined ? { runError } : {}),
		entries,
		...(queue.length > 0 ? { queue } : {}),
		usage,
	};
}

/** Durable's inbox item (`docs["pi.inbox"].items`): an input placed there and not delivered yet. */
type PlacedInput = {
	readonly id: number;
	readonly mode: "steer" | "followUp" | "write";
	readonly content?: unknown;
	readonly entry?: { readonly kind: string; readonly data?: unknown };
};

/** Upstream's own deliveries to the agent: nobody typed them, so they are no queued message. */
const DELIVERY_ENTRIES: ReadonlySet<string> = new Set([
	"pi.things.reply",
	"pi.things.request-status",
	"pi.things.elevation-ended",
]);

function placedInputs(view: ConversationView | null | undefined): readonly PlacedInput[] {
	const items = (view?.docs?.["pi.inbox"] as { readonly items?: readonly PlacedInput[] } | undefined)?.items;
	return Array.isArray(items) ? items : [];
}

function readQueue(view: ConversationView, me: string | undefined): QueuedInput[] {
	const queue: QueuedInput[] = [];
	for (const placed of placedInputs(view)) {
		if (placed.mode === "write") continue;
		if (placed.entry !== undefined && DELIVERY_ENTRIES.has(placed.entry.kind)) continue;
		const sender = inputAuthor(placed.entry);
		queue.push({
			item: placed.id,
			mode: placed.mode === "steer" ? "steer" : "follow-up",
			text: placedText(placed),
			...(sender !== undefined && sender.name !== "" ? { author: sender.name } : {}),
			mine: me !== undefined && sender?.kind === "person" && sender.person === me,
		});
	}
	return queue;
}

/** What the sender of a queued input typed, without the blocks upstream adds around it for the model. */
function placedText(placed: PlacedInput): string {
	if (!Array.isArray(placed.content) || inputAuthor(placed.entry) === undefined)
		return extractContentText(placed.content);
	return extractContentText(saidParts(placed.content as readonly unknown[], placed.entry));
}

function runErrorOf(live: LiveState | undefined): RunError | undefined {
	const failure = live?.runFailure as { readonly reason?: unknown; readonly detail?: unknown } | undefined;
	if (failure === undefined || typeof failure.reason !== "string") return undefined;
	return {
		reason: failure.reason,
		...(typeof failure.detail === "string" && failure.detail !== "" ? { detail: failure.detail } : {}),
	};
}

function authorNameOf(record: EntryRecord): string | undefined {
	const name =
		record.kind === ChatEntry.kind
			? (record.data as unknown as Partial<ChatData> | undefined)?.author?.name
			: inputAuthor(record)?.name;
	return typeof name === "string" && name !== "" ? name : undefined;
}

function mapLiveRunState(live: LiveState | undefined): RunKind {
	if (live?.run !== undefined) return "busy";
	if (live?.runFailure !== undefined) {
		return live.runFailure.reason === "aborted" ? "stopped" : "failed";
	}
	return "idle";
}

type SentMentionLike = {
	readonly label?: unknown;
	readonly outcome?: unknown;
};

/**
 * Labels of mentions the agent could not read (`unavailable` or `failed`), deduplicated in appearance order.
 * Reads `inputMentions` dynamically from `@earendil-works/pi-roam/v1/harness` so 1.10.0 stays compatible.
 */
function unreadMentionsOf(record: EntryRecord): readonly string[] | undefined {
	if (record.kind !== INPUT_ENTRY) return undefined;
	const fn = (HarnessV1 as Readonly<Record<string, unknown>>).inputMentions as
		| ((entry: EntryRecord) => readonly SentMentionLike[])
		| undefined;
	const mentions = typeof fn === "function" ? fn(record) : undefined;
	if (!Array.isArray(mentions) || mentions.length === 0) return undefined;
	const out: string[] = [];
	const seen = new Set<string>();
	for (const item of mentions) {
		if (item?.outcome !== "unavailable" && item?.outcome !== "failed") continue;
		if (typeof item.label !== "string" || item.label === "") continue;
		if (seen.has(item.label)) continue;
		seen.add(item.label);
		out.push(item.label);
	}
	return out.length > 0 ? out : undefined;
}

function extractUserTextAndTime(record: EntryRecord): { readonly text: string; readonly createdAt: number } {
	if (record.kind === ChatEntry.kind && record.data !== undefined && typeof record.data === "object") {
		const chat = record.data as unknown as ChatData;
		return {
			text: typeof chat.said === "string" ? chat.said : "",
			createdAt: typeof chat.sentAt === "number" ? chat.sentAt : 0,
		};
	}
	const firstModel = record.model?.[0] as { readonly content?: unknown; readonly timestamp?: number } | undefined;
	const createdAt = typeof firstModel?.timestamp === "number" ? epochOf(firstModel.timestamp) : 0;
	const rawContent = firstModel?.content;
	if (typeof rawContent === "string") {
		return { text: rawContent, createdAt };
	}
	if (Array.isArray(rawContent)) {
		const author = inputAuthor(record);
		const parts =
			author === undefined
				? rawContent
				: saidParts(rawContent as ReadonlyArray<{ readonly type: "text"; readonly text: string }>, record);
		return { text: extractContentText(parts), createdAt };
	}
	return { text: "", createdAt };
}

function extractAssistantParts(message: Pick<AssistantMessage, "content">): {
	readonly text: string;
	readonly thinking: string;
	readonly toolCalls: ReadonlyArray<{
		readonly id: string;
		readonly name: string;
		readonly arguments: Record<string, unknown>;
	}>;
} {
	const texts: string[] = [];
	const thoughts: string[] = [];
	const toolCalls: Array<{
		readonly id: string;
		readonly name: string;
		readonly arguments: Record<string, unknown>;
	}> = [];
	for (const part of message.content ?? []) {
		if (part.type === "text") texts.push(part.text);
		else if (part.type === "thinking") thoughts.push(part.thinking);
		else if (part.type === "toolCall") {
			toolCalls.push({
				id: part.id,
				name: part.name,
				arguments: (part.arguments ?? {}) as Record<string, unknown>,
			});
		}
	}
	return {
		text: texts.join("\n\n"),
		thinking: thoughts.join("\n\n"),
		toolCalls,
	};
}

function extractContentText(content: unknown): string {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	const texts: string[] = [];
	for (const part of content) {
		if (typeof part === "object" && part !== null && (part as { type?: unknown }).type === "text") {
			const t = (part as { text?: unknown }).text;
			if (typeof t === "string") texts.push(t);
		}
	}
	return texts.join("\n\n");
}

const COMPACTION_PREFIX =
	"The conversation history before this point was compacted into the following summary:\n\n<summary>\n";
const COMPACTION_SUFFIX = "\n</summary>";

function extractSystemEntryText(record: EntryRecord): string {
	const first = record.model?.[0] as { readonly content?: unknown } | undefined;
	let text = extractContentText(first?.content);
	if (record.kind === "pi.compaction" && text.startsWith(COMPACTION_PREFIX) && text.endsWith(COMPACTION_SUFFIX)) {
		text = text.slice(COMPACTION_PREFIX.length, -COMPACTION_SUFFIX.length);
	}
	if (text.trim() !== "") return text.trim();
	if (record.kind === "pi.compaction") return "Context compacted";
	if (record.kind === "pi.reset") return "Context reset";
	return "";
}

function extractEntryTimestamp(record: EntryRecord): number {
	const ts = (record.model?.[0] as { readonly timestamp?: unknown } | undefined)?.timestamp;
	return typeof ts === "number" ? ts : 0;
}

function summarizeToolArgs(args: Record<string, unknown>): string {
	const keys = Object.keys(args);
	if (keys.length === 0) return "";
	try {
		const text = JSON.stringify(args);
		return text.length <= 400 ? text : `${text.slice(0, 397)}...`;
	} catch {
		return "";
	}
}

async function resolveMainConversation(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	session: SessionId,
): Promise<ConversationKey> {
	let wsRef: Reference<typeof Workspace> | undefined;
	try {
		wsRef = await ctx.get(Workspace, { workspace: session });
		const present = withTicks(wsRef, "present");
		if (present === undefined) return ROOT_MAIN;
		const actWatch = await present.activity.watch(subCtx);
		try {
			const summary = actWatch.value.summary as Partial<SessionSummary> | null;
			return typeof summary?.main === "string" ? (summary.main as ConversationKey) : ROOT_MAIN;
		} finally {
			void actWatch.stop();
		}
	} catch {
		return ROOT_MAIN;
	} finally {
		wsRef?.release();
	}
}

/** The session's agent thing as the caller may hold it; `undefined` when there is none to see. The caller releases it. */
async function openAgent(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	session: SessionId,
): Promise<Reference<typeof AgentKind.contract> | undefined> {
	const listRef = await ctx.get(ThingsList, { workspace: session, kind: AgentKind.name, from: "here" });
	try {
		const listWatch = await listRef.list.watch(subCtx);
		const row = listWatch.value.rows[0];
		void listWatch.stop();
		const thing = row === undefined ? undefined : idOf(AgentKind, row);
		return thing === undefined ? undefined : await ctx.get(AgentKind.contract, { workspace: session, thing });
	} finally {
		listRef.release();
	}
}

/** How long a reader waits for upstream to finish reading every provider before it takes what is there. */
const MODELS_COMPLETE_WAIT_MS = 5_000;

type OfferedModels = { readonly rows: readonly ProviderRows[]; readonly complete: boolean };

/**
 * The models offered to some agents. The rows are the server's to read (`worker`), so callers that answer a person
 * hold `SessionModels` as that person first. A fresh object lists nothing until `complete`: reading earlier would say
 * a Pi with providers has none. `undefined` when they can't be read.
 */
async function readOfferedModels(
	params: { readonly workspace: WorkspaceId; readonly agents: "own" | "new" },
	callCtx: Context,
	deps: ChordServerDeps,
	options?: { readonly waitForComplete?: boolean },
): Promise<OfferedModels | undefined> {
	const serverCtx = deps.serverCtx();
	if (serverCtx === undefined) return undefined;
	let modelsRef: Reference<typeof SessionModels> | undefined;
	try {
		modelsRef = await serverCtx.get(SessionModels, params);
		const worker = withTicks(modelsRef, "worker");
		if (worker === undefined) return undefined;
		let complete: boolean;
		if (options?.waitForComplete === false) {
			const completeWatch = await modelsRef.complete.watch(callCtx);
			complete = completeWatch.value;
			void completeWatch.stop();
		} else {
			complete = await modelsComplete(modelsRef, callCtx);
		}
		return { rows: await worker.list({}, callCtx), complete };
	} catch {
		return undefined;
	} finally {
		modelsRef?.release();
	}
}

async function modelsComplete(modelsRef: Reference<typeof SessionModels>, callCtx: Context): Promise<boolean> {
	const timeout = new AbortController();
	const timer = setTimeout(() => timeout.abort(), MODELS_COMPLETE_WAIT_MS);
	timer.unref?.();
	try {
		return await until(modelsRef.complete, (complete) => complete, withAbortSignal(timeout.signal, callCtx));
	} catch (error) {
		if (timeout.signal.aborted) return false;
		throw error;
	} finally {
		clearTimeout(timer);
	}
}

function findContextWindow(rows: readonly ProviderRows[], choice: ModelChoice): number | undefined {
	const provider = rows.find((row) => row.provider === choice.provider);
	const contextWindow = provider?.models.find((info) => info.model === choice.model)?.contextWindow;
	return contextWindow !== undefined && contextWindow > 0 ? contextWindow : undefined;
}

async function readContextWindow(
	choice: ModelChoice,
	session: SessionId,
	subCtx: Context,
	deps: ChordServerDeps,
): Promise<number | undefined> {
	const serverCtx = deps.serverCtx();
	if (serverCtx === undefined) return undefined;
	let modelsRef: Reference<typeof SessionModels> | undefined;
	try {
		modelsRef = await serverCtx.get(SessionModels, { workspace: session, agents: "own" });
		const worker = withTicks(modelsRef, "worker");
		if (worker === undefined) return undefined;
		// T3: Upstream keeps previously listed providers available while `complete` is false; check once before waiting.
		const immediate = findContextWindow(await worker.list({}, subCtx), choice);
		if (immediate !== undefined) return immediate;
		await modelsComplete(modelsRef, subCtx);
		return findContextWindow(await worker.list({}, subCtx), choice);
	} catch {
		return undefined;
	} finally {
		modelsRef?.release();
	}
}

/** How the login behind `choice` is paid for; `undefined` when the caller may not read it. */
async function readBilling(
	choice: ModelChoice,
	session: SessionId,
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	deps: ChordServerDeps,
): Promise<BillingKind | undefined> {
	if (deps.asModelProvider === undefined) return undefined;
	let providerRef: Awaited<ReturnType<InterfaceHolder<typeof ModelProvider>>> | undefined;
	try {
		providerRef = await deps.asModelProvider({ workspace: session, thing: choice.provider }, ctx);
		const infoWatch = await providerRef.info.watch(subCtx);
		const { method } = infoWatch.value;
		void infoWatch.stop();
		return method === "oauth" ? "subscription" : method === "api_key" ? "api-key" : undefined;
	} catch {
		return undefined;
	} finally {
		providerRef?.release();
	}
}

// ---------------------------------------------------------------------------
// 2b. `models.list`
// ---------------------------------------------------------------------------

async function subscribeModelsList(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	params: TopicParamsMap["models.list"],
	deps: ChordServerDeps,
	emitter: SubscriptionEmitter<"models.list">,
): Promise<() => void> {
	const bag = new DisposerBag();
	const bagAbort = new AbortController();
	bag.add(() => bagAbort.abort());
	const onSubAbort = (): void => bag.dispose();
	if (subCtx.abortSignal !== undefined) {
		if (subCtx.abortSignal.aborted) {
			bag.dispose();
			return bag.dispose;
		}
		subCtx.abortSignal.addEventListener("abort", onSubAbort, { once: true });
		bag.add(() => subCtx.abortSignal?.removeEventListener("abort", onSubAbort));
	}
	const liveCtx = withAbortSignal(bagAbort.signal, subCtx);
	try {
		const session = asSessionId(params.session);
		let offered: OfferedModels = { rows: [], complete: false };
		let unavailable: string | undefined;
		let current: ModelChoice | null = null;
		let billing: BillingKind | undefined;
		let billingProvider: ProviderId | undefined;
		let billingSeq = 0;
		let agentRef: Reference<typeof AgentKind.contract> | undefined;
		let emitted: ModelsListSnap | undefined;
		let rowsSeq = 0;
		let appliedSeq = 0;

		const build = (): ModelsListSnap => ({
			session,
			...(unavailable !== undefined
				? { state: "unavailable" as const, ...(unavailable !== "" ? { error: unavailable } : {}) }
				: offered.complete
					? {}
					: { partial: true as const }),
			current:
				current === null
					? null
					: {
							provider: current.provider,
							model: current.model,
							thinking: current.thinking,
							...(billing !== undefined ? { billing } : {}),
						},
			canSet: withTicks(agentRef, "configure") !== undefined,
			providers: offered.rows.map(({ provider, name, providerName, models }) => ({
				provider,
				name,
				providerName,
				models: models.map((info) => ({
					model: info.model,
					name: info.name,
					reasoning: info.reasoning,
					contextWindow: info.contextWindow,
				})),
			})),
		});

		const publish = (): void => {
			if (emitted === undefined || bag.closed || subCtx.abortSignal?.aborted) return;
			const next = build();
			if (JSON.stringify(next) === JSON.stringify(emitted)) return;
			emitted = next;
			const { session: _session, ...rest } = next;
			emitter.emitOps([{ op: "replace_models", ...rest }]);
		};

		// Async billing lookup: never delays the initial `snap`, skips re-reads while the provider stays the same,
		// clears stale billing immediately on provider switch, and omits billing if unreadable.
		const refreshBilling = (choice: ModelChoice | null): void => {
			if (choice === null) {
				billingSeq++;
				billingProvider = undefined;
				billing = undefined;
				return;
			}
			const nextProvider = choice.provider;
			if (nextProvider === billingProvider) return;
			billingProvider = nextProvider;
			billing = undefined;
			const seq = ++billingSeq;
			void (async () => {
				const method = await readBilling(choice, session, ctx, liveCtx, deps);
				if (bag.closed || subCtx.abortSignal?.aborted || seq !== billingSeq) return;
				billing = method;
				publish();
			})();
		};

		// T2: Apply reads monotonically (`seq > appliedSeq`) so stale reads never overwrite newer ones (R1),
		// while in-order reads still publish under frequent changes instead of starving until events stop.
		const refreshRows = async (): Promise<void> => {
			const seq = ++rowsSeq;
			const read = await readOfferedModels({ workspace: session, agents: "own" }, liveCtx, deps, {
				waitForComplete: false,
			});
			if (bag.closed || subCtx.abortSignal?.aborted || seq <= appliedSeq) return;
			appliedSeq = seq;
			if (read === undefined) {
				unavailable = "";
				offered = { rows: [], complete: false };
			} else {
				unavailable = undefined;
				offered = read;
			}
		};

		// Held as the caller: whoever may not see the session's models gets none of the rows read as the server below.
		try {
			const modelsRef = await ctx.get(SessionModels, { workspace: session, agents: "own" });
			bag.addRef(modelsRef);
			const [completeWatch, listedWatch] = await Promise.all([
				modelsRef.complete.watch(subCtx),
				modelsRef.listed.watch(subCtx),
			]);
			bag.addWatch(completeWatch);
			bag.addWatch(listedWatch);

			// T2: Count the 5-second initial wait for `complete` once from subscription start;
			// `listed` updates during this wait neither reset the timer nor discard the initial read.
			let initialWaitDone = completeWatch.value === true || deps.serverCtx() === undefined;
			let initialWaitResolve: (() => void) | undefined;
			const resolveInitialWait = (): void => {
				const done = initialWaitResolve;
				initialWaitResolve = undefined;
				done?.();
			};
			bag.add(resolveInitialWait);

			completeWatch.start(async (call) => {
				if (bag.closed) return;
				if (call.kind !== "value") {
					initialWaitDone = true;
					resolveInitialWait();
					return;
				}
				if (!initialWaitDone) {
					if (call.value) {
						initialWaitDone = true;
						resolveInitialWait();
					}
					return;
				}
				await refreshRows();
				publish();
			});
			listedWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				if (!initialWaitDone) return;
				await refreshRows();
				publish();
			});

			if (!initialWaitDone && !bag.closed && !liveCtx.abortSignal?.aborted) {
				await new Promise<void>((resolve) => {
					let settled = false;
					const finish = (): void => {
						if (settled) return;
						settled = true;
						initialWaitDone = true;
						initialWaitResolve = undefined;
						clearTimeout(timer);
						liveCtx.abortSignal?.removeEventListener("abort", finish);
						resolve();
					};
					initialWaitResolve = finish;
					const timer = setTimeout(finish, MODELS_COMPLETE_WAIT_MS);
					timer.unref?.();
					liveCtx.abortSignal?.addEventListener("abort", finish, { once: true });
					if (completeWatch.closed !== undefined) {
						void completeWatch.closed.then(finish);
					}
				});
			}

			if (!bag.closed && !subCtx.abortSignal?.aborted) {
				await refreshRows();
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
			unavailable = error instanceof Error ? error.message : "";
		}

		if (bag.closed || subCtx.abortSignal?.aborted) {
			bag.dispose();
			return bag.dispose;
		}

		try {
			const conversation = await resolveMainConversation(ctx, subCtx, session);
			const choiceRef = await ctx.get(ConversationChoice, { session, conversation });
			bag.addRef(choiceRef);
			const choiceWatch = await choiceRef.model.watch(subCtx);
			bag.addWatch(choiceWatch);
			current = choiceWatch.value;
			choiceWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				current = call.value;
				refreshBilling(current);
				publish();
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		try {
			agentRef = await openAgent(ctx, subCtx, session);
			if (agentRef !== undefined) bag.addRef(agentRef);
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		if (!bag.closed && !subCtx.abortSignal?.aborted) {
			emitted = build();
			emitter.emitSnap(emitted);
			refreshBilling(current);
		}
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

// ---------------------------------------------------------------------------
// 2c. `session.dock`
// ---------------------------------------------------------------------------

/** Hold the running dock look after the last subagent stops so quick follow-up spawns never flicker (`subagents-bar.tsx`). */
export const SUBAGENTS_SETTLE_MS = 1_500;

/** Summarizes unarchived subagent rows using upstream `plugins/subagents/agents.ts`'s `groupOf` rules. */
export function summarizeSubagents(rows: readonly SubagentRow[]): SessionDockSubagents {
	let running = 0;
	let failed = 0;
	for (const row of rows) {
		switch (row.run.kind) {
			case "failed":
				failed++;
				break;
			case "busy":
				running++;
				break;
			case "idle":
				if (row.lastActivityAt === NO_TIME) running++;
				break;
			case "stopped":
				break;
		}
	}
	const total = rows.length;
	const onlyName = total === 1 && rows[0]!.name !== "" ? rows[0]!.name : undefined;
	return {
		total,
		running,
		failed,
		...(onlyName !== undefined ? { name: onlyName } : {}),
	};
}

function sameSessionDockSubagents(a: SessionDockSubagents | undefined, b: SessionDockSubagents | undefined): boolean {
	if (a === undefined || b === undefined) return a === b;
	return a.total === b.total && a.running === b.running && a.failed === b.failed && a.name === b.name;
}

function sameSessionDockSnap(a: SessionDockSnap, b: SessionDockSnap): boolean {
	return (
		a.session === b.session && a.elevations === b.elevations && sameSessionDockSubagents(a.subagents, b.subagents)
	);
}

type SessionElevationsWatch = {
	readonly value: { readonly rows: readonly unknown[] };
	start(
		listener: (
			call:
				| { readonly kind: "value"; readonly value: { readonly rows: readonly unknown[] } }
				| { readonly kind: "failed"; readonly error: unknown },
		) => Promise<void>,
	): void;
	stop(): Promise<unknown>;
};

type SessionElevationsRef = {
	readonly elevations?: { watch(callCtx: Context): Promise<SessionElevationsWatch> };
	release(): void;
};

async function subscribeSessionDock(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	params: TopicParamsMap["session.dock"],
	emitter: SubscriptionEmitter<"session.dock">,
): Promise<() => void> {
	const bag = new DisposerBag();
	const onSubAbort = (): void => bag.dispose();
	if (subCtx.abortSignal !== undefined) {
		if (subCtx.abortSignal.aborted) {
			bag.dispose();
			return bag.dispose;
		}
		subCtx.abortSignal.addEventListener("abort", onSubAbort, { once: true });
		bag.add(() => subCtx.abortSignal?.removeEventListener("abort", onSubAbort));
	}
	try {
		const session = asSessionId(params.session);
		let rawSubagents: SessionDockSubagents | undefined;
		let displayedSubagents: SessionDockSubagents | undefined;
		let elevations: number | undefined;
		let settleTimer: ReturnType<typeof setTimeout> | undefined;
		let emitted: SessionDockSnap | undefined;

		const clearSettleTimer = (): void => {
			if (settleTimer !== undefined) {
				clearTimeout(settleTimer);
				settleTimer = undefined;
			}
		};
		bag.add(clearSettleTimer);

		const build = (): SessionDockSnap => ({
			session,
			...(displayedSubagents !== undefined ? { subagents: displayedSubagents } : {}),
			...(elevations !== undefined ? { elevations } : {}),
		});

		const publish = (): void => {
			if (emitted === undefined || bag.closed || subCtx.abortSignal?.aborted) return;
			const next = build();
			if (sameSessionDockSnap(emitted, next)) return;
			emitted = next;
			emitter.emitOps([{ op: "replace_dock", ...next }]);
		};

		// 1. Subagents (`AgentKind.subagents`), read independently under `ctx.principal`.
		try {
			const agentRef = await openAgent(ctx, subCtx, session);
			if (agentRef !== undefined) {
				bag.addRef(agentRef);
				if (agentRef.subagents !== undefined && typeof agentRef.subagents.watch === "function") {
					const subWatch = await agentRef.subagents.watch(subCtx);
					bag.addWatch(subWatch);
					rawSubagents = summarizeSubagents(subWatch.value.rows);
					displayedSubagents = rawSubagents;
					subWatch.start(async (call) => {
						if (bag.closed) return;
						if (call.kind !== "value") {
							clearSettleTimer();
							rawSubagents = undefined;
							displayedSubagents = undefined;
							publish();
							return;
						}
						const prevRaw = rawSubagents;
						const nextRaw = summarizeSubagents(call.value.rows);
						rawSubagents = nextRaw;
						if (nextRaw.running > 0 || nextRaw.total === 0) {
							clearSettleTimer();
							displayedSubagents = nextRaw;
							publish();
							return;
						}
						if ((displayedSubagents?.running ?? 0) > 0) {
							const countsChanged =
								prevRaw === undefined ||
								prevRaw.total !== nextRaw.total ||
								prevRaw.running !== nextRaw.running ||
								prevRaw.failed !== nextRaw.failed;
							if (settleTimer === undefined || countsChanged) {
								clearSettleTimer();
								settleTimer = setTimeout(() => {
									settleTimer = undefined;
									if (bag.closed || subCtx.abortSignal?.aborted) return;
									displayedSubagents = rawSubagents;
									publish();
								}, SUBAGENTS_SETTLE_MS);
								settleTimer.unref?.();
							}
							return;
						}
						clearSettleTimer();
						displayedSubagents = nextRaw;
						publish();
					});
				}
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		// 2. Elevations (`SessionElevations`, added in `@earendil-works/pi-roam` 1.11.0), read dynamically so 1.10.0 keeps working.
		const sessionElevationsContract = (PiRoamV1 as Readonly<Record<string, unknown>>).SessionElevations;
		if (sessionElevationsContract !== undefined) {
			try {
				const elevRef = await (
					ctx.get as (
						contract: unknown,
						args: { readonly workspace: WorkspaceId },
					) => Promise<SessionElevationsRef>
				)(sessionElevationsContract, { workspace: session });
				bag.addRef(elevRef);
				if (elevRef.elevations !== undefined && typeof elevRef.elevations.watch === "function") {
					const elevWatch = await elevRef.elevations.watch(subCtx);
					bag.addWatch(elevWatch);
					elevations = elevWatch.value.rows.length;
					elevWatch.start(async (call) => {
						if (bag.closed) return;
						if (call.kind !== "value") {
							elevations = undefined;
							publish();
							return;
						}
						elevations = call.value.rows.length;
						publish();
					});
				}
			} catch (error) {
				if (!isExpectedUnavailable(error) && !(isChordError(error) && error.code === "contract_mismatch")) {
					throw error;
				}
			}
		}

		if (!bag.closed && !subCtx.abortSignal?.aborted) {
			emitted = build();
			emitter.emitSnap(emitted);
		}
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

// ---------------------------------------------------------------------------
// 3. `inbox.list` (extended with `history` and `upsert_history` ops)
// ---------------------------------------------------------------------------

async function subscribeInboxList(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	shared: BackendSharedState,
	emitter: SubscriptionEmitter<"inbox.list">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		let inboxRef: Reference<typeof RequestInbox>;
		try {
			inboxRef = await ctx.get(RequestInbox, {});
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				emitter.emitSnap({ waiting: [], unreadCount: 0, history: [] });
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(inboxRef);

		const readInbox = async (): Promise<InboxListSnap> => {
			const [unreadCount, actionable, closedPage] = await Promise.all([
				inboxRef.count({}, subCtx),
				inboxRef.actionablePage({ limit: 100 }, subCtx),
				readClosedInboxPage(inboxRef, subCtx),
			]);
			const history: InboxHistoryItem[] = [];
			for (const row of closedPage) {
				const mapped = mapRequestViewToInboxHistoryItem(row);
				if (mapped !== undefined) history.push(mapped);
			}
			return {
				waiting: actionable.rows.map(mapRequestViewToInboxItem),
				unreadCount,
				history,
			};
		};

		const revWatch = await inboxRef.revision.watch(subCtx);
		bag.addWatch(revWatch);

		let currentSnap = await readInbox();
		emitter.emitSnap(currentSnap);

		const refresh = async (): Promise<void> => {
			if (bag.closed) return;
			try {
				const nextSnap = await readInbox();
				if (bag.closed) return;
				const ops = diffInboxSnapshot(currentSnap, nextSnap);
				currentSnap = nextSnap;
				if (ops.length > 0) emitter.emitOps(ops);
			} catch (error) {
				if (!isExpectedUnavailable(error) && !bag.closed) {
					emitter.emitError("internal", error instanceof Error ? error.message : String(error));
				}
			}
		};

		const triggerRefresh = (): void => {
			void refresh();
		};
		shared.inboxRefreshers.add(triggerRefresh);
		bag.add(() => shared.inboxRefreshers.delete(triggerRefresh));

		revWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			await refresh();
		});

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

async function readClosedInboxPage(
	inboxRef: Reference<typeof RequestInbox>,
	subCtx: Context,
): Promise<readonly RequestView[]> {
	if (typeof inboxRef.page !== "function") return [];
	try {
		const page = await inboxRef.page({ closed: true, limit: 50 }, subCtx);
		return page.rows;
	} catch (error) {
		if (isExpectedUnavailable(error)) return [];
		throw error;
	}
}

function mapRequestViewToInboxItem(row: RequestView): InboxItem {
	const title = typeof row.title === "string" && row.title !== "" ? row.title : row.description || row.type;
	const summaryCandidate = row.why !== "" && row.why !== title ? row.why : row.description;
	const anchor = requestAnchor(row);
	return {
		id: row.request,
		sessionId: row.conversation?.session ?? row.workspace,
		sessionTitle: row.place,
		kind: row.type,
		title,
		...(summaryCandidate !== "" && summaryCandidate !== title ? { summary: summaryCandidate } : {}),
		...(row.why !== "" ? { why: row.why } : {}),
		...(row.asker !== "" ? { asker: row.asker } : {}),
		...questionOf(row),
		expiresAt: row.expiresAt,
		canAnswer: row.canAnswer,
		...(anchor !== undefined ? { anchor } : {}),
		createdAt: row.raisedAt,
	};
}

/** A question's text and choices; nothing for any other request type, whose input is its own. */
function questionOf(row: RequestView): Pick<InboxItem, "question" | "choices"> {
	if (row.type !== Question.name) return {};
	const input = row.input as { readonly question?: unknown; readonly choices?: unknown } | null;
	if (typeof input !== "object" || input === null || typeof input.question !== "string") return {};
	const choices = Array.isArray(input.choices)
		? input.choices.filter((choice): choice is string => typeof choice === "string")
		: [];
	return { question: input.question, ...(choices.length > 0 ? { choices } : {}) };
}

/** A call a code mode script makes is named `<outer call>/c<n>`; the transcript has the outer call's entry only. */
const NESTED_CALL_RE = /(?:\/c\d+)+$/;

function requestAnchor(row: RequestView): InboxAnchor | undefined {
	const at = row.conversation;
	if (at === undefined) return undefined;
	const entryId =
		at.toolCall !== undefined
			? `tool_${at.toolCall.replace(NESTED_CALL_RE, "")}`
			: at.entry !== undefined
				? `entry_${at.entry}`
				: undefined;
	return { session: at.session, conversation: at.key, ...(entryId !== undefined ? { entryId } : {}) };
}

const HISTORY_TEXT_MAX_UTF16 = 1000;

/** Truncates a string exceeding `maxUnits` UTF-16 code units with `…` without splitting a surrogate pair. */
function truncateHistoryText(text: string, maxUnits = HISTORY_TEXT_MAX_UTF16): string {
	if (text.length <= maxUnits) return text;
	let cut = maxUnits - 1;
	if (cut > 0) {
		const prev = text.charCodeAt(cut - 1);
		const next = text.charCodeAt(cut);
		if (prev >= 0xd800 && prev <= 0xdbff && next >= 0xdc00 && next <= 0xdfff) {
			cut -= 1;
		}
	}
	return `${text.slice(0, cut)}…`;
}

/** Extracts a Question answer's `text` verbatim; returns `undefined` for non-question kinds or other shapes. */
function questionAnswerText(kind: string, value: unknown): string | undefined {
	if (kind !== Question.name) return undefined;
	if (typeof value !== "object" || value === null || Array.isArray(value)) return undefined;
	const record = value as Record<string, unknown>;
	const keys = Object.keys(record);
	if (keys.length !== 1 || keys[0] !== "text") return undefined;
	return typeof record.text === "string" ? record.text : undefined;
}

/** Extracts `by` and `answer` from a settled RequestView, matching upstream `settledOf` (`src/things/use-request.ts`). */
function historySettlementOf(row: RequestView): Pick<InboxHistoryItem, "by" | "answer"> {
	const outcome = row.outcome;
	if (outcome === null || outcome === undefined) return {};
	if (outcome.kind === "declined") {
		return typeof outcome.name === "string" && outcome.name !== "" ? { by: outcome.name } : {};
	}
	if (outcome.kind !== "resolved") return {};
	const rawAnswers = outcome.answers ?? row.answers ?? [];
	const answered = rawAnswers.filter((entry) => entry.answer !== null);
	if (answered.length === 1 && typeof answered[0]?.name === "string" && answered[0].name !== "") {
		const text = questionAnswerText(row.type, answered[0].answer);
		return {
			by: answered[0].name,
			...(text !== undefined ? { answer: truncateHistoryText(text) } : {}),
		};
	}
	const text = questionAnswerText(row.type, outcome.result);
	return text !== undefined ? { answer: truncateHistoryText(text) } : {};
}

function mapRequestViewToInboxHistoryItem(row: RequestView): InboxHistoryItem | undefined {
	if (row.outcome === null || row.outcome === undefined) return undefined;
	const outcome = row.outcome;
	const title = typeof row.title === "string" && row.title !== "" ? row.title : row.description || row.type;
	const anchor = requestAnchor(row);
	return {
		id: row.request,
		sessionId: row.conversation?.session ?? row.workspace,
		sessionTitle: row.place,
		kind: row.type,
		title,
		...(outcome.kind === "resolved"
			? { decision: "approved" as const }
			: outcome.kind === "declined"
				? { decision: "rejected" as const }
				: {}),
		outcome: outcome.kind,
		...(outcome.kind === "closed" ? { closedWhy: outcome.why } : {}),
		...(typeof row.why === "string" && row.why !== "" ? { why: truncateHistoryText(row.why) } : {}),
		...(typeof row.asker === "string" && row.asker !== "" ? { asker: row.asker } : {}),
		...historySettlementOf(row),
		...(anchor !== undefined ? { anchor } : {}),
		resolvedAt: outcome.at,
	};
}

// ---------------------------------------------------------------------------
// 4. `files.tree`
// ---------------------------------------------------------------------------

type ResolvedSessionLocation =
	| { readonly kind: "found"; readonly location: Location }
	| { readonly kind: "noFolder" }
	| { readonly kind: "unavailable"; readonly error?: string };

async function resolveSessionLocationDetail(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	session: SessionId,
): Promise<ResolvedSessionLocation> {
	let lastError: string | undefined;
	let hadAccessError = false;
	let thingsListRef: Reference<typeof ThingsList> | undefined;
	try {
		thingsListRef = await ctx.get(ThingsList, {
			workspace: session,
			kind: AgentKind.name,
			from: "here",
		});
		const listWatch = await thingsListRef.list.watch(subCtx);
		const row = listWatch.value.rows[0];
		void listWatch.stop();
		if (row !== undefined) {
			const agentId = idOf(AgentKind, row);
			if (agentId !== undefined) {
				const agentRef = await ctx.get(AgentKind.contract, { workspace: session, thing: agentId });
				try {
					if (agentRef.location.value !== null) {
						return { kind: "found", location: agentRef.location.value };
					}
					const convWatch = await agentRef.conversations.watch(subCtx);
					const convLoc = convWatch.value.rows.find((c) => c.location !== null)?.location ?? null;
					void convWatch.stop();
					if (convLoc !== null) return { kind: "found", location: convLoc };
				} finally {
					agentRef.release();
				}
			}
		}
	} catch (error) {
		hadAccessError = true;
		if (error instanceof Error && error.message !== "") lastError = error.message;
	} finally {
		thingsListRef?.release();
	}

	// Fallback: first usable machine's home folder in this session.
	let machinesRef: Reference<typeof Machines> | undefined;
	try {
		machinesRef = await ctx.get(Machines, { workspace: session });
		const mWatch = await machinesRef.machines.watch(subCtx);
		const usable =
			mWatch.value.rows.find((r) => r.access === "use") ?? mWatch.value.rows.find((r) => r.access === "read");
		void mWatch.stop();
		if (usable === undefined) {
			return hadAccessError
				? { kind: "unavailable", ...(lastError !== undefined ? { error: lastError } : {}) }
				: { kind: "noFolder" };
		}
		const filesRef = await ctx.get(Files, { workspace: session, machine: usable.machine });
		try {
			const homeWatch = await filesRef.home.watch(subCtx);
			const home = homeWatch.value;
			void homeWatch.stop();
			if (home.kind === "found") {
				return { kind: "found", location: { machine: usable.machine, folder: home.home } };
			}
			const details = home.details.trim() !== "" ? home.details : undefined;
			return { kind: "unavailable", ...(details !== undefined ? { error: details } : {}) };
		} finally {
			filesRef.release();
		}
	} catch (error) {
		const errText = error instanceof Error && error.message !== "" ? error.message : lastError;
		return { kind: "unavailable", ...(errText !== undefined ? { error: errText } : {}) };
	} finally {
		machinesRef?.release();
	}
}

async function resolveSessionLocation(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	session: SessionId,
): Promise<Location | null> {
	const res = await resolveSessionLocationDetail(ctx, subCtx, session);
	return res.kind === "found" ? res.location : null;
}

type FilesTreeStatusProjection = {
	readonly state?: "unavailable";
	readonly error?: string;
	readonly total?: number;
};

type FolderEntriesSnapshot = {
	readonly rows: readonly FolderEntry[];
	readonly moreAfter?: boolean;
};

function projectFolderReadStatus(status: FolderRead): FilesTreeStatusProjection {
	if (status.kind === "read") {
		return { total: status.count };
	}
	if (status.kind === "failed") {
		const errText = status.details.trim() !== "" ? status.details : undefined;
		return {
			state: "unavailable",
			...(errText !== undefined ? { error: errText } : {}),
		};
	}
	return {};
}

function capFileEntriesToFrameBudget(
	entries: readonly FileTreeEntry[],
	overheadBytes: number,
	maxEntries = FILES_LIST_ENTRIES_MAX,
	maxBytes = FILES_LIST_MAX_JSON_BYTES,
): { readonly entries: readonly FileTreeEntry[]; readonly budgetHit: boolean } {
	const limit = Math.min(entries.length, maxEntries);
	const kept: FileTreeEntry[] = [];
	let usedBytes = overheadBytes;
	let budgetHit = entries.length >= maxEntries;
	for (let i = 0; i < limit; i++) {
		const entry = entries[i]!;
		const pieceBytes = Buffer.byteLength(JSON.stringify(entry), "utf8") + (kept.length > 0 ? 1 : 0);
		if (usedBytes + pieceBytes > maxBytes) {
			budgetHit = true;
			break;
		}
		usedBytes += pieceBytes;
		kept.push(entry);
	}
	return { entries: kept, budgetHit };
}

function filesTreeEnvelopeBytes(
	subId: string,
	session: string,
	path: string,
	proj: FilesTreeStatusProjection,
	home?: string,
	access?: FilesAccessKind,
	reach?: readonly string[],
): number {
	const emptySnap: FilesTreeSnap = {
		session,
		path,
		...(proj.state !== undefined ? { state: proj.state } : {}),
		...(proj.error !== undefined ? { error: proj.error } : {}),
		...(proj.total !== undefined ? { total: proj.total } : {}),
		...(home !== undefined ? { home } : {}),
		...(access !== undefined ? { access } : {}),
		...(reach !== undefined ? { reach } : {}),
		entries: [],
	};
	return Buffer.byteLength(JSON.stringify({ kind: "snap", subId, topic: "files.tree", data: emptySnap }), "utf8");
}

function filesListEnvelopeBytes(path: string, total?: number): number {
	const emptyResult: CallResultMap["files.list"] = {
		path,
		...(total !== undefined ? { total } : {}),
		entries: [],
	};
	return Buffer.byteLength(
		JSON.stringify({ kind: "result", callId: "c_0000000000000000", data: emptyResult }),
		"utf8",
	);
}

function buildFilesTreeSnap(
	subId: string,
	session: string,
	path: string,
	rawEntries: readonly FileTreeEntry[],
	proj: FilesTreeStatusProjection,
	home?: string,
	access?: FilesAccessKind,
	reach?: readonly string[],
): FilesTreeSnap {
	const overhead = filesTreeEnvelopeBytes(subId, session, path, proj, home, access, reach);
	const { entries } = capFileEntriesToFrameBudget(rawEntries, overhead);
	return {
		session,
		path,
		...(proj.state !== undefined ? { state: proj.state } : {}),
		...(proj.error !== undefined ? { error: proj.error } : {}),
		...(proj.total !== undefined ? { total: proj.total } : {}),
		...(home !== undefined ? { home } : {}),
		...(access !== undefined ? { access } : {}),
		...(reach !== undefined ? { reach } : {}),
		entries,
	};
}

function sameOptionalStrings(a: readonly string[] | undefined, b: readonly string[] | undefined): boolean {
	if (a === undefined || b === undefined) return a === b;
	return a.length === b.length && a.every((v, i) => v === b[i]);
}

function sameFilesTreeSnap(a: FilesTreeSnap, b: FilesTreeSnap): boolean {
	return (
		a.path === b.path &&
		a.state === b.state &&
		a.error === b.error &&
		a.total === b.total &&
		a.home === b.home &&
		a.access === b.access &&
		sameOptionalStrings(a.reach, b.reach) &&
		sameFileEntries(a.entries, b.entries)
	);
}

type OpenedFolderListing = {
	readonly getStatus: () => FilesTreeStatusProjection;
	readonly getEntries: () => readonly FileTreeEntry[];
	readonly settleAndPage: (getOverheadBytes: (proj: FilesTreeStatusProjection) => number) => Promise<{
		readonly status: FilesTreeStatusProjection;
		readonly entries: readonly FileTreeEntry[];
	}>;
	readonly pageToLimit: (getOverheadBytes: (proj: FilesTreeStatusProjection) => number) => Promise<void>;
	readonly dispose: () => void;
};

/**
 * Shared directory reader used by both `files.tree` and `files.list`:
 * waits for initial read to settle (refreshing cached results on open), pages via `more` up to
 * `FILES_LIST_ENTRIES_MAX` and `FILES_LIST_MAX_JSON_BYTES`, projects entries, and releases all
 * Chord references and watches in `dispose()`.
 */
async function openFolderListing(
	ctx: Ctx<PiRoamPrincipal>,
	opCtx: Context,
	opts: {
		readonly session: SessionId;
		readonly machine: MachineId;
		readonly path: TypedPath;
		readonly hidden: boolean;
		readonly screen: string;
		readonly onUpdate?: () => void;
	},
): Promise<OpenedFolderListing> {
	const bag = new DisposerBag();
	try {
		const listingRef = await ctx.get(FolderListing, {
			workspace: opts.session,
			machine: opts.machine,
			path: opts.path,
			folders: false,
			hidden: opts.hidden,
			screen: opts.screen,
		});
		bag.addRef(listingRef);

		const entriesWatch = await listingRef.entries.watch(opCtx);
		bag.addWatch(entriesWatch);
		const statusWatch = await listingRef.status.watch(opCtx);
		bag.addWatch(statusWatch);

		let currentRows: readonly FolderEntry[] = entriesWatch.value.rows;
		let currentMoreAfter: boolean | undefined = (entriesWatch.value as FolderEntriesSnapshot).moreAfter;
		let currentEntries: readonly FileTreeEntry[] = currentRows.map(mapFolderEntry);
		let currentStatus: FilesTreeStatusProjection = projectFolderReadStatus(statusWatch.value);
		let initialSettled = statusWatch.value.kind !== "reading";
		let paging = false;

		let initialWaitResolve: (() => void) | undefined;
		const resolveInitialWait = (): void => {
			if (initialWaitResolve !== undefined) {
				const done = initialWaitResolve;
				initialWaitResolve = undefined;
				done();
			}
		};
		bag.add(resolveInitialWait);

		let entriesWaitResolve: (() => void) | undefined;
		const resolveEntriesWait = (): void => {
			if (entriesWaitResolve !== undefined) {
				const done = entriesWaitResolve;
				entriesWaitResolve = undefined;
				done();
			}
		};
		bag.add(resolveEntriesWait);

		const syncRowsFromWatch = (): void => {
			const val = entriesWatch.value as FolderEntriesSnapshot;
			currentRows = val.rows;
			currentMoreAfter = val.moreAfter;
			currentEntries = currentRows.map(mapFolderEntry);
		};

		statusWatch.start(async (call) => {
			if (bag.closed) return;
			if (call.kind === "failed") {
				const errText = call.error instanceof Error && call.error.message !== "" ? call.error.message : undefined;
				currentStatus = { state: "unavailable", ...(errText !== undefined ? { error: errText } : {}) };
				initialSettled = true;
				resolveInitialWait();
				opts.onUpdate?.();
				return;
			}
			if (call.value.kind === "reading") {
				// Keep previous `state`/`error`/`total` while a subsequent refresh is in flight.
				return;
			}
			currentStatus = projectFolderReadStatus(call.value);
			initialSettled = true;
			resolveInitialWait();
			opts.onUpdate?.();
		});

		if (statusWatch.closed !== undefined) {
			void statusWatch.closed.then(() => {
				if (bag.closed) return;
				if (!initialSettled) {
					currentStatus = { state: "unavailable" };
					initialSettled = true;
					resolveInitialWait();
				}
				resolveEntriesWait();
			});
		}

		entriesWatch.start(async (call) => {
			if (bag.closed) return;
			if (call.kind !== "value") {
				resolveEntriesWait();
				return;
			}
			const val = call.value as FolderEntriesSnapshot;
			currentRows = val.rows;
			currentMoreAfter = val.moreAfter;
			currentEntries = currentRows.map(mapFolderEntry);
			resolveEntriesWait();
			opts.onUpdate?.();
		});

		const pageToLimit = async (getOverheadBytes: (proj: FilesTreeStatusProjection) => number): Promise<void> => {
			if (paging || bag.closed || opCtx.abortSignal?.aborted) return;
			if (currentStatus.state !== undefined || typeof listingRef.more !== "function") return;
			paging = true;
			try {
				while (!bag.closed && !opCtx.abortSignal?.aborted && currentStatus.state === undefined) {
					syncRowsFromWatch();
					if (currentEntries.length >= FILES_LIST_ENTRIES_MAX) break;
					const { budgetHit } = capFileEntriesToFrameBudget(currentEntries, getOverheadBytes(currentStatus));
					if (budgetHit) break;
					const hasMore =
						currentMoreAfter === true ||
						(currentMoreAfter === undefined &&
							currentStatus.total !== undefined &&
							currentEntries.length < currentStatus.total);
					if (!hasMore) break;

					const prevLen = currentRows.length;
					let entriesChanged = false;
					const waitEntries = new Promise<void>((resolve) => {
						let done = false;
						const finish = (): void => {
							if (done) return;
							done = true;
							entriesWaitResolve = undefined;
							opCtx.abortSignal?.removeEventListener("abort", finish);
							resolve();
						};
						entriesWaitResolve = () => {
							entriesChanged = true;
							finish();
						};
						opCtx.abortSignal?.addEventListener("abort", finish, { once: true });
					});

					try {
						await listingRef.more({}, opCtx);
					} catch (error) {
						resolveEntriesWait();
						if (bag.closed || opCtx.abortSignal?.aborted) break;
						if (isExpectedUnavailable(error)) break;
						throw error;
					}

					if (bag.closed || opCtx.abortSignal?.aborted) {
						resolveEntriesWait();
						break;
					}
					syncRowsFromWatch();
					if (currentRows.length === prevLen && !entriesChanged && currentMoreAfter === true) {
						await waitEntries;
						syncRowsFromWatch();
					} else {
						resolveEntriesWait();
					}
					if (currentRows.length <= prevLen) break;
				}
			} finally {
				paging = false;
			}
		};

		const settleAndPage = async (
			getOverheadBytes: (proj: FilesTreeStatusProjection) => number,
		): Promise<{ readonly status: FilesTreeStatusProjection; readonly entries: readonly FileTreeEntry[] }> => {
			// Upstream caches `FolderListing` until `refresh` is called. When opening a listing that is
			// already `read` or `failed`, trigger one `refresh` so retries and re-entry see fresh entries.
			const readFolderStatus = (): FolderRead => statusWatch.value;
			if (readFolderStatus().kind !== "reading" && typeof listingRef.refresh === "function") {
				try {
					await listingRef.refresh({}, opCtx);
					syncRowsFromWatch();
					const postStatus = readFolderStatus();
					if (postStatus.kind === "reading") {
						initialSettled = false;
					} else {
						currentStatus = projectFolderReadStatus(postStatus);
						initialSettled = true;
					}
				} catch (error) {
					if (!isExpectedUnavailable(error) && !bag.closed) throw error;
					if (readFolderStatus().kind !== "failed") {
						const errText = error instanceof Error && error.message !== "" ? error.message : undefined;
						currentStatus = { state: "unavailable", ...(errText !== undefined ? { error: errText } : {}) };
					}
					initialSettled = true;
				}
			}

			// Never return an empty list while the initial read is still in flight.
			if (!initialSettled && !bag.closed && !opCtx.abortSignal?.aborted) {
				await new Promise<void>((resolve) => {
					let done = false;
					const finish = (): void => {
						if (done) return;
						done = true;
						initialWaitResolve = undefined;
						opCtx.abortSignal?.removeEventListener("abort", finish);
						resolve();
					};
					initialWaitResolve = finish;
					if (initialSettled || bag.closed || opCtx.abortSignal?.aborted) {
						finish();
						return;
					}
					opCtx.abortSignal?.addEventListener("abort", finish, { once: true });
				});
				syncRowsFromWatch();
				if (!initialSettled && statusWatch.value.kind !== "reading") {
					currentStatus = projectFolderReadStatus(statusWatch.value);
					initialSettled = true;
				}
			}

			if (!bag.closed && !opCtx.abortSignal?.aborted && currentStatus.state === undefined) {
				await pageToLimit(getOverheadBytes);
			}
			syncRowsFromWatch();
			return { status: currentStatus, entries: currentEntries };
		};

		return {
			getStatus: () => currentStatus,
			getEntries: () => currentEntries,
			settleAndPage,
			pageToLimit,
			dispose: () => bag.dispose(),
		};
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function projectHomeRead(home: HomeRead | undefined): string | undefined {
	return home !== undefined && home.kind === "found" ? home.home : undefined;
}

function projectFilesAccess(reach: FilesReach | undefined): {
	readonly access?: FilesAccessKind;
	readonly reach?: readonly string[];
} {
	if (reach === undefined) return {};
	if (reach.kind === "use") return { access: "use" };
	return { access: "read", reach: [...reach.folders] };
}

async function subscribeFilesTree(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	subId: string,
	params: TopicParamsMap["files.tree"],
	emitter: SubscriptionEmitter<"files.tree">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		const locRes = await resolveSessionLocationDetail(ctx, subCtx, session);
		if (locRes.kind !== "found") {
			const errText = locRes.kind === "unavailable" ? locRes.error : undefined;
			emitter.emitSnap({
				session,
				path: params.path ?? "",
				state: "unavailable",
				...(errText !== undefined ? { error: errText } : {}),
				entries: [],
			});
			return bag.dispose;
		}
		const location = locRes.location;
		const targetPath =
			params.path !== undefined && params.path !== ""
				? resolveFileTargetPath(location.folder, params.path)
				: location.folder;
		const hidden = params.hidden === true;

		let currentHome: string | undefined;
		let currentAccess: FilesAccessKind | undefined;
		let currentReach: readonly string[] | undefined;
		let initialEmitted = false;
		let lastEmittedSnap: FilesTreeSnap | undefined;
		let handle: OpenedFolderListing | undefined;

		const publishIfChanged = (): void => {
			if (!initialEmitted || bag.closed || handle === undefined) return;
			const nextSnap = buildFilesTreeSnap(
				subId,
				session,
				targetPath,
				handle.getEntries(),
				handle.getStatus(),
				currentHome,
				currentAccess,
				currentReach,
			);
			if (lastEmittedSnap !== undefined && sameFilesTreeSnap(lastEmittedSnap, nextSnap)) return;
			lastEmittedSnap = nextSnap;
			emitter.emitOps([
				{
					op: "replace_tree",
					path: nextSnap.path,
					...(nextSnap.state !== undefined ? { state: nextSnap.state } : {}),
					...(nextSnap.error !== undefined ? { error: nextSnap.error } : {}),
					...(nextSnap.total !== undefined ? { total: nextSnap.total } : {}),
					...(nextSnap.home !== undefined ? { home: nextSnap.home } : {}),
					...(nextSnap.access !== undefined ? { access: nextSnap.access } : {}),
					...(nextSnap.reach !== undefined ? { reach: nextSnap.reach } : {}),
					entries: nextSnap.entries,
				},
			]);
		};

		const getOverhead = (proj: FilesTreeStatusProjection): number =>
			filesTreeEnvelopeBytes(subId, session, targetPath, proj, currentHome, currentAccess, currentReach);

		try {
			handle = await openFolderListing(ctx, subCtx, {
				session,
				machine: location.machine,
				path: targetPath,
				hidden,
				screen: `odin:${subId}`,
				onUpdate: () => {
					if (!initialEmitted || bag.closed) return;
					if (handle !== undefined && handle.getStatus().state === undefined) {
						void handle
							.pageToLimit(getOverhead)
							.then(() => publishIfChanged())
							.catch(() => publishIfChanged());
					} else {
						publishIfChanged();
					}
				},
			});
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				const errText = error instanceof Error && error.message !== "" ? error.message : undefined;
				emitter.emitSnap({
					session,
					path: targetPath,
					state: "unavailable",
					...(errText !== undefined ? { error: errText } : {}),
					entries: [],
				});
				return bag.dispose;
			}
			throw error;
		}
		bag.add(() => handle?.dispose());

		const settled = await handle.settleAndPage(getOverhead);
		if (bag.closed || subCtx.abortSignal?.aborted) {
			bag.dispose();
			return bag.dispose;
		}

		const initialSnap = buildFilesTreeSnap(
			subId,
			session,
			targetPath,
			settled.entries,
			settled.status,
			currentHome,
			currentAccess,
			currentReach,
		);
		lastEmittedSnap = initialSnap;
		initialEmitted = true;
		emitter.emitSnap(initialSnap);

		// Read `home` and `access`/`reach` asynchronously after the initial snap so they never delay or fail the listing.
		queueMicrotask(() => {
			if (bag.closed || subCtx.abortSignal?.aborted) return;
			void (async () => {
				let filesRef: Reference<typeof Files> | undefined;
				try {
					filesRef = await ctx.get(Files, { workspace: session, machine: location.machine });
					if (bag.closed || subCtx.abortSignal?.aborted) {
						filesRef.release();
						return;
					}
					bag.addRef(filesRef);

					if (filesRef.home !== undefined && typeof filesRef.home.watch === "function") {
						try {
							const homeWatch = await filesRef.home.watch(subCtx);
							if (bag.closed || subCtx.abortSignal?.aborted) {
								void homeWatch.stop();
								return;
							}
							bag.addWatch(homeWatch);
							currentHome = projectHomeRead(homeWatch.value);
							homeWatch.start(async (call) => {
								if (bag.closed) return;
								currentHome = call.kind === "value" ? projectHomeRead(call.value) : undefined;
								publishIfChanged();
							});
						} catch {
							// `home` is optional; omit on failure.
						}
					}

					if (filesRef.access !== undefined && typeof filesRef.access.watch === "function") {
						try {
							const accessWatch = await filesRef.access.watch(subCtx);
							if (bag.closed || subCtx.abortSignal?.aborted) {
								void accessWatch.stop();
								return;
							}
							bag.addWatch(accessWatch);
							const projected = projectFilesAccess(accessWatch.value);
							currentAccess = projected.access;
							currentReach = projected.reach;
							accessWatch.start(async (call) => {
								if (bag.closed) return;
								const next = call.kind === "value" ? projectFilesAccess(call.value) : {};
								currentAccess = next.access;
								currentReach = next.reach;
								publishIfChanged();
							});
						} catch {
							// `access`/`reach` is optional; omit on failure.
						}
					}

					publishIfChanged();
				} catch {
					// Optional metadata failure leaves listing intact.
				}
			})();
		});

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function mapFolderEntry(entry: FolderEntry): FileTreeEntry {
	const kind: "file" | "dir" =
		entry.kind === "directory" || (entry.kind !== "symlink" && entry.bucket === 0) ? "dir" : "file";
	return {
		name: entry.name,
		path: entry.path,
		kind,
		...(kind === "file" ? { size: entry.size } : {}),
		...(entry.kind === "symlink" ? { link: true as const } : {}),
	};
}

function sameFileEntries(a: readonly FileTreeEntry[], b: readonly FileTreeEntry[]): boolean {
	return (
		a.length === b.length &&
		a.every(
			(item, idx) =>
				item.name === b[idx]!.name &&
				item.path === b[idx]!.path &&
				item.kind === b[idx]!.kind &&
				item.size === b[idx]!.size &&
				item.link === b[idx]!.link,
		)
	);
}

// ---------------------------------------------------------------------------
// 5. `git.status`
// ---------------------------------------------------------------------------

export type GitStatusSelection = {
	readonly scope: GitScope;
	readonly commit?: string;
	readonly range?: VcsRange;
};

/**
 * Pure range selector for `git.status` (`docs/protocol.md` §2.8):
 * - `commit` (if present in `revisions` as a commit) takes precedence over `scope` and sets `scope: "branch"`.
 * - A stale `commit` missing from `revisions` (e.g. after rebase) is ignored and falls back to `"branch"`.
 * - `scope: "auto"` resolves to `"uncommitted"` when a `working` revision exists, else `"branch"`.
 * - Missing `scope` defaults to `"branch"`.
 */
export function selectGitStatusRange(
	revisions: readonly Revision[],
	scopeParam: GitStatusScopeParam | undefined,
	commitParam?: string,
): GitStatusSelection {
	const newest = revisions[0];
	const oldest = revisions.at(-1);
	const branchRange: VcsRange | undefined =
		newest !== undefined && oldest !== undefined ? { from: oldest.revision, to: newest.revision } : undefined;

	if (commitParam !== undefined && commitParam !== "") {
		const matched = revisions.find((rev) => rev.kind === "commit" && rev.revision === commitParam);
		if (matched !== undefined) {
			return {
				scope: "branch",
				commit: matched.revision,
				range: { from: matched.revision, to: matched.revision },
			};
		}
		return {
			scope: "branch",
			...(branchRange !== undefined ? { range: branchRange } : {}),
		};
	}

	const working = revisions.find((rev) => rev.kind === "working");
	if (scopeParam === "uncommitted") {
		return {
			scope: "uncommitted",
			...(working !== undefined ? { range: { from: working.revision, to: working.revision } } : {}),
		};
	}
	if (scopeParam === "auto") {
		if (working !== undefined) {
			return {
				scope: "uncommitted",
				range: { from: working.revision, to: working.revision },
			};
		}
		return {
			scope: "branch",
			...(branchRange !== undefined ? { range: branchRange } : {}),
		};
	}
	return {
		scope: "branch",
		...(branchRange !== undefined ? { range: branchRange } : {}),
	};
}

function selectVcsRange(
	revisions: readonly Revision[],
	scope: GitScope | undefined,
	commit?: string,
): VcsRange | undefined {
	if (commit !== undefined && commit !== "") {
		const matched = revisions.find((rev) => rev.revision === commit || (rev.short !== "" && rev.short === commit));
		const revId = matched?.revision ?? commit;
		return { from: revId, to: revId };
	}
	if (scope === "uncommitted") {
		const working = revisions.find((rev) => rev.kind === "working");
		if (working === undefined) return undefined;
		return { from: working.revision, to: working.revision };
	}
	const newest = revisions[0];
	const oldest = revisions.at(-1);
	if (newest === undefined || oldest === undefined) return undefined;
	return { from: oldest.revision, to: newest.revision };
}

function capGitStatusSnap(subId: string, snap: GitStatusSnap, maxBytes = GIT_STATUS_MAX_JSON_BYTES): GitStatusSnap {
	const measure = (candidate: GitStatusSnap): number =>
		Buffer.byteLength(JSON.stringify({ kind: "snap", subId, topic: "git.status", data: candidate }), "utf8");
	if (measure(snap) <= maxBytes) return snap;

	let lo = 0;
	let hi = snap.changedFiles.length;
	while (lo < hi) {
		const mid = (lo + hi + 1) >> 1;
		const candidate: GitStatusSnap = {
			...snap,
			changedFiles: snap.changedFiles.slice(0, mid),
			cut: true,
		};
		if (measure(candidate) <= maxBytes) {
			lo = mid;
		} else {
			hi = mid - 1;
		}
	}
	let result: GitStatusSnap = {
		...snap,
		changedFiles: snap.changedFiles.slice(0, lo),
		cut: true,
	};
	if (measure(result) > maxBytes && result.folders !== undefined && result.folders.length > 0) {
		let flo = 0;
		let fhi = result.folders.length;
		while (flo < fhi) {
			const mid = (flo + fhi + 1) >> 1;
			const candidate: GitStatusSnap = {
				...result,
				folders: result.folders.slice(0, mid),
				cut: true,
			};
			if (measure(candidate) <= maxBytes) {
				flo = mid;
			} else {
				fhi = mid - 1;
			}
		}
		const trimmedFolders = result.folders.slice(0, flo);
		const { folders: _oldFolders, ...rest } = result;
		result = trimmedFolders.length > 0 ? { ...rest, folders: trimmedFolders, cut: true } : { ...rest, cut: true };
	}
	return result;
}

function truncateGitPatchToFrameBudget(
	text: string,
	upstreamCut: boolean,
	maxBytes = GIT_PATCH_MAX_JSON_BYTES,
): { readonly text: string; readonly cut: boolean } {
	const envelopeOverhead = 256;
	const budget = Math.max(0, maxBytes - envelopeOverhead);
	if (Buffer.byteLength(JSON.stringify(text), "utf8") <= budget) {
		return { text, cut: upstreamCut };
	}
	// Trim at a line boundary so every emitted line is complete.
	const lineEnds: number[] = [];
	for (let i = 0; i < text.length; i++) {
		if (text.charCodeAt(i) === 10) lineEnds.push(i + 1);
	}
	if (lineEnds.length > 0) {
		let lo = 0;
		let hi = lineEnds.length;
		while (lo < hi) {
			const mid = (lo + hi + 1) >> 1;
			const candidate = text.slice(0, lineEnds[mid - 1]!);
			if (Buffer.byteLength(JSON.stringify(candidate), "utf8") <= budget) {
				lo = mid;
			} else {
				hi = mid - 1;
			}
		}
		if (lo > 0) {
			return { text: text.slice(0, lineEnds[lo - 1]!), cut: true };
		}
	}
	// Fallback when even the first line alone exceeds budget: binary search character prefix.
	let lo = 0;
	let hi = text.length;
	while (lo < hi) {
		const mid = (lo + hi + 1) >> 1;
		let cutAt = mid;
		if (cutAt > 0 && cutAt < text.length) {
			const code = text.charCodeAt(cutAt - 1);
			if (code >= 0xd800 && code <= 0xdbff) cutAt--;
		}
		if (Buffer.byteLength(JSON.stringify(text.slice(0, cutAt)), "utf8") <= budget) {
			lo = mid;
		} else {
			hi = mid - 1;
		}
	}
	let finalCut = lo;
	if (finalCut > 0 && finalCut < text.length) {
		const code = text.charCodeAt(finalCut - 1);
		if (code >= 0xd800 && code <= 0xdbff) finalCut--;
	}
	return { text: text.slice(0, finalCut), cut: true };
}

async function subscribeGitStatus(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	subId: string,
	params: TopicParamsMap["git.status"],
	emitter: SubscriptionEmitter<"git.status">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		const makeUnavailableSnap = (
			rev: number,
			opts?: {
				readonly reason?: "noFolder";
				readonly error?: string;
			},
		): GitStatusSnap => ({
			session,
			rev,
			state: "unavailable",
			...(opts?.reason !== undefined ? { reason: opts.reason } : {}),
			...(opts?.error !== undefined && opts.error !== "" ? { error: opts.error } : {}),
			changedFiles: [],
		});
		const makeNoRepoSnap = (rev: number): GitStatusSnap => ({
			session,
			rev,
			state: "noRepository",
			changedFiles: [],
		});

		let vcsRef: Reference<typeof Vcs>;
		try {
			vcsRef = await ctx.get(Vcs, { session });
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				const errText = error instanceof Error && error.message !== "" ? error.message : undefined;
				emitter.emitSnap(makeUnavailableSnap(1, errText !== undefined ? { error: errText } : undefined));
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(vcsRef);

		const readGitStatus = async (rev: number): Promise<GitStatusSnap> => {
			const locRes = await resolveSessionLocationDetail(ctx, subCtx, session);
			if (locRes.kind === "noFolder") return makeUnavailableSnap(rev, { reason: "noFolder" });
			if (locRes.kind === "unavailable") {
				return makeUnavailableSnap(rev, locRes.error !== undefined ? { error: locRes.error } : undefined);
			}
			const location = locRes.location;
			try {
				const stackRead = await vcsRef.stack({ at: location }, subCtx);
				if (stackRead.kind === "none") return makeNoRepoSnap(rev);
				const { stack } = stackRead;
				const branch = stack.branch !== "" ? stack.branch : undefined;
				const baseBranch = stack.base !== null ? stack.base.name : undefined;
				const commits: GitStatusCommit[] = stack.revisions
					.filter((r) => r.kind === "commit")
					.map((r) => ({
						id: r.revision,
						short: r.short,
						title: r.title,
						...(r.author !== "" ? { author: r.author } : {}),
						...(r.at > 0 ? { at: r.at } : {}),
					}));
				const selection = selectGitStatusRange(stack.revisions, params.scope, params.commit);
				const baseFields = {
					session,
					rev,
					scope: selection.scope,
					...(selection.commit !== undefined ? { commit: selection.commit } : {}),
					machine: location.machine,
					root: stack.root,
					...(selection.range !== undefined ? { range: selection.range } : {}),
					...(branch !== undefined ? { branch } : {}),
					...(baseBranch !== undefined ? { baseBranch } : {}),
					commits,
					...(stack.cut === true ? { commitsCut: true as const } : {}),
				};
				if (selection.range === undefined) {
					return capGitStatusSnap(subId, { ...baseFields, changedFiles: [] });
				}
				const changed = await vcsRef.files({ at: location, range: selection.range }, subCtx);
				const changedFiles: GitChangedFile[] = changed.files.map((file) => ({
					path: file.path,
					...(file.previous !== undefined && file.previous !== "" ? { previous: file.previous } : {}),
					status: file.status,
					additions: file.additions,
					deletions: file.deletions,
					...(file.binary === true ? { binary: true } : {}),
				}));
				const folders: GitChangedFolder[] = changed.folders.map((folder) => ({
					path: folder.path,
					files: folder.files,
				}));
				return capGitStatusSnap(subId, {
					...baseFields,
					changedFiles,
					...(folders.length > 0 ? { folders } : {}),
					...(changed.cut === true ? { cut: true } : {}),
				});
			} catch (error) {
				if (isExpectedUnavailable(error)) {
					const errText = error instanceof Error && error.message !== "" ? error.message : undefined;
					return makeUnavailableSnap(rev, errText !== undefined ? { error: errText } : undefined);
				}
				throw error;
			}
		};

		// Refresh git status whenever the session's workspace activity advances (a turn or tool round settles).
		// Start watching activity BEFORE the initial read so a turn ending mid-read is never missed (B6);
		// multiple activities during an in-flight read coalesce into one follow-up reread after it completes.
		// Every completed reread pushes `replace_git` with `rev + 1` even if file counts look unchanged.
		let rev = 1;
		let initialEmitted = false;
		let rereading = false;
		let dirty = false;
		const triggerReread = async (): Promise<void> => {
			if (bag.closed || subCtx.abortSignal?.aborted) return;
			if (!initialEmitted) {
				dirty = true;
				return;
			}
			if (rereading) {
				dirty = true;
				return;
			}
			rereading = true;
			try {
				for (;;) {
					dirty = false;
					if (bag.closed || subCtx.abortSignal?.aborted) return;
					try {
						const nextRev = rev + 1;
						const nextSnap = await readGitStatus(nextRev);
						if (bag.closed || subCtx.abortSignal?.aborted) return;
						rev = nextRev;
						const { session: _session, ...rest } = nextSnap;
						emitter.emitOps([{ op: "replace_git", ...rest }]);
					} catch {
						// Transient machine/git error leaves the last known status intact.
					}
					if (!dirty || bag.closed || subCtx.abortSignal?.aborted) break;
				}
			} finally {
				rereading = false;
			}
		};

		try {
			const wsRef = await ctx.get(Workspace, { workspace: session });
			bag.addRef(wsRef);
			const present = withTicks(wsRef, "present");
			if (present !== undefined) {
				const actWatch = await present.activity.watch(subCtx);
				bag.addWatch(actWatch);
				actWatch.start(async (call) => {
					if (bag.closed || call.kind !== "value") return;
					await triggerReread();
				});
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		const initialSnap = await readGitStatus(rev);
		if (bag.closed || subCtx.abortSignal?.aborted) {
			bag.dispose();
			return bag.dispose;
		}
		initialEmitted = true;
		emitter.emitSnap(initialSnap);
		if (dirty) {
			void triggerReread();
		}

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

// ---------------------------------------------------------------------------
// 5b. `git.diff`
// ---------------------------------------------------------------------------

async function subscribeGitDiff(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	params: TopicParamsMap["git.diff"],
	emitter: SubscriptionEmitter<"git.diff">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		const makeUnavailableSnap = (opts?: { readonly reason?: "noFolder"; readonly error?: string }): GitDiffSnap => ({
			session,
			state: "unavailable",
			...(opts?.reason !== undefined ? { reason: opts.reason } : {}),
			...(opts?.error !== undefined && opts.error !== "" ? { error: opts.error } : {}),
			...(params.path !== undefined ? { path: params.path } : {}),
			commits: [],
			hunks: [],
		});
		const noRepoSnap: GitDiffSnap = {
			session,
			state: "noRepository",
			...(params.path !== undefined ? { path: params.path } : {}),
			commits: [],
			hunks: [],
		};

		let vcsRef: Reference<typeof Vcs>;
		try {
			vcsRef = await ctx.get(Vcs, { session });
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				const errText = error instanceof Error && error.message !== "" ? error.message : undefined;
				emitter.emitSnap(makeUnavailableSnap(errText !== undefined ? { error: errText } : undefined));
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(vcsRef);

		const readGitDiff = async (): Promise<GitDiffSnap> => {
			const locRes = await resolveSessionLocationDetail(ctx, subCtx, session);
			if (locRes.kind === "noFolder") return makeUnavailableSnap({ reason: "noFolder" });
			if (locRes.kind === "unavailable") {
				return makeUnavailableSnap(locRes.error !== undefined ? { error: locRes.error } : undefined);
			}
			const location = locRes.location;
			try {
				const stackRead = await vcsRef.stack({ at: location }, subCtx);
				if (stackRead.kind === "none") return noRepoSnap;
				const { stack } = stackRead;
				const branch = stack.branch !== "" ? stack.branch : undefined;
				const baseBranch = stack.base !== null ? stack.base.name : undefined;
				const commits: GitCommitSummary[] = stack.revisions.map((rev) => ({
					hash: rev.short !== "" ? rev.short : rev.revision,
					title: rev.kind === "working" && rev.title === "" ? "Working tree" : rev.title,
					...(rev.author !== "" ? { author: rev.author } : {}),
					...(rev.at > 0 ? { at: rev.at } : {}),
				}));

				const range = selectVcsRange(stack.revisions, params.scope, params.commit);

				let targetPath = params.path;
				if (range !== undefined && (targetPath === undefined || targetPath === "")) {
					const changed = await vcsRef.files({ at: location, range }, subCtx);
					const preferred = changed.files.find((file) => !file.binary) ?? changed.files[0];
					targetPath = preferred?.path;
				}

				if (range === undefined || targetPath === undefined || targetPath === "") {
					return {
						session,
						...(targetPath !== undefined && targetPath !== "" ? { path: targetPath } : {}),
						...(branch !== undefined ? { branch } : {}),
						...(baseBranch !== undefined ? { baseBranch } : {}),
						commits,
						hunks: [],
					};
				}

				const patch = await vcsRef.patch({ at: location, range, path: targetPath }, subCtx);
				const patchOverBytes = Buffer.byteLength(patch.text, "utf8") > GIT_DIFF_MAX_PATCH_BYTES;
				const boundedPatch = patchOverBytes ? truncateUtf8(patch.text, GIT_DIFF_MAX_PATCH_BYTES) : patch.text;
				const parsed = parseUnifiedDiffHunksWithStatus(boundedPatch);
				const truncated = patch.cut === true || patchOverBytes || parsed.truncated;

				return {
					session,
					path: targetPath,
					...(branch !== undefined ? { branch } : {}),
					...(baseBranch !== undefined ? { baseBranch } : {}),
					commits,
					hunks: parsed.hunks,
					...(truncated ? { truncated: true } : {}),
				};
			} catch (error) {
				if (isExpectedUnavailable(error)) {
					const errText = error instanceof Error && error.message !== "" ? error.message : undefined;
					return makeUnavailableSnap(errText !== undefined ? { error: errText } : undefined);
				}
				throw error;
			}
		};

		let currentSnap = await readGitDiff();
		emitter.emitSnap(currentSnap);

		try {
			const wsRef = await ctx.get(Workspace, { workspace: session });
			bag.addRef(wsRef);
			const present = withTicks(wsRef, "present");
			if (present !== undefined) {
				const actWatch = await present.activity.watch(subCtx);
				bag.addWatch(actWatch);
				actWatch.start(async (call) => {
					if (bag.closed || call.kind !== "value") return;
					try {
						const nextSnap = await readGitDiff();
						if (bag.closed || sameGitDiffSnap(currentSnap, nextSnap)) return;
						currentSnap = nextSnap;
						emitter.emitOps([
							{
								op: "replace_diff",
								...(nextSnap.state !== undefined ? { state: nextSnap.state } : {}),
								...(nextSnap.reason !== undefined ? { reason: nextSnap.reason } : {}),
								...(nextSnap.error !== undefined ? { error: nextSnap.error } : {}),
								...(nextSnap.path !== undefined ? { path: nextSnap.path } : {}),
								...(nextSnap.branch !== undefined ? { branch: nextSnap.branch } : {}),
								...(nextSnap.baseBranch !== undefined ? { baseBranch: nextSnap.baseBranch } : {}),
								commits: nextSnap.commits,
								hunks: nextSnap.hunks,
								...(nextSnap.truncated === true ? { truncated: true } : {}),
							},
						]);
					} catch {
						// Transient machine/git error leaves the last known diff intact.
					}
				});
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function sameGitDiffSnap(a: GitDiffSnap, b: GitDiffSnap): boolean {
	if (
		a.state !== b.state ||
		a.reason !== b.reason ||
		a.error !== b.error ||
		a.path !== b.path ||
		a.branch !== b.branch ||
		a.baseBranch !== b.baseBranch ||
		(a.truncated ?? false) !== (b.truncated ?? false)
	) {
		return false;
	}
	if (a.commits.length !== b.commits.length || a.hunks.length !== b.hunks.length) return false;
	for (let i = 0; i < a.commits.length; i++) {
		const ca = a.commits[i]!;
		const cb = b.commits[i]!;
		if (ca.hash !== cb.hash || ca.title !== cb.title || ca.author !== cb.author || ca.at !== cb.at) return false;
	}
	for (let i = 0; i < a.hunks.length; i++) {
		const ha = a.hunks[i]!;
		const hb = b.hunks[i]!;
		if (ha.header !== hb.header || ha.lines.length !== hb.lines.length) return false;
		for (let j = 0; j < ha.lines.length; j++) {
			const la = ha.lines[j]!;
			const lb = hb.lines[j]!;
			if (la.kind !== lb.kind || la.oldLine !== lb.oldLine || la.newLine !== lb.newLine || la.text !== lb.text) {
				return false;
			}
		}
	}
	return true;
}

// ---------------------------------------------------------------------------
// 5c. `session.info`
// ---------------------------------------------------------------------------

export type SessionInfoInputs = {
	readonly session: string;
	readonly model?: ModelChoice | null;
	readonly location?: Location | null;
	readonly branch?: string;
	readonly tokensLimit?: number;
	readonly billing?: BillingKind;
	readonly conversations?: readonly ConversationInfo[];
	readonly subagents?: readonly SubagentRow[];
	readonly mainConversation?: string;
	readonly view?: ConversationView | null;
	readonly fallbackPrompt?: string;
};

/**
 * Pure builder converting upstream `AgentKind`, `AgentConversation` (`ConversationView` + `pi.usage` + `pi.live`),
 * and optional VCS branch / model context window into `docs/protocol.md` §2.4's `SessionInfoSnap`.
 */
export function buildSessionInfoSnapshot(inputs: SessionInfoInputs): SessionInfoSnap {
	const view = inputs.view ?? undefined;
	const docs = view?.docs;
	const live = docs?.["pi.live"] as LiveState | undefined;
	const agentDoc = docs?.["pi.agent"] as
		| {
				readonly model?: { readonly provider?: string; readonly modelId?: string } | null;
				readonly thinkingLevel?: string;
				readonly cwd?: string | null;
				readonly instructions?: string | null;
		  }
		| undefined;
	const usageDoc = docs?.["pi.usage"] as UsageState | undefined;

	const mainConvKey = inputs.mainConversation ?? ROOT_MAIN;
	const mainConv = inputs.conversations?.find((c) => c.conversation === mainConvKey);
	const effectiveModel = mainConv?.model ?? inputs.model ?? null;
	const effectiveLocation = mainConv?.location ?? inputs.location ?? null;

	const modelStr =
		effectiveModel !== null
			? effectiveModel.model
			: agentDoc?.model?.modelId !== undefined && agentDoc.model.modelId !== ""
				? agentDoc.model.modelId
				: undefined;
	const thinkingStr =
		effectiveModel !== null
			? effectiveModel.thinking
			: typeof agentDoc?.thinkingLevel === "string" && agentDoc.thinkingLevel !== ""
				? agentDoc.thinkingLevel
				: undefined;
	const workingDir =
		effectiveLocation !== null
			? effectiveLocation.folder
			: typeof agentDoc?.cwd === "string" && agentDoc.cwd !== ""
				? agentDoc.cwd
				: undefined;

	const { tokensUsed, costUsd } = summarizeUsage(usageDoc, view);
	const contextTokens = view !== undefined ? contextTokensOf(view) : undefined;

	const overview: SessionInfoOverview = {
		...(modelStr !== undefined ? { model: modelStr } : {}),
		...(thinkingStr !== undefined ? { thinking: thinkingStr } : {}),
		...(tokensUsed !== undefined ? { tokensUsed } : {}),
		...(inputs.tokensLimit !== undefined ? { tokensLimit: inputs.tokensLimit } : {}),
		...(contextTokens !== undefined ? { contextTokens } : {}),
		...(inputs.billing !== undefined ? { billing: inputs.billing } : {}),
		...(costUsd !== undefined ? { costUsd } : {}),
		...(workingDir !== undefined ? { workingDir } : {}),
		...(inputs.branch !== undefined && inputs.branch !== "" ? { branch: inputs.branch } : {}),
	};

	const trace = extractSessionTrace(view);
	const promptFromView = extractEffectiveSystemPrompt(view);
	const rawPrompt =
		promptFromView ??
		(typeof agentDoc?.instructions === "string" && agentDoc.instructions.trim() !== ""
			? agentDoc.instructions
			: inputs.fallbackPrompt);
	const prompt =
		rawPrompt !== undefined && rawPrompt !== ""
			? rawPrompt.length <= SESSION_PROMPT_MAX_CHARS
				? rawPrompt
				: `${rawPrompt.slice(0, SESSION_PROMPT_MAX_CHARS - 1)}…`
			: undefined;

	const tasks = buildSessionTasks(live, inputs.subagents, inputs.conversations, mainConvKey);

	return {
		session: inputs.session,
		overview,
		trace,
		...(prompt !== undefined ? { prompt } : {}),
		tasks,
	};
}

function summarizeUsage(
	usageDoc: UsageState | undefined,
	view: ConversationView | undefined,
): { readonly tokensUsed?: number; readonly costUsd?: number } {
	let totalTokens = 0;
	let totalCost = 0;
	let hasTokens = false;
	let hasCost = false;

	if (usageDoc !== undefined && typeof usageDoc === "object") {
		for (const bucket of [usageDoc.models, usageDoc.tools]) {
			if (bucket === undefined || typeof bucket !== "object") continue;
			for (const entry of Object.values(bucket)) {
				if (entry === undefined || typeof entry !== "object") continue;
				const rec = entry as {
					readonly totalTokens?: number;
					readonly input?: number;
					readonly output?: number;
					readonly cacheRead?: number;
					readonly cacheWrite?: number;
					readonly cost?: { readonly total?: number };
				};
				const tokens =
					typeof rec.totalTokens === "number"
						? rec.totalTokens
						: (rec.input ?? 0) + (rec.output ?? 0) + (rec.cacheRead ?? 0) + (rec.cacheWrite ?? 0);
				if (Number.isFinite(tokens) && tokens > 0) {
					totalTokens += tokens;
					hasTokens = true;
				}
				const cost = rec.cost?.total;
				if (typeof cost === "number" && Number.isFinite(cost)) {
					totalCost += cost;
					hasCost = true;
				}
			}
		}
	}

	if (!hasTokens && view !== undefined) {
		for (const record of view.entries) {
			if (record.kind !== "pi.assistant") continue;
			const msg = record.model?.[0] as
				| {
						readonly usage?: {
							readonly totalTokens?: number;
							readonly input?: number;
							readonly output?: number;
							readonly cacheRead?: number;
							readonly cacheWrite?: number;
							readonly cost?: { readonly total?: number };
						};
				  }
				| undefined;
			const u = msg?.usage;
			if (u === undefined) continue;
			const tokens =
				typeof u.totalTokens === "number"
					? u.totalTokens
					: (u.input ?? 0) + (u.output ?? 0) + (u.cacheRead ?? 0) + (u.cacheWrite ?? 0);
			if (Number.isFinite(tokens) && tokens > 0) {
				totalTokens += tokens;
				hasTokens = true;
			}
			if (typeof u.cost?.total === "number" && Number.isFinite(u.cost.total)) {
				totalCost += u.cost.total;
				hasCost = true;
			}
		}
	}

	return {
		...(hasTokens ? { tokensUsed: Math.round(totalTokens) } : {}),
		...(hasCost ? { costUsd: Math.round(totalCost * 1_000_000) / 1_000_000 } : {}),
	};
}

function extractSessionTrace(view: ConversationView | undefined): SessionTraceStep[] {
	if (view === undefined) return [];
	const steps: SessionTraceStep[] = [];
	const slice = view.entries.slice(-SESSION_TRACE_MAX);
	for (const record of slice) {
		switch (record.kind) {
			case INPUT_ENTRY:
			case "pi.user":
			case ChatEntry.kind:
				steps.push({ id: `entry_${record.id}`, step: "user", ms: 0, status: "ok" });
				break;
			case "pi.assistant": {
				const msg = record.model?.[0] as
					| {
							readonly model?: string;
							readonly durationMs?: number | null;
							readonly stopReason?: string;
					  }
					| undefined;
				const label = typeof msg?.model === "string" && msg.model !== "" ? `assistant:${msg.model}` : "assistant";
				const ms =
					typeof msg?.durationMs === "number" && Number.isFinite(msg.durationMs) ? Math.round(msg.durationMs) : 0;
				const status = msg?.stopReason === "error" ? "error" : msg?.stopReason || "ok";
				steps.push({ id: `entry_${record.id}`, step: label, ms, status });
				break;
			}
			case "pi.tool-result": {
				const msg = record.model?.[0] as
					| {
							readonly toolName?: string;
							readonly durationMs?: number | null;
							readonly isError?: boolean;
					  }
					| undefined;
				const label = typeof msg?.toolName === "string" && msg.toolName !== "" ? `tool:${msg.toolName}` : "tool";
				const ms =
					typeof msg?.durationMs === "number" && Number.isFinite(msg.durationMs) ? Math.round(msg.durationMs) : 0;
				steps.push({ id: `entry_${record.id}`, step: label, ms, status: msg?.isError === true ? "error" : "ok" });
				break;
			}
			case "pi.compaction":
				steps.push({ id: `entry_${record.id}`, step: "compaction", ms: 0, status: "ok" });
				break;
			default:
				break;
		}
	}
	return steps;
}

function extractEffectiveSystemPrompt(view: ConversationView | undefined): string | undefined {
	if (view === undefined) return undefined;
	const baseParts: string[] = [];
	const sections = new Map<string, string>();
	for (const record of view.entries) {
		for (const rawMsg of record.model ?? []) {
			const msg = rawMsg as
				| {
						readonly role?: string;
						readonly content?: unknown;
						readonly sections?: Readonly<Record<string, string | null>>;
				  }
				| undefined;
			if (msg?.role !== "system") continue;
			const text = extractContentText(msg.content);
			if (text !== "") baseParts.push(text);
			if (msg.sections !== undefined && typeof msg.sections === "object") {
				for (const [key, val] of Object.entries(msg.sections)) {
					if (val === null) sections.delete(key);
					else if (typeof val === "string") sections.set(key, val);
				}
			}
		}
	}
	const combined: string[] = [...baseParts];
	for (const [key, val] of sections.entries()) {
		if (val !== "") combined.push(`[${key}]\n${val}`);
	}
	return combined.length > 0 ? combined.join("\n\n") : undefined;
}

function buildSessionTasks(
	live: LiveState | undefined,
	subagents: readonly SubagentRow[] | undefined,
	conversations: readonly ConversationInfo[] | undefined,
	mainConvKey: string,
): SessionTaskItem[] {
	const tasks: SessionTaskItem[] = [];
	const seen = new Set<string>();

	if (live?.run !== undefined) {
		const id = `run_${live.run.taskId ?? "active"}`;
		seen.add(id);
		tasks.push({
			id,
			title: live.generation !== undefined ? "Generating response" : "Active run",
			status: "running",
		});
	}

	for (const slot of live?.tools ?? []) {
		const id = `tool_${slot.callId}`;
		if (seen.has(id)) continue;
		seen.add(id);
		const slotRec = slot as { readonly callId: string; readonly name?: string; readonly status?: string };
		tasks.push({
			id,
			title: slotRec.name !== undefined && slotRec.name !== "" ? slotRec.name : slot.callId,
			status: slotRec.status ?? "running",
		});
	}

	const subList =
		subagents !== undefined && subagents.length > 0
			? subagents
			: (conversations ?? []).filter((c) => c.conversation !== mainConvKey);
	for (const sub of subList) {
		const id = `subagent_${sub.conversation}`;
		if (seen.has(id)) continue;
		seen.add(id);
		tasks.push({
			id,
			title: sub.name !== "" ? sub.name : `Subagent ${sub.conversation}`,
			status: sub.run.kind,
		});
	}

	return tasks;
}

async function subscribeSessionInfo(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	params: TopicParamsMap["session.info"],
	deps: ChordServerDeps,
	emitter: SubscriptionEmitter<"session.info">,
): Promise<() => void> {
	const bag = new DisposerBag();
	const bagAbort = new AbortController();
	bag.add(() => bagAbort.abort());
	const liveCtx = withAbortSignal(bagAbort.signal, subCtx);
	try {
		const session = asSessionId(params.session);
		const mainConversation = await resolveMainConversation(ctx, subCtx, session);

		let model: ModelChoice | null | undefined;
		let location: Location | null | undefined;
		let conversations: readonly ConversationInfo[] | undefined;
		let subagents: readonly SubagentRow[] | undefined;
		let view: ConversationView | null | undefined;
		let branch: string | undefined;
		let tokensLimit: number | undefined;
		let billing: BillingKind | undefined;
		let modelFactsKey: { readonly provider: ProviderId; readonly model: ModelId } | undefined;
		let modelFactsInFlight: Promise<void> | undefined;
		let modelFactsSeq = 0;
		let fallbackPrompt: string | undefined;
		let readableSources = 0;
		let initialEmitted = false;
		let currentSnap: SessionInfoSnap = { session, overview: {}, trace: [], tasks: [] };

		const refreshBranch = async (loc: Location | null | undefined): Promise<void> => {
			if (loc === null || loc === undefined || bag.closed) return;
			let vcsRef: Reference<typeof Vcs> | undefined;
			try {
				vcsRef = await ctx.get(Vcs, { session });
				const stackRead = await vcsRef.stack({ at: loc }, subCtx);
				branch =
					stackRead.kind === "repository" && stackRead.stack.branch !== "" ? stackRead.stack.branch : undefined;
			} catch {
				// Non-git or unavailable VCS is expected and leaves branch omitted.
			} finally {
				vcsRef?.release();
			}
		};

		const refreshModelFacts = async (choice: ModelChoice | null | undefined): Promise<void> => {
			const nextKey =
				choice !== null && choice !== undefined ? { provider: choice.provider, model: choice.model } : undefined;
			const sameModel =
				nextKey !== undefined &&
				modelFactsKey !== undefined &&
				nextKey.provider === modelFactsKey.provider &&
				nextKey.model === modelFactsKey.model;

			if (sameModel) {
				// T1: Keep existing facts when only thinking changes; wait on any in-flight read, and only re-read missing facts.
				if (modelFactsInFlight !== undefined) return modelFactsInFlight;
				if (tokensLimit !== undefined && billing !== undefined) return;
			} else {
				// R1: Omit stale model facts immediately when switching models so old numbers are never paired with the new model.
				tokensLimit = undefined;
				billing = undefined;
				modelFactsKey = nextKey;
				modelFactsInFlight = undefined;
			}

			const seq = ++modelFactsSeq;
			if (bag.closed || choice === null || choice === undefined) {
				return;
			}
			const needLimit = !sameModel || tokensLimit === undefined;
			const needBilling = !sameModel || billing === undefined;
			const work = (async () => {
				const [limit, method] = await Promise.all([
					needLimit ? readContextWindow(choice, session, liveCtx, deps) : Promise.resolve(tokensLimit),
					needBilling ? readBilling(choice, session, ctx, liveCtx, deps) : Promise.resolve(billing),
				]);
				if (bag.closed || seq !== modelFactsSeq) return;
				if (needLimit) tokensLimit = limit;
				if (needBilling) billing = method;
			})().finally(() => {
				if (seq === modelFactsSeq) modelFactsInFlight = undefined;
			});
			modelFactsInFlight = work;
			return work;
		};

		const buildCurrent = (): SessionInfoSnap => {
			const snap = buildSessionInfoSnapshot({
				session,
				model,
				location,
				branch,
				tokensLimit,
				billing,
				conversations,
				subagents,
				mainConversation,
				view,
				fallbackPrompt,
			});
			return readableSources === 0 ? { ...snap, state: "unavailable" } : snap;
		};

		const publishIfChanged = (): void => {
			if (!initialEmitted || bag.closed) return;
			const next = buildCurrent();
			if (sameSessionInfoSnap(currentSnap, next)) return;
			currentSnap = next;
			emitter.emitOps([
				{
					op: "replace_session_info",
					...(next.state !== undefined ? { state: next.state } : {}),
					overview: next.overview,
					trace: next.trace,
					...(next.prompt !== undefined ? { prompt: next.prompt } : {}),
					tasks: next.tasks,
				},
			]);
		};

		// 1. Watch AgentKind (`model`, `location`, `conversations`, optional `subagents`).
		let agentListRef: Reference<typeof ThingsList> | undefined;
		try {
			agentListRef = await ctx.get(ThingsList, { workspace: session, kind: AgentKind.name, from: "here" });
			const listWatch = await agentListRef.list.watch(subCtx);
			readableSources++;
			const row = listWatch.value.rows[0];
			void listWatch.stop();
			if (row !== undefined) {
				const agentId = idOf(AgentKind, row);
				if (agentId !== undefined) {
					const agentRef = await ctx.get(AgentKind.contract, { workspace: session, thing: agentId });
					bag.addRef(agentRef);

					if (agentRef.model !== undefined) {
						const modelWatch = await agentRef.model.watch(subCtx);
						bag.addWatch(modelWatch);
						model = modelWatch.value;
						modelWatch.start(async (call) => {
							if (bag.closed || call.kind !== "value") return;
							model = call.value;
							const pending = refreshModelFacts(model ?? conversations?.find((c) => c.model !== null)?.model);
							publishIfChanged();
							await pending;
							publishIfChanged();
						});
					}

					if (agentRef.location !== undefined) {
						const locWatch = await agentRef.location.watch(subCtx);
						bag.addWatch(locWatch);
						location = locWatch.value;
						locWatch.start(async (call) => {
							if (bag.closed || call.kind !== "value") return;
							location = call.value;
							await refreshBranch(location);
							publishIfChanged();
						});
					}

					if (agentRef.conversations !== undefined) {
						const convsWatch = await agentRef.conversations.watch(subCtx);
						bag.addWatch(convsWatch);
						conversations = convsWatch.value.rows;
						convsWatch.start(async (call) => {
							if (bag.closed || call.kind !== "value") return;
							conversations = call.value.rows;
							publishIfChanged();
						});
					}

					if (agentRef.subagents !== undefined && typeof agentRef.subagents.watch === "function") {
						try {
							const subWatch = await agentRef.subagents.watch(subCtx);
							bag.addWatch(subWatch);
							subagents = subWatch.value.rows;
							subWatch.start(async (call) => {
								if (bag.closed || call.kind !== "value") return;
								subagents = call.value.rows;
								publishIfChanged();
							});
						} catch (error) {
							if (!isExpectedUnavailable(error)) throw error;
						}
					}
				}
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		} finally {
			agentListRef?.release();
		}

		// 2. Watch AgentConversation (`view` -> usage, trace, prompt, live tasks).
		try {
			const convRef = await ctx.get(AgentConversation, { session, conversation: mainConversation });
			bag.addRef(convRef);
			const readable = withTicks(convRef, "read");
			if (readable !== undefined) {
				const viewWatch = await readable.view.watch(subCtx);
				bag.addWatch(viewWatch);
				readableSources++;
				view = viewWatch.value as ConversationView | null;
				viewWatch.start(async (call) => {
					if (bag.closed || call.kind !== "value") return;
					view = call.value as ConversationView | null;
					publishIfChanged();
				});
			}
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		// 3. Optional fallback instructions thing when `pi.system` entries are not in the active window.
		let instrListRef: Reference<typeof ThingsList> | undefined;
		try {
			instrListRef = await ctx.get(ThingsList, { workspace: session, kind: InstructionsKind.name, from: "" });
			const iWatch = await instrListRef.list.watch(subCtx);
			const firstInstr = iWatch.value.rows[0];
			void iWatch.stop();
			if (firstInstr !== undefined) {
				const instrId = idOf(InstructionsKind, firstInstr);
				if (instrId !== undefined) {
					const instrRef = await ctx.get(InstructionsKind.contract, {
						workspace: firstInstr.from ?? session,
						thing: instrId,
					});
					try {
						const readableInstr = withTicks(instrRef, "read");
						if (readableInstr !== undefined) {
							const textWatch = await readableInstr.text.watch(subCtx);
							if (textWatch.value.trim() !== "") fallbackPrompt = textWatch.value;
							void textWatch.stop();
						}
					} finally {
						instrRef.release();
					}
				}
			}
		} catch {
			// Instructions thing is optional.
		} finally {
			instrListRef?.release();
		}

		await refreshBranch(location ?? conversations?.find((c) => c.location !== null)?.location);

		if (!bag.closed) {
			currentSnap = buildCurrent();
			initialEmitted = true;
			emitter.emitSnap(currentSnap);
			// R2: Initial snap does not wait on slow model facts; push them via replace_session_info once ready.
			void refreshModelFacts(model ?? conversations?.find((c) => c.model !== null)?.model).then(publishIfChanged);
		}
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function sameSessionInfoSnap(a: SessionInfoSnap, b: SessionInfoSnap): boolean {
	return JSON.stringify(a) === JSON.stringify(b);
}

// ---------------------------------------------------------------------------
// 5d. `home.overview`
// ---------------------------------------------------------------------------

function buildHomeApps(rootWorkspace: WorkspaceId): readonly HomeAppEntry[] {
	return [
		{
			id: CodingApp,
			title: "Coding",
			description: "Sessions, files, Git review, and terminals",
			route: `/?app=${CodingApp}`,
		},
		{
			id: "pi.chrome.inbox",
			title: "Inbox",
			description: "Waiting approvals, questions, and history",
			route: "/-/~inbox?app=pi.coding.app",
		},
		{
			id: "pi.chrome.settings",
			title: "Settings",
			description: "Model providers, plugins, and Pi configuration",
			route: `/at/w/${rootWorkspace}/settings`,
		},
		{
			id: "pi.onboarding.app",
			title: "Show me around",
			description: "Interactive tour of Pi Roam",
			route: "/?app=pi.onboarding.app",
		},
	];
}

async function subscribeHomeOverview(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	deps: ChordServerDeps,
	resolveRoot: (subCtx: Context) => Promise<{ piName: string; rootWorkspace: WorkspaceId }>,
	emitter: SubscriptionEmitter<"home.overview">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const resolvedRoot = await resolveRoot(subCtx);
		const apps = buildHomeApps(resolvedRoot.rootWorkspace);
		let piName = resolvedRoot.piName;
		let globalThings: readonly HomeGlobalThing[] = [];
		let globalThingsUnavailable = false;
		let initialEmitted = false;
		let currentSnap: HomeOverviewSnap = { piName, apps, globalThings };

		const buildCurrent = (): HomeOverviewSnap => ({
			piName,
			apps,
			...(globalThingsUnavailable ? { globalThingsState: "unavailable" as const } : {}),
			globalThings,
		});

		const publishIfChanged = (): void => {
			if (!initialEmitted || bag.closed) return;
			const next = buildCurrent();
			if (sameHomeOverviewSnap(currentSnap, next)) return;
			currentSnap = next;
			emitter.emitOps([
				{
					op: "replace_home",
					piName: next.piName,
					apps: next.apps,
					...(next.globalThingsState !== undefined ? { globalThingsState: next.globalThingsState } : {}),
					globalThings: next.globalThings,
				},
			]);
		};

		try {
			const rootRef = await ctx.get(Workspace, { workspace: PI_WORKSPACE });
			bag.addRef(rootRef);
			const infoWatch = await rootRef.info.watch(subCtx);
			bag.addWatch(infoWatch);
			if (infoWatch.value.name !== "") piName = infoWatch.value.name;
			infoWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				piName = call.value.name !== "" ? call.value.name : deps.fallbackPiName();
				publishIfChanged();
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		const mapGlobalThingRows = (
			rows: ReadonlyArray<{
				readonly thing: string;
				readonly kind: string;
				readonly name?: string;
				readonly hidden?: boolean;
				readonly available?: boolean;
				readonly letIn?: boolean;
				readonly blocked?: unknown;
			}>,
		): HomeGlobalThing[] =>
			rows
				.filter((row) => row.hidden !== true && row.letIn !== false)
				.map((row) => ({
					id: row.thing,
					kind: row.kind,
					title: typeof row.name === "string" && row.name !== "" ? row.name : row.kind,
					status:
						row.available === false
							? "unavailable"
							: row.blocked !== null && row.blocked !== undefined
								? "blocked"
								: "active",
				}));

		let loadedGlobalThings = false;
		try {
			const thingsListRef = await ctx.get(ThingsList, {
				workspace: PI_WORKSPACE,
				kind: "" as KindName,
				from: "here",
			});
			bag.addRef(thingsListRef);
			const listWatch = await thingsListRef.list.watch(subCtx);
			bag.addWatch(listWatch);
			globalThings = mapGlobalThingRows(listWatch.value.rows);
			loadedGlobalThings = true;
			listWatch.start(async (call) => {
				if (bag.closed) return;
				if (call.kind === "failed") {
					globalThingsUnavailable = true;
					globalThings = [];
					publishIfChanged();
					return;
				}
				globalThingsUnavailable = false;
				globalThings = mapGlobalThingRows(call.value.rows);
				publishIfChanged();
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		if (!loadedGlobalThings) {
			try {
				const managedRef = await ctx.get(ManagedThingsList, {
					workspace: resolvedRoot.rootWorkspace,
					kind: "" as KindName,
					from: "",
				});
				bag.addRef(managedRef);
				const listWatch = await managedRef.list.watch(subCtx);
				bag.addWatch(listWatch);
				globalThings = mapGlobalThingRows(listWatch.value.rows);
				loadedGlobalThings = true;
				listWatch.start(async (call) => {
					if (bag.closed) return;
					if (call.kind === "failed") {
						globalThingsUnavailable = true;
						globalThings = [];
						publishIfChanged();
						return;
					}
					globalThingsUnavailable = false;
					globalThings = mapGlobalThingRows(call.value.rows);
					publishIfChanged();
				});
			} catch (error) {
				if (!isExpectedUnavailable(error)) throw error;
			}
		}

		if (!loadedGlobalThings) {
			globalThingsUnavailable = true;
		}

		if (!bag.closed) {
			currentSnap = buildCurrent();
			initialEmitted = true;
			emitter.emitSnap(currentSnap);
		}
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function sameHomeOverviewSnap(a: HomeOverviewSnap, b: HomeOverviewSnap): boolean {
	return (
		a.piName === b.piName &&
		a.globalThingsState === b.globalThingsState &&
		a.apps.length === b.apps.length &&
		a.apps.every(
			(app, i) =>
				app.id === b.apps[i]!.id &&
				app.title === b.apps[i]!.title &&
				app.description === b.apps[i]!.description &&
				app.route === b.apps[i]!.route,
		) &&
		a.globalThings.length === b.globalThings.length &&
		a.globalThings.every(
			(t, i) =>
				t.id === b.globalThings[i]!.id &&
				t.kind === b.globalThings[i]!.kind &&
				t.title === b.globalThings[i]!.title &&
				t.status === b.globalThings[i]!.status,
		)
	);
}

// ---------------------------------------------------------------------------
// 6. `terminals.list`
// ---------------------------------------------------------------------------

async function subscribeTerminalsList(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	params: TopicParamsMap["terminals.list"],
	deps: ChordServerDeps,
	knownRootId: WorkspaceId | undefined,
	shared: BackendSharedState,
	emitter: SubscriptionEmitter<"terminals.list">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		let machinesRef: Reference<typeof Machines>;
		try {
			machinesRef = await ctx.get(Machines, { workspace: session });
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				emitter.emitSnap({ session, state: "unavailable", rows: [] });
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(machinesRef);

		const machinesWatch = await machinesRef.machines.watch(subCtx);
		bag.addWatch(machinesWatch);

		let usableMachines: MachineId[] = machinesWatch.value.rows
			.filter((r) => r.access !== "none")
			.map((r) => r.machine);

		const readTerminals = async (): Promise<TerminalsListSnap> => {
			const keep = deps.machineKeep();
			if (keep === undefined || usableMachines.length === 0) {
				return { session, state: "unavailable", rows: [] };
			}
			const piId = knownRootId ?? (await deps.things.pi({}, subCtx));
			const scope = `pi.terminals.kept:${piId}`;
			const rows: TerminalListItem[] = [];
			const seen = new Set<string>();
			let reachedAny = false;
			for (const machine of usableMachines) {
				try {
					const host = await reachMachine(deps.things, keep, session, machine, subCtx);
					if (host?.terminals === undefined) continue;
					const kept = await host.terminals.list(scope);
					reachedAny = true;
					for (const entry of kept) {
						const parsedTag = parseKeptTerminalTag(entry.tag);
						if (parsedTag === undefined || parsedTag.session !== session || seen.has(parsedTag.terminal)) {
							continue;
						}
						seen.add(parsedTag.terminal);
						rows.push({
							id: parsedTag.terminal,
							title: parsedTag.name !== "" ? parsedTag.name : `Terminal ${parsedTag.number}`,
							running: entry.exitCode === null,
						});
					}
				} catch {
					// Machine temporarily unreachable or has no kept-terminals daemon.
				}
			}
			if (!reachedAny) {
				return { session, state: "unavailable", rows: [] };
			}
			return { session, rows };
		};

		let currentSnap = await readTerminals();
		emitter.emitSnap(currentSnap);

		const refresh = async (): Promise<void> => {
			if (bag.closed) return;
			try {
				const nextSnap = await readTerminals();
				if (bag.closed) return;
				const ops = diffTerminalsSnapshot(currentSnap, nextSnap);
				currentSnap = nextSnap;
				if (ops.length > 0) emitter.emitOps(ops);
			} catch {
				// Ignore transient refresh failures.
			}
		};

		const triggerRefresh = (): void => {
			void refresh();
		};
		let sessionSet = shared.terminalRefreshers.get(session);
		if (sessionSet === undefined) {
			sessionSet = new Set();
			shared.terminalRefreshers.set(session, sessionSet);
		}
		const ownSet = sessionSet;
		ownSet.add(triggerRefresh);
		bag.add(() => {
			ownSet.delete(triggerRefresh);
			if (ownSet.size === 0 && shared.terminalRefreshers.get(session) === ownSet) {
				shared.terminalRefreshers.delete(session);
			}
		});

		machinesWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			usableMachines = call.value.rows.filter((r) => r.access !== "none").map((r) => r.machine);
			await refresh();
		});

		const pollTimer = setInterval(() => {
			void refresh();
		}, TERMINALS_POLL_MS);
		pollTimer.unref?.();
		bag.add(() => clearInterval(pollTimer));

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function parseKeptTerminalTag(
	tag: unknown,
): { readonly session: string; readonly terminal: string; readonly number: number; readonly name: string } | undefined {
	if (typeof tag !== "object" || tag === null) return undefined;
	const rec = tag as Record<string, unknown>;
	const owner = rec.owner;
	if (typeof owner !== "object" || owner === null) return undefined;
	const ownerRec = owner as Record<string, unknown>;
	if (ownerRec.kind !== "session" || typeof ownerRec.session !== "string") return undefined;
	if (typeof rec.terminal !== "string" || checkValue(TerminalId, rec.terminal) !== undefined) return undefined;
	if (typeof rec.number !== "number" || !Number.isInteger(rec.number) || rec.number < 1) return undefined;
	if (typeof rec.name !== "string") return undefined;
	if (rec.folder !== undefined && checkValue(FolderPath, rec.folder) !== undefined) return undefined;
	return {
		session: ownerRec.session,
		terminal: rec.terminal,
		number: rec.number,
		name: rec.name,
	};
}

// ---------------------------------------------------------------------------
// 7. `settings.overview` (extended with `plugins` and `providers`)
// ---------------------------------------------------------------------------

type ManagedProviderRow = {
	readonly id: string;
	readonly name: string;
	readonly workspace: WorkspaceId;
	readonly readable: boolean;
};

type HeldProviderStatus = {
	readonly workspace: WorkspaceId;
	status: ProviderSignInStatus | undefined;
	readonly stop: () => void;
};

async function subscribeSettingsOverview(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	deps: ChordServerDeps,
	resolveRoot: (subCtx: Context) => Promise<{ readonly rootWorkspace: WorkspaceId }>,
	emitter: SubscriptionEmitter<"settings.overview">,
): Promise<() => void> {
	const bag = new DisposerBag();
	const bagAbort = new AbortController();
	bag.add(() => bagAbort.abort());
	const liveCtx = withAbortSignal(bagAbort.signal, subCtx);
	try {
		// `ManagedThingsList` and `SessionModels` refuse `PI_WORKSPACE`: they read the workspace as an id.
		const { rootWorkspace } = await resolveRoot(subCtx);
		let things: readonly SettingsThing[] = [];
		let managedLoaded = false;
		let managedProviders: readonly ManagedProviderRow[] = [];
		const heldProviders = new Map<string, HeldProviderStatus>();
		const pendingProviders = new Set<string>();
		let modelCountsByProvider = new Map<string, number>();
		let modelCountsSeq = 0;
		let pluginsCount: number | undefined;
		let pendingApply: number | undefined;
		let pluginEntries: readonly PluginEntry[] | undefined;
		let failingRows: readonly FailingPlugin[] = [];
		let initialEmitted = false;

		bag.add(() => {
			for (const entry of [...heldProviders.values()]) {
				entry.stop();
			}
			heldProviders.clear();
		});

		const buildPlugins = (): readonly SettingsPlugin[] | undefined => {
			if (pluginEntries === undefined) return undefined;
			const failingByPlugin = new Map<string, string[]>();
			for (const f of failingRows) {
				const existing = failingByPlugin.get(f.plugin) ?? [];
				existing.push(...f.lines);
				failingByPlugin.set(f.plugin, existing);
			}
			return pluginEntries.map((row) => mapControlPluginEntry(row, failingByPlugin));
		};

		const buildProviders = (): readonly SettingsProvider[] | undefined => {
			if (!managedLoaded) return undefined;
			return managedProviders.map((provider) => {
				const status = heldProviders.get(provider.id)?.status;
				const count = modelCountsByProvider.get(provider.id);
				return {
					id: provider.id,
					name: provider.name,
					connected: status === "signedIn",
					...(status !== undefined ? { status } : {}),
					...(count !== undefined ? { modelsCount: count } : {}),
				};
			});
		};

		const currentOverview = (): SettingsOverviewSnap => {
			const plugins = buildPlugins();
			const providers = buildProviders();
			return {
				...(pluginsCount !== undefined ? { pluginsCount } : {}),
				...(pendingApply !== undefined ? { pendingApply } : {}),
				things,
				...(plugins !== undefined ? { plugins } : {}),
				...(providers !== undefined ? { providers } : {}),
			};
		};

		const publish = (): void => {
			if (!initialEmitted || bag.closed) return;
			const snap = currentOverview();
			emitter.emitOps([
				{
					op: "replace_settings",
					...(snap.pluginsCount !== undefined ? { pluginsCount: snap.pluginsCount } : {}),
					...(snap.pendingApply !== undefined ? { pendingApply: snap.pendingApply } : {}),
					things: snap.things,
					...(snap.plugins !== undefined ? { plugins: snap.plugins } : {}),
					...(snap.providers !== undefined ? { providers: snap.providers } : {}),
				},
			]);
		};

		const isStillDesired = (id: string, workspace: WorkspaceId): boolean =>
			managedProviders.some((row) => row.readable && row.id === id && row.workspace === workspace);

		// J5: Non-blocking, per-provider fault-isolated sync.
		// Releases removed/unreadable providers synchronously, then opens each new/retried provider
		// independently so a hanging or throwing provider never blocks the initial snap or kills the subscription.
		const syncHeldProviders = (rows: readonly ManagedProviderRow[]): void => {
			const holder = deps.asModelProvider;
			const desired = new Map<string, ManagedProviderRow>();
			for (const row of rows) {
				if (row.readable) desired.set(row.id, row);
			}

			// Release providers that disappeared, became unreadable, or moved workspace.
			for (const [id, held] of [...heldProviders.entries()]) {
				const next = desired.get(id);
				if (next === undefined || next.workspace !== held.workspace) {
					held.stop();
				}
			}

			if (holder === undefined || bag.closed) return;

			for (const row of desired.values()) {
				if (heldProviders.has(row.id) || pendingProviders.has(row.id)) continue;
				pendingProviders.add(row.id);
				void (async () => {
					let ref: Awaited<ReturnType<InterfaceHolder<typeof ModelProvider>>> | undefined;
					try {
						ref = await holder({ workspace: row.workspace, thing: row.id as ProviderId }, ctx);
						if (bag.closed || !isStillDesired(row.id, row.workspace) || heldProviders.has(row.id)) {
							ref.release();
							return;
						}
						const infoWatch = await ref.info.watch(subCtx);
						if (bag.closed || !isStillDesired(row.id, row.workspace) || heldProviders.has(row.id)) {
							void infoWatch.stop();
							ref.release();
							return;
						}
						const heldRef = ref;
						let stopped = false;
						const stop = (): void => {
							if (stopped) return;
							stopped = true;
							heldProviders.delete(row.id);
							void infoWatch.stop();
							heldRef.release();
						};
						const entry: HeldProviderStatus = {
							workspace: row.workspace,
							status: infoWatch.value.status,
							stop,
						};
						heldProviders.set(row.id, entry);
						infoWatch.start(async (call) => {
							if (bag.closed || stopped) return;
							if (call.kind === "failed") {
								if (entry.status === undefined) return;
								entry.status = undefined;
								publish();
								return;
							}
							const nextStatus = call.value.status;
							if (entry.status === nextStatus) return;
							entry.status = nextStatus;
							publish();
						});
						if (infoWatch.closed !== undefined) {
							void infoWatch.closed.then(() => {
								if (stopped) return;
								const hadStatus = entry.status !== undefined;
								stop();
								if (!bag.closed && hadStatus) publish();
							});
						}
						publish();
					} catch {
						// J5: Any single provider failure only affects itself (omits `status`; retried on next list update).
						ref?.release();
					} finally {
						pendingProviders.delete(row.id);
					}
				})();
			}
		};

		const refreshProviderModelCounts = async (): Promise<void> => {
			if (bag.closed) return;
			const seq = ++modelCountsSeq;
			const read = await readOfferedModels({ workspace: rootWorkspace, agents: "new" }, liveCtx, deps);
			if (bag.closed || seq !== modelCountsSeq) return;
			if (read !== undefined) modelCountsByProvider = new Map(read.rows.map((r) => [r.provider, r.models.length]));
		};

		try {
			const managedRef = await ctx.get(ManagedThingsList, {
				workspace: rootWorkspace,
				kind: "" as KindName,
				from: "",
			});
			bag.addRef(managedRef);
			const listWatch = await managedRef.list.watch(subCtx);
			bag.addWatch(listWatch);
			const mapRows = (
				rows: typeof listWatch.value.rows,
			): { readonly things: SettingsThing[]; readonly providers: ManagedProviderRow[] } => {
				const mappedThings: SettingsThing[] = [];
				const mappedProviders: ManagedProviderRow[] = [];
				for (const row of rows) {
					const enabled = !row.hidden && row.available && row.blocked === null;
					const title = typeof row.name === "string" && row.name !== "" ? row.name : row.kind;
					mappedThings.push({ id: row.thing, kind: row.kind, title, enabled });
					if (row.implements === ModelProvider.name || row.kind.startsWith("pi.providers.")) {
						mappedProviders.push({
							id: row.thing,
							name: title,
							workspace: row.from ?? rootWorkspace,
							readable: row.available !== false && row.letIn !== false,
						});
					}
				}
				return { things: mappedThings, providers: mappedProviders };
			};
			const initial = mapRows(listWatch.value.rows);
			managedLoaded = true;
			things = initial.things;
			managedProviders = initial.providers;
			listWatch.start(async (call) => {
				if (bag.closed) return;
				if (call.kind === "failed") {
					managedLoaded = false;
					managedProviders = [];
					syncHeldProviders([]);
					publish();
					return;
				}
				const mapped = mapRows(call.value.rows);
				managedLoaded = true;
				things = mapped.things;
				managedProviders = mapped.providers;
				syncHeldProviders(managedProviders);
				publish();
				void refreshProviderModelCounts().then(publish);
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		// Follow which providers are listed so model counts stay live; the rows themselves are the server's to read.
		try {
			const modelsRef = await ctx.get(SessionModels, { workspace: rootWorkspace, agents: "new" });
			bag.addRef(modelsRef);
			const listedWatch = await modelsRef.listed.watch(subCtx);
			bag.addWatch(listedWatch);
			listedWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				await refreshProviderModelCounts();
				publish();
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		// Owner-only plugin overview (`ControlPlugins` denies non-owners via `admitOwner`).
		try {
			const controlRef = await ctx.get(ControlPlugins, {});
			bag.addRef(controlRef);
			const [pluginsWatch, toApplyWatch] = await Promise.all([
				controlRef.plugins.watch(subCtx),
				controlRef.toApply.watch(subCtx),
			]);
			bag.addWatch(pluginsWatch);
			bag.addWatch(toApplyWatch);
			pluginEntries = pluginsWatch.value.rows;
			pluginsCount = pluginsWatch.value.rows.length;
			pendingApply = toApplyWatch.value;

			if (controlRef.failing !== undefined && typeof controlRef.failing.watch === "function") {
				try {
					const failingWatch = await controlRef.failing.watch(subCtx);
					bag.addWatch(failingWatch);
					failingRows = failingWatch.value.rows;
					failingWatch.start(async (call) => {
						if (bag.closed || call.kind !== "value") return;
						failingRows = call.value.rows;
						publish();
					});
				} catch (error) {
					if (!isExpectedUnavailable(error)) throw error;
				}
			}

			pluginsWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				pluginEntries = call.value.rows;
				pluginsCount = call.value.rows.length;
				publish();
			});
			toApplyWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				pendingApply = call.value;
				publish();
			});
		} catch (error) {
			if (!isExpectedUnavailable(error)) throw error;
		}

		initialEmitted = true;
		emitter.emitSnap(currentOverview());
		syncHeldProviders(managedProviders);
		// Counts arrive on their own: a provider slow to list its models must not hold back the whole overview.
		void refreshProviderModelCounts().then(publish);
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function mapControlPluginEntry(
	row: PluginEntry,
	failingByPlugin: ReadonlyMap<string, readonly string[]>,
): SettingsPlugin {
	const id = row.manifest?.name ?? row.plugin;
	const title = row.manifest?.title !== undefined && row.manifest.title !== "" ? row.manifest.title : id;
	const source: "yours" | "builtin" = row.origin === "earendil" ? "builtin" : "yours";
	let enabled: boolean;
	if (row.switch !== null) {
		enabled = row.switch.kind === "required" ? true : row.switch.on;
	} else {
		enabled =
			row.state.kind === "loaded" ||
			row.state.kind === "changed" ||
			row.state.kind === "on_pending" ||
			row.state.kind === "refused_running";
	}
	const pending =
		row.state.kind === "on_pending" ||
		row.state.kind === "off_pending" ||
		row.state.kind === "changed" ||
		row.state.kind === "needs_install";
	const locked = row.switch === null || row.switch.kind !== "free";

	const errors: string[] = [];
	if (row.state.kind === "refused" || row.state.kind === "refused_running") {
		errors.push(row.state.reason);
	}
	const hostErrors = failingByPlugin.get(row.plugin);
	if (hostErrors !== undefined) errors.push(...hostErrors);

	return {
		id,
		title,
		source,
		enabled,
		...(pending ? { pending: true } : {}),
		state: row.state.kind,
		...(locked ? { locked: true } : {}),
		...(errors.length > 0 ? { errors } : {}),
	};
}

// ---------------------------------------------------------------------------
// 8. `preferences` (`pi.chrome.language` via `MyPreferences`)
// ---------------------------------------------------------------------------

function normalizeLanguageValue(raw: unknown): string | null {
	return typeof raw === "string" && raw !== "" ? raw : null;
}

async function subscribePreferences(
	ctx: Ctx<PiRoamPrincipal>,
	subCtx: Context,
	emitter: SubscriptionEmitter<"preferences">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const prefRef = await ctx.get(MyPreferences, { key: LANGUAGE_PREFERENCE_KEY });
		bag.addRef(prefRef);
		const currentWatch = await prefRef.current.watch(subCtx);
		bag.addWatch(currentWatch);

		if (currentWatch.value.version === 0) {
			throw new ChordError({
				code: "unavailable",
				message: `Preference ${LANGUAGE_PREFERENCE_KEY} is not registered.`,
			});
		}

		let currentLanguage = normalizeLanguageValue(currentWatch.value.value);
		const initialSnap: PreferencesSnap = { language: currentLanguage };
		emitter.emitSnap(initialSnap);

		currentWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			if (call.value.version === 0) {
				emitter.emitError("unavailable", `Preference ${LANGUAGE_PREFERENCE_KEY} is not registered.`);
				return;
			}
			const nextLanguage = normalizeLanguageValue(call.value.value);
			if (nextLanguage === currentLanguage) return;
			currentLanguage = nextLanguage;
			emitter.emitOps([{ op: "replace_preferences", language: nextLanguage }]);
		});

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

async function callPreferencesSetLanguage(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["preferences.set_language"],
): Promise<CallResultMap["preferences.set_language"]> {
	const prefRef = await ctx.get(MyPreferences, { key: LANGUAGE_PREFERENCE_KEY });
	try {
		const currentWatch = await prefRef.current.watch(callCtx);
		let version: number;
		try {
			version = currentWatch.value.version;
		} finally {
			void currentWatch.stop();
		}
		if (version === 0) {
			throw new ChordError({
				code: "unavailable",
				message: `Preference ${LANGUAGE_PREFERENCE_KEY} is not registered.`,
			});
		}
		await prefRef.set({ version, value: params.language }, callCtx);
		return { ok: true };
	} finally {
		prefRef.release();
	}
}

// ---------------------------------------------------------------------------
// RPC `call` Methods (strictly executed as `ctx.principal`)
// ---------------------------------------------------------------------------

function asSessionId(raw: string): SessionId {
	if (checkValue(SessionId, raw) !== undefined) {
		throw invalid("args", `Invalid session identifier: ${raw}`);
	}
	return raw as SessionId;
}

async function callTranscriptSend(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["transcript.send"],
): Promise<CallResultMap["transcript.send"]> {
	const session = asSessionId(params.session);
	const conversation = await resolveMainConversation(ctx, callCtx, session);
	const convRef = await ctx.get(AgentConversation, { session, conversation });
	try {
		const sender = withTicks(convRef, "send");
		if (sender === undefined) {
			throw forbidden("You do not have permission to send messages in this session.");
		}
		const whenBusy: WhenBusy = params.mode === "steer" ? "steer" : "followUp";
		const to: SendTo | undefined = params.mode === "chat" ? "people" : undefined;
		let parts: readonly unknown[] = [params.text];
		if (params.mentions !== undefined && params.mentions.length > 0) {
			const split = validateAndSplitTranscriptMentions(params.text, params.mentions);
			if (!split.ok) {
				throw invalid("args", split.message);
			}
			parts = split.parts;
		}
		await sender.submit(
			{
				parts: parts as Parameters<typeof sender.submit>[0]["parts"],
				whenBusy,
				...(to !== undefined ? { to } : {}),
				requestId: uuidv7(),
			},
			callCtx,
		);
		return { ok: true };
	} finally {
		convRef.release();
	}
}

async function callTranscriptStop(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["transcript.stop"],
): Promise<CallResultMap["transcript.stop"]> {
	const session = asSessionId(params.session);
	const conversation = await resolveMainConversation(ctx, callCtx, session);
	const convRef = await ctx.get(AgentConversation, { session, conversation });
	try {
		const stopper = withTicks(convRef, "stop");
		if (stopper === undefined) {
			throw forbidden("You do not have permission to stop runs in this session.");
		}
		// Withdraw the caller's own non-empty queued messages in queue order before `abort`,
		// so the hidden Classic composer never steals them from `AgentConversation.returned`.
		const returned: string[] = [];
		const sender = withTicks(convRef, "send");
		const reader = withTicks(convRef, "read");
		const me = ctx.principal?.kind === "person" ? ctx.principal.person : undefined;
		if (sender !== undefined && reader !== undefined && me !== undefined) {
			let ownQueued: QueuedInput[] = [];
			try {
				const viewWatch = await reader.view.watch(callCtx);
				try {
					const viewVal = viewWatch.value as ConversationView | null | undefined;
					if (viewVal != null) {
						ownQueued = readQueue(viewVal, me).filter((q) => q.mine && q.text !== "");
					}
				} finally {
					void viewWatch.stop();
				}
			} catch {
				// Reading the queue must never block stopping; leave remaining items to upstream.
			}
			for (const q of ownQueued) {
				try {
					const res = await sender.withdraw({ item: q.item }, callCtx);
					if (res === "withdrawn") {
						returned.push(q.text);
					}
				} catch {
					// Single-item withdrawal failure does not block stopping; leave it to upstream.
				}
			}
		}
		try {
			await stopper.abort(callCtx);
		} catch (err) {
			if (returned.length === 0) throw err;
			const stopError = isChordError(err) ? err.message : err instanceof Error ? err.message : String(err);
			return {
				ok: true,
				returned,
				stopError: stopError !== "" ? stopError : "Stop failed.",
			};
		}
		return { ok: true, ...(returned.length > 0 ? { returned } : {}) };
	} finally {
		convRef.release();
	}
}

async function callTranscriptWithdraw(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["transcript.withdraw"],
): Promise<CallResultMap["transcript.withdraw"]> {
	const session = asSessionId(params.session);
	const conversation = await resolveMainConversation(ctx, callCtx, session);
	const convRef = await ctx.get(AgentConversation, { session, conversation });
	try {
		const sender = withTicks(convRef, "send");
		if (sender === undefined) {
			throw forbidden("You do not have permission to withdraw messages in this session.");
		}
		// Read before the withdrawal takes the item away, so the text can go back into the composer.
		let placed: PlacedInput | undefined;
		const reader = withTicks(convRef, "read");
		if (reader !== undefined) {
			const viewWatch = await reader.view.watch(callCtx);
			placed = placedInputs(viewWatch.value as ConversationView | null).find((item) => item.id === params.item);
			void viewWatch.stop();
		}
		const result = await sender.withdraw({ item: params.item }, callCtx);
		const text = result === "withdrawn" && placed !== undefined ? placedText(placed) : "";
		return { result, ...(text !== "" ? { text } : {}) };
	} finally {
		convRef.release();
	}
}

async function callSessionSetModel(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["session.set_model"],
): Promise<CallResultMap["session.set_model"]> {
	const session = asSessionId(params.session);
	const conversation = await resolveMainConversation(ctx, callCtx, session);
	const agentRef = await openAgent(ctx, callCtx, session);
	try {
		const agent = withTicks(agentRef, "configure");
		if (agent === undefined) {
			throw forbidden("You do not have permission to change the model in this session.");
		}
		const model: ModelChoice = {
			provider: params.provider as ProviderId,
			model: params.model as ModelId,
			thinking: params.thinking,
		};
		await agent.setModel({ conversation, model }, callCtx);
		return { ok: true };
	} finally {
		agentRef?.release();
	}
}

async function callSessionCompact(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["session.compact"],
): Promise<CallResultMap["session.compact"]> {
	const session = asSessionId(params.session);
	const conversation = await resolveMainConversation(ctx, callCtx, session);
	const convRef = await ctx.get(AgentConversation, { session, conversation });
	try {
		const configurable = withTicks(convRef, "configure");
		if (configurable === undefined) {
			throw forbidden("You do not have permission to compact this session.");
		}
		await configurable.compact(
			params.instructions !== undefined ? { instructions: params.instructions } : {},
			callCtx,
		);
		return { ok: true };
	} finally {
		convRef.release();
	}
}

async function callSessionsRename(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["sessions.rename"],
): Promise<CallResultMap["sessions.rename"]> {
	const workspaceRef = await ctx.get(Workspace, { workspace: asSessionId(params.session) });
	try {
		const renamable = withTicks(workspaceRef, "rename");
		if (renamable === undefined) {
			throw forbidden("You do not have permission to rename this session.");
		}
		await renamable.setName({ name: params.title }, callCtx);
		return { ok: true };
	} finally {
		workspaceRef.release();
	}
}

async function callSessionsCreate(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["sessions.create"],
	deps: ChordServerDeps,
): Promise<CallResultMap["sessions.create"]> {
	const targetParent =
		params.projectId !== undefined && params.projectId !== "" && params.projectId !== "root"
			? (params.projectId as WorkspaceId)
			: PI_WORKSPACE;

	const parentRef = await ctx.get(Workspace, { workspace: targetParent });
	let createdSession: SessionId;
	let parentPath: WorkspaceId[];
	try {
		const maker = withTicks(parentRef, "make");
		if (maker === undefined) {
			throw forbidden("You do not have permission to create sessions in this workspace.");
		}
		const parentId = parentRef.info.value.workspace;
		parentPath = await resolveWorkspaceAncestry(ctx, parentId, parentRef.info.value.parent);

		const explicitTitle = params.title !== undefined && params.title.trim() !== "" ? params.title.trim() : undefined;
		const name = (explicitTitle ?? "New session").slice(0, NAME_MAX);
		const nameFromFirstMessage = explicitTitle === undefined;

		// Match `StartComposer` behavior: if nearest defaults leave `model: null`, pick the first model offered there.
		const fallbackModel = await pickDefaultOrFirstOfferedModel(parentId, callCtx, deps);

		const { workspace } = await maker.makeWorkspace(
			{
				kind: SessionWorkspace.name,
				name,
				input: {
					...(fallbackModel !== undefined ? { model: fallbackModel } : {}),
					nameFromFirstMessage,
				},
			},
			callCtx,
		);
		createdSession = sessionOf(workspace);
	} finally {
		parentRef.release();
	}

	if (params.text !== undefined && params.text.trim() !== "") {
		const convRef = await ctx.get(AgentConversation, { session: createdSession, conversation: ROOT_MAIN });
		try {
			const sender = withTicks(convRef, "send");
			if (sender === undefined) {
				throw forbidden("Session created, but Send access was not granted.");
			}
			await sender.submit(
				{
					parts: [params.text],
					whenBusy: "followUp",
					requestId: uuidv7(),
				},
				callCtx,
			);
		} finally {
			convRef.release();
		}
	}

	const fullPath = [...parentPath, createdSession as unknown as WorkspaceId];
	const encodedSegments = fullPath.map((seg) => encodeURIComponent(seg).replaceAll("%3A", ":"));
	const route = `/w/${encodedSegments.join("/")}?app=${CodingApp}`;
	return { id: createdSession, route };
}

async function resolveWorkspaceAncestry(
	ctx: Ctx<PiRoamPrincipal>,
	leafId: WorkspaceId,
	immediateParent: WorkspaceId | null,
): Promise<WorkspaceId[]> {
	const chain: WorkspaceId[] = [leafId];
	let cursor: WorkspaceId | null = immediateParent;
	let depth = 0;
	while (cursor !== null && depth < 16) {
		const targetId: WorkspaceId = cursor;
		depth++;
		try {
			const ancRef = await ctx.get(Workspace, { workspace: targetId });
			try {
				chain.push(ancRef.info.value.workspace);
				cursor = ancRef.info.value.parent;
			} finally {
				ancRef.release();
			}
		} catch {
			chain.push(targetId);
			break;
		}
	}
	return chain.reverse();
}

async function pickDefaultOrFirstOfferedModel(
	parentId: WorkspaceId,
	callCtx: Context,
	deps: ChordServerDeps,
): Promise<ModelChoice | undefined> {
	try {
		const sCtx = deps.serverCtx();
		if (sCtx === undefined) return undefined;
		const defaults = await nearestDefaults(parentId, sCtx);
		if (defaults.model !== null) return undefined; // Let `SessionWorkspace` `making` use `defaults.model`.
		const read = await readOfferedModels({ workspace: parentId, agents: "new" }, callCtx, deps);
		for (const providerRow of read?.rows ?? []) {
			const first = providerRow.models[0];
			if (first !== undefined) {
				return { provider: providerRow.provider, model: first.model, thinking: "medium" };
			}
		}
	} catch {
		// If no model provider is configured yet, let `SessionWorkspace` proceed with `model: null`.
	}
	return undefined;
}

async function callSessionsPin(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["sessions.pin"],
): Promise<CallResultMap["sessions.pin"]> {
	const session = asSessionId(params.session);
	const marksRef = await ctx.get(MyMarks, {});
	try {
		await marksRef.set(
			{
				workspace: session as unknown as WorkspaceId,
				row: session as unknown as ThingOrWorkspaceId,
				mark: PINNED_MARK_NAME,
				value: params.pinned,
			},
			callCtx,
		);
		return { ok: true };
	} finally {
		marksRef.release();
	}
}

async function callSessionsArchive(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["sessions.archive"],
): Promise<CallResultMap["sessions.archive"]> {
	const session = asSessionId(params.session);
	const sessionWsId = session as unknown as WorkspaceId;

	let parentId: WorkspaceId | null = null;
	if (params.archived) {
		const sessionRef = await ctx.get(Workspace, { workspace: sessionWsId });
		try {
			parentId = sessionRef.info.value.parent;
		} finally {
			sessionRef.release();
		}
	} else {
		parentId = await findArchivedSessionParent(ctx, callCtx, sessionWsId);
	}

	if (parentId === null) {
		throw invalid("args", `Unable to locate parent workspace for session ${session}.`);
	}

	const parentRef = await ctx.get(Workspace, { workspace: parentId });
	try {
		const mover = withTicks(parentRef, "move");
		if (mover === undefined) {
			throw forbidden("You do not have Move permission to archive or restore this session.");
		}
		await mover.archiveWorkspace({ workspace: sessionWsId, archived: params.archived }, callCtx);
		return { ok: true };
	} finally {
		parentRef.release();
	}
}

async function findArchivedSessionParent(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	sessionWsId: WorkspaceId,
): Promise<WorkspaceId | null> {
	// If already live, read its parent directly so `archived: false` remains idempotent.
	try {
		const liveRef = await ctx.get(Workspace, { workspace: sessionWsId });
		try {
			return liveRef.info.value.parent;
		} finally {
			liveRef.release();
		}
	} catch {
		// Expected when currently archived.
	}

	const archRef = await ctx.get(ArchivedList, { workspace: PI_WORKSPACE, screen: `odin:restore:${uuidv7()}` });
	try {
		for (let page = 0; page < 10; page++) {
			const watch = await archRef.list.watch(callCtx);
			const rows = watch.value.rows;
			const moreAfter = (watch.value as { readonly moreAfter?: boolean }).moreAfter === true;
			void watch.stop();
			const found = rows.find((r) => r.workspace === sessionWsId);
			if (found !== undefined) return found.parent;
			if (!moreAfter) break;
			await archRef.more(callCtx);
		}
		return null;
	} finally {
		archRef.release();
	}
}

async function callInboxRespond(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["inbox.respond"],
	shared: BackendSharedState,
): Promise<CallResultMap["inbox.respond"]> {
	const requestId = params.id as RequestId;
	const reqRef = await ctx.get(Request, { request: requestId });
	try {
		const responder = withTicks(reqRef, "respond");
		if (responder === undefined) {
			throw forbidden("You do not have permission to respond to this inbox request.");
		}
		if (params.decision === "reject") {
			await responder.decline(params.note !== undefined && params.note !== "" ? { why: params.note } : {}, callCtx);
			for (const refresh of shared.inboxRefreshers) refresh();
			return { ok: true };
		}

		const viewer = withTicks(reqRef, "view");
		if (viewer === undefined) {
			throw forbidden("You do not have permission to read this inbox request.");
		}
		const view = await viewer.read({}, callCtx);
		const answer = buildApproveAnswer(view, params.note);
		await responder.answer({ answer }, callCtx);
		for (const refresh of shared.inboxRefreshers) refresh();
		return { ok: true };
	} finally {
		reqRef.release();
	}
}

async function callFilesList(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["files.list"],
): Promise<CallResultMap["files.list"]> {
	const session = asSessionId(params.session);
	const locRes = await resolveSessionLocationDetail(ctx, callCtx, session);
	if (locRes.kind !== "found") {
		throw new ChordError({
			code: "unavailable",
			message:
				(locRes.kind === "unavailable" && locRes.error) ||
				`No usable machine is available to list files in session ${session}.`,
		});
	}
	const targetPath = resolveFileTargetPath(locRes.location.folder, params.path);
	const hidden = params.hidden === true;
	const handle = await openFolderListing(ctx, callCtx, {
		session,
		machine: locRes.location.machine,
		path: targetPath,
		hidden,
		screen: `odin:list:${uuidv7()}`,
	});
	try {
		const getOverhead = (proj: FilesTreeStatusProjection): number => filesListEnvelopeBytes(targetPath, proj.total);
		const settled = await handle.settleAndPage(getOverhead);
		if (callCtx.abortSignal?.aborted) {
			throw new ChordError({ code: "aborted", message: "Folder listing was cancelled." });
		}
		if (settled.status.state === "unavailable") {
			throw new ChordError({
				code: "unavailable",
				message: settled.status.error ?? `Unable to read folder ${targetPath}.`,
			});
		}
		const { entries } = capFileEntriesToFrameBudget(settled.entries, getOverhead(settled.status));
		return {
			path: targetPath,
			...(settled.status.total !== undefined ? { total: settled.status.total } : {}),
			entries,
		};
	} finally {
		handle.dispose();
	}
}

async function callFilesInfo(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["files.info"],
): Promise<CallResultMap["files.info"]> {
	const session = asSessionId(params.session);
	const locRes = await resolveSessionLocationDetail(ctx, callCtx, session);
	if (locRes.kind !== "found") {
		throw new ChordError({
			code: "unavailable",
			message:
				(locRes.kind === "unavailable" && locRes.error) ||
				`No usable machine is available to inspect files in session ${session}.`,
		});
	}
	const targetPath = resolveFileTargetPath(locRes.location.folder, params.path);
	const filesRef = await ctx.get(Files, { workspace: session, machine: locRes.location.machine });
	try {
		const entry = await filesRef.info({ path: targetPath }, callCtx);
		const kind: "file" | "dir" = entry.kind === "directory" ? "dir" : "file";
		return {
			path: entry.path,
			kind,
			...(kind === "file" ? { size: entry.size } : {}),
		};
	} finally {
		filesRef.release();
	}
}

async function callFilesRead(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["files.read"],
): Promise<CallResultMap["files.read"]> {
	const session = asSessionId(params.session);
	const location = await resolveSessionLocation(ctx, callCtx, session);
	if (location === null) {
		throw new ChordError({
			code: "unavailable",
			message: `No usable machine is available to read files in session ${session}.`,
		});
	}

	const targetPath = resolveFileTargetPath(location.folder, params.path);
	const language = inferLanguageFromPath(params.path);

	const filesRef = await ctx.get(Files, { workspace: session, machine: location.machine });
	try {
		const res = await filesRef.read({ path: targetPath }, callCtx);
		if (res.kind === "download") {
			if (res.size > FILES_TEXT_MAX) {
				return {
					path: params.path,
					content: "",
					...(language !== undefined ? { language } : {}),
					tooLarge: true,
					size: res.size,
				};
			}
			return {
				path: params.path,
				content: "",
				...(language !== undefined ? { language } : {}),
				binary: true,
				size: res.size,
			};
		}
		if (res.text.includes("\0")) {
			return {
				path: params.path,
				content: "",
				...(language !== undefined ? { language } : {}),
				binary: true,
				size: res.size,
			};
		}

		let content = truncateUtf8(res.text, FILES_READ_MAX_BYTES);
		let truncated = content.length < res.text.length;
		if (Buffer.byteLength(JSON.stringify(content), "utf8") > FILES_READ_MAX_JSON_BYTES) {
			const smaller = truncateUtf8(content, Math.floor(FILES_READ_MAX_BYTES / 2));
			if (smaller.length < content.length) truncated = true;
			content = smaller;
		}
		return {
			path: params.path,
			content,
			...(language !== undefined ? { language } : {}),
			binary: false,
			size: res.size,
			...(truncated ? { truncated: true } : {}),
		};
	} finally {
		filesRef.release();
	}
}

type FilesSearchFound = {
	readonly files: readonly {
		readonly path: string;
		readonly kind: "file" | "directory";
		readonly score?: number;
	}[];
	readonly partial: boolean;
};

type FilesSearchCapable = {
	readonly search?: (
		args: { readonly folder: TypedPath; readonly query: string },
		callCtx: Context,
	) => Promise<FilesSearchFound>;
};

async function callFilesSearch(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["files.search"],
): Promise<CallResultMap["files.search"]> {
	const session = asSessionId(params.session);
	const location = await resolveSessionLocation(ctx, callCtx, session);
	if (location === null) {
		return { files: [] };
	}

	const filesRef = await ctx.get(Files, { workspace: session, machine: location.machine });
	try {
		const searchFn = (filesRef as unknown as FilesSearchCapable).search;
		if (typeof searchFn !== "function") {
			throw new ChordError({
				code: "unavailable",
				message: "File search is not available on this Pi version.",
			});
		}
		const found = await searchFn({ folder: location.folder, query: params.query }, callCtx);
		const files: FileSearchItem[] = [];
		for (const entry of found.files) {
			if (files.length >= FILES_SEARCH_RESULTS_MAX) break;
			const isDir = entry.kind === "directory";
			const label = isDir ? (entry.path.endsWith("/") ? entry.path : `${entry.path}/`) : entry.path;
			const fullPath =
				appendedPath(location.folder, entry.path) ?? resolveFileTargetPath(location.folder, entry.path);
			files.push({
				label,
				machine: location.machine,
				path: fullPath,
				kind: isDir ? "directory" : "file",
			});
		}
		return {
			files,
			...(found.partial ? { partial: true as const } : {}),
		};
	} finally {
		filesRef.release();
	}
}

async function callGitPatch(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["git.patch"],
): Promise<CallResultMap["git.patch"]> {
	const session = asSessionId(params.session);
	const vcsRef = await ctx.get(Vcs, { session });
	try {
		const patch = await vcsRef.patch(
			{
				at: { machine: params.machine as MachineId, folder: params.root as TypedPath },
				range: { from: params.from, to: params.to },
				path: params.path,
				...(params.previous !== undefined ? { previous: params.previous } : {}),
			},
			callCtx,
		);
		const { text, cut } = truncateGitPatchToFrameBudget(patch.text, patch.cut === true);
		return {
			text,
			...(cut ? { cut: true as const } : {}),
		};
	} finally {
		vcsRef.release();
	}
}

function resolveFileTargetPath(baseFolder: TypedPath, rawPath: string): TypedPath {
	if (rawPath.startsWith("/") || /^[A-Za-z]:[/\\]/.test(rawPath) || rawPath.startsWith("\\\\")) {
		return rawPath as TypedPath;
	}
	const joined = appendedPath(baseFolder, rawPath);
	if (joined !== undefined) return joined;
	const sep = baseFolder.includes("\\") ? "\\" : "/";
	const trimmedBase = baseFolder.endsWith(sep) ? baseFolder.slice(0, -1) : baseFolder;
	return `${trimmedBase}${sep}${rawPath}` as TypedPath;
}

const LANGUAGE_BY_EXTENSION: Readonly<Record<string, string>> = {
	ts: "typescript",
	tsx: "tsx",
	mts: "typescript",
	cts: "typescript",
	js: "javascript",
	jsx: "jsx",
	mjs: "javascript",
	cjs: "javascript",
	odin: "odin",
	rs: "rust",
	swift: "swift",
	cs: "csharp",
	go: "go",
	py: "python",
	rb: "ruby",
	java: "java",
	kt: "kotlin",
	c: "c",
	h: "c",
	cpp: "cpp",
	cc: "cpp",
	cxx: "cpp",
	hpp: "cpp",
	mm: "objective-cpp",
	m: "objective-c",
	json: "json",
	jsonc: "jsonc",
	md: "markdown",
	markdown: "markdown",
	yaml: "yaml",
	yml: "yaml",
	toml: "toml",
	xml: "xml",
	html: "html",
	htm: "html",
	css: "css",
	scss: "scss",
	sql: "sql",
	sh: "shell",
	bash: "shell",
	zsh: "shell",
	ps1: "powershell",
	dockerfile: "dockerfile",
	txt: "plaintext",
};

/** Infers a syntax-highlighting language token from a file path's basename/extension. */
export function inferLanguageFromPath(filePath: string): string | undefined {
	const base = filePath.split(/[/\\]/).at(-1) ?? filePath;
	const lowerBase = base.toLowerCase();
	if (lowerBase === "dockerfile") return "dockerfile";
	if (lowerBase === "makefile") return "makefile";
	const dot = lowerBase.lastIndexOf(".");
	if (dot <= 0 || dot === lowerBase.length - 1) return undefined;
	return LANGUAGE_BY_EXTENSION[lowerBase.slice(dot + 1)];
}

/** Truncates `text` to at most `maxBytes` UTF-8 bytes without splitting a UTF-16 surrogate pair. */
export function truncateUtf8(text: string, maxBytes: number): string {
	if (maxBytes <= 0) return "";
	if (Buffer.byteLength(text, "utf8") <= maxBytes) return text;
	let lo = 0;
	let hi = text.length;
	while (lo < hi) {
		const mid = (lo + hi + 1) >> 1;
		if (Buffer.byteLength(text.slice(0, mid), "utf8") <= maxBytes) {
			lo = mid;
		} else {
			hi = mid - 1;
		}
	}
	let cut = lo;
	// Avoid leaving a dangling high surrogate at the cut boundary.
	if (cut > 0) {
		const code = text.charCodeAt(cut - 1);
		if (code >= 0xd800 && code <= 0xdbff) cut--;
	}
	return text.slice(0, cut);
}

async function resolveUsableMachinesForSession(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	session: SessionId,
): Promise<MachineId[]> {
	const machinesRef = await ctx.get(Machines, { workspace: session });
	try {
		const mWatch = await machinesRef.machines.watch(callCtx);
		const usable = mWatch.value.rows.filter((r) => r.access === "use").map((r) => r.machine);
		void mWatch.stop();
		return usable;
	} finally {
		machinesRef.release();
	}
}

async function assertPrincipalCanUseMachine(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	deps: ChordServerDeps,
	session: SessionId,
	machine: MachineId,
): Promise<void> {
	if (ctx.principal === undefined || ctx.principal.kind !== "person") {
		throw forbidden("A signed-in person is required to manage session terminals.");
	}
	if (typeof deps.things.answerOf !== "function") return;
	const caller = callerOfPrincipal(ctx.principal);
	const answer = await machineAnswer(deps.things, session, machine, caller, callCtx);
	checkMachine(machine, caller, answer);
}

async function callTerminalsCreate(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["terminals.create"],
	deps: ChordServerDeps,
	knownRootId: WorkspaceId | undefined,
	shared: BackendSharedState,
): Promise<CallResultMap["terminals.create"]> {
	const session = asSessionId(params.session);
	const usableMachines = await resolveUsableMachinesForSession(ctx, callCtx, session);
	const location = await resolveSessionLocation(ctx, callCtx, session);

	const preferredMachine =
		location !== null && usableMachines.includes(location.machine) ? location.machine : usableMachines[0];
	if (preferredMachine === undefined) {
		throw new ChordError({
			code: "unavailable",
			message: `No usable machine is available to open a terminal in session ${session}.`,
		});
	}

	await assertPrincipalCanUseMachine(ctx, callCtx, deps, session, preferredMachine);

	const keep = deps.machineKeep();
	if (keep === undefined) {
		throw new ChordError({ code: "unavailable", message: "Machine connections are not available." });
	}
	const host = await reachMachine(deps.things, keep, session, preferredMachine, callCtx);
	if (host?.terminals === undefined) {
		throw new ChordError({
			code: "unavailable",
			message: "Target machine does not support kept terminals.",
		});
	}

	const piId = knownRootId ?? (await deps.things.pi({}, callCtx));
	const scope = `pi.terminals.kept:${piId}`;
	let maxNumber = 0;
	try {
		const existing = await host.terminals.list(scope);
		for (const entry of existing) {
			const parsed = parseKeptTerminalTag(entry.tag);
			if (parsed !== undefined && parsed.session === session && parsed.number > maxNumber) {
				maxNumber = parsed.number;
			}
		}
	} catch {
		// Fall back to numbering from 1 if list fails transiently.
	}

	const number = maxNumber + 1;
	const terminal = uuidv7() as TerminalId;
	const rawTitle = params.title?.trim() ?? "";
	const cwd = location !== null && location.machine === preferredMachine ? location.folder : host.home;

	const remote = await host.terminals.open({
		cwd,
		env: { TERM: "xterm-256color", COLORTERM: "truecolor" },
		cols: 120,
		rows: 36,
		keep: {
			scope,
			tag: {
				owner: { kind: "session", session },
				terminal,
				number,
				name: rawTitle,
				folder: cwd,
			},
		},
		onData: () => {},
	});
	remote.detach();

	for (const refresh of shared.terminalRefreshers.get(session) ?? []) refresh();

	const title = rawTitle !== "" ? rawTitle : `Terminal ${number}`;
	return { id: terminal, title };
}

async function callTerminalsClose(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["terminals.close"],
	deps: ChordServerDeps,
	knownRootId: WorkspaceId | undefined,
	shared: BackendSharedState,
): Promise<CallResultMap["terminals.close"]> {
	const session = asSessionId(params.session);
	if (checkValue(TerminalId, params.terminal) !== undefined) {
		throw invalid("args", `Invalid terminal identifier: ${params.terminal}`);
	}

	const usableMachines = await resolveUsableMachinesForSession(ctx, callCtx, session);
	const keep = deps.machineKeep();
	if (keep === undefined) {
		throw new ChordError({ code: "unavailable", message: "Machine connections are not available." });
	}

	const piId = knownRootId ?? (await deps.things.pi({}, callCtx));
	const scope = `pi.terminals.kept:${piId}`;

	for (const machine of usableMachines) {
		await assertPrincipalCanUseMachine(ctx, callCtx, deps, session, machine);
		const host = await reachMachine(deps.things, keep, session, machine, callCtx);
		if (host?.terminals === undefined) continue;
		const kept = await host.terminals.list(scope);
		const match = kept.find((entry) => {
			const parsed = parseKeptTerminalTag(entry.tag);
			return parsed !== undefined && parsed.session === session && parsed.terminal === params.terminal;
		});
		if (match !== undefined) {
			await host.terminals.close(scope, match.id);
			for (const refresh of shared.terminalRefreshers.get(session) ?? []) refresh();
			return { ok: true };
		}
	}

	throw invalid("args", `Terminal ${params.terminal} was not found in session ${session}.`);
}

function formatSwitchRefusal(refusal: SwitchRefusal): string {
	switch (refusal.kind) {
		case "also": {
			const parts: string[] = [];
			if (refusal.on.length > 0) parts.push(`turn on ${refusal.on.join(", ")}`);
			if (refusal.off.length > 0) parts.push(`turn off ${refusal.off.join(", ")}`);
			return parts.length > 0
				? `Also requires: ${parts.join("; ")}`
				: "Requires switching dependent plugins together";
		}
		case "blocked": {
			const via = refusal.through.length > 0 ? ` via ${refusal.through.join(" -> ")}` : "";
			return `Blocked by ${refusal.plugin}${via} (${refusal.reason.kind})`;
		}
		case "required":
			return `${refusal.plugin} is required (${refusal.why.kind})`;
		case "locked":
			return `${refusal.plugin} is locked (${refusal.by.kind})`;
		case "unknown":
			return `Unknown plugin ${refusal.name}: ${refusal.why}`;
		case "identity":
			return `${refusal.plugin}: ${refusal.words}`;
	}
}

function formatApplyRecordFailure(record: ApplyRecord): string {
	if (record.stopped !== null) {
		const details = record.stopped.lines
			.filter((l) => l.trim() !== "")
			.slice(0, 3)
			.join("; ");
		return details !== ""
			? `Apply stopped at ${record.stopped.step}: ${details}`
			: `Apply stopped at ${record.stopped.step}.`;
	}
	for (const step of record.steps) {
		for (const host of step.hosts) {
			if (host.kind === "failed") {
				const details = host.lines
					.filter((l) => l.trim() !== "")
					.slice(0, 3)
					.join("; ");
				return details !== "" ? `Apply failed on ${host.host}: ${details}` : `Apply failed on ${host.host}.`;
			}
			if (host.kind === "reloaded" && host.failed.length > 0) {
				const summary = host.failed
					.map((f) => (f.lines[0] !== undefined ? `${f.plugin}: ${f.lines[0]}` : f.plugin))
					.slice(0, 3)
					.join("; ");
				return `Apply failed on ${host.host}: ${summary}`;
			}
		}
	}
	return "Apply failed.";
}

async function callSettingsTogglePlugin(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
	params: CallParamsMap["settings.toggle_plugin"],
): Promise<CallResultMap["settings.toggle_plugin"]> {
	if (ctx.principal?.kind !== "person") {
		throw forbidden("Only the Pi owner may toggle plugins.");
	}
	// `ControlPlugins` enforces owner-only admission (`admitOwner`), throwing `forbidden` for non-owners.
	const controlRef = await ctx.get(ControlPlugins, {});
	try {
		const answer = await controlRef.switch({ plugins: [params.id], on: params.enabled }, callCtx);
		if (answer.kind === "refused") {
			const first = answer.refusals[0];
			const details =
				answer.refusals.length > 0
					? answer.refusals.map(formatSwitchRefusal).join("; ")
					: `Plugin switch refused for ${params.id}.`;
			if (
				first !== undefined &&
				(first.kind === "required" || first.kind === "locked" || first.kind === "blocked")
			) {
				throw forbidden(details);
			}
			throw invalid("args", details);
		}
		const pendingApply = typeof controlRef.toApply?.value === "number" ? controlRef.toApply.value : undefined;
		return {
			ok: true,
			...(pendingApply !== undefined ? { pendingApply } : {}),
		};
	} finally {
		controlRef.release();
	}
}

async function callSettingsApplyPlugins(
	ctx: Ctx<PiRoamPrincipal>,
	callCtx: Context,
): Promise<CallResultMap["settings.apply_plugins"]> {
	if (ctx.principal?.kind !== "person") {
		throw forbidden("Only the Pi owner may apply plugin changes.");
	}
	// `ControlPlugins` enforces owner-only admission (`admitOwner`), throwing `forbidden` for non-owners.
	const controlRef = await ctx.get(ControlPlugins, {});
	let lastApplyWatch: Awaited<ReturnType<typeof controlRef.lastApply.watch>> | undefined;
	try {
		let latestRecord: ApplyRecord | null = null;
		let targetSeq: number | undefined;
		let waitResolve: (() => void) | undefined;

		if (controlRef.lastApply !== undefined && typeof controlRef.lastApply.watch === "function") {
			lastApplyWatch = await controlRef.lastApply.watch(callCtx);
			latestRecord = lastApplyWatch.value;
			lastApplyWatch.start(async (call) => {
				if (call.kind === "failed") {
					const done = waitResolve;
					waitResolve = undefined;
					done?.();
					return;
				}
				latestRecord = call.value;
				if (targetSeq !== undefined && latestRecord !== null && latestRecord.seq >= targetSeq) {
					const done = waitResolve;
					waitResolve = undefined;
					done?.();
				}
			});
		}

		const applied = await controlRef.apply({}, callCtx);
		targetSeq = applied.seq;

		if (
			lastApplyWatch !== undefined &&
			(latestRecord === null || latestRecord.seq < targetSeq) &&
			!callCtx.abortSignal?.aborted
		) {
			await new Promise<void>((resolve) => {
				let settled = false;
				const finish = (): void => {
					if (settled) return;
					settled = true;
					waitResolve = undefined;
					clearTimeout(timer);
					callCtx.abortSignal?.removeEventListener("abort", finish);
					resolve();
				};
				waitResolve = finish;
				const timer = setTimeout(finish, 5_000);
				timer.unref?.();
				callCtx.abortSignal?.addEventListener("abort", finish, { once: true });
				if (lastApplyWatch?.closed !== undefined) {
					void lastApplyWatch.closed.then(finish);
				}
			});
		}

		// The apply itself ran, but only its record says how it went: without one, claim neither success nor failure.
		if (latestRecord === null || latestRecord.seq < applied.seq) {
			throw new ChordError({
				code: "unavailable",
				message: "The apply ran, but its outcome could not be read. Check the plugin list.",
			});
		}
		if (recordFailed(latestRecord)) {
			throw new ChordError({ code: "unavailable", message: formatApplyRecordFailure(latestRecord) });
		}
		return {
			ok: true,
			...(latestRecord.restartNeeded.length > 0 ? { restartNeeded: true as const } : {}),
		};
	} finally {
		if (lastApplyWatch !== undefined) void lastApplyWatch.stop();
		controlRef.release();
	}
}

function buildApproveAnswer(view: RequestView, note: string | undefined): JsonObject {
	if (view.type !== Question.name) {
		throw new ChordError({
			code: "unavailable",
			message: `Approving "${view.type}" requests is not supported here; handle this request in Classic mode.`,
		});
	}

	const input =
		typeof view.input === "object" && view.input !== null && !Array.isArray(view.input)
			? (view.input as Record<string, unknown>)
			: {};

	const choices = Array.isArray(input.choices)
		? input.choices.filter((c): c is string => typeof c === "string")
		: undefined;

	if (choices !== undefined && choices.length > 0) {
		if (note === undefined || !choices.includes(note)) {
			throw invalid("args", "Question answer must match one of the offered choices.");
		}
		if (note.length < 1 || note.length > 4000) {
			throw invalid("args", "Question answer length must be between 1 and 4000 characters.");
		}
		return { text: note };
	}

	if (note === undefined || note.trim() === "") {
		throw invalid("args", "Question answer text is required.");
	}
	if (note.length > 4000) {
		throw invalid("args", "Question answer text must be at most 4000 characters.");
	}
	return { text: note };
}
