// Unit tests for the Classic Page Bridge (`plugin/web.tsx` & `plugin/probe.ts`):
// - Ticket URL conversion (`http:` -> `ws:`, `https:` -> `wss:`)
// - Browser zero-side-effect guard (`defineFacet` in SSR / ordinary browsers / upstream non-Remastered shell)
// - Native host activation & late host injection (`__piOdinHost`, `webkit.messageHandlers.piOdin`, `pi-odin-ready`)
// - Two-phase flicker-free return handshake (`reveal -> 2x requestAnimationFrame -> painted`)
// - Safe-area & `calc(100vw - ...)` CSS variable resolution, theme sync, and mirror payload sanitization

import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import type { FacetHost, FacetSelf, P4Principal } from "@earendil-works/p4/v1";
import {
	observeOdinHost,
	parseCssLengthPx,
	readResolvedTheme,
	readSafeAreas,
	resolveOdinHost,
	sanitizeMirrorPayload,
	schedulePaintedHandshake,
	toStreamWebSocketUrl,
} from "../probe.ts";
import webFacet, { ToggleEngine } from "../web.tsx";

const originalWindowDescriptor = Object.getOwnPropertyDescriptor(globalThis, "window");

function restoreGlobalWindow(): void {
	if (originalWindowDescriptor !== undefined) {
		Object.defineProperty(globalThis, "window", originalWindowDescriptor);
	} else {
		Reflect.deleteProperty(globalThis, "window");
	}
}

afterEach(() => {
	restoreGlobalWindow();
});

function createRecordingFacetEnv() {
	const contributions: Array<{ readonly registry: string; readonly value: unknown }> = [];
	const served: string[] = [];
	const host: FacetHost<P4Principal> = {
		serve: (Type: { readonly name: string }) => {
			served.push(Type.name);
		},
		references: () => {
			throw new Error("not used");
		},
		principalKey: () => "p",
	};
	const self: FacetSelf = {
		contribute: (registry, value) => {
			contributions.push({ registry: registry.name, value });
		},
	};
	return { host, self, contributions, served };
}

describe("toStreamWebSocketUrl", () => {
	it("resolves relative ticket paths and converts http/https origins to ws/wss", () => {
		assert.equal(
			toStreamWebSocketUrl("/x/clickpm.odin/stream?pi-roam-token=tok_123", "http://127.0.0.1:4312"),
			"ws://127.0.0.1:4312/x/clickpm.odin/stream?pi-roam-token=tok_123",
		);
		assert.equal(
			toStreamWebSocketUrl("/x/clickpm.odin/stream?pi-roam-token=tok_456", "https://my-pi.rdtun.com"),
			"wss://my-pi.rdtun.com/x/clickpm.odin/stream?pi-roam-token=tok_456",
		);
		assert.equal(
			toStreamWebSocketUrl(
				"wss://direct.example/x/clickpm.odin/stream?pi-roam-token=tok_789",
				"http://localhost:8080",
			),
			"wss://direct.example/x/clickpm.odin/stream?pi-roam-token=tok_789",
		);
	});
});

