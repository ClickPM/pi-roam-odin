// Pure DOM and protocol helpers for the Classic Page Bridge (`plugin/web.tsx`).
// Importing this module has zero side effects in Node or ordinary browsers.

export type OdinHostBridge = {
	readonly platform: "macos" | "windows";
	readonly send: (payload: Record<string, unknown>) => void;
};

export type ControlRect = {
	readonly x: number;
	readonly y: number;
	readonly w: number;
	readonly h: number;
};

export type SafeAreasPayload = {
	readonly insets: readonly [number, number, number, number];
	readonly titlebar: readonly [number, number, number, number];
	readonly dpr: number;
};

export type ResolvedTheme = "light" | "dark";

type WebKitHandler = {
	postMessage(payload: unknown): void;
};

type HostCapableWindow = Window & {
	__piOdinHost?: OdinHostBridge;
	readonly webkit?: {
		readonly messageHandlers?: {
			readonly piOdin?: WebKitHandler;
		};
	};
};

/**
 * Resolves the native Pi Roam Remastered host bridge on `win` if present.
 * Supports both direct `window.__piOdinHost` injection and late `WKUserContentController`
 * `piOdin` handler attachment on macOS (synthesizing `__piOdinHost` when only the handler is present).
 * Returns `undefined` in ordinary browsers and in unmodified upstream desktop shells.
 */
export function resolveOdinHost(win: Window | undefined): OdinHostBridge | undefined {
	if (win === undefined) return undefined;
	const candidate = (win as HostCapableWindow).__piOdinHost;
	if (
		candidate !== undefined &&
		candidate !== null &&
		typeof candidate === "object" &&
		typeof candidate.send === "function"
	) {
		return candidate;
	}
	const webkitHandler = (win as HostCapableWindow).webkit?.messageHandlers?.piOdin;
	if (webkitHandler !== undefined && typeof webkitHandler.postMessage === "function") {
		const synthesized: OdinHostBridge = {
			platform: "macos",
			send: (payload) => webkitHandler.postMessage(payload),
		};
		(win as HostCapableWindow).__piOdinHost = synthesized;
		return synthesized;
	}
	return undefined;
}

/**
 * Subscribes to late host bridge injection (`pi-odin-ready` or `pi-odin` events) without
 * affecting ordinary browsers when unused.
 */
export function observeOdinHost(win: Window, onHost: (host: OdinHostBridge) => void): () => void {
	const check = (): void => {
		const found = resolveOdinHost(win);
		if (found !== undefined) onHost(found);
	};
	check();
	win.addEventListener("pi-odin-ready", check);
	win.addEventListener("pi-odin-host-ready", check);
	win.addEventListener("pi-odin", check);
	return () => {
		win.removeEventListener("pi-odin-ready", check);
		win.removeEventListener("pi-odin-host-ready", check);
		win.removeEventListener("pi-odin", check);
	};
}

/**
 * Resolves a single-use stream ticket URL (relative or absolute) against `baseOrigin` and
 * upgrades `http:` -> `ws:` and `https:` -> `wss:`.
 */
export function toStreamWebSocketUrl(ticketUrl: string, baseOrigin: string): string {
	const resolved = new URL(ticketUrl, baseOrigin);
	if (resolved.protocol === "http:") {
		resolved.protocol = "ws:";
	} else if (resolved.protocol === "https:") {
		resolved.protocol = "wss:";
	}
	return resolved.toString();
}

/** Current authoritative route entry (`pathname + search + hash`). */
export function currentRouteEntry(loc: Pick<Location, "pathname" | "search" | "hash">): string {
	return `${loc.pathname}${loc.search}${loc.hash}`;
}

const CALC_VIEWPORT_WIDTH_RE = /^calc\(\s*100vw\s*-\s*(-?\d+(?:\.\d+)?)px\s*-\s*(-?\d+(?:\.\d+)?)px\s*\)$/i;

/**
 * Parses a CSS custom property length value in CSS pixels, handling both literal pixel lengths
 * (`"52px"`, `"0"`) and upstream `host-bridge/safe-areas.ts`'s `calc(100vw - <x>px - <right>px)`.
 */
export function parseCssLengthPx(raw: string, viewportWidth: number): number {
	const trimmed = raw.trim();
	if (trimmed === "") return 0;
	const calcMatch = CALC_VIEWPORT_WIDTH_RE.exec(trimmed);
	if (calcMatch !== null) {
		const x = Number.parseFloat(calcMatch[1]!);
		const insetRight = Number.parseFloat(calcMatch[2]!);
		return Math.max(0, viewportWidth - (Number.isFinite(x) ? x : 0) - (Number.isFinite(insetRight) ? insetRight : 0));
	}
	const parsed = Number.parseFloat(trimmed);
	return Number.isFinite(parsed) ? parsed : 0;
}

function readRootCssVar(win: Window, root: HTMLElement, name: string, viewportWidth: number): number {
	const computed = win.getComputedStyle(root).getPropertyValue(name);
	const raw = computed.trim() !== "" ? computed : root.style.getPropertyValue(name);
	return parseCssLengthPx(raw, viewportWidth);
}

