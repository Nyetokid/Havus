import HavusCore
import SwiftUI

struct OverviewView: View {
    let tools: OverviewTools
    let open: (SidebarItem) -> Void
    @State private var disk: DiskSpace?
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Spacing.l) {
                UpdateBanner()
                DiskHero(disk: disk, tools: tools) {
                    tools.diskUsage.display = .insights
                    open(.diskUsage)
                }
                .id(SidebarItem.overview)
                HStack(alignment: .top, spacing: Design.Spacing.s) {
                    FullDiskAccessBanner().layoutPriority(1)
                    Spacer(minLength: 0)
                    Menu("Penyimpanan") {
                        ForEach(ToolSection.storage.items) { item in
                            Button {
                                open(item)
                            } label: {
                                Label(item.title, systemImage: item.symbol)
                            }
                        }
                    }
                    .fixedSize()
                    let pending = tools.pendingReviews
                    if !pending.isEmpty {
                        Menu("Lanjutkan tinjauan") {
                            ForEach(pending) { item in
                                Button {
                                    open(item)
                                } label: {
                                    Label(item.title, systemImage: item.symbol)
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                ForEach(ToolSection.allCases) { section in
                    VStack(alignment: .leading, spacing: Design.Spacing.s) {
                        Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                        if section == .junk {
                            VStack(spacing: 0) {
                                ForEach(section.items) { item in
                                    junkRow(item, item == .systemJunk ? tools.systemJunk : tools.developerJunk)
                                    if item != section.items.last { Divider() }
                                }
                            }
                            .card(padding: 0)
                        } else {
                            HStack(alignment: .top, spacing: Design.Spacing.m) {
                                ForEach(section.items) { item in toolCard(item) }
                            }
                        }
                    }
                    .id(section.items.first ?? .overview)
                }
                Label(
                    "Semua proses jalan di Mac kamu, dan file kamu nggak pernah dikirim ke mana pun.",
                    systemImage: "lock"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .scrollTargetLayout()
            .padding(Design.pageMargin)
            .frame(maxWidth: Design.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition(id: $navigator.overviewAnchor)
        .task(id: tools.removalCounts) {
            let reading = await Background.run { try? DiskSpace.startupDisk() }
            if !Task.isCancelled { disk = reading }
        }
    }

    /// Scan Junk covers only these two rows. Expand one for a preview, or open the page to review the whole list.
    @ViewBuilder
    private func junkRow(_ item: SidebarItem, _ model: JunkCleanerModel) -> some View {
        let expanded = navigator.expandedJunk == item
        HStack(spacing: 0) {
            Button {
                open(item)
            } label: {
                HStack(spacing: Design.Spacing.m) {
                    RowSymbol(symbol: item.symbol)
                    VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                        Text(item.title).font(.headline)
                        Group {
                            if model.phase == .results && model.isIncomplete {
                                Text("Pemindaian belum lengkap. Item yang nggak bisa dibaca dilewati.")
                            } else {
                                Text(item == .systemJunk ? "Cache dan log aplikasi" : "Cache dan sisa build")
                            }
                        }
                        .font(Design.Typography.rowDetail).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    status(for: item).fixedSize()
                }
                .padding(.vertical, Design.Spacing.s)
                .frame(minHeight: Design.Row.overview)
                .contentShape(Rectangle())
            }
            Button {
                navigator.expandedJunk = expanded ? nil : item
            } label: {
                RowChevron(direction: expanded ? .up : .down)
                    .padding(.leading, Design.Spacing.m)
                    .frame(minHeight: Design.Row.compact)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(expanded ? "Tutup daftarnya" : "Buka daftarnya")
            .accessibilityValue(Text(item.title))
            .help(expanded ? "Tutup daftarnya" : "Buka daftarnya")
        }
        .buttonStyle(.plain)
        .rowHighlight()
        .padding(.horizontal, Design.Spacing.l)
        if expanded {
            VStack(alignment: .leading, spacing: Design.Spacing.s) {
                if model.phase == .results && !model.visibleResults.isEmpty {
                    ForEach(model.visibleResults.prefix(4)) { result in
                        HStack {
                            Text(result.rule.id.title)
                            Spacer()
                            SizeText(bytes: result.totalSize, isComplete: result.isComplete)
                                .monospacedDigit()
                        }
                    }
                } else if model.phase == .results {
                    Text("Nggak ada sampah yang ketemu di sini.")
                } else {
                    Text(item.subtitle)
                }
                Button("Buka \(Text(item.title))") { open(item) }
                    .buttonStyle(.link)
                    .foregroundStyle(.tint)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Design.Row.iconTile + Design.Spacing.m)
            .padding(.horizontal, Design.Spacing.l)
            .padding(.bottom, Design.Spacing.m)
        }
    }

    private func toolCard(_ item: SidebarItem) -> some View {
        Button {
            open(item)
        } label: {
            VStack(alignment: .leading, spacing: Design.Spacing.s) {
                HStack(spacing: Design.Spacing.s) {
                    Image(systemName: item.symbol).foregroundStyle(.tint).accessibilityHidden(true)
                    Text(item.title).font(Design.Typography.rowTitle).lineLimit(2)
                    Spacer(minLength: 0)
                    RowChevron()
                }
                status(for: item).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: Design.Row.overview, alignment: .leading)
            .card(padding: Design.Spacing.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(item.subtitle))
    }

    private func status(for item: SidebarItem) -> ToolStatus {
        if let activity = tools.activity(for: item) { return .busy(Text(activity.label)) }
        switch item {
        case .systemJunk, .developerJunk:
            let model = item == .systemJunk ? tools.systemJunk : tools.developerJunk
            guard model.phase == .results else { return .idle }
            if model.hasItems && model.totalSize == 0 { return .info(Text("Isi Tong Sampah")) }
            if model.totalSize > 0 { return .found(Text("\(Format.bytes(model.totalSize)) bisa dibersihin")) }
            return model.isIncomplete ? .incomplete : .info(Text("Bersih kinclong!"))
        case .browserPrivacy:
            let model = tools.browserPrivacy
            guard model.phase == .results else { return .idle }
            let partial = model.rows.contains { $0.unreadable || $0.skippedData }
            if !model.selection.isEmpty {
                return .selected(model.selection.count, model.selectedSize, partial: partial)
            }
            if model.availableSize > 0 { return .available(model.availableSize, partial: partial) }
            if partial { return .incomplete }
            if model.inUseSize > 0 { return .info(Text("Lagi dipakai")) }
            return .info(Text("Nggak ada data yang bisa dipilih."))
        case .projects:
            let model = tools.projects
            guard model.phase == .results else { return .idle }
            if !model.selection.isEmpty {
                return .selected(model.selection.count, model.selectedSize, partial: model.incomplete)
            }
            let bytes = model.availableSize
            if bytes > 0 { return .available(bytes, partial: model.incomplete) }
            if model.incomplete { return .incomplete }
            return model.items.isEmpty ? .empty : .unavailable
        case .installers:
            let model = tools.installers
            guard model.phase == .results else { return .idle }
            if !model.selection.isEmpty {
                return .selected(model.selection.count, model.selectedSize, partial: model.incomplete)
            }
            let visible = model.visible
            if visible.contains(where: model.isSelectable) {
                return .available(model.availableSize, partial: model.incomplete)
            }
            if model.incomplete { return .incomplete }
            return visible.isEmpty ? .empty : .unavailable
        case .largeFiles:
            let model = tools.largeFiles
            guard model.phase == .results else { return .idle }
            let partial = model.skippedMediaLibraries
            if !model.selection.isEmpty {
                return .selected(model.selection.count, model.selectedSize, partial: partial)
            }
            if model.files.isEmpty { return partial ? .incomplete : .empty }
            return .found(Text("\(Format.bytes(model.totalSize)) ketemu"), partial: partial)
        case .duplicates:
            let model = tools.duplicates
            guard model.phase == .results else { return .idle }
            if !model.selection.isEmpty {
                return .selected(model.selection.count, model.selectedSize, partial: model.incomplete)
            }
            if model.groups.isEmpty { return model.incomplete ? .incomplete : .empty }
            return .found(Text("Kelompok: \(model.groups.count)"), partial: model.incomplete)
        case .diskUsage:
            let model = tools.diskUsage
            guard let date = model.mapDate, let root = model.root else { return .info(Text("Buka Peta Disk")) }
            if model.predatesRemoval(root) { return .info(Text("Peta perlu diperbarui")) }
            if !root.isComplete { return .incomplete }
            return .info(
                Date.now.timeIntervalSince(date) < 60
                    ? Text("Dipindai barusan") : Text("Dipindai \(Format.relativeDate(date))"))
        case .uninstaller:
            return .info(
                tools.uninstaller.apps.isEmpty ? Text(item.subtitle) : Text("\(tools.uninstaller.apps.count) aplikasi"))
        case .startupItems:
            return .info(
                tools.startupItems.hasLoaded
                    ? Text("\(tools.startupItems.agents.count) launch agent") : Text(item.subtitle))
        case .history:
            return .info(tools.history.enabled ? Text("Pencatatan aktif") : Text("Pencatatan nonaktif"))
        case .about, .overview:
            return .info(Text(item.subtitle))
        }
    }
}

private enum ToolStatus: View {
    case busy(Text), found(Text, partial: Bool = false), info(Text), incomplete

    static var idle: Self { .info(Text("Belum dipindai")) }
    static var empty: Self { .info(Text("Nggak ada yang cocok")) }
    static var unavailable: Self { .info(Text("Belum ada yang bisa dipilih")) }
    static func available(_ bytes: Int64, partial: Bool) -> Self {
        .found(Text("\(Format.bytes(bytes)) bisa dipilih"), partial: partial)
    }

    static func selected(_ count: Int, _ bytes: Int64, partial: Bool) -> Self {
        .found(Text("\(count) item dipilih · \(Format.bytes(bytes))"), partial: partial)
    }

    private var warning: some View {
        Label("Belum lengkap", systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
    }

    var body: some View {
        Group {
            switch self {
            case .busy(let text):
                HStack(spacing: Design.Spacing.s) {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                    text.foregroundStyle(.secondary)
                }
            case .found(let text, let partial):
                VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                    text.fontWeight(.semibold).foregroundStyle(.tint)
                    if partial { warning }
                }
            case .info(let text): text.foregroundStyle(.secondary)
            case .incomplete: warning
            }
        }
        .font(.callout)
        .monospacedDigit()
    }
}

private struct DiskHero: View {
    let disk: DiskSpace?
    let tools: OverviewTools
    let showDiskUsage: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Design.Spacing.l) {
                summary
                Spacer(minLength: 0)
                scan
            }
            VStack(alignment: .leading, spacing: Design.Spacing.l) {
                summary
                scan
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Design.pageMargin)
    }

    private var summary: some View {
        HStack(spacing: Design.Spacing.l) {
            if let disk { UsageRing(fraction: disk.usedFraction) }
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                if let disk {
                    Text(verbatim: disk.volumeName).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(Format.bytes(disk.availableBytes)) kosong")
                        .font(Design.Typography.hero).monospacedDigit().fixedSize()
                    Text("\(Format.bytes(disk.usedBytes)) dari \(Format.bytes(disk.totalBytes)) terpakai")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                Button("Lihat rincian penyimpanan", action: showDiskUsage).buttonStyle(.link).font(.callout)
            }
        }
    }

    private var scan: some View {
        VStack(spacing: Design.Spacing.s) {
            Button(action: tools.toggleJunkScan) {
                if tools.scanningJunk {
                    Label("Batalkan pemindaian", systemImage: "stop.circle")
                } else if tools.systemJunk.phase == .results && tools.developerJunk.phase == .results {
                    Label("Pindai ulang sampah", systemImage: "arrow.clockwise")
                } else {
                    Label("Pindai Sampah", systemImage: "sparkle.magnifyingglass")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!tools.scanningJunk && !tools.canScanJunk)
            Text("Sistem dan developer saja").font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

private struct UsageRing: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    var body: some View {
        let tint: Color = fraction >= 0.95 ? .red : fraction >= 0.85 ? .orange : .accentColor
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: 8)
            Circle().trim(from: 0, to: shown)
                .stroke(tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(Format.percent(fraction)).font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 74, height: 74)
        .padding(4)
        .onChange(of: fraction, initial: true) { _, value in
            withAnimation(reduceMotion ? nil : Design.Motion.page) { shown = value }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ruang terpakai")
        .accessibilityValue(Format.percent(fraction))
    }
}