describe("Browser zero-side-effect guard & host injection", () => {
	it("performs zero registrations when window is undefined", () => {
		Reflect.deleteProperty(globalThis, "window");
		const env = createRecordingFacetEnv();
		webFacet.setup(env.host, env.self);
		assert.equal(env.contributions.length, 0);
		assert.equal(env.served.length, 0);
	});

	it("performs zero registrations and adds zero DOM listeners in an ordinary browser tab", () => {
		let listenersAdded = 0;
		const ordinaryWindow = {
			location: { origin: "http://localhost:3000", pathname: "/", search: "", hash: "" },
			// Even if upstream Windows WebView2 `chrome.webview` exists without `__piOdinHost`, stay inert!
			chrome: { webview: { postMessage: () => {} } },
			addEventListener: () => {
				listenersAdded++;
			},
			removeEventListener: () => {},
		} as unknown as Window;

		Object.defineProperty(globalThis, "window", {
			value: ordinaryWindow,
			configurable: true,
			writable: true,
		});

		const env = createRecordingFacetEnv();
		webFacet.setup(env.host, env.self);
		assert.equal(env.contributions.length, 0);
		assert.equal(env.served.length, 0);
		assert.equal(listenersAdded, 0);
	});

	it("registers Translations, ToggleEngine (F5 + alt+mod+g on Mac), and pageHold when __piOdinHost is present", () => {
		const sent: Array<Record<string, unknown>> = [];
		const remasteredWindow = {
			__piOdinHost: {
				platform: "macos" as const,
				send: (payload: Record<string, unknown>) => sent.push(payload),
			},
		} as unknown as Window;

		Object.defineProperty(globalThis, "window", {
			value: remasteredWindow,
			configurable: true,
			writable: true,
		});

		const env = createRecordingFacetEnv();
		webFacet.setup(env.host, env.self);

		const registries = env.contributions.map((c) => c.registry);
		assert.ok(registries.includes("pi.command-declarations"), "Expected ToggleEngine command contribution");
		assert.ok(registries.includes("pi.things.page-holds"), "Expected RemasteredProbe pageHold contribution");
		assert.deepEqual(ToggleEngine.keys, ["f5", { key: "alt+mod+g", platform: "mac" }]);
		assert.equal(sent.length, 0);
	});

	it("supports macOS WKScriptMessageHandler synthesis and late pi-odin-ready injection", () => {
		const posted: unknown[] = [];
		const wkWindow = {
			webkit: {
				messageHandlers: {
					piOdin: {
						postMessage: (msg: unknown) => posted.push(msg),
					},
				},
			},
		} as unknown as Window;

		const synthesized = resolveOdinHost(wkWindow);
		assert.ok(synthesized !== undefined);
		assert.equal(synthesized.platform, "macos");
		synthesized.send({ type: "live" });
		assert.deepEqual(posted, [{ type: "live" }]);

		// Late host injection via `pi-odin-ready` event.
		const listeners = new Map<string, Set<() => void>>();
		const lateWindow = {
			addEventListener: (type: string, cb: () => void) => {
				let set = listeners.get(type);
				if (!set) {
					set = new Set();
					listeners.set(type, set);
				}
				set.add(cb);
			},
			removeEventListener: (type: string, cb: () => void) => {
				listeners.get(type)?.delete(cb);
			},
		} as unknown as Window & { __piOdinHost?: { platform: "windows"; send: () => void } };

		const observed: string[] = [];
		const dispose = observeOdinHost(lateWindow, (host) => observed.push(host.platform));
		assert.equal(observed.length, 0);

		lateWindow.__piOdinHost = { platform: "windows", send: () => {} };
		for (const cb of listeners.get("pi-odin-ready") ?? []) cb();
		assert.deepEqual(observed, ["windows"]);

		dispose();
		assert.equal(listeners.get("pi-odin-ready")?.size ?? 0, 0);
		assert.equal(listeners.get("pi-odin")?.size ?? 0, 0);
	});
});

describe("Two-phase flicker-free return handshake (reveal -> 2x rAF -> painted)", () => {
	it("emits painted only after two consecutive animation frames and supports mid-flight cancellation", () => {
		let nextId = 1;
		const queue = new Map<number, FrameRequestCallback>();
		const rAF = (cb: FrameRequestCallback): number => {
			const id = nextId++;
			queue.set(id, cb);
			return id;
		};
		const cAF = (id: number): void => {
			queue.delete(id);
		};
		const stepFrame = (time: number): void => {
			const current = [...queue.entries()];
			queue.clear();
			for (const [, cb] of current) cb(time);
		};

		let paintedCount = 0;
		schedulePaintedHandshake(rAF, cAF, () => {
			paintedCount++;
		});

		assert.equal(paintedCount, 0, "Must not paint synchronously");
		stepFrame(16);
		assert.equal(paintedCount, 0, "Must wait for second rAF before reporting painted");
		stepFrame(32);
		assert.equal(paintedCount, 1, "Must report painted on second rAF");

		// Cancellation after first rAF must prevent `painted` from firing.
		const cancel = schedulePaintedHandshake(rAF, cAF, () => {
			paintedCount++;
		});
		stepFrame(48);
		assert.equal(paintedCount, 1);
		cancel();
		stepFrame(64);
		assert.equal(paintedCount, 1, "Cancelled handshake must not emit painted");
	});
});

