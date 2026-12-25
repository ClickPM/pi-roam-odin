// Unit tests for the Classic Page Bridge (`plugin/web.tsx` & `plugin/probe.ts`):
// - Ticket URL conversion (`http:` -> `ws:`, `https:` -> `wss:`)
// - Browser zero-side-effect guard (`defineFacet` in SSR / ordinary browsers / upstream non-Remastered shell)
// - Native host activation & late host injection (`__piOdinHost`, `webkit.messageHandlers.piOdin`, `pi-odin-ready`)
// - Two-phase flicker-free return handshake (`reveal -> 2x requestAnimationFrame -> painted`)
// - Safe-area & `calc(100vw - ...)` CSS variable resolution, theme sync, and mirror payload sanitization

import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import {
	type Admission,
	allow,
	constant,
	BACKGROUND_CONTEXT as context,
	defineFacet,
	deny,
	type FacetHost,
	type FacetSelf,
	type PiRoamPrincipal,
} from "@earendil-works/pi-roam/v1";
import { type PageStandIns, pageStandIns } from "@earendil-works/pi-roam/v1/testing/page";
import { componentOf } from "@earendil-works/pi-roam/v1/web";
import { TitleBarItem } from "@earendil-works/pi-roam/v1/web/chrome";
import { waitFor } from "@testing-library/dom";
import { OdinBridge, STREAM_ROUTE } from "../contract.ts";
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

