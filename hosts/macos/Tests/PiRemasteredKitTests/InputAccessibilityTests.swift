// Input mapping and accessibility parsing/geometry tests.

import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import PiRemasteredKit

extension OnScreen {
	@Suite @MainActor struct InputAccessibilityTests {
	@Test func modifiersAndButtonsMapToABI() throws {
		let location = CGPoint(x: 10, y: 10)
		let flags: NSEvent.ModifierFlags = [.shift, .control, .option, .command]
		let left = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
		#expect(OdinInputMapping.modifiers(flags) == 15)
		#expect(OdinInputMapping.button(for: left) == 1)
		let right = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
		#expect(OdinInputMapping.button(for: right) == 2)
		for (number, expected) in [(2, Int32(3)), (3, Int32(4)), (4, Int32(5))] {
			#expect(OdinInputMapping.button(type: .otherMouseDown, buttonNumber: number) == expected)
		}
	}

	@Test func wheelSignAndLineUnitsMap() throws {
		let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 2, wheel2: -3, wheel3: 0)
		let event = try #require(cg.flatMap(NSEvent.init(cgEvent:)))
		let mapped = OdinInputMapping.pointer(from: event, phase: 4, cssPoint: .zero)
		#expect(mapped.dy < 0, "macOS upward positive delta becomes web-style negative after sign inversion and line scaling")
		#expect(abs(mapped.dy) == 32)
		#expect(mapped.pointerType == 0)
	}

	@Test func accessibilityParsesStringAndNumericRolesAndUnknown() throws {
		let json = Data("""
		{"v":1,"nodes":[
		 {"id":1,"parent":0,"role":"group","label":"root","x":0,"y":0,"w":800,"h":600},
		 {"id":2,"parent":1,"role":2,"label":"button","x":1,"y":2,"w":3,"h":4},
		 {"id":3,"parent":1,"role":"text_input","x":5,"y":6,"w":7,"h":8},
		 {"id":4,"parent":1,"role":"mystery","x":9,"y":10,"w":11,"h":12}
		]}
		""".utf8)
		let nodes = OdinAccessibilityParser.parse(json)
		#expect(nodes.count == 4)
		#expect(nodes[1].role == .button)
		#expect(nodes[2].role == .textInput)
		#expect(nodes[3].role == .group)
		#expect(nodes[1].rect == CGRect(x: 1, y: 2, width: 3, height: 4))
	}

	@Test func surfaceConvertsCSSRectThroughFlippedViewToScreen() {
		let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
		let fake = FakeOdinView()
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		surface.frame = window.contentView!.bounds
		window.contentView?.addSubview(surface)
		let css = CGRect(x: 24, y: 10, width: 1, height: 20)
		let converted = surface.screenRect(forCSSRect: css)
		let expectedLocal = CGRect(x: 24, y: surface.bounds.height - 10 - 20, width: 1, height: 20)
		let expectedWindow = surface.convert(expectedLocal, to: nil)
		let expectedOrigin = window.convertPoint(toScreen: expectedWindow.origin)
		#expect(converted.origin == expectedOrigin)
		#expect(converted.size == expectedWindow.size)
		window.orderOut(nil)
	}
	@Test func accessibilityDropsInvalidNumericIDs() {
		let json = Data("""
		{"v":1,"nodes":[
		 {"id":-1,"parent":0,"role":"group","x":0,"y":0,"w":1,"h":1},
		 {"id":1,"parent":0,"role":"group","x":0,"y":0,"w":1,"h":1},
		 {"id":1e100,"parent":0,"role":"group","x":0,"y":0,"w":1,"h":1}
		]}
		""".utf8)
		#expect(OdinAccessibilityParser.parse(json).map(\.id) == [1])
	}

