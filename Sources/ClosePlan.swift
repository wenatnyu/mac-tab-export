import Foundation

enum TabTarget: Equatable {
    case chromium(ObjectID)
    case safari(Int) // zero-based in Swift
}

protocol TabAccess {
    func chromiumIDs(window: ObjectID) throws -> [ObjectID]
    func chromiumURL(window: ObjectID, tab: ObjectID) throws -> String
    func safariState(window: ObjectID, checkProcesses: Bool) throws -> ([String], [Int32]?)
    func safariURL(window: ObjectID, index: Int) throws -> String
    func closeTab(window: ObjectID, target: TabTarget) throws
}
extension BrowserEvents: TabAccess {}

struct CloseReport: Sendable {
    let closed: Int
    let skipped: Int
    let issue: String?
}

struct ClosePlan: Sendable {
    private struct Group: Sendable {
        let original: WindowSnapshot
        let indices: [Int]
    }

    let destination: URL
    let targetCount: Int
    let browserSummary: String
    let hasSafari: Bool
    private let groups: [Group]
    private let savedData: Data

    init(snapshot: TabSnapshot, selection: Selection, destination: URL) {
        self.destination = destination
        savedData = Data(selection.text.utf8)
        let exported = Set(selection.urls.map { Data($0.utf8) })
        var counts: [Browser: Int] = [:]
        groups = snapshot.windows.compactMap { window in
            let matches = window.urls.indices.reversed().filter { exported.contains(Data(window.urls[$0].utf8)) }
            guard !matches.isEmpty else { return nil }
            counts[window.session.browser, default: 0] += matches.count
            return Group(original: window, indices: matches)
        }
        targetCount = counts.values.reduce(0, +)
        hasSafari = counts[.safari] != nil
        browserSummary = Browser.allCases.compactMap { browser in
            counts[browser].map { "\(browser.rawValue) \($0) 个" }
        }.joined(separator: "、")
    }

    func execute() -> CloseReport {
        execute(isCurrent: { BrowserSession.current($0.browser) == $0 },
                access: { BrowserEvents(session: $0) })
    }

    // Deliberately use the frozen, pre-deduplication snapshot. Never discover
    // new targets by looking for matching URLs in the current browser.
    func execute(isCurrent: (BrowserSession) -> Bool,
                 access: (BrowserSession) -> TabAccess) -> CloseReport {
        var confirmed = 0
        func report(_ issue: String?) -> CloseReport {
            CloseReport(closed: confirmed, skipped: targetCount - confirmed, issue: issue)
        }
        guard !savedData.isEmpty, (try? Data(contentsOf: destination)) == savedData else {
            return report("导出文件已更改或无法读取，未关闭任何标签页。")
        }
        for group in groups {
            let original = group.original
            let session = original.session
            guard isCurrent(session), let window = original.window else { continue }
            let client = access(session)
            do {
                if session.browser == .safari {
                    try closeSafari(group, window, client, &confirmed)
                } else {
                    try closeChromium(group, window, client, &confirmed)
                }
            } catch let error as BrowserFailure where [-1728, -600, -609].contains(error.code) {
                continue // Window no longer exists or the browser quit.
            } catch {
                let name = session.browser.rawValue
                return report("\(name) 未确认操作，已停止后续关闭。请检查浏览器中的提示。")
            }
        }
        return report(confirmed == targetCount ? nil : "已跳过有变化或无法确认关闭的标签页。")
    }

    private func closeChromium(_ group: Group, _ window: ObjectID, _ client: TabAccess,
                               _ confirmed: inout Int) throws {
        guard let ids = group.original.tabIDs, ids.count == group.original.urls.count,
              Set(ids).count == ids.count else { return }
        let existing = Set(try client.chromiumIDs(window: window))
        var requested = Set<ObjectID>()
        for index in group.indices {
            let tab = ids[index]
            guard existing.contains(tab) else { continue }
            do {
                let current = try client.chromiumURL(window: window, tab: tab)
                guard current.utf8.elementsEqual(group.original.urls[index].utf8) else { continue }
                try client.closeTab(window: window, target: .chromium(tab))
                requested.insert(tab)
            } catch let error as BrowserFailure where error.code == -1728 {
                continue
            }
        }
        guard !requested.isEmpty else { return }
        // A browser can refuse to close a page with unsaved work. Count only
        // confirmed removals and never retry a close command.
        for attempt in 0...5 {
            do {
                let remaining = Set(try client.chromiumIDs(window: window))
                let removed = requested.subtracting(remaining).count
                if removed == requested.count || attempt == 5 {
                    confirmed += removed
                    return
                }
            } catch let error as BrowserFailure where error.code == -1728 {
                confirmed += requested.count
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private func closeSafari(_ group: Group, _ window: ObjectID, _ client: TabAccess,
                             _ confirmed: inout Int) throws {
        var urls = group.original.urls
        var processes = group.original.webProcesses
        if let processes, processes.count != urls.count { return }
        func agrees(_ state: ([String], [Int32]?)) -> Bool {
            state.0.count == urls.count && (processes == nil || state.1 == processes) &&
                zip(state.0, urls).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
        }
        // Safari has no stable tab ID. Recheck the entire ordered window,
        // work right to left, and stop on any unanticipated change.
        for index in group.indices {
            guard agrees(try client.safariState(window: window, checkProcesses: processes != nil)),
                  try client.safariURL(window: window, index: index).utf8.elementsEqual(urls[index].utf8)
            else { return }
            try client.closeTab(window: window, target: .safari(index))
            urls.remove(at: index)
            processes?.remove(at: index)
            for attempt in 0...5 {
                do {
                    let next = try client.safariState(window: window, checkProcesses: processes != nil)
                    if agrees(next) { confirmed += 1; break }
                    if attempt == 5 || next.0.count != urls.count + 1 { return }
                } catch let error as BrowserFailure where error.code == -1728 && urls.isEmpty {
                    confirmed += 1
                    return
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }
}
