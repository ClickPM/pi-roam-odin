// NSTextInputClient implementation bridging marked text and IME caret coordinates.

import AppKit
import Foundation

extension OdinSurfaceNSView: NSTextInputClient {
	func insertText(_ string: Any, replacementRange: NSRange) {
		let text = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
		if markedText != nil {
			odinView?.imeCommit(text)
			markedText = nil
		} else {
			odinView?.text(text)
		}
	}

	func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
		let text = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
		markedText = text.isEmpty ? nil : text
		markedSelection = selectedRange
		odinView?.imeCompose(marked: text, selStart: Int32(selectedRange.location), selLen: Int32(selectedRange.length))
	}

	func unmarkText() {
		guard let marked = markedText else { return }
		markedText = nil
		odinView?.imeCommit(marked)
	}

	func hasMarkedText() -> Bool { markedText != nil }

	func markedRange() -> NSRange {
		guard let marked = markedText else { return NSRange(location: NSNotFound, length: 0) }
		return NSRange(location: 0, length: marked.utf16.count)
	}

	func selectedRange() -> NSRange {
		if markedText != nil { return markedSelection }
		return imeCaretCSS != nil ? NSRange(location: 0, length: 0) : NSRange(location: NSNotFound, length: 0)
	}

	func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

	func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

	func characterIndex(for point: NSPoint) -> Int { NSNotFound }

	func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
		if let marked = markedText {
			let len = marked.utf16.count
			let loc = min(max(0, range.location), len)
			actualRange?.pointee = NSRange(location: loc, length: min(range.length, len - loc))
		} else {
			actualRange?.pointee = NSRange(location: 0, length: 0)
		}
		guard let css = imeCaretCSS, css.height > 0.1 else { return .zero }
		return screenRect(forCSSRect: css)
	}
}
