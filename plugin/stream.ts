// Live `/x/clickpm.odin/stream` session controller and upstream Chord contract adapter.
// Strictly executes every subscription and RPC call under `ctx.principal` and releases all watches
// and Chord references on `unsub`, replacement `sub`, or WebSocket `close`.

import {
	ArchivedList,
	type ArchivedRow,
	type ChildRow,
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
	type P4Principal,
	PI_WORKSPACE,
	Question,
	type Reference,
	Request,
	type RequestId,
	RequestInbox,
	type RequestView,
	SessionId,
	sessionOf,
	type ThingOrWorkspaceId,
	ThingsList,
	type TypedPath,
	uuidv7,
	Workspace,
	type WorkspaceId,
	withAbortSignal,
	withTicks,
} from "@earendil-works/p4/v1";
import { CodingApp, Project } from "@earendil-works/p4/v1/coding";
import { ControlPlugins } from "@earendil-works/p4/v1/control";
import { type MachineId, Machines } from "@earendil-works/p4/v1/environments";
import { Files, type FolderEntry, FolderListing } from "@earendil-works/p4/v1/files";
import {
	type ConversationKey,
	INPUT_ENTRY,
	inputAuthor,
	type Location,
	type ModelChoice,
	saidParts,
} from "@earendil-works/p4/v1/harness";
import { SessionModels } from "@earendil-works/p4/v1/providers";
import type { AssistantMessage, EntryRecord, LiveState, Things } from "@earendil-works/p4/v1/server";
import { type MachineKeep, reachMachine } from "@earendil-works/p4/v1/server/environments";
import { nearestDefaults } from "@earendil-works/p4/v1/server/sessions";
import {
	AgentConversation,
	AgentKind,
	type ChatData,
	ChatEntry,
	ReadAt,
	ROOT_MAIN,
	type SendTo,
	type SessionSummary,
	SessionWorkspace,
	type WhenBusy,
} from "@earendil-works/p4/v1/sessions";
import { TerminalId } from "@earendil-works/p4/v1/terminals";
import { Vcs } from "@earendil-works/p4/v1/vcs";
import type { ConversationView } from "@earendil-works/p4/v1/web";
import {
	type CallMethod,
	type CallParamsMap,
	type CallResultMap,
	diffInboxSnapshot,
	diffSessionsSnapshot,
	diffTerminalsSnapshot,
	diffTranscriptSnapshot,
	errorFrameFromThrown,
	type FilesTreeSnap,
	type FileTreeEntry,
	type GitChangedFile,
	type GitStatusSnap,
	type InboxItem,
	type InboxListSnap,
	makeErrorFrame,
	P4_TARGET_RANGE,
	PROTOCOL_VERSION,
	parseClientFrame,
	type RunKind,
	type ServerFrame,
	type SessionProject,
	type SessionRow,
	type SessionsListSnap,
	type SettingsOverviewSnap,
	type SettingsThing,
	type StreamOp,
	type TerminalListItem,
	type TerminalsListSnap,
	type TopicName,
	type TopicParamsMap,
	type TopicSnapMap,
	type TranscriptEntriesSnap,
	type TranscriptEntry,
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
	hello(signal: AbortSignal): Promise<{ readonly piName: string; readonly rootWorkspace: string }>;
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
const TERMINALS_POLL_MS = 5_000;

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
		const { piName, rootWorkspace } = await backend.hello(connAbort.signal);
		if (closed || socket.readyState !== socket.OPEN) return;
		sendFrame({
			kind: "hello",
			v: PROTOCOL_VERSION,
			p4: P4_TARGET_RANGE,
			piName,
			rootWorkspace,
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
	readonly serverCtx: () => Ctx<P4Principal> | undefined;
	readonly machineKeep: () => MachineKeep | undefined;
	readonly fallbackPiName: () => string;
};

/**
 * Creates the production `StreamBackend` bound to the WebSocket upgrade's `ctx` (`ctx.principal`).
 * Every workspace, transcript, inbox, file, VCS, terminal, and settings access runs as `ctx.principal`.
 */
export function createChordStreamBackend(ctx: Ctx<P4Principal>, deps: ChordServerDeps): StreamBackend {
	let cachedRootId: WorkspaceId | undefined;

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
			return { piName, rootWorkspace };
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
					return subscribeInboxList(ctx, subCtx, emitter as SubscriptionEmitter<"inbox.list">);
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
						params as TopicParamsMap["git.status"],
						emitter as SubscriptionEmitter<"git.status">,
					);
				case "terminals.list":
					return subscribeTerminalsList(
						ctx,
						subCtx,
						params as TopicParamsMap["terminals.list"],
						deps,
						cachedRootId,
						emitter as SubscriptionEmitter<"terminals.list">,
					);
				case "settings.overview":
					return subscribeSettingsOverview(ctx, subCtx, emitter as SubscriptionEmitter<"settings.overview">);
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
	ctx: Ctx<P4Principal>,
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
	ctx: Ctx<P4Principal>,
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

		let currentSnap = buildTranscriptSnapshot(session, conversation, viewWatch.value as ConversationView | null);
		emitter.emitSnap(currentSnap);

		viewWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			const nextSnap = buildTranscriptSnapshot(session, conversation, call.value as ConversationView | null);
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
 * `docs/protocol.md` §2.3's `TranscriptEntriesSnap`.
 * Assistant streaming partials in `pi.live.generation.message` share deterministic IDs (`msg_<timestamp>`)
 * with their committed `pi.assistant` entries so `diffTranscriptSnapshot` emits `append_thinking` and
 * `append_text` token deltas and transitions seamlessly on commit.
 */
export function buildTranscriptSnapshot(
	session: string,
	conversation: string,
	view: ConversationView | null | undefined,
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
				entries.push({
					id: `entry_${record.id}`,
					role: "user",
					text: parsed.text,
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

	return { session, conversation, run, entries };
}

function mapLiveRunState(live: LiveState | undefined): RunKind {
	if (live?.run !== undefined) return "busy";
	if (live?.runFailure !== undefined) {
		return live.runFailure.reason === "aborted" ? "stopped" : "failed";
	}
	return "idle";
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
	ctx: Ctx<P4Principal>,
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

// ---------------------------------------------------------------------------
// 3. `inbox.list`
// ---------------------------------------------------------------------------

async function subscribeInboxList(
	ctx: Ctx<P4Principal>,
	subCtx: Context,
	emitter: SubscriptionEmitter<"inbox.list">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		let inboxRef: Reference<typeof RequestInbox>;
		try {
			inboxRef = await ctx.get(RequestInbox, {});
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				emitter.emitSnap({ waiting: [], unreadCount: 0 });
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(inboxRef);

		const readInbox = async (): Promise<InboxListSnap> => {
			const [unreadCount, page] = await Promise.all([
				inboxRef.count({}, subCtx),
				inboxRef.actionablePage({ limit: 100 }, subCtx),
			]);
			return {
				waiting: page.rows.map(mapRequestViewToInboxItem),
				unreadCount,
			};
		};

		const revWatch = await inboxRef.revision.watch(subCtx);
		bag.addWatch(revWatch);

		let currentSnap = await readInbox();
		emitter.emitSnap(currentSnap);

		revWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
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
		});

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

function mapRequestViewToInboxItem(row: RequestView): InboxItem {
	const title = typeof row.title === "string" && row.title !== "" ? row.title : row.description || row.type;
	const summaryCandidate = row.why !== "" && row.why !== title ? row.why : row.description;
	return {
		id: row.request,
		sessionId: row.conversation?.session ?? row.workspace,
		sessionTitle: row.place,
		kind: row.type,
		title,
		...(summaryCandidate !== "" && summaryCandidate !== title ? { summary: summaryCandidate } : {}),
		createdAt: row.raisedAt,
	};
}

// ---------------------------------------------------------------------------
// 4. `files.tree`
// ---------------------------------------------------------------------------

async function resolveSessionLocation(
	ctx: Ctx<P4Principal>,
	subCtx: Context,
	session: SessionId,
): Promise<Location | null> {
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
					if (agentRef.location.value !== null) return agentRef.location.value;
					const convWatch = await agentRef.conversations.watch(subCtx);
					const convLoc = convWatch.value.rows.find((c) => c.location !== null)?.location ?? null;
					void convWatch.stop();
					if (convLoc !== null) return convLoc;
				} finally {
					agentRef.release();
				}
			}
		}
	} catch {
		// Fall through to machine home discovery.
	} finally {
		thingsListRef?.release();
	}

	// Fallback: first usable machine's home folder in this session.
	let machinesRef: Reference<typeof Machines> | undefined;
	try {
		machinesRef = await ctx.get(Machines, { workspace: session });
		const mWatch = await machinesRef.machines.watch(subCtx);
		const usable = mWatch.value.rows.find((r) => r.usable);
		void mWatch.stop();
		if (usable === undefined) return null;
		const filesRef = await ctx.get(Files, { workspace: session, machine: usable.machine });
		try {
			const homeWatch = await filesRef.home.watch(subCtx);
			const home = homeWatch.value;
			void homeWatch.stop();
			return home.kind === "found" ? { machine: usable.machine, folder: home.home } : null;
		} finally {
			filesRef.release();
		}
	} catch {
		return null;
	} finally {
		machinesRef?.release();
	}
}

async function subscribeFilesTree(
	ctx: Ctx<P4Principal>,
	subCtx: Context,
	subId: string,
	params: TopicParamsMap["files.tree"],
	emitter: SubscriptionEmitter<"files.tree">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		const location = await resolveSessionLocation(ctx, subCtx, session);
		if (location === null) {
			emitter.emitSnap({ session, path: params.path ?? "", entries: [] });
			return bag.dispose;
		}
		const targetPath = (params.path ?? location.folder) as TypedPath;

		let listingRef: Reference<typeof FolderListing>;
		try {
			listingRef = await ctx.get(FolderListing, {
				workspace: session,
				machine: location.machine,
				path: targetPath,
				folders: false,
				hidden: false,
				screen: `odin:${subId}`,
			});
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				emitter.emitSnap({ session, path: targetPath, entries: [] });
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(listingRef);

		const entriesWatch = await listingRef.entries.watch(subCtx);
		bag.addWatch(entriesWatch);
		const statusWatch = await listingRef.status.watch(subCtx);
		bag.addWatch(statusWatch);

		// Wait briefly if the machine daemon is still completing its initial directory read.
		if (statusWatch.value.kind === "reading") {
			await waitForInitialFolderRead(statusWatch, subCtx);
		} else {
			statusWatch.start(async () => {});
		}

		let currentEntries = entriesWatch.value.rows.map(mapFolderEntry);
		const initialSnap: FilesTreeSnap = { session, path: targetPath, entries: currentEntries };
		emitter.emitSnap(initialSnap);

		entriesWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			const nextEntries = call.value.rows.map(mapFolderEntry);
			if (sameFileEntries(currentEntries, nextEntries)) return;
			currentEntries = nextEntries;
			emitter.emitOps([{ op: "replace_tree", path: targetPath, entries: nextEntries }]);
		});

		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
	}
}

