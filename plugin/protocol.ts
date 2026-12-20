// Wire protocol types, validators, and incremental diff builders for the Odin Data Plane v1
// (`/x/clickpm.odin/stream`), matching `docs/protocol.md` §2.1–§2.3.

import { isChordError } from "@earendil-works/p4/v1";

export const PROTOCOL_VERSION = 1;
export const P4_TARGET_RANGE = "1.10.x";

export type RunKind = "idle" | "busy" | "failed" | "stopped";

export type SessionProject = {
	readonly id: string;
	readonly name: string;
	readonly archived?: boolean;
};

export type SessionRow = {
	readonly id: string;
	readonly title: string;
	readonly projectId?: string;
	readonly projectName?: string;
	readonly pinned?: boolean;
	readonly archived?: boolean;
	readonly run: RunKind;
	readonly unread?: boolean;
	readonly updatedAt: number;
	readonly mainConversation?: string;
};

export type SessionsListSnap = {
	readonly projects: readonly SessionProject[];
	readonly rows: readonly SessionRow[];
};

export type TranscriptRole = "user" | "assistant" | "tool" | "system";

export type TranscriptEntry = {
	readonly id: string;
	readonly role: TranscriptRole;
	readonly text: string;
	readonly thinking?: string;
	readonly toolName?: string;
	readonly toolStatus?: string;
	readonly createdAt: number;
};

export type TranscriptEntriesSnap = {
	readonly session: string;
	readonly conversation: string;
	readonly run: RunKind;
	readonly entries: readonly TranscriptEntry[];
};

export type InboxItem = {
	readonly id: string;
	readonly sessionId: string;
	readonly sessionTitle: string;
	readonly kind: string;
	readonly title: string;
	readonly summary?: string;
	readonly createdAt: number;
};

export type InboxListSnap = {
	readonly waiting: readonly InboxItem[];
	readonly unreadCount: number;
};

export type FileTreeEntry = {
	readonly name: string;
	readonly path: string;
	readonly kind: "file" | "dir";
	readonly size?: number;
};

export type FilesTreeSnap = {
	readonly session: string;
	readonly path: string;
	readonly entries: readonly FileTreeEntry[];
};

export type GitChangedFile = {
	readonly path: string;
	readonly status: string;
	readonly additions?: number;
	readonly deletions?: number;
};

export type GitStatusSnap = {
	readonly session: string;
	readonly branch?: string;
	readonly baseBranch?: string;
	readonly changedFiles: readonly GitChangedFile[];
};

export type TerminalListItem = {
	readonly id: string;
	readonly title: string;
	readonly running: boolean;
};

export type TerminalsListSnap = {
	readonly session: string;
	readonly rows: readonly TerminalListItem[];
};

export type SettingsThing = {
	readonly id: string;
	readonly kind: string;
	readonly title: string;
	readonly enabled?: boolean;
};

export type SettingsOverviewSnap = {
	readonly pluginsCount?: number;
	readonly pendingApply?: number;
	readonly things: readonly SettingsThing[];
};

export type TopicSnapMap = {
	readonly "sessions.list": SessionsListSnap;
	readonly "transcript.entries": TranscriptEntriesSnap;
	readonly "inbox.list": InboxListSnap;
	readonly "files.tree": FilesTreeSnap;
	readonly "git.status": GitStatusSnap;
	readonly "terminals.list": TerminalsListSnap;
	readonly "settings.overview": SettingsOverviewSnap;
};

export type TopicName = keyof TopicSnapMap;

export type SessionsListParams = { readonly workspace?: string };
export type TranscriptEntriesParams = { readonly session: string; readonly conversation?: string };
export type InboxListParams = Record<string, never>;
export type FilesTreeParams = { readonly session: string; readonly path?: string };
export type GitStatusParams = { readonly session: string };
export type TerminalsListParams = { readonly session: string };
export type SettingsOverviewParams = Record<string, never>;

export type TopicParamsMap = {
	readonly "sessions.list": SessionsListParams;
	readonly "transcript.entries": TranscriptEntriesParams;
	readonly "inbox.list": InboxListParams;
	readonly "files.tree": FilesTreeParams;
	readonly "git.status": GitStatusParams;
	readonly "terminals.list": TerminalsListParams;
	readonly "settings.overview": SettingsOverviewParams;
};

