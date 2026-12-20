// Pure ticket URL, origin, cookie, and request-header tests.

import Foundation
import Testing

@testable import PiRemasteredKit

@Suite struct TransportTests {
	private let page = URL(string: "https://pi.example.com:8443/w/one?x=1")!

	@Test func ticketResolutionAndSchemeMapping() throws {
		let relative = try #require(HostTransport.resolveTicket("/x/clickpm.odin/stream?pi-roam-token=t", page: page))
		#expect(relative.scheme == "wss")
		#expect(relative.host == "pi.example.com")
		#expect(relative.port == 8443)
		let absolute = try #require(HostTransport.resolveTicket("https://pi.example.com:8443/x/stream?pi-roam-token=t", page: page))
		#expect(absolute.scheme == "wss")
		let insecure = try #require(HostTransport.resolveTicket("http://pi.example.com:8080/x/stream", page: URL(string: "http://pi.example.com:8080/w")!))
		#expect(insecure.scheme == "ws")
		#expect(HostTransport.resolveTicket("ftp://pi.example.com/x", page: page) == nil)
	}

	@Test func foreignOriginRejectedByHostOrPort() {
		let same = URL(string: "wss://pi.example.com:8443/x")!
		#expect(HostTransport.sameOrigin(same, page: page))
		#expect(!HostTransport.sameOrigin(URL(string: "wss://evil.example.com:8443/x")!, page: page))
		#expect(!HostTransport.sameOrigin(URL(string: "wss://pi.example.com:9443/x")!, page: page))
	}

	private func cookie(name: String, domain: String, path: String = "/", secure: Bool = false, expires: Date? = nil) -> HTTPCookie {
		var properties: [HTTPCookiePropertyKey: Any] = [
			.name: name, .value: "v", .domain: domain, .path: path,
		]
		if secure { properties[.secure] = "TRUE" }
		if let expires { properties[.expires] = expires }
		return HTTPCookie(properties: properties)!
	}

	@Test func cookieFilteringHonorsDomainPathSecureAndExpiry() {
		let now = Date()
		let cookies = [
			cookie(name: "root", domain: ".example.com"),
			cookie(name: "path", domain: ".example.com", path: "/x"),
			cookie(name: "otherpath", domain: ".example.com", path: "/other"),
			cookie(name: "secure", domain: ".example.com", secure: true),
			cookie(name: "expired", domain: ".example.com", expires: now.addingTimeInterval(-1)),
			cookie(name: "foreign", domain: "evil.example.com"),
		]
		let secureURL = URL(string: "wss://pi.example.com/x/stream")!
		let names = HostTransport.filteredCookies(cookies, for: secureURL, now: now).map(\.name).sorted()
		#expect(names == ["path", "root", "secure"])
		let insecureURL = URL(string: "ws://pi.example.com/x/stream")!
		#expect(!HostTransport.filteredCookies(cookies, for: insecureURL, now: now).map(\.name).contains("secure"))
		let boundaryURL = URL(string: "wss://pi.example.com/xyz")!
		#expect(!HostTransport.filteredCookies(cookies, for: boundaryURL, now: now).map(\.name).contains("path"))
		let exactURL = URL(string: "wss://pi.example.com/x")!
		#expect(HostTransport.filteredCookies(cookies, for: exactURL, now: now).map(\.name).contains("path"))
	}

	@Test func requestHasCookiesAndNoOriginHeader() {
		let url = URL(string: "wss://pi.example.com/x/stream")!
		let request = HostTransport.request(for: url, cookies: [cookie(name: "view", domain: ".example.com")])
		#expect(request.value(forHTTPHeaderField: "Cookie")?.contains("view=v") == true)
		#expect(request.value(forHTTPHeaderField: "Origin") == nil)
	}
}
