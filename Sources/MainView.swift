import AppKit
import SwiftUI

private struct BrowserTile: View {
    let browser: Browser
    let selected: Bool
    let running: Bool
    let clicked: () -> Void

    private static let icons: [Browser: NSImage] = {
        var images: [Browser: NSImage] = [:]
        for browser in Browser.allCases {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) {
                images[browser] = NSWorkspace.shared.icon(forFile: app.path)
            }
        }
        return images
    }()

    var body: some View {
        Button(action: clicked) {
            HStack(spacing: 9) {
                if let image = Self.icons[browser] {
                    Image(nsImage: image).resizable().interpolation(.high).frame(width: 38, height: 38)
                } else {
                    Image(systemName: "globe").font(.title).frame(width: 38, height: 38)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(browser.rawValue).font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 4) {
                        Circle().fill(running ? Color.green : Color.secondary.opacity(0.65))
                            .frame(width: 6, height: 6)
                        Text(running ? "运行中" : (Self.icons[browser] == nil ? "未安装" : "未运行"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.45))
                    .font(.system(size: 17))
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(selected ? Color.accentColor.opacity(0.09) : Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor),
                              lineWidth: selected ? 1.5 : 0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(browser.rawValue)
        .accessibilityValue((selected ? "已选择" : "未选择") + (running ? "，运行中" : "，未运行"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MainView: View {
    @StateObject var model = ExportModel()
    @State private var showHelp = false
    @FocusState private var isEditing: Bool
    @Environment(\.scenePhase) private var scenePhase
    private let workspaceEvents = NSWorkspace.shared.notificationCenter

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold))
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                heading("浏览器")
                Text("可多选").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                ForEach(Browser.allCases) { browser in
                    BrowserTile(browser: browser, selected: model.selected.contains(browser),
                                running: model.running.contains(browser)) {
                        model.toggle(browser)
                    }
                }
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                heading("网址筛选")
                Button { showHelp.toggle() } label: {
                    Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).help("查看筛选示例").accessibilityLabel("查看筛选示例")
                .popover(isPresented: $showHelp) {
                    VStack(alignment: .leading, spacing: 9) {
                        heading("筛选示例")
                        Text("关键词会匹配网址中的任意位置，也能查找编码后的中文。")
                        Text("比如输入 github.com，就能筛出包含它的网址。")
                        Divider()
                        Text("正则表达式匹配原始网址。只保留 example.com 和它的子域名时，可以用下面的表达式。")
                        Text(#"^https?://([\w-]+\.)*example\.com([/:?#]|$)"#)
                            .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Text("两种方式都可以留空，保留所有网址。").foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true).frame(width: 305).padding(18)
                }
                Spacer()
                Toggle("区分大小写", isOn: $model.filter.caseSensitive).toggleStyle(.checkbox).font(.callout)
            }
            HStack(spacing: 10) {
                Picker("筛选方式", selection: $model.filter.mode) {
                    ForEach(MatchMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 185).controlSize(.large)
                HStack(spacing: 7) {
                    Image(systemName: model.filter.mode == .regex ? "chevron.left.forwardslash.chevron.right" : "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(model.filter.mode == .contains ? "包含的关键词，留空导出全部" : "正则表达式，留空导出全部",
                              text: $model.filter.input)
                        .textFieldStyle(.plain).focused($isEditing)
                        .disableAutocorrection(true)
                        .accessibilityLabel("筛选内容")
                    if !model.filter.input.isEmpty {
                        Button { model.filter.input = ""; isEditing = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel("清空筛选")
                    }
                }
                .padding(.horizontal, 10).frame(height: 33)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    model.inputError != nil ? Color.red : (isEditing ? Color.accentColor : Color(nsColor: .separatorColor)),
                    lineWidth: isEditing ? 1.4 : 0.7))
            }
            if let error = model.inputError {
                Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let notice = model.notice {
            HStack(spacing: 9) {
                switch notice {
                case let .problem(message, settings):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if settings {
                        Button("打开设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                case let .copied(count):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("已将 \(count) 条网址复制到剪贴板。")
                    Spacer()
                case let .saved(count, url), let .closed(count, url, _):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("已导出 \(count) 条网址到「\(url.lastPathComponent)」")
                        .lineLimit(1).truncationMode(.middle).help(url.path)
                    Spacer(minLength: 0)
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.fixedSize()
                    if model.closePlan != nil {
                        Button("关闭已导出的标签页…", role: .destructive, action: model.confirmClose)
                            .fixedSize()
                            .help("再次确认后才会关闭，包括重复网址对应的标签页。")
                    }
                }
                Button { model.dismissNotice() } label: {
                    Image(systemName: "xmark").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("关闭提示")
            }
            .font(.callout).controlSize(.small).padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func hint(_ icon: String, _ title: String, _ explanation: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 29, weight: .light))
                .foregroundStyle(Color.accentColor).padding(.bottom, 3)
            Text(title).font(.system(size: 14, weight: .medium))
            Text(explanation).font(.callout).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(12)
    }

    @ViewBuilder private var previewContent: some View {
        if model.closing {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在关闭已导出的标签页，请暂时不要操作浏览器…")
                    .foregroundStyle(.secondary)
            }
        } else if model.reading || model.filtering {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(model.filtering ? "正在筛选网址…" : "正在读取标签页，请留意系统授权提示…")
                    .foregroundStyle(.secondary)
            }
        } else if case let .closed(_, _, report) = model.notice {
            let warning = report.skipped > 0 || report.issue != nil
            hint(warning ? "exclamationmark.triangle" : "checkmark.circle",
                 "已关闭 \(report.closed) 个标签页，跳过 \(report.skipped) 个",
                 report.issue ?? "点击「读取标签页」可查看剩余的标签页。")
        } else if model.selected.isEmpty {
            hint("macwindow", "请选择浏览器", "可以同时读取多个浏览器的标签页。")
        } else if model.inputError != nil {
            hint("text.magnifyingglass", "请调整正则表达式", "清空筛选框可保留全部网址。")
        } else if case .problem = model.notice, model.result == nil {
            hint("arrow.clockwise", "未能读取标签页", "请根据上方提示调整后重新读取。")
        } else if let result = model.result {
            if result.total == 0 {
                hint("macwindow", "没有读到网址", "请先打开网页，再刷新预览。")
            } else if result.urls.isEmpty {
                hint("magnifyingglass", "没有匹配的网址", "请修改或清空筛选条件。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(result.urls.indices, id: \.self) { index in
                            HStack(spacing: 12) {
                                Text("\(index + 1)").monospacedDigit()
                                    .foregroundStyle(.secondary).font(.caption).frame(minWidth: 24, alignment: .trailing)
                                Text(result.urls[index]).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled).help(result.urls[index])
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).frame(height: 31)
                            .background(index.isMultiple(of: 2) ? Color.clear : Color.secondary.opacity(0.055))
                        }
                    }
                    .padding(.vertical, 4)
                }
                .id(model.readAt)
            }
        } else {
            hint("rectangle.on.rectangle", "导出后可选择批量关闭标签页", "可先预览或直接导出。读取范围包括所有窗口，可能含无痕标签页。")
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                heading("网址预览")
                if let result = model.result, !model.closing {
                    Text("读取 \(result.total)   ·   匹配 \(result.matched)   ·   重复 \(result.duplicates)   ·   保留 \(result.urls.count)")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.run(.preview) } label: {
                    Label(model.readAt == nil ? "读取标签页" : "刷新预览", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command]).disabled(!model.canRead)
            }
            previewContent
                .frame(maxWidth: .infinity, minHeight: 138, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.7))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                sources.disabled(model.reading || model.closing)
                filters.disabled(model.reading || model.closing)
                status
                preview
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 18)
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("自动去重 · 每行一个网址 · UTF-8").font(.callout)
                    Text("复制或导出时会重新读取标签页").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.run(.copy) } label: {
                    Label("复制网址", systemImage: "doc.on.doc").frame(minWidth: 85)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Button { model.run(.save) } label: {
                    Label("导出 TXT…", systemImage: "square.and.arrow.down").frame(minWidth: 105)
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).disabled(!model.canRead)
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(minWidth: 602, minHeight: 505)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(workspaceEvents.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in model.updateRunning() }
        .onReceive(workspaceEvents.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in model.updateRunning() }
        .onChange(of: scenePhase) { state in if state == .active { model.updateRunning() } }
    }
}
