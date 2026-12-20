// Menu commands for switching engines in either direction.

import SwiftUI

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
