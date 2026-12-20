import AppKit

struct BrowserFailure: LocalizedError {
    let browser: Browser
    let code: Int
    var permissionRequired: Bool { [-1743, -1744, -10004].contains(code) }
    var errorDescription: String? {
        let name = browser.rawValue
        switch code {
        case -1743, -1744, -10004:
            return "没有读取 \(name) 的权限。请在「系统设置 → 隐私与安全性 → 自动化」中，允许「标签页导出」控制 \(name)，再重新读取。"
        case -600, -609:
            return "\(name) 未运行。请先打开浏览器，或取消勾选后重试。"
        case -1712:
            return "\(name) 响应超时。请确认浏览器可以正常操作，然后重试。"
        case -1728:
            return "\(name) 的标签页可能已变化。请稍后重新读取。"
        default:
            return "无法读取 \(name) 的标签页（错误 \(code)）。请检查浏览器和自动化权限后重试。"
        }
    }
}

enum BrowserReader {
    static func read(_ browsers: [Browser]) throws -> TabSnapshot {
        let sessions = try browsers.map { browser -> BrowserSession in
            guard let session = BrowserSession.current(browser) else {
                throw BrowserFailure(browser: browser, code: -600)
            }
            return session
        }
        var windows: [WindowSnapshot] = []
        for session in sessions {
            try Task.checkCancellation()
            windows += try BrowserEvents(session: session).snapshot()
        }
        return TabSnapshot(windows: windows)
    }
}
