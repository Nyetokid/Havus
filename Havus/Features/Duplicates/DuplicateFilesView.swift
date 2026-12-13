import AppKit
import HavusCore
import QuickLook
import SwiftUI

struct DuplicateFilesView: View {
    let model: DuplicateFilesModel
    @Environment(ExclusionStore.self) private var exclusions
    @State private var confirming = false
    @State private var previewURL: URL?
    @State private var previewGroup: [URL] = []

    var body: some View {
        content
            .toolbar {
                if model.phase == .results || model.phase == .cleaning {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Pilih Folder…", action: chooseFolders).disabled(busy)
                        RescanButton(showsTitle: false) { model.scan(in: model.roots) }.disabled(busy)
                    }
                }
            }
            .quickLookPreview($previewURL, in: previewGroup)
            .onChange(of: model.selection) { confirming = false }
            .onChange(of: exclusions.list) {
                confirming = false
                previewURL = nil
                previewGroup = []
            }
            .sheet(isPresented: $confirming) {
                SelectionReview(
                    title: Text("Pindahin \(model.selection.count) file ke Tong Sampah?"),
                    entries: model.reviewEntries,
                    note: Text(
                        "Havus membandingkan ulang tiap file dengan salinan yang disimpan. Kalau salah satunya berubah atau hilang, file dilewati."
                    ),
                    confirm: Text("Pindahin ke Tong Sampah"), remove: model.clean)
            }
    }

    private var busy: Bool { model.phase != .results || confirming || previewURL != nil }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.message = String(localized: "Pilih satu atau beberapa folder lokal di dalam folder home kamu.")
        if panel.runModal() == .OK { model.scan(in: panel.urls) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyState(
                symbol: SidebarItem.duplicates.symbol, title: Text("Cari file kembar"),
                message: Text(
                    "Pilih folder yang mau dibandingkan. Havus mengecek isi file di Mac ini dan melewati file tersembunyi, paket aplikasi, serta folder Git. Nggak ada yang dipilih otomatis."
                )
            ) {
                Button("Pilih Folder…", action: chooseFolders)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .scanning:
            ReviewProgress(page: .duplicates, tracker: model.tracker, cancel: model.cancel)
        case .results, .cleaning:
            results
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            RowList {
                VStack(alignment: .leading, spacing: Design.Spacing.s) {
                    Text("Kelompok: \(model.groups.count)")
                        .font(Design.Typography.metric).accessibilityAddTraits(.isHeader)
                    let folders = model.roots.map(Format.path).joined(separator: " · ")
                    Text(verbatim: folders).lineLimit(1).truncationMode(.middle).help(folders)
                        .font(.callout).foregroundStyle(.secondary)
                    if let summary = model.lastCleanup {
                        if summary.trashedCount > 0 {
                            Text("Masuk Tong Sampah: \(summary.trashedCount) (\(Format.bytes(summary.trashedBytes)))")
                        }
                        if summary.failedCount > 0 {
                            NoticeBanner(
                                tone: .warning, symbol: "exclamationmark.triangle",
                                message: Text("Beberapa file dilewati. Pindai ulang untuk memeriksa salinannya."))
                        }
                    }
                    if model.incomplete {
                        NoticeBanner(
                            tone: .warning, symbol: "lock.fill",
                            message: Text(
                                "Ada file atau folder yang nggak bisa dibandingkan. Pilih folder lokal di dalam folder home, di luar Library dan Aplikasi."
                            ))
                    }
                    if !model.groups.isEmpty {
                        Text(
                            "Centang salinan yang mau dipindahkan. Untuk mengganti yang disimpan, batalkan satu pilihan dulu. Ukuran file belum tentu sama dengan ruang yang bisa dikosongkan."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    } else if !model.incomplete && model.lastCleanup == nil {
                        Text("Nggak ada file kembar yang ketemu.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Design.pageMargin)
            } content: {
                SkippedItems(issues: model.issues, selected: model.selection, retry: model.retry)
                ForEach(model.groups) { group in
                    copies(group)
                    Divider()
                }
            }
            .disabled(model.phase == .cleaning)
            if !model.groups.isEmpty {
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
                    ReviewActions(count: model.selection.count, busy: busy, clear: model.clearSelection) {
                        confirming = true
                    }
                }
            }
        }
    }

    private func copies(_ group: DuplicateScanner.Group) -> some View {
        let unselected = group.files.filter { !model.selection.contains($0.id) }
        let names = DuplicateFilesModel.labels(for: group.files.map(\.url))
        return LazyVStack(alignment: .leading, spacing: Design.Spacing.xs) {
            HStack {
                Text("\(Format.bytes(group.size)) per file").font(.headline)
                if group.files.contains(where: \.mayShareBlocks) { Tag(text: "Salinan bisa berbagi ruang (APFS)") }
                Spacer()
                Text("Salinan: \(group.files.count)").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(group.files) { file in
                let selected = model.selection.contains(file.id)
                let last = !selected && unselected.count == 1
                HStack(spacing: Design.Spacing.m) {
                    let label = HStack(spacing: Design.Spacing.m) {
                        SelectionMark(state: selected ? .on : .off)
                        VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                            Text(verbatim: names[file.id] ?? file.url.lastPathComponent)
                                .font(Design.Typography.rowTitle).fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: Format.path(file.url.deletingLastPathComponent()))
                                .font(Design.Typography.rowDetail).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        if last { Tag(text: "Tetap disimpan", tint: .accentColor) }
                    }
                    .frame(minHeight: Design.Row.standard)
                    .contentShape(Rectangle())
                    .help(Format.path(file.url))
                    if last {
                        label.accessibilityElement(children: .combine)
                    } else {
                        Button {
                            model.toggle(file, in: group)
                        } label: {
                            label
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isToggle)
                        .accessibilityValue((selected ? CheckState.on : .off).accessibilityValue)
                    }
                    Button {
                        previewGroup = group.files.map(\.url)
                        previewURL = file.url
                    } label: {
                        Image(systemName: "eye")
                    }
                    .accessibilityLabel("Lihat sekilas \(file.url.lastPathComponent)")
                    .help("Lihat Sekilas")
                }
                .rowHighlight()
                .contextMenu {
                    Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                    Button("Masukin ke Pengecualian") { exclusions.add([file.url]) }
                }
            }
        }
        .padding(.vertical, Design.Spacing.m)
    }
}
