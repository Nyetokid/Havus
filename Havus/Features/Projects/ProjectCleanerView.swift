import AppKit
import HavusCore
import SwiftUI

struct ProjectCleanerView: View {
    let model: ProjectCleanerModel
    @Environment(ExclusionStore.self) private var exclusions
    @State private var confirming = false

    var body: some View {
        content
            .toolbar {
                if let root = model.root, model.phase == .results || model.phase == .cleaning {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Pilih Folder…", action: chooseFolder).disabled(busy)
                        RescanButton(showsTitle: false) { model.scan(in: root) }.disabled(busy)
                    }
                }
            }
            .sheet(isPresented: $confirming) {
                SelectionReview(
                    title: Text("Pindahin folder pilihan ke Tong Sampah?"),
                    entries: model.selected.map { item in
                        .init(
                            id: item.id, name: item.kind.rawValue, detail: Format.path(item.project), bytes: item.size)
                    },
                    note: Text(
                        "Cek dulu perubahan manual di folder pilihan. Saat proyek dipakai lagi, kamu mungkin perlu mengunduh dependensi atau build ulang."
                    ),
                    confirm: Text("Pindahin ke Tong Sampah"), remove: model.clean)
            }
            .onChange(of: exclusions.list) { confirming = false }
            .onChange(of: model.selection) { confirming = false }
    }

    private var busy: Bool { model.phase != .results || confirming }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.message = String(localized: "Pilih folder proyek lokal di dalam folder home kamu.")
        if panel.runModal() == .OK, let folder = panel.url { model.scan(in: folder) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyState(
                symbol: SidebarItem.projects.symbol, title: Text("Cek sisa proyek lama"),
                message: Text(
                    "Pilih folder proyek atau kumpulan proyek di dalam folder home kamu. Havus mencari hasil build SwiftPM, Cargo, Next.js, dan dependensi npm sampai empat tingkat ke bawah."
                )
            ) {
                Button("Pilih Folder…", action: chooseFolder)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .scanning:
            ReviewProgress(page: .projects, tracker: model.tracker, cancel: model.cancel)
        case .results, .cleaning:
            results
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            RowList {
                SummaryHeader {
                    AvailabilityTitle(
                        found: model.items.count, available: model.items.filter(model.isSelectable).count,
                        bytes: model.availableSize)
                } caption: {
                    Text(verbatim: "")
                } notes: {
                    if let root = model.root {
                        Text(verbatim: Format.path(root))
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    if let summary = model.lastCleanup {
                        if summary.trashedCount > 0 {
                            Text("Masuk Tong Sampah: \(summary.trashedCount) (\(Format.bytes(summary.trashedBytes)))")
                        }
                        if summary.failedCount > 0 {
                            NoticeBanner(
                                tone: .warning, symbol: "exclamationmark.triangle",
                                message: Text("Ada folder yang dilewati. Pindai ulang buat mengecek perubahan proyek."))
                        }
                    }
                    if model.incomplete {
                        NoticeBanner(
                            tone: .warning, symbol: "lock.fill",
                            message: Text(
                                "Ada lokasi yang nggak bisa diperiksa. Pilih folder proyek lokal di dalam folder home, di luar Library dan folder tersembunyi."
                            ))
                    }
                    if model.items.isEmpty && model.lastCleanup == nil {
                        Button("Pilih Folder…", action: chooseFolder)
                    }
                    if model.items.contains(where: \.isRecent) {
                        Text("Folder dengan aktivitas dalam 7 hari terakhir nggak bisa dipilih.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            } content: {
                SkippedItems(issues: model.issues, selected: model.selection, retry: model.retry)
                ForEach(model.groups) { group in
                    HStack {
                        Text(verbatim: Format.path(group.id)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Format.bytes(group.bytes)).monospacedDigit()
                    }
                    .font(.headline)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.vertical, Design.Spacing.m)
                    ForEach(group.items) { row($0) }
                    Divider()
                }
            }
            .disabled(model.phase == .cleaning)
            if !model.items.isEmpty {
                ActionBar {
                    if model.phase == .cleaning {
                        CleanupProgress()
                    } else if model.selection.isEmpty {
                        Text("Belum ada yang dipilih").foregroundStyle(.secondary)
                    } else {
                        Text("\(model.selection.count) item dipilih · \(Format.bytes(model.selectedSize))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                } trailing: {
                    ReviewActions(
                        count: model.selection.count, busy: busy, clear: model.clearSelection
                    ) { confirming = true }
                }
            }
        }
    }

    private func row(_ item: ProjectScanner.Item) -> some View {
        let state: CheckState = model.selection.contains(item.id) ? .on : .off
        return HStack(spacing: Design.Spacing.m) {
            ReviewToggle(state: state, enabled: model.isSelectable(item), toggle: { model.toggle(item) }) {
                HStack(spacing: Design.Spacing.m) {
                    if model.isSelectable(item) { SelectionMark(state: state) } else { Image(systemName: "lock") }
                    VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                        Text(verbatim: item.kind.rawValue).font(Design.Typography.rowTitle)
                        Text(item.kind.detail).font(Design.Typography.rowDetail).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if item.isRecent { Tag(text: "Aktivitas baru") }
                    if model.skipped.contains(item.id) { Tag(text: "Pindai Lagi", tint: .orange) }
                    Text(Format.relativeDate(item.lastActivity)).font(.callout).foregroundStyle(.secondary)
                    Text(Format.bytes(item.size)).font(Design.Typography.amount).fixedSize()
                }
                .frame(minHeight: Design.Row.standard)
                .contentShape(Rectangle())
            }
            .help(Format.path(item.url))
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("Tampilkan \(item.kind.rawValue) di Finder")
            .help("Tampilkan di Finder")
        }
        .rowHighlight()
        .contextMenu {
            Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Masukin ke Pengecualian") { exclusions.add([item.url]) }
        }
    }
}

extension ProjectScanner.Kind {
    fileprivate var detail: LocalizedStringKey {
        switch self {
        case .npm: "Dependensi npm perlu dipasang ulang."
        case .next: "File sementara yang dibuat ulang oleh Next.js."
        case .swift: "Hasil kompilasi yang dibuat ulang oleh SwiftPM."
        case .cargo: "Hasil kompilasi yang dibuat ulang oleh Cargo."
        }
    }
}
