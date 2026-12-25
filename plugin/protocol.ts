// Wire protocol types, validators, and incremental diff builders for the Odin Data Plane v1
// (`/x/clickpm.odin/stream`), matching `docs/protocol.md` §2.1–§2.8.

import { isChordError, NAME_MAX } from "@earendil-works/pi-roam/v1";

export const PROTOCOL_VERSION = 1;
export const P4_TARGET_RANGE = "1.11.x";
export const FILE_MENTION_TYPE = "pi.files.file";
export const MENTIONS_MAX = 100;
export const SEND_PARTS_MAX = 1_000;
export const FILES_SEARCH_QUERY_MAX = 200;
export const FILES_SEARCH_RESULTS_MAX = 20;
export const FILES_LIST_ENTRIES_MAX = 2_000;
export const FILES_LIST_MAX_JSON_BYTES = 768 * 1024;
export const GIT_STATUS_MAX_JSON_BYTES = 768 * 1024;
export const GIT_PATCH_MAX_JSON_BYTES = 768 * 1024;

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
	/** Who said a `user` entry, as upstream names them. */
	readonly author?: string;
	/** Labels of mentions the agent could not read (`unavailable` or `failed`), deduplicated in order. */
	readonly unreadMentions?: readonly string[];
	readonly createdAt: number;
};

/** An input still waiting for the agent: no transcript entry yet, and gone from here once delivered or withdrawn. */
export type QueuedInput = {
	readonly item: number;
	readonly mode: "steer" | "follow-up";
	readonly text: string;
	readonly author?: string;
	/** Sent by the caller: only these can be withdrawn. */
	readonly mine: boolean;
};

/** Why the newest run failed, upstream's words untouched. */
export type RunError = {
	readonly reason: string;
	readonly detail?: string;
};

/** Committed-state usage figures shown beside the composer (`docs/protocol.md` §2.6). */
export type TranscriptUsage = {
	readonly contextTokens?: number;
	readonly cacheHitRate?: number;
	readonly costUsd: number;
};

export type TranscriptEntriesSnap = {
	readonly session: string;
	readonly conversation: string;
	readonly run: RunKind;
	readonly runError?: RunError;
	readonly entries: readonly TranscriptEntry[];
	readonly queue?: readonly QueuedInput[];
	readonly usage?: TranscriptUsage;
};

/** Where a request was raised; `entryId` is a `transcript.entries` id. */
export type InboxAnchor = {
	readonly session: string;
	readonly conversation: string;
	readonly entryId?: string;
};

export type InboxItem = {
	readonly id: string;
	readonly sessionId: string;
	readonly sessionTitle: string;
	readonly kind: string;
	readonly title: string;
	readonly summary?: string;
	readonly why?: string;
	readonly asker?: string;
	/** `question` and `choices` are sent for `pi.things.question` only; without choices the answer is free text. */
	readonly question?: string;
	readonly choices?: readonly string[];
	readonly expiresAt?: number;
	readonly canAnswer?: boolean;
	readonly anchor?: InboxAnchor;
	readonly createdAt: number;
};

export type InboxOutcome = "resolved" | "declined" | "expired" | "closed";
export type InboxClosedWhy = "withdrawn" | "asker-gone" | "place-gone";

export type InboxHistoryItem = {
	readonly id: string;
	readonly sessionId: string;
	readonly sessionTitle: string;
	readonly kind: string;
	readonly title: string;
	/** Nobody decided an expired or closed request: those carry `outcome` alone. */
	readonly decision?: "approved" | "rejected";
	readonly outcome?: InboxOutcome;
	readonly closedWhy?: InboxClosedWhy;
	readonly why?: string;
	readonly asker?: string;
	readonly by?: string;
	readonly answer?: string;
	readonly anchor?: InboxAnchor;
	readonly resolvedAt: number;
};

export type InboxListSnap = {
	readonly waiting: readonly InboxItem[];
	readonly unreadCount: number;
	readonly history?: readonly InboxHistoryItem[];
};

export type FileTreeEntry = {
	readonly name: string;
	readonly path: string;
	readonly kind: "file" | "dir";
	readonly size?: number;
	readonly link?: true;
};

export type FilesReadState = "unavailable";

export type FilesAccessKind = "use" | "read";

export type FilesTreeSnap = {
	readonly session: string;
	readonly path: string;
	readonly state?: FilesReadState;
	readonly error?: string;
	readonly total?: number;
	readonly home?: string;
	readonly access?: FilesAccessKind;
	readonly reach?: readonly string[];
	readonly entries: readonly FileTreeEntry[];
};

export type GitScope = "uncommitted" | "branch";

export type GitStatusScopeParam = "auto" | GitScope;

export type GitReadState = "noRepository" | "unavailable";

export type GitUnavailableReason = "noFolder";

export type GitChangedFolder = {
	readonly path: string;
	readonly files: number;
};

export type GitChangedFile = {
	readonly path: string;
	readonly previous?: string;
	readonly status: string;
	readonly additions?: number;
	readonly deletions?: number;
	readonly binary?: boolean;
};

export type GitStatusRange = {
	readonly from: string;
	readonly to: string;
};

export type GitStatusCommit = {
	readonly id: string;
	readonly short: string;
	readonly title: string;
	readonly author?: string;
	readonly at?: number;
};

