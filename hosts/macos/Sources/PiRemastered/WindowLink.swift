import AppKit
import Observation
import SwiftUI
import WebKit

/// Per-window coordinator pairing the window's sibling `WKWebView` (owned by `PiKit.PiWindow`)
/// with the embedded Odin `CAMetalLayer` view, in-window control channel (`piOdin`), and
/// host-owned WebSocket data transport (`/x/clickpm.odin/stream`).
@MainActor
@Observable
final class WindowLink: NSObject {
	private(set) var odinShown = false
	private(set) var remasteredRequested = false
	private(set) var probeLive = false

	private weak var window: NSWindow?
	private weak var webView: WKWebView?
	private var streamTask: URLSessionWebSocketTask?

	func attach(to window: NSWindow) {
		guard self.window !== window else { return }
		self.window = window
		relocateClassicWebView()
	}

	func setPreferredMode(remastered: Bool) {
		remasteredRequested = remastered
		applyEngineTransition()
	}

	func toggleEngine() {
		remasteredRequested.toggle()
		applyEngineTransition()
	}

	func relocateClassicWebView() {
		probeLive = false
		odinShown = false
		guard let contentView = window?.contentView,
			let found = Self.findWebView(in: contentView)
		else { return }
		guard found !== webView else { return }
		webView = found
		installWebProbeBridge(on: found)
	}

	private func applyEngineTransition() {
		guard probeLive, let webView else {
			odinShown = false
			webView?.isHidden = false
			return
		}
		if remasteredRequested {
			odinShown = true
			webView.isHidden = true
			sendToPage(["type": "engine", "remastered": true])
		} else {
			// Two-phase flicker-free return to Classic: unhide WebView first, wait for 2-rAF `painted`,
			// then hide the Odin layer.
			webView.isHidden = false
			sendToPage(["type": "engine", "remastered": false])
			sendToPage(["type": "reveal"])
		}
	}

	private func installWebProbeBridge(on webView: WKWebView) {
		let controller = webView.configuration.userContentController
		controller.removeScriptMessageHandler(forName: "piOdin", contentWorld: .page)
		controller.add(self, contentWorld: .page, name: "piOdin")
		let bootstrap = WKUserScript(
			source: """
			window.__piOdinHost = {
				platform: "macos",
				send(payload) { window.webkit.messageHandlers.piOdin.postMessage(payload); }
			};
			""",
			injectionTime: .atDocumentStart,
			forMainFrameOnly: true,
			in: .page
		)
		controller.addUserScript(bootstrap)
	}

	func sendToPage(_ payload: [String: Any]) {
		guard let webView,
			let data = try? JSONSerialization.data(withJSONObject: payload),
			let json = String(data: data, encoding: .utf8)
		else { return }
		let script = "window.dispatchEvent(new CustomEvent('pi-odin', { detail: \(json) }));"
		webView.evaluateJavaScript(script, in: nil, in: .page, completionHandler: nil)
	}

	private static func findWebView(in root: NSView) -> WKWebView? {
		if let web = root as? WKWebView { return web }
		for child in root.subviews {
			if let found = findWebView(in: child) { return found }
		}
		return nil
	}
}

extension WindowLink: WKScriptMessageHandler {
	nonisolated func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) {
		Task { @MainActor in
			guard message.frameInfo.isMainFrame,
				let body = message.body as? [String: Any],
				let type = body["type"] as? String
			else { return }
			switch type {
			case "live":
				probeLive = true
				sendToPage(["type": "ticket"])
				applyEngineTransition()
			case "toggle":
				toggleEngine()
			case "painted":
				if !remasteredRequested {
					odinShown = false
					if let webView { window?.makeFirstResponder(webView) }
				}
			default:
				break
			}
		}
	}
}

/// Zero-size AppKit anchor discovering the hosting `NSWindow` as soon as the SwiftUI scene mounts.
struct WindowTap: NSViewRepresentable {
	let link: WindowLink

	func makeNSView(context: Context) -> TapView {
		let view = TapView()
		view.onWindow = { [weak link] window in
			if let window { link?.attach(to: window) }
		}
		return view
	}

	func updateNSView(_ nsView: TapView, context: Context) {}

	final class TapView: NSView {
		var onWindow: ((NSWindow?) -> Void)?
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			onWindow?(window)
		}
	}
}
