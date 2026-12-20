import Foundation

@main
enum ExportTests {
    static func main() async throws {
        let one = "https://example.com/ABC?q=1#top"
        let two = "https://example.com/abc?q=1#top"
        let chinese = "https://test.org/%E6%B5%8B%E8%AF%95"
        let tabURLs = [one, two, one, chinese, "about:blank", one + "2", "https://例子.test/测试?b=1&c=2"]
        let all = try URLFilter().apply(to: tabURLs)
        precondition(all.total == 7 && all.matched == 7 && all.duplicates == 1)
        precondition(all.urls == [one, two, chinese, "about:blank", one + "2", tabURLs.last!])
        let literal = try URLFilter(input: "abc?").apply(to: tabURLs)
        precondition(literal.urls == [one, two, one + "2"])
        let exact = try URLFilter(input: "abc", caseSensitive: true).apply(to: tabURLs)
        precondition(exact.urls == [two])
        let encoded = try URLFilter(input: "测试").apply(to: tabURLs)
        precondition(encoded.urls == [chinese, tabURLs.last!])
        let pattern = try URLFilter(mode: .regex, input: #"^https?://example\.com/abc\?q=1#top$"#).apply(to: tabURLs)
        precondition(pattern.urls == [one, two] && pattern.matched == 3 && pattern.duplicates == 1)
        let detailed = try URLFilter(mode: .regex, input: #"^https?://example\.com/ABC\?"#, caseSensitive: true).apply(to: tabURLs)
        precondition(detailed.urls == [one, one + "2"])
        let empty = try URLFilter(mode: .regex, input: "").apply(to: tabURLs)
        precondition(empty.urls == all.urls)
        let none = try URLFilter(input: "does-not-exist").apply(to: tabURLs)
        precondition(none.text.isEmpty && none.urls.isEmpty)
        let unicode = try URLFilter(mode: .regex, input: "测试").apply(to: tabURLs)
        precondition(unicode.urls == [tabURLs.last!])
        do {
            _ = try URLFilter(mode: .regex, input: "(").apply(to: tabURLs)
            fatalError("invalid regex accepted")
        } catch {}
        print("PASS filters, exact deduplication, order, empty results and Unicode")

        for number in [-1743, -1744, -600, -1712, -1728] {
            let failure = BrowserFailure(browser: .genspark, code: number)
            precondition(failure.permissionRequired == [-1743, -1744].contains(number))
        }
        let large = (1...5000).map { "https://example.org/\($0)?query=a,b" }
        let bulk = try URLFilter().apply(to: large + large)
        precondition(bulk.urls == large && bulk.duplicates == 5000)
        print("PASS Apple Event error codes and 10,000 input rows")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(Selection.suggestedName(for: [.genspark, .safari]))
        precondition(file.pathExtension == "txt" && file.lastPathComponent.hasPrefix("Genspark-Safari-"))
        try all.write(to: file)
        let bytes = try Data(contentsOf: file)
        precondition(bytes == Data((all.urls.joined(separator: "\n") + "\n").utf8))
        try encoded.write(to: file)
        let reread = try String(contentsOf: file, encoding: .utf8)
        precondition(reread == chinese + "\n" + tabURLs.last! + "\n")
        print("PASS plain text file, UTF-8, one URL per line and replacement")

        await testModel(file)
    }

    @MainActor
    static func testModel(_ file: URL) async {
        let model = ExportModel(reader: { browsers in
            if browsers.contains(.safari) { throw BrowserFailure(browser: .safari, code: -1743) }
            return TabSnapshot(urls: browsers.flatMap { ["https://a.example/", "https://\($0.rawValue).example/"] })
        })
        func settle() async {
            for _ in 0..<1000 {
                if !model.reading && !model.filtering { return }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            fatalError("timed out")
        }
        precondition(model.browsers == [.genspark] && model.canRead)
        model.toggle(.chrome)
        model.run(.preview)
        await settle()
        precondition(model.result?.urls == ["https://a.example/", "https://Genspark.example/", "https://Chrome.example/"])
        precondition(model.closePlan == nil)
        model.save(to: file.deletingLastPathComponent())
        precondition(model.closePlan == nil)
        model.save(to: file)
        precondition(model.closePlan?.targetCount == 4)
        model.filter.input = "example"
        precondition(model.closePlan == nil)
        model.filter.input = "chrome"
        await settle()
        precondition(model.result?.urls == ["https://Chrome.example/"])
        model.filter.mode = .regex
        model.filter.input = "["
        precondition(!model.canRead && model.inputError != nil)
        model.filter.input = ""
        await settle()
        precondition(model.canRead && model.result?.duplicates == 1)
        model.save(to: file)
        precondition(model.closePlan != nil)
        model.toggle(.safari)
        precondition(model.closePlan == nil)
        precondition(model.result == nil)
        model.run(.preview)
        await settle()
        guard case .problem(_, true) = model.notice else { fatalError("expected permission warning") }
        precondition(model.result == nil && model.canRead)
        for b in Browser.allCases { model.toggle(b) }
        precondition(!model.canRead)
        print("PASS default selection, live filtering, multi-browser selection, permissions and no partial results")
    }
}
