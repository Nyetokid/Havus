import HavusCore
import SwiftUI

struct JunkCleanerView: View {
    @Bindable var model: JunkCleanerModel
    let page: SidebarItem
    @State private var isConfirmingMoves = false
    @State private var isReviewingSelection = false
    @State private var isReviewingTrash = false
    @Environment(ExclusionStore.self) private var exclusions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let review = model.phase == .results ? model.review : JunkCleanerModel.Review()
        PhaseContent(key: stateKey) {
            content(review)
        }
        .toolbar {
            if model.phase != .idle {
                ToolbarItem(placement: .primaryAction) {
                    RescanButton { model.scan() }
                        .disabled(model.isBusy)
                }
            }
        }
        .confirmationDialog(
            Text("Bersihin \(review.count) item?"), isPresented: $isConfirmingMoves, titleVisibility: .visible
        ) {
            Button("Bersihin \(Format.bytes(review.bytes))", role: .destructive) { model.clean() }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Semuanya dipindah ke Tong Sampah, jadi masih bisa dibalikin kalau kamu berubah pikiran.")
        }
        .sheet(isPresented: $isReviewingSelection) {
            TrashReview(items: model.selectedItems, review: model.review, remove: model.clean)
        }
        .sheet(isPresented: $isReviewingTrash) {
            EmptyTrashReview(model: model)
        }
        .onChange(of: exclusions.list) {
            isReviewingSelection = false
            isReviewingTrash = false
            isConfirmingMoves = false
        }
    }

    /// The state on screen, without its counters, so progress updates don't restart the crossfade.
    private var stateKey: String {
        switch model.phase {
        case .idle: "idle"
        case .scanning: "scanning"
        case .results, .cleaning: model.visibleResults.isEmpty && model.lastCleanup == nil ? "clean" : "results"
        }
    }

    @ViewBuilder
    private func content(_ review: JunkCleanerModel.Review) -> some View {
        switch model.phase {
        case .idle:
            EmptyState(
                symbol: page.symbol,
                title: Text(model.group == .system ? "Siap bersih-bersih?" : "Bersihin sisa ngoding?"),
                message: Text(
                    model.group == .system
                        ? "Havus bakal ngecek cache, log, dan file sisa yang aman dibuang. Kamu tetap bisa milih mana yang mau dihapus."
                        : "Havus bakal ngecek DerivedData Xcode, cache simulator, sampai cache npm, Homebrew, dan Cargo."
                )
            ) {
                Button("Pindai Sekarang") { model.scan() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }

        case .scanning(let finished, let total):
            ScanProgress(
                symbol: page.symbol,
                title: Text("Lagi nyari sampah…"),
                fraction: Double(finished) / Double(max(total, 1)),
                detail: Text("Lokasi \(finished) dari \(total)"),
                cancel: { model.cancel() }
            )

        case .results where model.visibleResults.isEmpty && model.lastCleanup == nil:
            EmptyState(
                symbol: "checkmark.seal",
                title: Text("Bersih kinclong!"),
                message: Text("Nggak ada sampah yang ketemu di sini.")
            ) {
                Button("Pindai Lagi") { model.scan() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }

        case .results, .cleaning:
            results(review)
        }
    }

    private func results(_ review: JunkCleanerModel.Review) -> some View {
        VStack(spacing: 0) {
            RowList {
                SummaryHeader {
                    if model.visibleResults.isEmpty {
                        Text("Beres!")
                    } else if !model.hasItems && model.isIncomplete {
                        Text("Belum lengkap")
                    } else if model.totalSize == 0 {
                        Text("Isi Tong Sampah")
                    } else {
                        RollingSize(bytes: model.totalSize)
                    }
                } caption: {
                    if model.visibleResults.isEmpty { return Text("Nggak ada sampah yang ketemu di sini.") }
                    return model.hasItems ? Text("bisa dibersihin") : Text(verbatim: "")
                } notes: {
                    if let summary = model.lastCleanup {
                        CleanupNotice(
                            summary: summary, onEmptyTrash: { isReviewingTrash = true },
                            dismiss: { model.lastCleanup = nil })
                    }
                    if model.isIncomplete { LockedNotice() }
                }
            } content: {
                ForEach(Array(model.visibleResults.enumerated()), id: \.element.id) { index, result in
                    if index > 0 {
                        RowDivider(inset: Design.Column.checkbox + Design.Spacing.m)
                    }
                    JunkResultRow(result: result, model: model, isExpanded: isExpanded(result.id))
                }
            }
            .scrollPosition(id: $model.topRow, anchor: .top)
            .disabled(model.isBusy)
            if model.isBusy || model.hasItems {
                ActionBar {
                    if model.isBusy {
                        CleanupProgress()
                    } else {
                        Text(
                            review.count == 0
                                ? "Belum ada yang dipilih"
                                : "\(review.count) item dipilih · \(Format.bytes(review.bytes))"
                        )
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : Design.Motion.quick, value: review.bytes)
                    }
                } trailing: {
                    if review.count > 0 && !model.isBusy {
                        Button("Batalkan pilihan") { model.selection.removeAll() }
                    }
                    Button(review.permanentCount > 0 ? "Tinjau pilihan…" : "Bersihin") {
                        if review.permanentCount > 0 {
                            isReviewingSelection = true
                        } else {
                            isConfirmingMoves = true
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isBusy || review.count == 0)
                }
            }
        }
    }

    private func isExpanded(_ id: JunkRule.ID) -> Binding<Bool> {
        Binding(
            get: { model.expanded.contains(id) },
            set: { isOn in
                if isOn {
                    model.expanded.insert(id)
                } else {
                    model.expanded.remove(id)
                }
            })
    }
}

/// The shortcut needs its own fresh snapshot, independent of the junk page's current selection.
private struct EmptyTrashReview: View {
    let model: JunkCleanerModel
    @Environment(\.dismiss) private var dismiss
    @State private var trash: JunkScanResult?

    var body: some View {
        Group {
            if let trash {
                let count = trash.items.reduce(0) { $0 + $1.removalTargets.count }
                TrashReview(
                    items: trash.items, review: .init(count: count, permanentCount: count, bytes: trash.totalSize)
                ) { model.emptyTrash(trash) }
            } else {
                VStack(spacing: Design.Spacing.l) {
                    ProgressView("Lagi dipindai…")
                    Button("Batal") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding(Design.Spacing.xl)
                .frame(width: 510)
                .task {
                    trash = await model.scanTrashForReview()
                    if trash == nil && !Task.isCancelled { dismiss() }
                }
            }
        }
    }
}

/// Put irreversible actions first, even when the selection also contains ordinary junk.
private struct TrashReview: View {
    let items: [JunkItem]
    let review: JunkCleanerModel.Review
    let remove: () -> Void

    var body: some View {
        SelectionReview(
            title: review.onlyPermanent
                ? Text("Hapus permanen \(review.count) item?") : Text("Bersihin \(review.count) item?"),
            entries: entries,
            note: review.onlyPermanent
                ? Text("Item yang dipilih di Tong Sampah bakal dihapus permanen dan nggak bisa dibalikin.")
                : Text(
                    "Dihapus permanen dan nggak bisa dibalikin: \(review.permanentCount).\nDipindah ke Tong Sampah: \(review.count - review.permanentCount)."
                ),
            confirm: review.onlyPermanent ? Text("Hapus permanen") : Text("Bersihin \(Format.bytes(review.bytes))"),
            remove: remove)
    }

    private var entries: [SelectionReview.Entry] {
        let permanent = String(localized: "Bakal dihapus permanen")
        let moved = String(localized: "Bakal dipindah ke Tong Sampah")
        let ordered = items.filter { $0.ruleID == .trash } + items.filter { $0.ruleID != .trash }
        return ordered.flatMap { item in
            item.removalTargets.map { url in
                SelectionReview.Entry(
                    id: url, name: url.lastPathComponent, detail: item.ruleID == .trash ? permanent : moved,
                    bytes: item.size(of: [url]))
            }
        }
    }
}

/// One banner for every location macOS kept Havus out of, instead of a button on each of their rows.
private struct LockedNotice: View {
    @Environment(PermissionCenter.self) private var permissions

    var body: some View {
        NoticeBanner(
            tone: .warning, symbol: "lock.fill",
            message: Text("Pemindaian belum lengkap. Item yang nggak bisa dibaca dilewati.")
        ) {
            if !permissions.hasFullDiskAccess {
                Button("Akses Disk Penuh") { permissions.openFullDiskAccessSettings() }
            }
        }
    }
}

/// A rule's row: everything it found in one line, and its items below when it's opened.
private struct JunkResultRow: View {
    let result: JunkScanResult
    let model: JunkCleanerModel
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !result.isComplete && result.items.isEmpty {
            LockedRow(rule: result.rule)
        } else if result.rule.strategy == .wholeContents, let item = result.items.first {
            let state: CheckState = model.selection.contains(item.id) ? .on : .off
            header(state: state, canExpand: false) { model.toggle(item) }
                .selectableRow(state) { model.toggle(item) }
                .contextMenu {
                    // Everything the row would remove, selected in its folder.
                    Button("Tampilkan di Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(item.removalTargets)
                    }
                }
        } else {
            let state = model.selectionState(of: result)
            header(state: state, canExpand: true) { model.toggleAll(in: result) }
                .rowHighlight()
                .onTapGesture { toggleExpanded() }
                .selectableGroupLabel(state) { model.toggleAll(in: result) }
                .accessibilityAction { toggleExpanded() }
                .accessibilityHint(isExpanded ? "Tutup daftarnya" : "Buka daftarnya")
            if isExpanded {
                ForEach(result.items) { item in
                    JunkItemRow(item: item, isSelected: model.selection.contains(item.id)) { model.toggle(item) }
                        .id(item.url)
                        .transition(.opacity)
                }
                .padding(.bottom, Design.Spacing.s)
            }
        }
    }

    private func toggleExpanded() {
        withAnimation(reduceMotion ? nil : Design.Motion.quick) { isExpanded.toggle() }
    }

    private func header(state: CheckState, canExpand: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: Design.Spacing.m) {
            SelectionBox(state: state, action: toggle)
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                HStack(spacing: Design.Spacing.s) {
                    Text(result.rule.id.title)
                        .font(Design.Typography.rowTitle)
                    if !result.isComplete { Tag(text: "Belum lengkap", tint: .orange) }
                    if result.rule.removal == .deletePermanently {
                        Tag(text: "Permanen", tint: .red)
                    } else if result.rule.safety == .review {
                        Tag(text: "Cek dulu", tint: .orange)
                    }
                }
                Text(result.rule.id.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Design.Spacing.m)
            Text(Format.bytes(result.totalSize))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: Design.Column.size, alignment: .trailing)
            RowChevron(direction: isExpanded ? .down : .right)
                .opacity(canExpand ? 1 : 0)
        }
        .padding(.vertical, Design.Spacing.s)
        .frame(minHeight: Design.Row.standard)
        .id(result.rule.location(in: .homeDirectory))
    }
}

