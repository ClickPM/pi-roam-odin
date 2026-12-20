// Host-owned authenticated WebSocket data plane, cookie mapping, and pure ticket helpers.

import Foundation
import OSLog
import WebKit

enum HostTransportError: Error {
	case invalidTicket
	case foreignOrigin
}

private final class HostTransportDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
	weak var owner: HostTransport?

	func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
		MainActor.assumeIsolated { owner?.transportDidOpen(webSocketTask) }
	}

	func urlSession(
		_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
		didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
	) {
		MainActor.assumeIsolated { owner?.transportDidClose(webSocketTask, code: Int32(closeCode.rawValue)) }
	}
}

@MainActor
final class HostTransport {
	private var task: URLSessionWebSocketTask?
	private var session: URLSession?
	private var receiveTask: Task<Void, Never>?
	private var reconnectTask: Task<Void, Never>?
	private weak var webView: WKWebView?
	private var pageURL: URL?
	private var ticketURL: URL?
	private var shouldRun = false
	private var opened = false
	private var attempts = 0
	private var generation = 0
	private var delegate: HostTransportDelegate?
	private let logger = Logger(subsystem: "com.clickpm.pi-roam-odin", category: "transport")

	var onOpen: (() -> Void)?
	var onReceive: ((Data, Bool) -> Void)?
	var onClosed: ((Int32) -> Void)?
	var onNeedTicket: (() -> Void)?

	nonisolated static func resolveTicket(_ raw: String, page: URL) -> URL? {
		guard let ticket = URL(string: raw, relativeTo: page)?.absoluteURL else { return nil }
		guard var components = URLComponents(url: ticket, resolvingAgainstBaseURL: true) else { return nil }
		switch components.scheme?.lowercased() {
		case "http": components.scheme = "ws"
		case "https": components.scheme = "wss"
		case "ws", "wss": break
		default: return nil
		}
		return components.url
	}

	nonisolated static func sameOrigin(_ ticket: URL, page: URL) -> Bool {
		func normalized(_ url: URL) -> (String?, Int?) {
			(url.host, url.port ?? (url.scheme == "https" || url.scheme == "wss" ? 443 : 80))
		}
		let a = normalized(ticket)
		let b = normalized(page)
		return a.0 == b.0 && a.1 == b.1
	}

	nonisolated static func filteredCookies(_ cookies: [HTTPCookie], for url: URL, now: Date = Date()) -> [HTTPCookie] {
		guard let host = url.host?.lowercased() else { return [] }
		let secure = url.scheme == "wss" || url.scheme == "https"
		return cookies.filter { cookie in
			guard !cookie.isSecure || secure else { return false }
			if let expires = cookie.expiresDate, expires <= now { return false }
			let domain = cookie.domain.lowercased()
			let hostMatches = domain.hasPrefix(".")
				? host == String(domain.dropFirst()) || host.hasSuffix(domain)
				: host == domain
			guard hostMatches else { return false }
			let cookiePath = cookie.path.hasPrefix("/") ? cookie.path : "/" + cookie.path
			let requestPath = url.path.isEmpty ? "/" : url.path
			guard requestPath.hasPrefix(cookiePath) else { return false }
			return cookiePath == "/" || requestPath.count == cookiePath.count || cookiePath.hasSuffix("/") || requestPath.dropFirst(cookiePath.count).first == "/"
		}
	}

	nonisolated static func request(for url: URL, cookies: [HTTPCookie]) -> URLRequest {
		var request = URLRequest(url: url)
		let headers = HTTPCookie.requestHeaderFields(with: filteredCookies(cookies, for: url))
		for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
		// No Origin header: Chord rejects foreign origins and browser cookies authenticate this host-owned socket.
		return request
	}

	func start(ticket rawTicket: String, pageURL: URL, webView: WKWebView) {
		guard let ticket = Self.resolveTicket(rawTicket, page: pageURL), Self.sameOrigin(ticket, page: pageURL) else {
			logger.error("rejected invalid or foreign-origin Odin stream ticket")
			return
		}
		stop(closeCode: 1001, notify: false)
		shouldRun = true
		self.webView = webView
		self.pageURL = pageURL
		ticketURL = ticket
		Task { [weak self] in await self?.connect() }
	}

	private func connect() async {
		guard shouldRun, let ticketURL, let webView else { return }
		generation += 1
		let expectedGeneration = generation
		let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
		guard shouldRun, generation == expectedGeneration else { return }
		let configuration = URLSessionConfiguration.ephemeral
		configuration.httpShouldSetCookies = false
		configuration.httpCookieAcceptPolicy = .never
		configuration.httpCookieStorage = nil
		let delegate = HostTransportDelegate()
		delegate.owner = self
		let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: .main)
		self.delegate = delegate
		let request = Self.request(for: ticketURL, cookies: cookies)
		let task = session.webSocketTask(with: request)
		task.maximumMessageSize = 1 << 20
		self.session = session
		self.task = task
		task.resume()
		attempts += 1
		receiveLoop(task)
	}

	func transportDidOpen(_ openedTask: URLSessionWebSocketTask) {
		guard task === openedTask else { return }
		markOpenIfNeeded()
	}

	func transportDidClose(_ closedTask: URLSessionWebSocketTask, code: Int32) {
		guard task === closedTask else { return }
		finish(code: code == 0 ? 1006 : code)
	}

	private func markOpenIfNeeded() {
		guard !opened else { return }
		opened = true
		attempts = 0
		onOpen?()
	}

	private func receiveLoop(_ task: URLSessionWebSocketTask) {
		receiveTask = Task { [weak self, weak task] in
			guard let task else { return }
			while !Task.isCancelled {
				do {
					let message = try await task.receive()
					guard let self, self.task === task else { return }
					self.markOpenIfNeeded()
					switch message {
					case .data(let data): self.onReceive?(data, false)
					case .string(let text): self.onReceive?(Data(text.utf8), true)
					@unknown default: break
					}
				} catch {
					guard let self, self.task === task else { return }
					let code = Int32(task.closeCode.rawValue)
					self.finish(code: code == 0 ? 1006 : code)
					return
				}
			}
		}
	}

	private func finish(code: Int32) {
		guard shouldRun else { return }
		shouldRun = false
		opened = false
		receiveTask?.cancel()
		task?.cancel(with: .normalClosure, reason: nil)
		session?.invalidateAndCancel()
		task = nil
		session = nil
		delegate = nil
		onClosed?(code)
		scheduleReconnect()
	}

	private func scheduleReconnect() {
		guard webView != nil else { return }
		let delay = min(30.0, pow(2.0, Double(max(0, attempts - 1))))
		reconnectTask?.cancel()
		reconnectTask = Task { [weak self] in
			try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
			guard !Task.isCancelled else { return }
			self?.onNeedTicket?()
		}
	}

	func send(_ data: Data, isText: Bool) {
		guard let task else { return }
		let message: URLSessionWebSocketTask.Message = isText
			? .string(String(decoding: data, as: UTF8.self))
			: .data(data)
		task.send(message) { _ in }
	}

	func stop(closeCode: Int32 = 1001, notify: Bool = true) {
		shouldRun = false
		opened = false
		generation += 1
		let hadTask = task != nil
		reconnectTask?.cancel()
		receiveTask?.cancel()
		task?.cancel(with: .goingAway, reason: nil)
		session?.invalidateAndCancel()
		task = nil
		session = nil
		delegate = nil
		if notify, hadTask { onClosed?(closeCode) }
	}
}