export type SessionsOp =
	| { readonly op: "upsert_session"; readonly row: SessionRow }
	| { readonly op: "remove_session"; readonly id: string }
	| { readonly op: "upsert_project"; readonly project: SessionProject }
	| { readonly op: "remove_project"; readonly id: string };

export type TranscriptOp =
	| { readonly op: "append_text"; readonly entryId: string; readonly delta: string }
	| { readonly op: "append_thinking"; readonly entryId: string; readonly delta: string }
	| { readonly op: "upsert_entry"; readonly entry: TranscriptEntry }
	| { readonly op: "set_run"; readonly run: RunKind };

export type InboxOp =
	| { readonly op: "upsert_inbox"; readonly item: InboxItem; readonly unreadCount: number }
	| { readonly op: "remove_inbox"; readonly id: string; readonly unreadCount: number };

export type FilesTreeOp = {
	readonly op: "replace_tree";
	readonly path: string;
	readonly entries: readonly FileTreeEntry[];
};

export type GitStatusOp = {
	readonly op: "replace_git";
	readonly branch?: string;
	readonly baseBranch?: string;
	readonly changedFiles: readonly GitChangedFile[];
};

export type TerminalsOp =
	| { readonly op: "upsert_terminal"; readonly row: TerminalListItem }
	| { readonly op: "remove_terminal"; readonly id: string };

export type SettingsOverviewOp = {
	readonly op: "replace_settings";
	readonly pluginsCount?: number;
	readonly pendingApply?: number;
	readonly things: readonly SettingsThing[];
};

export type StreamOp =
	| SessionsOp
	| TranscriptOp
	| InboxOp
	| FilesTreeOp
	| GitStatusOp
	| TerminalsOp
	| SettingsOverviewOp;

export type TranscriptSendMode = "steer" | "follow-up" | "chat";

export type CallParamsMap = {
	readonly "transcript.send": {
		readonly session: string;
		readonly text: string;
		readonly mode?: TranscriptSendMode;
	};
	readonly "transcript.stop": {
		readonly session: string;
	};
	readonly "sessions.create": {
		readonly projectId?: string;
		readonly title?: string;
		readonly text?: string;
	};
	readonly "sessions.pin": {
		readonly session: string;
		readonly pinned: boolean;
	};
	readonly "sessions.archive": {
		readonly session: string;
		readonly archived: boolean;
	};
	readonly "inbox.respond": {
		readonly id: string;
		readonly decision: "approve" | "reject";
		readonly note?: string;
	};
};

export type CallResultMap = {
	readonly "transcript.send": { readonly ok: true };
	readonly "transcript.stop": { readonly ok: true };
	readonly "sessions.create": { readonly id: string; readonly route: string };
	readonly "sessions.pin": { readonly ok: true };
	readonly "sessions.archive": { readonly ok: true };
	readonly "inbox.respond": { readonly ok: true };
};

export type CallMethod = keyof CallParamsMap;

export type HelloFrame = {
	readonly kind: "hello";
	readonly v: typeof PROTOCOL_VERSION;
	readonly p4: typeof P4_TARGET_RANGE;
	readonly piName: string;
	readonly rootWorkspace: string;
};

export type SnapFrame<T extends TopicName = TopicName> = {
	readonly kind: "snap";
	readonly subId: string;
	readonly topic: T;
	readonly data: TopicSnapMap[T];
};

export type OpsFrame = {
	readonly kind: "ops";
	readonly subId: string;
	readonly ops: readonly StreamOp[];
};

export type ResultFrame<M extends CallMethod = CallMethod> = {
	readonly kind: "result";
	readonly callId: string;
	readonly data: CallResultMap[M];
};

export type ErrorFrame = {
	readonly kind: "error";
	readonly callId?: string;
	readonly subId?: string;
	readonly code: string;
	readonly message: string;
};

export type ServerFrame = HelloFrame | SnapFrame | OpsFrame | ResultFrame | ErrorFrame;