export type GitStatusSnap = {
	readonly session: string;
	readonly rev?: number;
	readonly state?: GitReadState;
	readonly reason?: GitUnavailableReason;
	readonly error?: string;
	readonly scope?: GitScope;
	readonly commit?: string;
	readonly machine?: string;
	readonly root?: string;
	readonly range?: GitStatusRange;
	readonly branch?: string;
	readonly baseBranch?: string;
	readonly commits?: readonly GitStatusCommit[];
	readonly commitsCut?: true;
	readonly changedFiles: readonly GitChangedFile[];
	readonly folders?: readonly GitChangedFolder[];
	readonly cut?: boolean;
};

export type GitCommitSummary = {
	readonly hash: string;
	readonly title: string;
	readonly author?: string;
	readonly at?: number;
};

export type GitDiffLine = {
	readonly kind: "ctx" | "add" | "del";
	readonly oldLine?: number;
	readonly newLine?: number;
	readonly text: string;
};

export type GitDiffHunk = {
	readonly header: string;
	readonly lines: readonly GitDiffLine[];
};

export type GitDiffSnap = {
	readonly session: string;
	readonly state?: GitReadState;
	readonly reason?: GitUnavailableReason;
	readonly error?: string;
	readonly path?: string;
	readonly branch?: string;
	readonly baseBranch?: string;
	readonly commits: readonly GitCommitSummary[];
	readonly hunks: readonly GitDiffHunk[];
	readonly truncated?: boolean;
};

export type BillingKind = "subscription" | "api-key";

export type SessionInfoOverview = {
	readonly model?: string;
	readonly thinking?: string;
	readonly tokensUsed?: number;
	readonly tokensLimit?: number;
	/** The main conversation's context size, estimated as the Classic page does; omitted when it can't be known. */
	readonly contextTokens?: number;
	readonly billing?: BillingKind;
	readonly costUsd?: number;
	readonly workingDir?: string;
	readonly branch?: string;
};

export type SessionTraceStep = {
	readonly id: string;
	readonly step: string;
	readonly ms: number;
	readonly status: string;
};

export type SessionTaskItem = {
	readonly id: string;
	readonly title: string;
	readonly status: string;
};

export type SessionInfoReadState = "unavailable";

export type SessionInfoSnap = {
	readonly session: string;
	readonly state?: SessionInfoReadState;
	readonly overview: SessionInfoOverview;
	readonly trace: readonly SessionTraceStep[];
	readonly prompt?: string;
	readonly tasks: readonly SessionTaskItem[];
};

export type HomeAppEntry = {
	readonly id: string;
	readonly title: string;
	readonly description: string;
	readonly route: string;
};

export type HomeGlobalThing = {
	readonly id: string;
	readonly kind: string;
	readonly title: string;
	readonly status?: string;
};

export type HomeGlobalThingsState = "unavailable";

export type HomeOverviewSnap = {
	readonly piName: string;
	readonly apps: readonly HomeAppEntry[];
	readonly globalThingsState?: HomeGlobalThingsState;
	readonly globalThings: readonly HomeGlobalThing[];
};

export type TerminalListItem = {
	readonly id: string;
	readonly title: string;
	readonly running: boolean;
};

export type TerminalsReadState = "unavailable";

export type TerminalsListSnap = {
	readonly session: string;
	readonly state?: TerminalsReadState;
	readonly rows: readonly TerminalListItem[];
};

export type SettingsThing = {
	readonly id: string;
	readonly kind: string;
	readonly title: string;
	readonly enabled?: boolean;
};

export type PluginStateKind =
	| "refused"
	| "refused_running"
	| "shadowed"
	| "off"
	| "off_pending"
	| "on_pending"
	| "needs_install"
	| "failed"
	| "changed"
	| "loaded";

export type SettingsPlugin = {
	readonly id: string;
	readonly title: string;
	readonly source: "yours" | "builtin";
	readonly enabled: boolean;
	readonly pending?: boolean;
	readonly state?: PluginStateKind;
	readonly locked?: boolean;
	readonly errors?: readonly string[];
};

export type ProviderSignInStatus = "signedIn" | "signInAgain";

export type SettingsProvider = {
	readonly id: string;
	readonly name: string;
	readonly connected: boolean;
	readonly status?: ProviderSignInStatus;
	readonly modelsCount?: number;
};

export type SettingsOverviewSnap = {
	readonly pluginsCount?: number;
	readonly pendingApply?: number;
	readonly things: readonly SettingsThing[];
	readonly plugins?: readonly SettingsPlugin[];
	readonly providers?: readonly SettingsProvider[];
};

export type PreferencesSnap = {
	readonly language: string | null;
};

export const THINKING_LEVELS = ["off", "minimal", "low", "medium", "high", "xhigh", "max"] as const;
export type ThinkingLevel = (typeof THINKING_LEVELS)[number];

/** `provider` is the model provider thing's id, not its vendor. */
export type SelectedModel = {
	readonly provider: string;
	readonly model: string;
	readonly thinking: string;
	readonly billing?: BillingKind;
};

export type ModelRow = {
	readonly model: string;
	readonly name: string;
	readonly reasoning: boolean;
	readonly contextWindow: number;
};

