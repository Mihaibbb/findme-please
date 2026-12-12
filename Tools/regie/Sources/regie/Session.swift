import Foundation
@testable import FriendFinderKit
import RegieCore

/// One announcement sent in this run.
struct SentEntry: Identifiable, Equatable {
    let announcement: Announcement
    /// Signed with the throwaway key of the hidden control: phones must reject it.
    let isFake: Bool

    var id: String { (isFake ? "fake-" : "real-") + announcement.idHex }

    var programmeAnnouncement: ProgrammeAnnouncement {
        ProgrammeAnnouncement(
            id: announcement.id,
            kind: announcement.kind.rawValue,
            text: announcement.text,
            issuedAt: announcement.issuedAt,
            expiresAt: announcement.expiresAt
        )
    }

    /// The change and its human text, when this is a programme change the phones read.
    var programmeParts: (change: ProgrammeChange, humanText: String)? {
        ProgrammeChange.parse(programmeAnnouncement)
    }

    /// What a phone shows: the human text of a programme change (the machine line when there is
    /// none), otherwise the whole text.
    var shownText: String {
        guard let parts = programmeParts else { return announcement.text }
        return parts.humanText.isEmpty
            ? (ProgrammeEncoder.leadingMachineLine(of: announcement.text) ?? announcement.text)
            : parts.humanText
    }
}

/// Builds and runs the engine, as Tools/ffnode/Sources/ffnode/Node.swift does, and keeps
/// what the window shows. Main actor only.
///
/// The organizer code lives only in memory: in the engine's in-memory store, never on disk,
/// in a log or on screen.
@MainActor
final class Session: ObservableObject {
    enum Phase: Equatable {
        case start
        case running
    }

    /// The neutral point the stand-in location reports. Sharing is paused, so it never leaves.
    static let neutralPoint = Coordinate(latitude: 0, longitude: 0)
    static let displayName = "Regie"
    /// Seconds between status reads.
    static let pollInterval: Duration = .seconds(1)

    @Published private(set) var phase = Phase.start
    @Published private(set) var startError: String?
    @Published private(set) var isStarting = false
    @Published private(set) var bluetooth = BluetoothStatus.unknown
    /// Distinct phones with an open, greeted Bluetooth link to this Mac.
    @Published private(set) var phonesLinked = 0
    /// Distinct mesh sessions heard in the last 60 s, relayed ones included.
    @Published private(set) var phonesHeard = 0
    @Published private(set) var isOrganizer = false
    @Published private(set) var sent: [SentEntry] = []
    /// IDs the real engine lists as valid now (its `announcements` stream).
    @Published private(set) var realValidIDs: Set<UInt64> = []
    /// IDs the fake engine lists as valid now.
    @Published private(set) var fakeValidIDs: Set<UInt64> = []
    @Published private(set) var now = Date()

    // Window state: the composer and the "Program" section.
    @Published var draft = ComposerDraft()
    @Published var isSending = false
    @Published var sendResult: (ok: Bool, message: String)?
    @Published var selectedActID: String?
    @Published var choice = ProgrammeChoice(time: 0)
    @Published var timeText = ""
    @Published var isFakePanelShown = false

    /// The key given in FF_ORGANIZER_PUBKEY; nil when not set.
    let environmentPublicKey: String?
    /// The code given in FF_ORGANIZER_CODE, used when the field is left empty. Never shown.
    /// Dropped after the first start attempt (right or wrong) so it does not stay held here, and
    /// removed from this process's environment at launch so no child process inherits it.
    private var environmentCode: String?
    /// REGIE_DEMO, for the README's screenshots only: `programme` or `sent` (see `runDemoStep`).
    private let demoStep: String?

