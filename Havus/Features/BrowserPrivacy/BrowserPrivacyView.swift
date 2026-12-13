import AppKit
import HavusCore
import SwiftUI

struct BrowserPrivacyView: View {
    @Bindable var model: BrowserPrivacyModel
    @Environment(PermissionCenter.self) private var permissions
    @Environment(ExclusionStore.self) private var exclusions
    @State private var confirming = false
    @State private var openFailed = false

    var body: some View {
        content
            .toolbar {
                if model.phase == .results || model.phase == .cleaning {
                    ToolbarItem(placement: .primaryAction) {
                        RescanButton(action: scan).disabled(model.phase == .cleaning)
                    }
                }
            }
            .sheet(isPresented: $confirming) {
                SelectionReview(
                    title: Text("Pindahin \(model.selection.count) item ke Tong Sampah?"),
                    entries: model.selectedItems.map { item in
                        .init(
                            id: item.url, name: item.browser.name, detail: item.reviewTitle,
                            bytes: item.size)
                    },
                    note: reviewNote,
                    confirm: Text("Pindahin ke Tong Sampah"), remove: model.clean)
            }
            .onChange(of: model.selection) { confirming = false }
            .alert("Browser nggak bisa dibuka", isPresented: $openFailed) {
                Button("Oke", role: .cancel) {}
            }
    }

    private var reviewNote: Text {
        let kinds = Set(model.selectedItems.map(\.kind))
        if kinds == [.cache] {
            return Text(
                "Cuma cache yang dipilih yang masuk Tong Sampah. Situs mungkin agak lambat waktu pertama kali dibuka lagi."
            )
        }
        var notes = [
            String(
                localized:
                    "Berlaku untuk semua situs dan semua waktu di profil yang dipilih. File tetap ada di Tong Sampah.")
        ]
        if kinds.contains(.history) {
            notes.append(
                String(
                    localized:
                        "Daftar unduhan ikut hilang, tapi file unduhannya tetap ada. Sinkronisasi bisa memunculkan riwayat lagi."
                ))
        }
        if kinds.contains(.formHistory) {
            notes.append(String(localized: "Saran dari riwayat formulir dan pencarian Firefox bisa hilang."))
        }
        if kinds.contains(.cookies) {
            notes.append(String(localized: "Menghapus cookie bisa bikin kamu keluar dari akun."))
        }
        if kinds.contains(.siteData) {
            notes.append(String(localized: "Data offline dan draf yang belum tersinkron bisa hilang."))
        }
        return Text(verbatim: notes.joined(separator: " "))
    }

