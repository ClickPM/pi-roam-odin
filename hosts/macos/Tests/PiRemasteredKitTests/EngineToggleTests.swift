// Exact engine-toggle effect sequences.

import Foundation
import Testing

@testable import PiRemasteredKit

@Suite struct EngineToggleTests {
	private func liveMachine() -> EngineToggle {
		var machine = EngineToggle()
		#expect(machine.send(.probeLive) == [])
		return machine
	}

	@Test func classicToRemasteredSequence() {
		var machine = liveMachine()
		#expect(machine.send(.requestRemastered) == [
			.setActive(true), .renderInitialFrame, .sendPageEngine(true), .showOdinHideWeb, .focusOdin, .installTitlebarMonitor,
		])
	}

	@Test func remasteredToClassicPaintedSequence() {
		var machine = liveMachine()
		_ = machine.send(.requestRemastered)
		let effects = machine.send(.requestClassic)
		#expect(effects.count == 4)
		#expect(effects[0] == .unhideWeb)
		#expect(effects[1] == .sendPageEngine(false))
		#expect(effects[2] == .sendPageReveal)
		guard case .startRevealTimeout(500, let token) = effects[3] else {
			Issue.record("missing reveal timeout")
			return
		}
		#expect(machine.send(.painted) == [.setActive(false), .hideOdin, .focusWeb, .removeTitlebarMonitor])
		#expect(machine.send(.revealTimeout(token: token)) == [], "stale timeout ignored")
	}

	@Test func remasteredToClassicTimeoutSequence() {
		var machine = liveMachine()
		_ = machine.send(.requestRemastered)
		let effects = machine.send(.requestClassic)
		guard case .startRevealTimeout(_, let token) = effects[3] else { Issue.record("missing token"); return }
		#expect(machine.send(.revealTimeout(token: token)) == [.setActive(false), .hideOdin, .focusWeb, .removeTitlebarMonitor])
	}

	@Test func retoggleDuringRevealReentersRemastered() {
		var machine = liveMachine()
		_ = machine.send(.requestRemastered)
		_ = machine.send(.requestClassic)
		#expect(machine.send(.requestRemastered) == [
			.cancelRevealTimeout, .setActive(true), .renderInitialFrame, .sendPageEngine(true), .showOdinHideWeb,
			.focusOdin, .installTitlebarMonitor,
		])
	}

	@Test func probeLossImmediatelyReturnsToClassicButKeepsRequest() {
		var machine = liveMachine()
		_ = machine.send(.requestRemastered)
		let effects = machine.send(.probeLost)
		#expect(effects.contains(.setActive(false)))
		#expect(effects.contains(.unhideWeb))
		#expect(machine.remasteredRequested)
		#expect(machine.send(.probeLive).contains(.setActive(true)))
	}

	@Test func fallbackLocksUntilRebind() {
		var machine = liveMachine()
		_ = machine.send(.requestRemastered)
		_ = machine.send(.fallback)
		#expect(machine.locked)
		#expect(machine.send(.requestRemastered) == [])
		_ = machine.send(.rebind)
		#expect(!machine.locked)
		#expect(machine.send(.probeLive).contains(.setActive(true)))
	}

	@Test func unavailableEngineNeverEnters() {
		var machine = EngineToggle(available: false)
		_ = machine.send(.probeLive)
		#expect(machine.send(.requestRemastered) == [])
	}
}
