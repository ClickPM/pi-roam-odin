// Spike #1 dynamic WKWebView script injection ordering and probe-liveness navigation signal.

import Foundation
import Network
import Testing
import WebKit

@testable import PiRemasteredKit


private final class LocalHTTPTestServer: @unchecked Sendable {
	private let listener: NWListener
	private let stateLock = NSLock()
	private var readyState = false

	init(html: String) throws {
		let parameters = NWParameters.tcp
		parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
		listener = try NWListener(using: parameters)
		listener.newConnectionHandler = { connection in
			connection.start(queue: .global())
			connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
				guard data != nil else { connection.cancel(); return }
				let body = Data(html.utf8)
				let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
				var response = Data(head.utf8)
				response.append(body)
				connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
			}
		}
		listener.stateUpdateHandler = { state in
			self.stateLock.lock()
			self.readyState = state == .ready
			self.stateLock.unlock()
		}
		listener.start(queue: .global())
	}

	var isReady: Bool {
		stateLock.lock()
		defer { stateLock.unlock() }
		return readyState
	}
	var port: Int? { listener.port.map { Int($0.rawValue) } }
	func stop() { listener.cancel() }
}

@Suite(.serialized, .timeLimit(.minutes(1)), .app) @MainActor struct WebProbeBridgeTests {
	private let base = URL(string: "http://example.test/w/index.html")!

	private func pageHTML(extra: String = "") -> String {
		"""
		<!doctype html><meta charset="utf-8"><script>
		window.__probeSawHost = typeof window.__piOdinHost;
		window.__probeReady = false;
		window.__probeReadySawHost = false;
		window.__probeHostReady = false;
		window.addEventListener('pi-odin-ready', () => {
			window.__probeReady = true;
			window.__probeReadySawHost = typeof window.__piOdinHost === 'object' && window.__piOdinHost.platform === 'macos';
		});
		window.addEventListener('pi-odin-host-ready', () => { window.__probeHostReady = true; });
		\(extra)
		</script><body>probe</body>
		"""
	}

	private func makeWebView() -> WKWebView {
		let configuration = WKWebViewConfiguration()
		return WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
	}

	private func waitForLoad(_ webView: WKWebView) async throws {
		try await until("web view finished loading") {
			await self.stringValue(webView, "document.readyState") == "complete" && !webView.isLoading
		}
	}

	private func boolValue(_ webView: WKWebView, _ script: String) async -> Bool {
		(try? await webView.evaluateJavaScript(script)) as? Bool ?? false
	}

	private func stringValue(_ webView: WKWebView, _ script: String) async -> String? {
		(try? await webView.evaluateJavaScript(script)) as? String
	}

	@Test func installingWhileLoadingBootstrapsCurrentDocumentAndReceivesLive() async throws {
		let webView = makeWebView()
		webView.loadHTMLString(pageHTML(), baseURL: base)
		let bridge = WebProbeBridge()
		var messages: [[String: Any]] = []
		bridge.onMessage = { body in
			if let dictionary = body as? [String: Any] { messages.append(dictionary) }
		}
		bridge.install(on: webView)
		try await waitForLoad(webView)
		try await until("host object exists") { await self.boolValue(webView, "typeof window.__piOdinHost === 'object'") }
		_ = try? await webView.evaluateJavaScript("window.__piOdinHost.send({type:'live'}); true")
		try await until("live message arrived") { messages.contains { $0["type"] as? String == "live" } }
	}

	@Test func reloadUsesAtDocumentStartUserScript() async throws {
		let server = try LocalHTTPTestServer(html: pageHTML())
		defer { server.stop() }
		try await until("local HTTP server is ready") { server.isReady && server.port != nil }
		let url = try #require(server.port.map { URL(string: "http://127.0.0.1:\($0)/w/index.html")! })
		let webView = makeWebView()
		webView.load(URLRequest(url: url))
		try await waitForLoad(webView)
		#expect(await stringValue(webView, "window.__probeSawHost") == "undefined")
		let bridge = WebProbeBridge()
		bridge.install(on: webView)
		_ = try? await webView.evaluateJavaScript("window.__marker = 1; true")
		webView.reload()
		try await until("new document committed") {
			await self.boolValue(webView, "window.__marker === undefined") && !webView.isLoading
		}
		try await waitForLoad(webView)
		try await until("parse-time host object exists after reload") {
			await self.stringValue(webView, "window.__probeSawHost") == "object"
		}
	}

	@Test func completedDocumentWasInertBeforeInjectionAndGetsReadyEvent() async throws {
		let webView = makeWebView()
		webView.loadHTMLString(pageHTML(), baseURL: base)
		try await waitForLoad(webView)
		#expect(await stringValue(webView, "window.__probeSawHost") == "undefined")
		let bridge = WebProbeBridge()
		bridge.install(on: webView)
		try await until("host-ready event reached completed document") {
			await self.boolValue(webView, "window.__probeHostReady === true")
		}
	}

	@Test func completedDocumentReceivesCanonicalPiOdinReadyAndLegacyHostReady() async throws {
		let webView = makeWebView()
		webView.loadHTMLString(pageHTML(), baseURL: base)
		try await waitForLoad(webView)
		#expect(await stringValue(webView, "window.__probeSawHost") == "undefined")
		#expect(await boolValue(webView, "window.__probeReady === false"))
		#expect(await boolValue(webView, "window.__probeHostReady === false"))
		let bridge = WebProbeBridge()
		bridge.install(on: webView)
		try await until("both pi-odin-ready and pi-odin-host-ready fired on completed document") {
			await self.boolValue(webView, "window.__probeReady === true && window.__probeHostReady === true")
		}
		#expect(await boolValue(webView, "window.__probeReadySawHost === true"))
	}

	@Test func historyPushStateDoesNotFlipIsLoading() async throws {
		let webView = makeWebView()
		webView.loadHTMLString(pageHTML(), baseURL: base)
		try await waitForLoad(webView)
		#expect(!webView.isLoading)
		_ = try? await webView.evaluateJavaScript("history.pushState(null, '', '/w/other?tab=2'); true")
		try await Task.sleep(for: .milliseconds(50))
		#expect(!webView.isLoading)
	}
}
