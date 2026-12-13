import AppKit
import HavusCore
import Observation
import os

/// Lets the user know when a newer Havus is out. Havus can't install it by itself, so it links to the release on the
/// changelog at havus.web.id, in the language Havus runs in. The page also has the download and the update steps.
///
/// Once a day Havus asks havus.web.id by itself, and the site counts that check to know how many Macs use Havus,
/// without any ID (`UpdateCheck`). The daily check is on unless the user turns it off, and doesn't run until the user
/// has been told what it sends: on the welcome sheet's last step, or in a notice, once, for those who used Havus
/// before. "Cek Versi Baru…" asks without being counted when the day's check was counted already, or when the
/// daily check is off.
@MainActor
@Observable
final class UpdateCenter {
    /// A version newer than the running one.
    struct Update: Equatable {
        let version: AppVersion
        let current: AppVersion
    }

    enum CheckResult: Equatable {
        case available(Update)
        case published(AppVersion)
        case upToDate
        case failed
    }

    /// The running version, from `CFBundleShortVersionString`. Without one, Havus never claims an update and is never
    /// counted.
    let currentVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        .flatMap(AppVersion.init)

    /// Whether Havus checks once a day by itself. On unless the user turned it off.
    private(set) var checksAutomatically: Bool
    /// Whether the user chose either way, on the welcome sheet or with the switch.
    private(set) var hasChosenAutomaticChecks: Bool
    /// Whether the user has been told that the daily check goes to havus.web.id and is counted there.
    private(set) var hasSeenNotice: Bool
    /// The notice for those who used Havus before, or who turn the check on without having seen it, is on screen.
    var isShowingNotice = false
    private(set) var isChecking = false
    /// The answer to a check the user started from the menu, shown in an alert.
    var manualResult: CheckResult?
    /// "Nanti" hides the banner until the next launch.
    var isBannerHidden = false

    /// The newest version the last check found, kept between launches.
    private var latestVersion: AppVersion?
    /// The UTC day of the last counted check, the only thing kept about the checks: the next one's flags come from it.
    private var lastCountedDay: String?
    /// When a check last failed in this session, so that Havus coming to the front doesn't ask again at once.
    private var lastFailure: Date?
    private let defaults: UserDefaults
    private let server: URL
    /// False in debug builds, unless they ask a collector on the developer's Mac.
    private let counts: Bool

    init(defaults: UserDefaults = .standard, server: URL = UpdateCenter.server, counts: Bool = UpdateCenter.counts) {
        self.defaults = defaults
        self.server = server
        self.counts = counts
        // On unless set: whoever turned it off, or answered "Nggak Usah" back when it was opt-in, keeps it off.
        checksAutomatically = defaults.object(forKey: Key.automatic) == nil || defaults.bool(forKey: Key.automatic)
        hasChosenAutomaticChecks = defaults.bool(forKey: Key.chosen)
        hasSeenNotice = defaults.bool(forKey: Key.noticeSeen)
        latestVersion = defaults.string(forKey: Key.latestVersion).flatMap(AppVersion.init)
        lastCountedDay = defaults.string(forKey: Key.lastCountedDay)
        // The time of the last attempt, kept by the opt-in check that asked GitHub. Nothing reads it anymore.
        defaults.removeObject(forKey: Key.lastCheck)
    }

    /// Where Havus asks. A debug build asks a collector on the developer's Mac when started with
    /// `HAVUS_CHECK_SERVER=http://127.0.0.1:8790`, and otherwise asks havus.web.id only from the menu, uncounted.
    static var server: URL {
        #if DEBUG
            testServer ?? UpdateCheck.server
        #else
            UpdateCheck.server
        #endif
    }

    static var counts: Bool {
        #if DEBUG
            testServer != nil
        #else
            true
        #endif
    }

    #if DEBUG
        private static let testServer = ProcessInfo.processInfo.environment["HAVUS_CHECK_SERVER"]
            .flatMap(URL.init(string:))
    #endif

    /// An explicitly configured test collector still exercises the normal version comparison in Debug.
    var isDevelopmentBuild: Bool { Bundle.main.isDevelopmentBuild && !counts }

    /// Use the same comparison for the cached version and a fresh manual check. A checkout's placeholder
    /// version says nothing about whether the code is ahead of the published release.
    var versionStatus: CheckResult? {
        guard let latestVersion else { return nil }
        guard !isDevelopmentBuild, let currentVersion else { return .published(latestVersion) }
        guard latestVersion > currentVersion else { return .upToDate }
        return .available(Update(version: latestVersion, current: currentVersion))
    }

    var isUpToDate: Bool { versionStatus == .upToDate }

    var availableUpdate: Update? {
        guard case .available(let update) = versionStatus else { return nil }
        return update
    }