export type ModelProviderRow = {
	readonly provider: string;
	readonly name: string;
	readonly providerName: string;
	readonly models: readonly ModelRow[];
};

export type ModelsListSnap = {
	readonly session: string;
	readonly state?: "unavailable";
	readonly error?: string;
	/** Upstream hasn't read every provider yet: an empty or short list is not the whole one. */
	readonly partial?: true;
	readonly current: SelectedModel | null;
	readonly canSet: boolean;
	readonly providers: readonly ModelProviderRow[];
};

export type SessionDockSubagents = {
	readonly total: number;
	readonly running: number;
	readonly failed: number;
	readonly name?: string;
};

export type SessionDockSnap = {
	readonly session: string;
	readonly subagents?: SessionDockSubagents;
	readonly elevations?: number;
};

export type SupportedLanguageChoice = "zh-Hans" | "en" | null;

export type TopicSnapMap = {
	readonly "sessions.list": SessionsListSnap;
	readonly "transcript.entries": TranscriptEntriesSnap;
	readonly "inbox.list": InboxListSnap;
	readonly "files.tree": FilesTreeSnap;
	readonly "git.status": GitStatusSnap;
	readonly "git.diff": GitDiffSnap;
	readonly "session.info": SessionInfoSnap;
	readonly "home.overview": HomeOverviewSnap;
	readonly "terminals.list": TerminalsListSnap;
	readonly "settings.overview": SettingsOverviewSnap;
	readonly preferences: PreferencesSnap;
	readonly "models.list": ModelsListSnap;
	readonly "session.dock": SessionDockSnap;
};

export type TopicName = keyof TopicSnapMap;

export type SessionsListParams = { readonly workspace?: string };
export type TranscriptEntriesParams = { readonly session: string; readonly conversation?: string };
export type InboxListParams = Record<string, never>;
export type FilesTreeParams = { readonly session: string; readonly path?: string; readonly hidden?: boolean };
export type GitStatusParams = {
	readonly session: string;
	readonly scope?: GitStatusScopeParam;
	readonly commit?: string;
};
export type GitDiffParams = {
	readonly session: string;
	readonly path?: string;
	readonly commit?: string;
	readonly scope?: GitScope;
};
export type SessionInfoParams = { readonly session: string };
export type HomeOverviewParams = Record<string, never>;
export type TerminalsListParams = { readonly session: string };
export type SettingsOverviewParams = Record<string, never>;
export type PreferencesParams = Record<string, never>;
export type ModelsListParams = { readonly session: string };
export type SessionDockParams = { readonly session: string };

