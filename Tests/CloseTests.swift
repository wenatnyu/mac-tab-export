import Foundation

private func id(_ n: Int32) -> ObjectID { ObjectID(Descriptor(int32: n))! }
private let a = "https://example.org/p?q=1"
private let b = "https://example.org/other"
private let c = "https://keep.example.com/"
private let data = [a, c, a, b]
private let keys = [1,2,3,4].map { id(Int32($0)) }

private final class FakeTabs: TabAccess {
    var urls = data
    var ids = keys
    var pids: [Int32] = [5,6,7,8]
    var sent: [TabTarget] = []
    var ignore = false
    var fail = false
    var modifyAfterFirst = false
    func chromiumIDs(window: ObjectID) throws -> [ObjectID] { ids }
    func chromiumURL(window: ObjectID, tab: ObjectID) throws -> String { urls[ids.firstIndex(of: tab)!] }
    func safariState(window: ObjectID, checkProcesses: Bool) throws -> ([String], [Int32]?) {
        (urls, checkProcesses ? pids : nil)
    }
    func safariURL(window: ObjectID, index: Int) throws -> String { urls[index] }
    func closeTab(window: ObjectID, target: TabTarget) throws {
        precondition(window == id(9))
        sent.append(target)
        if fail { throw BrowserFailure(browser: .genspark, code: -128) }
        if ignore { return }
        let i: Int
        switch target {
        case let .chromium(x): i = ids.firstIndex(of: x)!
        case let .safari(x): i = x
        }
        urls.remove(at: i)
        ids.remove(at: i)
        pids.remove(at: i)
        if modifyAfterFirst { urls[0] = "https://other.example.com/" }
    }
}

@main enum CloseTests {
    static func main() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let selection = try URLFilter(input: "example.org").apply(to: data)
        precondition(selection.urls == [a,b])
        func plan(_ browser: Browser, stable: Bool = true) -> ClosePlan {
            let session = BrowserSession(browser: browser, pid: -1, launch: nil)
            let win = WindowSnapshot(session: session, window: id(9), urls: data,
                                     tabIDs: browser != .safari && stable ? keys : nil,
                                     webProcesses: browser == .safari ? [5,6,7,8] : nil)
            let action = ClosePlan(snapshot: TabSnapshot(windows: [win]), selection: selection, destination: file)
            precondition(action.targetCount == 3 && action.browserSummary.contains(browser.rawValue))
            return action
        }
        func test(_ plan: ClosePlan, _ fake: FakeTabs, current: Bool = true) -> CloseReport {
            plan.execute(isCurrent: { _ in current }, access: { _ in fake })
        }

        let gp = plan(.genspark)
        let untouched = FakeTabs()
        precondition(test(gp, untouched).closed == 0)
        try Data("changed".utf8).write(to: file)
        precondition(test(gp, untouched).closed == 0)
        try selection.write(to: file)
        precondition(test(gp, untouched, current: false).closed == 0)
        precondition(test(plan(.chrome, stable: false), untouched).closed == 0)
        precondition(untouched.sent.isEmpty)
        print("PASS missing or altered file, restarted browser and unavailable IDs")

        for browser in Browser.allCases {
            let tabs = FakeTabs()
            let action = plan(browser)
            let report = test(action, tabs)
            precondition(report.closed == 3 && report.skipped == 0 && tabs.urls == [c])
            if browser == .safari {
                precondition(tabs.sent == [.safari(3), .safari(2), .safari(0)])
            } else {
                precondition(tabs.sent == [.chromium(id(4)), .chromium(id(3)), .chromium(id(1))])
            }
            print("PASS \(browser.rawValue) duplicate tabs and preservation of unexported tabs")
        }
        let edits = FakeTabs()
        edits.ids[0] = id(99) // New tab with identical URL.
        edits.urls[2] = a.uppercased()
        edits.urls.append(b)
        edits.ids.append(id(100))
        let report = test(gp, edits)
        precondition(report.closed == 1 && report.skipped == 2 && edits.sent == [.chromium(id(4))])
        let refused = FakeTabs()
        refused.ignore = true
        precondition(test(gp, refused).closed == 0 && refused.sent.count == 3)
        let cancel = FakeTabs()
        cancel.fail = true
        precondition(test(gp, cancel).closed == 0 && cancel.sent.count == 1)
        print("PASS new tabs, case-sensitive URL checks, browser refusal, cancellation")

        let safari = plan(.safari)
        let reordered = FakeTabs()
        reordered.urls.swapAt(1,2)
        precondition(test(safari, reordered).closed == 0 && reordered.sent.isEmpty)
        let replaced = FakeTabs()
        replaced.pids[2] = 21
        precondition(test(safari, replaced).closed == 0 && replaced.sent.isEmpty)
        let mid = FakeTabs()
        mid.modifyAfterFirst = true
        let partial = test(safari, mid)
        precondition(partial.skipped > 0 && mid.sent == [.safari(3)])
        print("PASS Safari window reorder, process change and mid-operation mutation")
    }
}