    /// The switch in the app menu and in Pengaturan. Turned on by someone who hasn't seen the notice, it waits for it.
    func setChecksAutomatically(_ isOn: Bool) {
        choose(isOn)
        if isOn && !hasSeenNotice {
            isShowingNotice = true
        } else {
            checkIfDue()
        }
    }

    /// The welcome sheet offers manual checks or automatic checks. The separate notice uses Oke/Matiin.
    func finishWelcome(checksAutomatically isOn: Bool) {
        Log.updates.notice("Welcome sheet: the daily update check is \(isOn ? "on" : "off", privacy: .public)")
        choose(isOn)
        noticeWasSeen()
    }

    /// At launch, when the welcome sheet isn't shown: tells someone who used Havus before, once, that the daily check
    /// now goes to havus.web.id and is counted. Returns whether the notice is showing.
    func showNoticeIfNeeded() -> Bool {
        guard checksAutomatically, !hasSeenNotice else { return false }
        isShowingNotice = true
        return true
    }

    /// The notice's answer: "Oke" keeps the daily check on, "Matiin" turns it off.
    func answerNotice(keepsChecking: Bool) {
        Log.updates.notice("Update check notice: \(keepsChecking ? "kept on" : "turned off", privacy: .public)")
        if !keepsChecking {
            choose(false)
        }
        noticeWasSeen()
    }

    /// The daily check: runs while it's on and the user knows about it, at most once a UTC day, and a quarter of an
    /// hour after one that failed at the earliest.
    func checkIfDue() {
        guard counts, checksAutomatically, hasSeenNotice,
            UpdateCheck.isDue(lastCountedDay: lastCountedDay, lastFailure: lastFailure)
        else { return }
        check(manual: false)
    }

    /// "Cek Versi Baru…": always asks, then answers in an alert.
    func checkNow() {
        check(manual: true)
    }

    func openChangelog(for version: AppVersion) {
        // macOS picks the language Havus runs in from the user's languages; the changelog follows it.
        guard let url = UpdateCheck.changelogURL(for: version, language: Bundle.main.preferredLocalizations.first)
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func choose(_ isOn: Bool) {
        checksAutomatically = isOn
        hasChosenAutomaticChecks = true
        defaults.set(isOn, forKey: Key.automatic)
        defaults.set(true, forKey: Key.chosen)
    }

    private func noticeWasSeen() {
        isShowingNotice = false
        hasSeenNotice = true
        defaults.set(true, forKey: Key.noticeSeen)
        checkIfDue()
    }

    private func check(manual: Bool) {
        guard !isChecking else { return }
        let today = UpdateCheck.day(of: .now)
        let counted = countedRequest(today: today)
        let request = counted ?? UpdateCheck.latestRequest(server: server)
        isChecking = true

        Task {
            defer { isChecking = false }
            do {
                let latest = try await UpdateCheck.send(request)
                lastFailure = nil
                if counted != nil {
                    // Counted, whatever the answer says: the next count is due tomorrow.
                    lastCountedDay = today
                    defaults.set(today, forKey: Key.lastCountedDay)
                }
                Log.updates.notice(
                    "Update check (\(counted != nil ? "counted" : "not counted", privacy: .public)): the latest version is \(latest?.description ?? "unknown", privacy: .public)"
                )
                if let latest {
                    latestVersion = latest
                    defaults.set(latest.description, forKey: Key.latestVersion)
                }
                if manual {
                    manualResult = latest == nil ? .failed : versionStatus
                }
            } catch {
                lastFailure = .now
                // The site's status code for its own failures, the domain and code of a network error otherwise.
                let reason =
                    (error as? UpdateCheck.Failure).map { String(describing: $0) }
                    ?? "\((error as NSError).domain) \((error as NSError).code)"
                Log.updates.error("Update check failed: \(reason, privacy: .public)")
                if manual {
                    manualResult = .failed
                }
            }
        }
    }

    /// The counted check, when this one is to be counted: once a UTC day, while the daily check is on and the user
    /// knows about it. Any other check only asks for the newest version.
    private func countedRequest(today: String) -> URLRequest? {
        guard counts, checksAutomatically, hasSeenNotice, lastCountedDay != today, let currentVersion else {
            return nil
        }
        return UpdateCheck.countedRequest(
            server: server, version: currentVersion, day: today,
            flags: UpdateCheck.flags(lastCountedDay: lastCountedDay, today: today))
    }

    private enum Key {
        static let automatic = "UpdateCheck.automatic"
        static let chosen = "UpdateCheck.chosen"
        static let noticeSeen = "UpdateCheck.noticeSeen"
        static let latestVersion = "UpdateCheck.latestVersion"
        static let lastCountedDay = "UpdateCheck.lastCountedDay"
        static let lastCheck = "UpdateCheck.lastCheck"
    }
}