export type TopicParamsMap = {
	readonly "sessions.list": SessionsListParams;
	readonly "transcript.entries": TranscriptEntriesParams;
	readonly "inbox.list": InboxListParams;
	readonly "files.tree": FilesTreeParams;
	readonly "git.status": GitStatusParams;
	readonly "git.diff": GitDiffParams;
	readonly "session.info": SessionInfoParams;
	readonly "home.overview": HomeOverviewParams;
	readonly "terminals.list": TerminalsListParams;
	readonly "settings.overview": SettingsOverviewParams;
	readonly preferences: PreferencesParams;
	readonly "models.list": ModelsListParams;
	readonly "session.dock": SessionDockParams;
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
	| { readonly op: "set_run"; readonly run: RunKind; readonly runError?: RunError }
	| { readonly op: "set_queue"; readonly queue: readonly QueuedInput[] }
	| { readonly op: "set_usage"; readonly usage: TranscriptUsage };

export type InboxOp =
	| { readonly op: "upsert_inbox"; readonly item: InboxItem; readonly unreadCount: number }
	| { readonly op: "remove_inbox"; readonly id: string; readonly unreadCount: number }
	| { readonly op: "upsert_history"; readonly item: InboxHistoryItem };

export type FilesTreeOp = {
	readonly op: "replace_tree";
	readonly path: string;
	readonly state?: FilesReadState;
	readonly error?: string;
	readonly total?: number;
	readonly home?: string;
	readonly access?: FilesAccessKind;
	readonly reach?: readonly string[];
	readonly entries: readonly FileTreeEntry[];
};

export type GitStatusOp = {
	readonly op: "replace_git";
	readonly rev?: number;
	readonly state?: GitReadState;
	readonly reason?: GitUnavailableReason;
	readonly error?: string;
	readonly scope?: GitScope;
	readonly commit?: string;
	readonly machine?: string;
	readonly root?: string;
	readonly range?: GitStatusRange;
	readonly branch?: string;
	readonly baseBranch?: string;
	readonly commits?: readonly GitStatusCommit[];
	readonly commitsCut?: true;
	readonly changedFiles: readonly GitChangedFile[];
	readonly folders?: readonly GitChangedFolder[];
	readonly cut?: boolean;
};

export type GitDiffOp = {
	readonly op: "replace_diff";
	readonly state?: GitReadState;
	readonly reason?: GitUnavailableReason;
	readonly error?: string;
	readonly path?: string;
	readonly branch?: string;
	readonly baseBranch?: string;
	readonly commits: readonly GitCommitSummary[];
	readonly hunks: readonly GitDiffHunk[];
	readonly truncated?: boolean;
};

export type SessionInfoOp = {
	readonly op: "replace_session_info";
	readonly state?: SessionInfoReadState;
	readonly overview: SessionInfoOverview;
	readonly trace: readonly SessionTraceStep[];
	readonly prompt?: string;
	readonly tasks: readonly SessionTaskItem[];
};

export type HomeOverviewOp = {
	readonly op: "replace_home";
	readonly piName: string;
	readonly apps: readonly HomeAppEntry[];
	readonly globalThingsState?: HomeGlobalThingsState;
	readonly globalThings: readonly HomeGlobalThing[];
};

export type TerminalsOp =
	| { readonly op: "upsert_terminal"; readonly row: TerminalListItem }
	| { readonly op: "remove_terminal"; readonly id: string }
	| {
			readonly op: "replace_terminals";
			readonly state?: TerminalsReadState;
			readonly rows: readonly TerminalListItem[];
	  };

export type SettingsOverviewOp = {
	readonly op: "replace_settings";
	readonly pluginsCount?: number;
	readonly pendingApply?: number;
	readonly things: readonly SettingsThing[];
	readonly plugins?: readonly SettingsPlugin[];
	readonly providers?: readonly SettingsProvider[];
};

export type PreferencesOp = {
	readonly op: "replace_preferences";
	readonly language: string | null;
};

export type ModelsListOp = {
	readonly op: "replace_models";
	readonly state?: "unavailable";
	readonly error?: string;
	readonly partial?: true;
	readonly current: SelectedModel | null;
	readonly canSet: boolean;
	readonly providers: readonly ModelProviderRow[];
};

export type SessionDockOp = {
	readonly op: "replace_dock";
	readonly session: string;
	readonly subagents?: SessionDockSubagents;
	readonly elevations?: number;
};

export type StreamOp =
	| SessionsOp
	| TranscriptOp
	| InboxOp
	| FilesTreeOp
	| GitStatusOp
	| GitDiffOp
	| SessionInfoOp
	| HomeOverviewOp
	| TerminalsOp
	| SettingsOverviewOp
	| PreferencesOp
	| ModelsListOp
	| SessionDockOp;

export type TranscriptSendMode = "steer" | "follow-up" | "chat";

export type TranscriptSendMention = {
	readonly at: number;
	readonly label: string;
	readonly machine: string;
	readonly path: string;
};

export type FileSearchItem = {
	readonly label: string;
	readonly machine: string;
	readonly path: string;
	readonly kind: "file" | "directory";
};

export type FileMentionPart = {
	readonly kind: "mention";
	readonly type: typeof FILE_MENTION_TYPE;
	readonly subject: { readonly machine: string; readonly path: string };
	readonly label: string;
};

export type BuiltSendPart = string | FileMentionPart;

export type CallParamsMap = {
	readonly "transcript.send": {
		readonly session: string;
		readonly text: string;
		readonly mode?: TranscriptSendMode;
		readonly mentions?: readonly TranscriptSendMention[];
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
	readonly "inbox.undo": {
		readonly id: string;
	};
	readonly "files.read": {
		readonly session: string;
		readonly path: string;
	};
	readonly "files.list": {
		readonly session: string;
		readonly path: string;
		readonly hidden?: boolean;
	};
	readonly "files.info": {
		readonly session: string;
		readonly path: string;
	};
	readonly "files.search": {
		readonly session: string;
		readonly query: string;
	};
	readonly "git.patch": {
		readonly session: string;
		readonly machine: string;
		readonly root: string;
		readonly from: string;
		readonly to: string;
		readonly path: string;
		readonly previous?: string;
	};
	readonly "terminals.create": {
		readonly session: string;
		readonly title?: string;
	};
	readonly "terminals.close": {
		readonly session: string;
		readonly terminal: string;
	};
	readonly "settings.toggle_plugin": {
		readonly id: string;
		readonly enabled: boolean;
	};
	readonly "settings.apply_plugins": Record<string, never>;
	readonly "preferences.set_language": {
		readonly language: SupportedLanguageChoice;
	};
	readonly "transcript.withdraw": {
		readonly session: string;
		readonly item: number;
	};
	readonly "session.set_model": {
		readonly session: string;
		readonly provider: string;
		readonly model: string;
		readonly thinking: ThinkingLevel;
	};
	readonly "session.compact": {
		readonly session: string;
		readonly instructions?: string;
	};
	readonly "sessions.rename": {
		readonly session: string;
		readonly title: string;
	};
};

export type CallResultMap = {
	readonly "transcript.send": { readonly ok: true };
	readonly "transcript.stop": {
		readonly ok: true;
		readonly returned?: readonly string[];
		readonly stopError?: string;
	};
	readonly "sessions.create": { readonly id: string; readonly route: string };
	readonly "sessions.pin": { readonly ok: true };
	readonly "sessions.archive": { readonly ok: true };
	readonly "inbox.respond": { readonly ok: true };
	readonly "inbox.undo": { readonly ok: true };
	readonly "files.read": {
		readonly path: string;
		readonly content: string;
		readonly language?: string;
		readonly binary?: boolean;
		readonly tooLarge?: boolean;
		readonly size?: number;
		readonly truncated?: boolean;
	};
	readonly "files.list": {
		readonly path: string;
		readonly total?: number;
		readonly entries: readonly FileTreeEntry[];
	};
	readonly "files.info": {
		readonly path: string;
		readonly kind: "file" | "dir";
		readonly size?: number;
	};
	readonly "files.search": {
		readonly files: readonly FileSearchItem[];
		readonly partial?: true;
	};
	readonly "git.patch": {
		readonly text: string;
		readonly cut?: true;
	};
	readonly "terminals.create": { readonly id: string; readonly title: string };
	readonly "terminals.close": { readonly ok: true };
	readonly "settings.toggle_plugin": { readonly ok: true; readonly pendingApply?: number };
	readonly "settings.apply_plugins": { readonly ok: true; readonly restartNeeded?: true };
	readonly "preferences.set_language": { readonly ok: true };
	readonly "transcript.withdraw": { readonly result: "withdrawn" | "gone"; readonly text?: string };
	readonly "session.set_model": { readonly ok: true };
	readonly "session.compact": { readonly ok: true };
	readonly "sessions.rename": { readonly ok: true };
};

export type CallMethod = keyof CallParamsMap;

export type HelloFrame = {
	readonly kind: "hello";
	readonly v: typeof PROTOCOL_VERSION;
	readonly p4: typeof P4_TARGET_RANGE;
	readonly piName: string;
	readonly rootWorkspace: string;
	readonly userName?: string;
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
	"git.diff",
	"session.info",
	"home.overview",
	"terminals.list",
	"settings.overview",
	"preferences",
	"models.list",
	"session.dock",
]);

const METHODS: ReadonlySet<string> = new Set<CallMethod>([
	"transcript.send",
	"transcript.stop",
	"sessions.create",
	"sessions.pin",
	"sessions.archive",
	"inbox.respond",
	"inbox.undo",
	"files.read",
	"files.list",
	"files.info",
	"files.search",
	"git.patch",
	"terminals.create",
	"terminals.close",
	"settings.toggle_plugin",
	"settings.apply_plugins",
	"preferences.set_language",
	"transcript.withdraw",
	"session.set_model",
	"session.compact",
	"sessions.rename",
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
		case "home.overview":
		case "settings.overview":
		case "preferences":
			return { ok: true, params: {} };
		case "files.tree": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("files.tree: session is required.");
			const path = optionalString(params.path, 4096);
			if (!path.valid) return bad("files.tree: path must be a string.");
			const hidden = params.hidden;
			if (hidden !== undefined && typeof hidden !== "boolean") {
				return bad("files.tree: hidden must be a boolean when provided.");
			}
			return {
				ok: true,
				params: {
					session,
					...(path.value !== undefined && path.value !== "" ? { path: path.value } : {}),
					...(hidden !== undefined ? { hidden } : {}),
				},
			};
		}
		case "git.status": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("git.status: session is required.");
			const scope = params.scope;
			if (scope !== undefined && scope !== "auto" && scope !== "uncommitted" && scope !== "branch") {
				return bad('git.status: scope must be "auto", "uncommitted", or "branch" when provided.');
			}
			const commit = optionalString(params.commit, 200);
			if (!commit.valid) return bad("git.status: commit must be a string when provided.");
			return {
				ok: true,
				params: {
					session,
					...(scope !== undefined ? { scope } : {}),
					...(commit.value !== undefined && commit.value !== "" ? { commit: commit.value } : {}),
				},
			};
		}
		case "git.diff": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("git.diff: session is required.");
			const path = optionalString(params.path, 4096);
			const commit = optionalString(params.commit, 200);
			if (!path.valid || !commit.valid) return bad("git.diff: path and commit must be strings when provided.");
			const scope = params.scope;
			if (scope !== undefined && scope !== "uncommitted" && scope !== "branch") {
				return bad('git.diff: scope must be "uncommitted" or "branch" when provided.');
			}
			return {
				ok: true,
				params: {
					session,
					...(path.value !== undefined && path.value !== "" ? { path: path.value } : {}),
					...(commit.value !== undefined && commit.value !== "" ? { commit: commit.value } : {}),
					...(scope !== undefined ? { scope } : {}),
				},
			};
		}
		case "session.info":
		case "terminals.list":
		case "models.list":
		case "session.dock": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad(`${topic}: session is required.`);
			return { ok: true, params: { session } };
		}
	}
}

