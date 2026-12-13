import AppKit
import HavusCore
import SwiftUI

struct UninstallerView: View {
    @Bindable var model: UninstallerModel
    @State private var isConfirming = false
    @Environment(ExclusionStore.self) private var exclusions

    var body: some View {
        HSplitView {
            // Leave one point for the divider at the window's minimum width (650 for both panes).
            appList
                .disabled(model.isRemoving)
                .frame(minWidth: 269, idealWidth: 270, maxWidth: 360)
            detail
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        // A split view that touches the toolbar reaches up under it, and its divider then cuts through the page's
        // title, which moves right when the sidebar is hidden. Starting a point lower keeps it below the toolbar, as
        // in full screen, and without a toolbar background no line marks the edge.
        .padding(.top, 1)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Cari aplikasi")
        .task {
            model.loadApps()
            model.refreshRunningState()
        }
        // Apps may have been installed or moved to the Trash while Havus was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.loadApps()
        }
        // Keep the running-app warning accurate while this page is open.
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
        ) {
            _ in model.refreshRunningState()
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        ) {
            _ in model.refreshRunningState()
        }
        .onChange(of: exclusions.list) { isConfirming = false }
        .onChange(of: model.selectedAppID) { isConfirming = false }
        .onChange(of: model.leftoverSelection) { isConfirming = false }
        .onChange(of: model.includesApp) { isConfirming = false }
        .confirmationDialog(confirmationTitle, isPresented: $isConfirming, titleVisibility: .visible) {
            Button(model.includesApp ? "Pindahin ke Tong Sampah" : "Reset aplikasi", role: .destructive) {
                model.removeSelection()
            }
            Button("Batal", role: .cancel) {}
        } message: {
            if model.includesApp {
                Text("Semuanya dipindah ke Tong Sampah, jadi masih bisa dibalikin.")
            } else {
                Text("Aplikasi tetap terpasang. Data dan pengaturan yang kamu pilih akan dipindahkan ke Tong Sampah.")
            }
        }
    }

    private var confirmationTitle: Text {
        let name = model.selectedApp?.name ?? ""
        let count = model.selectedLeftovers.count
        return model.includesApp
            ? Text("Hapus \(name) dan \(count) file sisanya?")
            : Text("Reset \(name)?")
    }

    @ViewBuilder
    private var appList: some View {
        if model.isLoadingApps && model.apps.isEmpty {
            ProgressView("Lagi ngumpulin daftar aplikasi…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.filteredApps, selection: Binding(get: { model.selectedAppID }, set: { model.select($0) })) {
                app in
                AppRow(app: app, size: model.sizes[app.id])
            }
            .listStyle(.inset)
            .scrollPosition(id: $model.topApp, anchor: .top)
        }
    }

    @ViewBuilder
    private var detail: some View {
        PhaseContent(key: detailKey) {
            if let app = model.selectedApp {
                AppDetail(app: app, model: model) { isConfirming = true }
            } else if let outcome = model.outcome {
                OutcomeView(outcome: outcome, failures: model.failedLeftovers)
            } else {
                EmptyState(
                    symbol: SidebarItem.uninstaller.symbol,
                    title: Text("Pilih aplikasi"),
                    message: Text("Pilih app di sebelah kiri buat lihat file-file sisanya."))
            }
        }
    }

    /// Each app gets its own key, so switching apps crossfades too.
    private var detailKey: String {
        if let app = model.selectedApp { return app.id.absoluteString }
        return model.outcome == nil ? "none" : "outcome"
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let size: Int64?

    var body: some View {
        HStack(spacing: Design.Spacing.s) {
            FileIcon(url: app.url)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(Design.Typography.rowTitle)
                    .lineLimit(1)
                Group {
                    if let size {
                        Text(Format.bytes(size))
                    } else {
                        Text("Ngitung ukuran…")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .frame(minHeight: Design.Row.compact)
    }
}

private struct AppDetail: View {
    let app: InstalledApp
    @Bindable var model: UninstallerModel
    let onRemove: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ExclusionStore.self) private var exclusions
    @Environment(PermissionCenter.self) private var permissions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Spacing.l) {
                    header
                    if model.isSelectedAppRunning {
                        NoticeBanner(
                            tone: .warning, symbol: "exclamationmark.triangle.fill",
                            message: Text("\(app.name) lagi jalan. Tutup dulu sebelum dihapus ya.")
                        ) {
                            Button("Tutup Aplikasi") { model.quitSelectedApp() }
                        }
                    }
                    if !permissions.hasFullDiskAccess, model.leftovers.contains(where: { !$0.isFullyReadable }) {
                        NoticeBanner(
                            tone: .warning, symbol: "lock.fill",
                            message: Text(
                                "Ukuran file sisa belum lengkap. Akses Disk Penuh bisa membantu Havus membaca lebih banyak lokasi."
                            )
                        ) {
                            Button("Buka Pengaturan") { permissions.openFullDiskAccessSettings() }
                        }
                    }
                    if !model.includesApp && !model.selectedLeftovers.isEmpty {
                        Label(
                            "Aplikasi tetap terpasang. Data dan pengaturan yang kamu pilih akan dipindahkan ke Tong Sampah.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout)
                    }
                    components
                }
                .padding(Design.pageMargin)
            }
            .scrollPosition(id: $model.topComponent, anchor: .top)
            .disabled(model.isRemoving)
            if let outcome = model.outcome, !model.isRemoving {
                OutcomeView(outcome: outcome)
                    .padding(.horizontal, Design.pageMargin)
                    .padding(.bottom, Design.Spacing.m)
            }
            ActionBar {
                if model.isRemoving {
                    CleanupProgress()
                } else {
                    Text("\(Format.bytes(model.selectedBytes)) bakal dipindah ke Tong Sampah")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : Design.Motion.quick, value: model.selectedBytes)
                }
            } trailing: {
                Button(removeTitle, action: onRemove)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canRemove)
            }
        }
    }

    private var removeTitle: LocalizedStringKey {
        model.includesApp ? "Hapus Aplikasi" : "Reset aplikasi…"
    }

    private var header: some View {
        HStack(spacing: Design.Spacing.l) {
            FileIcon(url: app.url, size: 56)
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                Text(app.name)
                    .font(.title2.weight(.semibold))
                Group {
                    if let version = app.version {
                        Text("Versi \(version) · \(app.bundleIdentifier)")
                    } else {
                        Text(app.bundleIdentifier)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
        }
    }

    private var components: some View {
        VStack(alignment: .leading, spacing: 0) {
            ComponentRow(
                title: "Aplikasi", path: Format.path(app.url), size: model.sizes[app.id],
                tag: model.isSelectedAppExcluded ? "Dikecualiin" : nil, tagTint: .secondary,
                isSelected: model.includesApp, isEnabled: !model.isSelectedAppExcluded
            ) { model.includesApp.toggle() }
            .id(app.id)

            if model.isLoadingLeftovers {
                Divider()
                HStack(spacing: Design.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text("Lagi nyari file sisa…").foregroundStyle(.secondary)
                }
                .padding(Design.Spacing.l)
            } else if model.leftovers.isEmpty {
                Divider()
                Text("Nggak ada file sisa yang ketemu.")
                    .foregroundStyle(.secondary)
                    .padding(Design.Spacing.l)
            } else {
                ForEach(model.leftovers) { leftover in
                    Divider()
                        .padding(.leading, Design.Spacing.l + Design.Column.checkbox + Design.Spacing.m)
                    ComponentRow(
                        title: leftover.kind.title, path: Format.path(leftover.url), size: leftover.size,
                        isSizeComplete: leftover.isFullyReadable,
                        tag: leftover.match.tag,
                        isSelected: model.leftoverSelection.contains(leftover.id)
                    ) { model.toggleLeftover(leftover) }
                    .id(leftover.url)
                    .contextMenu {
                        Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([leftover.url]) }
                        Divider()
                        Button("Masukin ke Pengecualian") { exclusions.add([leftover.url]) }
                    }
                }
            }
        }
        .scrollTargetLayout()
        .card(padding: 0)
    }
}

