// Web facet: inert in ordinary browsers; inside Pi Roam Remastered (`__piOdinHost`), bridges
// titlebar toggle, navigation lockstep, CSS safe areas & DPR, theme sync, DOM `--app-region`
// mirror, two-rAF `reveal -> painted` handshake, and queued single-use stream tickets.

import { Button } from "@earendil-works/elanor-react";
import { defineFacet, Translations } from "@earendil-works/pi-roam/v1";
import {
	type Command,
	command,
	LayersIcon,
	navigate,
	pageHold,
	replaceAddress,
	useAction,
	useCommand,
	useHeld,
	useMessages,
} from "@earendil-works/pi-roam/v1/web";
import { TitleBarItem } from "@earendil-works/pi-roam/v1/web/chrome";
import { type CSSProperties, useEffect, useRef, useState } from "react";
import { OdinBridge } from "./contract.ts";
import { messages } from "./messages.ts";
import { odinPlugin } from "./plugin.ts";
import {
	type ControlRect,
	currentRouteEntry,
	type OdinHostBridge,
	observeOdinHost,
	type ResolvedTheme,
	readResolvedTheme,
	readSafeAreas,
	resolveOdinHost,
	type SafeAreasPayload,
	sameSafeAreas,
	sanitizeMirrorPayload,
	schedulePaintedHandshake,
	toStreamWebSocketUrl,
} from "./probe.ts";

declare global {
	interface Window {
		__piOdinHost?: OdinHostBridge;
	}
}

export const ToggleEngine: Command = {
	id: odinPlugin.id("toggle-engine"),
	title: messages.message("toggleEngine"),
	icon: LayersIcon,
	keys: ["f5", { key: "alt+mod+g", platform: "mac" }],
};

export default defineFacet((_host, self) => {
	if (typeof window === "undefined" || resolveOdinHost(window) === undefined) {
		return;
	}
	self.contribute(Translations, messages.translations);
	command(self, ToggleEngine);
	pageHold(self, RemasteredProbe);
});

const NO_READ = [] as const;

