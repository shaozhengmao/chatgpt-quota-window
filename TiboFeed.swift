import Foundation

enum TiboFeed {
    private static let endpoint = URL(string: "https://codex-reset.com/api/forecast")!
    static let source = URL(string: "https://codex-reset.com/")!
    static let credit = "Data: codex-reset.com"
    static let interval: TimeInterval = 120
    private static let session = URLSession(configuration: .ephemeral)

    struct Snapshot {
        let lastReset: Date
        let upcoming: UpcomingReset?
    }

    struct UpcomingReset {
        let id: String
        let date: Date
        let timeZone: TimeZone
        let includesTime: Bool
        let expiresAt: Date

        var displayDate: String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.timeZone = timeZone
            formatter.dateFormat = includesTime ? "M月d日 HH:mm" : "M月d日"
            return formatter.string(from: date)
        }
    }

    private struct Forecast: Decodable {
        let lastResetAt: String
        let officialSignal: Signal?

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            lastResetAt = try fields.decode(String.self, forKey: .lastResetAt)
            // An unavailable announcement must not interrupt confirmed reset alerts.
            officialSignal = try? fields.decode(Signal.self, forKey: .officialSignal)
        }

        enum CodingKeys: String, CodingKey {
            case lastResetAt = "last_reset_at"
            case officialSignal = "official_signal"
        }
    }

    private struct Signal: Decodable {
        let tweetId: String
        let signalType: String
        let at: String
        let window: Window?

        enum CodingKeys: String, CodingKey {
            case tweetId = "tweet_id"
            case signalType = "signal_type"
            case at, window
        }
    }

    private struct Window: Decodable {
        let startAt: String
        let endAt: String
        let label: String
        let targetKind: String?
        let targetAt: String?
        let timeZone: String?

        enum CodingKeys: String, CodingKey {
            case startAt = "start_at"
            case endAt = "end_at"
            case targetKind = "target_kind"
            case targetAt = "target_at"
            case timeZone = "time_zone"
            case label
        }
    }

    enum FeedError: Error {
        case invalidResponse
        case rateLimited(retryAt: Date)
    }

    static func read() async throws -> Snapshot {
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("QuotaWindow/1.0 (native macOS client; local.quotawindow.menubar)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw FeedError.invalidResponse }
        if response.statusCode == 429 {
            throw FeedError.rateLimited(retryAt: retryDate(response.value(forHTTPHeaderField: "Retry-After")))
        }
        guard response.statusCode == 200 else { throw FeedError.invalidResponse }
        return try decode(data)
    }

    static func decode(_ data: Data, now: Date = .now, localZone: TimeZone = .current) throws -> Snapshot {
        let forecast = try JSONDecoder().decode(Forecast.self, from: data)
        guard let lastReset = parseDate(forecast.lastResetAt) else { throw FeedError.invalidResponse }
        let upcoming = upcomingReset(forecast.officialSignal, after: lastReset, now: now, localZone: localZone)
        return Snapshot(lastReset: lastReset, upcoming: upcoming)
    }

    private static func upcomingReset(
        _ signal: Signal?, after lastReset: Date, now: Date, localZone: TimeZone
    ) -> UpcomingReset? {
        guard let signal, !signal.tweetId.isEmpty, signal.signalType == "dated_commitment",
              let postedAt = parseDate(signal.at), postedAt > lastReset, postedAt <= now,
              let window = signal.window, !window.label.isEmpty,
              !window.label.localizedCaseInsensitiveContains("timing unspecified"),
              let start = parseDate(window.startAt), let end = parseDate(window.endAt),
              start < end, now < end else { return nil }

        // Relative deadlines (for example, “within an hour”) are windows, not clock times in the post.
        let relativeDeadline = window.targetKind == "deadline" && start == postedAt &&
            window.timeZone == nil && window.label.range(
                of: #"\d:\d{2}|\d\s*[ap]\.?m\.?"#, options: [.regularExpression, .caseInsensitive]
            ) == nil
        if !relativeDeadline, let kind = window.targetKind, let target = window.targetAt.flatMap(parseDate),
           start <= target, target <= end,
           kind == "center" || (kind == "deadline" && target == end) {
            return UpcomingReset(id: signal.tweetId, date: target, timeZone: localZone,
                                 includesTime: true, expiresAt: end)
        }

        // Calendar dates belong to the announcement's time zone when one is supplied.
        let zone = window.timeZone.flatMap(TimeZone.init(identifier:)) ?? localZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let day = calendar.dateInterval(of: .day, for: start), end <= day.end else { return nil }
        return UpcomingReset(id: signal.tweetId, date: start, timeZone: zone,
                             includesTime: false, expiresAt: end)
    }

    private static func parseDate(_ value: String) -> Date? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: value) { return date }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: value)
    }

    static func nextReset(_ latest: Date, after previous: Date?, now: Date = .now) -> Date? {
        guard latest <= now, previous.map({ latest > $0 }) ?? true else { return nil }
        return latest
    }

    private static func retryDate(_ value: String?, now: Date = .now) -> Date {
        let earliest = now.addingTimeInterval(interval)
        guard let value else { return earliest }
        if let seconds = Int(value), seconds >= 0 {
            return max(earliest, now.addingTimeInterval(TimeInterval(seconds)))
        }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return max(earliest, date.date(from: value) ?? earliest)
    }
}
