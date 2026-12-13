import HavusCore
import SwiftUI

/// Two consecutive home scans, not a live estimate of free space. This view never opens an old file URL.
struct DiskChangesView: View {
    let model: DiskUsageModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Spacing.l) {
                DiskBreadcrumb(path: model.path) { model.goBack(to: $0) }
                if let previous = model.previousMap, let date = model.mapDate {
                    Text("Dari \(timestamp(previous.date)) sampai \(timestamp(date))")
                        .font(.callout).foregroundStyle(.secondary)
                    if previous.hadFullDiskAccess != model.mapHadFullDiskAccess {
                        prompt(
                            Text(
                                "Akses Disk Penuh berubah. Pindai lagi dengan izin yang sama buat membandingkan ukuran."
                            ))
                    } else if let comparison = model.comparison {
                        report(comparison)
                    } else {
                        Text("Folder ini nggak tercatat di kedua peta. Coba lihat folder di atasnya.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    prompt(Text("Peta pertama sudah ada. Pindai lagi nanti buat lihat apa yang berubah."))
                }
                Divider()
                Toggle(
                    "Simpan peta sebelumnya di Mac ini",
                    isOn: Binding(get: { model.keepsPreviousMap }, set: { model.setKeepsPreviousMap($0) })
                )
                .toggleStyle(.switch)
                Text(
                    "Peta berisi nama dan ukuran file serta folder. Kalau dimatikan, cuma peta terbaru yang disimpan setelah Havus ditutup."
                )
                .font(.callout).foregroundStyle(.secondary)
                if model.saveFailed {
                    NoticeBanner(
                        tone: .warning, symbol: "exclamationmark.triangle",
                        message: Text("Peta di Mac ini gagal diperbarui. Data lama mungkin masih tersimpan."))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Design.pageMargin)
        }
    }

    private func timestamp(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(Format.locale))
    }

    private func prompt(_ message: Text) -> some View {
        NoticeBanner(tone: .neutral, symbol: "clock.arrow.circlepath", message: message) {
            Button("Pindai Lagi") { model.scan() }
        }
    }

    @ViewBuilder
    private func report(_ comparison: DiskUsageComparison) -> some View {
        if let delta = comparison.delta {
            difference(delta).font(Design.Typography.metric).accessibilityAddTraits(.isHeader)
        }
        if comparison.isPartial {
            NoticeBanner(
                tone: .neutral, symbol: "info.circle",
                message: Text(
                    "Cuma perubahan yang bisa dipastikan yang tampil. Beberapa item nggak terbaca atau rinciannya nggak tersimpan."
                ))
        }
        if comparison.changes.isEmpty {
            if !comparison.isPartial {
                Text("Ukuran file dan folder di sini nggak berubah.").foregroundStyle(.secondary)
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(comparison.changes) { change in
                    if let folder = change.after, folder.kind == .folder, folder.children != nil,
                        change.before?.children != nil
                    {
                        Button {
                            model.openComparedFolder(folder)
                        } label: {
                            row(change, opens: true)
                        }
                        .buttonStyle(.plain)
                        .rowHighlight()
                        .accessibilityHint("Buka folder ini")
                    } else {
                        row(change, opens: false)
                    }
                    if change.id != comparison.changes.last?.id { Divider() }
                }
            }
            .card()
        }
        if !comparison.otherFolders.isEmpty {
            DisclosureGroup("Telusuri folder lain") {
                ForEach(comparison.otherFolders) { folder in
                    Button {
                        model.openComparedFolder(folder)
                    } label: {
                        HStack {
                            Image(systemName: "folder").accessibilityHidden(true)
                            Text(verbatim: folder.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            RowChevron()
                        }
                        .frame(minHeight: Design.Row.compact)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .rowHighlight()
                    .accessibilityHint("Buka folder ini")
                }
            }
        }
    }

    private func difference(_ delta: Int64) -> Text {
        if delta > 0 { return Text("Bertambah \(Format.bytes(delta))") }
        if delta < 0 { return Text("Berkurang \(Format.bytes(-delta))") }
        return Text("Total ukuran tetap")
    }

    private func row(_ change: DiskUsageComparison.Change, opens: Bool) -> some View {
        HStack(spacing: Design.Spacing.m) {
            RowSymbol(symbol: change.delta > 0 ? "arrow.up.right" : "arrow.down.right")
            VStack(alignment: .leading, spacing: Design.Spacing.xxs) {
                Text(verbatim: change.id).font(Design.Typography.rowTitle).lineLimit(1).truncationMode(.middle)
                Group {
                    if let before = change.before, let after = change.after {
                        Text("Dari \(Format.bytes(before.bytes)) jadi \(Format.bytes(after.bytes))")
                    } else if change.before == nil {
                        Text("Baru di folder ini")
                    } else {
                        Text("Nggak ada lagi di folder ini")
                    }
                }
                .font(Design.Typography.rowDetail).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            difference(change.delta).font(Design.Typography.amount).fixedSize()
            RowChevron().opacity(opens ? 1 : 0)
        }
        .frame(minHeight: Design.Row.standard)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .help(change.id)
    }
}
