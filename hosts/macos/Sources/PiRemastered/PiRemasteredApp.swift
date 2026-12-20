// Pi Roam Remastered executable entry point.

import AppKit
import OSLog
import PiKit
import PiRemasteredKit
import SwiftUI

@main
struct PiRemasteredApp: App {
	@NSApplicationDelegateAdaptor(PiAppDelegate.self) private var delegate
	@Environment(\.openWindow) private var openWindow
	private let logger = Logger(subsystem: "com.clickpm.pi-roam-odin", category: "app")

	init() {
		NSWindow.allowsAutomaticWindowTabbing = false
		logger.info("starting in Odin \(OdinRuntimeInfo.modeDescription, privacy: .public) ABI mode")
	}

	var body: some Scene {
		WindowGroup("Pi Roam Remastered", id: "pi", for: PiWindow.Value.self) { $value in
			RemasteredWindowScene(value: $value)
				.environment(delegate.localPis)
				.environment(delegate.appMove)
				.environment(delegate.directory)
				.environment(delegate.windows)
				.environment(delegate.downloads)
				.environment(\.refreshPis, RefreshPisAction(directory: delegate.directory))
		} defaultValue: {
			PiWindow.Value(pi: .defaultPi)
		}
		.defaultSize(width: 1100, height: 720)
		.windowToolbarStyle(.unified)
		.onChange(of: true, initial: true) { delegate.windowOpener.openWindow = openWindow }
		.commands {
			AppCommands(background: delegate.background)
			PiCommands(windows: delegate.windows)
			UpdateCommands(updater: delegate.updater)
			ReloadCommands()
			DownloadsCommands(downloads: delegate.downloads)
			HistoryCommands()
			EngineCommands()
		}
	}
}