export type ClientSubFrame = {
	readonly kind: "sub";
	readonly subId: string;
	readonly topic: TopicName;
	readonly params: TopicParamsMap[TopicName];
};

export type ClientUnsubFrame = {
	readonly kind: "unsub";
	readonly subId: string;
};

export type ClientCallFrame = {
	readonly kind: "call";
	readonly callId: string;
	readonly method: CallMethod;
	readonly params: CallParamsMap[CallMethod];
};

export type ClientFrame = ClientSubFrame | ClientUnsubFrame | ClientCallFrame;

export type ParsedClientFrame =
	| { readonly ok: true; readonly frame: ClientFrame }
	| { readonly ok: false; readonly error: ErrorFrame };

const TOPICS: ReadonlySet<string> = new Set<TopicName>([
	"sessions.list",
	"transcript.entries",
	"inbox.list",
	"files.tree",
	"git.status",
	"terminals.list",
	"settings.overview",
]);

const METHODS: ReadonlySet<string> = new Set<CallMethod>([
	"transcript.send",
	"transcript.stop",
	"sessions.create",
	"sessions.pin",
	"sessions.archive",
	"inbox.respond",
]);

function isRecord(value: unknown): value is Readonly<Record<string, unknown>> {
	return typeof value === "object" && value !== null && !Array.isArray(value);
}

function nonEmptyString(value: unknown, max = 512): string | undefined {
	return typeof value === "string" && value.length >= 1 && value.length <= max ? value : undefined;
}

function optionalString(value: unknown, max = 4096): { readonly valid: boolean; readonly value?: string } {
	if (value === undefined) return { valid: true };
	if (typeof value === "string" && value.length <= max) return { valid: true, value };
	return { valid: false };
}

export function makeErrorFrame(
	code: string,
	message: string,
	ids?: { readonly callId?: string; readonly subId?: string },
): ErrorFrame {
	return {
		kind: "error",
		...(ids?.callId !== undefined ? { callId: ids.callId } : {}),
		...(ids?.subId !== undefined ? { subId: ids.subId } : {}),
		code,
		message,
	};
}

export function errorFrameFromThrown(
	error: unknown,
	ids?: { readonly callId?: string; readonly subId?: string },
): ErrorFrame {
	if (isChordError(error)) {
		return makeErrorFrame(error.code, error.message, ids);
	}
	const message = error instanceof Error ? error.message : String(error);
	return makeErrorFrame("internal", message, ids);
}

/** Parses and validates an incoming UTF-8 JSON text frame from Odin (`sub`, `unsub`, `call`). */
export function parseClientFrame(rawText: string): ParsedClientFrame {
	let parsed: unknown;
	try {
		parsed = JSON.parse(rawText);
	} catch {
		return { ok: false, error: makeErrorFrame("invalid_json", "Client frame must be valid UTF-8 JSON.") };
	}
	if (!isRecord(parsed)) {
		return { ok: false, error: makeErrorFrame("invalid_frame", "Client frame must be a JSON object.") };
	}
	const rawCallId = nonEmptyString(parsed.callId, 200);
	const rawSubId = nonEmptyString(parsed.subId, 200);
	const ids = { callId: rawCallId, subId: rawSubId };

	switch (parsed.kind) {
		case "sub": {
			if (rawSubId === undefined) {
				return { ok: false, error: makeErrorFrame("invalid_params", "sub requires a non-empty string subId.") };
			}
			const topic = parsed.topic;
			if (typeof topic !== "string" || !TOPICS.has(topic)) {
				return {
					ok: false,
					error: makeErrorFrame("unknown_topic", `Unknown subscription topic: ${String(topic)}`, {
						subId: rawSubId,
					}),
				};
			}
			const rawParams = parsed.params === undefined ? {} : parsed.params;
			if (!isRecord(rawParams)) {
				return {
					ok: false,
					error: makeErrorFrame("invalid_params", "sub params must be an object.", { subId: rawSubId }),
				};
			}
			const validated = validateTopicParams(topic as TopicName, rawParams, rawSubId);
			if (!validated.ok) return validated;
			return {
				ok: true,
				frame: { kind: "sub", subId: rawSubId, topic: topic as TopicName, params: validated.params },
			};
		}
		case "unsub": {
			if (rawSubId === undefined) {
				return { ok: false, error: makeErrorFrame("invalid_params", "unsub requires a non-empty string subId.") };
			}
			return { ok: true, frame: { kind: "unsub", subId: rawSubId } };
		}
		case "call": {
			if (rawCallId === undefined) {
				return { ok: false, error: makeErrorFrame("invalid_params", "call requires a non-empty string callId.") };
			}
			const method = parsed.method;
			if (typeof method !== "string" || !METHODS.has(method)) {
				return {
					ok: false,
					error: makeErrorFrame("unknown_method", `Unknown call method: ${String(method)}`, {
						callId: rawCallId,
					}),
				};
			}
			const rawParams = parsed.params === undefined ? {} : parsed.params;
			if (!isRecord(rawParams)) {
				return {
					ok: false,
					error: makeErrorFrame("invalid_params", "call params must be an object.", { callId: rawCallId }),
				};
			}
			const validated = validateCallParams(method as CallMethod, rawParams, rawCallId);
			if (!validated.ok) return validated;
			return {
				ok: true,
				frame: { kind: "call", callId: rawCallId, method: method as CallMethod, params: validated.params },
			};
		}
		default:
			return {
				ok: false,
				error: makeErrorFrame(
					"invalid_frame",
					`Unsupported frame kind: ${parsed.kind === undefined ? "missing" : String(parsed.kind)}`,
					ids,
				),
			};
	}
}

