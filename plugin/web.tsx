// Web facet: inert in ordinary browsers; inside Pi Roam Remastered (`__piOdinHost`), bridges
// titlebar toggle, navigation lockstep, CSS safe areas, DOM `--app-region` mirror, and stream tickets.

import { Button } from "@earendil-works/elanor-react";
import { defineFacet, Translations } from "@earendil-works/p4/v1";
import {
	type Command,
	command,
	navigate,
	pageHold,
	replaceAddress,
	useCommand,
	useHeld,
	useMessages,
} from "@earendil-works/p4/v1/web";
import { TitleBarItem } from "@earendil-works/p4/v1/web/chrome";
import { useEffect, useState } from "react";
import { OdinBridge } from "./contract.ts";
import { messages } from "./messages.ts";
import { odinPlugin } from "./plugin.ts";

declare global {
	interface Window {
		__piOdinHost?: {
			readonly platform: "macos" | "windows";
			readonly send: (payload: Record<string, unknown>) => void;
		};
	}
}

export const ToggleEngine: Command = {
	id: odinPlugin.id("toggle-engine"),
	title: messages.message("toggleEngine"),
	keys: ["f5", { key: "alt+mod+g", platform: "mac" }],
};

export default defineFacet((_host, self) => {
	self.contribute(Translations, messages.translations);
	if (typeof window === "undefined" || window.__piOdinHost === undefined) {
		return;
	}
	command(self, ToggleEngine);
	pageHold(self, RemasteredProbe);
});

type ControlRect = { readonly x: number; readonly y: number; readonly w: number; readonly h: number };

function RemasteredProbe() {
	const host = window.__piOdinHost;
	const bridge = useHeld(OdinBridge, {});
	const { t } = useMessages(messages);
	const [remastered, setRemastered] = useState(false);
	const [mirrorRects, setMirrorRects] = useState<readonly ControlRect[]>([]);
	const [titlebarHeight, setTitlebarHeight] = useState(52);

	useCommand(ToggleEngine, () => {
		host?.send({ type: "toggle" });
	});

	// Report route changes from the authoritative browser Navigation API to the host shell.
	useEffect(() => {
		if (host === undefined) return;
		const reportRoute = () => {
			host.send({
				type: "route",
				entry: `${window.location.pathname}${window.location.search}${window.location.hash}`,
			});
		};
		host.send({ type: "live" });
		reportRoute();
		const nav = (window as unknown as { navigation?: EventTarget }).navigation;
		nav?.addEventListener("currententrychange", reportRoute);
		return () => nav?.removeEventListener("currententrychange", reportRoute);
	}, [host]);

	// Listen for host control-plane commands (`engine`, `navigate`, `mirror`, `ticket?`, `reveal?`).
	useEffect(() => {
		if (host === undefined) return;
		const onHostEvent = (raw: Event) => {
			const detail = (raw as CustomEvent<Record<string, unknown>>).detail;
			if (!detail || typeof detail.type !== "string") return;
			switch (detail.type) {
				case "engine":
					setRemastered(Boolean(detail.remastered));
					break;
				case "navigate":
					if (typeof detail.entry === "string") {
						if (detail.replace === true) replaceAddress(detail.entry);
						else navigate(detail.entry);
					}
					break;
				case "mirror":
					if (typeof detail.titlebarHeight === "number") setTitlebarHeight(detail.titlebarHeight);
					if (Array.isArray(detail.rects)) setMirrorRects(detail.rects as ControlRect[]);
					break;
				case "reveal":
					requestAnimationFrame(() => {
						requestAnimationFrame(() => host.send({ type: "painted" }));
					});
					break;
				case "ticket":
					if (bridge.kind === "ready") {
						void bridge.held.plain.ticket({}, undefined as never).then(({ url }) => {
							host.send({ type: "ticket", url });
						});
					}
					break;
			}
		};
		window.addEventListener("pi-odin", onHostEvent);
		return () => window.removeEventListener("pi-odin", onHostEvent);
	}, [host, bridge]);

	return (
		<>
			<TitleBarItem id="clickpm.odin.toggle">
				<Button onClick={() => host?.send({ type: "toggle" })}>{t("toggleBadge")}</Button>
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
				} as React.CSSProperties
			}
		>
			{rects.map((r, idx) => (
				<button
					key={idx}
					tabIndex={-1}
					type="button"
					style={
						{
							position: "absolute",
							left: `${r.x}px`,
							top: `${r.y}px`,
							width: `${r.w}px`,
							height: `${r.h}px`,
							opacity: 0,
							"--app-region": "no-drag",
						} as React.CSSProperties
					}
				/>
			))}
		</div>
	);
}
