// The size of a conversation's context in tokens, from its committed entries.
//
// A copy of `contextOf` in Pi Roam's `plugins/transcript/conversation-figures.ts` (itself a copy of Durable's
// `estimateContext` and pi-ai's estimates): upstream publishes no such figure, so both engines must count the same way
// to show the same number. Check it against the original on every upstream upgrade.
//
// Committed state only, so a streamed token never changes it. Unknown (`undefined`) when the walk reaches the start of
// the loaded window before a measure or a head marker: the part held is not the whole.

import type { AssistantMessage, EntryRecord, UsageState } from "@earendil-works/pi-roam/v1/server";
import type { ConversationView } from "@earendil-works/pi-roam/v1/web";
import type { TranscriptUsage } from "./protocol.ts";

type Usage = AssistantMessage["usage"];
type Message = NonNullable<EntryRecord["model"]>[number];

/** Durable leaves these answers out of the model's context (`EXCLUDED_STOP_REASONS`). */
const EXCLUDED: ReadonlySet<string> = new Set(["aborted", "error", "deferred"]);
const NO_MESSAGES: readonly Message[] = [];
const CHARS_PER_TOKEN = 3.5;
const IMAGE_CHARS = 4800;

export function contextTokensOf(view: Pick<ConversationView, "entries" | "before">): number | undefined {
	const { entries } = view;
	let after = 0;
	for (let index = entries.length - 1; index >= 0; index--) {
		const entry = entries[index]!;
		const messages = contributed(entry.model ?? NO_MESSAGES);
		if (entry.head !== undefined) return after + estimate(messages) + keptOf(entries, index, entry.head);
		const measured = messages.findLastIndex(
			(message) => message.role === "assistant" && measuredTokens(message.usage) > 0,
		);
		if (measured !== -1) {
			const answer = messages[measured] as AssistantMessage;
			return measuredTokens(answer.usage) + estimate(messages.slice(measured + 1)) + after;
		}
		after += estimate(messages);
	}
	return view.before === undefined ? after : undefined;
}

/**
 * Cache hit rate of the newest committed assistant message with a non-empty prompt (`input + cacheRead + cacheWrite > 0`),
 * walking across head markers just as upstream's `newestRequest` + `cacheHitRate` do. Omitted when none exists.
 */
export function cacheHitRateOf(view: Pick<ConversationView, "entries">): number | undefined {
	const { entries } = view;
	for (let index = entries.length - 1; index >= 0; index--) {
		const entry = entries[index]!;
		const messages = entry.model ?? NO_MESSAGES;
		for (let m = messages.length - 1; m >= 0; m--) {
			const message = messages[m]!;
			if (message.role !== "assistant") continue;
			const usage = (message as Partial<AssistantMessage>).usage;
			if (usage === undefined || typeof usage !== "object") continue;
			const input = typeof usage.input === "number" && Number.isFinite(usage.input) ? usage.input : 0;
			const cacheRead =
				typeof usage.cacheRead === "number" && Number.isFinite(usage.cacheRead) ? usage.cacheRead : 0;
			const cacheWrite =
				typeof usage.cacheWrite === "number" && Number.isFinite(usage.cacheWrite) ? usage.cacheWrite : 0;
			const prompt = input + cacheRead + cacheWrite;
			if (prompt > 0) return cacheRead / prompt;
		}
	}
	return undefined;
}

/**
 * Total conversation spend in USD from `docs["pi.usage"]` (`models` + `tools`), mirroring upstream `spentOf`.
 * Never estimates from `view.entries`, since the loaded window may be partial; returns `0` when no ledger exists.
 */
export function usageLedgerCostUsd(usageDoc: UsageState | undefined): number {
	if (usageDoc === undefined || typeof usageDoc !== "object") return 0;
	let total = 0;
	for (const bucket of [usageDoc.models, usageDoc.tools]) {
		if (bucket === undefined || typeof bucket !== "object") continue;
		for (const entry of Object.values(bucket)) {
			if (entry === undefined || typeof entry !== "object") continue;
			const cost = (entry as { readonly cost?: { readonly total?: unknown } }).cost?.total;
			if (typeof cost === "number" && Number.isFinite(cost)) total += cost;
		}
	}
	return total;
}

