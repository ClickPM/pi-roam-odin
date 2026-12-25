// ABI v1 contract tests against the linked engine implementation (shim or static lib).

import CoreGraphics
import Foundation
import QuartzCore
import Testing
import CPiOdin

@Suite @MainActor struct ABIContractTests {
	private final class Recorder {
		var frames = 0
		var pageMessages: [String] = []
		var transport: [Data] = []
		var controls: [[CGRect]] = []
		var a11yChanges = 0
	}

	private func string(_ value: pi_odin_str) -> String {
		guard let ptr = value.ptr else { return "" }
		return String(decoding: UnsafeRawBufferPointer(start: ptr, count: value.len), as: UTF8.self)
	}

	private func makeHost(_ recorder: Recorder) -> pi_odin_host {
		var host = pi_odin_host()
		host.struct_size = pi_odin_sizeof_host()
		host.user_data = Unmanaged.passUnretained(recorder).toOpaque()
		host.request_frame = { userData, _ in
			MainActor.assumeIsolated {
				Unmanaged<Recorder>.fromOpaque(userData!).takeUnretainedValue().frames += 1
			}
		}
		host.transport_send = { userData, _, bytes, len, _ in
			MainActor.assumeIsolated {
				let data = bytes.map { Data(bytes: $0, count: len) } ?? Data()
				Unmanaged<Recorder>.fromOpaque(userData!).takeUnretainedValue().transport.append(data)
			}
		}
		host.page_send = { userData, _, json in
			MainActor.assumeIsolated {
				let text = json.ptr.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: json.len), as: UTF8.self) } ?? ""
				Unmanaged<Recorder>.fromOpaque(userData!).takeUnretainedValue().pageMessages.append(text)
			}
		}
		host.titlebar_controls = { userData, _, rects, count in
			MainActor.assumeIsolated {
				var values: [CGRect] = []
				if let rects {
					for index in 0..<count {
						let rect = rects[index]
						values.append(CGRect(x: CGFloat(rect.x), y: CGFloat(rect.y), width: CGFloat(rect.w), height: CGFloat(rect.h)))
					}
				}
				Unmanaged<Recorder>.fromOpaque(userData!).takeUnretainedValue().controls.append(values)
			}
		}
		host.a11y_changed = { userData, _ in
			MainActor.assumeIsolated {
				Unmanaged<Recorder>.fromOpaque(userData!).takeUnretainedValue().a11yChanges += 1
			}
		}
		return host
	}

	private func makeView(_ engine: OpaquePointer, width: Float = 800, height: Float = 600) -> (OpaquePointer, CAMetalLayer)? {
		let layer = CAMetalLayer()
		var desc = pi_odin_surface_desc()
		desc.struct_size = pi_odin_sizeof_surface_desc()
		desc.kind = PI_ODIN_SURFACE_METAL_LAYER
		desc.native_handle = Unmanaged.passUnretained(layer).toOpaque()
		desc.width = width
		desc.height = height
		desc.scale = 2
		guard let view = pi_odin_view_create(engine, &desc) else { return nil }
		return (view, layer)
	}

	private func withEngine<T>(_ body: (OpaquePointer, Recorder) throws -> T) throws -> T {
		let recorder = Recorder()
		var host = makeHost(recorder)
		let engine = try #require(pi_odin_engine_create(&host))
		defer { pi_odin_engine_destroy(engine) }
		return try body(engine, recorder)
	}

	@Test func versionAndStructSizesMatchABI() {
		#expect(pi_odin_abi_version() == PI_ODIN_ABI_VERSION)
		#expect(pi_odin_sizeof_host() == UInt32(MemoryLayout<pi_odin_host>.stride))
		#expect(pi_odin_sizeof_host() == 112)
		#expect(MemoryLayout<pi_odin_host>.offset(of: \.log) == 96)
		#expect(MemoryLayout<pi_odin_host>.offset(of: \.ime_cancel) == 104)
		#expect(pi_odin_sizeof_surface_desc() == UInt32(MemoryLayout<pi_odin_surface_desc>.stride))
		#expect(pi_odin_sizeof_pointer() == UInt32(MemoryLayout<pi_odin_pointer>.stride))
		#expect(pi_odin_sizeof_key() == UInt32(MemoryLayout<pi_odin_key>.stride))
	}

	@Test func createGuardsRejectNullAndShortStructsAndAcceptLegacyHost() {
		#expect(pi_odin_engine_create(nil) == nil)
		let recorder = Recorder()
		var host = makeHost(recorder)
		host.struct_size = 1
		#expect(pi_odin_engine_create(&host) == nil)
		// Forward-compatibility: original v1 host without trailing `ime_cancel` (104 bytes) must succeed.
		host.struct_size = UInt32(MemoryLayout<pi_odin_host>.offset(of: \.ime_cancel)!)
		let legacyEngine = pi_odin_engine_create(&host)
		#expect(legacyEngine != nil)
		if let legacyEngine {
			pi_odin_engine_destroy(legacyEngine)
		}
		host.struct_size = pi_odin_sizeof_host()
		let engine = pi_odin_engine_create(&host)
		#expect(engine != nil)
		if let engine {
			#expect(pi_odin_view_create(engine, nil) == nil)
			var desc = pi_odin_surface_desc()
			desc.struct_size = 1
			#expect(pi_odin_view_create(engine, &desc) == nil)
			pi_odin_engine_destroy(engine)
		}
	}

	@Test func activeSetRequestsFrameAndInactiveOrZeroFramesDoNotRender() throws {
		try withEngine { engine, recorder in
			let created = try #require(makeView(engine))
			let view = created.0
			defer { pi_odin_view_destroy(view) }
			let before = recorder.frames
			pi_odin_view_set_active(view, true)
			#expect(recorder.frames > before)
			pi_odin_view_set_active(view, false)
			#expect(pi_odin_view_frame(view, 0) == false)
			pi_odin_view_resize(view, 0, 600, 2)
			pi_odin_view_set_active(view, true)
			#expect(pi_odin_view_frame(view, 0) == false)
		}
	}

	@Test func hitTestOutsideIsNone() throws {
		try withEngine { engine, _ in
			let (view, _) = try #require(makeView(engine))
			defer { pi_odin_view_destroy(view) }
			#expect(pi_odin_view_hit_test(view, -1, 10).rawValue == PI_ODIN_HIT_NONE.rawValue)
			#expect(pi_odin_view_hit_test(view, 801, 10).rawValue == PI_ODIN_HIT_NONE.rawValue)
		}
	}

	@Test func a11ySnapshotUsesRequiredSizeProtocol() throws {
		try withEngine { engine, _ in
			let (view, _) = try #require(makeView(engine))
			defer { pi_odin_view_destroy(view) }
			let needed = pi_odin_view_a11y_snapshot(view, nil, 0)
			guard needed > 0 else { return }
			var bytes = [UInt8](repeating: 0, count: needed)
			let copied = bytes.withUnsafeMutableBufferPointer { pi_odin_view_a11y_snapshot(view, $0.baseAddress, $0.count) }
			#expect(copied == needed)
			let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(needed)))
			#expect(object is [String: Any])
		}
	}

	#if PI_ODIN_SHIM
	@Test func shimResizeReportsTitlebarControlAndPointerPressToggles() throws {
		try withEngine { engine, recorder in
			let (view, _) = try #require(makeView(engine))
			defer { pi_odin_view_destroy(view) }
			#expect(recorder.controls.isEmpty, "view_create must not emit callbacks before registration")
			pi_odin_view_resize(view, 800, 600, 2)
			#expect(recorder.controls.last?.count == 1)
			let rect = try #require(recorder.controls.last?.first)
			var event = pi_odin_pointer()
			event.struct_size = pi_odin_sizeof_pointer()
			event.button = 1
			event.x = Float(rect.midX)
			event.y = Float(rect.midY)
			event.phase = 1
			_ = pi_odin_view_pointer(view, &event)
			event.phase = 2
			_ = pi_odin_view_pointer(view, &event)
			#expect(recorder.pageMessages.contains("{\"type\":\"toggle\"}"))
		}
	}

	@Test func shimA11yPressTogglesAndTransportBehavior() throws {
		try withEngine { engine, recorder in
			let (view, _) = try #require(makeView(engine))
			defer { pi_odin_view_destroy(view) }
			pi_odin_view_a11y_action(view, 2, 1)
			#expect(recorder.pageMessages.contains("{\"type\":\"toggle\"}"))
			pi_odin_view_transport_open(view)
			#expect(recorder.transport.contains(Data("{\"kind\":\"sub\",\"subId\":\"s1\",\"topic\":\"sessions.list\",\"params\":{}}".utf8)))
			let hello = Data("{\"kind\":\"hello\",\"v\":2}".utf8)
			hello.withUnsafeBytes { bytes in
				pi_odin_view_transport_recv(view, bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), bytes.count, true)
			}
			#expect(recorder.pageMessages.contains("{\"type\":\"fallback\",\"reason\":\"protocol version mismatch\"}"))
		}
	}

	@Test func shimInactiveAndZeroSizedFramesAcquireNoDrawables() throws {
		try withEngine { engine, _ in
			let (view, _) = try #require(makeView(engine))
			defer { pi_odin_view_destroy(view) }
			#expect(pi_odin_shim_view_drawables(view) == 0)
			pi_odin_view_frame(view, 0)
			#expect(pi_odin_shim_view_drawables(view) == 0)
			pi_odin_view_resize(view, 0, 0, 2)
			pi_odin_view_set_active(view, true)
			pi_odin_view_frame(view, 0)
			#expect(pi_odin_shim_view_drawables(view) == 0)
		}
	}
	#endif
}
