// C ABI bridge, process-wide engine, callback routing, and per-view API wrapper.

import AppKit
import CPiOdin
import Foundation
import OSLog

enum OdinABIError: Error {
	case versionMismatch(found: UInt32)
	case engineCreateFailed
}

enum OdinABI {
	static func validate() throws {
		let found = pi_odin_abi_version()
		guard found == PI_ODIN_ABI_VERSION else { throw OdinABIError.versionMismatch(found: found) }
	}
}

@MainActor
protocol OdinViewDelegate: AnyObject {
	func requestFrame(for view: any OdinViewAPI)
	func transportSend(_ data: Data, isText: Bool, for view: any OdinViewAPI)
	func pageSend(_ json: String, for view: any OdinViewAPI)
	func titlebarControls(_ rects: [CGRect], for view: any OdinViewAPI)
	func setCursor(_ cursor: OdinCursor, for view: any OdinViewAPI)
	func imeCaret(_ rect: CGRect, for view: any OdinViewAPI)
	func imeCancel(for view: any OdinViewAPI)
	func a11yChanged(for view: any OdinViewAPI)
}

@MainActor
protocol OdinViewAPI: AnyObject {
	func resize(width: Float, height: Float, scale: Float)
	func setActive(_ active: Bool)
	func setLiveResize(_ active: Bool)
	func frame(now: Double) -> Bool
	func pageMessage(_ json: String)
	func transportOpen()
	func transportRecv(_ data: Data, isText: Bool)
	func transportClosed(_ code: Int32)
	@discardableResult func pointer(_ event: OdinPointerEvent) -> Bool
	@discardableResult func key(_ event: OdinKeyEvent) -> Bool
	func text(_ utf8: String)
	func imeCompose(marked: String, selStart: Int32, selLen: Int32)
	func imeCommit(_ committed: String)
	func focus(_ focused: Bool)
	func hitTest(x: Float, y: Float) -> OdinHit
	func a11ySnapshot() -> Data
	func a11yAction(node: UInt64, action: Int32)
}

enum OdinHit: Int32 {
	case none = 0
	case drag = 1
	case control = 2
	case text = 3
}

enum OdinCursor: Int32 {
	case `default` = 0
	case pointer = 1
	case iBeam = 2
	case resizeEW = 3
	case resizeNS = 4
}

struct OdinPointerEvent {
	var phase: Int32 = 0
	var button: Int32 = 0
	var pointerType: Int32 = 0
	var x: Float = 0
	var y: Float = 0
	var dx: Float = 0
	var dy: Float = 0
	var pressure: Float = 0
	var modifiers: UInt32 = 0
	var clickCount: UInt32 = 0
	var timestampSec: Double = 0
}

struct OdinKeyEvent {
	var phase: Int32
	var keyCode: UInt32
	var scanCode: UInt32
	var modifiers: UInt32
	var isRepeat: Bool
}

private final class OdinDelegateBox {
	weak var delegate: (any OdinViewDelegate)?
	weak var api: (any OdinViewAPI)?

	init(delegate: (any OdinViewDelegate)?, api: (any OdinViewAPI)?) {
		self.delegate = delegate
		self.api = api
	}
}

@MainActor
final class OdinEngine {
	static let shared = OdinEngine()

	private(set) var handle: OpaquePointer?
	private(set) var startupError: Error?
	fileprivate var registry: [UInt: OdinDelegateBox] = [:]
	fileprivate var viewKeys: [ObjectIdentifier: UInt] = [:]
	private let logger = Logger(subsystem: "com.clickpm.pi-roam-odin", category: "odin")

