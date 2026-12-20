// Accessibility snapshot parsing and live CSS-to-screen geometry conversion (§1.5 canonical roles & states).

import AppKit
import Foundation

struct OdinA11yNode: Equatable {
	enum Role: String, CaseIterable {
		case group
		case button
		case textInput
		case list
		case listItem
		case staticText
		case window
		case menu
		case menuItem
		case dialog
	}

	var id: UInt64
	var parent: UInt64
	var role: Role
	var label: String?
	var value: String? = nil
	var rect: CGRect
	var enabled: Bool = true
	var focused: Bool = false
	var selected: Bool = false
	var expanded: Bool = false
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
			case "group": .group
			case "button": .button
			case "textInput", "text_input": .textInput
			case "list": .list
			case "listItem", "list_item": .listItem
			case "staticText", "static": .staticText
			case "window": .window
			case "menu": .menu
			case "menuItem", "menu_item": .menuItem
			case "dialog": .dialog
			default: .group
			}
		} else if let raw = number(node["role"]) {
			role = switch Int(raw) {
			case 1: .group
			case 2: .button
			case 3: .textInput
			case 4: .list
			case 5: .listItem
			case 6: .staticText
			case 7: .window
			case 8: .menu
			case 9: .menuItem
			case 10: .dialog
			default: .group
			}
		} else {
			role = .group
		}
		let label = (node["name"] as? String) ?? (node["label"] as? String)
		let value = node["value"] as? String
		let enabled = boolValue(node["enabled"]) ?? true
		let focused = boolValue(node["focused"]) ?? false
		let selected = boolValue(node["selected"]) ?? false
		let expanded = boolValue(node["expanded"]) ?? false
		return OdinA11yNode(
			id: id,
			parent: parent,
			role: role,
			label: label,
			value: value,
			rect: rect,
			enabled: enabled,
			focused: focused,
			selected: selected,
			expanded: expanded)
	}

	private static func number(_ value: Any?) -> Double? {
		(value as? NSNumber)?.doubleValue ?? (value as? Double)
	}

	private static func boolValue(_ value: Any?) -> Bool? {
		if let bool = value as? Bool { return bool }
		if let num = value as? NSNumber { return num.boolValue }
		return nil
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
	private let subroleValue: NSAccessibility.Subrole?
	private let labelValue: String?
	private let textValue: String?
	private let identifierValue: String

	init(node: OdinA11yNode, surface: OdinSurfaceNSView, parent: Any) {
		self.node = node
		self.surface = surface
		parentElement = parent as AnyObject
		roleValue = switch node.role {
		case .group: .group
		case .button: .button
		case .textInput: .textField
		case .list: .list
		case .listItem: .row
		case .staticText: .staticText
		case .window: .window
		case .menu: .menu
		case .menuItem: .menuItem
		case .dialog: .sheet
		}
		subroleValue = node.role == .dialog ? .dialog : nil
		labelValue = node.label
		textValue = node.value
		identifierValue = "pi-odin-\(node.id)"
		super.init()
	}

	override func accessibilityParent() -> Any? { parentElement }
	override func accessibilityRole() -> NSAccessibility.Role? { roleValue }
	override func accessibilitySubrole() -> NSAccessibility.Subrole? { subroleValue }
	override func accessibilityLabel() -> String? { labelValue }
	override func accessibilityValue() -> Any? { textValue }
	override func accessibilityIdentifier() -> String { identifierValue }
	override func isAccessibilityEnabled() -> Bool { node.enabled }
	override func isAccessibilityFocused() -> Bool { node.focused }
	override func isAccessibilitySelected() -> Bool { node.selected }
	override func isAccessibilityExpanded() -> Bool { node.expanded }

	override func setAccessibilityFocused(_ focused: Bool) {
		guard focused, node.enabled else { return }
		let action = UncheckedSendable(value: action)
		let id = node.id
		MainActor.assumeIsolated { action.value?(id, 2) }
	}

	override func setAccessibilitySelected(_ selected: Bool) {
		guard selected, node.enabled else { return }
		let action = UncheckedSendable(value: action)
		let id = node.id
		MainActor.assumeIsolated { action.value?(id, 3) }
	}

	override func setAccessibilityExpanded(_ expanded: Bool) {
		guard node.enabled else { return }
		let action = UncheckedSendable(value: action)
		let id = node.id
		let code: Int32 = expanded ? 5 : 6
		MainActor.assumeIsolated { action.value?(id, code) }
	}

	override func accessibilityFrame() -> NSRect {
		let surface = UncheckedSendable(value: surface)
		let rect = node.rect
		return MainActor.assumeIsolated {
			guard let surface = surface.value else { return .zero }
			return surface.screenRect(forCSSRect: rect)
		}
	}

	override func accessibilityPerformPress() -> Bool {
		guard node.enabled, node.role == .button || node.role == .menuItem || node.role == .listItem else {
			return false
		}
		let action = UncheckedSendable(value: action)
		let id = node.id
		MainActor.assumeIsolated { action.value?(id, 1) }
		return true
	}

	override func isAccessibilityElement() -> Bool { true }
}

extension OdinA11yElement: @unchecked Sendable {}
