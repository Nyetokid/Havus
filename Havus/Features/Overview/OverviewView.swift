import HavusCore
import SwiftUI

struct OverviewTools {
    let systemJunk: JunkCleanerModel
    let developerJunk: JunkCleanerModel
    let browserPrivacy: BrowserPrivacyModel
    let installers: InstallerModel
    let projects: ProjectCleanerModel
    let uninstaller: UninstallerModel
    let largeFiles: LargeFilesModel
    let duplicates: DuplicateFilesModel
    let diskUsage: DiskUsageModel
    let startupItems: StartupItemsModel
    let history: CleanupHistory
}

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
                DiskHero(disk: disk, system: tools.systemJunk, developer: tools.developerJunk) {
                    tools.diskUsage.display = .insights
                    open(.diskUsage)
                }
                .id(SidebarItem.overview)
                FullDiskAccessBanner()
                VStack(alignment: .leading, spacing: Design.Spacing.s) {
                    Text("Bersihin").font(.headline)
                    VStack(spacing: 0) {
                        junkRow(.systemJunk, tools.systemJunk)
                        Divider()
                        junkRow(.developerJunk, tools.developerJunk)
                        Divider()
                        cleaner(.projects, caption: Text(SidebarItem.projects.subtitle), status: projectStatus)
                        Divider()
                        cleaner(.browserPrivacy, caption: browserCaption, status: browserStatus)
                        Divider()
                        cleaner(.installers, caption: Text(SidebarItem.installers.subtitle), status: installerStatus)
                    }
                    .card(padding: 0)
                }
                .id(SidebarItem.systemJunk)
                VStack(alignment: .leading, spacing: Design.Spacing.s) {
                    Text("Kelola").font(.headline)
                    Grid(horizontalSpacing: Design.Spacing.m, verticalSpacing: Design.Spacing.m) {
                        GridRow {
                            management(.largeFiles, status: filesStatus)
                            management(.diskUsage, status: diskStatus)
                        }
                        GridRow {
                            management(
                                .uninstaller,
                                status: tools.uninstaller.apps.isEmpty
                                    ? nil : Text("\(tools.uninstaller.apps.count) aplikasi"))
                            management(
                                .startupItems,
                                status: tools.startupItems.hasLoaded
                                    ? Text("\(tools.startupItems.agents.count) launch agent") : nil)
                        }
                        GridRow {
                            management(.duplicates, status: duplicatesStatus)
                            management(
                                .history,
                                status: tools.history.enabled ? Text("Pencatatan aktif") : Text("Pencatatan nonaktif")
                            )
                        }
                    }
                }
                .id(SidebarItem.uninstaller)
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
        .task { disk = try? DiskSpace.startupDisk() }
    }

    private var expanded: SidebarItem? {
        get { navigator.expandedJunk }
        nonmutating set { navigator.expandedJunk = newValue }
    }

    @ViewBuilder
    private func junkRow(_ item: SidebarItem, _ model: JunkCleanerModel) -> some View {
        let incomplete = model.phase == .results && model.isIncomplete
        let caption =
            incomplete
            ? Text("Pemindaian belum lengkap. Item yang nggak bisa dibaca dilewati.")
            : item == .systemJunk ? Text("Cache dan log aplikasi") : Text("Cache dan sisa build")
        cleaner(item, caption: caption, status: junkStatus(model, incomplete: incomplete), expandable: true)
        if expanded == item {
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

    /// The title goes straight to the tool. The separate disclosure previews a scan without leaving Overview.
    private func cleaner(_ item: SidebarItem, caption: Text, status: ToolStatus, expandable: Bool = false) -> some View
    {
        HStack(spacing: 0) {
            Button {
                open(item)
            } label: {
                HStack(spacing: Design.Spacing.m) {
                    RowSymbol(symbol: item.symbol)
                    VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                        Text(item.title).font(.headline)
                        caption.font(Design.Typography.rowDetail).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    status.fixedSize()
                    if !expandable { RowChevron() }
                }
                .padding(.vertical, Design.Spacing.s)
                .frame(minHeight: Design.Row.overview)
                .contentShape(Rectangle())
            }
            if expandable {
                Button {
                    expanded = expanded == item ? nil : item
                } label: {
                    RowChevron(direction: expanded == item ? .up : .down)
                        .padding(.leading, Design.Spacing.m)
                        .frame(minHeight: Design.Row.compact)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(expanded == item ? "Tutup daftarnya" : "Buka daftarnya")
                .accessibilityValue(Text(item.title))
                .help(expanded == item ? "Tutup daftarnya" : "Buka daftarnya")
            }
        }
        .buttonStyle(.plain)
        .rowHighlight()
        .padding(.horizontal, Design.Spacing.l)
    }

    private func management(_ item: SidebarItem, status: Text?) -> some View {
        Button {
            open(item)
        } label: {
            HStack(spacing: Design.Spacing.s) {
                Text(item.title).font(Design.Typography.rowTitle).lineLimit(2)
                Spacer(minLength: 0)
                if let status {
                    status.font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        .multilineTextAlignment(.trailing).lineLimit(2)
                }
                RowChevron()
            }
            .frame(maxWidth: .infinity, minHeight: Design.Row.compact)
            .padding(.horizontal, Design.Spacing.l)
            .card(padding: 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(item.subtitle))
    }

    private func junkStatus(_ model: JunkCleanerModel, incomplete: Bool) -> ToolStatus {
        switch model.phase {
        case .idle: .info(Text("Belum dipindai"))
        case .scanning: .busy(Text("Lagi dipindai…"))
        case .cleaning: .busy(Text("Lagi dibersihin…"))
        case .results:
            if model.hasItems && model.totalSize == 0 {
                .info(Text("Isi Tong Sampah"))
            } else if model.totalSize > 0 {
                .found(Text("\(Format.bytes(model.totalSize)) bisa dibersihin"))
            } else {
                .info(incomplete ? Text("Belum lengkap") : Text("Bersih kinclong!"))
            }
        }
    }

    private var browserCaption: Text {
        let model = tools.browserPrivacy
        if model.phase == .results, model.rows.contains(where: \.unreadable) {
            return Text("Ada lokasi cache yang nggak bisa dibaca.")
        }
        return Text("Dipindai terpisah dari sampah sistem dan developer")
    }

    private var browserStatus: ToolStatus {
        let model = tools.browserPrivacy
        switch model.phase {
        case .idle: return .info(Text("Belum dipindai"))
        case .scanning: return .busy(Text("Lagi dipindai…"))
        case .cleaning: return .busy(Text("Lagi dibersihin…"))
        case .results:
            if model.availableSize > 0 { return .found(Text("\(Format.bytes(model.availableSize)) bisa dipilih")) }
            if model.inUseSize > 0 { return .info(Text("Lagi dipakai")) }
            if model.rows.contains(where: \.unreadable) { return .info(Text("Belum lengkap")) }
            return .info(Text("Nggak ada cache yang bisa dipilih."))
        }
    }

    private var projectStatus: ToolStatus {
        let model = tools.projects
        switch model.phase {
        case .idle: return .info(Text("Belum dipindai"))
        case .scanning: return .busy(Text("Lagi dipindai…"))
        case .cleaning: return .busy(Text("Lagi dibersihin…"))
        case .results:
            if model.incomplete { return .info(Text("Belum lengkap")) }
            if model.items.isEmpty { return .info(Text("Nggak ada yang cocok")) }
            return .found(Text("\(Format.bytes(model.availableSize)) bisa dipilih"))
        }
    }

    private var installerStatus: ToolStatus {
        let model = tools.installers
        switch model.phase {
        case .idle: return .info(Text("Belum dipindai"))
        case .scanning: return .busy(Text("Lagi dipindai…"))
        case .cleaning: return .busy(Text("Lagi dibersihin…"))
        case .results:
            if model.incomplete { return .info(Text("Belum lengkap")) }
            if model.visible.isEmpty { return .info(Text("Nggak ada yang cocok")) }
            return .found(Text("\(Format.bytes(model.availableSize)) bisa dipilih"))
        }
    }

    private var filesStatus: Text? {
        let model = tools.largeFiles
        switch model.phase {
        case .idle: return nil
        case .searching: return Text("Lagi nyari file gede…")
        case .removing: return Text("Lagi dibersihin…")
        case .results:
            return model.files.isEmpty ? Text("Nggak ada yang cocok") : Text("\(Format.bytes(model.totalSize)) ketemu")
        }
    }

    private var duplicatesStatus: Text? {
        let model = tools.duplicates
        switch model.phase {
        case .idle: return nil
        case .scanning: return Text("Lagi dipindai…")
        case .cleaning: return Text("Lagi dibersihin…")
        case .results:
            if model.incomplete { return Text("Belum lengkap") }
            return model.groups.isEmpty ? Text("Nggak ada yang cocok") : Text("Kelompok: \(model.groups.count)")
        }
    }

    private var diskStatus: Text? {
        let model = tools.diskUsage
        if model.phase == .scanning { return Text("Lagi ngitung ukuran folder…") }
        guard let date = model.mapDate else { return nil }
        return Date.now.timeIntervalSince(date) < 60
            ? Text("Dipindai barusan") : Text("Dipindai \(Format.relativeDate(date))")
    }
}

private enum ToolStatus: View {
    case busy(Text), found(Text), info(Text)

    var body: some View {
        Group {
            switch self {
            case .busy(let text):
                HStack(spacing: Design.Spacing.s) {
                    ProgressView().controlSize(.mini)
                    text.foregroundStyle(.secondary)
                }
            case .found(let text): text.fontWeight(.semibold).foregroundStyle(.tint)
            case .info(let text): text.foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .monospacedDigit()
    }
}

private struct DiskHero: View {
    let disk: DiskSpace?
    let system: JunkCleanerModel
    let developer: JunkCleanerModel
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

    @ViewBuilder
    private var summary: some View {
        if let disk {
            HStack(spacing: Design.Spacing.l) {
                UsageRing(fraction: disk.usedFraction)
                VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                    Text(verbatim: disk.volumeName).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(Format.bytes(disk.availableBytes)) kosong")
                        .font(Design.Typography.hero).monospacedDigit().fixedSize()
                    Text("\(Format.bytes(disk.usedBytes)) dari \(Format.bytes(disk.totalBytes)) terpakai")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    Button("Lihat rincian penyimpanan", action: showDiskUsage).buttonStyle(.link).font(.callout)
                }
            }
        }
    }

    private var scan: some View {
        VStack(spacing: Design.Spacing.s) {
            Button {
                if scanning {
                    system.cancel()
                    developer.cancel()
                } else {
                    system.scan()
                    developer.scan()
                }
            } label: {
                if scanning {
                    Label("Batalkan pemindaian", systemImage: "stop.circle")
                } else if system.phase == .results && developer.phase == .results {
                    Label("Pindai ulang sampah", systemImage: "arrow.clockwise")
                } else {
                    Label("Pindai Sampah", systemImage: "sparkle.magnifyingglass")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!scanning && (system.isBusy || developer.isBusy))
            Text("Sistem dan developer saja").font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    private var scanning: Bool {
        [system, developer].contains {
            if case .scanning = $0.phase { return true }
            return false
        }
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
