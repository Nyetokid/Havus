import SwiftUI

/// Keep page navigation available when the sidebar is hidden, but don't navigate behind a review sheet.
struct NavigationCommands: Commands {
    @FocusedValue(Navigator.self) private var navigator

    private var active: Navigator? {
        guard let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil,
            NSApp.modalWindow == nil
        else { return nil }
        return navigator
    }

    var body: some Commands {
        CommandMenu("Navigasi") {
            Button("Halaman sebelumnya") { active?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(navigator?.canGoBack != true)
            Button("Halaman berikutnya") { active?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(navigator?.canGoForward != true)
            Divider()
            Button("Ringkasan") { active?.selection = .overview }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(navigator == nil)
            ForEach(ToolSection.allCases) { section in
                Divider()
                ForEach(section.items) { item in
                    Button {
                        active?.selection = item
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                    }
                    .disabled(navigator == nil)
                }
            }
        }
    }
}
