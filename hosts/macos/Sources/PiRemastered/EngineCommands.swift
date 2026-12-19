import SwiftUI

private struct WindowLinkKey: FocusedValueKey {
	typealias Value = WindowLink
}

extension FocusedValues {
	var windowLink: WindowLink? {
		get { self[WindowLinkKey.self] }
		set { self[WindowLinkKey.self] = newValue }
	}
}

/// Menu bar command for toggling between Classic WebView and Odin Remastered UI (`⌥⌘G`).
/// Note: `⌘⇧G` is reserved by macOS HIG for "Find Previous".
struct EngineCommands: Commands {
	@FocusedValue(\.windowLink) private var link

	var body: some Commands {
		CommandGroup(after: .toolbar) {
			Divider()
			Button(link?.remasteredRequested == true ? "Switch to Classic WebView" : "Switch to Odin Remastered") {
				link?.toggleEngine()
			}
			.keyboardShortcut("g", modifiers: [.command, .option])
			.disabled(link == nil || link?.probeLive == false)
		}
	}
}
