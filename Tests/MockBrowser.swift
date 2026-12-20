import AppKit

// This test targets only its own PID. It never locates or starts any browser.
private func four(_ s: String) -> UInt32 {
    s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

private func list(_ entries: [Descriptor]) -> Descriptor {
    let result = Descriptor.list()
    for entry in entries { result.insert(entry, at: 0) }
    return result
}

private func reference(_ kind: String, key: Descriptor, parent: Descriptor = .null()) -> Descriptor {
    let ref = Descriptor.record()
    ref.setDescriptor(Descriptor(typeCode: four(kind)), forKeyword: four("want"))
    ref.setDescriptor(Descriptor(enumCode: four("ID  ")), forKeyword: four("form"))
    ref.setDescriptor(key, forKeyword: four("seld"))
    ref.setDescriptor(parent, forKeyword: four("from"))
    return ref.coerce(toDescriptorType: four("obj "))!
}

private final class MockBrowser: NSObject {
    let browser: Browser
    var safari: Bool { browser == .safari }
    var tabClass: UInt32 { four(safari ? "bTab" : "CrTb") }
    let first = "https://example.test/a,b?q=中文&lang=zh#图"
    let last = "https://example.test/资料%E9%A1%B5"
    var closes = 0

    init(_ browser: Browser) { self.browser = browser }

    // Exercise both numeric and string unique IDs.
    func key(_ id: Int32) -> Descriptor {
        browser == .genspark ? Descriptor(string: "key-\(id)") : Descriptor(int32: id)
    }

    func checkAll(_ ref: Descriptor) {
        precondition(ref.forKeyword(four("form"))?.enumCodeValue == four("indx"))
        let selection = ref.forKeyword(four("seld"))!
        precondition(selection.descriptorType == four("abso"))
        precondition(selection.data == withUnsafeBytes(of: four("all ")) { Data($0) })
    }

    func checkSingle(_ ref: Descriptor) {
        // Only tab #3 of window 7 is ever queried individually or closed.
        precondition(ref.forKeyword(four("want"))?.typeCodeValue == tabClass)
        precondition(ref.forKeyword(four("form"))?.enumCodeValue == four(safari ? "indx" : "ID  "))
        let selector = ref.forKeyword(four("seld"))!
        let expected = safari ? Descriptor(int32: 3) : key(103)
        precondition(ObjectID(selector) == ObjectID(expected))
    }

    @objc func respond(_ event: Descriptor, reply: Descriptor) {
        precondition(event.eventClass == four("core"))
        let closing = event.eventID == four("clos")
        precondition(closing || event.eventID == four("getd"))
        let direct = event.paramDescriptor(forKeyword: four("----"))!
        precondition(direct.descriptorType == four("obj "))
        let kind = direct.forKeyword(four("want"))!.typeCodeValue
        func send(_ value: Descriptor) { reply.setParam(value, forKeyword: four("----")) }

        if kind == four("cwin") {
            precondition(!closing, "Must never close a window")
            checkAll(direct)
            precondition(direct.forKeyword(four("from"))?.descriptorType == four("null"))
            send(list([7, 8].map { reference("cwin", key: key($0)) }))
            return
        }

        let isProperty = kind == four("prop")
        let tabs = isProperty ? direct.forKeyword(four("from"))! : direct
        precondition(tabs.forKeyword(four("want"))?.typeCodeValue == tabClass)
        let window = tabs.forKeyword(four("from"))!
        precondition(window.forKeyword(four("want"))?.typeCodeValue == four("cwin"))
        precondition(window.forKeyword(four("form"))?.enumCodeValue == four("ID  "))
        precondition(window.forKeyword(four("from"))?.descriptorType == four("null"))
        let windowKey = ObjectID(window.forKeyword(four("seld")))
        let empty = windowKey == ObjectID(key(8))
        precondition(empty || windowKey == ObjectID(key(7)))

        if closing {
            precondition(!isProperty && !empty && closes == 0)
            checkSingle(direct)
            closes += 1
            return
        }
        if !isProperty {
            precondition(!safari)
            checkAll(tabs)
            let ids: [Int32] = empty ? [] : (closes == 0 ? [101, 102, 103] : [101, 102])
            send(list(ids.map { reference("CrTb", key: key($0), parent: window) }))
            return
        }

        precondition(direct.forKeyword(four("form"))?.enumCodeValue == four("prop"))
        let prop = direct.forKeyword(four("seld"))!.typeCodeValue
        if tabs.forKeyword(four("seld"))?.descriptorType == four("abso") {
            checkAll(tabs)
            let values: [Descriptor]
            if prop == four("wpid") {
                precondition(safari)
                values = [88, 0, 99].map { Descriptor(int32: $0) }
            } else {
                precondition(prop == four(safari ? "pURL" : "URL "))
                values = [Descriptor(string: first), Descriptor(typeCode: four("msng")), Descriptor(string: last)]
            }
            send(list(empty ? [] : Array(values.dropLast(closes))))
        } else {
            precondition(!empty && closes == 0 && prop == four(safari ? "pURL" : "URL "))
            checkSingle(tabs)
            send(Descriptor(string: last))
        }
    }

    func test() throws {
        let manager = NSAppleEventManager.shared()
        for command in ["getd", "clos"] {
            manager.setEventHandler(self, andSelector: #selector(respond(_:reply:)),
                                    forEventClass: four("core"), andEventID: four(command))
        }
        defer {
            for command in ["getd", "clos"] {
                manager.removeEventHandler(forEventClass: four("core"), andEventID: four(command))
            }
        }
        let session = BrowserSession(browser: browser, pid: getpid(), launch: nil)
        let events = BrowserEvents(session: session)
        precondition(events.session.pid == getpid())
        let windows = try events.snapshot()
        precondition(windows.count == 2 && windows[1].urls.isEmpty)
        let window = windows[0]
        precondition(window.session == session && window.window == ObjectID(key(7)))
        precondition(window.urls == [first, "", last])
        precondition(TabSnapshot(windows: windows).urls == [first, last])
        let wid = window.window!
        let target: TabTarget
        let invalid: TabTarget
        let url: String
        if safari {
            precondition(window.tabIDs == nil && window.webProcesses == [88, 0, 99])
            target = .safari(2)
            invalid = .chromium(ObjectID(key(103))!)
            url = try events.safariURL(window: wid, index: 2)
        } else {
            precondition(window.webProcesses == nil)
            precondition(window.tabIDs == [101, 102, 103].compactMap { ObjectID(key($0)) })
            let tid = window.tabIDs![2]
            target = .chromium(tid)
            invalid = .safari(2)
            url = try events.chromiumURL(window: wid, tab: tid)
        }
        precondition(url == last)
        do {
            try events.closeTab(window: wid, target: invalid)
            fatalError("Invalid target was accepted")
        } catch let error as BrowserFailure {
            precondition(error.code == -1700 && closes == 0)
        }
        try events.closeTab(window: wid, target: target)
        precondition(closes == 1)
        if safari {
            let (remaining, pids) = try events.safariState(window: wid, checkProcesses: true)
            precondition(remaining == [first, ""] && pids == [88, 0])
        } else {
            let remaining = try events.chromiumIDs(window: wid)
            precondition(remaining == Array(window.tabIDs!.dropLast()))
        }
        print("PASS \(browser.rawValue) local Apple Events, snapshot and single-tab close")
    }
}

@main enum MockBrowserTest {
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        for browser in Browser.allCases { try MockBrowser(browser).test() }
    }
}
