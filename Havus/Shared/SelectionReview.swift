import AppKit
import SwiftUI

/// The review is a confirmation, not a second selection. Its caller supplies only currently eligible items.
struct SelectionReview: View {
    struct Entry: Identifiable {
        let id: URL
        let name: String
        let detail: String
        let bytes: Int64
        var kept: URL?
    }

    let title: Text
    let entries: [Entry]
    let note: Text
    let confirm: Text
    let remove: () -> Void
    var header: AnyView? = nil
    @Environment(\.dismiss) private var dismiss
    @FocusState private var cancelFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.l) {
            title.font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            header
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        if let kept = entry.kept {
                            DisclosureGroup {
                                location(entry.id, label: "Bakal dipindah ke Tong Sampah")
                                location(kept, label: "Tetap disimpan")
                            } label: {
                                row(entry)
                            }
                        } else {
                            row(entry)
                        }
                        if entry.id != entries.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, Design.Spacing.l)
            }
            .frame(height: listHeight)
            .card(padding: 0)
            note.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Batal") { dismiss() }.keyboardShortcut(.cancelAction).focused($cancelFocused)
                Button(role: .destructive) {
                    dismiss()
                    remove()
                } label: {
                    confirm
                }
                .disabled(entries.isEmpty)
            }
            .controlSize(.large)
        }
        .padding(Design.Spacing.xl)
        .frame(width: 510)
        .onAppear { cancelFocused = true }
        .onChange(of: entries.isEmpty) { _, empty in if empty { dismiss() } }
    }

    private var listHeight: CGFloat {
        if entries.first?.kept != nil { return 230 }
        return min(CGFloat(max(entries.count, 1)) * (Design.Row.standard + 1), header == nil ? 260 : 185)
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: Design.Spacing.m) {
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                Text(verbatim: entry.name).font(Design.Typography.rowTitle)
                Text(verbatim: entry.detail).font(Design.Typography.rowDetail).foregroundStyle(.secondary)
            }
            .lineLimit(entry.kept == nil ? 1 : nil)
            .truncationMode(.middle)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(Format.bytes(entry.bytes)).font(Design.Typography.amount).fixedSize()
        }
        .frame(minHeight: Design.Row.standard)
        .accessibilityElement(children: .combine)
        .help(Format.path(entry.id))
    }

    private func location(_ url: URL, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xs) {
            Text(label).font(.headline)
            Text(verbatim: Format.path(url)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                .accessibilityLabel("Tampilkan \(Format.path(url)) di Finder")
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, Design.Spacing.s)
    }
}

struct ReviewActions: View {
    let count: Int
    let busy: Bool
    let clear: () -> Void
    let review: () -> Void
    @FocusState private var focused: Bool
    @State private var requested = false

    var body: some View {
        if count > 0 {
            Button("Batalkan pilihan", action: clear).disabled(busy)
        }
        Button("Tinjau pilihan…") {
            requested = true
            review()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(busy || count == 0)
        .focused($focused)
        .onChange(of: busy) { _, active in
            if !active && requested {
                requested = false
                focused = count > 0
            }
        }
    }
}