function createRecordingFacetEnv() {
	const contributions: Array<{ readonly registry: string; readonly value: unknown }> = [];
	const served: string[] = [];
	const host: FacetHost<PiRoamPrincipal> = {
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
	afterEach(() => {
		restoreGlobalWindow();
	});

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

describe("RemasteredProbe React component & async ticket flush", () => {
	let page: PageStandIns | undefined;

	afterEach(async () => {
		const open = page;
		page = undefined;
		if (open !== undefined) {
			await open.close(context);
		}
	});

	it("delivers async ticket() URLs requested BEFORE OdinBridge is ready, AFTER ready, and mid-flight", async () => {
		const sent: Array<Record<string, unknown>> = [];
		let ticketCalls = 0;
		let holdSecondTicket = false;
		let releaseSecondTicket: (() => void) | undefined;

		const hostInjectedFacet = defineFacet((host, self) => {
			window.__piOdinHost = {
				platform: "macos",
				send: (payload) => {
					sent.push(payload);
				},
			};
			webFacet.setup(host, self);
		});

		page = await pageStandIns(
			{
				serve: [
					{
						serve: (host, calls) => {
							host.serve(
								OdinBridge,
								() => ({
									ticket: async (args) => {
										calls.record({ contract: OdinBridge.name, params: {}, method: "ticket", args });
										const seq = ++ticketCalls;
										if (seq === 2 && holdSecondTicket) {
											await new Promise<void>((resolve) => {
												releaseSecondTicket = resolve;
											});
										}
										// Resolve on a separate macrotask after React commits state transitions.
										await new Promise<void>((resolve) => setTimeout(resolve, 25));
										return { url: `${STREAM_ROUTE}?pi-roam-token=tok_${seq}` };
									},
								}),
								{
									admit: (_params, principal) =>
										constant(
											principal.kind === "person"
												? (allow({}) as Admission<Record<string, never>>)
												: (deny("sign_in_required") as Admission<never>),
										),
								},
							);
						},
					},
				],
				components: [
					componentOf(TitleBarItem, ({ id, children }) => (
						<div data-testid={id ?? "titlebar-item"}>{children}</div>
					)),
				],
				facets: [{ name: "clickpm.odin", facet: hostInjectedFacet }],
				address: "/sessions",
			},
			context,
		);

		// Gate the `OdinBridge` hold so `bridge.kind` starts in `"loading"` (`bridgeHeld === undefined`).
		page.frames.gate(OdinBridge.name);
		page.render(<div />);

		await waitFor(() => {
			assert.ok(
				sent.some((m) => m.type === "live"),
				"Expected RemasteredProbe to emit live on mount",
			);
		});
		assert.ok(
			sent.some((m) => m.type === "route" && m.entry === "/sessions"),
			"Expected initial route entry",
		);
		assert.ok(page.frames.held().length > 0, "Expected OdinBridge hold frame to still be gated");

		// 1. Dispatch `{"type":"ticket"}` BEFORE `OdinBridge` becomes ready.
		window.dispatchEvent(new window.CustomEvent("pi-odin", { detail: { type: "ticket" } }));
		assert.equal(ticketCalls, 0, "Must queue ticket request while OdinBridge is not ready");

		// Release the `OdinBridge` hold gate and wait for the async macrotask `ticket()` RPC to deliver `ws://...`.
		page.frames.release();
		const expectedOriginWs = toStreamWebSocketUrl(STREAM_ROUTE, window.location.origin);

		await waitFor(() => {
			const tickets = sent.filter((m) => m.type === "ticket");
			assert.equal(tickets.length, 1);
			assert.equal(tickets[0]?.url, `${expectedOriginWs}?pi-roam-token=tok_1`);
		});

		// 2. Dispatch `{"type":"ticket"}` AFTER `OdinBridge` is ready, and queue another ticket mid-flight
		// while `issuingTicketRef.current === true`.
		holdSecondTicket = true;
		window.dispatchEvent(new window.CustomEvent("pi-odin", { detail: { type: "ticket" } }));
		await waitFor(() => {
			assert.equal(ticketCalls, 2, "Expected second ticket() RPC to start immediately");
		});
		assert.equal(sent.filter((m) => m.type === "ticket").length, 1, "Second ticket must still be in-flight");

		// Request a third ticket while the second RPC is still awaiting resolution.
		window.dispatchEvent(new window.CustomEvent("pi-odin", { detail: { type: "ticket" } }));
		releaseSecondTicket?.();

		await waitFor(() => {
			const tickets = sent.filter((m) => m.type === "ticket");
			assert.equal(tickets.length, 3);
			assert.deepEqual(
				tickets.map((m) => m.url),
				[
					`${expectedOriginWs}?pi-roam-token=tok_1`,
					`${expectedOriginWs}?pi-roam-token=tok_2`,
					`${expectedOriginWs}?pi-roam-token=tok_3`,
				],
			);
		});

		// Verify titlebar button, F5 preventDefault(), and `--app-region` mirror inside the real React tree.
		await page.user.click(await page.screen.findByRole("button", { name: "Remastered" }));
		assert.ok(sent.some((m) => m.type === "toggle"));

		const f5Event = new window.KeyboardEvent("keydown", { key: "F5", cancelable: true });
		const notCancelled = window.dispatchEvent(f5Event);
		assert.equal(notCancelled, false, "F5 keydown must call preventDefault()");

		const togglesBeforeMacShortcut = sent.filter((m) => m.type === "toggle").length;
		const macShortcut = new window.KeyboardEvent("keydown", {
			key: "g",
			code: "KeyG",
			altKey: true,
			metaKey: true,
			cancelable: true,
		});
		const macNotCancelled = window.dispatchEvent(macShortcut);
		assert.equal(macNotCancelled, false, "macOS ⌥⌘G keydown must call preventDefault()");
		assert.equal(sent.filter((m) => m.type === "toggle").length, togglesBeforeMacShortcut + 1);

		// B8: Windows Ctrl+Alt+G must NOT fire on macOS host.
		const winChordOnMac = new window.KeyboardEvent("keydown", {
			key: "g",
			code: "KeyG",
			ctrlKey: true,
			altKey: true,
			cancelable: true,
		});
		const winChordOnMacNotCancelled = window.dispatchEvent(winChordOnMac);
		assert.equal(winChordOnMacNotCancelled, true, "Windows Ctrl+Alt+G must be ignored on macOS host");
		assert.equal(sent.filter((m) => m.type === "toggle").length, togglesBeforeMacShortcut + 1);

		// Late-injection wakeup events (`pi-odin-ready` and `pi-odin-host-ready`) must re-sync
		// `live`, `route`, `areas`, and `theme` cleanly even when `__piOdinHost` keeps the same identity.
		const liveBeforeReady = sent.filter((m) => m.type === "live").length;
		window.dispatchEvent(new window.Event("pi-odin-ready"));
		await waitFor(() => {
			assert.equal(sent.filter((m) => m.type === "live").length, liveBeforeReady + 1);
		});
		window.dispatchEvent(new window.Event("pi-odin-host-ready"));
		await waitFor(() => {
			assert.equal(sent.filter((m) => m.type === "live").length, liveBeforeReady + 2);
		});

		window.dispatchEvent(new window.CustomEvent("pi-odin", { detail: { type: "engine", remastered: true } }));
		window.dispatchEvent(
			new window.CustomEvent("pi-odin", {
				detail: { type: "mirror", titlebarHeight: 44, rects: [{ x: 10, y: 6, w: 32, h: 28 }] },
			}),
		);
		await waitFor(() => {
			const mirror = document.querySelector("[data-odin-titlebar-mirror]");
			assert.ok(mirror !== null, "Expected titlebar mirror overlay when remastered === true");
			assert.equal(mirror.querySelectorAll("button").length, 1);
		});

		assert.deepEqual(page.errors, []);
	});

	it("does not emit a late ticket after RemasteredProbe unmounts while ticket() is pending", async () => {
		const sent: Array<Record<string, unknown>> = [];
		let releaseTicket: (() => void) | undefined;
		let started = false;

		const hostInjectedFacet = defineFacet((host, self) => {
			window.__piOdinHost = {
				platform: "windows",
				send: (payload) => {
					sent.push(payload);
				},
			};
			webFacet.setup(host, self);
		});

		const activePage = await pageStandIns(
			{
				serve: [
					{
						serve: (host) => {
							host.serve(
								OdinBridge,
								() => ({
									ticket: async () => {
										started = true;
										await new Promise<void>((resolve) => {
											releaseTicket = resolve;
										});
										return { url: `${STREAM_ROUTE}?pi-roam-token=tok_late` };
									},
								}),
								{
									admit: (_params, principal) =>
										constant(
											principal.kind === "person"
												? (allow({}) as Admission<Record<string, never>>)
												: (deny("sign_in_required") as Admission<never>),
										),
								},
							);
						},
					},
				],
				components: [componentOf(TitleBarItem, ({ children }) => <div>{children}</div>)],
				facets: [{ name: "clickpm.odin", facet: hostInjectedFacet }],
			},
			context,
		);
		page = activePage;

		activePage.render(<div />);
		await waitFor(() => assert.ok(sent.some((m) => m.type === "live")));

		window.dispatchEvent(new window.CustomEvent("pi-odin", { detail: { type: "ticket" } }));
		await waitFor(() => assert.equal(started, true));

		// Unmount page first (`close` unmounts the React root synchronously, then awaits server RPC drain),
		// and resolve the pending server `ticket()` RPC on a later macrotask after unmount.
		page = undefined;
		const closing = activePage.close(context);
		await new Promise<void>((resolve) => setTimeout(resolve, 15));
		releaseTicket?.();
		await closing;
		await new Promise<void>((resolve) => setTimeout(resolve, 20));

		assert.equal(sent.filter((m) => m.type === "ticket").length, 0, "Unmounted probe must not send late ticket");
		assert.deepEqual(activePage.errors, []);
	});

	it("handles Windows Ctrl+Alt+G toggle while ignoring AltGraph, extra Shift, and key repeats (B8)", async () => {
		const sent: Array<Record<string, unknown>> = [];

		const hostInjectedFacet = defineFacet((host, self) => {
			window.__piOdinHost = {
				platform: "windows",
				send: (payload) => {
					sent.push(payload);
				},
			};
			webFacet.setup(host, self);
		});

		const activePage = await pageStandIns(
			{
				serve: [
					{
						serve: (host) => {
							host.serve(
								OdinBridge,
								() => ({ ticket: async () => ({ url: `${STREAM_ROUTE}?pi-roam-token=tok_win` }) }),
								{
									admit: (_params, principal) =>
										constant(
											principal.kind === "person"
												? (allow({}) as Admission<Record<string, never>>)
												: (deny("sign_in_required") as Admission<never>),
										),
								},
							);
						},
					},
				],
				components: [componentOf(TitleBarItem, ({ children }) => <div>{children}</div>)],
				facets: [{ name: "clickpm.odin", facet: hostInjectedFacet }],
			},
			context,
		);
		page = activePage;

		activePage.render(<div />);
		await waitFor(() => assert.ok(sent.some((m) => m.type === "live")));

		const countToggles = () => sent.filter((m) => m.type === "toggle").length;
		const base = countToggles();

		// 1. Positive: exact Windows Ctrl+Alt+G fires once and calls preventDefault().
		const okEv = new window.KeyboardEvent("keydown", {
			key: "g",
			code: "KeyG",
			ctrlKey: true,
			altKey: true,
			cancelable: true,
		});
		assert.equal(window.dispatchEvent(okEv), false, "Windows Ctrl+Alt+G must call preventDefault()");
		assert.equal(countToggles(), base + 1);

		// 2. Negative: AltGraph (e.g. Hungarian AltGr+G -> ']') must NOT fire toggle or preventDefault().
		const altGrEv = new window.KeyboardEvent("keydown", {
			key: "]",
			code: "KeyG",
			ctrlKey: true,
			altKey: true,
			modifierAltGraph: true,
			cancelable: true,
		});
		assert.equal(altGrEv.getModifierState("AltGraph"), true);
		assert.equal(window.dispatchEvent(altGrEv), true, "AltGraph+G must NOT call preventDefault()");
		assert.equal(countToggles(), base + 1);

		// 3. Negative: Extra Shift modifier must NOT fire toggle.
		const shiftEv = new window.KeyboardEvent("keydown", {
			key: "G",
			code: "KeyG",
			ctrlKey: true,
			altKey: true,
			shiftKey: true,
			cancelable: true,
		});
		assert.equal(window.dispatchEvent(shiftEv), true, "Ctrl+Alt+Shift+G must NOT call preventDefault()");
		assert.equal(countToggles(), base + 1);

		// 4. Negative: Key repeat still prevents default but must NOT emit another toggle.
		const repeatEv = new window.KeyboardEvent("keydown", {
			key: "g",
			code: "KeyG",
			ctrlKey: true,
			altKey: true,
			repeat: true,
			cancelable: true,
		});
		assert.equal(window.dispatchEvent(repeatEv), false, "Repeated Ctrl+Alt+G still suppresses browser default");
		assert.equal(countToggles(), base + 1, "Repeated Ctrl+Alt+G must NOT emit toggle");

		assert.deepEqual(activePage.errors, []);
	});
});