/**
 * Validates `transcript.send` `mentions` against `text` (UTF-16 offsets) and splits `text` into
 * upstream `Send.parts` (`string` and `MentionPart`, no empty strings, capped at `SEND_PARTS_MAX`).
 */
export function validateAndSplitTranscriptMentions(
	text: string,
	rawMentions: unknown,
):
	| {
			readonly ok: true;
			readonly mentions?: readonly TranscriptSendMention[];
			readonly parts: readonly BuiltSendPart[];
	  }
	| { readonly ok: false; readonly message: string } {
	if (rawMentions === undefined) {
		return { ok: true, parts: [text] };
	}
	if (!Array.isArray(rawMentions)) {
		return { ok: false, message: "transcript.send: mentions must be an array when provided." };
	}
	if (rawMentions.length > MENTIONS_MAX) {
		return { ok: false, message: `transcript.send: at most ${MENTIONS_MAX} mentions are allowed.` };
	}
	if (rawMentions.length === 0) {
		return { ok: true, parts: [text] };
	}

	const mentions: TranscriptSendMention[] = [];
	const parts: BuiltSendPart[] = [];
	let cursor = 0;

	for (let i = 0; i < rawMentions.length; i++) {
		const item = rawMentions[i];
		if (!isRecord(item)) {
			return { ok: false, message: `transcript.send: mention[${i}] must be an object.` };
		}
		const at = item.at;
		const label = nonEmptyString(item.label, 4096);
		const machine = nonEmptyString(item.machine, 200);
		const path = nonEmptyString(item.path, 4096);
		if (
			typeof at !== "number" ||
			!Number.isSafeInteger(at) ||
			at < 0 ||
			label === undefined ||
			machine === undefined ||
			path === undefined
		) {
			return {
				ok: false,
				message: `transcript.send: mention[${i}] requires non-negative integer at and non-empty label, machine, path.`,
			};
		}
		if (at < cursor) {
			return {
				ok: false,
				message: `transcript.send: mention[${i}] must be strictly ordered and non-overlapping.`,
			};
		}
		const expected = `@${label}`;
		const end = at + expected.length;
		if (end > text.length || text.slice(at, end) !== expected) {
			return {
				ok: false,
				message: `transcript.send: mention[${i}] at ${at} does not match @${label} in text.`,
			};
		}
		if (at > cursor) {
			parts.push(text.slice(cursor, at));
		}
		parts.push({
			kind: "mention",
			type: FILE_MENTION_TYPE,
			subject: { machine, path },
			label,
		});
		mentions.push({ at, label, machine, path });
		cursor = end;
	}
	if (cursor < text.length) {
		parts.push(text.slice(cursor));
	}
	if (parts.length === 0 || parts.length > SEND_PARTS_MAX) {
		return { ok: false, message: `transcript.send: split message exceeds ${SEND_PARTS_MAX} parts.` };
	}
	return { ok: true, mentions, parts };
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
			const mentionCheck = validateAndSplitTranscriptMentions(params.text, params.mentions);
			if (!mentionCheck.ok) return bad(mentionCheck.message);
			return {
				ok: true,
				params: {
					session,
					text: params.text,
					...(mode !== undefined ? { mode } : {}),
					...(mentionCheck.mentions !== undefined ? { mentions: mentionCheck.mentions } : {}),
				},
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
		case "inbox.undo": {
			const id = nonEmptyString(params.id, 200);
			if (id === undefined) return bad("inbox.undo: id (string) is required.");
			return { ok: true, params: { id } };
		}
		case "files.read": {
			const session = nonEmptyString(params.session, 200);
			const path = nonEmptyString(params.path, 4096);
			if (session === undefined || path === undefined) {
				return bad("files.read: session (string) and path (string) are required.");
			}
			return { ok: true, params: { session, path } };
		}
		case "files.list": {
			const session = nonEmptyString(params.session, 200);
			const path = nonEmptyString(params.path, 4096);
			if (session === undefined || path === undefined) {
				return bad("files.list: session (string) and path (string) are required.");
			}
			const hidden = params.hidden;
			if (hidden !== undefined && typeof hidden !== "boolean") {
				return bad("files.list: hidden must be a boolean when provided.");
			}
			return {
				ok: true,
				params: {
					session,
					path,
					...(hidden !== undefined ? { hidden } : {}),
				},
			};
		}
		case "files.info": {
			const session = nonEmptyString(params.session, 200);
			const path = nonEmptyString(params.path, 4096);
			if (session === undefined || path === undefined) {
				return bad("files.info: session (string) and path (string) are required.");
			}
			return { ok: true, params: { session, path } };
		}
		case "files.search": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) {
				return bad("files.search: session (string) is required.");
			}
			if (typeof params.query !== "string" || params.query.length > FILES_SEARCH_QUERY_MAX) {
				return bad(`files.search: query must be a string of at most ${FILES_SEARCH_QUERY_MAX} characters.`);
			}
			return { ok: true, params: { session, query: params.query } };
		}
		case "git.patch": {
			const session = nonEmptyString(params.session, 200);
			const machine = nonEmptyString(params.machine, 200);
			const root = nonEmptyString(params.root, 4096);
			const from = nonEmptyString(params.from, 200);
			const to = nonEmptyString(params.to, 200);
			const path = nonEmptyString(params.path, 4096);
			const previous = optionalString(params.previous, 4096);
			if (
				session === undefined ||
				machine === undefined ||
				root === undefined ||
				from === undefined ||
				to === undefined ||
				path === undefined ||
				!previous.valid
			) {
				return bad(
					"git.patch: session, machine, root, from, to, and path (non-empty strings) are required; previous must be a string when provided.",
				);
			}
			return {
				ok: true,
				params: {
					session,
					machine,
					root,
					from,
					to,
					path,
					...(previous.value !== undefined && previous.value !== "" ? { previous: previous.value } : {}),
				},
			};
		}
		case "terminals.create": {
			const session = nonEmptyString(params.session, 200);
			if (session === undefined) return bad("terminals.create: session is required.");
			const title = optionalString(params.title, 200);
			if (!title.valid) return bad("terminals.create: title must be a string when provided.");
			return {
				ok: true,
				params:
					title.value !== undefined && title.value.trim() !== ""
						? { session, title: title.value.trim() }
						: { session },
			};
		}
		case "terminals.close": {
			const session = nonEmptyString(params.session, 200);
			const terminal = nonEmptyString(params.terminal, 200);
			if (session === undefined || terminal === undefined) {
				return bad("terminals.close: session (string) and terminal (string) are required.");
			}
			return { ok: true, params: { session, terminal } };
		}
		case "settings.toggle_plugin": {
			const id = nonEmptyString(params.id, 200);
			if (id === undefined || typeof params.enabled !== "boolean") {
				return bad("settings.toggle_plugin: id (string) and enabled (boolean) are required.");
			}
			return { ok: true, params: { id, enabled: params.enabled } };
		}
		case "settings.apply_plugins":
			return { ok: true, params: {} };
		case "preferences.set_language": {
			const lang = params.language;
			if (lang !== "zh-Hans" && lang !== "en" && lang !== null) {
				return bad('preferences.set_language: language must be "zh-Hans", "en", or null.');
			}
			return { ok: true, params: { language: lang } };
		}
		case "transcript.withdraw": {
			const session = nonEmptyString(params.session, 200);
			const item = params.item;
			if (session === undefined || typeof item !== "number" || !Number.isSafeInteger(item) || item < 1) {
				return bad("transcript.withdraw: session (string) and item (integer >= 1) are required.");
			}
			return { ok: true, params: { session, item } };
		}
		case "session.set_model": {
			const session = nonEmptyString(params.session, 200);
			const provider = nonEmptyString(params.provider, 200);
			const model = nonEmptyString(params.model, 400);
			const thinking = THINKING_LEVELS.find((level) => level === params.thinking);
			if (session === undefined || provider === undefined || model === undefined || thinking === undefined) {
				return bad(
					`session.set_model: session, provider and model (strings) and thinking (${THINKING_LEVELS.join(" | ")}) are required.`,
				);
			}
			return { ok: true, params: { session, provider, model, thinking } };
		}
		case "session.compact": {
			const session = nonEmptyString(params.session, 200);
			const instructions = optionalString(params.instructions, 1_000_000);
			if (session === undefined || !instructions.valid) {
				return bad("session.compact: session is required and instructions must be a string when provided.");
			}
			return {
				ok: true,
				params:
					instructions.value !== undefined && instructions.value.trim() !== ""
						? { session, instructions: instructions.value }
						: { session },
			};
		}
		case "sessions.rename": {
			const session = nonEmptyString(params.session, 200);
			const title = typeof params.title === "string" ? nonEmptyString(params.title.trim(), NAME_MAX) : undefined;
			if (session === undefined || title === undefined) {
				return bad(`sessions.rename: session and a title of 1 to ${NAME_MAX} characters are required.`);
			}
			return { ok: true, params: { session, title } };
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
		a.author === b.author &&
		sameStrings(a.unreadMentions, b.unreadMentions) &&
		a.createdAt === b.createdAt
	);
}

