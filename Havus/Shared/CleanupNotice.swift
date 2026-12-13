import SwiftUI

struct CleanupSummary: Codable, Equatable, Sendable {
    var trashedCount = 0
    var deletedCount = 0
    var trashedBytes: Int64 = 0
    var deletedBytes: Int64 = 0
    var failedCount = 0
    var trashNeedsPermission = false

    var hasWarning: Bool { failedCount > 0 || trashNeedsPermission }
}

/// Keep feedback next to the reviewed list, including when a cleanup only partly succeeded.
struct CleanupNotice: View {
    let summary: CleanupSummary
    var onEmptyTrash: (() -> Void)?
    let dismiss: () -> Void

    var body: some View {
        let warning = summary.hasWarning
        NoticeBanner(
            tone: warning ? .warning : .success, symbol: warning ? "exclamationmark.triangle.fill" : "checkmark",
            title: summary.trashNeedsPermission ? Text("Butuh izin dulu") : nil,
            message: Text(verbatim: message)
        ) {
            if summary.trashedCount > 0, let onEmptyTrash {
                Button("Tinjau seluruh Tong Sampah…", action: onEmptyTrash)
            }
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Tutup pemberitahuan")
                .help("Tutup pemberitahuan")
        }
    }

    private var message: String {
        if summary.trashNeedsPermission {
            return String(
                localized:
                    "Buat ngosongin Tong Sampah, Havus butuh Akses Disk Penuh. Atau kosongin manual lewat Finder.")
        }
        var lines: [String] = []
        if summary.trashedCount > 0 {
            let size = Format.bytes(summary.trashedBytes)
            if onEmptyTrash != nil {
                lines.append(
                    String(
                        localized:
                            "\(size) masuk Tong Sampah. Tinjauan juga mencakup file lama."))
            } else {
                lines.append(String(localized: "\(size) udah dipindah ke Tong Sampah."))
            }
        }
        if summary.deletedCount > 0 {
            lines.append(
                String(
                    localized:
                        "Item yang dihapus permanen: \(summary.deletedCount) (\(Format.bytes(summary.deletedBytes)))."))
        }
        if summary.failedCount > 0 {
            if onEmptyTrash == nil {
                lines.append(
                    String(
                        localized:
                            "Ada cache yang dilewati. Keluar dari browser dan pindai ulang kalau foldernya berubah."))
            } else {
                lines.append(String(localized: "Dilewati: \(summary.failedCount)"))
            }
        }
        return lines.isEmpty ? String(localized: "Nggak ada yang perlu dibersihin.") : lines.joined(separator: " ")
    }
}

struct CleanupProgress: View {
    var body: some View {
        ProgressView().controlSize(.small)
        Text("Lagi dibersihin…").foregroundStyle(.secondary)
    }
}
