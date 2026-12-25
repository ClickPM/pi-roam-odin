// NSTextInputClient implementation bridging marked text and IME caret coordinates.

import AppKit
import Foundation

enum OdinTextInputMapping {
	/// Converts a UTF-16 `NSRange` (used by AppKit `NSTextInputClient`) into Unicode scalar
	/// `(start, length)` counts expected by Odin's `pi_odin_view_ime_compose`.
	static func utf16RangeToScalarRange(_ text: String, utf16Range: NSRange) -> (start: Int32, length: Int32) {
		let totalUtf16 = text.utf16.count
		guard utf16Range.location != NSNotFound, totalUtf16 > 0 else {
			return (0, 0)
		}
		let loc = min(max(0, utf16Range.location), totalUtf16)
		let end = min(max(loc, loc + max(0, utf16Range.length)), totalUtf16)
		var scalarStart: Int32 = 0
		var scalarEnd: Int32 = 0
		var utf16Pos = 0
		for scalar in text.unicodeScalars {
			let units = scalar.utf16.count
			if utf16Pos < loc {
				scalarStart += 1
			}
			if utf16Pos < end {
				scalarEnd += 1
			} else {
				break
			}
			utf16Pos += units
		}
		return (scalarStart, max(0, scalarEnd - scalarStart))
	}
}

extension OdinSurfaceNSView: NSTextInputClient {
	func insertText(_ string: Any, replacementRange: NSRange) {
		if suppressingImeCancel { return }
		beginImeCallback()
		defer { endImeCallback() }
		let text = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
		if markedText != nil {
			markedText = nil
			markedSelection = NSRange(location: 0, length: 0)
			odinView?.imeCommit(text)
		} else {
			odinView?.text(text)
		}
	}

	func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
		if suppressingImeCancel { return }
		beginImeCallback()
		defer { endImeCallback() }
		clearPendingDeferredImeDiscard()
		let text = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
		markedText = text.isEmpty ? nil : text
		markedSelection = selectedRange
		let (selStart, selLen) = OdinTextInputMapping.utf16RangeToScalarRange(text, utf16Range: selectedRange)
		odinView?.imeCompose(marked: text, selStart: selStart, selLen: selLen)
	}

	func unmarkText() {
		if suppressingImeCancel { return }
		guard let marked = markedText else { return }
		beginImeCallback()
		defer { endImeCallback() }
		markedText = nil
		markedSelection = NSRange(location: 0, length: 0)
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
