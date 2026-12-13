import AppKit
import SwiftUI

struct CleanupHistoryView: View {
    @Bindable var history: CleanupHistory
    @State private var confirmingClear = false

    var body: some View {
        RowList {
            VStack(alignment: .leading, spacing: Design.Spacing.s) {
                Toggle("Simpan riwayat pembersihan", isOn: $history.enabled)
                    .toggleStyle(.switch)
                Text(
                    "Hanya \(CleanupHistory.limit) ringkasan terakhir yang disimpan di Mac ini, tanpa nama file atau lokasi. Mematikan pencatatan nggak menghapus riwayat lama."
                )
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Text(
                    "Riwayat nggak bisa memulihkan file. Buka Tong Sampah di Finder, klik kanan file yang masih ada, lalu pilih Kembalikan."
                )
                .font(.callout).foregroundStyle(.secondary)
                if !history.enabled && !history.entries.isEmpty {
                    Label("Pencatatan mati. Hanya riwayat lama yang tampil.", systemImage: "pause.circle")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Design.pageMargin)
        } content: {
            if history.entries.isEmpty {
                Text(
                    history.enabled
                        ? "Pencatatan aktif. Pembersihan berikutnya akan muncul di sini."
                        : "Pencatatan mati. Aktifkan untuk menyimpan ringkasan berikutnya."
                )
                .foregroundStyle(.secondary).padding(.vertical, Design.Spacing.l)
            }
            ForEach(history.entries) { entry in
                row(entry)
                if entry.id != history.entries.last?.id { Divider() }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Buka Tong Sampah") { NSWorkspace.shared.open(URL.trashDirectory) }
                Button("Hapus riwayat…") { confirmingClear = true }
                    .disabled(history.entries.isEmpty)
            }
        }
        .confirmationDialog("Hapus riwayat pembersihan?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Hapus riwayat", role: .destructive) { history.clear() }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Cuma ringkasannya yang dihapus. Isi Tong Sampah nggak berubah.")
        }
    }

    private func warning(_ text: Text) -> some View {
        Label {
            text
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
        }
    }

    private func row(_ entry: CleanupHistory.Entry) -> some View {
        let summary = entry.summary
        return HStack(alignment: .top, spacing: Design.Spacing.m) {
            RowSymbol(symbol: entry.source.symbol)
            VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                Text(entry.source.title).font(Design.Typography.rowTitle)
                if summary.trashedCount > 0 {
                    Text("Masuk Tong Sampah: \(summary.trashedCount) (\(Format.bytes(summary.trashedBytes)))")
                }
                if summary.deletedCount > 0 {
                    Text("Item yang dihapus permanen: \(summary.deletedCount) (\(Format.bytes(summary.deletedBytes))).")
                }
                if summary.failedCount > 0 {
                    warning(Text("Dilewati: \(summary.failedCount)"))
                }
                if summary.trashNeedsPermission {
                    warning(Text("Tong Sampah nggak bisa dibaca sepenuhnya."))
                }
            }
            Spacer()
            Text(entry.date, format: .dateTime.day().month().year().hour().minute())
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.vertical, Design.Spacing.m)
        .accessibilityElement(children: .combine)
    }
}
