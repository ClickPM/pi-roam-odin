// Real libpi_odin.a end-to-end integration tests (compiled when linking static Odin engine).

#if !PI_ODIN_SHIM

import AppKit
import CoreGraphics
import CPiOdin
import Foundation
import QuartzCore
import Testing

@testable import PiRemasteredKit

extension OnScreen {
	@Suite @MainActor struct RealOdinIntegrationTests {
		private final class HostRecorder {
			var requestFrames = 0
			var titlebarControls: [[CGRect]] = []
			var pageMessages: [String] = []
			var a11yChanges = 0
		}

		private func makeHost(_ recorder: HostRecorder) -> pi_odin_host {
			var host = pi_odin_host()
			host.struct_size = pi_odin_sizeof_host()
			host.user_data = Unmanaged.passUnretained(recorder).toOpaque()
			host.request_frame = { userData, _ in
				MainActor.assumeIsolated {
					Unmanaged<HostRecorder>.fromOpaque(userData!).takeUnretainedValue().requestFrames += 1
				}
			}
			host.titlebar_controls = { userData, _, rects, count in
				MainActor.assumeIsolated {
					var values: [CGRect] = []
					if let rects {
						for index in 0..<count {
							let r = rects[index]
							values.append(CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.w), height: CGFloat(r.h)))
						}
					}
					Unmanaged<HostRecorder>.fromOpaque(userData!).takeUnretainedValue().titlebarControls.append(values)
				}
			}
			host.page_send = { userData, _, json in
				MainActor.assumeIsolated {
					let text = json.ptr.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: json.len), as: UTF8.self) } ?? ""
					Unmanaged<HostRecorder>.fromOpaque(userData!).takeUnretainedValue().pageMessages.append(text)
				}
			}
			host.a11y_changed = { userData, _ in
				MainActor.assumeIsolated {
					Unmanaged<HostRecorder>.fromOpaque(userData!).takeUnretainedValue().a11yChanges += 1
				}
			}
			return host
		}

		private func sendPageMessage(_ view: OpaquePointer, _ json: String) {
			let bytes = Array(json.utf8)
			bytes.withUnsafeBufferPointer { buffer in
				let str = pi_odin_str(
					ptr: buffer.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) },
					len: buffer.count)
				pi_odin_view_page_message(view, str)
			}
		}

		private func collectElements(from roots: [Any]) -> [UInt64: OdinA11yElement] {
			var out: [UInt64: OdinA11yElement] = [:]
			func walk(_ items: [Any]) {
				for item in items {
					guard let element = item as? OdinA11yElement else { continue }
					out[element.node.id] = element
					if let children = element.accessibilityChildren() { walk(children) }
				}
			}
			walk(roots)
			return out
		}

		@Test func runtimeModeIsStatic() {
			#expect(OdinRuntimeInfo.modeDescription == "static")
			#expect(OdinEngine.shared.isAvailable)
		}

		@Test func metalLayerStaysNonOpaqueAcrossCreateAndResize() throws {
			let container = OdinContainerView(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))
			let surface = OdinSurfaceNSView(link: nil)
			container.installSurface(surface)
			container.isHidden = false
			let window = NSWindow(
				contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
				styleMask: [.titled, .closable, .resizable],
				backing: .buffered,
				defer: false)
			window.contentView = container
			defer { window.orderOut(nil) }

			_ = try #require(surface.odinView)
			#expect(surface.metalLayer.isOpaque == false, "vibrancy surface must stay non-opaque right after creation (M-01)")
			surface.setFrameSize(NSSize(width: 1280, height: 800))
			#expect(surface.metalLayer.isOpaque == false, "vibrancy surface must stay non-opaque after resize (M-01)")
			surface.updateBackdrop("none")
			#expect(surface.metalLayer.isOpaque == true, "opaque backdrop must set metalLayer.isOpaque = true")
			surface.updateBackdrop("vibrancy")
			#expect(surface.metalLayer.isOpaque == false, "restoring vibrancy must restore non-opaque Metal compositing")
		}

		@Test func liveA11ySnapshotCanonicalJSONAndNSAccessibilityMapping() throws {
			let surface = OdinSurfaceNSView(link: nil)
			let window = surfaceInWindow(surface, width: 1280, height: 800)
			defer { window.orderOut(nil) }

			let odinView = try #require(surface.odinView)
			odinView.pageMessage(ControlPlane.encodeHostFrame(dark: true, backdrop: "vibrancy"))
			odinView.pageMessage("{\"type\":\"areas\",\"insets\":[52,0,0,0],\"titlebar\":[0,0,1280,52],\"dpr\":2}")
			odinView.setActive(true)
			_ = odinView.frame(now: 1.0)

			let snapshot = odinView.a11ySnapshot()
			#expect(!snapshot.isEmpty)

			let rawObject = try #require(try JSONSerialization.jsonObject(with: snapshot) as? [String: Any])
			#expect((rawObject["version"] as? NSNumber)?.intValue == 1)
			let rawNodes = try #require(rawObject["nodes"] as? [[String: Any]])
			#expect(!rawNodes.isEmpty)
			for node in rawNodes {
				#expect(node["name"] is String)
				let rect = try #require(node["rect"] as? [Any])
				#expect(rect.count == 4)
				#expect(node["enabled"] is Bool)
				#expect(node["focused"] is Bool)
				#expect(node["selected"] is Bool)
				#expect(node["expanded"] is Bool)
			}

			let parsed = OdinAccessibilityParser.parse(snapshot)
			#expect(parsed.count == rawNodes.count)
			#expect(parsed.contains { $0.id == 1 && $0.role == .window })
			#expect(parsed.contains { $0.id == 11 && $0.role == .button })

			let roots = surface.accessibilityChildren() ?? []
			#expect(!roots.isEmpty)
			let byID = collectElements(from: roots)
			#expect(byID[1]?.accessibilityRole() == .window)
			#expect(byID[11]?.accessibilityRole() == .button)
			#expect(byID[11]?.isAccessibilityEnabled() == true)
			#expect((byID[11]?.accessibilityFrame().width ?? 0) > 0)
		}

		@Test func hostAreasThemeMessagesAndHitTestAgainstLiveEngine() throws {
			let recorder = HostRecorder()
			var host = makeHost(recorder)
			let engine = try #require(pi_odin_engine_create(&host))
			defer { pi_odin_engine_destroy(engine) }

			let layer = CAMetalLayer()
			var desc = pi_odin_surface_desc()
			desc.struct_size = pi_odin_sizeof_surface_desc()
			desc.kind = PI_ODIN_SURFACE_METAL_LAYER
			desc.native_handle = Unmanaged.passUnretained(layer).toOpaque()
			desc.width = 1280
			desc.height = 800
			desc.scale = 2
			let view = try #require(pi_odin_view_create(engine, &desc))
			defer { pi_odin_view_destroy(view) }

			pi_odin_view_set_active(view, true)
			let framesBefore = recorder.requestFrames
			sendPageMessage(view, ControlPlane.encodeHostFrame(dark: true, backdrop: "vibrancy"))
			sendPageMessage(view, "{\"type\":\"areas\",\"insets\":[52,0,0,0],\"titlebar\":[0,0,1280,52],\"dpr\":2}")
			sendPageMessage(view, "{\"type\":\"theme\",\"resolved\":\"light\"}")
			_ = pi_odin_view_frame(view, 1.0)
			sendPageMessage(view, "{\"type\":\"theme\",\"resolved\":\"dark\"}")
			#expect(recorder.requestFrames > framesBefore)
			_ = pi_odin_view_frame(view, 1.016)

			let controls = try #require(recorder.titlebarControls.last)
			#expect(!controls.isEmpty, "live Odin engine must report interactive titlebar control rects")
			let firstControl = try #require(controls.first)
			#expect(firstControl.minY >= 0 && firstControl.maxY <= 52.5)

			// Outside bounds -> PI_ODIN_HIT_NONE.
			#expect(pi_odin_view_hit_test(view, -1, 10).rawValue == PI_ODIN_HIT_NONE.rawValue)
			#expect(pi_odin_view_hit_test(view, 1281, 10).rawValue == PI_ODIN_HIT_NONE.rawValue)
			#expect(pi_odin_view_hit_test(view, 100, -1).rawValue == PI_ODIN_HIT_NONE.rawValue)
			#expect(pi_odin_view_hit_test(view, 100, 801).rawValue == PI_ODIN_HIT_NONE.rawValue)

			// Center of a reported titlebar control -> PI_ODIN_HIT_CONTROL.
			#expect(pi_odin_view_hit_test(view, Float(firstControl.midX), Float(firstControl.midY)).rawValue == PI_ODIN_HIT_CONTROL.rawValue)

			// Empty titlebar drag band away from controls -> PI_ODIN_HIT_DRAG.
			var foundDrag = false
			for sampleX in stride(from: 260.0, through: 820.0, by: 20.0) {
				let candidate = CGPoint(x: sampleX, y: 20.0)
				if controls.contains(where: { $0.contains(candidate) }) { continue }
				if pi_odin_view_hit_test(view, Float(candidate.x), Float(candidate.y)).rawValue == PI_ODIN_HIT_DRAG.rawValue {
					foundDrag = true
					break
				}
			}
			#expect(foundDrag, "titlebar drag band must report PI_ODIN_HIT_DRAG away from controls")
		}

		@Test func commandKActivatesLiveCommandPaletteAndEscapeDismisses() throws {
			let surface = OdinSurfaceNSView(link: nil)
			let window = surfaceInWindow(surface, width: 1280, height: 800)
			defer { window.orderOut(nil) }

			let odinView = try #require(surface.odinView)
			odinView.pageMessage(ControlPlane.encodeHostFrame(dark: true, backdrop: "vibrancy"))
			odinView.pageMessage("{\"type\":\"areas\",\"insets\":[52,0,0,0],\"titlebar\":[0,0,1280,52],\"dpr\":2}")
			surface.setEngineActive(true)
			#expect(window.makeFirstResponder(surface))
			_ = odinView.frame(now: 1.0)

			let beforeNodes = OdinAccessibilityParser.parse(odinView.a11ySnapshot())
			#expect(!beforeNodes.contains { $0.id == 50 }, "Command Palette dialog must be closed initially")

			// Press ⌘K (macOS virtual keyCode 40 + .command) via performKeyEquivalent.
			let cmdK = try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1.1,
				windowNumber: window.windowNumber, context: nil, characters: "k",
				charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40))
			#expect(surface.performKeyEquivalent(with: cmdK), "live Odin must consume ⌘K without beep")
			_ = odinView.frame(now: 1.1)

			let openNodes = OdinAccessibilityParser.parse(odinView.a11ySnapshot())
			#expect(openNodes.contains { $0.id == 50 && $0.role == .dialog }, "⌘K must open Command Palette dialog node (id=50)")
			#expect(openNodes.contains { $0.id == 51 && $0.role == .textInput }, "⌘K must expose Command Palette input node (id=51)")

			surface.a11yChanged(for: odinView)
			let byID = collectElements(from: surface.accessibilityChildren() ?? [])
			#expect(byID[50]?.accessibilityRole() == .sheet)
			#expect(byID[50]?.accessibilitySubrole() == .dialog)
			#expect(byID[51]?.accessibilityRole() == .textField)

			// Press Esc (macOS virtual keyCode 53) to dismiss Command Palette.
			let esc = try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1.2,
				windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
				charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
			#expect(surface.performKeyEquivalent(with: esc), "live Odin must consume Esc to close Command Palette")
			_ = odinView.frame(now: 1.2)

			let afterNodes = OdinAccessibilityParser.parse(odinView.a11ySnapshot())
			#expect(!afterNodes.contains { $0.id == 50 }, "Esc must dismiss Command Palette dialog")
		}

		@Test func zeroPercentGPUWhenInactiveOccludedZeroSizedOrStaticIdle() throws {
			let surface = OdinSurfaceNSView(link: nil)
			let window = surfaceInWindow(surface, width: 800, height: 600)
			defer { window.orderOut(nil) }

			let odinView = try #require(surface.odinView)

			// 1. Inactive view never renders.
			surface.setEngineActive(false)
			#expect(odinView.frame(now: 1.0) == false)

			// 2. Occluded (ordered-out) window never triggers FrameLoop render even when active.
			#expect(!window.occlusionState.contains(.visible))
			surface.setEngineActive(true)
			surface.renderInitialFrame()
			surface.frameLoop?.requestFrame()
			surface.frameLoop?.tick(now: 2.0)
			#expect(surface.frameLoop?.stats.count == 0)

			// 3. Zero-sized view never renders even when active.
			odinView.resize(width: 0, height: 0, scale: 2)
			#expect(odinView.frame(now: 3.0) == false)

			// 4. Restored size settles to 0% GPU static idle (frame returns false once animations finish).
			odinView.resize(width: 800, height: 600, scale: 2)
			_ = odinView.frame(now: 10.0)
			_ = odinView.frame(now: 20.0)
			#expect(odinView.frame(now: 21.0) == false)
		}
	}
}

#endif
