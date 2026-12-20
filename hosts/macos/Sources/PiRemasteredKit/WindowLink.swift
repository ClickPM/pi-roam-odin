// Per-window coordinator binding PiKit's classic WKWebView, probe, transport, titlebar, and Odin surface.

import AppKit
import Foundation
import Observation
import OSLog
import QuartzCore
import SwiftUI
import WebKit

@MainActor
@Observable
public final class WindowLink {
	public private(set) var odinShown = false
	public private(set) var remasteredRequested = false
	public private(set) var probeLive = false
	public var canToggle: Bool { toggle.probeLive && toggle.available && !toggle.locked }

	private weak var window: NSWindow?
	private weak var webView: WKWebView?
	private weak var retiredWebView: WKWebView?
	private weak var surface: OdinSurfaceNSView?
	private let bridge = WebProbeBridge()
	private let transport = HostTransport()
	private var toggle = EngineToggle(available: OdinEngine.shared.isAvailable)
	private var monitor: TitlebarPassthrough?
	private var loadingObservation: NSKeyValueObservation?
	private var discoveryTask: Task<Void, Never>?
	private var revealTask: Task<Void, Never>?
	private var wakeupWorkItem: DispatchWorkItem?
	private var titlebarBand = CGRect(x: 0, y: 0, width: 0, height: 52)
	private var lastTitlebarHeight = 52.0
	private var backdrop = "vibrancy"
	private var resolvedTheme: String?
	private var modalOverlayOpen = false
	private weak var toolbarScrimView: NSView?
	private let logger = Logger(subsystem: "com.clickpm.pi-roam-odin", category: "window")

	public init() {
		bridge.onMessage = { [weak self] body in self?.receiveProbeBody(body) }
		transport.onOpen = { [weak self] in self?.surface?.odinView?.transportOpen() }
		transport.onReceive = { [weak self] data, isText in self?.surface?.odinView?.transportRecv(data, isText: isText) }
		transport.onClosed = { [weak self] code in self?.surface?.odinView?.transportClosed(code) }
		transport.onNeedTicket = { [weak self] in
			if self?.probeLive == true { self?.requestTicket() }
		}
	}

	func attach(to window: NSWindow) {
		guard self.window !== window else { return }
		self.window = window
		relocateClassicWebView()
	}

	func detach() {
		discoveryTask?.cancel()
		discoveryTask = nil
		loadingObservation = nil
		bridge.uninstall()
		transport.stop(closeCode: 1001)
		setNativeToolbarDimmed(false)
		toolbarScrimView?.removeFromSuperview()
		toolbarScrimView = nil
		removeMonitor()
		window = nil
		webView = nil
	}

	func attachSurface(_ surface: OdinSurfaceNSView) {
		self.surface = surface
		if let resolvedTheme {
			surface.updateThemeAppearance(resolvedTheme)
		}
		surface.updateBackdrop(backdrop)
	}

	public func setPreferredMode(remastered: Bool) {
		apply(toggle.send(remastered ? .requestRemastered : .requestClassic))
	}

	public func toggleEngine() {
		apply(toggle.send(.toggle))
	}

	public func relocateClassicWebView() {
		guard window != nil else { return }
		if let current = webView {
			retiredWebView = current
			bridge.uninstall()
			loadingObservation = nil
			transport.stop(closeCode: 1001)
			apply(toggle.send(.rebind))
		}
		startDiscovery()
	}

	func pushHostFrame(to view: (any OdinViewAPI)?) {
		guard let view else { return }
		let dark: Bool
		if let resolvedTheme {
			dark = resolvedTheme.lowercased() != "light"
		} else {
			let appearance = surface?.effectiveAppearance ?? window?.effectiveAppearance ?? NSApp?.effectiveAppearance
			dark = appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		}
		view.pageMessage(ControlPlane.encodeHostFrame(dark: dark, backdrop: backdrop))
	}

	func odinTransportSend(_ data: Data, isText: Bool) {
		transport.send(data, isText: isText)
	}

