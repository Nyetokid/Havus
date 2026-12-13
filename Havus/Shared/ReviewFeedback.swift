import HavusCore
import SwiftUI

/// Old progress callbacks must not replace the state of a cancelled or subsequent scan.
@MainActor
@Observable
final class ScanTracker {
    private(set) var update: ScanUpdate?
    private var generation = 0

    func start() -> @Sendable (ScanUpdate) -> Void {
        generation += 1
        update = .discovering(0)
        return { [weak self, generation] value in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.update = value
            }
        }
    }

    func finish() {
        generation += 1
        update = nil
    }
}

struct ReviewProgress: View {
    let page: SidebarItem
    let tracker: ScanTracker
    let cancel: () -> Void

    var body: some View {
        switch tracker.update {
        case .comparing(let checked, let total):
            ScanProgress(
                symbol: page.symbol, title: Text("Lagi membandingkan isi file…"),
                fraction: Double(checked) / Double(max(1, total)), detail: Text("Diperiksa: \(checked) dari \(total)"),
                cancel: cancel)
        case .measuring(let count):
            ScanProgress(
                symbol: page.symbol, title: Text("Lagi menghitung hasil build dan dependensi…"),
                detail: Text("Diperiksa: \(count)"), cancel: cancel)
        case .discovering(let count):
            ScanProgress(
                symbol: page.symbol, title: Text("Lagi menelusuri folder…"), detail: Text("Diperiksa: \(count)"),
                cancel: cancel)
        case nil:
            ScanProgress(symbol: page.symbol, title: Text("Lagi dipindai…"), cancel: cancel)
        }
    }
}

/// Present a specific recovery path for each failed attempt. Retry only selects an item; it never moves it.
struct SkippedItems: View {
    let issues: [URL: ReviewedMove]
    let selected: Set<URL>
    let retry: (URL) -> Void

    @ViewBuilder var body: some View {
        if !issues.isEmpty {
            DisclosureGroup {
                ForEach(issues.keys.sorted(by: { $0.path < $1.path }), id: \.self) { url in
                    if let issue = issues[url] {
                        SkippedItemRow(url: url, issue: issue, selected: selected.contains(url), retry: retry)
                    }
                }
            } label: {
                Label("Dilewati: \(issues.count)", systemImage: "exclamationmark.triangle")
            }
            .padding(.vertical, Design.Spacing.m)
        }
    }
}

struct SkippedItemRow: View {
    let url: URL
    let issue: ReviewedMove
    let selected: Bool
    let retry: (URL) -> Void

    // A filename alone can't distinguish copies in different folders in the VoiceOver rotor.
    var retryLabel: LocalizedStringResource { "Pilih lagi: \(Format.path(url))" }

    var body: some View {
        HStack(spacing: Design.Spacing.m) {
            VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                Text(verbatim: Format.path(url)).textSelection(.enabled)
                Text(issue.explanation).font(.callout).foregroundStyle(.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if issue.canRetry {
                if selected {
                    Label("Dipilih", systemImage: "checkmark").fixedSize()
                } else {
                    Button("Pilih lagi") { retry(url) }
                        .fixedSize()
                        .accessibilityLabel(Text(retryLabel))
                }
            }
        }
        .padding(.vertical, Design.Spacing.s)
    }
}

extension ReviewedMove {
    fileprivate var explanation: LocalizedStringKey {
        switch self {
        case .changed: "File atau salinannya berubah, hilang, atau nggak bisa diverifikasi. Pindai ulang."
        case .blocked: "Item dilindungi atau pengecekan dibatalkan."
        case .running: "Browser masih berjalan. Tutup dulu, lalu pindai ulang."
        case .needsReview: "Item gagal diproses. Pindai ulang dan tinjau pilihan sebelum mencoba lagi."
        case .attached: "Keluarkan disk image di Finder, lalu pindai ulang."
        case .unknown: "Status DMG belum bisa diperiksa. Coba pindai ulang."
        case .permission: "Akses ditolak. Cek izin file sebelum memilih lagi."
        case .failed: "Gagal memindahkan item. Cek di Finder sebelum memilih lagi."
        case .moved: "Dipindah ke Tong Sampah"
        }
    }
}

struct ImageAvailabilityNote: View {
    let attached: Bool
    let unknown: Bool
    let rescan: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Design.Spacing.xs) {
                if attached { Text(ReviewedMove.attached.explanation) }
                if unknown { Text(ReviewedMove.unknown.explanation) }
            }
            .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Pindai Lagi", action: rescan)
        }
    }
}

struct AvailabilityTitle: View {
    let found: Int
    let available: Int
    let bytes: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xs) {
            if available > 0 {
                Text("\(Format.bytes(bytes)) bisa dipilih")
            } else {
                Text(found > 0 ? "Belum ada yang bisa dipilih" : "Nggak ada yang cocok")
            }
            Text("Ditemukan: \(found) · Bisa dipilih: \(available)")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// A locked item is still readable. Don't dim the reason or disable Finder when selection is unavailable.
struct ReviewToggle<Content: View>: View {
    let state: CheckState
    let enabled: Bool
    let toggle: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        if enabled {
            Button(action: toggle) { content }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isToggle)
                .accessibilityValue(state.accessibilityValue)
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}
