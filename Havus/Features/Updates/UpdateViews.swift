import HavusCore
import SwiftUI

/// On Ringkasan, when the last check found a newer version.
struct UpdateBanner: View {
    @Environment(UpdateCenter.self) private var updates

    var body: some View {
        if let update = updates.availableUpdate, !updates.isBannerHidden {
            NoticeBanner(
                tone: .success,
                symbol: "arrow.down",
                title: UpdateCopy.title(update),
                message: UpdateCopy.message(update)
            ) {
                Button("Lihat yang Baru") { updates.openChangelog(for: update.version) }
                Button("Nanti") { updates.isBannerHidden = true }
            }
        }
    }
}

/// "Cek Versi Baru" and its toggle, in the app menu right below "About Havus", where Mac apps keep them.
struct UpdateCommands: Commands {
    let updates: UpdateCenter

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Cek Versi Baru…") { updates.checkNow() }
                .disabled(updates.isChecking)
            Toggle(
                "Cek Versi Baru Otomatis",
                isOn: Binding(get: { updates.checksAutomatically }, set: { updates.setChecksAutomatically($0) })
            )
        }
    }
}

extension View {
    /// Answers "Cek Versi Baru…".
    func updateCheckAlert(_ updates: UpdateCenter) -> some View {
        modifier(UpdateCheckAlert(updates: updates))
    }

    /// Tells someone who used Havus before, once, that the daily check now goes to havus.web.id and is counted there.
    func updateNoticeAlert(_ updates: UpdateCenter) -> some View {
        modifier(UpdateNoticeAlert(updates: updates))
    }
}

/// Before the first counted check of someone who didn't see the welcome sheet's last step. Escape turns the check off.
private struct UpdateNoticeAlert: ViewModifier {
    let updates: UpdateCenter

    func body(content: Content) -> some View {
        content.alert(
            Text("Cek versi baru sekarang lewat havus.web.id"),
            isPresented: Binding(get: { updates.isShowingNotice }, set: { updates.isShowingNotice = $0 })
        ) {
            Button("Oke") { updates.answerNotice(keepsChecking: true) }
            Button("Matiin", role: .cancel) { updates.answerNotice(keepsChecking: false) }
        } message: {
            Text(
                "Sehari sekali, Havus nanya ke havus.web.id apakah ada versi baru, dan ceknya ikut dihitung biar ketahuan berapa Mac yang pakai Havus. Nggak ada ID atau data pribadi kamu yang dikirim. Bisa kamu matiin kapan aja di Pengaturan → Umum."
            )
        }
    }
}

private struct UpdateCheckAlert: ViewModifier {
    let updates: UpdateCenter

    func body(content: Content) -> some View {
        content.alert(
            title(updates.manualResult),
            isPresented: Binding(get: { updates.manualResult != nil }, set: { if !$0 { updates.manualResult = nil } }),
            presenting: updates.manualResult
        ) { result in
            switch result {
            case .available(let update):
                Button("Lihat yang Baru") { updates.openChangelog(for: update.version) }
                Button("Nanti", role: .cancel) {}
            case .published(let version):
                Button("Catatan Rilis") { updates.openChangelog(for: version) }
                Button("Oke", role: .cancel) {}
            case .upToDate, .failed:
                Button("Oke", role: .cancel) {}
            }
        } message: { result in
            message(result)
        }
    }

    private func title(_ result: UpdateCenter.CheckResult?) -> Text {
        switch result {
        case .available(let update): UpdateCopy.title(update)
        case .published(let version): Text("Rilis publik terbaru: \(version.description)")
        case .upToDate, nil: Text("Havus kamu udah yang terbaru")
        case .failed: Text("Nggak bisa ngecek versi baru")
        }
    }

    private func message(_ result: UpdateCenter.CheckResult) -> Text {
        switch result {
        case .available(let update): UpdateCopy.message(update)
        case .published:
            Text("Havus nggak bisa membandingkan build ini dengan rilis publik.")
        case .upToDate:
            if let current = updates.currentVersion {
                Text("Versi \(current.description) yang kamu pakai ini udah yang paling baru.")
            } else {
                Text("Versi yang kamu pakai ini udah yang paling baru.")
            }
        case .failed: Text("Cek koneksi internet kamu, lalu coba lagi nanti.")
        }
    }
}

/// Shared by the banner and the alert.
private enum UpdateCopy {
    static func title(_ update: UpdateCenter.Update) -> Text {
        Text("Havus \(update.version.description) udah ada")
    }

    static func message(_ update: UpdateCenter.Update) -> Text {
        Text(
            "Kamu masih pakai versi \(update.current.description). Lihat apa aja yang baru, sekalian cara update-nya, di havus.web.id."
        )
    }
}