	private init() {
		do {
			try OdinABI.validate()
			var host = pi_odin_host()
			host.struct_size = pi_odin_sizeof_host()
			host.user_data = nil
			host.request_frame = { _, view in
				MainActor.assumeIsolated { OdinEngine.route(view) { delegate, api in delegate.requestFrame(for: api) } }
			}
			host.transport_send = { _, view, bytes, len, isText in
				MainActor.assumeIsolated {
					let data = bytes.map { Data(bytes: $0, count: len) } ?? Data()
					OdinEngine.route(view) { delegate, api in delegate.transportSend(data, isText: isText, for: api) }
				}
			}
			host.page_send = { _, view, json in
				MainActor.assumeIsolated {
					let text = OdinEngine.string(json)
					OdinEngine.route(view) { delegate, api in delegate.pageSend(text, for: api) }
				}
			}
			host.titlebar_controls = { _, view, rects, count in
				MainActor.assumeIsolated {
					var values: [CGRect] = []
					if let rects {
						for index in 0..<count {
							let r = rects[index]
							values.append(CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.w), height: CGFloat(r.h)))
						}
					}
					OdinEngine.route(view) { delegate, api in delegate.titlebarControls(values, for: api) }
				}
			}
			host.set_cursor = { _, view, raw in
				MainActor.assumeIsolated {
					OdinEngine.route(view) { delegate, api in
						delegate.setCursor(OdinCursor(rawValue: raw) ?? .default, for: api)
					}
				}
			}
			host.ime_caret = { _, view, caret in
				MainActor.assumeIsolated {
					OdinEngine.route(view) { delegate, api in
						delegate.imeCaret(
							CGRect(x: CGFloat(caret.x), y: CGFloat(caret.y), width: CGFloat(caret.w), height: CGFloat(caret.h)),
							for: api)
					}
				}
			}
			host.clipboard_set = { _, text in
				MainActor.assumeIsolated {
					NSPasteboard.general.clearContents()
					NSPasteboard.general.setString(OdinEngine.string(text), forType: .string)
				}
			}
			host.clipboard_get = { _, buf, cap in
				MainActor.assumeIsolated {
					let string = NSPasteboard.general.string(forType: .string) ?? ""
					let bytes = Array(string.utf8)
					if let buf, cap >= bytes.count, !bytes.isEmpty {
						_ = memcpy(buf, bytes, bytes.count)
					}
					return bytes.count
				}
			}
			host.open_external = { _, raw in
				MainActor.assumeIsolated {
					let text = OdinEngine.string(raw)
					guard let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) else { return }
					NSWorkspace.shared.open(url)
				}
			}
			host.a11y_changed = { _, view in
				MainActor.assumeIsolated { OdinEngine.route(view) { delegate, api in delegate.a11yChanged(for: api) } }
			}
			host.log = { _, level, message in
				let text = OdinEngine.string(message)
				let log = Logger(subsystem: "com.clickpm.pi-roam-odin", category: "odin")
				switch level {
				case 0: log.debug("\(text, privacy: .public)")
				case 2: log.warning("\(text, privacy: .public)")
				case 3: log.error("\(text, privacy: .public)")
				default: log.info("\(text, privacy: .public)")
				}
			}
			host.ime_cancel = { _, view in
				MainActor.assumeIsolated {
					OdinEngine.route(view) { delegate, api in delegate.imeCancel(for: api) }
				}
			}
			handle = pi_odin_engine_create(&host)
			if handle == nil { throw OdinABIError.engineCreateFailed }
		} catch {
			startupError = error
			logger.error("Odin Remastered unavailable: \(String(describing: error), privacy: .public)")
		}
	}

	var isAvailable: Bool { handle != nil }


	fileprivate static func string(_ value: pi_odin_str) -> String {
		guard let ptr = value.ptr, value.len > 0 else { return "" }
		let bytes = UnsafeRawBufferPointer(start: ptr, count: value.len)
		return String(decoding: bytes, as: UTF8.self)
	}

	fileprivate static func key(for view: OpaquePointer?) -> UInt? {
		view.map { UInt(bitPattern: $0) }
	}

	fileprivate static func route(
		_ view: OpaquePointer?,
		_ body: (any OdinViewDelegate, any OdinViewAPI) -> Void
	) {
		guard let key = key(for: view), let box = OdinEngine.shared.registry[key],
			let delegate = box.delegate, let api = box.api
		else { return }
		body(delegate, api)
	}

	func register(_ view: OdinView, delegate: any OdinViewDelegate) {
		let key = UInt(bitPattern: view.handle)
		registry[key] = OdinDelegateBox(delegate: delegate, api: view)
		viewKeys[ObjectIdentifier(view)] = key
	}

	func unregister(_ view: OdinView) {
		if let handle = viewKeys.removeValue(forKey: ObjectIdentifier(view)) {
			registry.removeValue(forKey: handle)
		}
	}
}