function validateTopicParams(
	topic: TopicName,
	params: Readonly<Record<string, unknown>>,
	subId: string,
):
	| { readonly ok: true; readonly params: TopicParamsMap[TopicName] }
	| { readonly ok: false; readonly error: ErrorFrame } {
	const bad = (msg: string) => ({ ok: false as const, error: makeErrorFrame("invalid_params", msg, { subId }) });
	switch (topic) {
		case "sessions.list": {
			const ws = optionalString(params.workspace, 200);
			if (!ws.valid) return bad("sessions.list: workspace must be a string.");
			return { ok: true, params: ws.value === undefined ? {} : { workspace: ws.value } };
		}
		case "transcript.entries": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("transcript.entries: session is required.");
			const conv = optionalString(params.conversation, 200);
			if (!conv.valid) return bad("transcript.entries: conversation must be a string.");
			return {
				ok: true,
				params: conv.value !== undefined && conv.value !== "" ? { session, conversation: conv.value } : { session },
			};
		}
		case "inbox.list":
		case "settings.overview":
			return { ok: true, params: {} };
		case "files.tree": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("files.tree: session is required.");
			const path = optionalString(params.path, 4096);
			if (!path.valid) return bad("files.tree: path must be a string.");
			return {
				ok: true,
				params: path.value !== undefined && path.value !== "" ? { session, path: path.value } : { session },
			};
		}
		case "git.status":
		case "terminals.list": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad(`${topic}: session is required.`);
			return { ok: true, params: { session } };
		}
	}
}