type StatusWatchLike = {
	start(
		listener: (
			call: { readonly kind: "value"; readonly value: { readonly kind: string } } | { readonly kind: "failed" },
		) => Promise<void>,
	): void;
};

function waitForInitialFolderRead(statusWatch: StatusWatchLike, subCtx: Context): Promise<void> {
	return new Promise<void>((resolve) => {
		let settled = false;
		const finish = (): void => {
			if (settled) return;
			settled = true;
			clearTimeout(timer);
			subCtx.abortSignal?.removeEventListener("abort", finish);
			resolve();
		};
		const timer = setTimeout(finish, 1_500);
		timer.unref?.();
		subCtx.abortSignal?.addEventListener("abort", finish, { once: true });
		statusWatch.start(async (call) => {
			if (call.kind !== "value" || call.value.kind !== "reading") finish();
		});
	});
}

function mapFolderEntry(entry: FolderEntry): FileTreeEntry {
	const kind: "file" | "dir" = entry.kind === "directory" || entry.bucket === 0 ? "dir" : "file";
	return {
		name: entry.name,
		path: entry.path,
		kind,
		...(kind === "file" ? { size: entry.size } : {}),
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
				item.size === b[idx]!.size,
		)
	);
}

// ---------------------------------------------------------------------------
// 5. `git.status`
// ---------------------------------------------------------------------------

