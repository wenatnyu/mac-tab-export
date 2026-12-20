import Foundation

enum Browser: String, CaseIterable, Identifiable, Sendable {
    case genspark = "Genspark", chrome = "Chrome", safari = "Safari"
    var id: String { rawValue }
    var bundleID: String {
        switch self {
        case .genspark: return "ai.mainfunc.genspark.browser.beta"
        case .chrome: return "com.google.Chrome"
        case .safari: return "com.apple.Safari"
        }
    }
}

enum MatchMode: String, CaseIterable, Identifiable {
    case contains = "关键词", regex = "正则表达式"
    var id: Self { self }
}

struct URLFilter: Equatable {
    var mode = MatchMode.contains
    var input = ""
    var caseSensitive = false

    func expression() throws -> NSRegularExpression? {
        guard mode == .regex, !input.isEmpty else { return nil }
        return try NSRegularExpression(pattern: input, options: caseSensitive ? [] : [.caseInsensitive])
    }

    // Match a Chinese keyword against both the original URL and its decoded text.
    // Regular expressions always see the exact URL that will be written to disk.
    func apply(to values: [String]) throws -> Selection {
        let regex = try expression()
        let options: String.CompareOptions = caseSensitive ? [.literal] : [.literal, .caseInsensitive]
        let keyword = input.trimmingCharacters(in: .whitespacesAndNewlines)
        func hasKeyword(_ url: String) -> Bool {
            if keyword.isEmpty || url.range(of: keyword, options: options) != nil { return true }
            guard url.contains("%"), let decoded = url.removingPercentEncoding else { return false }
            return decoded.range(of: keyword, options: options) != nil
        }
        var seen = Set<Data>()
        var result = Selection(total: values.count)
        let deadline = ProcessInfo.processInfo.systemUptime + 3.0
        for url in values {
            try Task.checkCancellation()
            if let regex {
                var found = false
                var timedOut = false
                regex.enumerateMatches(in: url, options: .reportProgress,
                                       range: NSRange(url.startIndex..., in: url)) { match, _, stop in
                    if match != nil {
                        found = true
                        stop.pointee = true
                    } else if Task.isCancelled || ProcessInfo.processInfo.systemUptime > deadline {
                        timedOut = true
                        stop.pointee = true
                    }
                }
                try Task.checkCancellation()
                if timedOut { throw FilterError.tooSlow }
                if !found { continue }
            } else if !hasKeyword(url) {
                continue
            }
            result.matched += 1
            // URL paths, queries, fragments, and even their spelling may be significant.
            if seen.insert(Data(url.utf8)).inserted { result.urls.append(url) }
        }
        return result
    }
}

enum FilterError: Error { case tooSlow }

struct Selection {
    let total: Int
    var matched = 0
    var urls: [String] = []
    var duplicates: Int { matched - urls.count }
    var text: String { urls.isEmpty ? "" : urls.joined(separator: "\n") + "\n" }

    func write(to destination: URL) throws {
        try Data(text.utf8).write(to: destination, options: .atomic)
    }

    static func suggestedName(for browsers: [Browser], at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let prefix = browsers.map(\.rawValue).joined(separator: "-")
        return "\(prefix)-标签页-\(formatter.string(from: date)).txt"
    }
}