    private func scan() {
        model.scan(hasFullDiskAccess: permissions.hasFullDiskAccess)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyState(
                symbol: SidebarItem.browserPrivacy.symbol, title: Text("Tinjau data browser?"),
                message: Text(
                    "Keluar dari browser dulu, lalu pilih cache, riwayat, cookie, atau data situs per profil. Pilihan tergantung browser. Nggak ada yang dipilih otomatis."
                )
            ) {
                Button("Pindai Sekarang", action: scan)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .scanning:
            ScanProgress(
                symbol: SidebarItem.browserPrivacy.symbol, title: Text("Lagi ngecek data browser…"),
                cancel: model.cancelScan)
        case .results where model.rows.isEmpty:
            EmptyState(
                symbol: SidebarItem.browserPrivacy.symbol, title: Text("Browser nggak ketemu"),
                message: Text("Havus mendukung Safari, Chrome, Firefox, Edge, Brave, dan Arc."))
        case .results, .cleaning:
            results
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            RowList {
                SummaryHeader {
                    let found = model.rows.flatMap(\.items).filter { !model.cleared.contains($0.id) }
                    AvailabilityTitle(
                        found: found.count, available: found.filter { !model.running.contains($0.browser) }.count,
                        bytes: model.availableSize)
                } caption: {
                    Text(verbatim: "")
                } notes: {
                    Text(
                        "Menghapus cookie bisa bikin kamu keluar dari akun. Data situs bisa berisi draf offline. Buat memilih situs atau rentang waktu, pakai pengaturan browser."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let summary = model.lastCleanup {
                        CleanupNotice(summary: summary, dismiss: { model.lastCleanup = nil })
                    }
                    if model.inUseSize > 0 {
                        Label(
                            "\(Format.bytes(model.inUseSize)) masih dipakai. Keluar dari browser (⌘Q), lalu pindai ulang.",
                            systemImage: "info.circle"
                        )
                        .font(Design.Typography.rowDetail).foregroundStyle(.secondary)
                    }
                }
            } content: {
                SkippedItems(issues: model.issues, selected: model.selection, retry: model.retry)
                ForEach(model.rows) { row in
                    browserRow(row).id(row.id)
                    if row.id != model.rows.last?.id { Divider() }
                }
            }
            .scrollPosition(id: $model.topRow, anchor: .top)
            .disabled(model.phase == .cleaning)
            if model.availableSize > 0 || model.phase == .cleaning {
                ActionBar {
                    if model.phase == .cleaning {
                        CleanupProgress()
                    } else if model.selection.isEmpty {
                        Text("Belum ada yang dipilih").foregroundStyle(.secondary)
                    } else {
                        Text("\(model.selection.count) item dipilih · \(Format.bytes(model.selectedSize))")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } trailing: {
                    ReviewActions(
                        count: model.selection.count, busy: model.phase == .cleaning || confirming,
                        clear: model.clearSelection
                    ) {
                        model.refreshRunning()
                        confirming = !model.selectedItems.isEmpty
                    }
                }
            }
        }
    }

    private func browserRow(_ row: BrowserPrivacyModel.Row) -> some View {
        let running = model.running.contains(row.browser)
        return VStack(alignment: .leading, spacing: Design.Spacing.s) {
            HStack(spacing: Design.Spacing.m) {
                FileIcon(url: row.app, size: Design.Row.iconTile)
                Text(verbatim: row.browser.name).font(.headline).accessibilityAddTraits(.isHeader)
                if running { Tag(text: "Lagi jalan") }
                Spacer()
                if running && (row.skippedData || row.items.contains(where: { !model.cleared.contains($0.id) })) {
                    Button("Tutup Aplikasi") { model.requestQuit(row.browser) }
                        .accessibilityLabel("Tutup \(row.browser.name)")
                }
            }
            if row.browser == .safari || row.browser == .firefox {
                Text(
                    row.browser == .safari
                        ? "Di Safari, cuma cache yang bisa dipilih. Cache tambahan ditandai dengan ID WebKit, bukan nama profil. Kalau ragu, ikuti panduan di bawah."
                        : "Di Firefox, riwayat kunjungan disimpan bareng penanda. Buat menghapus riwayat kunjungan atau data situs, ikuti panduan di bawah."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if row.unreadable {
                NoticeBanner(
                    tone: .warning, symbol: "lock.fill",
                    message: row.browser == .safari && !permissions.hasFullDiskAccess
                        ? Text("Butuh Akses Disk Penuh buat ngecek lokasi ini.")
                        : Text("Ada data browser yang nggak bisa dibaca.")
                ) {
                    if !permissions.hasFullDiskAccess {
                        Button("Akses Disk Penuh") { permissions.openFullDiskAccessSettings() }
                    } else {
                        Button("Pindai Lagi", action: scan)
                    }
                }
            }
            if row.skippedData {
                Text(
                    "Sebagian data nggak bisa dipisahkan dengan aman. Keluar dari browser dan pindai ulang, atau pakai panduan di bawah."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if !row.unreadable && row.items.isEmpty {
                Text("Nggak ada data yang bisa dipilih.").foregroundStyle(.secondary)
                    .padding(.leading, Design.Row.iconTile + Design.Spacing.m)
            }
            ForEach(row.items) { item in
                let title = Text(verbatim: item.reviewTitle)
                if model.cleared.contains(item.id) {
                    HStack(spacing: Design.Spacing.m) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                            .frame(width: Design.Row.iconTile, height: Design.Column.icon)
                        title.lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("Dipindah ke Tong Sampah")
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(row.browser.name) · \(title)")
                    .accessibilityValue("Dipindah ke Tong Sampah")
                } else {
                    let state: CheckState = model.selection.contains(item.id) ? .on : .off
                    ReviewToggle(state: state, enabled: !running, toggle: { model.toggle(item) }) {
                        HStack(spacing: Design.Spacing.m) {
                            Group {
                                if running { Image(systemName: "lock") } else { SelectionMark(state: state) }
                            }.frame(width: Design.Row.iconTile)
                            title.lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(Format.bytes(item.size)).font(Design.Typography.amount).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: Design.Column.icon)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(row.browser.name) · \(title) · \(Format.bytes(item.size))")
                    .accessibilityValue(running ? "Lagi dipakai" : state.accessibilityValue)
                    .rowHighlight()
                    .help(Format.path(item.url))
                    .contextMenu {
                        Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                        Button("Masukin ke Pengecualian") { exclusions.add([item.url]) }
                    }
                }
            }
            let expanded = model.expandedGuides.contains(row.browser)
            Button {
                if expanded {
                    model.expandedGuides.remove(row.browser)
                } else {
                    model.expandedGuides.insert(row.browser)
                }
            } label: {
                HStack(spacing: Design.Spacing.m) {
                    RowChevron(direction: expanded ? .down : .right).frame(width: Design.Row.iconTile)
                    Text("Panduan lewat pengaturan browser").font(Design.Typography.rowDetail)
                }
                .frame(minHeight: Design.Column.icon)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Panduan lewat pengaturan \(row.browser.name)")
            .accessibilityHint(expanded ? "Tutup daftarnya" : "Buka daftarnya")
            if expanded {
                VStack(alignment: .leading, spacing: Design.Spacing.s) {
                    instructions(for: row.browser)
                    Text(
                        "Menghapus cookie bisa bikin kamu keluar dari akun. Data offline bisa hilang, dan riwayat bisa ikut terhapus di perangkat yang tersinkron."
                    )
                    .foregroundStyle(.secondary)
                    Button("Buka \(row.browser.name)") {
                        Task {
                            do {
                                _ = try await NSWorkspace.shared.openApplication(at: row.app, configuration: .init())
                                model.refreshRunning()
                            } catch {
                                openFailed = true
                            }
                        }
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Design.Row.iconTile + Design.Spacing.m)
            }
        }
        .padding(.vertical, Design.Spacing.m)
    }

    @ViewBuilder
    private func instructions(for browser: WebBrowser) -> some View {
        switch browser {
        case .safari:
            Text(
                "Pilih Riwayat → Bersihkan Riwayat. Cek rentang waktu dan pilih profil kalau ada. Kalau Safari tersinkron lewat iCloud, riwayat juga terhapus di perangkat lain."
            )
            Text(
                "Buka Safari → Pengaturan → Privasi → Kelola Data Situs Web. Pilih situs yang kamu mau, lalu klik Hapus. Cookie dan data situs di aplikasi lain juga bisa ikut berubah."
            )
        case .arc:
            Text(
                "Buka Arc → Settings → Profiles, pilih profil, lalu klik Clear Browsing Data. Pilih rentang waktu dan data yang mau dihapus."
            )
        default:
            Text(
                "Di browser, tekan ⇧⌘Delete. Cek rentang waktu dan pilih cuma data yang mau kamu hapus sebelum mengonfirmasi."
            )
        }
    }
}

extension BrowserCacheScanner.Item {
    var reviewTitle: String {
        let label: String =
            switch kind {
            case .cache where browser == .safari && profile != nil: String(localized: "Cache WebKit")
            case .cache: String(localized: "Cache")
            case .history: String(localized: "Riwayat penelusuran dan unduhan")
            case .formHistory: String(localized: "Riwayat formulir dan pencarian")
            case .cookies: String(localized: "Cookies")
            case .siteData: String(localized: "Data situs (IndexedDB)")
            }
        return profile.map { String(localized: "\(label) · \($0)") } ?? label
    }
}