function sameQueue(a: readonly QueuedInput[], b: readonly QueuedInput[]): boolean {
	return (
		a.length === b.length &&
		a.every((queued, i) => {
			const other = b[i]!;
			return (
				queued.item === other.item &&
				queued.mode === other.mode &&
				queued.text === other.text &&
				queued.author === other.author &&
				queued.mine === other.mine
			);
		})
	);
}

function sameTranscriptUsage(a: TranscriptUsage | undefined, b: TranscriptUsage | undefined): boolean {
	if (a === undefined || b === undefined) return a === b;
	return a.contextTokens === b.contextTokens && a.cacheHitRate === b.cacheHitRate && a.costUsd === b.costUsd;
}

/**
 * Computes incremental `transcript.entries` ops (`set_run`, `set_queue`, `set_usage`, `append_thinking`, `append_text`, `upsert_entry`),
 * turning prefix-only growth of streaming assistant/tool text and thinking into compact delta ops.
 */
export function diffTranscriptSnapshot(prev: TranscriptEntriesSnap, next: TranscriptEntriesSnap): TranscriptOp[] {
	const ops: TranscriptOp[] = [];
	if (
		prev.run !== next.run ||
		prev.runError?.reason !== next.runError?.reason ||
		prev.runError?.detail !== next.runError?.detail
	) {
		ops.push({
			op: "set_run",
			run: next.run,
			...(next.runError !== undefined ? { runError: next.runError } : {}),
		});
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
			old.author === entry.author &&
			sameStrings(old.unreadMentions, entry.unreadMentions) &&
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
	// After the entries: a delivered input leaves the queue in the same frame its entry arrives in.
	if (!sameQueue(prev.queue ?? [], next.queue ?? [])) {
		ops.push({ op: "set_queue", queue: next.queue ?? [] });
	}
	if (next.usage !== undefined && !sameTranscriptUsage(prev.usage, next.usage)) {
		ops.push({ op: "set_usage", usage: next.usage });
	}
	return ops;
}

function sameStrings(a: readonly string[] | undefined, b: readonly string[] | undefined): boolean {
	if (a === undefined || b === undefined) return a === b;
	return a.length === b.length && a.every((text, i) => text === b[i]);
}

function sameInboxItem(a: InboxItem, b: InboxItem): boolean {
	return (
		a.id === b.id &&
		a.sessionId === b.sessionId &&
		a.sessionTitle === b.sessionTitle &&
		a.kind === b.kind &&
		a.title === b.title &&
		a.summary === b.summary &&
		a.why === b.why &&
		a.asker === b.asker &&
		a.question === b.question &&
		sameStrings(a.choices, b.choices) &&
		a.expiresAt === b.expiresAt &&
		a.canAnswer === b.canAnswer &&
		a.anchor?.session === b.anchor?.session &&
		a.anchor?.conversation === b.anchor?.conversation &&
		a.anchor?.entryId === b.anchor?.entryId &&
		a.createdAt === b.createdAt
	);
}

function sameInboxHistoryItem(a: InboxHistoryItem, b: InboxHistoryItem): boolean {
	return (
		a.id === b.id &&
		a.sessionId === b.sessionId &&
		a.sessionTitle === b.sessionTitle &&
		a.kind === b.kind &&
		a.title === b.title &&
		a.decision === b.decision &&
		a.outcome === b.outcome &&
		a.closedWhy === b.closedWhy &&
		a.why === b.why &&
		a.asker === b.asker &&
		a.by === b.by &&
		a.answer === b.answer &&
		a.anchor?.session === b.anchor?.session &&
		a.anchor?.conversation === b.anchor?.conversation &&
		a.anchor?.entryId === b.anchor?.entryId &&
		a.resolvedAt === b.resolvedAt
	);
}

/** Computes incremental `inbox.list` ops (`upsert_inbox`, `remove_inbox`, `upsert_history`). */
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

	const prevHistory = new Map((prev.history ?? []).map((item) => [item.id, item]));
	for (const item of next.history ?? []) {
		const old = prevHistory.get(item.id);
		if (old === undefined || !sameInboxHistoryItem(old, item)) {
			ops.push({ op: "upsert_history", item });
		}
	}
	return ops;
}

