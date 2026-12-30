#if os(macOS)
import AppKit
import Foundation
import Network
import OSLog

/// The local connection to sum.'s browser extension (in Search, Arc, Chrome and the like). The extension blocks a
/// site before it loads; sum. only tells it which sites, and until when. It uses the Focus app's port and messages,
/// so a Focus extension that is still installed keeps working. Idle unless a browser talks to it: a connected
/// extension says hello about every 10 s. Newer extensions also report each site they block ("blocked"), which
/// counts as a blocked attempt; older ones and Focus's never do, and their blocks go uncounted.
@MainActor
@Observable
final class BrowserBridge {
    static let shared = BrowserBridge()

    struct Rules: Equatable {
        var domains: [String]
        var until: Date?
        /// A block with no end. The extension still gets an end (`openEndedLease`), so its rules lapse on their
        /// own if sum. goes away; every heartbeat renews it.
        var openEnded = false
        static let none = Rules(domains: [], until: nil)
    }

    /// For a block with no end: the top of the next hour plus an hour. It changes once an hour, so the
    /// extension isn't sent new rules on every heartbeat.
    static func openEndedLease(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let hour = calendar.dateInterval(of: .hour, for: now)?.end ?? now.addingTimeInterval(3600)
        return hour.addingTimeInterval(3600)
    }

    /// Browsers (bundle IDs) whose extension is connected right now.
    private(set) var connected: Set<String> = []

    @ObservationIgnored private var rules = Rules.none
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var peers: [ObjectIdentifier: Peer] = [:]
    /// When each browser's extension was last heard from. WebKit browsers drop the connection while idle and
    /// come back on the next page, so a browser counts as covered for a while after it was last heard.
    @ObservationIgnored private var lastSeen: [String: Date] = [:]
    @ObservationIgnored private let iso = ISO8601DateFormatter()

    private final class Peer {
        let connection: NWConnection
        /// Set once the process on the other end is known to be a browser.
        var bundleID: String?
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private static let port = NWEndpoint.Port(rawValue: 47823)!
    private static let log = Logger(subsystem: "com.polcabezas.sum", category: "BrowserBridge")

    private init() {}

    /// Whether this browser's extension will block sites itself.
    func covers(_ bundleID: String) -> Bool {
        connected.contains(bundleID) || lastSeen[bundleID].map { Date().timeIntervalSince($0) < 45 } ?? false
    }

    /// New rules go to every connected extension at once.
    func update(_ rules: Rules) {
        guard rules != self.rules else { return }
        self.rules = rules
        for peer in peers.values where peer.bundleID != nil { send(to: peer.connection) }
    }

    func start() {
        guard listener == nil else { return }
        let websocket = NWProtocolWebSocket.Options()
        websocket.autoReplyPing = true
        // Only browser extensions: a cheap first filter. The real check is which app owns the connection.
        websocket.setClientRequestHandler(.main) { _, headers in
            let origin = headers.first { $0.name.caseInsensitiveCompare("Origin") == .orderedSame }?.value.lowercased() ?? ""
            let isExtension = ["chrome-extension://", "safari-web-extension://", "webkit-extension://", "moz-extension://"]
                .contains { origin.hasPrefix($0) }
            return NWProtocolWebSocket.Response(status: isExtension ? .accept : .reject, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
        parameters.requiredInterfaceType = .loopback
        do {
            let listener = try NWListener(using: parameters, on: Self.port)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    guard case .failed(let error) = state else { return }
                    Self.log.error("Bridge stopped: \(error.localizedDescription, privacy: .public)")
                    self?.restart()
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            Self.log.error("Bridge couldn't start: \(error.localizedDescription, privacy: .public)")
            restart()
        }
    }

    /// Tries again in a minute, e.g. while the Focus app still holds the port.
    private func restart() {
        listener?.cancel()
        listener = nil
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            self.start()
        }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        peers[key] = Peer(connection)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.stateChanged(key, state) }
        }
        connection.start(queue: .main)
        receive(key)
    }

    private func stateChanged(_ key: ObjectIdentifier, _ state: NWConnection.State) {
        switch state {
        case .ready:
            guard case .hostPort(_, let port)? = peers[key]?.connection.endpoint else { return drop(key) }
            Task {
                let owner = await Task.detached(priority: .utility) { browserOwning(localPort: port.rawValue) }.value
                verify(key, owner: owner)
            }
        case .waiting, .failed, .cancelled:
            drop(key)
        default:
            break
        }
    }

