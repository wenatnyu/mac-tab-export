import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ExportModel: ObservableObject {
    enum Action { case preview, copy, save }
    enum Notice {
        case problem(String, settings: Bool)
        case copied(Int)
        case saved(Int, URL)
        case closed(Int, URL, CloseReport)
    }

    @Published private(set) var selected: Set<Browser> = [.genspark]
    @Published private(set) var running: Set<Browser> = []
    @Published var filter = URLFilter() { didSet { refreshFilter() } }
    @Published private(set) var inputError: String?
    @Published private(set) var reading = false
    @Published private(set) var filtering = false
    @Published private(set) var result: Selection?
    @Published private(set) var readAt: Date?
    @Published private(set) var notice: Notice?
    @Published private(set) var closePlan: ClosePlan?
    @Published private(set) var closing = false

    private var snapshot: TabSnapshot?
    private var filterTask: Task<Selection, Error>?
    private var revision = 0
    private let reader: @Sendable ([Browser]) throws -> TabSnapshot

    init(reader: @escaping @Sendable ([Browser]) throws -> TabSnapshot = { try BrowserReader.read($0) }) {
        self.reader = reader
        updateRunning()
    }

    var browsers: [Browser] { Browser.allCases.filter(selected.contains) }
    var canRead: Bool { !selected.isEmpty && !reading && !filtering && !closing && inputError == nil }

    func updateRunning() {
        running = Set(Browser.allCases.filter {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID)
                .contains { !$0.isTerminated }
        })
    }

    func toggle(_ browser: Browser) {
        guard !reading, !closing else { return }
        if selected.remove(browser) == nil { selected.insert(browser) }
        clearSnapshot()
    }

    func dismissNotice() {
        closePlan = nil
        notice = nil
    }

    private func clearSnapshot() {
        revision += 1
        filterTask?.cancel()
        filterTask = nil
        filtering = false
        dismissNotice()
        snapshot = nil
        result = nil
        readAt = nil
    }

    func run(_ action: Action) {
        guard canRead else { return }
        clearSnapshot()
        updateRunning()
        let requested = browsers
        reading = true
        let readSnapshot = reader
        Task {
            do {
                let captured = try await Task.detached(priority: .userInitiated) {
                    try readSnapshot(requested)
                }.value
                snapshot = captured
                readAt = Date()
                refreshFilter(then: action)
            } catch {
                reading = false
                notice = .problem(error.localizedDescription,
                                  settings: (error as? BrowserFailure)?.permissionRequired == true)
            }
        }
    }

    private func refreshFilter(then action: Action = .preview) {
        guard !closing else { return }
        revision += 1
        let expected = revision
        filterTask?.cancel()
        filtering = false
        result = nil
        inputError = nil
        dismissNotice()
        let criteria = filter
        do {
            _ = try criteria.expression()
        } catch {
            inputError = "正则表达式有误，请检查括号、转义和重复符号。"
            reading = false
            return
        }
        guard let urls = snapshot?.urls else { return }
        filtering = true
        let work = Task.detached(priority: .userInitiated) { try criteria.apply(to: urls) }
        filterTask = work
        Task {
            do {
                let selection = try await work.value
                guard expected == revision else { return }
                result = selection
                reading = false
                filtering = false
                if !selection.urls.isEmpty { finish(action, selection) }
            } catch {
                guard expected == revision else { return }
                reading = false
                filtering = false
                inputError = "正则匹配耗时过长，请简化表达式。"
            }
        }
    }

    private func finish(_ action: Action, _ selection: Selection) {
        let count = selection.urls.count
        switch action {
        case .preview:
            break
        case .copy:
            let clipboard = NSPasteboard.general
            clipboard.clearContents()
            if clipboard.setString(selection.text, forType: .string) {
                notice = .copied(count)
            } else {
                notice = .problem("无法写入剪贴板，请重试。", settings: false)
            }
        case .save:
            let panel = NSSavePanel()
            panel.title = "导出标签页"
            panel.prompt = "导出"
            panel.allowedContentTypes = [.plainText]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = Selection.suggestedName(for: browsers)
            panel.isExtensionHidden = false
            let expected = revision
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard expected == revision else { return }
            save(to: url)
        }
    }

    // Derive the close targets only from the snapshot whose text was actually saved.
    func save(to url: URL) {
        guard canRead, let snapshot, let result, !result.urls.isEmpty else { return }
        dismissNotice()
        do {
            try result.write(to: url)
            let plan = ClosePlan(snapshot: snapshot, selection: result, destination: url)
            if plan.targetCount > 0 { closePlan = plan }
            notice = .saved(result.urls.count, url)
        } catch {
            notice = .problem("无法写入文件。\(error.localizedDescription)", settings: false)
        }
    }

    func confirmClose() {
        guard canRead, let plan = closePlan, case let .saved(count, _) = notice else { return }
        let expected = revision
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确认关闭这 \(plan.targetCount) 个标签页吗？"
        alert.informativeText = """
        \(plan.browserSummary)。将关闭本次导出的 \(count) 条网址对应的标签页，包括重复打开的标签页。

        TXT 文件只保存网址，页面中未保存的内容可能丢失。关闭最后一个标签页时，所在窗口也可能关闭。
        """ + (plan.hasSafari ? "\n\n关闭期间请勿操作 Safari，以免标签页顺序变化。" : "")
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        let close = alert.addButton(withTitle: "关闭 \(plan.targetCount) 个标签页")
        close.hasDestructiveAction = true
        close.keyEquivalent = ""
        guard alert.runModal() == .alertSecondButtonReturn,
              expected == revision, canRead, closePlan != nil else { return }

        closing = true
        dismissNotice()
        Task {
            let report = await Task.detached(priority: .userInitiated) { plan.execute() }.value
            clearSnapshot()
            closing = false
            notice = .closed(count, plan.destination, report)
        }
    }
}
