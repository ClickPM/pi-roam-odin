// Pure two-phase Classic <-> Remastered state machine.

import Foundation

enum EnginePhase: Equatable {
	case classic
	case remastered
	case revealing(token: Int)
}

enum EngineInput {
	case requestRemastered
	case requestClassic
	case toggle
	case probeLive
	case probeLost
	case painted
	case revealTimeout(token: Int)
	case fallback
	case rebind
	case availabilityChanged(Bool)
}

enum EngineEffect: Equatable {
	case setActive(Bool)
	case renderInitialFrame
	case sendPageEngine(Bool)
	case sendPageReveal
	case showOdinHideWeb
	case unhideWeb
	case hideOdin
	case focusOdin
	case focusWeb
	case installTitlebarMonitor
	case removeTitlebarMonitor
	case startRevealTimeout(milliseconds: Int, token: Int)
	case cancelRevealTimeout
}

struct EngineToggle: Equatable {
	private(set) var phase: EnginePhase = .classic
	private(set) var probeLive = false
	private(set) var locked = false
	private(set) var available = true
	private(set) var remasteredRequested = false
	private var nextToken = 1

	init(available: Bool = true) {
		self.available = available
	}

	mutating func send(_ input: EngineInput) -> [EngineEffect] {
		switch input {
		case .requestRemastered:
			remasteredRequested = true
			return enterRemastered()
		case .requestClassic:
			remasteredRequested = false
			return beginClassicReveal()
		case .toggle:
			remasteredRequested.toggle()
			return remasteredRequested ? enterRemastered() : beginClassicReveal()
		case .probeLive:
			probeLive = true
			guard remasteredRequested else { return [] }
			return enterRemastered()
		case .probeLost:
			probeLive = false
			return immediateClassic()
		case .painted:
			guard case .revealing = phase else { return [] }
			return finishClassic()
		case .revealTimeout(let token):
			guard case .revealing(token) = phase else { return [] }
			return finishClassic()
		case .fallback:
			locked = true
			remasteredRequested = false
			return immediateClassic()
		case .rebind:
			locked = false
			probeLive = false
			return immediateClassic()
		case .availabilityChanged(let available):
			self.available = available
			return available ? [] : immediateClassic()
		}
	}

	private mutating func enterRemastered() -> [EngineEffect] {
		guard probeLive, available, !locked else { return [] }
		if case .remastered = phase { return [] }
		let cancel: [EngineEffect] = phaseIsRevealing ? [.cancelRevealTimeout] : []
		phase = .remastered
		return cancel + [
			.setActive(true),
			.renderInitialFrame,
			.sendPageEngine(true),
			.showOdinHideWeb,
			.focusOdin,
			.installTitlebarMonitor,
		]
	}

	private mutating func beginClassicReveal() -> [EngineEffect] {
		guard case .remastered = phase else { return [] }
		let token = nextToken
		nextToken += 1
		phase = .revealing(token: token)
		return [
			.unhideWeb,
			.sendPageEngine(false),
			.sendPageReveal,
			.startRevealTimeout(milliseconds: 500, token: token),
		]
	}

	private mutating func finishClassic() -> [EngineEffect] {
		phase = .classic
		return [.setActive(false), .hideOdin, .focusWeb, .removeTitlebarMonitor]
	}

	private mutating func immediateClassic() -> [EngineEffect] {
		let wasRevealing = phaseIsRevealing
		let wasRemastered = phase != .classic
		phase = .classic
		guard wasRemastered else { return [] }
		var effects: [EngineEffect] = wasRevealing ? [.cancelRevealTimeout] : []
		effects += [.unhideWeb, .sendPageEngine(false), .setActive(false), .hideOdin, .focusWeb, .removeTitlebarMonitor]
		return effects
	}

	private var phaseIsRevealing: Bool {
		if case .revealing = phase { return true }
		return false
	}
}