/// One item of a rule, under its row when the row is opened. Lines up with the row's name.
private struct JunkItemRow: View {
    let item: JunkItem
    let isSelected: Bool
    let toggle: () -> Void
    @Environment(ExclusionStore.self) private var exclusions

    var body: some View {
        HStack(spacing: Design.Spacing.m) {
            SelectionBox(state: isSelected ? .on : .off, action: toggle)
            Text(item.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(Format.path(item.url))
            if item.isInUse {
                Tag(text: "Lagi dipakai")
            }
            Spacer(minLength: Design.Spacing.m)
            Text(Format.bytes(item.size))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: Design.Column.size, alignment: .trailing)
            Color.clear
                .frame(width: Design.Column.chevron, height: 1)
        }
        .font(.callout)
        .padding(.leading, Design.Column.checkbox + Design.Spacing.m)
        .padding(.vertical, Design.Spacing.xs)
        .selectableRow(isSelected ? .on : .off, toggle: toggle)
        .contextMenu {
            Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("Masukin ke Pengecualian") { exclusions.add([item.url]) }
        }
    }
}

/// A location macOS kept Havus out of. The banner above the list has the button to the setting.
private struct LockedRow: View {
    let rule: JunkRule

    var body: some View {
        HStack(spacing: Design.Spacing.m) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.secondary)
                .frame(width: Design.Column.checkbox, height: Design.Column.checkbox)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                Text(rule.id.title)
                    .font(Design.Typography.rowTitle)
                    .foregroundStyle(.secondary)
                Text("Nggak kebaca")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Design.Spacing.m)
        }
        .padding(.vertical, Design.Spacing.s)
        .frame(minHeight: Design.Row.standard)
        .accessibilityElement(children: .combine)
    }
}