export function RemasteredProbe() {
	const [host, setHost] = useState<OdinHostBridge | undefined>(() =>
		typeof window === "undefined" ? undefined : resolveOdinHost(window),
	);
	const bridge = useHeld(OdinBridge, {}, NO_READ);
	const bridgeHeld = bridge.kind === "ready" ? bridge.held : undefined;
	const bridgeAction = useAction(bridgeHeld);
	const runBridgeOverlap = bridgeAction.overlap;
	const { t } = useMessages(messages);

	const [remastered, setRemastered] = useState(false);
	const [mirrorRects, setMirrorRects] = useState<readonly ControlRect[]>([]);
	const [titlebarHeight, setTitlebarHeight] = useState(52);
	const [readyEpoch, setReadyEpoch] = useState(0);

	const mountedRef = useRef(false);
	useEffect(() => {
		mountedRef.current = true;
		return () => {
			mountedRef.current = false;
		};
	}, []);

	const hostRef = useRef<OdinHostBridge | undefined>(host);
	useEffect(() => {
		hostRef.current = host;
	}, [host]);

	const latestTicketSeqRef = useRef(0);
	const handledTicketSeqRef = useRef(0);
	const issuingTicketRef = useRef(false);
	const [ticketRequestSeq, setTicketRequestSeq] = useState(0);
	const [ticketRetrySeq, setTicketRetrySeq] = useState(0);

	// Track late `__piOdinHost` updates and `pi-odin-ready` / `pi-odin-host-ready` wakeups cleanly.
	useEffect(() => {
		if (typeof window === "undefined") return;
		const stopObserve = observeOdinHost(window, (next) => {
			setHost((prev) => (prev === next ? prev : next));
		});
		const onHostReady = () => {
			const next = resolveOdinHost(window);
			if (next === undefined) return;
			setHost((prev) => (prev === next ? prev : next));
			setReadyEpoch((n) => n + 1);
		};
		window.addEventListener("pi-odin-ready", onHostReady);
		window.addEventListener("pi-odin-host-ready", onHostReady);
		return () => {
			stopObserve();
			window.removeEventListener("pi-odin-ready", onHostReady);
			window.removeEventListener("pi-odin-host-ready", onHostReady);
		};
	}, []);

	useCommand(ToggleEngine, () => {
		(hostRef.current ?? host)?.send({ type: "toggle" });
	});

	// Listen for host control-plane commands (`engine`, `navigate`, `mirror`, `ticket`, `reveal`).
	// Registered before announcing `live` so synchronous host replies to `live` cannot miss this listener.
	useEffect(() => {
		if (host === undefined) return;
		let cancelReveal: (() => void) | undefined;

		const onHostEvent = (raw: Event) => {
			const detail = (raw as CustomEvent<Record<string, unknown>>).detail;
			if (!detail || typeof detail !== "object" || typeof detail.type !== "string") return;
			switch (detail.type) {
				case "engine":
					setRemastered(Boolean(detail.remastered));
					break;
				case "navigate":
					if (typeof detail.entry === "string" && detail.entry !== "") {
						if (detail.replace === true) replaceAddress(detail.entry);
						else navigate(detail.entry);
					}
					break;
				case "mirror": {
					const sanitized = sanitizeMirrorPayload(detail);
					if (sanitized.titlebarHeight !== undefined) setTitlebarHeight(sanitized.titlebarHeight);
					if (sanitized.rects !== undefined) setMirrorRects(sanitized.rects);
					break;
				}
				case "reveal":
					cancelReveal?.();
					cancelReveal = schedulePaintedHandshake(
						(cb) => window.requestAnimationFrame(cb),
						(id) => window.cancelAnimationFrame(id),
						() => {
							cancelReveal = undefined;
							(hostRef.current ?? host).send({ type: "painted" });
						},
					);
					break;
				case "ticket": {
					const nextSeq = latestTicketSeqRef.current + 1;
					latestTicketSeqRef.current = nextSeq;
					setTicketRequestSeq(nextSeq);
					break;
				}
			}
		};

		window.addEventListener("pi-odin", onHostEvent);
		return () => {
			window.removeEventListener("pi-odin", onHostEvent);
			cancelReveal?.();
		};
	}, [host]);

	// Ensure unmodified F5, macOS ⌥⌘G, and Windows Ctrl+Alt+G (excluding AltGr) always call
	// `preventDefault()` so the WebView never refreshes or misses engine toggle even when an overlay
	// sheet suspends page-level command dispatch.
	useEffect(() => {
		if (host === undefined) return;
		const onKeyDown = (event: KeyboardEvent) => {
			const curHost = hostRef.current ?? host;
			const isF5 = event.key === "F5" && !event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey;
			const isMacAltCmdG =
				curHost.platform === "macos" &&
				event.altKey &&
				event.metaKey &&
				!event.ctrlKey &&
				!event.shiftKey &&
				(event.code === "KeyG" || event.key.toLowerCase() === "g");
			const isWinCtrlAltG =
				curHost.platform === "windows" &&
				event.ctrlKey &&
				event.altKey &&
				!event.shiftKey &&
				!event.metaKey &&
				event.code === "KeyG" &&
				!event.getModifierState("AltGraph");
			if (!isF5 && !isMacAltCmdG && !isWinCtrlAltG) return;
			if (!event.defaultPrevented) {
				event.preventDefault();
				if (!event.repeat) curHost.send({ type: "toggle" });
			}
		};
		window.addEventListener("keydown", onKeyDown);
		return () => window.removeEventListener("keydown", onKeyDown);
	}, [host]);

	// Announce `live` once (and on host ready wakeups) and lockstep route reporting via Navigation API
	// (+ popstate/hashchange/poll fallbacks).
	useEffect(() => {
		if (host === undefined || readyEpoch < 0) return;
		let lastEntry: string | undefined;
		const reportRoute = () => {
			const entry = currentRouteEntry(window.location);
			if (entry === lastEntry) return;
			lastEntry = entry;
			(hostRef.current ?? host).send({ type: "route", entry });
		};

		host.send({ type: "live" });
		reportRoute();

		const nav = (window as unknown as { readonly navigation?: EventTarget }).navigation;
		nav?.addEventListener("currententrychange", reportRoute);
		window.addEventListener("popstate", reportRoute);
		window.addEventListener("hashchange", reportRoute);
		const pollTimer = nav === undefined ? window.setInterval(reportRoute, 250) : undefined;

		return () => {
			nav?.removeEventListener("currententrychange", reportRoute);
			window.removeEventListener("popstate", reportRoute);
			window.removeEventListener("hashchange", reportRoute);
			if (pollTimer !== undefined) window.clearInterval(pollTimer);
		};
	}, [host, readyEpoch]);

	// Observe `:root` safe-area & titlebar CSS custom properties and `devicePixelRatio`.
	useEffect(() => {
		if (host === undefined || readyEpoch < 0) return;
		let lastAreas: SafeAreasPayload | undefined;
		const reportAreas = () => {
			const next = readSafeAreas(window, document);
			if (sameSafeAreas(lastAreas, next)) return;
			lastAreas = next;
			(hostRef.current ?? host).send({
				type: "areas",
				insets: next.insets,
				titlebar: next.titlebar,
				dpr: next.dpr,
			});
		};

		reportAreas();

		const root = document.documentElement;
		const resizeObserver =
			typeof ResizeObserver === "function"
				? new ResizeObserver(() => {
						reportAreas();
					})
				: undefined;
		resizeObserver?.observe(root);

		const mutationObserver =
			typeof MutationObserver === "function"
				? new MutationObserver(() => {
						reportAreas();
					})
				: undefined;
		mutationObserver?.observe(root, { attributes: true, attributeFilter: ["style", "class"] });

		window.addEventListener("resize", reportAreas);

		let mediaQuery: MediaQueryList | undefined;
		const bindDprMedia = () => {
			mediaQuery?.removeEventListener("change", onDprChange);
			if (typeof window.matchMedia !== "function") return;
			mediaQuery = window.matchMedia(`(resolution: ${window.devicePixelRatio || 1}dppx)`);
			mediaQuery.addEventListener("change", onDprChange);
		};
		const onDprChange = () => {
			bindDprMedia();
			reportAreas();
		};
		bindDprMedia();

		return () => {
			resizeObserver?.disconnect();
			mutationObserver?.disconnect();
			window.removeEventListener("resize", reportAreas);
			mediaQuery?.removeEventListener("change", onDprChange);
		};
	}, [host, readyEpoch]);

	// Observe resolved light/dark theme on `:root` + `prefers-color-scheme: dark`.
	useEffect(() => {
		if (host === undefined || readyEpoch < 0) return;
		let lastTheme: ResolvedTheme | undefined;
		const reportTheme = () => {
			const next = readResolvedTheme(window, document);
			if (next === lastTheme) return;
			lastTheme = next;
			(hostRef.current ?? host).send({ type: "theme", resolved: next });
		};

		reportTheme();

		const root = document.documentElement;
		const mutationObserver =
			typeof MutationObserver === "function"
				? new MutationObserver(() => {
						reportTheme();
					})
				: undefined;
		mutationObserver?.observe(root, {
			attributes: true,
			attributeFilter: ["data-color-scheme", "data-theme", "class", "style"],
		});

		const schemeMedia =
			typeof window.matchMedia === "function" ? window.matchMedia("(prefers-color-scheme: dark)") : undefined;
		schemeMedia?.addEventListener("change", reportTheme);

		return () => {
			mutationObserver?.disconnect();
			schemeMedia?.removeEventListener("change", reportTheme);
		};
	}, [host, readyEpoch]);

	// Flush queued single-use stream ticket requests as soon as `OdinBridge` is ready.
	// Tracks component lifetime via `mountedRef` (not a per-effect cleanup flag that re-renders would
	// cancel mid-RPC) and checks `latestTicketSeqRef` in `.finally()` so tickets requested while an
	// earlier RPC is in flight are issued immediately next.
	useEffect(() => {
		if (
			ticketRequestSeq <= handledTicketSeqRef.current ||
			host === undefined ||
			bridgeHeld === undefined ||
			issuingTicketRef.current ||
			ticketRetrySeq < 0
		) {
			return;
		}
		handledTicketSeqRef.current = ticketRequestSeq;
		issuingTicketRef.current = true;
		void runBridgeOverlap((ctx) => bridgeHeld.plain.ticket({}, ctx))
			.then((reply) => {
				if (!mountedRef.current || reply.kind !== "done") return;
				const activeHost = hostRef.current;
				if (activeHost === undefined) return;
				const url = toStreamWebSocketUrl(reply.value.url, window.location.origin);
				activeHost.send({ type: "ticket", url });
			})
			.finally(() => {
				issuingTicketRef.current = false;
				if (mountedRef.current && latestTicketSeqRef.current > handledTicketSeqRef.current) {
					setTicketRetrySeq((n) => n + 1);
				}
			});
	}, [ticketRequestSeq, ticketRetrySeq, host, bridgeHeld, runBridgeOverlap]);

	return (
		<>
			<TitleBarItem id="clickpm.odin.toggle">
				<Button
					hierarchy="tertiary"
					iconStart={<LayersIcon />}
					onClick={() => (hostRef.current ?? host)?.send({ type: "toggle" })}
				>
					{t("toggleBadge")}
				</Button>
			</TitleBarItem>
			{remastered && <TitlebarDomMirror height={titlebarHeight} rects={mirrorRects} />}
		</>
	);
}