describe("Safe areas, CSS calc(100vw), theme resolution, and mirror sanitization", () => {
	it("evaluates literal px and upstream host-bridge calc(100vw - x - insetRight) titlebar widths", () => {
		assert.equal(parseCssLengthPx("52px", 1440), 52);
		assert.equal(parseCssLengthPx("calc(100vw - 78px - 16px)", 1440), 1346);
		assert.equal(parseCssLengthPx("", 1440), 0);

		const vars: Record<string, string> = {
			"--safe-area-inset-top": "38px",
			"--safe-area-inset-right": "0px",
			"--safe-area-inset-bottom": "0px",
			"--safe-area-inset-left": "0px",
			"--titlebar-area-x": "78px",
			"--titlebar-area-y": "0px",
			"--titlebar-area-width": "calc(100vw - 78px - 0px)",
			"--titlebar-area-height": "38px",
		};
		const mockRoot = {
			clientWidth: 1280,
			style: { getPropertyValue: (name: string) => vars[name] ?? "" },
		} as unknown as HTMLElement;
		const mockWin = {
			innerWidth: 1280,
			devicePixelRatio: 2,
			getComputedStyle: () => ({ getPropertyValue: (name: string) => vars[name] ?? "" }),
		} as unknown as Window;
		const mockDoc = { documentElement: mockRoot } as unknown as Document;

		assert.deepEqual(readSafeAreas(mockWin, mockDoc), {
			insets: [38, 0, 0, 0],
			titlebar: [78, 0, 1202, 38],
			dpr: 2,
		});
	});

	it("resolves theme from upstream data-color-scheme and falls back to prefers-color-scheme", () => {
		const makeThemeEnv = (colorSchemeAttr: string | undefined, systemDark: boolean) => {
			const win = {
				matchMedia: (q: string) => ({ matches: q.includes("dark") && systemDark }),
			} as unknown as Window;
			const doc = {
				documentElement: {
					dataset: colorSchemeAttr ? { colorScheme: colorSchemeAttr } : {},
					getAttribute: (attr: string) => (attr === "data-color-scheme" ? (colorSchemeAttr ?? null) : null),
					style: {},
					classList: { contains: () => false },
				},
			} as unknown as Document;
			return { win, doc };
		};

		const explicitLight = makeThemeEnv("light", true);
		assert.equal(readResolvedTheme(explicitLight.win, explicitLight.doc), "light");

		const explicitDark = makeThemeEnv("dark", false);
		assert.equal(readResolvedTheme(explicitDark.win, explicitDark.doc), "dark");

		const systemFallback = makeThemeEnv(undefined, true);
		assert.equal(readResolvedTheme(systemFallback.win, systemFallback.doc), "dark");
	});

	it("sanitizes mirror payloads defensively", () => {
		const cleaned = sanitizeMirrorPayload({
			titlebarHeight: 44,
			rects: [
				{ x: 10, y: 6, w: 32, h: 28 },
				{ x: "bad", y: 0, w: 10, h: 10 },
				{ x: 50, y: 6, w: -5, h: 28 },
			],
		});
		assert.deepEqual(cleaned, {
			titlebarHeight: 44,
			rects: [{ x: 10, y: 6, w: 32, h: 28 }],
		});
	});
});