async function subscribeGitStatus(
	ctx: Ctx<P4Principal>,
	subCtx: Context,
	params: TopicParamsMap["git.status"],
	emitter: SubscriptionEmitter<"git.status">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		const session = asSessionId(params.session);
		const emptySnap: GitStatusSnap = { session, changedFiles: [] };

		let vcsRef: Reference<typeof Vcs>;
		try {
			vcsRef = await ctx.get(Vcs, { session });
		} catch (error) {
			if (isExpectedUnavailable(error)) {
				emitter.emitSnap(emptySnap);
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(vcsRef);

		const readGitStatus = async (): Promise<GitStatusSnap> => {
			const location = await resolveSessionLocation(ctx, subCtx, session);
			if (location === null) return emptySnap;
			try {
				const stackRead = await vcsRef.stack({ at: location }, subCtx);
				if (stackRead.kind === "none") return emptySnap;
				const { stack } = stackRead;
				const branch = stack.branch !== "" ? stack.branch : undefined;
				const baseBranch = stack.base !== null ? stack.base.name : undefined;
				const newest = stack.revisions[0];
				const oldest = stack.revisions.at(-1);
				if (newest === undefined || oldest === undefined) {
					return {
						session,
						...(branch !== undefined ? { branch } : {}),
						...(baseBranch !== undefined ? { baseBranch } : {}),
						changedFiles: [],
					};
				}
				const changed = await vcsRef.files(
					{ at: location, range: { from: oldest.revision, to: newest.revision } },
					subCtx,
				);
				const changedFiles: GitChangedFile[] = changed.files.map((file) => ({
					path: file.path,
					status: file.status,
					additions: file.additions,
					deletions: file.deletions,
				}));
				return {
					session,
					...(branch !== undefined ? { branch } : {}),
					...(baseBranch !== undefined ? { baseBranch } : {}),
					changedFiles,
				};
			} catch (error) {
				if (isExpectedUnavailable(error)) return emptySnap;
				throw error;
			}
		};

		let currentSnap = await readGitStatus();
		emitter.emitSnap(currentSnap);

		// Refresh git status whenever the session's workspace activity advances (a turn or tool round settles).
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
						const nextSnap = await readGitStatus();
						if (bag.closed || sameGitSnap(currentSnap, nextSnap)) return;
						currentSnap = nextSnap;
						emitter.emitOps([
							{
								op: "replace_git",
								...(nextSnap.branch !== undefined ? { branch: nextSnap.branch } : {}),
								...(nextSnap.baseBranch !== undefined ? { baseBranch: nextSnap.baseBranch } : {}),
								changedFiles: nextSnap.changedFiles,
							},
						]);
					} catch {
						// Transient machine/git error leaves the last known status intact.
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

function sameGitSnap(a: GitStatusSnap, b: GitStatusSnap): boolean {
	return (
		a.branch === b.branch &&
		a.baseBranch === b.baseBranch &&
		a.changedFiles.length === b.changedFiles.length &&
		a.changedFiles.every(
			(file, idx) =>
				file.path === b.changedFiles[idx]!.path &&
				file.status === b.changedFiles[idx]!.status &&
				file.additions === b.changedFiles[idx]!.additions &&
				file.deletions === b.changedFiles[idx]!.deletions,
		)
	);
}

// ---------------------------------------------------------------------------
// 6. `terminals.list`
// ---------------------------------------------------------------------------

async function subscribeTerminalsList(
	ctx: Ctx<P4Principal>,
	subCtx: Context,
	params: TopicParamsMap["terminals.list"],
	deps: ChordServerDeps,
	knownRootId: WorkspaceId | undefined,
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
				emitter.emitSnap({ session, rows: [] });
				return bag.dispose;
			}
			throw error;
		}
		bag.addRef(machinesRef);

		const machinesWatch = await machinesRef.machines.watch(subCtx);
		bag.addWatch(machinesWatch);

		let usableMachines: MachineId[] = machinesWatch.value.rows.filter((r) => r.usable).map((r) => r.machine);

		const readTerminals = async (): Promise<TerminalsListSnap> => {
			const keep = deps.machineKeep();
			if (keep === undefined || usableMachines.length === 0) return { session, rows: [] };
			const piId = knownRootId ?? (await deps.things.pi({}, subCtx));
			const scope = `pi.terminals.kept:${piId}`;
			const rows: TerminalListItem[] = [];
			const seen = new Set<string>();
			for (const machine of usableMachines) {
				try {
					const host = await reachMachine(deps.things, keep, session, machine, subCtx);
					if (host?.terminals === undefined) continue;
					const kept = await host.terminals.list(scope);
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

		machinesWatch.start(async (call) => {
			if (bag.closed || call.kind !== "value") return;
			usableMachines = call.value.rows.filter((r) => r.usable).map((r) => r.machine);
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
// 7. `settings.overview`
// ---------------------------------------------------------------------------

async function subscribeSettingsOverview(
	ctx: Ctx<P4Principal>,
	subCtx: Context,
	emitter: SubscriptionEmitter<"settings.overview">,
): Promise<() => void> {
	const bag = new DisposerBag();
	try {
		let things: readonly SettingsThing[] = [];
		let pluginsCount: number | undefined;
		let pendingApply: number | undefined;
		let initialEmitted = false;

		const currentOverview = (): SettingsOverviewSnap => ({
			...(pluginsCount !== undefined ? { pluginsCount } : {}),
			...(pendingApply !== undefined ? { pendingApply } : {}),
			things,
		});

		const publish = (): void => {
			if (!initialEmitted || bag.closed) return;
			const snap = currentOverview();
			emitter.emitOps([
				{
					op: "replace_settings",
					...(snap.pluginsCount !== undefined ? { pluginsCount: snap.pluginsCount } : {}),
					...(snap.pendingApply !== undefined ? { pendingApply: snap.pendingApply } : {}),
					things: snap.things,
				},
			]);
		};

		try {
			const managedRef = await ctx.get(ManagedThingsList, {
				workspace: PI_WORKSPACE,
				kind: "" as KindName,
				from: "",
			});
			bag.addRef(managedRef);
			const listWatch = await managedRef.list.watch(subCtx);
			bag.addWatch(listWatch);
			const mapRows = (rows: typeof listWatch.value.rows): SettingsThing[] =>
				rows.map((row) => ({
					id: row.thing,
					kind: row.kind,
					title: row.name !== "" ? row.name : row.kind,
					enabled: !row.hidden && row.available && row.blocked === null,
				}));
			things = mapRows(listWatch.value.rows);
			listWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
				things = mapRows(call.value.rows);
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
			pluginsCount = pluginsWatch.value.rows.length;
			pendingApply = toApplyWatch.value;

			pluginsWatch.start(async (call) => {
				if (bag.closed || call.kind !== "value") return;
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
		return bag.dispose;
	} catch (error) {
		bag.dispose();
		throw error;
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
	ctx: Ctx<P4Principal>,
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
		await sender.submit(
			{
				parts: [params.text],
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
	ctx: Ctx<P4Principal>,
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
		await stopper.abort(callCtx);
		return { ok: true };
	} finally {
		convRef.release();
	}
}

async function callSessionsCreate(
	ctx: Ctx<P4Principal>,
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
	ctx: Ctx<P4Principal>,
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
		const modelsRef = await sCtx.get(SessionModels, { workspace: parentId, agents: "new" });
		try {
			const workerModels = withTicks(modelsRef, "worker");
			if (workerModels === undefined) return undefined;
			const rows = await workerModels.list({}, callCtx);
			for (const providerRow of rows) {
				const first = providerRow.models[0];
				if (first !== undefined) {
					return { provider: providerRow.provider, model: first.model, thinking: "medium" };
				}
			}
		} finally {
			modelsRef.release();
		}
	} catch {
		// If no model provider is configured yet, let `SessionWorkspace` proceed with `model: null`.
	}
	return undefined;
}

async function callSessionsPin(
	ctx: Ctx<P4Principal>,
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
	ctx: Ctx<P4Principal>,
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
	ctx: Ctx<P4Principal>,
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
	ctx: Ctx<P4Principal>,
	callCtx: Context,
	params: CallParamsMap["inbox.respond"],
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
			return { ok: true };
		}

		const viewer = withTicks(reqRef, "view");
		if (viewer === undefined) {
			throw forbidden("You do not have permission to read this inbox request.");
		}
		const view = await viewer.read({}, callCtx);
		const answer = buildApproveAnswer(view, params.note);
		await responder.answer({ answer }, callCtx);
		return { ok: true };
	} finally {
		reqRef.release();
	}
}

function buildApproveAnswer(view: RequestView, note: string | undefined): JsonObject {
	const input =
		typeof view.input === "object" && view.input !== null && !Array.isArray(view.input)
			? (view.input as Record<string, unknown>)
			: {};

	if (view.type === Question.name) {
		const choices = Array.isArray(input.choices)
			? input.choices.filter((c): c is string => typeof c === "string")
			: undefined;
		if (choices !== undefined && choices.length > 0) {
			const picked = note !== undefined && choices.includes(note) ? note : choices[0]!;
			return { text: picked };
		}
		return { text: note !== undefined && note.trim() !== "" ? note.trim() : "Approved" };
	}

	if (view.type === "pi.things.role") {
		return {
			workspace: view.workspace,
			role: typeof input.role === "string" ? input.role : "participant",
		};
	}

	if (view.type === "pi.things.make") {
		const prefill =
			typeof input.prefill === "object" && input.prefill !== null
				? (input.prefill as Record<string, unknown>)
				: undefined;
		const kind =
			typeof prefill?.kind === "string"
				? prefill.kind
				: typeof input.kind === "string"
					? input.kind
					: "pi.things.thing";
		const name =
			note !== undefined && note.trim() !== ""
				? note.trim()
				: typeof prefill?.name === "string" && prefill.name !== ""
					? prefill.name
					: String(kind);
		return { kind, name };
	}

	// Default empty-object acknowledgement (matches `pi.mcp.sign-in` and standard zero-field approval forms).
	return {};
}