	@Test func accessibilityLinksParentsInSecondPass() {
		let json = Data("""
		{"v":1,"nodes":[
		 {"id":3,"parent":2,"role":"static","label":"leaf","x":0,"y":0,"w":1,"h":1},
		 {"id":2,"parent":1,"role":"button","label":"child","x":0,"y":0,"w":1,"h":1},
		 {"id":1,"parent":0,"role":"group","label":"root","x":0,"y":0,"w":10,"h":10}
		]}
		""".utf8)
		let fake = FakeOdinView()
		fake.snapshot = json
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }
		let roots = surface.accessibilityChildren()
		#expect(roots?.count == 1)
		let root = roots?.first as? OdinA11yElement
		#expect(root?.node.id == 1)
		let child = root?.accessibilityChildren()?.compactMap { $0 as? OdinA11yElement }.first { $0.node.id == 2 }
		#expect((child?.accessibilityParent() as? OdinA11yElement) === root)
		let leaf = child?.accessibilityChildren()?.compactMap { $0 as? OdinA11yElement }.first { $0.node.id == 3 }
		#expect((leaf?.accessibilityParent() as? OdinA11yElement) === child)
	}

	@Test func textInputMarkedTextCommitAndKeySuppression() throws {
		let fake = FakeOdinView()
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }
		surface.setMarkedText("に", selectedRange: NSRange(location: 0, length: 1), replacementRange: NSRange(location: NSNotFound, length: 0))
		#expect(fake.composed.count == 1)
		#expect(fake.composed.first?.0 == "に")
		#expect(fake.composed.first?.1 == 0)
		#expect(fake.composed.first?.2 == 1)
		#expect(surface.hasMarkedText())
		#expect(surface.markedRange() == NSRange(location: 0, length: 1))
		surface.insertText("に", replacementRange: NSRange(location: NSNotFound, length: 0))
		#expect(fake.committed == ["に"])
		#expect(!surface.hasMarkedText())
		#expect(surface.selectedRange().location == NSNotFound)
		var actual = NSRange(location: NSNotFound, length: 99)
		#expect(surface.firstRect(forCharacterRange: NSRange(location: 0, length: 1), actualRange: &actual) == .zero)
		#expect(actual == NSRange(location: 0, length: 0))
		surface.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
		#expect(fake.texts == ["a"])

		let markedSurface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let markedWindow = surfaceInWindow(markedSurface)
		defer { markedWindow.orderOut(nil) }
		markedSurface.setMarkedText("に", selectedRange: NSRange(location: 0, length: 1), replacementRange: NSRange(location: NSNotFound, length: 0))
		let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
		markedSurface.keyDown(with: key)
		#expect(fake.keys.isEmpty)
	}

	@Test func clickCountMapsSingleDoubleTripleClicks() throws {
		let location = CGPoint(x: 20, y: 20)
		for count in [1, 2, 3] {
			let event = try #require(NSEvent.mouseEvent(
				with: .leftMouseDown, location: location, modifierFlags: [], timestamp: Double(count),
				windowNumber: 0, context: nil, eventNumber: count, clickCount: count, pressure: 1))
			let mapped = OdinInputMapping.pointer(from: event, phase: 1, cssPoint: location)
			#expect(mapped.clickCount == UInt32(count))
			#expect(mapped.button == 1)
		}
	}

	@Test func trackpadPreciseScrollMapsPointerType3AndPixelDeltas() throws {
		let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 12, wheel2: -5, wheel3: 0)
		let event = try #require(cg.flatMap(NSEvent.init(cgEvent:)))
		#expect(event.hasPreciseScrollingDeltas)
		let mapped = OdinInputMapping.pointer(from: event, phase: 4, cssPoint: .zero)
		#expect(mapped.pointerType == 3)
		#expect(mapped.dy == -12)
		#expect(mapped.dx == 5)
	}

	@Test func shortcutForwardingAndHostReservedBypass() throws {
		let fake = FakeOdinView()
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }
		surface.setEngineActive(true)
		#expect(window.makeFirstResponder(surface))

		// Consumed Odin shortcuts: ⌘K, ⌘N, ⌘B, ⌘W, Esc return true from performKeyEquivalent with no beep.
		fake.keyHandler = { _ in true }
		let shortcuts: [(UInt16, NSEvent.ModifierFlags, String, UInt32)] = [
			(40, .command, "k", 8),
			(45, .command, "n", 8),
			(11, .command, "b", 8),
			(13, .command, "w", 8),
			(53, [], "\u{1B}", 0),
		]
		for (index, item) in shortcuts.enumerated() {
			let event = try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: item.1, timestamp: Double(index + 1),
				windowNumber: window.windowNumber, context: nil, characters: item.2,
				charactersIgnoringModifiers: item.2, isARepeat: false, keyCode: item.0))
			#expect(surface.performKeyEquivalent(with: event))
			#expect(fake.keys.last?.keyCode == UInt32(item.0))
			#expect(fake.keys.last?.modifiers == item.3)
		}

		// Unconsumed ⌘W returns false so File -> Close can handle it, and subsequent keyDown does not double-deliver.
		fake.keys.removeAll()
		fake.keyHandler = { _ in false }
		let cmdW = try #require(NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 42,
			windowNumber: window.windowNumber, context: nil, characters: "w",
			charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
		#expect(!surface.performKeyEquivalent(with: cmdW))
		#expect(fake.keys.count == 1)
		surface.keyDown(with: cmdW)
		#expect(fake.keys.count == 1, "rejected key equivalent must not be sent twice in keyDown")

		// Host-reserved menu shortcuts (⌥⌘G, F5, ⌘Q, ⌘H, ⌘M) bypass Odin interception.
		fake.keys.removeAll()
		fake.keyHandler = { _ in true }
		let reserved: [(UInt16, NSEvent.ModifierFlags, String)] = [
			(5, [.command, .option], "g"),
			(96, [], String(UnicodeScalar(NSF5FunctionKey)!)),
			(12, .command, "q"),
			(4, .command, "h"),
			(46, .command, "m"),
		]
		for (index, item) in reserved.enumerated() {
			#expect(OdinShortcutPolicy.isHostReserved(keyCode: item.0, modifiers: item.1))
			let event = try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: item.1, timestamp: Double(100 + index),
				windowNumber: window.windowNumber, context: nil, characters: item.2,
				charactersIgnoringModifiers: item.2, isARepeat: false, keyCode: item.0))
			#expect(!surface.performKeyEquivalent(with: event))
		}
		#expect(fake.keys.isEmpty)
	}

	@Test func tabShiftTabAndArrowsForwardWithoutKeyLoopStealing() throws {
		let fake = FakeOdinView()
		fake.keyHandler = { _ in false }
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }
		let sibling = NSTextField(frame: CGRect(x: 0, y: 0, width: 100, height: 24))
		window.contentView?.addSubview(sibling)
		surface.nextKeyView = sibling
		sibling.nextKeyView = surface

		surface.setEngineActive(true)
		#expect(window.makeFirstResponder(surface))
		#expect(surface.nextValidKeyView == nil)
		#expect(surface.previousValidKeyView == nil)

		let tab = try #require(NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
			windowNumber: window.windowNumber, context: nil, characters: "\t",
			charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
		let shiftTab = try #require(NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 2,
			windowNumber: window.windowNumber, context: nil, characters: "\u{19}",
			charactersIgnoringModifiers: "\u{19}", isARepeat: false, keyCode: 48))
		window.sendEvent(tab)
		#expect(window.firstResponder === surface, "AppKit key-view loop must not steal Tab from active Odin surface")
		window.sendEvent(shiftTab)
		#expect(window.firstResponder === surface, "AppKit key-view loop must not steal Shift+Tab from active Odin surface")

		let arrows: [(UInt16, Int)] = [
			(123, NSLeftArrowFunctionKey),
			(124, NSRightArrowFunctionKey),
			(125, NSDownArrowFunctionKey),
			(126, NSUpArrowFunctionKey),
		]
		for (index, arrow) in arrows.enumerated() {
			let ch = String(UnicodeScalar(arrow.1)!)
			let event = try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: Double(10 + index),
				windowNumber: window.windowNumber, context: nil, characters: ch,
				charactersIgnoringModifiers: ch, isARepeat: false, keyCode: arrow.0))
			window.sendEvent(event)
		}

		#expect(fake.keys.map(\.keyCode) == [48, 48, 123, 124, 125, 126])
		#expect(fake.keys[0].modifiers == 0)
		#expect(fake.keys[1].modifiers == 1)
	}

	@Test func canonicalSection15RolesAndStatesMapOntoNSAccessibility() {
		let json = Data("""
		{"version":1,"nodes":[
		 {"id":1,"parent":0,"role":"window","name":"Pi Roam","rect":[0,0,1280,800],"enabled":true,"focused":false,"selected":false,"expanded":false},
		 {"id":2,"parent":1,"role":"group","name":"Sidebar","rect":[0,52,240,748],"enabled":true,"focused":false,"selected":false,"expanded":true},
		 {"id":3,"parent":2,"role":"button","name":"New Session","rect":[12,60,200,32],"enabled":true,"focused":false,"selected":false,"expanded":false},
		 {"id":4,"parent":2,"role":"textInput","name":"Prompt","value":"hello","rect":[260,720,900,48],"enabled":true,"focused":true,"selected":false,"expanded":false},
		 {"id":5,"parent":2,"role":"list","name":"Sessions","rect":[0,100,240,600],"enabled":true,"focused":false,"selected":false,"expanded":false},
		 {"id":6,"parent":5,"role":"listItem","name":"Session A","rect":[8,108,224,36],"enabled":true,"focused":false,"selected":true,"expanded":false},
		 {"id":7,"parent":1,"role":"staticText","name":"Status","value":"Idle","rect":[260,12,120,20],"enabled":true,"focused":false,"selected":false,"expanded":false},
		 {"id":8,"parent":1,"role":"menu","name":"Quick Menu","rect":[900,52,220,180],"enabled":true,"focused":false,"selected":false,"expanded":true},
		 {"id":9,"parent":8,"role":"menuItem","name":"Switch Theme","rect":[904,56,212,28],"enabled":true,"focused":false,"selected":false,"expanded":false},
		 {"id":10,"parent":1,"role":"dialog","name":"Command Palette","rect":[340,120,600,360],"enabled":true,"focused":false,"selected":false,"expanded":true},
		 {"id":11,"parent":1,"role":"button","name":"Disabled Btn","rect":[10,10,40,20],"enabled":false,"focused":false,"selected":false,"expanded":false}
		]}
		""".utf8)
		let fake = FakeOdinView()
		fake.snapshot = json
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }

		let roots = surface.accessibilityChildren() ?? []
		#expect(roots.count == 1)

		var allByID: [UInt64: OdinA11yElement] = [:]
		func collect(_ items: [Any]) {
			for item in items {
				guard let element = item as? OdinA11yElement else { continue }
				allByID[element.node.id] = element
				if let children = element.accessibilityChildren() { collect(children) }
			}
		}
		collect(roots)

		#expect(allByID.count == 11)
		#expect(allByID[1]?.accessibilityRole() == .window)
		#expect(allByID[2]?.accessibilityRole() == .group)
		#expect(allByID[2]?.isAccessibilityExpanded() == true)
		#expect(allByID[3]?.accessibilityRole() == .button)
		#expect(allByID[3]?.accessibilityIdentifier() == "pi-odin-3")
		#expect(allByID[4]?.accessibilityRole() == .textField)
		#expect(allByID[4]?.accessibilityValue() as? String == "hello")
		#expect(allByID[4]?.isAccessibilityFocused() == true)
		#expect((surface.accessibilityFocusedUIElement as? OdinA11yElement)?.node.id == 4)
		#expect(allByID[5]?.accessibilityRole() == .list)
		#expect(allByID[6]?.accessibilityRole() == .row)
		#expect(allByID[6]?.isAccessibilitySelected() == true)
		#expect(allByID[7]?.accessibilityRole() == .staticText)
		#expect(allByID[7]?.accessibilityValue() as? String == "Idle")
		#expect(allByID[8]?.accessibilityRole() == .menu)
		#expect(allByID[8]?.isAccessibilityExpanded() == true)
		#expect(allByID[9]?.accessibilityRole() == .menuItem)
		#expect(allByID[10]?.accessibilityRole() == .sheet)
		#expect(allByID[10]?.accessibilitySubrole() == .dialog)
		#expect(allByID[11]?.isAccessibilityEnabled() == false)

		// Action routing: press on button/menuItem/listItem, focus, select, expand/collapse, disabled rejection.
		#expect(allByID[3]?.accessibilityPerformPress() == true)
		#expect(allByID[9]?.accessibilityPerformPress() == true)
		#expect(allByID[6]?.accessibilityPerformPress() == true)
		#expect(allByID[11]?.accessibilityPerformPress() == false)
		allByID[4]?.setAccessibilityFocused(true)
		allByID[6]?.setAccessibilitySelected(true)
		allByID[8]?.setAccessibilityExpanded(false)
		#expect(fake.actions.map(\.0) == [3, 9, 6, 4, 6, 8])
		#expect(fake.actions.map(\.1) == [1, 1, 1, 2, 3, 6])
	}

	@Test func imeCancelSuppressesReentryAndDefersInsideImeCallback() {
		let fake = FakeOdinView()
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }

		// 1. Direct cancel outside IME callback: clears markedText, ignores synchronous unmarkText/insertText/setMarkedText.
		surface.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
		#expect(surface.hasMarkedText())
		fake.composed.removeAll()
		fake.committed.removeAll()
		fake.texts.removeAll()

		var discardCalls = 0
		surface.discardMarkedTextHandler = { [weak surface] in
			discardCalls += 1
			// Simulate AppKit synchronously invoking NSTextInputClient methods during discardMarkedText().
			surface?.unmarkText()
			surface?.insertText("ni", replacementRange: NSRange(location: NSNotFound, length: 0))
			surface?.setMarkedText("stale", selectedRange: NSRange(location: 0, length: 5), replacementRange: NSRange(location: NSNotFound, length: 0))
		}

		surface.imeCancel(for: fake)
		#expect(discardCalls == 1)
		#expect(!surface.hasMarkedText())
		#expect(fake.committed.isEmpty, "imeCancel must not commit old preedit")
		#expect(fake.texts.isEmpty, "imeCancel must not forward synchronous insertText")
		#expect(fake.composed.isEmpty, "imeCancel must not re-enter imeCompose")

		// 2. Cancel triggered synchronously INSIDE setMarkedText: clears markedText immediately,
		// defers discardMarkedText until after setMarkedText returns!
		discardCalls = 0
		var calledDiscardDuringCompose = false
		surface.discardMarkedTextHandler = {
			discardCalls += 1
		}
		final class ReentrantCancelView: OdinViewAPI {
			weak var surface: OdinSurfaceNSView?
			var onCompose: (() -> Void)?
			func resize(width: Float, height: Float, scale: Float) {}
			func setActive(_ active: Bool) {}
			func setLiveResize(_ active: Bool) {}
			func frame(now: Double) -> Bool { false }
			func pageMessage(_ json: String) {}
			func transportOpen() {}
			func transportRecv(_ data: Data, isText: Bool) {}
			func transportClosed(_ code: Int32) {}
			func pointer(_ event: OdinPointerEvent) -> Bool { false }
			func key(_ event: OdinKeyEvent) -> Bool { false }
			func text(_ utf8: String) {}
			func imeCompose(marked: String, selStart: Int32, selLen: Int32) {
				onCompose?()
				surface?.imeCancel(for: self)
			}
			func imeCommit(_ committed: String) {}
			func focus(_ focused: Bool) {}
			func hitTest(x: Float, y: Float) -> OdinHit { .control }
			func a11ySnapshot() -> Data { Data() }
			func a11yAction(node: UInt64, action: Int32) {}
		}

		let reentrant = ReentrantCancelView()
		let s2 = OdinSurfaceNSView(link: nil) { _, _, _ in reentrant }
		reentrant.surface = s2
		let w2 = surfaceInWindow(s2)
		defer { w2.orderOut(nil) }
		s2.discardMarkedTextHandler = {
			discardCalls += 1
		}
		reentrant.onCompose = {
			if discardCalls > 0 { calledDiscardDuringCompose = true }
		}
		s2.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
		#expect(!s2.hasMarkedText(), "markedText must be cleared immediately when Odin cancels")
		#expect(!calledDiscardDuringCompose, "discardMarkedText must NOT run synchronously inside setMarkedText")
		#expect(discardCalls == 0, "discardMarkedText must wait until after IME callback returns")
		s2.flushDeferredImeDiscard()
		#expect(discardCalls == 1, "deferred discardMarkedText must execute once flushed")
	}

	@Test func utf16ToUnicodeScalarRangeMappingHandlesEmojiAndExtB() {
		// "😀a𠀀b": 😀 = 2 UTF-16 units (1 scalar), a = 1 (1), 𠀀 (U+20000) = 2 (1), b = 1 (1)
		let text = "😀a\u{20000}b"
		#expect(text.utf16.count == 6)
		#expect(text.unicodeScalars.count == 4)

		let r0 = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: NSRange(location: 0, length: 2))
		#expect(r0.start == 0 && r0.length == 1)

		let r1 = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: NSRange(location: 2, length: 1))
		#expect(r1.start == 1 && r1.length == 1)

		let r2 = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: NSRange(location: 3, length: 2))
		#expect(r2.start == 2 && r2.length == 1)

		let r3 = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: NSRange(location: 5, length: 1))
		#expect(r3.start == 3 && r3.length == 1)

		let rEnd = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: NSRange(location: 6, length: 0))
		#expect(rEnd.start == 4 && rEnd.length == 0)

		let rNotFound = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: NSRange(location: NSNotFound, length: 0))
		#expect(rNotFound.start == 0 && rNotFound.length == 0)

		// Verify setMarkedText forwards scalar offsets (not UTF-16 offsets) to Odin.
		let fake = FakeOdinView()
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }
		surface.setMarkedText(text, selectedRange: NSRange(location: 5, length: 1), replacementRange: NSRange(location: NSNotFound, length: 0))
		#expect(fake.composed.count == 1)
		#expect(fake.composed.first?.1 == 3)
		#expect(fake.composed.first?.2 == 1)
		// NSTextInputClient.markedRange() and selectedRange() remain in UTF-16 units for AppKit.
		#expect(surface.markedRange() == NSRange(location: 0, length: 6))
		#expect(surface.selectedRange() == NSRange(location: 5, length: 1))
	}

	}
}
