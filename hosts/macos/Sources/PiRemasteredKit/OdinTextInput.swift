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
		markedText == nil ? NSRange(location: NSNotFound, length: 0) : markedSelection
	}

	func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

	func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

	func characterIndex(for point: NSPoint) -> Int { NSNotFound }

	func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
		let css = imeCaretCSS ?? CGRect(x: 0, y: bounds.height, width: 1, height: 0)
		return screenRect(forCSSRect: css)
	}
}