@MainActor
final class OdinView: OdinViewAPI {
	fileprivate let handle: OpaquePointer

	init?(metalLayer: CAMetalLayer, size: CGSize, scale: CGFloat) {
		guard let engine = OdinEngine.shared.handle else { return nil }
		var desc = pi_odin_surface_desc()
		desc.struct_size = pi_odin_sizeof_surface_desc()
		desc.kind = PI_ODIN_SURFACE_METAL_LAYER
		desc.native_handle = Unmanaged.passUnretained(metalLayer).toOpaque()
		desc.width = Float(size.width)
		desc.height = Float(size.height)
		desc.scale = Float(scale)
		guard let raw = pi_odin_view_create(engine, &desc) else { return nil }
		handle = raw
	}

	isolated deinit {
		OdinEngine.shared.unregister(self)
		pi_odin_view_destroy(handle)
	}

	private func withCString(_ string: String, _ body: (pi_odin_str) -> Void) {
		let bytes = Array(string.utf8)
		bytes.withUnsafeBufferPointer { buffer in
			body(pi_odin_str(ptr: buffer.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) }, len: buffer.count))
		}
	}

	func resize(width: Float, height: Float, scale: Float) { pi_odin_view_resize(handle, width, height, scale) }
	func setActive(_ active: Bool) { pi_odin_view_set_active(handle, active) }
	func setLiveResize(_ active: Bool) { pi_odin_view_set_live_resize(handle, active) }
	func frame(now: Double) -> Bool { pi_odin_view_frame(handle, now) }
	func pageMessage(_ json: String) { withCString(json) { pi_odin_view_page_message(handle, $0) } }
	func transportOpen() { pi_odin_view_transport_open(handle) }
	func transportRecv(_ data: Data, isText: Bool) {
		data.withUnsafeBytes { bytes in
			pi_odin_view_transport_recv(handle, bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), bytes.count, isText)
		}
	}
	func transportClosed(_ code: Int32) { pi_odin_view_transport_closed(handle, code) }

	@discardableResult func pointer(_ event: OdinPointerEvent) -> Bool {
		var raw = pi_odin_pointer()
		raw.struct_size = pi_odin_sizeof_pointer()
		raw.phase = event.phase
		raw.button = event.button
		raw.pointer_type = event.pointerType
		raw.x = event.x
		raw.y = event.y
		raw.dx = event.dx
		raw.dy = event.dy
		raw.pressure = event.pressure
		raw.modifiers = event.modifiers
		raw.click_count = event.clickCount
		raw.timestamp_sec = event.timestampSec
		return pi_odin_view_pointer(handle, &raw)
	}

	@discardableResult func key(_ event: OdinKeyEvent) -> Bool {
		var raw = pi_odin_key()
		raw.struct_size = pi_odin_sizeof_key()
		raw.phase = event.phase
		raw.key_code = event.keyCode
		raw.scan_code = event.scanCode
		raw.modifiers = event.modifiers
		raw.is_repeat = event.isRepeat
		return pi_odin_view_key(handle, &raw)
	}

	func text(_ utf8: String) { withCString(utf8) { pi_odin_view_text(handle, $0) } }
	func imeCompose(marked: String, selStart: Int32, selLen: Int32) {
		withCString(marked) { pi_odin_view_ime_compose(handle, $0, selStart, selLen) }
	}
	func imeCommit(_ committed: String) { withCString(committed) { pi_odin_view_ime_commit(handle, $0) } }
	func focus(_ focused: Bool) { pi_odin_view_focus(handle, focused) }
	func hitTest(x: Float, y: Float) -> OdinHit { OdinHit(rawValue: Int32(pi_odin_view_hit_test(handle, x, y).rawValue)) ?? .none }

	func a11ySnapshot() -> Data {
		let needed = pi_odin_view_a11y_snapshot(handle, nil, 0)
		guard needed > 0 else { return Data() }
		var data = Data(count: needed)
		let copied = data.withUnsafeMutableBytes { bytes in
			pi_odin_view_a11y_snapshot(handle, bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), bytes.count)
		}
		return copied == needed ? data : Data()
	}

	func a11yAction(node: UInt64, action: Int32) { pi_odin_view_a11y_action(handle, node, action) }
}
