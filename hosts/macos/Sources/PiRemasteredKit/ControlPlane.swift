// Control-plane wire models and pure JSON encoders/decoders.

import CoreGraphics
import Foundation

enum ProbeMessage: Equatable {
	case live
	case route(entry: String)
	case areas(insets: [Double], titlebar: CGRect, dpr: Double)
	case theme(resolved: String)
	case ticket(url: String)
	case toggle
	case painted
}

enum OdinPageCommand: Equatable {
	case navigate(entry: String, replace: Bool)
	case toggle
	case fallback(reason: String)
	case backdrop(material: String)
	case theme(dark: Bool)
	case modal(open: Bool)
	case wakeup(delayMs: Double)
	case unknown(type: String)
	case malformed
}

enum ControlPlane {
	static func decodeProbe(body: Any) -> ProbeMessage? {
		guard let dictionary = body as? [String: Any], let type = dictionary["type"] as? String else { return nil }
		switch type {
		case "live": return .live
		case "route": return (dictionary["entry"] as? String).map { .route(entry: $0) }
		case "areas":
			guard let insets = dictionary["insets"] as? [Double] else { return nil }
			if let titlebar = dictionary["titlebar"] as? [Double], titlebar.count == 4 {
				return .areas(
					insets: insets,
					titlebar: CGRect(x: titlebar[0], y: titlebar[1], width: titlebar[2], height: titlebar[3]),
					dpr: (dictionary["dpr"] as? Double) ?? 1)
			}
			if let titlebar = dictionary["titlebar"] as? [NSNumber], titlebar.count == 4 {
				return .areas(
					insets: insets,
					titlebar: CGRect(x: titlebar[0].doubleValue, y: titlebar[1].doubleValue, width: titlebar[2].doubleValue, height: titlebar[3].doubleValue),
					dpr: (dictionary["dpr"] as? NSNumber)?.doubleValue ?? 1)
			}
			return nil
		case "theme": return (dictionary["resolved"] as? String).map { .theme(resolved: $0) }
		case "ticket": return (dictionary["url"] as? String).map { .ticket(url: $0) }
		case "toggle": return .toggle
		case "painted": return .painted
		default: return nil
		}
	}

	/// Probe payloads forwarded into Odin are normalized JSON, not trusted object graphs.
	static func reserializeJSON(_ body: Any) -> String? {
		guard JSONSerialization.isValidJSONObject(body),
			let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
		else { return nil }
		return String(data: data, encoding: .utf8)
	}

	static func encodeHostToPage(_ payload: [String: Any]) -> String? {
		guard JSONSerialization.isValidJSONObject(payload),
			let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
		else { return nil }
		return String(data: data, encoding: .utf8)
	}

	static func encodeHostFrame(dark: Bool, backdrop: String) -> String {
		encodeHostToPage(["type": "host", "platform": "macos", "dark": dark, "backdrop": backdrop]) ?? "{}"
	}

	static func decodeOdinCommand(_ json: String) -> OdinPageCommand {
		guard let data = json.data(using: .utf8),
			let object = try? JSONSerialization.jsonObject(with: data),
			let dictionary = object as? [String: Any],
			let type = dictionary["type"] as? String
		else { return .malformed }
		switch type {
		case "navigate":
			guard let entry = dictionary["entry"] as? String else { return .malformed }
			return .navigate(entry: entry, replace: dictionary["replace"] as? Bool ?? false)
		case "toggle": return .toggle
		case "fallback": return .fallback(reason: dictionary["reason"] as? String ?? "unspecified")
		case "backdrop":
			guard let material = dictionary["material"] as? String else { return .malformed }
			return .backdrop(material: material)
		case "theme":
			if let dark = dictionary["dark"] as? Bool {
				return .theme(dark: dark)
			}
			if let resolved = dictionary["resolved"] as? String {
				return .theme(dark: resolved.lowercased() != "light")
			}
			return .malformed
		case "modal":
			guard let open = dictionary["open"] as? Bool else { return .malformed }
			return .modal(open: open)
		case "wakeup":
			guard let delay = (dictionary["delayMs"] as? NSNumber)?.doubleValue ?? dictionary["delayMs"] as? Double else {
				return .malformed
			}
			return .wakeup(delayMs: delay)
		default: return .unknown(type: type)
		}
	}

	static func hostEventScript(jsonDetail: String) -> String {
		"window.dispatchEvent(new CustomEvent('pi-odin', { detail: \(jsonDetail) }));"
	}
}
