// On-demand vsync scheduling, frame eligibility, and frame-cost statistics.

import AppKit
import Foundation
import OSLog
import QuartzCore

struct FrameGate: Equatable {
	var active = false
	var windowVisible = true
	var miniaturized = false
	var size = CGSize.zero

	var eligible: Bool { active && windowVisible && !miniaturized && size.width > 0 && size.height > 0 }
}

@MainActor
protocol FrameTicker: AnyObject {
	var isPaused: Bool { get set }
	func invalidate()
}

@MainActor
private final class DisplayLinkTarget: NSObject {
	weak var owner: FrameLoop?

	@objc func tick(link: CADisplayLink) {
		owner?.tick(now: link.targetTimestamp)
	}
}

@MainActor
final class DisplayLinkTicker: FrameTicker {
	private let target = DisplayLinkTarget()
	private var link: CADisplayLink?

	init(view: NSView, owner: FrameLoop) {
		target.owner = owner
		link = view.displayLink(target: target, selector: #selector(DisplayLinkTarget.tick(link:)))
		link?.add(to: .main, forMode: .common)
		link?.isPaused = true
	}

	var isPaused: Bool {
		get { link?.isPaused ?? true }
		set { link?.isPaused = newValue }
	}

	func invalidate() {
		link?.invalidate()
		link = nil
	}
}

struct FrameStats {
	private(set) var count = 0
	private(set) var last: Double = 0
	private(set) var max: Double = 0
	private(set) var slowCount = 0
	private var ring: [Double] = []
	private let limit = 240

	mutating func record(_ seconds: Double) {
		count += 1
		last = seconds
		max = Swift.max(max, seconds)
		if seconds > 1.0 / 60.0 { slowCount += 1 }
		ring.append(seconds)
		if ring.count > limit { ring.removeFirst() }
	}

	var mean: Double { ring.isEmpty ? 0 : ring.reduce(0, +) / Double(ring.count) }

	func percentile(_ fraction: Double) -> Double {
		guard !ring.isEmpty else { return 0 }
		let sorted = ring.sorted()
		let index = Swift.min(sorted.count - 1, Swift.max(0, Int((Double(sorted.count) * fraction).rounded(.down))))
		return sorted[index]
	}

	var summary: String {
		"frames=\(count) mean=\(mean * 1000)ms p50=\(percentile(0.5) * 1000)ms p95=\(percentile(0.95) * 1000)ms max=\(max * 1000)ms slow=\(slowCount)"
	}
}

@MainActor
final class FrameLoop {
	var gate = FrameGate() {
		didSet {
			syncPaused()
			if !oldValue.eligible && gate.eligible { requestFrame() }
		}
	}
	private(set) var stats = FrameStats()
	private var pending = false
	private var ticker: (any FrameTicker)?
	private let render: (Double) -> Bool
	private let logger = Logger(subsystem: "com.clickpm.pi-roam-odin", category: "frame")
	private var slowReports = 0

	init(ticker: (any FrameTicker)? = nil, render: @escaping (Double) -> Bool) {
		self.ticker = ticker
		self.render = render
		syncPaused()
	}

	func attachTicker(_ ticker: any FrameTicker) {
		self.ticker?.invalidate()
		self.ticker = ticker
		syncPaused()
	}

	func requestFrame() {
		pending = true
		if gate.eligible { ticker?.isPaused = false }
	}

	@discardableResult func renderNow() -> Bool {
		frame(at: CACurrentMediaTime())
	}

	func tick(now: Double) {
		_ = frame(at: now)
	}

	@discardableResult private func frame(at now: Double) -> Bool {
		guard gate.eligible else {
			ticker?.isPaused = true
			return false
		}
		pending = false
		let started = CACurrentMediaTime()
		let again = render(now)
		record(CACurrentMediaTime() - started)
		if again { pending = true }
		syncPaused()
		return again
	}

	private func syncPaused() {
		ticker?.isPaused = !(pending && gate.eligible)
	}

	private func record(_ elapsed: Double) {
		stats.record(elapsed)
		if elapsed > 0.0167, slowReports < 20 {
			slowReports += 1
			if elapsed > 0.05 {
				logger.warning("slow Odin frame: \(elapsed * 1000, privacy: .public) ms")
			} else {
				logger.debug("slow Odin frame: \(elapsed * 1000, privacy: .public) ms")
			}
		}
		if stats.count % 600 == 0 {
			logger.debug("Odin frame stats: \(self.stats.summary, privacy: .public)")
			slowReports = 0
		}
	}

	func invalidate() {
		ticker?.invalidate()
		ticker = nil
	}
}