/** Committed-state usage figures (`docs/protocol.md` §2.6) for a non-null `ConversationView`. */
export function transcriptUsageOf(view: Pick<ConversationView, "entries" | "before" | "docs">): TranscriptUsage {
	const contextTokens = contextTokensOf(view);
	const cacheHitRate = cacheHitRateOf(view);
	const costUsd = usageLedgerCostUsd(view.docs?.["pi.usage"] as UsageState | undefined);
	return {
		...(contextTokens !== undefined ? { contextTokens } : {}),
		...(cacheHitRate !== undefined ? { cacheHitRate } : {}),
		costUsd,
	};
}

function contributed(messages: readonly Message[]): readonly Message[] {
	return messages.filter((message) => message.role !== "assistant" || !EXCLUDED.has(message.stopReason));
}

/** The entries the head marker at `marker` keeps: those before it from entry `head` on, other markers aside. */
function keptOf(entries: readonly EntryRecord[], marker: number, head: number): number {
	let tokens = 0;
	for (let index = marker - 1; index >= 0; index--) {
		const entry = entries[index]!;
		if (entry.id < head) break;
		if (entry.head === undefined) tokens += estimate(contributed(entry.model ?? NO_MESSAGES));
	}
	return tokens;
}

function measuredTokens(usage: Usage | undefined): number {
	if (usage === undefined || typeof usage !== "object") return 0;
	const total = typeof usage.totalTokens === "number" && Number.isFinite(usage.totalTokens) ? usage.totalTokens : 0;
	if (total > 0) return total;
	const input = typeof usage.input === "number" && Number.isFinite(usage.input) ? usage.input : 0;
	const output = typeof usage.output === "number" && Number.isFinite(usage.output) ? usage.output : 0;
	const cacheRead = typeof usage.cacheRead === "number" && Number.isFinite(usage.cacheRead) ? usage.cacheRead : 0;
	const cacheWrite = typeof usage.cacheWrite === "number" && Number.isFinite(usage.cacheWrite) ? usage.cacheWrite : 0;
	return input + output + cacheRead + cacheWrite;
}

function estimate(messages: readonly Message[]): number {
	let tokens = 0;
	for (const message of messages) tokens += messageTokens(message);
	return tokens;
}

function messageTokens(message: Message): number {
	switch (message.role) {
		case "system":
			return (
				tokensOf(systemText(message).length) + toolsTokens(message.toolsAdded) + toolsTokens(message.toolsRemoved)
			);
		case "user":
		case "toolResult":
			return tokensOf(contentChars(message.content));
		case "assistant": {
			let chars = 0;
			for (const block of message.content) {
				if (block.type === "text") chars += block.text.length;
				else if (block.type === "thinking") chars += block.thinking.length;
				else chars += block.name.length + jsonOf(block.arguments).length;
			}
			return tokensOf(chars);
		}
	}
}

function tokensOf(chars: number): number {
	return Math.ceil(chars / CHARS_PER_TOKEN);
}

function systemText(message: Extract<Message, { role: "system" }>): string {
	const content =
		typeof message.content === "string" ? message.content : message.content.map((block) => block.text).join("\n");
	const parts = [content];
	for (const section of Object.values(message.sections ?? {})) if (section !== null) parts.push(section);
	return parts.filter((part) => part.length > 0).join("\n\n");
}

function toolsTokens(tools: readonly unknown[] | undefined): number {
	return tools === undefined || tools.length === 0 ? 0 : tokensOf(jsonOf(tools).length);
}

function jsonOf(value: unknown): string {
	try {
		return JSON.stringify(value) ?? "undefined";
	} catch {
		return "[unserializable]";
	}
}

function contentChars(content: string | readonly { readonly type: string; readonly text?: string }[]): number {
	if (typeof content === "string") return content.length;
	let chars = 0;
	for (const block of content) {
		chars += block.type === "text" ? (heldChars(block) ?? block.text?.length ?? 0) : IMAGE_CHARS;
	}
	return chars;
}

/** What a block the feed emptied held: the model was sent the block itself. */
function heldChars(block: object): number | undefined {
	const held = (block as { readonly emptied?: unknown }).emptied;
	if (typeof held !== "object" || held === null || !("type" in held)) return undefined;
	if (held.type === "image") return IMAGE_CHARS;
	return "chars" in held && typeof held.chars === "number" ? held.chars : undefined;
}