function validateCallParams(
	method: CallMethod,
	params: Readonly<Record<string, unknown>>,
	callId: string,
):
	| { readonly ok: true; readonly params: CallParamsMap[CallMethod] }
	| { readonly ok: false; readonly error: ErrorFrame } {
	const bad = (msg: string) => ({ ok: false as const, error: makeErrorFrame("invalid_params", msg, { callId }) });
	switch (method) {
		case "transcript.send": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("transcript.send: session is required.");
			if (typeof params.text !== "string" || params.text.trim() === "" || params.text.length > 1_000_000) {
				return bad("transcript.send: text must be a non-blank string.");
			}
			const mode = params.mode;
			if (mode !== undefined && mode !== "steer" && mode !== "follow-up" && mode !== "chat") {
				return bad('transcript.send: mode must be "steer", "follow-up", or "chat".');
			}
			return {
				ok: true,
				params: mode === undefined ? { session, text: params.text } : { session, text: params.text, mode },
			};
		}
		case "transcript.stop": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("transcript.stop: session is required.");
			return { ok: true, params: { session } };
		}
		case "sessions.create": {
			const projectId = optionalString(params.projectId, 200);
			const title = optionalString(params.title, 200);
			const text = optionalString(params.text, 1_000_000);
			if (!projectId.valid || !title.valid || !text.valid) {
				return bad("sessions.create: projectId, title, and text must be strings when provided.");
			}
			return {
				ok: true,
				params: {
					...(projectId.value !== undefined && projectId.value !== "" ? { projectId: projectId.value } : {}),
					...(title.value !== undefined && title.value.trim() !== "" ? { title: title.value.trim() } : {}),
					...(text.value !== undefined && text.value.trim() !== "" ? { text: text.value } : {}),
				},
			};
		}
		case "sessions.pin": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined || typeof params.pinned !== "boolean") {
				return bad("sessions.pin: session (string) and pinned (boolean) are required.");
			}
			return { ok: true, params: { session, pinned: params.pinned } };
		}
		case "sessions.archive": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined || typeof params.archived !== "boolean") {
				return bad("sessions.archive: session (string) and archived (boolean) are required.");
			}
			return { ok: true, params: { session, archived: params.archived } };
		}
		case "inbox.respond": {
			const id = nonEmptyString(params.id, 200);
			const decision = params.decision;
			const note = optionalString(params.note, 4000);
			if (id === undefined || (decision !== "approve" && decision !== "reject") || !note.valid) {
				return bad('inbox.respond: id (string) and decision ("approve" | "reject") are required.');
			}
			return {
				ok: true,
				params: note.value !== undefined ? { id, decision, note: note.value } : { id, decision },
			};
		}
	}
}

function sameSessionProject(a: SessionProject, b: SessionProject): boolean {
	return a.id === b.id && a.name === b.name && (a.archived ?? false) === (b.archived ?? false);
}

function sameSessionRow(a: SessionRow, b: SessionRow): boolean {
	return (
		a.id === b.id &&
		a.title === b.title &&
		a.projectId === b.projectId &&
		a.projectName === b.projectName &&
		(a.pinned ?? false) === (b.pinned ?? false) &&
		(a.archived ?? false) === (b.archived ?? false) &&
		a.run === b.run &&
		(a.unread ?? false) === (b.unread ?? false) &&
		a.updatedAt === b.updatedAt &&
		a.mainConversation === b.mainConversation
	);
}

/** Computes incremental `sessions.list` ops between two snapshots. */
export function diffSessionsSnapshot(prev: SessionsListSnap, next: SessionsListSnap): SessionsOp[] {
	const ops: SessionsOp[] = [];
	const prevProjects = new Map(prev.projects.map((p) => [p.id, p]));
	const nextProjects = new Map(next.projects.map((p) => [p.id, p]));

	for (const id of prevProjects.keys()) {
		if (!nextProjects.has(id)) ops.push({ op: "remove_project", id });
	}
	for (const project of next.projects) {
		const old = prevProjects.get(project.id);
		if (old === undefined || !sameSessionProject(old, project)) {
			ops.push({ op: "upsert_project", project });
		}
	}

	const prevRows = new Map(prev.rows.map((r) => [r.id, r]));
	const nextRows = new Map(next.rows.map((r) => [r.id, r]));

	for (const id of prevRows.keys()) {
		if (!nextRows.has(id)) ops.push({ op: "remove_session", id });
	}
	for (const row of next.rows) {
		const old = prevRows.get(row.id);
		if (old === undefined || !sameSessionRow(old, row)) {
			ops.push({ op: "upsert_session", row });
		}
	}
	return ops;
}

function sameTranscriptEntry(a: TranscriptEntry, b: TranscriptEntry): boolean {
	return (
		a.id === b.id &&
		a.role === b.role &&
		a.text === b.text &&
		a.thinking === b.thinking &&
		a.toolName === b.toolName &&
		a.toolStatus === b.toolStatus &&
		a.createdAt === b.createdAt
	);
}

/**
 * Computes incremental `transcript.entries` ops (`set_run`, `append_thinking`, `append_text`, `upsert_entry`),
 * turning prefix-only growth of streaming assistant/tool text and thinking into compact delta ops.
 */
