import Foundation

/// Asks havus.web.id for the newest Havus version. This is the only network request Havus makes (see
/// docs/architecture.md).
///
/// Once a day the site counts the request, to know how many Macs use Havus. That check names Havus's and macOS's
/// versions, the UTC day, and whether it is this install's first counted check ever, of the ISO week and of the
/// month, worked out from the day of the last counted check. Nothing identifies the Mac: no ID is made or kept, and
/// the site keeps only daily counts by country. Any other request asks for the newest version and says nothing else.
///
/// Every request carries no cookies, skips the cache, and has fixed `User-Agent` and `Accept-Language` headers
/// instead of the default ones, which would name the macOS build and the user's languages.
public enum UpdateCheck {
    /// Where Havus asks. Debug builds can ask a collector on the developer's Mac instead (see UpdateCenter).
    // swift-format-ignore: NeverForceUnwrap
    public static let server = URL(string: "https://havus.web.id")!

    /// A check that failed is tried again no sooner than this.
    public static let retryInterval: TimeInterval = 15 * 60

    public enum Failure: Error, Equatable {
        /// The site answered with an error, e.g. 429 when its rate limit is reached, or 502 while its counter is down.
        case httpStatus(Int)
    }

    /// Whether a counted check is the install's first ever, of the ISO week and of the month, in UTC.
    public struct Flags: Equatable, Sendable {
        public var isNew: Bool
        public var firstOfWeek: Bool
        public var firstOfMonth: Bool

        public init(isNew: Bool, firstOfWeek: Bool, firstOfMonth: Bool) {
            self.isNew = isNew
            self.firstOfWeek = firstOfWeek
            self.firstOfMonth = firstOfMonth
        }
    }

    // MARK: - When

    /// Whether the daily check is due: none was counted on this UTC day, and the last one that failed, if any, was a
    /// while ago.
    public static func isDue(lastCountedDay: String?, lastFailure: Date?, now: Date = .now) -> Bool {
        guard lastCountedDay != day(of: now) else { return false }
        guard let lastFailure else { return true }
        let elapsed = now.timeIntervalSince(lastFailure)
        // A clock that was set back leaves the failure in the future; don't wait for it to come around.
        return elapsed >= retryInterval || elapsed < 0
    }

    /// Worked out from the day of the last counted check alone, so no identifier is needed to count installs, or Macs
    /// in a week or a month.
    public static func flags(lastCountedDay: String?, today: String) -> Flags {
        guard let lastCountedDay, let last = date(of: lastCountedDay), let now = date(of: today) else {
            return Flags(isNew: lastCountedDay == nil, firstOfWeek: true, firstOfMonth: true)
        }
        let week = { (date: Date) -> [Int] in
            let parts = utc.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return [parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0]
        }
        return Flags(
            isNew: false, firstOfWeek: week(last) != week(now),
            firstOfMonth: lastCountedDay.prefix(7) != today.prefix(7))
    }

    /// A moment's UTC day, as YYYY-MM-DD: the day the site counts a check on.
    public static func day(of date: Date) -> String {
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The ISO calendar in UTC: weeks start on Monday, and days as the site counts them.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        return calendar
    }()

    private static func date(of day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    // MARK: - Requests

    /// The counted check, `GET /v1/check?v=0.5.0&os=27.2&d=2026-12-08&new=1&w=1&m=1`. `day` is the UTC day the flags
    /// were worked out for: the site counts the check on it, so one that waited for the network past midnight isn't
    /// counted on the next day as well.
    public static func countedRequest(
        server: URL = UpdateCheck.server, version: AppVersion, macOS: String = UpdateCheck.macOSVersion(), day: String,
        flags: Flags
    ) -> URLRequest? {
        var components = URLComponents(url: server.appending(path: "v1/check"), resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "v", value: version.description), URLQueryItem(name: "os", value: macOS),
            URLQueryItem(name: "d", value: day),
        ]
        if flags.isNew { items.append(URLQueryItem(name: "new", value: "1")) }
        if flags.firstOfWeek { items.append(URLQueryItem(name: "w", value: "1")) }
        if flags.firstOfMonth { items.append(URLQueryItem(name: "m", value: "1")) }
        components?.queryItems = items
        return components?.url.map { request($0) }
    }

    /// The newest version without being counted, `GET /v1/latest`: nothing about the Mac, not even Havus's version.
    public static func latestRequest(server: URL = UpdateCheck.server) -> URLRequest {
        request(server.appending(path: "v1/latest"))
    }

    /// macOS's major and minor version, such as `27.2`: the patch level says nothing worth counting.
    public static func macOSVersion(
        _ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> String {
        "\(version.majorVersion).\(version.minorVersion)"
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        // The same for every Mac: the defaults would name the macOS build and the user's languages.
        request.setValue("Havus", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    // MARK: - The answer

    /// Sends a check and reads the answer. A check that returns, rather than throws, was counted if it was a counted
    /// one, even when the answer names no version.
    public static func send(_ request: URLRequest) async throws -> AppVersion? {
        let (data, response) = try await session.data(for: request)
        return try latestVersion(from: data, response: response)
    }

    /// Reads the site's answer, `{"latest": "0.5.0"}`: the newest version, or nil when it names none, as when the
    /// site can't read its own release list. Anything else in it is ignored.
    public static func latestVersion(from data: Data, response: URLResponse) throws -> AppVersion? {
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else { throw Failure.httpStatus(statusCode) }
        return (try? JSONDecoder().decode(Answer.self, from: data))?.latest.flatMap(AppVersion.init)
    }

    private struct Answer: Decodable {
        let latest: String?
    }

    /// Where Havus links for `version`: the release on the changelog at havus.web.id, anchored by its tag (`#v0.3.0`).
    /// The site has the changelog in English too, under /en/, so the link follows the language Havus runs in,
    /// `language` (such as `en` or `id`, from `Bundle.main.preferredLocalizations`). Any other language gets the
    /// Indonesian page, just as the app falls back to Indonesian.
    public static func changelogURL(for version: AppVersion, language: String?) -> URL? {
        var components = URLComponents(
            string: Website.isEnglish(language)
                ? "https://havus.web.id/en/changelog/" : "https://havus.web.id/changelog/")
        components?.fragment = "v\(version)"
        return components?.url
    }

    /// Keeps nothing between checks: no cookies, no cache, no credentials.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()
}
