import HavusCore
import SwiftUI

/// The volume and the map are from the same scan. Categories always describe home, even from a nested breadcrumb.
struct StorageInsightsView: View {
    let model: DiskUsageModel
    let insights: StorageInsights
    @Environment(PermissionCenter.self) private var permissions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Spacing.l) {
                if let date = model.mapDate {
                    let style = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Format.locale)
                    Text("Dipindai \(date.formatted(style))").font(.callout).foregroundStyle(.secondary)
                }
                if let root = model.root, model.predatesRemoval(root) {
                    NoticeBanner(
                        tone: .neutral, symbol: "clock.arrow.circlepath",
                        message: Text(
                            "Havus udah bersihin file sejak peta ini dipindai, jadi ukurannya mungkin udah beda.")
                    ) {
                        Button("Pindai Ulang") { model.scan() }
                    }
                }
                volumeSummary
                Text("Rincian folder home").font(.headline).accessibilityAddTraits(.isHeader)
                if !insights.isComplete {
                    NoticeBanner(
                        tone: .warning, symbol: "lock.fill",
                        message: Text("Pemindaian belum lengkap. Item yang nggak bisa dibaca dilewati.")
                    ) {
                        if !permissions.hasFullDiskAccess {
                            Button("Buka Pengaturan") { permissions.openFullDiskAccessSettings() }
                        } else if !model.mapHadFullDiskAccess {
                            Button("Pindai Ulang") { model.scan() }
                        }
                    }
                }
                if !insights.buckets.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(insights.buckets) { bucket in
                            category(bucket)
                            if bucket.id != insights.buckets.last?.id { Divider() }
                        }
                    }
                    .card()
                } else if insights.isComplete {
                    Text("Folder ini kosong.").foregroundStyle(.secondary)
                }
                Text(
                    "Kategori berdasarkan lokasi, bukan jenis file. Persentase dihitung dari ukuran yang terpetakan. Buka kategori buat melihat rinciannya."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Design.pageMargin)
        }
    }

    private var volumeSummary: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.m) {
            if let disk = insights.disk {
                Text(verbatim: disk.volumeName).font(.headline).accessibilityAddTraits(.isHeader)
                Text("\(Format.bytes(disk.usedBytes)) dari \(Format.bytes(disk.totalBytes)) terpakai")
                    .font(Design.Typography.metric).monospacedDigit()
                if let gap = insights.unmappedBytes {
                    GeometryReader { geo in
                        let scale = geo.size.width / CGFloat(disk.totalBytes)
                        HStack(spacing: 0) {
                            Color.accentColor.frame(width: CGFloat(insights.mappedBytes) * scale)
                            Color.secondary.frame(width: CGFloat(gap) * scale)
                            Color.secondary.opacity(0.15)
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 12)
                    .accessibilityHidden(true)
                    metric("Terpetakan di folder home", bytes: insights.mappedBytes, color: .accentColor)
                    metric("Belum terpetakan (perkiraan)", bytes: gap, color: .secondary)
                    metric("Tersedia", bytes: disk.availableBytes, color: .secondary.opacity(0.15))
                    Text(
                        "Selisihnya bisa mencakup macOS, aplikasi di luar home, akun lain, dan folder yang nggak terbaca. Ini bukan perkiraan ruang yang bisa dibersihkan."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                } else {
                    metric("Terpetakan di folder home", bytes: insights.mappedBytes, color: .accentColor)
                    metric("Tersedia", bytes: disk.availableBytes, color: .secondary)
                    Text(
                        "Ukuran di peta melebihi pemakaian volume. File APFS bisa berbagi ruang, jadi Havus nggak menaksir selisihnya."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                metric("Terpetakan di folder home", bytes: insights.mappedBytes, color: .accentColor)
                NoticeBanner(
                    tone: .neutral, symbol: "internaldrive",
                    message: Text("Kapasitas volume nggak tercatat di peta ini. Pindai lagi buat memperbaruinya.")
                ) {
                    Button("Pindai Lagi") { model.scan() }
                }
            }
        }
        .card()
    }

    private func metric(_ label: LocalizedStringKey, bytes: Int64, color: Color) -> some View {
        HStack(spacing: Design.Spacing.s) {
            Circle().fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(label)
            Spacer()
            Text(Format.bytes(bytes)).font(Design.Typography.amount)
        }
        .accessibilityElement(children: .combine)
    }

    private func category(_ bucket: StorageInsights.Bucket) -> some View {
        DisclosureGroup {
            ForEach(bucket.sources) { source in
                if source.canExplore {
                    Button {
                        model.explore(source)
                    } label: {
                        sourceRow(source)
                    }
                    .buttonStyle(.plain)
                    .rowHighlight()
                    .accessibilityHint("Buka folder ini")
                } else {
                    sourceRow(source)
                }
            }
        } label: {
            HStack(spacing: Design.Spacing.m) {
                RowSymbol(symbol: bucket.id.symbol)
                Text(bucket.id.title).font(Design.Typography.rowTitle)
                Spacer(minLength: 0)
                Text(Format.percent(Double(bucket.bytes) / Double(insights.mappedBytes)))
                    .monospacedDigit().foregroundStyle(.secondary)
                Text(Format.bytes(bucket.bytes)).font(Design.Typography.amount)
                    .frame(minWidth: Design.Column.size, alignment: .trailing)
            }
            .frame(minHeight: Design.Row.standard)
            .accessibilityElement(children: .combine)
        }
    }

    private func sourceRow(_ source: StorageInsights.Source) -> some View {
        let path = Format.path(source.id)
        return HStack(spacing: Design.Spacing.s) {
            Group {
                if source.isRemainder {
                    Text("Item lain di \(path)")
                } else {
                    Text(verbatim: path)
                }
            }
            .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(Format.bytes(source.bytes)).monospacedDigit().fixedSize()
            RowChevron().opacity(source.canExplore ? 1 : 0)
        }
        .font(.callout)
        .frame(minHeight: Design.Row.compact)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .help(path)
    }
}

extension StorageInsights.Category {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .personal: "Dokumen dan media"
        case .downloads: "Unduhan"
        case .applications: "Aplikasi di folder home"
        case .appData: "Data aplikasi"
        case .developer: "Alat developer"
        case .models: "Model dan cache AI"
        case .caches: "Cache dan log"
        case .trash: "Isi Tong Sampah"
        case .other: "Lainnya di folder home"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .personal: "doc.on.doc"
        case .downloads: "arrow.down.circle"
        case .applications: "app"
        case .appData: "externaldrive"
        case .developer: "hammer"
        case .models: "cpu"
        case .caches: "clock.arrow.circlepath"
        case .trash: "trash"
        case .other: "folder"
        }
    }
}
