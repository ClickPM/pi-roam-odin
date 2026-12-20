// Web facet: inert in ordinary browsers; inside Pi Roam Remastered (`__piOdinHost`), bridges
// titlebar toggle, navigation lockstep, CSS safe areas & DPR, theme sync, DOM `--app-region`
// mirror, two-rAF `reveal -> painted` handshake, and queued single-use stream tickets.

import { Button } from "@earendil-works/elanor-react";
import { defineFacet, Translations } from "@earendil-works/p4/v1";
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
} from "@earendil-works/p4/v1/web";
import { TitleBarItem } from "@earendil-works/p4/v1/web/chrome";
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

function RemasteredProbe() {
	const [host, setHost] = useState<OdinHostBridge | undefined>(() =>
		typeof window === "undefined" ? undefined : resolveOdinHost(window),
	);
	const bridge = useHeld(OdinBridge, {}, NO_READ);
	const bridgeHeld = bridge.kind === "ready" ? bridge.held : undefined;
	const bridgeAction = useAction(bridgeHeld);
	const { t } = useMessages(messages);

	const [remastered, setRemastered] = useState(false);
	const [mirrorRects, setMirrorRects] = useState<readonly ControlRect[]>([]);
	const [titlebarHeight, setTitlebarHeight] = useState(52);
	const [ticketQueued, setTicketQueued] = useState(false);

	// Track late `__piOdinHost` updates or `pi-odin-ready` notifications cleanly.
	useEffect(() => {
		if (typeof window === "undefined") return;
		return observeOdinHost(window, (next) => {
			setHost((prev) => (prev === next ? prev : next));
		});
	}, []);

	useCommand(ToggleEngine, () => {
		host?.send({ type: "toggle" });
	});

	// Ensure unmodified F5 always calls `preventDefault()` so WebView2 never refreshes the page,
	// even when an overlay sheet temporarily suspends page-level command dispatch.
	useEffect(() => {
		if (host === undefined) return;
		const onKeyDown = (event: KeyboardEvent) => {
			if (event.key !== "F5" || event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) return;
			if (!event.defaultPrevented) {
				event.preventDefault();
				if (!event.repeat) host.send({ type: "toggle" });
			}
		};
		window.addEventListener("keydown", onKeyDown);
		return () => window.removeEventListener("keydown", onKeyDown);
	}, [host]);

	// Announce `live` once and lockstep route reporting via authoritative Navigation API (+ popstate/poll fallbacks).
	useEffect(() => {
		if (host === undefined) return;
		let lastEntry: string | undefined;
		const reportRoute = () => {
			const entry = currentRouteEntry(window.location);
			if (entry === lastEntry) return;
			lastEntry = entry;
			host.send({ type: "route", entry });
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
	}, [host]);

	// Observe `:root` safe-area & titlebar CSS custom properties and `devicePixelRatio`.
	useEffect(() => {
		if (host === undefined) return;
		let lastAreas: SafeAreasPayload | undefined;
		const reportAreas = () => {
			const next = readSafeAreas(window, document);
			if (sameSafeAreas(lastAreas, next)) return;
			lastAreas = next;
			host.send({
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
	}, [host]);

	// Observe resolved light/dark theme on `:root` + `prefers-color-scheme: dark`.
	useEffect(() => {
		if (host === undefined) return;
		let lastTheme: ResolvedTheme | undefined;
		const reportTheme = () => {
			const next = readResolvedTheme(window, document);
			if (next === lastTheme) return;
			lastTheme = next;
			host.send({ type: "theme", resolved: next });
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
	}, [host]);

	// Flush queued single-use stream ticket requests as soon as `OdinBridge` is ready.
	const issuingTicketRef = useRef(false);
	useEffect(() => {
		if (!ticketQueued || host === undefined || bridgeHeld === undefined || issuingTicketRef.current) return;
		let active = true;
		issuingTicketRef.current = true;
		setTicketQueued(false);
		void bridgeAction
			.overlap((ctx) => bridgeHeld.plain.ticket({}, ctx))
			.then((reply) => {
				if (!active || reply.kind !== "done") return;
				const url = toStreamWebSocketUrl(reply.value.url, window.location.origin);
				host.send({ type: "ticket", url });
			})
			.finally(() => {
				issuingTicketRef.current = false;
			});
		return () => {
			active = false;
		};
	}, [ticketQueued, host, bridgeHeld, bridgeAction]);

	// Listen for host control-plane commands (`engine`, `navigate`, `mirror`, `ticket`, `reveal`).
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
							host.send({ type: "painted" });
						},
					);
					break;
				case "ticket":
					setTicketQueued(true);
					break;
			}
		};

		window.addEventListener("pi-odin", onHostEvent);
		return () => {
			window.removeEventListener("pi-odin", onHostEvent);
			cancelReveal?.();
		};
	}, [host]);

	return (
		<>
			<TitleBarItem id="clickpm.odin.toggle">
				<Button hierarchy="tertiary" iconStart={<LayersIcon />} onClick={() => host?.send({ type: "toggle" })}>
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