    private var bluetoothLink: CoreBluetoothLinkLayer?
    private var engine: FriendFinderEngine?
    private var fakeEngine: FriendFinderEngine?
    private var tasks: [Task<Void, Never>] = []

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let key = environment["FF_ORGANIZER_PUBKEY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        environmentPublicKey = (key?.isEmpty ?? true) ? nil : key
        let code = environment["FF_ORGANIZER_CODE"]
        environmentCode = (code?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ? nil : code
        // The environment copy is of no further use; a child process would inherit it.
        unsetenv("FF_ORGANIZER_CODE")
        demoStep = environment["REGIE_DEMO"]
    }

    var hasVerifiedKey: Bool { environmentPublicKey != nil }

    var hasEnvironmentCode: Bool { environmentCode != nil }

    // MARK: Start

    /// Checks the code, builds the engine, creates a throwaway group, pauses sharing, unlocks
    /// organizer mode and starts. A wrong code leaves the window on the start screen.
    func start(typedCode: String) async {
        guard phase == .start, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        startError = nil
        let typed = typedCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = typed.isEmpty ? (environmentCode ?? "") : typedCode
        // The environment code is used once: whatever the outcome, this object stops holding it.
        environmentCode = nil
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            startError = Strings.errorEmptyCode
            return
        }
        let publicKey: String
        if let environmentPublicKey {
            guard OrganizerPublicKey(hex: environmentPublicKey) != nil else {
                startError = Strings.errorInvalidKey
                return
            }
            // Checked before any engine or Bluetooth manager exists.
            guard OrganizerCredentials(code: code).publicKeyHex == environmentPublicKey.lowercased() else {
                startError = Strings.errorWrongCode
                Self.log("organizer code refused: it does not match FF_ORGANIZER_PUBKEY")
                return
            }
            publicKey = environmentPublicKey
        } else {
            // As ffnode without --organizer-pubkey: trust the code's own key.
            publicKey = OrganizerCredentials(code: code).publicKeyHex
        }

        let environment = StaticAppEnvironment()
        // Exactly as FriendFinderFactory: both roles share one Bluetooth queue.
        let bluetoothQueue = DispatchQueue(label: "app.findme.FriendFinderKit.bluetooth", qos: .userInitiated)
        let link = CoreBluetoothLinkLayer(
            roles: [
                BLECentralRole(queue: bluetoothQueue),
                BLEPeripheralRole(queue: bluetoothQueue)
            ],
            queue: bluetoothQueue,
            environment: environment
        )
        let engine = Self.makeEngine(publicKey: publicKey, link: link, environment: environment)
        engine.setDisplayName(Self.displayName)
        // A throwaway group, as `ffnode --create`; its key never leaves this process.
        _ = engine.createGroup()
        // Announce only: no position goes out, not even the neutral point.
        engine.setSharing(false, until: nil)
        engine.setCrowdSharing(false)
        guard engine.unlockOrganizer(code: code) else {
            startError = Strings.errorWrongCode
            return
        }
        do {
            try await engine.start()
        } catch FriendFinderError.bluetoothUnauthorized {
            startError = Strings.errorBluetoothRefused
            return
        } catch {
            startError = Strings.errorStart(String(describing: error))
            return
        }
        self.bluetoothLink = link
        self.engine = engine
        isOrganizer = engine.currentStatus().isOrganizer
        phase = .running
        Self.log("started; organizer \(isOrganizer ? "unlocked" : "locked"); key \(hasVerifiedKey ? "from FF_ORGANIZER_PUBKEY" : "derived from the code")")
        observe(engine.announcements, fake: false)
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: Self.pollInterval)
            }
        })
        if let demoStep { await runDemoStep(demoStep) }
    }

    private static func makeEngine(publicKey: String, link: LinkLayer, environment: StaticAppEnvironment) -> FriendFinderEngine {
        var configuration = FriendFinderConfiguration()
        configuration.organizerPublicKeyHex = publicKey
        let timerQueue = DispatchQueue(label: "app.findme.FriendFinderKit.timers", qos: .utility)
        return FriendFinderEngine(
            configuration: configuration,
            dependencies: FriendFinderEngine.Dependencies(
                link: link,
                location: FixedLocationSource(coordinate: neutralPoint),
                store: MemoryGroupStore(),
                environment: environment,
                clock: SystemWallClock(),
                scheduler: DispatchMeshScheduler(queue: timerQueue),
                internet: nil,
                crowd: nil,
                venue: nil
            )
        )
    }

    private func observe(_ stream: AsyncStream<[Announcement]>, fake: Bool) {
        tasks.append(Task { [weak self] in
            for await list in stream {
                guard let self else { return }
                self.listChanged(list, fake: fake)
            }
        })
    }

    private func listChanged(_ list: [Announcement], fake: Bool) {
        let ids = Set(list.map(\.id))
        now = Date()
        if fake {
            fakeValidIDs = ids
        } else {
            realValidIDs = ids
        }
        // Content-free evidence on stderr: ids and kinds, never the text.
        let entries = list.map { "\($0.idHex)/kind\($0.kind.rawValue)" }.joined(separator: " ")
        Self.log("\(fake ? "fake" : "real") engine announcements stream: \(list.count) valid [\(entries)]")
    }

    /// One line on stderr, as ffnode's diagnostics. Never a code, a key or an announcement text.
    static func log(_ line: String) {
        FileHandle.standardError.write(Data("regie: \(line)\n".utf8))
    }

    private func poll() {
        guard let engine else { return }
        let status = engine.currentStatus()
        let diagnostics = engine.currentDiagnostics()
        // Assigned only when changed, so the window is not redrawn every second for nothing.
        let date = Date()
        if date.timeIntervalSince(now) >= 5 { now = date }
        if bluetooth != status.bluetooth { bluetooth = status.bluetooth }
        // One phone may hold two links (one per role): count distinct neighbour sessions.
        let linked = Set(diagnostics.links.compactMap(\.neighbourSession)).count
        if phonesLinked != linked { phonesLinked = linked }
        if phonesHeard != status.nearbyPhoneCount { phonesHeard = status.nearbyPhoneCount }
        if isOrganizer != status.isOrganizer { isOrganizer = status.isOrganizer }
    }

    // MARK: Composer

    func apply(_ preset: OrganizerPreset) {
        draft.apply(preset)
        sendResult = nil
    }

    /// Sends the draft as it stands, then empties the text, as the phone organizer does.
    func sendDraft() async {
        guard draft.canSend, !isSending, let kind = AnnouncementKind(rawValue: draft.kind) else { return }
        isSending = true
        defer { isSending = false }
        let result = await send(text: draft.text, kind: kind, validMinutes: draft.validity.minutes)
        sendResult = result
        if result.ok {
            draft.text = ""
            selectedActID = nil
        }
    }

    /// Signs and sends with the organizer key. Returns the line to show under the button.
    func send(text: String, kind: AnnouncementKind, validMinutes: Int) async -> (ok: Bool, message: String) {
        guard let engine else { return (false, Strings.errorNotRunning) }
        do {
            let announcement = try await engine.sendAnnouncement(text: text, kind: kind, validMinutes: validMinutes)
            record(announcement, fake: false)
            Self.log("sent \(announcement.idHex) kind\(kind.rawValue) valid \(validMinutes) min, \(announcement.text.utf8.count) bytes")
            return (true, Strings.sentAt(Strings.clock(announcement.issuedAt)))
        } catch let error as AnnouncementError {
            return (false, Self.message(for: error))
        } catch {
            return (false, Strings.errorOther(String(describing: error)))
        }
    }

    /// Signs with a throwaway key made in memory, so every phone must reject it. The fake
    /// engine is made on first use and sends through the real engine's Bluetooth links (see
    /// `AnnouncementOnlyLink`): the real engine is never stopped or touched, so there is no
    /// switch and real sending goes on at once.
    func sendFake(text: String, validMinutes: Int = 30) async -> (ok: Bool, message: String) {
        guard let link = bluetoothLink else { return (false, Strings.errorNotRunning) }
        // Whatever is typed, the text always says it is fake: if a phone ever showed it, nobody
        // could mistake it for a real announcement.
        let text = Strings.fakeTagged(text)
        let fake: FriendFinderEngine
        if let fakeEngine {
            fake = fakeEngine
        } else {
            // In memory only, never shown or logged; a new one each run.
            let throwawayCode = "fals-" + UUID().uuidString + UUID().uuidString
            let made = Self.makeEngine(
                publicKey: OrganizerCredentials(code: throwawayCode).publicKeyHex,
                link: AnnouncementOnlyLink(base: link),
                environment: StaticAppEnvironment()
            )
            // No group: this engine only ever sends announcement frames.
            made.setSharing(false, until: nil)
            guard made.unlockOrganizer(code: throwawayCode) else {
                return (false, Strings.errorNotOrganizer)
            }
            do {
                try await made.start()
            } catch {
                return (false, Strings.errorOther(String(describing: error)))
            }
            fakeEngine = made
            observe(made.announcements, fake: true)
            fake = made
        }
        do {
            let announcement = try await fake.sendAnnouncement(text: text, kind: .urgent, validMinutes: validMinutes)
            record(announcement, fake: true)
            Self.log("sent fake \(announcement.idHex) kind3 signed with a throwaway key")
            return (true, Strings.fakeSent)
        } catch let error as AnnouncementError {
            return (false, Self.message(for: error))
        } catch {
            return (false, Strings.errorOther(String(describing: error)))
        }
    }

    private func record(_ announcement: Announcement, fake: Bool) {
        sent.insert(SentEntry(announcement: announcement, isFake: fake), at: 0)
        now = Date()
        if fake {
            fakeValidIDs.insert(announcement.id)
        } else {
            realValidIDs.insert(announcement.id)
        }
    }

    private static func message(for error: AnnouncementError) -> String {
        switch error {
        case .notOrganizer: return Strings.errorNotOrganizer
        case .textTooLong: return Strings.errorTooLong
        case .emptyText: return Strings.errorEmpty
        case .invalidDuration: return Strings.errorDuration
        }
    }

    /// Whether the engine that sent `entry` still lists it as valid.
    func isValid(_ entry: SentEntry) -> Bool {
        let listed = entry.isFake ? fakeValidIDs : realValidIDs
        return listed.contains(entry.announcement.id) && entry.announcement.isValid(at: now)
    }

    // MARK: Programme

    /// What the phones should show now: the demo programme with every real programme change
    /// sent in this run that is still valid, decided as on the phone (`Programme.applying`).
    /// Changes sent by an earlier run of the Regie, or by a phone organizer, are not known here.
    var programme: [ScheduledAct] {
        let announcements = sent
            .filter { !$0.isFake && isValid($0) }
            .map(\.programmeAnnouncement)
        return Programme.demo.applying(announcements, at: now)
    }

    func select(_ act: ScheduledAct) {
        selectedActID = act.id
        choice = ProgrammeChoice(current: act)
        timeText = ProgrammeTime.clock(choice.time)
    }

    /// The change the choices make, with its line and text; nil when nothing changes.
    func selectedChange() -> (line: String, humanText: String)? {
        guard let selectedActID, let act = Programme.demo.act(selectedActID) else { return nil }
        var current = choice
        if current.changesTime, !current.cancelled {
            guard let minutes = ProgrammeTime.festivalMinutes(typed: timeText) else { return nil }
            current.time = minutes
        }
        let change = current.change(for: act)
        guard let line = ProgrammeEncoder.machineLine(change),
              let human = ProgrammeEncoder.humanText(change) else { return nil }
        return (line, human)
    }

    func useSelectedChange() {
        guard let (line, human) = selectedChange() else { return }
        draft.useProgrammeChange(machineLine: line, humanText: human)
        sendResult = nil
    }

    // MARK: Demo hook

    /// REGIE_DEMO, for the README's screenshots only. `programme`: selects Corina Val with a new
    /// time of 23:30 and fills the composer. `sent`: sends that change for real, then a fake.
    private func runDemoStep(_ step: String) async {
        guard let act = programme.first(where: { $0.id == "a03" }) else { return }
        select(act)
        choice.changesTime = true
        timeText = "23:30"
        useSelectedChange()
        guard step == "sent" else { return }
        await sendDraft()
        _ = await sendFake(text: Strings.fakeDefaultText)
    }

    // MARK: Stop

    /// Stops both engines. Called when the window closes and when the app terminates.
    func shutdown() {
        if engine != nil { Self.log("stopping the engine") }
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        fakeEngine?.stop()
        fakeEngine = nil
        engine?.stop()
        engine = nil
        bluetoothLink = nil
    }
}
