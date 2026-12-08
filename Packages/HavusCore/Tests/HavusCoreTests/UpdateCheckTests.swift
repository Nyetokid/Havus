import Foundation
import Testing

@testable import HavusCore

struct AppVersionTests {
    @Test func readsVersionsAndReleaseTags() {
        #expect(AppVersion("0.1.0") == AppVersion(major: 0, minor: 1, patch: 0))
        #expect(AppVersion("v0.2.0") == AppVersion(major: 0, minor: 2, patch: 0))
        #expect(AppVersion("v12.34.56")?.description == "12.34.56")
    }

    @Test(arguments: [
        "", "v", "1", "1.2", "1.2.3.4", "1..3", ".1.2", "1.2.", "V1.2.3", "vv1.2.3", " 1.2.3", "1.2.3 ",
        "1.2.3-beta", "1.2.3+4", "-1.2.3", "+1.2.3", "1.2.x", "１.2.3", "1.2.٣", "1234567890.0.0",
    ])
    func rejectsAnythingButXYZ(text: String) {
        #expect(AppVersion(text) == nil)
    }

    @Test func comparesNumberByNumber() throws {
        let versions = try ["0.1.9", "0.1.10", "0.2.0", "0.10.0", "1.0.0"].map { try #require(AppVersion($0)) }

        #expect(versions == versions.sorted())
        #expect(AppVersion("v0.2.0") == AppVersion("0.2.0"))
        #expect(try #require(AppVersion("0.1.0")) < #require(AppVersion("0.1.1")))
    }
}

struct UpdateCheckTests {
    @Test func linksToTheChangelogInTheLanguageHavusRunsIn() throws {
        let version = try #require(AppVersion("0.3.0"))
        let link = { (language: String?) in UpdateCheck.changelogURL(for: version, language: language)?.absoluteString }

        #expect(link("en") == "https://havus.web.id/en/changelog/#v0.3.0")
        #expect(link("en-GB") == "https://havus.web.id/en/changelog/#v0.3.0")
        #expect(link("id") == "https://havus.web.id/changelog/#v0.3.0")
        // Languages the site doesn't have get the Indonesian page, like the app falls back to Indonesian.
        #expect(link("de") == "https://havus.web.id/changelog/#v0.3.0")
        #expect(link(nil) == "https://havus.web.id/changelog/#v0.3.0")
    }

    @Test func linksToTheWebsiteInTheLanguageHavusRunsIn() {
        let link = { (language: String?) in Website.home(language: language)?.absoluteString }

        #expect(link("en") == "https://havus.web.id/en/")
        #expect(link("en-GB") == "https://havus.web.id/en/")
        #expect(link("id") == "https://havus.web.id/")
        #expect(link("de") == "https://havus.web.id/")
        #expect(link(nil) == "https://havus.web.id/")
    }

    private func response(_ statusCode: Int) throws -> HTTPURLResponse {
        try #require(
            HTTPURLResponse(
                url: UpdateCheck.latestRequest().url ?? UpdateCheck.server, statusCode: statusCode, httpVersion: nil,
                headerFields: nil))
    }

    private func answer(_ json: String) -> Data { Data(json.utf8) }

    @Test func readsTheNewestVersion() throws {
        #expect(
            try UpdateCheck.latestVersion(from: answer(#"{"latest": "0.5.0"}"#), response: response(200))
                == AppVersion("0.5.0"))
        // The site may grow other fields; they're ignored.
        #expect(
            try UpdateCheck.latestVersion(from: answer(#"{"latest": "1.2.3", "note": "hi"}"#), response: response(200))
                == AppVersion("1.2.3"))
    }

    @Test func anAnswerWithoutAVersionNamesNone() throws {
        // Still a 200: a counted check was counted, but there's nothing to tell the user.
        for json in [#"{"latest": null}"#, #"{"latest": "0.5"}"#, #"{"latest": "0.5.0-beta"}"#, "{}", "<html>", ""] {
            #expect(try UpdateCheck.latestVersion(from: answer(json), response: response(200)) == nil, "\(json)")
        }
    }

    @Test func reportsHTTPErrors() throws {
        // 400: a check the site can't read. 429: its rate limit. 502: its counter is down.
        for statusCode in [400, 404, 429, 500, 502] {
            #expect(throws: UpdateCheck.Failure.httpStatus(statusCode)) {
                try UpdateCheck.latestVersion(from: answer(#"{"latest": "0.5.0"}"#), response: response(statusCode))
            }
        }
    }

    @Test func countedCheckNamesVersionsDayAndFlagsOnly() throws {
        let version = try #require(AppVersion("0.5.0"))
        let flags = UpdateCheck.Flags(isNew: true, firstOfWeek: true, firstOfMonth: true)
        let request = try #require(
            UpdateCheck.countedRequest(version: version, macOS: "27.2", day: "2026-12-08", flags: flags))

        #expect(
            request.url?.absoluteString == "https://havus.web.id/v1/check?v=0.5.0&os=27.2&d=2026-12-08&new=1&w=1&m=1")
        expectsNothingAboutTheMac(request)

        let later = try #require(
            UpdateCheck.countedRequest(
                version: version, macOS: "27.2", day: "2026-12-09",
                flags: UpdateCheck.Flags(isNew: false, firstOfWeek: false, firstOfMonth: false)))
        #expect(later.url?.absoluteString == "https://havus.web.id/v1/check?v=0.5.0&os=27.2&d=2026-12-09")
    }

