import Observation

/// Only page identifiers live in the back/forward trail. Each page's model still owns its review and scan state.
@MainActor
@Observable
final class Navigator {
    private var current: SidebarItem = .overview
    private var back: [SidebarItem] = []
    private var forward: [SidebarItem] = []
    var overviewAnchor: SidebarItem?
    var expandedJunk: SidebarItem?

    var selection: SidebarItem {
        get { current }
        set {
            guard newValue != current else { return }
            back.append(current)
            if back.count > 50 { back.removeFirst() }
            forward.removeAll()
            current = newValue
        }
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(current)
        current = previous
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(current)
        current = next
    }
}
