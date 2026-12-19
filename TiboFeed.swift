import Foundation

enum TiboFeed {
    private static let endpoint = URL(string: "https://codex-reset.com/api/forecast")!
    static let source = URL(string: "https://codex-reset.com/")!
    static let credit = "Data: codex-reset.com"
    static let interval: TimeInterval = 120
    private static let session = URLSession(configuration: .ephemeral)

    private struct Forecast: Decodable {
        let lastResetAt: String

        enum CodingKeys: String, CodingKey {
            case lastResetAt = "last_reset_at"
        }
    }

    enum FeedError: Error {
        case invalidResponse
        case rateLimited(retryAt: Date)
    }

    static func read() async throws -> Date {
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("QuotaWindow/1.0 (native macOS client; local.quotawindow.menubar)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw FeedError.invalidResponse }
        if response.statusCode == 429 {
            throw FeedError.rateLimited(retryAt: retryDate(response.value(forHTTPHeaderField: "Retry-After")))
        }
        guard response.statusCode == 200 else { throw FeedError.invalidResponse }
        return try confirmedDate(in: data)
    }

    static func confirmedDate(in data: Data) throws -> Date {
        let forecast = try JSONDecoder().decode(Forecast.self, from: data)
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: forecast.lastResetAt) { return date }
        parser.formatOptions = [.withInternetDateTime]
        guard let date = parser.date(from: forecast.lastResetAt) else { throw FeedError.invalidResponse }
        return date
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
