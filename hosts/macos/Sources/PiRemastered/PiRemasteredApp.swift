import AppKit
import PiKit
import SwiftUI

/// Entry point of Pi Roam Remastered for macOS.
/// Reuses 100% of upstream `PiKit` (`PiAppDelegate`, `PiWindow`, `LocalPis`, `PiDirectory`,
/// menu bar item, window restoration, and commands) while overlaying the embedded Odin Metal surface
/// for instant Diablo II: Resurrected style Classic <-> Remastered toggling.
@main
struct PiRemasteredApp: App {
	@NSApplicationDelegateAdaptor(PiAppDelegate.self) private var delegate
	@Environment(\.openWindow) private var openWindow

	init() {
		NSWindow.allowsAutomaticWindowTabbing = false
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

struct RemasteredWindowScene: View {
	@Binding var value: PiWindow.Value
	@SceneStorage("pi.remastered.active") private var remasteredPreferred = false
	@State private var link = WindowLink()

	var body: some View {
		ZStack {
			PiWindow(value: $value)
			OdinSurface(link: link)
				.ignoresSafeArea()
				.opacity(link.odinShown ? 1 : 0)
				.allowsHitTesting(link.odinShown)
				.accessibilityHidden(!link.odinShown)
		}
		.background(WindowTap(link: link))
		.focusedSceneValue(\.windowLink, link)
		.onChange(of: remasteredPreferred, initial: true) { _, next in
			link.setPreferredMode(remastered: next)
		}
		.onChange(of: link.remasteredRequested) { _, next in
			remasteredPreferred = next
		}
		.onChange(of: value.pi) { _, _ in
			// `PiWindow` keys `PiPage` with `.id(value.pi)`, recreating `WKWebView` on Pi switch.
			link.relocateClassicWebView()
		}
	}
}
