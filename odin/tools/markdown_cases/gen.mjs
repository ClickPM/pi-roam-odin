// Writes plugin/test/fixtures/markdown.cases.json: what the upstream parser shows for each source,
// so the Odin parser can be checked against it. Run `npm install --ignore-scripts && node gen.mjs`
// here, then `npm run format` in plugin/. The versions are pinned to the ones Pi Roam 1.11 bundles:
// marked-cjk-friendly 0.1.4 breaks Latin emphasis with this elanor-markdown.
//
// Dump format, one block a line, children indented by one space:
//   P <runs>   H1..H6 <runs>   HR   Q   C <language>|<code>   I * / I 3. [x] / [ ]
//   T <columns> then " H <cells>" and " R <cells>", a cell being [<s|c|e|-><runs>] (start, center, end, unset)
// A run is {<b c i s>@<url>|<text>}; a line break inside text is ⏎ between runs. An image is a link
// named by its alternative text, or its address. Backslashes and line breaks in text are escaped.
import fs from "node:fs";
import { MarkdownBlocks, parse, parseBlock } from "@earendil-works/elanor-markdown/core";

const FLAG = { strong: "b", emphasis: "i", strikethrough: "s" };
const esc = (text) => text.replace(/\\/g, "\\\\").replace(/\n/g, "\\n").replace(/\u00a0/g, " ");

function collect(nodes, flags = "", url = "", out = []) {
	for (const node of nodes) {
		const push = (text, f = flags, u = url) => {
			if (!text) return;
			const key = [...new Set(f)].sort().join("");
			const last = out.at(-1);
			if (last && last[0] === key && last[1] === u) last[2] += text;
			else out.push([key, u, text]);
		};
		if (node.type === "text") {
			node.value.split("\n").forEach((part, i) => {
				if (i > 0) out.push(["⏎"]);
				push(part);
			});
		} else if (node.type === "break") out.push(["⏎"]);
		else if (node.type === "inlineCode") push(node.code, `${flags}c`);
		else if (FLAG[node.type]) collect(node.children, flags + FLAG[node.type], url, out);
		else if (node.type === "link") collect(node.children, flags, node.target.kind === "web" ? node.target.href : url, out);
		else if (node.type === "image") push(node.alt || node.src, flags, node.src);
		else throw new Error(`unsupported ${node.type}`);
	}
	return out;
}

const runs = (nodes) =>
	collect(nodes)
		.map(([f, u, t]) => (f === "⏎" ? f : `{${f}${u ? `@${u}` : ""}|${esc(t)}}`))
		.join("");

function dump(nodes, pad = "") {
	const out = [];
	for (const node of nodes) {
		switch (node.type) {
			case "paragraph": out.push(`${pad}P ${runs(node.children)}`); break;
			case "heading": out.push(`${pad}H${node.depth} ${runs(node.children)}`); break;
			case "thematicBreak": out.push(`${pad}HR`); break;
			case "blockquote": out.push(`${pad}Q`, ...dump(node.children, `${pad} `)); break;
			case "codeBlock": out.push(`${pad}C ${node.language ?? ""}|${esc(node.code)}`); break;
			case "list":
				node.children.forEach((item, i) => {
					const task = item.task ? (item.task.checked ? " [x]" : " [ ]") : "";
					out.push(`${pad}I ${node.ordered ? `${node.start + i}.` : "*"}${task}`, ...dump(item.children, `${pad} `));
				});
				break;
			case "table": {
				const row = (r) => r.children.map((c) => `[${c.align ? c.align[0] : "-"}${runs(c.children)}]`).join("");
				out.push(`${pad}T ${node.head.children.length}`, `${pad} H ${row(node.head)}`, ...node.body.map((r) => `${pad} R ${row(r)}`));
				break;
			}
			default: throw new Error(`unsupported ${node.type}`);
		}
	}
	return out;
}

const final = (source) => dump(parse(source, { breaks: true })).join("\n");

/** What shows after each character is typed, as [characters typed, dump], when it changes. */
function writing(source) {
	const blocks = new MarkdownBlocks();
	const out = [];
	let typed = "";
	let count = 0;
	for (const character of source) {
		typed += character;
		count++;
		const { settled, open, growing } = blocks.update(typed, { writing: true });
		const shown = [...settled, ...open]
			.flatMap((block) => dump(parseBlock(block, { breaks: true, open: block === growing }).nodes))
			.join("\n")
			.trimEnd();
		if (shown !== (out.at(-1)?.[1] ?? "")) out.push([count, shown]);
	}
	return out;
}

const { sources, tables, writingSources } = JSON.parse(fs.readFileSync(new URL("sources.json", import.meta.url)));

// Tables are also checked on seeded random ones: cells, delimiter rows and what follows them.
let seed = 777;
const random = (n) => (seed = (seed * 1103515245 + 12345) & 0x7fffffff, (seed >> 8) % n);
const pick = (list) => list[random(list.length)];
const cells = ["a", "名称", "`c`", "**b**", "x y", "", "1", "\\|", "[l](https://a.b)", "`p|q`", "*i", "中文说明"];
const delimiters = ["---", ":--", "--:", ":-:", "-", "--"];
function randomTable() {
	const columns = 1 + random(4);
	const pipes = random(4) !== 0;
	const line = (n, list) => {
		const text = Array.from({ length: n }, () => pick(list)).join(" | ");
		return pipes ? `| ${text} |` : text;
	};
	const lines = random(3) === 0 ? [pick(["文字", "- x", "> q", "# h", ""])] : [];
	lines.push(line(columns, cells), line(random(8) === 0 ? 1 + random(4) : columns, delimiters));
	for (let rows = random(4); rows > 0; rows--) lines.push(line(random(4) === 0 ? 1 + random(5) : columns, cells));
	if (random(2) === 0) lines.push(pick(["", "after", "\nafter", "- li", "# h", "> q", "---", "```\nx\n```"]));
	const lead = pick(["", "", "", "- ", "> "]);
	return lines.join("\n").split("\n").map((text, i) => (lead === "- " && i > 0 ? "  " : lead) + text).join("\n");
}

const cases = [...sources, ...tables, ...Array.from({ length: 150 }, randomTable)].map((source) => ({ source, final: final(source) }));
const streams = writingSources.map((source) => ({ source, writing: writing(source) }));
const lines = (list) => list.map((item) => `\t\t${JSON.stringify(item)}`).join(",\n");
fs.writeFileSync(
	new URL("../../../plugin/test/fixtures/markdown.cases.json", import.meta.url),
	`{\n\t"cases": [\n${lines(cases)}\n\t],\n\t"streams": [\n${lines(streams)}\n\t]\n}\n`,
);
console.log(`${cases.length} cases, ${streams.length} streams`);
