// WKWebView probe injection and origin-checked control-plane reception (Spike #1).

import Foundation
import WebKit

@MainActor
final class WebProbeBridge {
	static let handlerName = "piOdin"

	static let bootstrap = """
	if (!window.__piOdinHost) {
		window.__piOdinHost = {
			platform: "macos",
			send(payload) { window.webkit.messageHandlers.piOdin.postMessage(payload); }
		};
	}
	window.dispatchEvent(new CustomEvent("pi-odin-ready"));
	window.dispatchEvent(new CustomEvent("pi-odin-host-ready"));
	"""

	private weak var webView: WKWebView?
	private let proxy = ScriptHandlerProxy()
	private(set) var installed = false
	var onMessage: ((Any) -> Void)?

	init() {
		proxy.owner = self
	}

	func install(on webView: WKWebView) {
		self.webView = webView
		let controller = webView.configuration.userContentController
		controller.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .page)
		controller.add(proxy, contentWorld: .page, name: Self.handlerName)
		let script = WKUserScript(source: Self.bootstrap, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
		controller.addUserScript(script)
		// The already-mounted document missed atDocumentStart; documents committed after addUserScript do not.
		webView.evaluateJavaScript(Self.bootstrap, in: nil, in: .page, completionHandler: nil)
		installed = true
	}

	func uninstall() {
		guard let webView else { return }
		webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .page)
		installed = false
	}

	static func accepts(message: WKScriptMessage, webView: WKWebView) -> Bool {
		guard message.frameInfo.isMainFrame, let page = webView.url else { return false }
		let origin = message.frameInfo.securityOrigin
		let pagePort = page.port ?? (page.scheme == "https" ? 443 : 80)
		let originPort = origin.port == 0 ? (origin.protocol == "https" ? 443 : 80) : origin.port
		return origin.protocol == page.scheme && origin.host == page.host && originPort == pagePort
	}

	fileprivate func receive(_ message: WKScriptMessage) {
		guard let webView, Self.accepts(message: message, webView: webView) else { return }
		onMessage?(message.body)
	}
}

private final class ScriptHandlerProxy: NSObject, WKScriptMessageHandler {
	weak var owner: WebProbeBridge?

	func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
		MainActor.assumeIsolated { owner?.receive(message) }
	}
}
