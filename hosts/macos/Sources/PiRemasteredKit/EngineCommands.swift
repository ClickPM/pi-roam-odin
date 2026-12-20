// Menu commands and shortcut routing policy between AppKit menus and the Odin surface.

import AppKit
import SwiftUI

enum OdinShortcutPolicy {
	static let keyCodeTab: UInt16 = 48
	static let keyCodeEscape: UInt16 = 53
	static let keyCodeF5: UInt16 = 96
	static let keyCodeG: UInt16 = 5
	static let keyCodeH: UInt16 = 4
	static let keyCodeL: UInt16 = 37
	static let keyCodeM: UInt16 = 46
	static let keyCodeQ: UInt16 = 12
	static let keyCodeR: UInt16 = 15
	static let keyCodeLeftBracket: UInt16 = 33
	static let keyCodeRightBracket: UInt16 = 30

	/// Host/app-level menu shortcuts that must pass through to AppKit's menu bar
	/// instead of being intercepted by `OdinSurfaceNSView.performKeyEquivalent(with:)`.
	static func isHostReserved(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
		let mods = modifiers.intersection([.command, .option, .control, .shift])
		if keyCode == keyCodeF5 && mods.isEmpty { return true }
		if keyCode == keyCodeG && mods == [.command, .option] { return true }
		if keyCode == keyCodeQ && mods == [.command] { return true }
		if keyCode == keyCodeH && (mods == [.command] || mods == [.command, .option] || mods == [.command, .shift]) {
			return true
		}
		if keyCode == keyCodeM && mods == [.command] { return true }
		if keyCode == keyCodeL && mods == [.command, .option] { return true }
		if (keyCode == keyCodeLeftBracket || keyCode == keyCodeRightBracket) && mods == [.command] {
			return true
		}
		if keyCode == keyCodeR && mods == [.command] { return true }
		return false
	}

	/// Key equivalents that `OdinSurfaceNSView.performKeyEquivalent(with:)` should offer to
	/// `pi_odin_view_key` before AppKit menus or default beeps run (e.g. ⌘K, ⌘N, ⌘B, ⌘W, ⌘A/C/V, Esc).
	static func shouldOfferKeyEquivalent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
		if isHostReserved(keyCode: keyCode, modifiers: modifiers) { return false }
		if keyCode == keyCodeEscape && modifiers.intersection([.command, .option, .control]).isEmpty {
			return true
		}
		return modifiers.contains(.command) || modifiers.contains(.control)
	}
}

private struct WindowLinkKey: FocusedValueKey {
	typealias Value = WindowLink
}

extension FocusedValues {
	public var windowLink: WindowLink? {
		get { self[WindowLinkKey.self] }
		set { self[WindowLinkKey.self] = newValue }
	}
}

public struct EngineCommands: Commands {
	@FocusedValue(\.windowLink) private var link

	public init() {}

	public var body: some Commands {
		CommandGroup(after: .toolbar) {
			Divider()
			Button(link?.remasteredRequested == true ? "Switch to Classic WebView" : "Switch to Odin Remastered") {
				link?.toggleEngine()
			}
			.keyboardShortcut("g", modifiers: [.command, .option])
			.disabled(link?.canToggle != true)

			Button("Toggle Remastered UI") {
				link?.toggleEngine()
			}
			.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: [])
			.disabled(link?.canToggle != true)
		}
	}
}