const UNIFIED_HUNK_RE = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)$/;

/**
 * Parses one file's unified diff (as returned by `@earendil-works/pi-roam/v1/vcs`'s `Vcs.patch`) into
 * structured `GitDiffHunk[]` rows, capped at `maxLines` so frames stay well below Chord's 1 MiB limit,
 * and reports whether lines were truncated by `maxLines`.
 */
export function parseUnifiedDiffHunksWithStatus(
	patchText: string,
	maxLines = 4_000,
): { readonly hunks: GitDiffHunk[]; readonly truncated: boolean } {
	if (patchText === "") return { hunks: [], truncated: false };
	const rawLines = patchText.split("\n");
	if (rawLines.at(-1) === "") rawLines.pop();

	const hunks: GitDiffHunk[] = [];
	let currentHeader: string | undefined;
	let currentLines: GitDiffLine[] = [];
	let oldLine = 0;
	let newLine = 0;
	let totalLines = 0;
	let truncated = false;

	const flush = (): void => {
		if (currentHeader !== undefined) {
			hunks.push({ header: currentHeader, lines: currentLines });
			currentHeader = undefined;
			currentLines = [];
		}
	};

	for (const raw of rawLines) {
		if (raw.startsWith("diff --git ") && (currentHeader !== undefined || hunks.length > 0)) {
			break;
		}
		const match = UNIFIED_HUNK_RE.exec(raw);
		if (match !== null) {
			flush();
			oldLine = Number.parseInt(match[1]!, 10);
			newLine = Number.parseInt(match[2]!, 10);
			currentHeader = raw;
			continue;
		}
		if (currentHeader === undefined) continue;
		if (raw.startsWith("\\")) continue;
		const prefix = raw[0];
		const isDiffLine = prefix === "+" || prefix === "-" || prefix === " " || raw === "";
		if (!isDiffLine) continue;
		if (totalLines >= maxLines) {
			truncated = true;
			break;
		}

		const text = raw.slice(1);
		if (prefix === "+") {
			currentLines.push({ kind: "add", newLine: newLine++, text });
			totalLines++;
		} else if (prefix === "-") {
			currentLines.push({ kind: "del", oldLine: oldLine++, text });
			totalLines++;
		} else {
			currentLines.push({ kind: "ctx", oldLine: oldLine++, newLine: newLine++, text });
			totalLines++;
		}
	}
	flush();
	return { hunks, truncated };
}

/**
 * Parses one file's unified diff (as returned by `@earendil-works/pi-roam/v1/vcs`'s `Vcs.patch`) into
 * structured `GitDiffHunk[]` rows, capped at `maxLines` so frames stay well below Chord's 1 MiB limit.
 */
export function parseUnifiedDiffHunks(patchText: string, maxLines = 4_000): GitDiffHunk[] {
	return parseUnifiedDiffHunksWithStatus(patchText, maxLines).hunks;
}

function sameTerminalRow(a: TerminalListItem, b: TerminalListItem): boolean {
	return a.id === b.id && a.title === b.title && a.running === b.running;
}

/** Computes incremental `terminals.list` ops (`upsert_terminal`, `remove_terminal`, `replace_terminals`). */
export function diffTerminalsSnapshot(prev: TerminalsListSnap, next: TerminalsListSnap): TerminalsOp[] {
	if (prev.state !== next.state) {
		return [
			{
				op: "replace_terminals",
				...(next.state !== undefined ? { state: next.state } : {}),
				rows: next.rows,
			},
		];
	}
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
