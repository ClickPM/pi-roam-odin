// Generates plugin/test/fixtures/panes.cases.json using the upstream pane layout tree
// (`vendor/pi/apps/roam/plugins/layout/tree.ts`) with a fixed PRNG seed, so Odin's
// `ui/panes.odin` can be verified step-by-step against upstream tree structure, shares,
// tab ordering, active tabs, close focus, resize clamping, and neighbour geometry.
//
// Usage (requires Node >= 22.18 / 26 with TS type stripping):
//   node odin/tools/pane_cases/gen.mjs
//   (cd plugin && npm run format)

import fs from "node:fs";
import {
	activatePane,
	applyPaneEdit,
	closePanes,
	groupsOf,
	movePane,
	neighbourOf,
	openPane,
	pairShare,
	panesOf,
	paneTree,
	splitPane,
} from "../../../vendor/pi/apps/roam/plugins/layout/tree.ts";

const ALL_PANES = [
	"chat",
	"changes",
	"files",
	"terminals",
	"session_settings",
	"session_info",
];

const EDGES = ["left", "right", "top", "bottom"];
const DIRS = ["left", "right", "up", "down"];

function mulberry32(seed) {
	let a = seed >>> 0;
	return () => {
		a = (a + 0x6d2b79f5) >>> 0;
		let t = Math.imul(a ^ (a >>> 15), 1 | a);
		t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
		return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
	};
}

function pick(rng, arr) {
	return arr[Math.floor(rng() * arr.length)];
}

function roundShare(v) {
	return Math.round(v * 1e9) / 1e9;
}

function snapNode(node) {
	if (node.kind === "group") {
		return {
			k: "g",
			t: [...node.tabs],
			a: node.active,
		};
	}
	return {
		k: "s",
		d: node.direction,
		z: node.sizes.map(roundShare),
		c: node.children.map(snapNode),
	};
}

function neighbourMap(tree) {
	const groups = groupsOf(tree);
	const indexOfGroup = new Map(groups.map((g, i) => [g.paneGroup, i]));
	const out = [];
	for (const g of groups) {
		const sample = g.active ?? g.tabs[0];
		if (!sample) continue;
		const row = [];
		for (const dir of DIRS) {
			const n = neighbourOf(tree, sample, dir);
			row.push(n ? indexOfGroup.get(n.paneGroup) : -1);
		}
		out.push(row);
	}
	return out;
}

function runSequence(name, initialPanes, opsBuilder) {
	let tree = paneTree(initialPanes);
	const steps = [];
	const helper = {
		getTree: () => tree,
		open(pane, anchor = null) {
			tree = anchor === null ? openPane(tree, pane) : openPane(tree, pane, anchor);
			steps.push({ op: "open", pane, anchor, tree: snapNode(tree), nb: neighbourMap(tree) });
		},
		activate(pane) {
			tree = activatePane(tree, pane);
			steps.push({ op: "activate", pane, tree: snapNode(tree), nb: neighbourMap(tree) });
		},
		split(pane, groupIdx, edge) {
			const groups = groupsOf(tree);
			const target = groups[groupIdx];
			if (!target) return;
			tree = splitPane(tree, pane, target.paneGroup, edge);
			steps.push({ op: "split", pane, gi: groupIdx, edge, tree: snapNode(tree), nb: neighbourMap(tree) });
		},
		move(pane, groupIdx, before = null) {
			const groups = groupsOf(tree);
			const target = groups[groupIdx];
			if (!target) return;
			tree = movePane(tree, pane, target.paneGroup, before);
			steps.push({ op: "move", pane, gi: groupIdx, before, tree: snapNode(tree), nb: neighbourMap(tree) });
		},
		close(closed, focused = null) {
			const res = closePanes(tree, closed, focused ?? undefined);
			tree = res.tree;
			steps.push({
				op: "close",
				closed,
				focused,
				focus: res.focus ?? null,
				tree: snapNode(tree),
				nb: neighbourMap(tree),
			});
		},
		resize(direction, firstIdx, secondIdx, share) {
			const groups = groupsOf(tree);
			const first = groups[firstIdx];
			const second = groups[secondIdx];
			if (!first || !second) return;
			tree = applyPaneEdit(tree, {
				kind: "resize",
				direction,
				first: first.paneGroup,
				second: second.paneGroup,
				share,
			});
			steps.push({
				op: "resize",
				dir: direction,
				fi: firstIdx,
				si: secondIdx,
				share: roundShare(share),
				tree: snapNode(tree),
				nb: neighbourMap(tree),
			});
		},
	};
	opsBuilder(helper);
	return { name, initial: initialPanes, steps };
}

function collectSplitDividers(node, groupsIndexMap, out) {
	if (node.kind !== "split") return;
	for (let i = 0; i + 1 < node.children.length; i++) {
		const leftFirst = groupsOf(node.children[i])[0];
		const rightFirst = groupsOf(node.children[i + 1])[0];
		if (leftFirst && rightFirst) {
			out.push({
				dir: node.direction,
				fi: groupsIndexMap.get(leftFirst.paneGroup),
				si: groupsIndexMap.get(rightFirst.paneGroup),
				before: node.sizes[i],
				after: node.sizes[i + 1],
			});
		}
	}
	for (const ch of node.children) {
		collectSplitDividers(ch, groupsIndexMap, out);
	}
}

const sequences = [];

