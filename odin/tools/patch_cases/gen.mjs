// Generates plugin/test/fixtures/patch.cases.json using the upstream parser
// (`vendor/pi/apps/roam/plugins/vcs/patch.ts`) and upstream split pairing
// (`vendor/pi/apps/roam/plugins/vcs/diff-lines.tsx:splitRows`), so Odin's
// `proto/patch.odin` can be verified 1:1 against every note, hunk, line,
// line number, noNewline flag, and split row pair.
// Run `node odin/tools/patch_cases/gen.mjs`, then `(cd plugin && npm run format)`.
import fs from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { parsePatch } from "../../../vendor/pi/apps/roam/plugins/vcs/patch.ts";

function loadUpstreamSplitRows() {
	const srcUrl = new URL("../../../vendor/pi/apps/roam/plugins/vcs/diff-lines.tsx", import.meta.url);
	const src = fs.readFileSync(srcUrl, "utf8");
	const match = /function\s+splitRows\s*\(/.exec(src);
	if (!match) {
		throw new Error(`Could not locate function splitRows in ${srcUrl.pathname}`);
	}
	const start = match.index;
	let i = src.indexOf("{", start);
	if (i < 0) {
		throw new Error(`Could not locate opening brace of splitRows in ${srcUrl.pathname}`);
	}
	let depth = 0;
	let inSingle = false;
	let inDouble = false;
	let inTemplate = false;
	let inLineComment = false;
	let inBlockComment = false;
	let end = -1;
	for (; i < src.length; i++) {
		const ch = src[i];
		const next = src[i + 1];
		if (inLineComment) {
			if (ch === "\n") inLineComment = false;
			continue;
		}
		if (inBlockComment) {
			if (ch === "*" && next === "/") {
				inBlockComment = false;
				i++;
			}
			continue;
		}
		if (inSingle) {
			if (ch === "\\") i++;
			else if (ch === "'") inSingle = false;
			continue;
		}
		if (inDouble) {
			if (ch === "\\") i++;
			else if (ch === '"') inDouble = false;
			continue;
		}
		if (inTemplate) {
			if (ch === "\\") i++;
			else if (ch === "`") inTemplate = false;
			continue;
		}
		if (ch === "/" && next === "/") {
			inLineComment = true;
			i++;
			continue;
		}
		if (ch === "/" && next === "*") {
			inBlockComment = true;
			i++;
			continue;
		}
		if (ch === "'") {
			inSingle = true;
			continue;
		}
		if (ch === '"') {
			inDouble = true;
			continue;
		}
		if (ch === "`") {
			inTemplate = true;
			continue;
		}
		if (ch === "{") depth++;
		else if (ch === "}") {
			depth--;
			if (depth === 0) {
				end = i + 1;
				break;
			}
		}
	}
	if (end < 0) {
		throw new Error(`Unbalanced braces while extracting splitRows from ${srcUrl.pathname}`);
	}
	const fnTs = src.slice(start, end);
	const fnJs = stripTypeScriptTypes(fnTs, { mode: "strip" });
	const fn = new Function(`${fnJs}\nreturn splitRows;`)();
	if (typeof fn !== "function") {
		throw new Error("Extracted splitRows is not a function");
	}
	return fn;
}

const splitRows = loadUpstreamSplitRows();

const CASES = [
	{
		name: "normal_modify",
		patch: [
			"diff --git a/src/app.odin b/src/app.odin",
			"index 1111111..2222222 100644",
			"--- a/src/app.odin",
			"+++ b/src/app.odin",
			"@@ -10,4 +10,5 @@ main :: proc() {",
			" \ta := 1",
			"-\tb := 2",
			"+\tb := 3",
			"+\tc := a + b",
			" \treturn",
			"",
		].join("\n"),
	},
	{
		name: "multi_hunk",
		patch: [
			"diff --git a/src/ui/menu.odin b/src/ui/menu.odin",
			"index aaaaaaa..bbbbbbb 100644",
			"--- a/src/ui/menu.odin",
			"+++ b/src/ui/menu.odin",
			"@@ -1,3 +1,4 @@",
			" package ui",
			"+// header comment",
			" ",
			" Foo :: struct {}",
			"@@ -42,4 +43,2 @@ helper :: proc()",
			" \tx := 1",
			"-\ty := 2",
			"-\tz := 3",
			" \treturn x",
			"",
		].join("\n"),
	},
	{
		name: "added_file",
		patch: [
			"diff --git a/new_file.txt b/new_file.txt",
			"new file mode 100644",
			"index 0000000..e69de29",
			"--- /dev/null",
			"+++ b/new_file.txt",
			"@@ -0,0 +1,3 @@",
			"+first line",
			"+",
			"+third line",
			"",
		].join("\n"),
	},
	{
		name: "deleted_file",
		patch: [
			"diff --git a/old_file.txt b/old_file.txt",
			"deleted file mode 100644",
			"index 1234567..0000000",
			"--- a/old_file.txt",
			"+++ /dev/null",
			"@@ -1,2 +0,0 @@",
			"-gone 1",
			"-gone 2",
			"",
		].join("\n"),
	},
	{
		name: "rename_with_edit",
		patch: [
			"diff --git a/old_name.odin b/new_name.odin",
			"similarity index 88%",
			"rename from old_name.odin",
			"rename to new_name.odin",
			"index 1111111..2222222 100644",
			"--- a/old_name.odin",
			"+++ b/new_name.odin",
			"@@ -1,3 +1,3 @@",
			" line 1",
			"-old line 2",
			"+new line 2",
			" line 3",
			"",
		].join("\n"),
	},
	{
		name: "rename_only",
		patch: [
			"diff --git a/a.txt b/b.txt",
			"similarity index 100%",
			"rename from a.txt",
			"rename to b.txt",
			"",
		].join("\n"),
	},
	{
		name: "copy_only",
		patch: [
			"diff --git a/orig.txt b/copied.txt",
			"similarity index 100%",
			"copy from orig.txt",
			"copy to copied.txt",
			"",
		].join("\n"),
	},
	{
		name: "mode_only",
		patch: [
			"diff --git a/scripts/run.sh b/scripts/run.sh",
			"old mode 100644",
			"new mode 100755",
			"",
		].join("\n"),
	},
	{
		name: "binary_files_line",
		patch: [
			"diff --git a/icon.png b/icon.png",
			"index 1111111..2222222 100644",
			"Binary files a/icon.png and b/icon.png differ",
			"",
		].join("\n"),
	},
	{
		name: "git_binary_patch",
		patch: [
			"diff --git a/data.bin b/data.bin",
			"new file mode 100644",
			"index 0000000..abcdef0",
			"GIT binary patch",
			"literal 4",
			"LcmZQzU|<0R002M$",
			"",
		].join("\n"),
	},
	{
		name: "no_newline_old_only",
		patch: [
			"diff --git a/eof.txt b/eof.txt",
			"--- a/eof.txt",
			"+++ b/eof.txt",
			"@@ -1,2 +1,2 @@",
			" keep",
			"-without eof",
			"\\ No newline at end of file",
			"+with eof",
			"",
		].join("\n"),
	},
	{
		name: "no_newline_new_only",
		patch: [
			"diff --git a/eof.txt b/eof.txt",
			"--- a/eof.txt",
			"+++ b/eof.txt",
			"@@ -1,2 +1,2 @@",
			" keep",
			"-with eof",
			"+without eof",
			"\\ No newline at end of file",
			"",
		].join("\n"),
	},
	{
		name: "no_newline_both_sides",
		patch: [
			"diff --git a/eof.txt b/eof.txt",
			"--- a/eof.txt",
			"+++ b/eof.txt",
			"@@ -1 +1 @@",
			"-old no eof",
			"\\ No newline at end of file",
			"+new no eof",
			"\\ No newline at end of file",
			"",
		].join("\n"),
	},
	{
		name: "spaces_and_cjk_filenames",
		patch: [
			'diff --git "a/dir with space/\\344\\270\\255\\346\\226\\207.txt" "b/dir with space/\\344\\270\\255\\346\\226\\207.txt"',
			"rename from dir with space/旧名 文件.txt",
			"rename to dir with space/中文 文件.txt",
			"--- a/dir with space/旧名 文件.txt",
			"+++ b/dir with space/中文 文件.txt",
			"@@ -1 +1 @@",
			"-旧内容",
			"+新内容：包含中文与 emoji 🚀",
			"",
		].join("\n"),
	},
	{
		name: "tricky_content_prefixes",
		patch: [
			"diff --git a/tricky.md b/tricky.md",
			"--- a/tricky.md",
			"+++ b/tricky.md",
			"@@ -1,5 +1,6 @@ tricky section",
			" +++ context triple plus",
			" --- context triple minus",
			" @@ -1,2 +1,2 @@ context hunk-like",
			" diff --git a/x b/x context",
			"---- removed triple minus",
			"++++ added triple plus",
			"+@@ -99 +99 @@ added hunk-like",
			"+diff --git a/fake b/fake",
			"",
		].join("\n"),
	},
	{
		name: "truncated_mid_hunk",
		patch: [
			"diff --git a/big.txt b/big.txt",
			"--- a/big.txt",
			"+++ b/big.txt",
			"@@ -1,100 +1,100 @@",
			" line 1",
			"-line 2",
			"+line 2 changed",
			" line 3",
		].join("\n"),
	},
	{
		name: "crlf_content_lines",
		patch: [
			"diff --git a/win.txt b/win.txt",
			"--- a/win.txt",
			"+++ b/win.txt",
			"@@ -1,3 +1,3 @@",
			" ctx\r",
			"-old\r",
			"+new\r",
			" end\r",
			"",
		].join("\n"),
	},
	{
		name: "crlf_every_line",
		patch: [
			"diff --git a/win2.txt b/win2.txt",
			"--- a/win2.txt",
			"+++ b/win2.txt",
			"@@ -1,2 +1,2 @@",
			"-a",
			"+b",
			" c",
			"",
		].join("\r\n"),
	},
	{
		name: "empty_context_line_and_second_file_stopped",
		patch: [
			"diff --git a/first.txt b/first.txt",
			"--- a/first.txt",
			"+++ b/first.txt",
			"@@ -1,3 +1,3 @@",
			" a",
			"",
			"-b",
			"+c",
			"diff --git a/second.txt b/second.txt",
			"--- a/second.txt",
			"+++ b/second.txt",
			"@@ -1 +1 @@",
			"-ignored",
			"+ignored",
			"",
		].join("\n"),
	},
	{
		name: "split_add_then_remove_and_uneven_runs",
		patch: [
			"diff --git a/src/split.odin b/src/split.odin",
			"--- a/src/split.odin",
			"+++ b/src/split.odin",
			"@@ -1,10 +1,10 @@ split_demo :: proc() {",
			" keep_start",
			"+add_first_1",
			"+add_first_2",
			"-rem_after_add_1",
			"-rem_after_add_2",
			"-rem_after_add_3",
			"+add_paired_1",
			" keep_mid",
			"-rem_1",
			"+add_1",
			"+add_2",
			"+add_3",
			" keep_end",
			"",
		].join("\n"),
	},
	{
		name: "empty_patch",
		patch: "",
	},
];

const out = CASES.map(({ name, patch }) => {
	const parsed = parsePatch(patch);
	const split = splitRows(parsed.rows);
	return {
		name,
		patch,
		notes: parsed.notes,
		rows: parsed.rows.map((r) =>
			r.kind === "hunk"
				? { kind: "hunk", oldStart: r.oldStart, newStart: r.newStart, section: r.section }
				: {
						kind: "line",
						change: r.change,
						...(r.old !== undefined ? { old: r.old } : {}),
						...(r.new !== undefined ? { new: r.new } : {}),
						text: r.text,
						noNewline: r.noNewline,
					},
		),
		split: split.map((s) =>
			s.kind === "hunk"
				? { kind: "hunk", row: s.row }
				: {
						kind: "pair",
						...(s.left !== undefined ? { left: s.left } : {}),
						...(s.right !== undefined ? { right: s.right } : {}),
					},
		),
	};
});

fs.writeFileSync(
	new URL("../../../plugin/test/fixtures/patch.cases.json", import.meta.url),
	`${JSON.stringify({ cases: out }, null, "\t")}\n`,
);
console.log(`${out.length} patch cases generated`);
