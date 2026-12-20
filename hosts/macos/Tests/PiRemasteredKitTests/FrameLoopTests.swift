// FrameGate truth table and on-demand FrameLoop behavior.

import CoreGraphics
import Foundation
import Testing

@testable import PiRemasteredKit

@Suite @MainActor struct FrameLoopTests {
	@Test func gateEligibilityTruthTable() {
		var gate = FrameGate(active: true, windowVisible: true, miniaturized: false, size: CGSize(width: 10, height: 10))
		#expect(gate.eligible)
		gate.active = false; #expect(!gate.eligible)
		gate = FrameGate(active: true, windowVisible: false, miniaturized: false, size: CGSize(width: 10, height: 10))
		#expect(!gate.eligible)
		gate = FrameGate(active: true, windowVisible: true, miniaturized: true, size: CGSize(width: 10, height: 10))
		#expect(!gate.eligible)
		gate = FrameGate(active: true, windowVisible: true, miniaturized: false, size: .zero)
		#expect(!gate.eligible)
	}

	@Test func requestUnpausesRenderFalsePausesAndStatsRecord() {
		let ticker = FakeTicker()
		var renders = 0
		let loop = FrameLoop(ticker: ticker) { _ in renders += 1; return false }
		loop.gate = FrameGate(active: true, windowVisible: true, size: CGSize(width: 10, height: 10))
		loop.requestFrame()
		#expect(!ticker.isPaused)
		loop.tick(now: 1)
		#expect(renders >= 1)
		#expect(ticker.isPaused)
		#expect(loop.stats.count >= 1)
	}

	@Test func renderTrueKeepsTickerRunning() {
		let ticker = FakeTicker()
		var first = true
		let loop = FrameLoop(ticker: ticker) { _ in
			defer { first = false }
			return first
		}
		loop.gate = FrameGate(active: true, windowVisible: true, size: CGSize(width: 10, height: 10))
		loop.requestFrame()
		loop.tick(now: 1)
		#expect(!ticker.isPaused)
	}

	@Test(arguments: [
		FrameGate(active: false, windowVisible: true, miniaturized: false, size: CGSize(width: 10, height: 10)),
		FrameGate(active: true, windowVisible: false, miniaturized: false, size: CGSize(width: 10, height: 10)),
		FrameGate(active: true, windowVisible: true, miniaturized: true, size: CGSize(width: 10, height: 10)),
		FrameGate(active: true, windowVisible: true, miniaturized: false, size: .zero),
	]) func ineligibleNeverRendersEvenAfterRequest(gate: FrameGate) {
		let ticker = FakeTicker()
		var renders = 0
		let loop = FrameLoop(ticker: ticker) { _ in renders += 1; return true }
		loop.gate = gate
		loop.requestFrame()
		loop.tick(now: 1)
		#expect(renders == 0)
		#expect(ticker.isPaused)
	}

	@Test func requestDuringRenderSurvivesFalseReturn() {
		let ticker = FakeTicker()
		var loop: FrameLoop?
		var renders = 0
		loop = FrameLoop(ticker: ticker) { _ in
			renders += 1
			if renders == 1 { loop?.requestFrame() }
			return false
		}
		loop!.gate = FrameGate(active: true, windowVisible: true, size: CGSize(width: 10, height: 10))
		loop!.requestFrame()
		loop!.tick(now: 1)
		#expect(renders == 1)
		#expect(!ticker.isPaused)
	}

	@Test func becomingEligibleRequestsFrameAgain() {
		let ticker = FakeTicker()
		var renders = 0
		let loop = FrameLoop(ticker: ticker) { _ in renders += 1; return false }
		loop.gate = FrameGate(active: true, windowVisible: false, size: CGSize(width: 10, height: 10))
		loop.gate.windowVisible = true
		#expect(!ticker.isPaused)
		loop.tick(now: 1)
		#expect(renders == 1)
	}
}
