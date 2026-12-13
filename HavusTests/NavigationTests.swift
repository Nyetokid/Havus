import Testing

@testable import Havus

@MainActor
struct NavigationTests {
    @Test func everyToolAppearsExactlyOnceAndSeparateScansStaySeparate() {
        let tools = ToolSection.allCases.flatMap(\.items)
        let expected = Set(SidebarItem.allCases).subtracting([.overview, .about])
        #expect(Set(tools) == expected)
        #expect(tools.count == expected.count)
        #expect(ToolSection.allCases.allSatisfy { !$0.items.isEmpty })
        #expect(ToolSection.junk.items == [.systemJunk, .developerJunk])
        #expect(ToolSection.separate.items == [.browserPrivacy, .installers, .projects])
        #expect(ToolSection.storage.items == [.diskUsage, .largeFiles, .duplicates])
    }

    @Test func backAndForwardPreserveOverviewAndIgnoreRepeatedSelections() {
        let navigator = Navigator()
        navigator.goBack()
        #expect(navigator.selection == .overview && !navigator.canGoForward)
        navigator.overviewAnchor = .systemJunk
        navigator.expandedJunk = .developerJunk
        navigator.selection = .duplicates
        navigator.selection = .duplicates
        navigator.selection = .about
        navigator.goBack()
        #expect(navigator.selection == .duplicates && navigator.canGoForward)
        navigator.selection = .duplicates
        navigator.goBack()
        #expect(navigator.selection == .overview && !navigator.canGoBack)
        #expect(navigator.expandedJunk == .developerJunk && navigator.overviewAnchor == .systemJunk)
        navigator.goForward()
        navigator.goForward()
        navigator.goForward()
        #expect(navigator.selection == .about && !navigator.canGoForward)
        navigator.goBack()
        navigator.selection = .projects
        #expect(navigator.selection == .projects && !navigator.canGoForward)
        navigator.goBack()
        #expect(navigator.selection == .duplicates)
    }
}