    @Test func uncountedCheckNamesNothing() {
        let request = UpdateCheck.latestRequest()

        #expect(request.url?.absoluteString == "https://havus.web.id/v1/latest")
        expectsNothingAboutTheMac(request)
    }

    @Test func aTestCollectorGetsTheSameRequests() throws {
        let server = try #require(URL(string: "http://127.0.0.1:8790"))
        let version = try #require(AppVersion("0.5.0"))
        let flags = UpdateCheck.Flags(isNew: false, firstOfWeek: true, firstOfMonth: false)

        #expect(
            UpdateCheck.countedRequest(
                server: server, version: version, macOS: "15.7", day: "2026-12-08", flags: flags)?
                .url?.absoluteString == "http://127.0.0.1:8790/v1/check?v=0.5.0&os=15.7&d=2026-12-08&w=1")
        #expect(UpdateCheck.latestRequest(server: server).url?.absoluteString == "http://127.0.0.1:8790/v1/latest")
    }

    private func expectsNothingAboutTheMac(_ request: URLRequest) {
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(!request.httpShouldHandleCookies)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        // Replace the defaults, which would name the macOS build and the user's languages.
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Havus")
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == "en")
        #expect(request.allHTTPHeaderFields?.count == 3, "only User-Agent, Accept-Language and Accept")
    }

    @Test func macOSVersionIsMajorAndMinorOnly() {
        #expect(
            UpdateCheck.macOSVersion(OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1))
                == "27.2")
        #expect(
            UpdateCheck.macOSVersion(OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0))
                == "14.0")
    }

    @Test func daysAreUTC() {
        // 2026-12-08 23:30 in Jakarta (UTC+7) is still the 8th in UTC; 06:59 the next morning too.
        #expect(UpdateCheck.day(of: Date(timeIntervalSince1970: 1_796_747_400)) == "2026-12-08")
        #expect(UpdateCheck.day(of: Date(timeIntervalSince1970: 1_796_774_340)) == "2026-12-08")
        // 07:00 in Jakarta starts the 9th.
        #expect(UpdateCheck.day(of: Date(timeIntervalSince1970: 1_796_774_400)) == "2026-12-09")
    }

    @Test func flagsComeFromTheLastCountedDayAlone() {
        let flags = { (last: String?, today: String) -> [Bool] in
            let flags = UpdateCheck.flags(lastCountedDay: last, today: today)
            return [flags.isNew, flags.firstOfWeek, flags.firstOfMonth]
        }

        #expect(flags(nil, "2026-12-08") == [true, true, true], "the install's first check")
        #expect(flags("2026-12-07", "2026-12-08") == [false, false, false], "Monday, then Tuesday")
        #expect(flags("2026-12-06", "2026-12-07") == [false, true, false], "Sunday, then Monday: a new ISO week")
        #expect(flags("2026-11-30", "2026-12-01") == [false, false, true], "a new month in the same week")
        #expect(flags("2026-11-28", "2026-12-01") == [false, true, true], "a new week and a new month")
        #expect(flags("2026-12-31", "2027-01-01") == [false, false, true], "New Year inside ISO week 53")
        #expect(flags("2025-12-08", "2026-12-08") == [false, true, true], "a year later")
        #expect(flags("garbage", "2026-12-08") == [false, true, true], "an unreadable day isn't a new install")
    }

    @Test func dailyCheckIsCountedOncePerUTCDay() {
        // 2026-12-08 12:00 UTC.
        let now = Date(timeIntervalSince1970: 1_796_731_200)

        #expect(UpdateCheck.isDue(lastCountedDay: nil, lastFailure: nil, now: now))
        #expect(!UpdateCheck.isDue(lastCountedDay: "2026-12-08", lastFailure: nil, now: now))
        #expect(UpdateCheck.isDue(lastCountedDay: "2026-12-07", lastFailure: nil, now: now))
        // A clock set back to yesterday asks again; the site counts the check on today or yesterday only.
        #expect(UpdateCheck.isDue(lastCountedDay: "2026-12-09", lastFailure: nil, now: now))
    }

    @Test func failedCheckWaitsAQuarterOfAnHour() {
        let now = Date(timeIntervalSince1970: 1_796_731_200)
        let minute: TimeInterval = 60

        #expect(!UpdateCheck.isDue(lastCountedDay: nil, lastFailure: now - 14 * minute, now: now))
        #expect(UpdateCheck.isDue(lastCountedDay: nil, lastFailure: now - 15 * minute, now: now))
        // The clock was set back: don't wait for the failure to come around.
        #expect(UpdateCheck.isDue(lastCountedDay: nil, lastFailure: now + 60 * minute, now: now))
    }
}