private struct ComponentRow: View {
    let title: LocalizedStringKey
    let path: String
    let size: Int64?
    /// `false` when Havus couldn't read all of it, so `size` is only what it could read.
    var isSizeComplete = true
    var tag: LocalizedStringKey?
    var tagTint: Color = .orange
    let isSelected: Bool
    var isEnabled = true
    let toggle: () -> Void

    var body: some View {
        ReviewToggle(state: isSelected ? .on : .off, enabled: isEnabled, toggle: toggle) { row }
    }

    private var row: some View {
        HStack(spacing: Design.Spacing.m) {
            if isEnabled { SelectionMark(state: isSelected ? .on : .off) } else { Image(systemName: "lock") }
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                HStack(spacing: Design.Spacing.s) {
                    Text(title)
                        .font(Design.Typography.rowTitle)
                    if let tag {
                        Tag(text: tag, tint: tagTint)
                    }
                }
                Text(path)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            Spacer(minLength: Design.Spacing.m)
            if let size {
                SizeText(bytes: size, isComplete: isSizeComplete)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, Design.Spacing.l)
        .padding(.vertical, Design.Spacing.s)
        .frame(minHeight: Design.Row.standard)
        .contentShape(Rectangle())
    }
}

private struct OutcomeView: View {
    let outcome: UninstallOutcome
    var failures: [URL] = []
    @Environment(PermissionCenter.self) private var permissions

