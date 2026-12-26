import Foundation
import Observation

@MainActor
@Observable
final class BrowserTabs {
    struct CommandScope: Equatable {
        let activation: UUID
        let items: UUID
    }

    private(set) var activation = UUID()
    var commandScope: CommandScope { CommandScope(activation: activation, items: active.itemScope) }

    private let makeSession: () -> BrowserSession
    private var activeIndex = 0
    private(set) var sessions: [BrowserSession]

    var active: BrowserSession { sessions[activeIndex] }

    init(makeSession: @escaping () -> BrowserSession = { BrowserSession() }) {
        self.makeSession = makeSession
        sessions = [makeSession()]
    }

    @discardableResult
    func open(at fallback: URL) -> Task<Void, Never> {
        let directory = active.isUnavailable ? fallback : (active.directory ?? fallback)
        active.resetTypeSelect()
        let session = makeSession()
        sessions.append(session)
        activeIndex = sessions.count - 1
        activation = UUID()
        return session.visit(directory)
    }

    func select(_ session: BrowserSession) {
        if session !== active, let index = sessions.firstIndex(where: { $0 === session }) {
            active.resetTypeSelect()
            session.resetTypeSelect()
            activation = UUID()
            activeIndex = index
        }
    }

    @discardableResult
    func move(_ session: BrowserSession, to destination: Int) -> Bool {
        guard let source = sessions.firstIndex(where: { $0 === session }),
              sessions.indices.contains(destination),
              source != destination else { return false }
        let activeSession = active
        sessions.remove(at: source)
        sessions.insert(session, at: destination)
        activeIndex = sessions.firstIndex(where: { $0 === activeSession }) ?? 0
        return true
    }

    func close(_ session: BrowserSession) -> Bool {
        guard let index = sessions.firstIndex(where: { $0 === session }) else { return true }
        guard sessions.count > 1 else { return false }
        let closingActive = session === active
        if closingActive { activation = UUID() }
        sessions.remove(at: index)
        if index < activeIndex { activeIndex -= 1 }
        activeIndex = min(activeIndex, sessions.count - 1)
        if closingActive { active.resetTypeSelect() }
        session.close()
        return true
    }

    func closeActive() -> Bool { close(active) }

    func closeAll() {
        activation = UUID()
        for session in sessions { session.close() }
    }
}
