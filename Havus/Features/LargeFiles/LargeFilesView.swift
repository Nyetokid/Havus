import HavusCore
import QuickLook
import SwiftUI

struct LargeFilesView: View {
    @Bindable var model: LargeFilesModel
    @Environment(PermissionCenter.self) private var permissions
    @State private var isConfirming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PhaseContent(key: stateKey) {
            content
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Ukuran minimal", selection: $model.filters.minimumSize) {
                    ForEach(LargeFilesModel.MinimumSize.allCases) { size in
                        Text("Minimal \(size.label)").tag(size)
                    }
                }
                .help("Ukuran minimal")
                .disabled(model.phase == .removing)
                Picker("Terakhir dibuka", selection: $model.filters.lastOpened) {
                    ForEach(LargeFilesModel.LastOpened.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .help("Terakhir dibuka")
                .disabled(model.phase == .removing)
                if model.phase != .idle {
                    RescanButton(title: "Cari Ulang", showsTitle: false) { model.search() }
                        .disabled(model.phase == .searching || model.phase == .removing)
                }
            }
        }
        .onChange(of: model.filters) { model.filtersChanged() }
        .onChange(of: model.selection) { isConfirming = false }
        .sheet(isPresented: $isConfirming) {
            SelectionReview(
                title: Text("Pindahin \(model.selection.count) file ke Tong Sampah?"),
                entries: model.selectedFiles.map { file in
                    .init(
                        id: file.url, name: file.url.lastPathComponent,
                        detail: Format.path(file.url.deletingLastPathComponent()), bytes: file.size)
                },
                note: Text("File masih bisa dibalikin dari Tong Sampah sampai kamu ngosonginnya."),
                confirm: Text("Pindahin ke Tong Sampah"), remove: model.moveSelectionToTrash)
        }
    }

    /// The state on screen. Removing keeps the list, so it's the same state as results.
    private var stateKey: String {
        switch model.phase {
        case .idle: "idle"
        case .searching: model.files.isEmpty ? "searching" : "results"
        case .results, .removing: model.files.isEmpty ? "none" : "results"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyState(
                symbol: SidebarItem.largeFiles.symbol,
                title: Text("Cari file yang makan tempat"),
                message: Text(
                    "Havus pakai index Spotlight buat nyari file gede di folder kamu (di luar Library). Nggak ada yang dihapus tanpa persetujuan kamu."
                ),
                note: permissions.hasFullDiskAccess ? nil : FullDiskAccessNote.text
            ) {
                if permissions.hasFullDiskAccess {
                    Button("Cari Sekarang") { model.search() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cari tanpa akses penuh") { model.search() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("Buka Pengaturan") { permissions.openFullDiskAccessSettings() }
                }
            }

        case .searching where model.files.isEmpty:
            ScanProgress(
                symbol: SidebarItem.largeFiles.symbol,
                title: Text("Lagi nyari file gede…"),
                cancel: { model.cancel() }
            )

        case .results, .removing, .searching:
            if model.files.isEmpty, let removal = model.lastRemoval, removal.count > 0 {
                EmptyState(
                    symbol: "checkmark.seal", title: Text("Beres!"),
                    message: Text(
                        "\(removal.count) file (\(Format.bytes(removal.bytes))) udah dipindah ke Tong Sampah."))
            } else if model.files.isEmpty {
                EmptyState(
                    symbol: "checkmark.seal", title: Text("Nggak ada yang cocok"),
                    message: Text("Coba turunin ukuran minimal, atau cari juga file yang masih sering dibuka."),
                    note: model.skippedMediaLibraries && !permissions.hasFullDiskAccess
                        ? Text("Pustaka Foto dan Musik nggak ikut dicari, karena Akses Disk Penuh belum nyala.") : nil)
            } else {
                results
            }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            LargeFileList(model: model) { isConfirming = true }
                .disabled(model.phase != .results)
            ActionBar {
                if model.phase == .removing {
                    CleanupProgress()
                } else if model.phase == .searching {
                    ProgressView().controlSize(.small)
                    Text("Lagi nyari file gede… Daftar ini masih hasil sebelumnya.").foregroundStyle(.secondary)
                } else {
                    let selectedSize = model.selectedSize
                    Text(
                        model.selection.isEmpty
                            ? "Belum ada yang dipilih"
                            : "\(model.selection.count) file dipilih · \(Format.bytes(selectedSize))"
                    )
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : Design.Motion.quick, value: selectedSize)
                }
            } trailing: {
                if model.phase == .searching {
                    Button("Batal") { model.cancel() }.keyboardShortcut(.cancelAction)
                } else {
                    ReviewActions(
                        count: model.selection.count, busy: model.phase != .results || isConfirming,
                        clear: model.clearSelection
                    ) {
                        isConfirming = true
                    }
                }
            }
        }
    }
}