export function diffTranscriptSnapshot(prev: TranscriptEntriesSnap, next: TranscriptEntriesSnap): TranscriptOp[] {
	const ops: TranscriptOp[] = [];
	if (prev.run !== next.run) {
		ops.push({ op: "set_run", run: next.run });
	}
	const prevById = new Map(prev.entries.map((entry) => [entry.id, entry]));
	for (const entry of next.entries) {
		const old = prevById.get(entry.id);
		if (old === undefined) {
			ops.push({ op: "upsert_entry", entry });
			continue;
		}
		if (sameTranscriptEntry(old, entry)) continue;

		const oldThinking = old.thinking ?? "";
		const nextThinking = entry.thinking ?? "";
		const metadataUnchanged =
			old.role === entry.role &&
			old.toolName === entry.toolName &&
			old.toolStatus === entry.toolStatus &&
			old.createdAt === entry.createdAt;
		const textAppended = entry.text.startsWith(old.text);
		const thinkingAppended =
			nextThinking.startsWith(oldThinking) && !(old.thinking !== undefined && entry.thinking === undefined);

		if (
			metadataUnchanged &&
			textAppended &&
			thinkingAppended &&
			(entry.text.length > old.text.length || nextThinking.length > oldThinking.length)
		) {
			if (nextThinking.length > oldThinking.length) {
				ops.push({ op: "append_thinking", entryId: entry.id, delta: nextThinking.slice(oldThinking.length) });
			}
			if (entry.text.length > old.text.length) {
				ops.push({ op: "append_text", entryId: entry.id, delta: entry.text.slice(old.text.length) });
			}
		} else {
			ops.push({ op: "upsert_entry", entry });
		}
	}
	return ops;
}

function sameInboxItem(a: InboxItem, b: InboxItem): boolean {
	return (
		a.id === b.id &&
		a.sessionId === b.sessionId &&
		a.sessionTitle === b.sessionTitle &&
		a.kind === b.kind &&
		a.title === b.title &&
		a.summary === b.summary &&
		a.createdAt === b.createdAt
	);
}

/** Computes incremental `inbox.list` ops (`upsert_inbox`, `remove_inbox`). */
export function diffInboxSnapshot(prev: InboxListSnap, next: InboxListSnap): InboxOp[] {
	const ops: InboxOp[] = [];
	const prevMap = new Map(prev.waiting.map((item) => [item.id, item]));
	const nextMap = new Map(next.waiting.map((item) => [item.id, item]));

	for (const id of prevMap.keys()) {
		if (!nextMap.has(id)) {
			ops.push({ op: "remove_inbox", id, unreadCount: next.unreadCount });
		}
	}
	for (const item of next.waiting) {
		const old = prevMap.get(item.id);
		if (old === undefined || !sameInboxItem(old, item)) {
			ops.push({ op: "upsert_inbox", item, unreadCount: next.unreadCount });
		}
	}
	// If only unreadCount changed while an item stays present, re-emit the top item with the updated unreadCount.
	if (ops.length === 0 && prev.unreadCount !== next.unreadCount && next.waiting.length > 0) {
		ops.push({ op: "upsert_inbox", item: next.waiting[0]!, unreadCount: next.unreadCount });
	}
	return ops;
}

function sameTerminalRow(a: TerminalListItem, b: TerminalListItem): boolean {
	return a.id === b.id && a.title === b.title && a.running === b.running;
}

/** Computes incremental `terminals.list` ops (`upsert_terminal`, `remove_terminal`). */
export function diffTerminalsSnapshot(prev: TerminalsListSnap, next: TerminalsListSnap): TerminalsOp[] {
	const ops: TerminalsOp[] = [];
	const prevMap = new Map(prev.rows.map((r) => [r.id, r]));
	const nextMap = new Map(next.rows.map((r) => [r.id, r]));

	for (const id of prevMap.keys()) {
		if (!nextMap.has(id)) ops.push({ op: "remove_terminal", id });
	}
	for (const row of next.rows) {
		const old = prevMap.get(row.id);
		if (old === undefined || !sameTerminalRow(old, row)) {
			ops.push({ op: "upsert_terminal", row });
		}
	}
	return ops;
}
