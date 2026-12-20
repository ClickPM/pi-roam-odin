// Accessibility snapshot parsing and live CSS-to-screen geometry conversion.

import AppKit
import Foundation

struct OdinA11yNode: Equatable {
	enum Role: String {
		case group
		case button
		case textInput = "text_input"
		case list
		case listItem = "list_item"
		case `static`
	}

	var id: UInt64
	var parent: UInt64
	var role: Role
	var label: String?
	var rect: CGRect
}

enum OdinAccessibilityParser {
	static func parse(_ data: Data) -> [OdinA11yNode] {
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let nodes = object["nodes"] as? [[String: Any]]
		else { return [] }
		return nodes.compactMap(parseNode)
	}

	private static func parseNode(_ node: [String: Any]) -> OdinA11yNode? {
		guard let idNumber = number(node["id"]), let parentNumber = number(node["parent"]),
			let id = UInt64(exactly: idNumber), let parent = UInt64(exactly: parentNumber)
		else { return nil }
		let rect: CGRect
		if let arr = node["rect"] as? [Any], arr.count >= 4,
			let x = number(arr[0]), let y = number(arr[1]),
			let w = number(arr[2]), let h = number(arr[3])
		{
			rect = CGRect(x: x, y: y, width: w, height: h)
		} else if let x = number(node["x"]), let y = number(node["y"]),
			let w = number(node["w"]), let h = number(node["h"])
		{
			rect = CGRect(x: x, y: y, width: w, height: h)
		} else {
			return nil
		}
		let role: OdinA11yNode.Role
		if let string = node["role"] as? String {
			role = switch string {
			case "button", "menuItem": .button
			case "textInput", "text_input": .textInput
			case "list", "menu": .list
			case "listItem", "list_item": .listItem
			case "staticText", "static": .static
			default: OdinA11yNode.Role(rawValue: string) ?? .group
			}
		} else if let raw = number(node["role"]) {
			role = switch Int(raw) {
			case 2, 9: .button
			case 3: .textInput
			case 4, 8: .list
			case 5: .listItem
			case 6: .static
			default: .group
			}
		} else {
			role = .group
		}
		let label = (node["name"] as? String) ?? (node["label"] as? String)
		return OdinA11yNode(
			id: id,
			parent: parent,
			role: role,
			label: label,
			rect: rect)
	}

	private static func number(_ value: Any?) -> Double? {
		(value as? NSNumber)?.doubleValue ?? (value as? Double)
	}
}


// NSAccessibilityElement overrides are nonisolated; AppKit calls them on the main thread in this host.
private struct UncheckedSendable<Value>: @unchecked Sendable {
	let value: Value
}

final class OdinA11yElement: NSAccessibilityElement {
	let node: OdinA11yNode
	weak var surface: OdinSurfaceNSView?
	var action: ((UInt64, Int32) -> Void)?
	weak var parentElement: AnyObject?
	private let roleValue: NSAccessibility.Role
	private let labelValue: String?

	init(node: OdinA11yNode, surface: OdinSurfaceNSView, parent: Any) {
		self.node = node
		self.surface = surface
		parentElement = parent as AnyObject
		roleValue = switch node.role {
		case .button: .button
		case .textInput: .textField
		case .list: .list
		case .listItem: .row
		case .static: .staticText
		case .group: .group
		}
		labelValue = node.label
		super.init()
	}

	override func accessibilityParent() -> Any? { parentElement }
	override func accessibilityRole() -> NSAccessibility.Role? { roleValue }
	override func accessibilityLabel() -> String? { labelValue }

	override func accessibilityFrame() -> NSRect {
		let surface = UncheckedSendable(value: surface)
		let rect = node.rect
		return MainActor.assumeIsolated {
			guard let surface = surface.value else { return .zero }
			return surface.screenRect(forCSSRect: rect)
		}
	}

	override func accessibilityPerformPress() -> Bool {
		guard node.role == .button else { return false }
		let action = UncheckedSendable(value: action)
		let id = node.id
		MainActor.assumeIsolated { action.value?(id, 1) }
		return true
	}

	override func isAccessibilityElement() -> Bool { true }
}

extension OdinA11yElement: @unchecked Sendable {}