    var body: some View {
        if outcome.removedApp && outcome.failedCount > 0 {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Spacing.m) {
                    NoticeBanner(
                        tone: .warning, symbol: "exclamationmark.triangle", title: Text("Sebagian berhasil"),
                        message: message)
                    ForEach(failures, id: \.self) { url in
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } label: {
                            Label {
                                Text(verbatim: Format.path(url)).lineLimit(2).truncationMode(.middle)
                            } icon: {
                                Image(systemName: "folder")
                            }
                        }
                        .accessibilityLabel("Tampilkan \(Format.path(url)) di Finder")
                        .help("Tampilkan di Finder")
                    }
                }
                .padding(Design.pageMargin)
            }
        } else if outcome.removedApp {
            EmptyState(symbol: "checkmark", title: Text("Beres!"), message: message)
        } else if outcome.appBlocked && outcome.reviewChanged {
            NoticeBanner(
                tone: .warning, symbol: "exclamationmark.triangle",
                message: Text("Pilihan berubah. Havus nggak memindahkan aplikasi atau datanya."))
        } else if outcome.appBlocked {
            NoticeBanner(
                tone: .warning, symbol: "exclamationmark.triangle",
                title: Text("Belum berhasil"),
                message: Text(
                    "\(outcome.appName) belum dipindahkan. Data dan pengaturannya tetap ada. Cek izin Manajemen App, lalu pilih ulang item yang ingin dipindahkan."
                )
            ) {
                Button("Buka Pengaturan") { permissions.openAppManagementSettings() }
            }
        } else if outcome.removedLeftovers == 0, outcome.failedCount > 0, !outcome.reviewChanged {
            NoticeBanner(
                tone: .warning, symbol: "exclamationmark.triangle",
                message: Text(
                    "\(outcome.failedCount) file sisa \(outcome.appName) nggak bisa dipindah ke Tong Sampah karena lagi dipakai atau butuh izin."
                ))
        } else {
            NoticeBanner(
                tone: outcome.failedCount > 0 ? .warning : .success,
                symbol: outcome.failedCount > 0 ? "exclamationmark.triangle" : "checkmark", message: message)
        }
    }

    private var message: Text {
        let bytes = Format.bytes(outcome.bytes)
        let summary =
            outcome.removedApp
            ? Text(
                "\(outcome.appName) dan \(outcome.removedLeftovers) file sisanya udah dipindah ke Tong Sampah (\(bytes))."
            )
            : Text("\(outcome.removedLeftovers) file sisa \(outcome.appName) udah dipindah ke Tong Sampah (\(bytes)).")
        guard outcome.failedCount > 0 else { return summary }
        if outcome.reviewChanged {
            return Text("\(summary) \(outcome.failedCount) item dilewati. Cek pilihanmu sebelum mencoba lagi.")
        }
        return Text("\(summary) \(outcome.failedCount) item dilewati karena lagi dipakai atau butuh izin.")
    }
}

extension Leftover.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .applicationSupport: "Data aplikasi"
        case .caches: "Cache"
        case .preferences: "Preferensi"
        case .containers: "Container"
        case .groupContainers: "Group container"
        case .savedState: "Status jendela"
        case .logs: "Log"
        case .httpStorage: "Data HTTP"
        case .webKit: "Data WebKit"
        case .cookies: "Cookies"
        case .launchAgents: "Launch agent"
        case .applicationScripts: "Skrip aplikasi"
        }
    }
}

extension Leftover.Match {
    /// Why a leftover starts unselected, or `nil` when it starts selected.
    var tag: LocalizedStringKey? {
        switch self {
        case .bundleIdentifier: nil
        case .bundleIdentifierPrefix: "Mungkin punya app lain"
        case .appName: "Cocok dari nama, cek dulu"
        }
    }
}
