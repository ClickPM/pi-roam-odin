// The size of a conversation's context in tokens, from its committed entries.
//
// A copy of `contextOf` in Pi Roam's `plugins/transcript/conversation-figures.ts` (itself a copy of Durable's
// `estimateContext` and pi-ai's estimates): upstream publishes no such figure, so both engines must count the same way
// to show the same number. Check it against the original on every upstream upgrade.
//
// Committed state only, so a streamed token never changes it. Unknown (`undefined`) when the walk reaches the start of
// the loaded window before a measure or a head marker: the part held is not the whole.

import type { AssistantMessage, EntryRecord } from "@earendil-works/pi-roam/v1/server";
import type { ConversationView } from "@earendil-works/pi-roam/v1/web";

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

function measuredTokens(usage: Usage): number {
	return usage.totalTokens || usage.input + usage.output + usage.cacheRead + usage.cacheWrite;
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
