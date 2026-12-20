import AppKit

typealias Descriptor = NSAppleEventDescriptor

// Standard Apple Event object specifiers. Chromium browsers and Safari have
// different class/property codes. Use the process ID, never a launch request.
private func code(_ name: String) -> UInt32 {
    precondition(name.utf8.count == 4)
    return name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

struct ObjectID: Hashable, Sendable {
    let type: UInt32
    let bytes: Data

    init?(_ descriptor: Descriptor?) {
        guard let descriptor, !descriptor.data.isEmpty,
              ![code("null"),code("type"),code("msng"),code("obj ")].contains(descriptor.descriptorType)
        else { return nil }
        type = descriptor.descriptorType
        bytes = descriptor.data
    }

    // Keep the type used by the application, including numeric vs string IDs.
    var value: Descriptor { Descriptor(descriptorType: type, data: bytes)! }
}

struct BrowserSession: Equatable, Sendable {
    let browser: Browser
    let pid: pid_t
    let launch: Date?

    static func current(_ browser: Browser) -> BrowserSession? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID)
        guard let app = apps.first(where: { !$0.isTerminated && $0.processIdentifier > 0 }) else { return nil }
        return BrowserSession(browser: browser, pid: app.processIdentifier, launch: app.launchDate)
    }
}

struct WindowSnapshot: Sendable {
    let session: BrowserSession
    let window: ObjectID?
    let urls: [String]             // Keep blank slots so Safari indices stay valid.
    let tabIDs: [ObjectID]?        // Chromium object specifiers with formUniqueID.
    let webProcesses: [Int32]?     // Optional extra Safari check, never used as IDs.
}

struct TabSnapshot: Sendable {
    let windows: [WindowSnapshot]
    var urls: [String] { windows.flatMap(\.urls).filter { !$0.isEmpty } }

    init(windows: [WindowSnapshot]) { self.windows = windows }
    init(urls: [String]) {
        // An unassociated list can be exported, but never used to close a tab.
        windows = [WindowSnapshot(session: .init(browser: .genspark, pid: -1, launch: nil),
                                  window: nil, urls: urls, tabIDs: nil, webProcesses: nil)]
    }
}

struct BrowserEvents {
    let session: BrowserSession
    private var browser: Browser { session.browser }
    private var tabClass: String { browser == .safari ? "bTab" : "CrTb" }
    private var urlCode: String { browser == .safari ? "pURL" : "URL " }
    private var malformed: BrowserFailure { BrowserFailure(browser: browser, code: -1700) }

    private func spec(_ kind: String, _ form: String, _ key: Descriptor, in container: Descriptor) -> Descriptor {
        let r = Descriptor.record()
        r.setDescriptor(Descriptor(typeCode: code(kind)), forKeyword: code("want"))
        r.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
        r.setDescriptor(key, forKeyword: code("seld"))
        r.setDescriptor(container, forKeyword: code("from"))
        return r.coerce(toDescriptorType: code("obj "))!
    }

    private func all(_ kind: String, in parent: Descriptor) -> Descriptor {
        var ordinal = code("all ")
        let key = Descriptor(descriptorType: code("abso"), bytes: &ordinal, length: 4)!
        return spec(kind, "indx", key, in: parent)
    }

    private func windowRef(_ id: ObjectID) -> Descriptor {
        spec("cwin", "ID  ", id.value, in: .null())
    }

    private func send(_ command: String, _ direct: Descriptor) throws -> Descriptor {
        let request = Descriptor(eventClass: code("core"), eventID: code(command),
                                 targetDescriptor: Descriptor(processIdentifier: session.pid),
                                 returnID: -1, transactionID: 0)
        request.setParam(direct, forKeyword: code("----"))
        let reply: Descriptor
        do {
            reply = try request.sendEvent(options: [.waitForReply, .canInteract], timeout: 25)
        } catch {
            throw BrowserFailure(browser: browser, code: (error as NSError).code)
        }
        if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 {
            throw BrowserFailure(browser: browser, code: Int(number))
        }
        if command == "clos" { return .null() }
        guard let result = reply.paramDescriptor(forKeyword: code("----")) else { throw malformed }
        return result
    }

