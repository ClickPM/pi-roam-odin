// SwiftUI scene composition pairing upstream PiWindow with the Odin overlay.

import PiKit
import SwiftUI

public struct RemasteredWindowScene: View {
	@Binding var value: PiWindow.Value
	@SceneStorage("pi.remastered.active") private var remasteredPreferred = false
	@State private var link = WindowLink()

	public init(value: Binding<PiWindow.Value>) {
		_value = value
	}

	public var body: some View {
		ZStack {
			PiWindow(value: $value)
			OdinSurface(link: link)
				.ignoresSafeArea()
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
			link.relocateClassicWebView()
		}
	}
}
