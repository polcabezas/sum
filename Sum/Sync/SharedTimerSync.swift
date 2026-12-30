import Foundation
import OSLog
import SumCore

/// Keeps this device's timer in step with the one timer every device shares on the hub (see `SharedTimer`).
///
/// A change made here goes up at once, on top of the hub's last version; if another device got there first the
/// hub refuses it and `SharedTimer.local(_:winsOver:)` decides (joining a planned session that already runs, or
/// newest change wins). Changes from other devices arrive through one long poll that the hub answers the moment
/// the timer changes, or after a minute: no polling loop, nearly no work while idle.
///
/// Macs keep the poll open while sum. runs; the iPhone and iPad while it is on screen (iOS allows no more). With no
/// hub (offline, or one without /v1/timer) the timer works on this device alone and catches up later.
@MainActor
final class SharedTimerSync {
    static let shared = SharedTimerSync()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "SharedTimer")
    private static let versionKey = "io.sum.sharedTimer.version"
    private static let pendingKey = "io.sum.sharedTimer.pending"
    private static let lastKey = "io.sum.sharedTimer.last"

    /// The hub's version this device last saw.
    private var version: Int {
        didSet { UserDefaults.standard.set(version, forKey: Self.versionKey) }
    }
    /// A change made here the hub hasn't taken yet.
    private var pending: SharedTimer? {
        didSet { Self.save(pending, Self.pendingKey) }
    }
    /// The last state agreed with the hub: what a change here is compared with.
    private(set) var last: SharedTimer? {
        didSet { Self.save(last, Self.lastKey) }
    }

    /// When the hub last said what the timer is.
    private var heardAt: Date?

    /// Whether this device knows what the timer is now. An iPhone or iPad doesn't while sum. is off screen: an entry
    /// it thinks is running may have ended long ago.
    var isCurrent: Bool { pending == nil && sendTask == nil && heardAt.map { Date().timeIntervalSince($0) < 120 } ?? false }

    private var pollTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    /// While a change from the hub is applied: what it changes here isn't sent back.
    private(set) var isApplying = false

    private init() {
        version = UserDefaults.standard.integer(forKey: Self.versionKey)
        pending = Self.load(Self.pendingKey)
        last = Self.load(Self.lastKey)
    }

    // MARK: - Running

    /// Opens the long poll (Mac: at launch; iPhone and iPad: when sum. comes on screen).
    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in await self?.pollLoop() }
        if pending != nil { send() }
    }

    /// Closes it (iPhone and iPad going to the background).
    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Exits by Emergency Exit known to every device: planned occurrences no Mac starts again.
    var exitedOccurrences: [String] { (pending ?? last)?.exitedOccurrences ?? [] }

    /// The timer here changed (started, stopped, switched task…): it goes to the hub.
    func publish(_ timer: SharedTimer) {
        guard !isApplying else { return }
        if let base = pending ?? last, base.sameState(as: timer) { return }
        pending = timer
        send()
    }

    /// Best-effort bounded synchronous flush of `pending` to `/v1/timer` for Mac sleep, shutdown, and quit,
    /// where an unstructured async `Task` would otherwise be suspended or killed before the request leaves.
    /// Uses `force: false` first and checks `SharedTimer.local(_:winsOver:)` on 409 so a sleeping/quitting Mac
    /// never resurrects a timer already stopped on another device.
    func flushPendingSync(timeout: TimeInterval = 1.5) {
        guard let timer = pending,
              let url = HubSyncEngine.shared.endpoint("/v1/timer") else { return }
        sendTask?.cancel()
        sendTask = nil

        final class SyncResult: @unchecked Sendable {
            private let lock = NSLock()
            private var _status = 0
            private var _envelope: SharedTimerEnvelope?
            func set(status: Int, envelope: SharedTimerEnvelope?) {
                lock.lock(); defer { lock.unlock() }
                _status = status
                _envelope = envelope
            }
            func get() -> (status: Int, envelope: SharedTimerEnvelope?) {
                lock.lock(); defer { lock.unlock() }
                return (_status, _envelope)
            }
        }

        func sendOnce(base: Int, force: Bool, budget: TimeInterval) -> (status: Int, envelope: SharedTimerEnvelope?) {
            guard budget > 0.1,
                  let body = try? SharedTimerCoding.encoder().encode(SharedTimerUpdate(base: base, force: force, timer: timer)) else {
                return (0, nil)
            }
            var request = URLRequest(url: url, timeoutInterval: budget)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let semaphore = DispatchSemaphore(value: 0)
            let box = SyncResult()
            let task = URLSession.shared.uploadTask(with: request, from: body) { data, response, _ in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let env = (code == 200 || code == 409) ? data.flatMap { try? SharedTimerCoding.decoder().decode(SharedTimerEnvelope.self, from: $0) } : nil
                box.set(status: code, envelope: env)
                semaphore.signal()
            }
            task.resume()
            if semaphore.wait(timeout: .now() + budget) == .timedOut {
                task.cancel()
            }
            return box.get()
        }

        let started = Date()
        var (status, envelope) = sendOnce(base: version, force: false, budget: timeout)
        if status == 409, let env = envelope {
            if let remote = env.timer, SharedTimer.local(timer, winsOver: remote) {
                let remaining = timeout - Date().timeIntervalSince(started)
                (status, envelope) = sendOnce(base: env.version, force: true, budget: remaining)
            } else {
                if pending == timer { pending = nil }
                accept(env)
                return
            }
        }
        if status == 200, let env = envelope {
            version = env.version
            last = env.timer
            if pending == timer { pending = nil }
        }
    }

    // MARK: - Sending

    private func send() {
        guard sendTask == nil else { return }
        sendTask = Task { [weak self] in
            await self?.sendPending()
            self?.sendTask = nil
        }
    }

    private func sendPending() async {
        var force = false
        var attempt = 0
        while let timer = pending, !Task.isCancelled {
            do {
                let (status, envelope) = try await put(SharedTimerUpdate(base: version, force: force, timer: timer))
                if status == 409 {
                    guard let remote = envelope.timer, SharedTimer.local(timer, winsOver: remote) else {
                        // The hub's copy stands: this device takes it up instead.
                        if pending == timer { pending = nil }
                        accept(envelope)
                        return
                    }
                    version = envelope.version
                    force = true
                    continue
                }
                version = envelope.version
                last = envelope.timer
                if pending == timer { pending = nil }
                force = false
            } catch {
                // Offline, or a hub without the shared timer: try again later; the timer keeps working here.
                attempt += 1
                try? await Task.sleep(for: .seconds(min(60, 2 << min(attempt, 5))))
            }
        }
    }

    // MARK: - Receiving

    private func pollLoop() async {
        var failures = 0
        // The first answer comes at once and is always compared: the timer here may have been restored from before.
        var first = true
        while !Task.isCancelled {
            do {
                let envelope = try await get(after: first ? -1 : version, wait: first ? 0 : 50)
                failures = 0
                defer { heardAt = Date() }
                if pending != nil || sendTask != nil {
                    // A change of ours on its way up wins or loses there, not here.
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                if first || envelope.version != version { accept(envelope) }
                first = false
            } catch is CancellationError {
                return
            } catch {
                failures += 1
                // Asleep, offline, or an old hub (404): back off, up to 10 minutes.
                let delay = (error as? URLError)?.code == .fileDoesNotExist ? 600 : min(600, 2 << min(failures, 8))
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    /// Takes the hub's timer up here.
    private func accept(_ envelope: SharedTimerEnvelope) {
        version = envelope.version
        guard let remote = envelope.timer else {
            // A hub that never had a timer: this device's goes up.
            publish(FocusTimerController.shared.snapshot())
            return
        }
        last = remote
        guard !FocusTimerController.shared.matches(remote) else { return }
        isApplying = true
        FocusTimerController.shared.adopt(remote)
        isApplying = false
        // Entries ended elsewhere arrive with the next bundle sync: fetch it now rather than in 5 minutes.
        Task {
            await HubSyncEngine.shared.syncNow()
            FocusTimerController.shared.checkStaleTimer()
        }
    }

    // MARK: - Transport

    private func get(after: Int, wait: Int) async throws -> SharedTimerEnvelope {
        guard let url = HubSyncEngine.shared.endpoint("/v1/timer?after=\(after)&wait=\(wait)") else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: TimeInterval(wait + 20)))
        try Self.check(response)
        return try SharedTimerCoding.decoder().decode(SharedTimerEnvelope.self, from: data)
    }

    private func put(_ update: SharedTimerUpdate) async throws -> (Int, SharedTimerEnvelope) {
        guard let url = HubSyncEngine.shared.endpoint("/v1/timer") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, from: try SharedTimerCoding.encoder().encode(update))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 409 else { throw URLError(status == 404 ? .fileDoesNotExist : .badServerResponse) }
        return (status, try SharedTimerCoding.decoder().decode(SharedTimerEnvelope.self, from: data))
    }

    private static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw URLError(status == 404 ? .fileDoesNotExist : .badServerResponse) }
    }

    private static func save(_ timer: SharedTimer?, _ key: String) {
        UserDefaults.standard.set(timer.flatMap { try? SharedTimerCoding.encoder().encode($0) }, forKey: key)
    }

    private static func load(_ key: String) -> SharedTimer? {
        UserDefaults.standard.data(forKey: key).flatMap { try? SharedTimerCoding.decoder().decode(SharedTimer.self, from: $0) }
    }
}