    private func get(_ property: String, of target: Descriptor) throws -> Descriptor {
        try send("getd", spec("prop", "prop", Descriptor(typeCode: code(property)), in: target))
    }

    private func items(_ descriptor: Descriptor) throws -> [Descriptor] {
        guard descriptor.descriptorType == code("list") else { throw malformed }
        return try (0..<descriptor.numberOfItems).map {
            guard let item = descriptor.atIndex($0 + 1) else { throw malformed }
            return item
        }
    }

    private func identifier(_ ref: Descriptor, of kind: String) -> ObjectID? {
        guard ref.descriptorType == code("obj "),
              ref.forKeyword(code("want"))?.typeCodeValue == code(kind),
              ref.forKeyword(code("form"))?.enumCodeValue == code("ID  ") else { return nil }
        return ObjectID(ref.forKeyword(code("seld")))
    }

    private func address(_ d: Descriptor) throws -> String {
        if d.descriptorType == code("null") ||
            (d.descriptorType == code("type") && d.typeCodeValue == code("msng")) { return "" }
        guard let url = d.stringValue else { throw malformed }
        return url.replacingOccurrences(of: "\r", with: "%0D").replacingOccurrences(of: "\n", with: "%0A")
    }

    private func ids(in window: Descriptor) throws -> [ObjectID] {
        let entries = all(tabClass, in: window)
        do {
            let refs = try items(send("getd", entries))
            let keys = refs.compactMap { identifier($0, of: tabClass) }
            if keys.count == refs.count && Set(keys).count == keys.count { return keys }
        } catch let error as BrowserFailure where [-1700, -1708, -10000].contains(error.code) {
            // Some builds only expose IDs through the tab's id property.
        }
        let values = try items(get("ID  ", of: entries))
        let fallback = values.compactMap(ObjectID.init)
        guard fallback.count == values.count, Set(fallback).count == values.count else { throw malformed }
        return fallback
    }

    private func urls(in window: Descriptor) throws -> [String] {
        try items(get(urlCode, of: all(tabClass, in: window))).map(address)
    }

    private func webProcesses(in window: Descriptor) -> [Int32]? {
        try? items(get("wpid", of: all(tabClass, in: window))).map(\.int32Value)
    }

    func snapshot() throws -> [WindowSnapshot] {
        let windows = try items(send("getd", all("cwin", in: .null())))
        return try windows.map { window in
            let key = identifier(window, of: "cwin") ?? (try? ObjectID(get("ID  ", of: window)))
            let before = browser == .safari ? nil : try? ids(in: window)
            let addresses = try urls(in: window)
            var stable: [ObjectID]?
            if let before, before.count == addresses.count, (try? ids(in: window)) == before { stable = before }
            return WindowSnapshot(session: session, window: key, urls: addresses, tabIDs: stable,
                                  webProcesses: browser == .safari ? webProcesses(in: window) : nil)
        }
    }

    func chromiumURL(window: ObjectID, tab: ObjectID) throws -> String {
        let tabRef = spec(tabClass, "ID  ", tab.value, in: windowRef(window))
        return try address(get(urlCode, of: tabRef))
    }

    func safariState(window: ObjectID, checkProcesses: Bool) throws -> ([String], [Int32]?) {
        let ref = windowRef(window)
        return try (urls(in: ref), checkProcesses ? webProcesses(in: ref) : nil)
    }

    func safariURL(window: ObjectID, index: Int) throws -> String {
        let ref = spec(tabClass, "indx", Descriptor(int32: Int32(index + 1)), in: windowRef(window))
        return try address(get(urlCode, of: ref))
    }

    func closeTab(window: ObjectID, target: TabTarget) throws {
        let ref: Descriptor
        switch target {
        case let .chromium(id) where browser != .safari:
            ref = spec(tabClass, "ID  ", id.value, in: windowRef(window))
        case let .safari(index) where browser == .safari && index >= 0:
            ref = spec(tabClass, "indx", Descriptor(int32: Int32(index + 1)), in: windowRef(window))
        default: throw malformed
        }
        _ = try send("clos", ref)
    }

    func chromiumIDs(window: ObjectID) throws -> [ObjectID] {
        try ids(in: windowRef(window))
    }
}