/// Moving the cursor and previewing a file never mark it for removal.
private struct LargeFileList: View {
    @Bindable var model: LargeFilesModel
    let review: () -> Void
    @Environment(ExclusionStore.self) private var exclusions
    @Environment(PermissionCenter.self) private var permissions
    /// The file Quick Look shows, if it's open.
    @State private var previewURL: URL?
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            RowList {
                SummaryHeader {
                    RollingSize(bytes: model.totalSize)
                } caption: {
                    Text("di \(model.files.count) file")
                } notes: {
                    if let removal = model.lastRemoval {
                        RemovalNotice(removal: removal)
                    }
                    if model.files.contains(where: { $0.availability != .available }) {
                        ImageAvailabilityNote(
                            attached: model.files.contains { $0.availability == .attached },
                            unknown: model.files.contains { $0.availability == .unknown }, rescan: model.search)
                    }
                    if model.skippedMediaLibraries, !permissions.hasFullDiskAccess {
                        NoticeBanner(
                            tone: .warning, symbol: "lock.fill",
                            message: Text(
                                "Pustaka Foto dan Musik nggak ikut dicari, karena Akses Disk Penuh belum nyala.")
                        ) {
                            Button("Buka Pengaturan") { permissions.openFullDiskAccessSettings() }
                        }
                    }
                    Label(
                        "Pakai tombol panah buat pindah, Spasi buat lihat, dan Return buat pilih atau batal pilih. Tekan ⌘Return buat meninjau pilihan.",
                        systemImage: "keyboard"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            } content: {
                SkippedItems(issues: model.issues, selected: model.selection, retry: model.retry)
                ForEach(model.files) { file in
                    LargeFileRow(
                        file: file, isSelected: model.selection.contains(file.id),
                        skipped: model.skipped.contains(file.id)
                    ) {
                        model.toggle(file)
                    }
                    .overlay(alignment: .top) {
                        if file.id != model.files.first?.id {
                            RowDivider(inset: Design.Column.checkbox + Design.Column.icon + 2 * Design.Spacing.m)
                        }
                    }
                    .rowHighlight(model.highlightedFile?.id == file.id)
                    .overlay {
                        if isFocused && model.highlightedFile?.id == file.id {
                            RoundedRectangle(cornerRadius: Design.Radius.row, style: .continuous)
                                .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                                .padding(.horizontal, -Design.Spacing.s)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .onTapGesture {
                        model.highlight(file)
                        isFocused = true
                    }
                    .accessibilityAction(named: "Lihat Sekilas") { preview(file) }
                    .accessibilityAction(named: "Tampilkan di Finder") { model.reveal(file) }
                    .contextMenu {
                        Button("Lihat Sekilas") { preview(file) }
                        Button("Tampilkan di Finder") { model.reveal(file) }
                        Button("Buka") { model.open(file) }
                        Divider()
                        Button("Masukin ke Pengecualian") { exclusions.add([file.url]) }
                    }
                    .id(file.id)
                }
            }
            .scrollPosition(id: $model.topFile, anchor: .top)
            .focusable(true, interactions: .edit)
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if focused && model.highlightedFile == nil { model.moveHighlight(by: 0) }
            }
            .onKeyPress(.space, phases: .down) { press in
                guard isFocused, model.phase == .results, press.modifiers.isEmpty, let file = model.highlightedFile
                else { return .ignored }
                preview(file)
                return .handled
            }
            .onKeyPress(.return, phases: .down) { press in
                guard isFocused, model.phase == .results, previewURL == nil else { return .ignored }
                if press.modifiers == .command, !model.selection.isEmpty {
                    review()
                } else if press.modifiers.isEmpty, let file = model.highlightedFile {
                    model.toggle(file)
                } else {
                    return .ignored
                }
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                // Leave modified arrows to macOS and assistive technologies such as VoiceOver.
                guard isFocused, model.phase == .results, previewURL == nil,
                    press.modifiers.intersection([.control, .option, .command, .shift]).isEmpty
                else { return .ignored }
                model.moveHighlight(by: press.key == .downArrow ? 1 : -1)
                return .handled
            }
            .onChange(of: model.highlightedFile) { _, file in
                guard let file else {
                    previewURL = nil
                    return
                }
                withAnimation(reduceMotion ? nil : Design.Motion.quick) { proxy.scrollTo(file.id) }
            }
        }
        .quickLookPreview($previewURL, in: model.results.urls)
        // Follow Quick Look's arrow keys without changing the checkboxes.
        .onChange(of: previewURL) { _, url in
            if let url, let file = model.results[url] { model.highlight(file) }
        }
    }

    private func preview(_ file: LargeFile) {
        model.highlight(file)
        previewURL = file.url
    }
}

/// What the last move to the Trash did, above the list.
private struct RemovalNotice: View {
    let removal: RemovalSummary