// 1. Hand-crafted edge cases: 4-way split, same-direction merge, share inheritance on close, nested resize, L-shape neighbours.
sequences.push(
	runSequence("four_way_and_merge_close", ["chat", "changes", "files", "terminals"], (h) => {
		h.split("changes", 0, "right");
		h.split("files", 0, "right");
		h.split("terminals", 1, "bottom");
		h.resize("row", 0, 1, 0.7);
		h.resize("column", 1, 2, 0.3);
		h.close(["files"], "files");
		h.close(["terminals"], "terminals");
		h.open("files", "chat");
		h.split("files", 1, "left");
		h.move("files", 0, "chat");
		h.move("files", 0, null);
		h.split("files", 0, "top");
		h.close(["changes"], "changes");
	}),
);

sequences.push(
	runSequence("share_transfer_prev_and_next", ["chat", "changes", "files", "terminals", "session_info"], (h) => {
		h.split("changes", 0, "right");
		h.split("files", 1, "right");
		h.split("terminals", 2, "right");
		h.split("session_info", 3, "right");
		// Close middle -> gives share to previous sibling
		h.close(["files"], "files");
		// Close first -> gives share to next sibling
		h.close(["chat"], "chat");
		// Close last -> gives share to previous sibling
		h.close(["session_info"], "session_info");
		// Reopen chat without anchor -> lands in first group
		h.open("chat", null);
		// Close all remaining in one batch
		h.close(["changes", "terminals"], "terminals");
	}),
);

sequences.push(
	runSequence("six_groups_resize_bounds", ALL_PANES, (h) => {
		for (const p of ALL_PANES.slice(1)) {
			h.split(p, 0, "right");
		}
		// Resize extreme deltas on 6-child row split (pair sum < 2 * MIN_SHARE on first two)
		h.resize("row", 0, 1, pairShare(0.03125, 0.03125, 0.01));
		h.resize("row", 0, 1, pairShare(0.03125, 0.03125, -0.01));
		h.resize("row", 1, 2, 0.9);
		h.resize("row", 4, 5, 0.1);
		h.move("session_info", 0, "chat");
		h.split("session_info", 0, "bottom");
		h.resize("column", 0, 1, 0.8);
		h.close(["session_settings", "terminals"], "terminals");
	}),
);

// 2. Deterministic random sequences (fixed seed, 40 sequences x 12 steps = 480 random steps).
const rng = mulberry32(0x51a3c501);

for (let seqIdx = 0; seqIdx < 40; seqIdx++) {
	const initCount = 1 + Math.floor(rng() * 4);
	const shuffled = [...ALL_PANES].sort(() => rng() - 0.5);
	const initial = shuffled.slice(0, initCount);
	if (!initial.includes("chat")) initial[0] = "chat";

	sequences.push(
		runSequence(`rand_${String(seqIdx).padStart(2, "0")}`, initial, (h) => {
			for (let step = 0; step < 12; step++) {
				const tree = h.getTree();
				const groups = groupsOf(tree);
				const openPanes = panesOf(tree);
				const closedPanes = ALL_PANES.filter((p) => !openPanes.includes(p));
				const roll = rng();

				if (openPanes.length === 0 || (closedPanes.length > 0 && roll < 0.2)) {
					const p = closedPanes.length > 0 ? pick(rng, closedPanes) : pick(rng, ALL_PANES);
					const anchor = rng() < 0.7 && openPanes.includes("chat") ? "chat" : null;
					h.open(p, anchor);
				} else if (roll < 0.48) {
					// Split a pane onto a group edge (either its own group if >1 tab, or another group)
					const pane = pick(rng, openPanes);
					const gi = Math.floor(rng() * groups.length);
					const edge = pick(rng, EDGES);
					h.split(pane, gi, edge);
				} else if (roll < 0.68) {
					// Move a pane within or across groups
					const pane = pick(rng, openPanes);
					const gi = Math.floor(rng() * groups.length);
					const tgtTabs = groups[gi].tabs;
					const before = rng() < 0.5 || tgtTabs.length === 0 ? null : pick(rng, tgtTabs);
					h.move(pane, gi, before);
				} else if (roll < 0.82) {
					// Resize an existing split divider
					const gMap = new Map(groups.map((g, i) => [g.paneGroup, i]));
					const divs = [];
					collectSplitDividers(tree, gMap, divs);
					if (divs.length > 0) {
						const d = pick(rng, divs);
						const delta = (rng() - 0.5) * 0.8;
						const share = pairShare(d.before, d.after, delta);
						h.resize(d.dir, d.fi, d.si, share);
					} else {
						h.activate(pick(rng, openPanes));
					}
				} else if (roll < 0.92 && openPanes.length > 1) {
					// Close 1 or 2 panes (keeping at least 1 pane most of the time)
					const count = openPanes.length > 2 && rng() < 0.25 ? 2 : 1;
					const pool = [...openPanes].sort(() => rng() - 0.5);
					const toClose = pool.slice(0, count);
					const focused = pick(rng, openPanes);
					h.close(toClose, focused);
				} else {
					h.activate(pick(rng, openPanes));
				}
			}
		}),
	);
}

const outPath = new URL("../../../plugin/test/fixtures/panes.cases.json", import.meta.url);
const payload = {
	generator: "odin/tools/pane_cases/gen.mjs",
	upstream: "vendor/pi/apps/roam/plugins/layout/tree.ts",
	seed: "0x51a3c501",
	sequences,
};
const json = `${JSON.stringify(payload)}\n`;
fs.writeFileSync(outPath, json, "utf8");
const totalSteps = sequences.reduce((acc, s) => acc + s.steps.length, 0);
console.log(`Wrote ${sequences.length} sequences (${totalSteps} steps, ${Buffer.byteLength(json)} bytes) to ${outPath.pathname}`);
