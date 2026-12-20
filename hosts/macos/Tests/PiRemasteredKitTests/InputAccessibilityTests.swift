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

	}
}
