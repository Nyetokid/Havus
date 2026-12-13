import AppKit
import HavusCore
import SwiftUI

struct InstallerView: View {
    @Bindable var model: InstallerModel
    @Environment(ExclusionStore.self) private var exclusions
    @State private var confirming = false

    var body: some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Picker("Umur minimal", selection: Binding(get: { model.age }, set: { model.setAge($0) })) {
                        ForEach(InstallerModel.Age.allCases, id: \.self) { age in
                            Text(age.label).tag(age)
                        }
                    }
                    .help("Dihitung dari tanggal terbaru saat file dibuat, ditambahkan ke Unduhan, atau diubah.")
                    .disabled(model.phase == .scanning || model.phase == .cleaning || confirming)
                    if model.phase == .results || model.phase == .cleaning {
                        RescanButton(showsTitle: false) { model.scan() }
                            .disabled(model.phase != .results || confirming)
                    }
                }
            }
            .sheet(isPresented: $confirming) {
                SelectionReview(
                    title: Text("Pindahin \(model.selection.count) file ke Tong Sampah?"),
                    entries: model.selected.map { item in
                        .init(
                            id: item.url, name: item.url.lastPathComponent,
                            detail: Format.path(item.url.deletingLastPathComponent()), bytes: item.size)
                    },
                    note: Text(
                        "Cek dulu isinya, terutama file DMG yang bisa berisi data pribadi. Cuma file yang kamu pilih yang masuk Tong Sampah."
                    ),
                    confirm: Text("Pindahin ke Tong Sampah"), remove: model.clean)
            }
            .onChange(of: exclusions.list) { confirming = false }
            .onChange(of: model.selection) { confirming = false }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyState(
                symbol: SidebarItem.installers.symbol, title: Text("Masih butuh installer lama?"),
                message: Text(
                    "Havus cuma ngecek file langsung di folder Unduhan, bukan di subfolder. Belum tentu semuanya installer, jadi cek dulu sebelum memilih."
                )
            ) {
                Button("Pindai Sekarang") { model.scan() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .scanning:
            ScanProgress(symbol: SidebarItem.installers.symbol, title: Text("Lagi dipindai…"), cancel: model.cancel)
        case .results, .cleaning:
            results
        }
    }

    private var results: some View {
        let items = model.visible
        return VStack(spacing: 0) {
            RowList {
                SummaryHeader {
                    AvailabilityTitle(
                        found: model.items.count, available: items.filter(model.isSelectable).count,
                        bytes: model.availableSize)
                } caption: {
                    Text(verbatim: "")
                } notes: {
                    if let summary = model.lastCleanup {
                        if summary.trashedCount > 0 {
                            NoticeBanner(
                                tone: .success, symbol: "checkmark",
                                message: Text(
                                    "\(summary.trashedCount) file (\(Format.bytes(summary.trashedBytes))) udah dipindah ke Tong Sampah."
                                ))
                        }
                        if summary.failedCount > 0 {
                            NoticeBanner(
                                tone: .warning, symbol: "exclamationmark.triangle",
                                message: Text(
                                    "Ada file yang dilewati. Pindai ulang kalau file berubah atau masih dipakai."))
                        }
                    }
                    if model.incomplete {
                        NoticeBanner(
                            tone: .warning, symbol: "lock.fill",
                            message: Text("Unduhan nggak bisa dibaca sepenuhnya. Cek akses Havus ke folder Unduhan."))
                    }
                    if items.count < model.items.count {
                        Button("Tampilkan semua umur") { model.setAge(.all) }
                    }
                    if items.contains(where: { $0.availability != .available }) {
                        ImageAvailabilityNote(
                            attached: items.contains { $0.availability == .attached },
                            unknown: items.contains { $0.availability == .unknown }, rescan: { model.scan() })
                    }
                }
            } content: {
                let visibleIDs = Set(items.map(\.id))
                SkippedItems(
                    issues: model.issues.filter { visibleIDs.contains($0.key) },
                    selected: model.selection, retry: model.retry)
                ForEach(items) { item in
                    row(item)
                    if item.id != items.last?.id { Divider() }
                }
            }
            .disabled(model.phase == .cleaning)
            if !items.isEmpty {
                ActionBar {
                    if model.phase == .cleaning {
                        CleanupProgress()
                    } else if model.selection.isEmpty {
                        Text("Belum ada yang dipilih").foregroundStyle(.secondary)
                    } else {
                        Text("\(model.selection.count) file dipilih · \(Format.bytes(model.selectedSize))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                } trailing: {
                    ReviewActions(
                        count: model.selection.count, busy: model.phase == .cleaning || confirming,
                        clear: model.clearSelection
                    ) { confirming = true }
                }
            }
        }
    }

    private func row(_ item: InstallerScanner.Item) -> some View {
        let state: CheckState = model.selection.contains(item.id) ? .on : .off
        return HStack(spacing: Design.Spacing.m) {
            ReviewToggle(state: state, enabled: model.isSelectable(item), toggle: { model.toggle(item) }) {
                HStack(spacing: Design.Spacing.m) {
                    if model.isSelectable(item) { SelectionMark(state: state) } else { Image(systemName: "lock") }
                    VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                        Text(verbatim: item.url.lastPathComponent)
                            .font(Design.Typography.rowTitle).lineLimit(1).truncationMode(.middle)
                        Text("Ditambah atau diubah \(Format.relativeDate(item.lastChange))")
                            .font(Design.Typography.rowDetail).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if model.skipped.contains(item.id) { Tag(text: "Pindai Lagi", tint: .orange) }
                    if item.availability == .attached { Tag(text: "Lagi dipakai") }
                    if item.availability == .unknown { Tag(text: "Status nggak diketahui", tint: .orange) }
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
            .accessibilityLabel("Tampilkan \(item.url.lastPathComponent) di Finder")
            .help("Tampilkan di Finder")
        }
        .rowHighlight()
        .contextMenu {
            Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Masukin ke Pengecualian") { exclusions.add([item.url]) }
        }
    }
}

extension InstallerModel.Age {
    fileprivate var label: LocalizedStringKey {
        switch self {
        case .all: "Semua umur"
        case .week: "Minimal 7 hari"
        case .month: "Minimal 30 hari"
        case .quarter: "Minimal 90 hari"
        }
    }
}