/**
 * Mirrors Odin's titlebar drag vs interactive control regions onto the hidden Classic document so
 * upstream `TitlebarDrag.swift` (macOS) and `TitlebarLayout.cs` (Windows) answer pointer hit-tests
 * consistently with Odin's active layout.
 */
function TitlebarDomMirror({ height, rects }: { readonly height: number; readonly rects: readonly ControlRect[] }) {
	return (
		<div
			aria-hidden="true"
			data-odin-titlebar-mirror=""
			style={
				{
					position: "fixed",
					top: 0,
					left: 0,
					right: 0,
					height: `${height}px`,
					zIndex: 2147483647,
					pointerEvents: "auto",
					"--app-region": "drag",
				} as CSSProperties
			}
		>
			{rects.map((r, idx) => (
				<button
					key={`${idx}:${r.x}:${r.y}:${r.w}:${r.h}`}
					tabIndex={-1}
					type="button"
					style={
						{
							position: "absolute",
							left: `${r.x}px`,
							top: `${r.y}px`,
							width: `${r.w}px`,
							height: `${r.h}px`,
							boxSizing: "border-box",
							padding: 0,
							margin: 0,
							border: 0,
							opacity: 0,
							pointerEvents: "auto",
							"--app-region": "no-drag",
						} as CSSProperties
					}
				/>
			))}
		</div>
	);
}