	func handleOdinPageMessage(_ json: String) {
		// The C ABI callback is synchronous: never call host or engine behavior back inside it.
		DispatchQueue.main.async { [weak self] in
			MainActor.assumeIsolated { self?.dispatchOdinCommand(json) }
		}
	}

	func updateTitlebarControls(_ rects: [CGRect]) {
		let payload: [String: Any] = [
			"type": "mirror",
			"titlebarHeight": lastTitlebarHeight,
			"rects": rects.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] },
		]
		sendToPage(payload)
	}

	func dispatchOdinCommand(_ json: String) {
		switch ControlPlane.decodeOdinCommand(json) {
		case .navigate(let entry, let replace):
			sendToPage(["type": "navigate", "entry": entry, "replace": replace])
		case .toggle:
			apply(toggle.send(.requestClassic))
		case .fallback(let reason):
			logger.error("Odin fallback: \(reason, privacy: .public)")
			apply(toggle.send(.fallback))
		case .backdrop(let material):
			backdrop = material
			surface?.updateBackdrop(material)
		case .theme(let dark):
			let resolved = dark ? "dark" : "light"
			resolvedTheme = resolved
			surface?.updateThemeAppearance(resolved)
		case .modal(let open):
			modalOverlayOpen = open
			if odinShown {
				setNativeToolbarDimmed(open)
			}
		case .wakeup(let delayMs):
			scheduleWakeup(delayMs)
		case .unknown(let type):
			logger.debug("ignored Odin page command: \(type, privacy: .public)")
		case .malformed:
			logger.warning("malformed Odin page command")
		}
	}

	private func scheduleWakeup(_ delayMs: Double) {
		wakeupWorkItem?.cancel()
		let clamped = min(60_000, max(0, delayMs))
		let item = DispatchWorkItem { [weak self] in
			MainActor.assumeIsolated { self?.surface?.frameLoop?.requestFrame() }
		}
		wakeupWorkItem = item
		DispatchQueue.main.asyncAfter(deadline: .now() + clamped / 1000, execute: item)
	}

	func receiveProbeBody(_ body: Any) {
		if let json = ControlPlane.reserializeJSON(body), let type = (body as? [String: Any])?["type"] as? String,
			["live", "route", "areas", "theme", "painted"].contains(type)
		{
			surface?.odinView?.pageMessage(json)
		}
		guard let message = ControlPlane.decodeProbe(body: body) else { return }
		switch message {
		case .live:
			probeLive = true
			apply(toggle.send(.probeLive))
			requestTicket()
		case .route:
			break
		case .areas(_, let titlebar, _):
			titlebarBand = titlebar
			lastTitlebarHeight = titlebar.height > 0 ? titlebar.height : 52
			monitor?.updateBand(titlebar)
			if odinShown && modalOverlayOpen {
				updateToolbarScrimFrame()
			}
		case .theme(let resolved):
			resolvedTheme = resolved
			surface?.updateThemeAppearance(resolved)
		case .ticket(let url):
			guard let webView, let page = webView.url else { return }
			transport.start(ticket: url, pageURL: page, webView: webView)
		case .toggle:
			apply(toggle.send(.toggle))
		case .painted:
			apply(toggle.send(.painted))
		}
	}

	private func requestTicket() {
		sendToPage(["type": "ticket"])
	}

	func sendToPage(_ payload: [String: Any]) {
		guard let json = ControlPlane.encodeHostToPage(payload) else { return }
		sendScript(ControlPlane.hostEventScript(jsonDetail: json))
	}

	private func sendScript(_ script: String) {
		webView?.evaluateJavaScript(script, in: nil, in: .page, completionHandler: nil)
	}

	private func apply(_ effects: [EngineEffect]) {
		remasteredRequested = toggle.remasteredRequested
		probeLive = toggle.probeLive
		guard !effects.isEmpty else { return }
		CATransaction.begin()
		for effect in effects {
			switch effect {
			case .setActive(let active):
				surface?.setEngineActive(active)
			case .renderInitialFrame:
				surface?.renderInitialFrame()
			case .sendPageEngine(let remastered):
				sendToPage(["type": "engine", "remastered": remastered])
			case .sendPageReveal:
				sendToPage(["type": "reveal"])
			case .showOdinHideWeb:
				odinShown = true
				webView?.isHidden = true
				surface?.superview?.isHidden = false
				setNativeToolbarDimmed(modalOverlayOpen)
			case .unhideWeb:
				webView?.isHidden = false
			case .hideOdin:
				odinShown = false
				setNativeToolbarDimmed(false)
				surface?.superview?.isHidden = true
			case .focusOdin:
				if let surface { window?.makeFirstResponder(surface) }
			case .focusWeb:
				if let webView { window?.makeFirstResponder(webView) }
			case .installTitlebarMonitor:
				installMonitor()
			case .removeTitlebarMonitor:
				removeMonitor()
			case .startRevealTimeout(let milliseconds, let token):
				revealTask?.cancel()
				revealTask = Task { [weak self] in
					try? await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
					guard !Task.isCancelled else { return }
					self?.apply(self?.toggle.send(.revealTimeout(token: token)) ?? [])
				}
			case .cancelRevealTimeout:
				revealTask?.cancel()
				revealTask = nil
			}
		}
		CATransaction.commit()
	}

	private func setNativeToolbarDimmed(_ dimmed: Bool) {
		monitor?.setModalActive(dimmed)
		if let items = window?.toolbar?.items {
			for item in items {
				item.isEnabled = !dimmed
			}
		}
		guard let frameView = window?.contentView?.superview else { return }
		if dimmed {
			let scrim: NSView
			if let existing = toolbarScrimView, existing.superview === frameView {
				scrim = existing
			} else {
				let created = ModalToolbarScrimView(frame: .zero)
				created.wantsLayer = true
				// Keep the container layer clear and dim ONLY native toolbar item capsules so Odin's
				// already-scrimmed titlebar area (`x >= titlebarBand.minX`) is NEVER double-dimmed (`M-32`).
				created.layer?.backgroundColor = nil
				created.autoresizingMask = [.width, .minYMargin]
				if let titlebarContainer = frameView.subviews.first(where: { NSStringFromClass(type(of: $0)).contains("TitlebarContainer") }) {
					frameView.addSubview(created, positioned: .above, relativeTo: titlebarContainer)
				} else {
					frameView.addSubview(created)
				}
				toolbarScrimView = created
				scrim = created
			}
			scrim.isHidden = false
			updateToolbarScrimFrame()
		} else {
			toolbarScrimView?.isHidden = true
		}
	}

	private func updateToolbarScrimFrame() {
		guard let frameView = window?.contentView?.superview, let scrim = toolbarScrimView else { return }
		let h = max(CGFloat(lastTitlebarHeight), titlebarBand.height)
		let y = max(0, frameView.bounds.height - h)
		scrim.frame = CGRect(x: 0, y: y, width: frameView.bounds.width, height: h)
		guard let rootLayer = scrim.layer else { return }
		rootLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
		let dimColor = NSColor(white: 0, alpha: 0.40).cgColor
		var rawRects: [CGRect] = []
		if let items = window?.toolbar?.items {
			for item in items {
				guard let itemView = item.view, !itemView.isHidden, itemView.window === window else { continue }
				// Use `item.view` directly (y≈8..44) rather than the 52pt `NSToolbarItemViewer` wrapper
				// so only the Liquid Glass capsules themselves are dimmed with zero y=52 seam (`M-32`).
				let rect = scrim.convert(itemView.bounds, from: itemView).intersection(scrim.bounds)
				guard rect.width >= 4, rect.height >= 4 else { continue }
				rawRects.append(rect)
			}
		}
		// Merge adjacent toolbar item views (e.g. Home + Pi Switcher touching at x≈213) into one seamless pill.
		rawRects.sort { $0.minX < $1.minX }
		var mergedRects: [CGRect] = []
		for rect in rawRects {
			if let last = mergedRects.last, rect.minX <= last.maxX + 4, abs(rect.midY - last.midY) <= 6 {
				mergedRects[mergedRects.count - 1] = last.union(rect)
			} else {
				mergedRects.append(rect)
			}
		}
		for rect in mergedRects {
			let pill = CALayer()
			pill.frame = rect
			pill.cornerRadius = rect.height * 0.5
			pill.backgroundColor = dimColor
			rootLayer.addSublayer(pill)
		}
		if mergedRects.isEmpty && titlebarBand.minX > 84 {
			// Fallback when toolbar views are not yet laid out: cover only the native toolbar strip (past traffic lights).
			let pill = CALayer()
			pill.frame = CGRect(x: 78, y: max(0, (h - 32) * 0.5), width: max(0, titlebarBand.minX - 84), height: min(32, h))
			pill.cornerRadius = pill.frame.height * 0.5
			pill.backgroundColor = dimColor
			rootLayer.addSublayer(pill)
		}
	}

	private func installMonitor() {
		guard monitor == nil, let window, let surface else { return }
		monitor = TitlebarPassthrough(window: window, surface: surface)
		monitor?.updateBand(titlebarBand)
		monitor?.setModalActive(odinShown && modalOverlayOpen)
	}

	private func removeMonitor() {
		monitor?.stop()
		monitor = nil
	}

	func probeConnectionLost() {
		apply(toggle.send(.probeLost))
	}

	private func startDiscovery() {
		discoveryTask?.cancel()
		discoveryTask = Task { [weak self] in
			var delay: UInt64 = 50_000_000
			while !Task.isCancelled {
				guard let self, let window = self.window else { return }
				if let found = self.findClassicWebView(in: window.contentView), found !== self.retiredWebView {
					self.bind(found)
					return
				}
				try? await Task.sleep(nanoseconds: delay)
				delay = min(1_000_000_000, delay * 2)
			}
		}
	}

	private func findClassicWebView(in root: NSView?) -> WKWebView? {
		guard let root else { return nil }
		var all: [WKWebView] = []
		collectWebViews(root, into: &all)
		return all.filter { web in
			!NSStringFromClass(type(of: web)).contains("Inspector")
		}.sorted { lhs, rhs in
			let lhsIdentified = lhs.configuration.websiteDataStore.identifier != nil
			let rhsIdentified = rhs.configuration.websiteDataStore.identifier != nil
			if lhsIdentified != rhsIdentified { return lhsIdentified && !rhsIdentified }
			return lhs.frame.width * lhs.frame.height > rhs.frame.width * rhs.frame.height
		}.first
	}

	private func collectWebViews(_ view: NSView, into result: inout [WKWebView]) {
		if let web = view as? WKWebView { result.append(web) }
		for child in view.subviews { collectWebViews(child, into: &result) }
	}

	private func bind(_ webView: WKWebView) {
		self.webView = webView
		probeLive = false
		bridge.install(on: webView)
		loadingObservation = webView.observe(\.isLoading, options: [.new, .old]) { [weak self] web, change in
			MainActor.assumeIsolated {
				guard change.oldValue == false, change.newValue == true else { return }
				self?.probeConnectionLost()
			}
		}
	}
}

/// Non-hit-testing titlebar scrim placed above AppKit's `NSTitlebarContainerView` while Odin's
/// modal overlay is open, dimming native Liquid Glass capsules evenly while traffic lights stay crisp.
private final class ModalToolbarScrimView: NSView {
	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Zero-size AppKit anchor discovering the hosting NSWindow as soon as the SwiftUI scene mounts.
public struct WindowTap: NSViewRepresentable {
	let link: WindowLink

	public init(link: WindowLink) { self.link = link }

	public func makeNSView(context: Context) -> TapView {
		let view = TapView()
		view.onWindow = { [weak link] window in
			if let window { link?.attach(to: window) } else { link?.detach() }
		}
		return view
	}

	public func updateNSView(_ nsView: TapView, context: Context) {}

	public final class TapView: NSView {
		var onWindow: ((NSWindow?) -> Void)?
		override public func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			onWindow?(window)
		}
	}
}
