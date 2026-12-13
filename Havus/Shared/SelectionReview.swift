import SwiftUI

/// The review is a confirmation, not a second selection. Its caller supplies only currently eligible items.
struct SelectionReview: View {
    struct Entry: Identifiable {
        let id: URL
        let name: String
        let detail: String
        let bytes: Int64
    }

    let title: Text
    let entries: [Entry]
    let note: Text
    let confirm: Text
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.l) {
            title.font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        HStack(spacing: Design.Spacing.m) {
                            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                                Text(verbatim: entry.name).font(Design.Typography.rowTitle)
                                Text(verbatim: entry.detail).font(Design.Typography.rowDetail).foregroundStyle(
                                    .secondary)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(Format.bytes(entry.bytes)).font(Design.Typography.amount).fixedSize()
                        }
                        .frame(minHeight: Design.Row.standard)
                        .accessibilityElement(children: .combine)
                        .help(Format.path(entry.id))
                        if entry.id != entries.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, Design.Spacing.l)
            }
            .frame(height: min(CGFloat(max(entries.count, 1)) * (Design.Row.standard + 1), 260))
            .card(padding: 0)
            note.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Batal") { dismiss() }.keyboardShortcut(.cancelAction)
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
        .onChange(of: entries.isEmpty) { _, empty in if empty { dismiss() } }
    }
}

struct ReviewActions: View {
    let count: Int
    let busy: Bool
    let clear: () -> Void
    let review: () -> Void

    var body: some View {
        if count > 0 {
            Button("Batalkan pilihan", action: clear).disabled(busy)
        }
        Button("Tinjau pilihan…", action: review)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(busy || count == 0)
    }
}