    private func verify(_ key: ObjectIdentifier, owner: String?) {
        guard let peer = peers[key] else { return }
        guard let owner, Blocker.knownBrowsers.contains(owner) else { return drop(key) }
        peer.bundleID = owner
        lastSeen[owner] = Date()
        connected.insert(owner)
        send(to: peer.connection)
    }

    private func drop(_ key: ObjectIdentifier) {
        guard let peer = peers.removeValue(forKey: key) else { return }
        peer.connection.cancel()
        if let bundleID = peer.bundleID, !peers.values.contains(where: { $0.bundleID == bundleID }) {
            connected.remove(bundleID)
        }
    }

    private func receive(_ key: ObjectIdentifier) {
        guard let connection = peers[key]?.connection else { return }
        connection.receiveMessage { [weak self] data, context, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let ended = context?.isFinal == true || ((data?.isEmpty ?? true) && isComplete)
                if error != nil || ended { return self.drop(key) }
                if let bundleID = self.peers[key]?.bundleID {
                    self.lastSeen[bundleID] = Date()
                    // A block report needs no answer; hello and heartbeat both get the rules back.
                    if let data, let report = Self.blockReport(data) {
                        if let at = report.at { Blocker.shared.extensionBlocked(host: report.host, at: at) }
                    } else {
                        self.send(to: connection)
                    }
                }
                self.receive(key)
            }
        }
    }

    /// `{"type": "blocked", "host": "www.youtube.com", "at": "2026-12-14T09:30:00.000Z"}`: a site the extension
    /// blocked, perhaps a while ago (it holds reports while sum. can't be reached). nil when the message is not a
    /// report; `at` is nil for a report from the future or more than a day ago, which is not counted.
    private static func blockReport(_ data: Data) -> (host: String, at: Date?)? {
        guard data.count < 4096,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["type"] as? String == "blocked" else { return nil }
        guard let host = object["host"] as? String, !host.isEmpty, host.count < 256 else { return ("", nil) }
        let now = Date()
        let at = (object["at"] as? String).flatMap(Self.parseDate) ?? now
        guard at <= now.addingTimeInterval(60), now.timeIntervalSince(at) < 86_400 else { return (host, nil) }
        return (host, at)
    }

    /// ISO 8601 with or without fractional seconds (JavaScript's `toISOString` has them).
    private static func parseDate(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }

    private func send(to connection: NWConnection) {
        let until = rules.openEnded ? Self.openEndedLease() : rules.until
        let message: [String: Any] = [
            "type": "rules",
            "blockedDomains": rules.domains,
            "until": until.map { iso.string(from: $0) as Any } ?? NSNull(),
            "openEnded": rules.openEnded,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "rules", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }

    // MARK: - Installing

    /// Copies the bundled extension to Application Support (where it stays put for the browser) and shows it in Finder.
    func revealExtension() {
        let fm = FileManager.default
        guard let source = Bundle.main.url(forResource: "BrowserExtension", withExtension: nil) else { return }
        let destination = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sum/Browser Extension", isDirectory: true)
        try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: destination)
        try? fm.copyItem(at: source, to: destination)
        NSWorkspace.shared.activateFileViewerSelecting([destination])
    }
}

/// The app (bundle ID) behind the other end of a loopback connection to the bridge: the process holding
/// `localPort`, then the app responsible for it (a browser's helper process resolves to the browser). Runs lsof,
/// so call it off the main thread; once per connection.
private nonisolated func browserOwning(localPort port: UInt16) -> String? {
    let lsof = Process()
    lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    lsof.arguments = ["-nP", "-t", "-iTCP@127.0.0.1:\(port)", "-sTCP:ESTABLISHED"]
    let output = Pipe()
    lsof.standardOutput = output
    lsof.standardError = FileHandle.nullDevice
    guard (try? lsof.run()) != nil else { return nil }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    lsof.waitUntilExit()
    let me = getpid()
    guard let pid = text.split(separator: "\n").compactMap({ pid_t($0) }).first(where: { $0 != me }) else { return nil }
    typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "responsibility_get_pid_responsible_for_pid") else {
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }
    let responsible = unsafeBitCast(symbol, to: ResponsibleFn.self)(pid)
    return NSRunningApplication(processIdentifier: responsible)?.bundleIdentifier
}
#endif