/** Reads `:root` safe-area insets, titlebar rect, and current `devicePixelRatio` in layout CSS pixels. */
export function readSafeAreas(win: Window, doc: Document): SafeAreasPayload {
	const root = doc.documentElement;
	const viewportWidth = root.clientWidth > 0 ? root.clientWidth : win.innerWidth || 0;
	const top = readRootCssVar(win, root, "--safe-area-inset-top", viewportWidth);
	const right = readRootCssVar(win, root, "--safe-area-inset-right", viewportWidth);
	const bottom = readRootCssVar(win, root, "--safe-area-inset-bottom", viewportWidth);
	const left = readRootCssVar(win, root, "--safe-area-inset-left", viewportWidth);

	const tbX = readRootCssVar(win, root, "--titlebar-area-x", viewportWidth);
	const tbY = readRootCssVar(win, root, "--titlebar-area-y", viewportWidth);
	const tbW = readRootCssVar(win, root, "--titlebar-area-width", viewportWidth);
	const tbH = readRootCssVar(win, root, "--titlebar-area-height", viewportWidth);

	const rawDpr = win.devicePixelRatio;
	const dpr = typeof rawDpr === "number" && Number.isFinite(rawDpr) && rawDpr > 0 ? rawDpr : 1;

	return {
		insets: [top, right, bottom, left],
		titlebar: [tbX, tbY, tbW, tbH],
		dpr,
	};
}

export function sameSafeAreas(a: SafeAreasPayload | undefined, b: SafeAreasPayload): boolean {
	if (a === undefined) return false;
	return (
		a.dpr === b.dpr &&
		a.insets[0] === b.insets[0] &&
		a.insets[1] === b.insets[1] &&
		a.insets[2] === b.insets[2] &&
		a.insets[3] === b.insets[3] &&
		a.titlebar[0] === b.titlebar[0] &&
		a.titlebar[1] === b.titlebar[1] &&
		a.titlebar[2] === b.titlebar[2] &&
		a.titlebar[3] === b.titlebar[3]
	);
}

/**
 * Resolves the active light/dark theme of the Classic document, checking upstream `pi.chrome`'s
 * `data-color-scheme` attribute, `data-theme`, `.dark`/`.light` classes, inline `color-scheme`,
 * and `prefers-color-scheme: dark`.
 */
export function readResolvedTheme(win: Window, doc: Document): ResolvedTheme {
	const root = doc.documentElement;
	const candidates = [
		root.dataset?.colorScheme,
		root.getAttribute("data-color-scheme"),
		root.getAttribute("data-theme"),
		root.style?.colorScheme,
	];
	for (const raw of candidates) {
		const normalized = raw?.trim().toLowerCase();
		if (normalized === "dark") return "dark";
		if (normalized === "light") return "light";
	}
	if (root.classList?.contains("dark")) return "dark";
	if (root.classList?.contains("light")) return "light";
	const prefersDark =
		typeof win.matchMedia === "function" && win.matchMedia("(prefers-color-scheme: dark)")?.matches === true;
	return prefersDark ? "dark" : "light";
}

/** Validates and normalizes incoming `{ type: "mirror", titlebarHeight, rects }` payloads. */
export function sanitizeMirrorPayload(detail: Readonly<Record<string, unknown>>): {
	readonly titlebarHeight?: number;
	readonly rects?: readonly ControlRect[];
} {
	const rawHeight = detail.titlebarHeight;
	const titlebarHeight =
		typeof rawHeight === "number" && Number.isFinite(rawHeight) && rawHeight >= 0 ? rawHeight : undefined;

	let rects: ControlRect[] | undefined;
	if (Array.isArray(detail.rects)) {
		rects = [];
		for (const item of detail.rects) {
			if (typeof item !== "object" || item === null) continue;
			const r = item as Record<string, unknown>;
			if (
				typeof r.x === "number" &&
				Number.isFinite(r.x) &&
				typeof r.y === "number" &&
				Number.isFinite(r.y) &&
				typeof r.w === "number" &&
				Number.isFinite(r.w) &&
				r.w >= 0 &&
				typeof r.h === "number" &&
				Number.isFinite(r.h) &&
				r.h >= 0
			) {
				rects.push({ x: r.x, y: r.y, w: r.w, h: r.h });
			}
		}
	}

	return {
		...(titlebarHeight !== undefined ? { titlebarHeight } : {}),
		...(rects !== undefined ? { rects } : {}),
	};
}

/**
 * Two-phase flicker-free return handshake (`reveal -> 2x requestAnimationFrame -> painted`).
 * Returns a cancellation disposer that aborts whichever animation frame is still pending.
 */
export function schedulePaintedHandshake(
	requestFrame: (cb: FrameRequestCallback) => number,
	cancelFrame: (id: number) => void,
	onPainted: () => void,
): () => void {
	let cancelled = false;
	let secondId: number | undefined;
	const firstId = requestFrame(() => {
		if (cancelled) return;
		secondId = requestFrame(() => {
			if (cancelled) return;
			onPainted();
		});
	});
	return () => {
		cancelled = true;
		cancelFrame(firstId);
		if (secondId !== undefined) cancelFrame(secondId);
	};
}