    var body: some View {
        if removal.count > 0 {
            Text("Masuk Tong Sampah: \(removal.count) (\(Format.bytes(removal.bytes)))")
        }
        if removal.failedCount > 0 {
            Label("Dilewati: \(removal.failedCount)", systemImage: "exclamationmark.triangle")
        }
    }
}

private struct LargeFileRow: View {
    let file: LargeFile
    let isSelected: Bool
    let skipped: Bool
    let toggle: () -> Void

    var body: some View {
        if skipped || file.availability != .available {
            row.accessibilityElement(children: .combine)
        } else {
            row.selectableRow(isSelected ? .on : .off, toggle: toggle)
        }
    }

    private var row: some View {
        HStack(spacing: Design.Spacing.m) {
            if skipped || file.availability != .available {
                Image(systemName: "lock").frame(width: Design.Column.checkbox).accessibilityHidden(true)
            } else {
                SelectionBox(state: isSelected ? .on : .off, action: toggle)
            }
            FileIcon(url: file.url)
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                Text(file.url.lastPathComponent)
                    .font(Design.Typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Format.path(file.url.deletingLastPathComponent()))
                    .font(Design.Typography.rowDetail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Design.Spacing.m)
            Group {
                if skipped {
                    Text("Pindai Lagi")
                } else if file.availability == .attached {
                    Text("Lagi dipakai")
                } else if file.availability == .unknown {
                    Text("Status nggak diketahui")
                } else {
                    lastUsed
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Text(Format.bytes(file.size))
                .font(Design.Typography.amount)
                .frame(minWidth: Design.Column.size, alignment: .trailing)
        }
        .frame(minHeight: Design.Row.standard)
    }

    private var lastUsed: Text {
        if let date = file.lastOpened {
            Text("Dibuka \(Format.relativeDate(date))")
        } else if let date = file.modified {
            Text("Diubah \(Format.relativeDate(date))")
        } else {
            Text(verbatim: "–")
        }
    }
}

extension LargeFilesModel.LastOpened {
    /// Shown in the toolbar, so it says what the filter keeps.
    var label: LocalizedStringKey {
        switch self {
        case .any: "Dibuka kapan aja"
        case .threeMonths: "Nggak dibuka 3 bulan"
        case .sixMonths: "Nggak dibuka 6 bulan"
        case .oneYear: "Nggak dibuka setahun"
        }
    }
}
