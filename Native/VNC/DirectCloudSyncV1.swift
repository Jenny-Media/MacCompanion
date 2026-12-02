#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
import Observation
import Security
#if os(iOS)
import UIKit
#endif

struct DirectCloudPreferences: Codable, Equatable {
    var speed: Double
    var display: UInt32?
    var fullscreen: Bool
    var trackpad: Bool
    var followCursor: Bool
    @MainActor init(mac: UUID) {
        speed = VNCSessionPreferences.speed(mac); display = VNCSessionPreferences.display(mac)?.uint32Value
        fullscreen = VNCSessionPreferences.fullscreen(mac); trackpad = VNCSessionPreferences.trackpad(mac); followCursor = VNCSessionPreferences.followCursor(mac)
    }
    @MainActor func apply(mac: UUID) {
        VNCSessionPreferences.setSpeed(speed, mac: mac); VNCSessionPreferences.setDisplay(display.map(NSNumber.init(value:)), mac: mac)
        VNCSessionPreferences.setFullscreen(fullscreen, mac: mac); VNCSessionPreferences.setTrackpad(trackpad, mac: mac); VNCSessionPreferences.setFollowCursor(followCursor, mac: mac)
    }
}

/// A deletion is data, not a missing item, so an offline device cannot resurrect it.
struct DirectCloudVersion: Codable, Equatable {
    var schema = 1
    var id: UUID
    var writer: UUID
    var revision: Int64
    var mac: DirectMacRecordV1?
    var preferences: DirectCloudPreferences?
    var account: String { writer.uuidString.lowercased() + "." + id.uuidString.lowercased() }
    func validate() throws {
        guard schema == 1, (1...1_000_000_000).contains(revision), (mac == nil) == (preferences == nil) else { throw DirectCloudError.invalid }
        if let mac, let preferences {
            guard mac.id == id, try mac.validated() == mac,
                  preferences.speed.isFinite, (0.5...3).contains(preferences.speed) else { throw DirectCloudError.invalid }
        }
    }
    func newer(than other: Self) -> Bool { revision == other.revision ? writer.uuidString > other.writer.uuidString : revision > other.revision }
    static func merge(_ local: [Self], _ remote: [Self]) throws -> [Self] {
        guard local.count <= 512, remote.count <= 512 else { throw DirectCloudError.invalid }
        for batch in [local, remote] {
            guard Set(batch.map(\.account)).count == batch.count else { throw DirectCloudError.invalid }
            try batch.forEach { try $0.validate() }
        }
        var result = Dictionary(uniqueKeysWithValues: local.map { ($0.account, $0) })
        for value in remote {
            if let old = result[value.account], old.revision >= value.revision { continue }
            result[value.account] = value
        }
        guard result.count <= 512 else { throw DirectCloudError.invalid }
        return result.values.sorted { $0.account < $1.account }
    }
    static func winners(_ versions: [Self]) -> [UUID: Self] {
        versions.reduce(into: [:]) { result, value in
            if let old = result[value.id], !value.newer(than: old) { return }; result[value.id] = value
        }
    }
}
enum DirectCloudError: Error { case invalid, storage, locked }

protocol DirectCloudTransport: Sendable {
    func read() throws -> [Data]
    func write(_ data: Data, account: String) throws
    func removeAll() throws
    func remove(account: String) throws
}
extension DirectCloudTransport {
    func remove(account: String) throws { throw DirectCloudError.storage }
}

/// No new Apple container or access group. This separate service never reads local secrets.
struct DirectCloudKeychain: DirectCloudTransport {
    static let service = "media.jenny.maccompanion.cloud-library.v1"
    private let serviceName: String
    init(service: String = Self.service) { serviceName = service }
    private func query() throws -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: serviceName, kSecAttrSynchronizable as String: true]
        #if os(macOS) || os(visionOS)
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MacCompanionSharedKeychainGroup") as? String,
              group.hasSuffix(".media.jenny.maccompanion.ios"), !group.contains("$"),
              group.count > "media.jenny.maccompanion.ios".count + 1 else { throw DirectCloudError.storage }
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        query[kSecAttrAccessGroup as String] = group
        #endif
        return query
    }
    func read() throws -> [Data] {
        var q = try query(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let values = result as? [Data], values.count <= 512, values.allSatisfy({ $0.count <= 4096 }) else { throw DirectCloudError.storage }
        return values
    }
    func write(_ data: Data, account: String) throws {
        guard data.count <= 4096 else { throw DirectCloudError.invalid }
        var q = try query(); q[kSecAttrAccount as String] = account
        let fields: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked]
        let status = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(q.merging(fields) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw DirectCloudError.storage }
        } else if status != errSecSuccess { throw DirectCloudError.storage }
    }
    func remove(account: String) throws {
        var q = try query(); q[kSecAttrAccount as String] = account
        let status = SecItemDelete(q as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DirectCloudError.storage }
    }
    func removeAll() throws {
        let status = SecItemDelete(try query() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DirectCloudError.storage }
    }
}

enum DirectCloudSyncIssue: Equatable { case storage, capacity }

@MainActor @Observable final class DirectCloudSyncV1 {
    static let shared = DirectCloudSyncV1()
    static let enabledKey = "direct-cloud-library-enabled-v1"
    static let preferenceChanged = Notification.Name("DirectCloudLocalPreferencesChangedV1")
    static let disclosure = "Across your devices: Mac names and models, addresses, ports, My Macs tap and swipe shortcuts, and desktop preferences. On iPhone and iPad, keyboard row layouts and built-in key choices also sync. These details describe your Macs and network.\n\nPasswords, private keys, trusted Mac identities, session quick actions and saved text don’t sync.\n\nUses iCloud Keychain with your Apple Account and trusted devices; there is no separate cloud password. Enable iCloud Keychain on each device.\n\nTurning sync off keeps existing iCloud data. Use Delete Mac Data from iCloud to remove it."
    #if os(iOS)
    private var keyboardCloud: DirectKeyboardCloudSync?
    private var savedControlsCloud: DirectSavedControlsCloudSync?
    private let keyboardTransport: any DirectCloudTransport
    private let savedControlsTransport: any DirectCloudTransport
    private let localBackupDirectory: URL
    var savedControlsSyncStatus: String? { savedControlsCloud?.status }
    var keyboardSyncStatus: String? { keyboardCloud?.status }
    var syncNeedsAttention: Bool {
        recovery != nil || enabled && [keyboardCloud?.issue, savedControlsCloud?.issue].contains { $0 != nil }
    }
    var syncInProgress: Bool { busy || keyboardCloud?.busy == true || savedControlsCloud?.busy == true }
    var summary: String {
        if recovery != nil { return "iCloud needs attention. Local data is kept." }
        guard enabled else { return "Sync is off. iCloud data is kept." }
        if syncNeedsAttention { return "Sync needs attention. Local data is kept." }
        return syncInProgress ? "Syncing with iCloud…" : "Sync is on. Changes may take a moment."
    }
    #endif
    private struct Submission: Codable, Equatable {
        var writer: UUID
        let revision: Int64

        init(_ version: DirectCloudVersion) {
            writer = version.writer
            revision = version.revision
        }
    }
    private struct ChangeReceipt: Codable, Equatable {
        var libraryToken: UUID?
        var preferenceToken: UUID?
        var submission: Submission?
    }
    private struct Journal: Codable, Equatable {
        var schema = 1
        var versions: [DirectCloudVersion]
        var unpublishedMacIDs: Set<UUID>? // Read compatibility with earlier journals.
        var receipts: [UUID: ChangeReceipt]?
        var observedFetchID: UUID?
        // Payloads can be pruned after cloud deletion. Their writer's clock cannot.
        var issuedRevision: Int64?
        var reseedMacIDs: Set<UUID>?

        var clock: Int64 { max(issuedRevision ?? 0, versions.map(\.revision).max() ?? 0) }
        var changes: [UUID: ChangeReceipt] {
            get { receipts ?? [:] }
            set { receipts = newValue.isEmpty ? nil : newValue }
        }
        func version(_ id: UUID, for submission: Submission) -> DirectCloudVersion? {
            versions.first { $0.id == id && $0.writer == submission.writer && $0.revision == submission.revision }
        }
    }
    private struct SavedFetch {
        let id: UUID
        let versions: [DirectCloudVersion]
        let satisfiedRemovals: [UUID: UUID]
    }
    private let defaults: UserDefaults
    private let url: URL
    private let transport: any DirectCloudTransport
    private let applyPreferences: @MainActor (DirectCloudPreferences, UUID) -> Void
    private var writer: UUID
    private var syncIdentityReadable = true
    private let injectedWriter: UUID?
    var recovery: DirectRecoveryNotice?
    private var journal = Journal(versions: [])
    private var versions: [DirectCloudVersion] { journal.versions }
    private var loadedFetch = false
    // A validated fetch that could not be committed must still precede subsequent local edits.
    private var unpersistedFetch: SavedFetch?
    private var readable = true
    private weak var library: DirectMacLibraryV1?
    private var applying = false
    private var generation = UUID()
    private var observers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?
    private enum ResetPhase: String, Codable { case requested, removed }
    private var resetPhase: ResetPhase?
    private var retryResetRead = false
    private var resetURL: URL { url.appendingPathExtension("reset") }
    private var removingCloudCopies = false
    private(set) var enabled: Bool
    private(set) var busy = false
    private(set) var status = "Sync is off on this device."
    init(defaults: UserDefaults = .standard, url: URL? = nil, transport: any DirectCloudTransport = DirectCloudKeychain(), writerID: UUID? = nil,
         keyboardTransport: (any DirectCloudTransport)? = nil,
         savedControlsTransport: (any DirectCloudTransport)? = nil,
         localBackupDirectory: URL? = nil,
         applyPreferences: @escaping @MainActor (DirectCloudPreferences, UUID) -> Void = { $0.apply(mac: $1) }) {
        self.defaults = defaults; self.url = url ?? DirectClientPlatformV1.dataURL("direct-cloud-journal-v1.json"); self.transport = transport
        self.applyPreferences = applyPreferences
        #if os(iOS)
        self.localBackupDirectory = localBackupDirectory ?? DirectLocalBackupStore.recoveryDirectory
        if let keyboardTransport { self.keyboardTransport = keyboardTransport }
        else if writerID != nil { self.keyboardTransport = transport }
        else { self.keyboardTransport = DirectCloudKeychain(service: DirectKeyboardCloudSync.service) }
        if let savedControlsTransport { self.savedControlsTransport = savedControlsTransport }
        else if writerID != nil { self.savedControlsTransport = transport }
        else { self.savedControlsTransport = DirectSavedControlsTransport() }
        #endif
        // A restored backup must get a new writer, or two phones could overwrite one another.
        let identity = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        var identityReadable = true
        var resolvedWriter = writerID ?? UUID()
        if writerID == nil {
            do {
                if let bytes = try TerminalSecretStore.read(identity, kind: "sync-writer") {
                    guard let text = String(data: bytes, encoding: .utf8), let id = UUID(uuidString: text) else { throw DirectCloudError.storage }
                    resolvedWriter = id
                } else { try TerminalSecretStore.write(Data(resolvedWriter.uuidString.utf8), id: identity, kind: "sync-writer") }
            } catch { identityReadable = false }
        }
        injectedWriter = writerID; writer = resolvedWriter; syncIdentityReadable = identityReadable
        enabled = defaults.bool(forKey: Self.enabledKey)
        do {
            journal = try Self.readJournal(at: self.url)
        } catch { readable = false; recovery = .make(.cloudUnavailable, message: "Sync history couldn’t be read. Existing history and local Macs are kept. Retry when device storage is available.") }
        do { resetPhase = try Self.readMacReset(at: self.url.appendingPathExtension("reset")) }
        catch {
            // Pause work without replacing the user's opt-in on a temporary read failure.
            retryResetRead = true; enabled = false; recovery = .make(.cloudUnavailable)
        }
        if resetPhase != nil {
            enabled = false; defaults.set(false, forKey: Self.enabledKey)
            recovery = .make(.cloudRemoval)
        }
        if !identityReadable { readable = false; recovery = .make(.cloudUnavailable, message: "This device’s sync identity couldn’t be read. Existing data is kept. Retry when device storage is available.") }
        #if os(iOS)
        if writerID == nil && readable {
            keyboardCloud = DirectKeyboardCloudSync(writer: writer, transport: self.keyboardTransport)
            savedControlsCloud = DirectSavedControlsCloudSync(writer: writer, transport: self.savedControlsTransport)
        }
        #endif
    }
    func retry() {
        guard !busy, DirectAppLockV1.shared.canAccess else { return }
        #if os(iOS)
        keyboardCloud?.retry()
        savedControlsCloud?.retry()
        #endif
        if !readable {
            do {
                let identity = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
                var resolved = writer
                if let injectedWriter { resolved = injectedWriter }
                else if let bytes = try TerminalSecretStore.read(identity, kind: "sync-writer") {
                    guard let text = String(data: bytes, encoding: .utf8), let id = UUID(uuidString: text) else { throw DirectCloudError.storage }; resolved = id
                } else { try TerminalSecretStore.write(Data(resolved.uuidString.utf8), id: identity, kind: "sync-writer") }
                let restored = try Self.readJournal(at: url)
                writer = resolved; journal = restored; readable = true; syncIdentityReadable = true
            } catch { recovery = .make(.cloudUnavailable, message: "Sync data is still unavailable. Local Macs and the existing history are kept."); return }
        }
        #if os(iOS)
        if keyboardCloud == nil && injectedWriter == nil {
            keyboardCloud = DirectKeyboardCloudSync(writer: writer, transport: keyboardTransport)
            keyboardCloud?.setEnabled(enabled)
        }
        if savedControlsCloud == nil && injectedWriter == nil {
            savedControlsCloud = DirectSavedControlsCloudSync(writer: writer, transport: self.savedControlsTransport)
            savedControlsCloud?.setEnabled(enabled)
        }
        #endif
        recovery = nil; refresh()
    }
    func attach(_ library: DirectMacLibraryV1) {
        self.library = library
        #if os(iOS)
        keyboardCloud?.setEnabled(enabled)
        savedControlsCloud?.setEnabled(enabled)
        #endif
        library.localChange = { [weak self] _ in self?.refresh() }
        if observers.isEmpty {
            for name in [DirectClientPlatformV1.didBecomeActive, DirectAppLockV1.unlocked] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } })
            }
            observers.append(NotificationCenter.default.addObserver(forName: Self.preferenceChanged, object: nil, queue: .main) { [weak self] note in
                let id = note.object as? UUID
                MainActor.assumeIsolated { if let id { self?.preferencesChanged(id) } }
            })
            #if os(iOS)
            observers.append(NotificationCenter.default.addObserver(forName: DirectLocalBackupStore.changed, object: nil, queue: .main) { [weak self] note in
                let change = note.object as? DirectLocalBackupStore.Change
                MainActor.assumeIsolated {
                    guard let self, let library = self.library,
                          change?.libraryURL == library.storageURL.standardizedFileURL else { return }
                    _ = self.reconcileLocalBackup()
                }
            })
            #endif
        }
        refresh()
    }
    func setEnabled(_ value: Bool) {
        guard !removingCloudCopies, DirectAppLockV1.shared.canAccess else { return }
        if value, !recoverMacReset() { return }
        // Cancellation cannot stop an already admitted detached Keychain
        // write. Retain its task so restores and later refreshes can drain it.
        generation = UUID(); refreshTask?.cancel(); busy = false
        enabled = value; defaults.set(value, forKey: Self.enabledKey)
        #if os(iOS)
        keyboardCloud?.setEnabled(value)
        savedControlsCloud?.setEnabled(value)
        #endif
        if value {
            refresh()
        } else { status = "Sync is off on this device. Existing iCloud data is kept." }
    }
    #if os(iOS)
    /// Reconcile from the committed/recovered library, never from a transient
    /// restore. Keep the durable intent until the entire journal is saved.
    private func reconcileLocalBackup() -> Bool {
        do {
            guard try DirectLocalBackupStore.reconciliationIDs(in: localBackupDirectory) != nil else { return true }
            guard readable, DirectAppLockV1.shared.canAccess, let library else { throw DirectCloudError.storage }
            // Reconciliation was scheduled before the old restore even wrote its
            // rollback file. A bare ID proves neither a committed edit nor deletion.
            // Replay only the intents present in the committed or recovered library.
            library.reload()
            guard library.readable else { throw DirectCloudError.storage }
            try prepareLocalChanges(library)
            try DirectLocalBackupStore.finishReconciliation(in: localBackupDirectory)
            return true
        } catch {
            recovery = .make(.cloudUnavailable, message: "Restored data couldn’t be prepared for sync. Local data is kept. Retry when storage is available.")
            return false
        }
    }
    func pauseForLocalRestore() async throws {
        guard !removingCloudCopies else { throw DirectLocalBackupStore.Failure.cloudRemovalInProgress }
        guard DirectAppLockV1.shared.canAccess else { throw DirectCloudError.locked }
        let work = refreshTask
        setEnabled(false)
        let epoch = generation
        await work?.value
        guard !enabled, generation == epoch else { throw DirectCloudError.storage }
        await keyboardCloud?.waitForDisabledWork()
        guard !enabled, generation == epoch else { throw DirectCloudError.storage }
        await savedControlsCloud?.waitForDisabledWork()
        guard !enabled, generation == epoch else { throw DirectCloudError.storage }
        guard DirectAppLockV1.shared.canAccess else { throw DirectCloudError.locked }
    }
    #endif
    private static func readJournal(at url: URL) throws -> Journal {
        do {
            let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
            let data = try file.read(upToCount: 2_097_153) ?? Data()
            guard data.count <= 2_097_152 else { throw DirectCloudError.invalid }
            var journal = try JSONDecoder().decode(Journal.self, from: data)
            guard journal.schema == 1, (0...1_000_000_000).contains(journal.issuedRevision ?? 0) else {
                throw DirectCloudError.invalid
            }
            journal.versions = try DirectCloudVersion.merge([], journal.versions)
            guard (journal.unpublishedMacIDs ?? []).isSubset(of: journal.versions.map(\.id)) else { throw DirectCloudError.invalid }
            return journal
        } catch where Self.fileIsMissing(error) && !FileManager.default.fileExists(atPath: url.path) { return Journal(versions: []) }
    }
    private static func fileIsMissing(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(value.code)
    }

    // The library may remain writable when its separate journal directory is unavailable.
    // This protected file preserves observations independently when the main journal is unavailable.
    private var pendingFetchURL: URL? { library?.storageURL.appendingPathExtension("pending-cloud-fetch") }

    private func knownJournal() throws -> Journal {
        if !loadedFetch, let pendingFetchURL {
            var saved = try Self.readJournal(at: pendingFetchURL)
            if !saved.versions.isEmpty {
                // Give an older observation a durable identity before consuming it.
                if saved.observedFetchID == nil {
                    saved.observedFetchID = UUID()
                    try writeJournal(saved, to: pendingFetchURL)
                }
                if let id = saved.observedFetchID, id != journal.observedFetchID {
                    unpersistedFetch = SavedFetch(id: id, versions: saved.versions,
                                                  satisfiedRemovals: saved.changes.compactMapValues(\.libraryToken))
                }
            }
            loadedFetch = true
        }
        var next = journal
        if let observation = unpersistedFetch {
            next.versions = try DirectCloudVersion.merge(next.versions, observation.versions)
            next.observedFetchID = observation.id
        }
        if let legacy = journal.unpublishedMacIDs {
            // The old writer marked an ID only when its own version existed.
            // After device transfer, all marked IDs still share that writer. A
            // winning peer revision is never evidence of a pending local upload.
            let byID = Dictionary(grouping: journal.versions, by: \.id)
            let possible = legacy.map { Set((byID[$0] ?? []).map(\.writer)) }
            let common = possible.dropFirst().reduce(possible.first ?? []) { $0.intersection($1) }
            let source = common.contains(writer) ? writer : (common.count == 1 ? common.first : nil)
            if let source {
                for id in legacy {
                    if let value = byID[id]?.first(where: { $0.writer == source }) {
                        next.changes[id] = ChangeReceipt(submission: Submission(value))
                    }
                }
            }
            next.unpublishedMacIDs = nil
        }
        for (id, receipt) in next.changes {
            guard let submission = receipt.submission else { continue }
            guard var value = next.version(id, for: submission) else {
                next.changes[id]?.submission = nil
                continue
            }
            guard submission.writer != writer else { continue }
            // A system backup transfers the journal, but not the device-only writer.
            // Rebind just pending submissions, keeping their assigned revisions.
            next.versions.removeAll { $0 == value }
            value.writer = writer
            next.versions = try DirectCloudVersion.merge(next.versions, [value])
            let rebound = next.versions.contains(value) ? Submission(value) : nil
            next.changes[id]?.submission = rebound
        }
        return next
    }

    private func writeJournal(_ journal: Journal, to target: URL) throws {
        let data = try JSONEncoder().encode(journal)
        guard data.count <= 2_097_152 else { throw DirectCloudError.invalid }
        try DirectClientPlatformV1.write(data, to: target)
    }
    private func persist(_ next: Journal) throws {
        guard readable else { throw DirectCloudError.storage }
        guard next != journal else { return }
        try writeJournal(next, to: url)
        journal = next
        if let observation = unpersistedFetch, observation.id == next.observedFetchID {
            unpersistedFetch = nil
            // Even when cleanup fails or the app exits here, the committed
            // observation ID prevents replay from the old file.
            if let pendingFetchURL { try? FileManager.default.removeItem(at: pendingFetchURL) }
        }
    }
    private func rememberFetch(_ remote: [DirectCloudVersion]) throws {
        let known = try knownJournal().versions
        let observed = try DirectCloudVersion.merge(known, remote)
        if observed != known {
            var satisfied = unpersistedFetch?.satisfiedRemovals ?? [:]
            satisfied.merge(firstObservedRestoreDeletions(known: known, observed: observed)) { _, latest in latest }
            unpersistedFetch = SavedFetch(id: UUID(), versions: observed, satisfiedRemovals: satisfied)
        }
        if let observation = unpersistedFetch, let pendingFetchURL {
            var saved = Journal(versions: observation.versions, observedFetchID: observation.id)
            saved.changes = observation.satisfiedRemovals.mapValues { ChangeReceipt(libraryToken: $0) }
            try writeJournal(saved, to: pendingFetchURL)
        }
    }
    private func firstObservedRestoreDeletions(known: [DirectCloudVersion], observed: [DirectCloudVersion]) -> [UUID: UUID] {
        let knownIDs = Set(known.map(\.id))
        let winners = DirectCloudVersion.winners(observed)
        var satisfied: [UUID: UUID] = [:]
        for (id, change) in library?.cloudChanges ?? [:] where change.kind == .restoreRemoval && !knownIDs.contains(id) {
            if let winner = winners[id], winner.mac == nil { satisfied[id] = change.token }
        }
        return satisfied
    }
    private func acknowledgeSubmissions(_ submitted: [DirectCloudVersion]) throws {
        var next = journal
        for value in submitted where next.changes[value.id]?.submission == Submission(value) {
            next.changes[value.id]?.submission = nil
        }
        try persist(next)
    }
    private func add(_ value: DirectCloudVersion, receipt: ChangeReceipt, to journal: inout Journal) throws {
        journal.versions = try DirectCloudVersion.merge(journal.versions.filter { $0.account != value.account }, [value])
        journal.changes[value.id] = receipt
        journal.changes[value.id]?.submission = Submission(value)
        journal.issuedRevision = max(journal.issuedRevision ?? 0, value.revision)
    }
    private func preferencesChanged(_ id: UUID) {
        #if os(iOS)
        guard !DirectLocalBackupStore.applying else { return }
        #endif
        guard !applying, library?.macs.contains(where: { $0.id == id }) == true else { return }
        var pending = pendingPreferenceChanges
        pending[id] = UUID()
        savePendingPreferences(pending)
        refresh()
    }
    private static let pendingPreferencesKey = "direct-cloud-pending-library-preferences-v1"
    private var pendingPreferenceChanges: [UUID: UUID] {
        if let values = defaults.dictionary(forKey: Self.pendingPreferencesKey) as? [String: String] {
            return values.reduce(into: [:]) { result, item in
                if let id = UUID(uuidString: item.key), let token = UUID(uuidString: item.value) { result[id] = token }
            }
        }
        return (defaults.stringArray(forKey: Self.pendingPreferencesKey) ?? []).reduce(into: [:]) { result, value in
            if let id = UUID(uuidString: value) { result[id] = id }
        }
    }
    private func savePendingPreferences(_ pending: [UUID: UUID]) {
        if pending.isEmpty { defaults.removeObject(forKey: Self.pendingPreferencesKey) }
        else {
            defaults.set(Dictionary(uniqueKeysWithValues: pending.map { ($0.key.uuidString, $0.value.uuidString) }),
                         forKey: Self.pendingPreferencesKey)
        }
    }

    /// Assign a revision once, and retain the receipt until the producing store
    /// has acknowledged its exact token. An unresolved restore waits for history.
    private func stageLocalChanges(_ library: DirectMacLibraryV1, in next: inout Journal,
                                   against history: [DirectCloudVersion]? = nil,
                                   satisfiedRemovals: [UUID: UUID] = [:]) throws {
        let local = library.cloudChanges
        let rows = Dictionary(uniqueKeysWithValues: library.macs.map { ($0.id, $0) })
        let preferences = pendingPreferenceChanges.filter { rows[$0.key] != nil }
        let known = history ?? next.versions
        let winners = DirectCloudVersion.winners(known)
        var clock = max(next.clock, known.map(\.revision).max() ?? 0)
        next.changes = next.changes.filter { id, receipt in
            let awaitingLibrary = local[id].map { $0.token == receipt.libraryToken } ?? false
            let awaitingPreferences = preferences[id].map { $0 == receipt.preferenceToken } ?? false
            return receipt.submission != nil || awaitingLibrary || awaitingPreferences
        }

        for id in Set(local.keys).union(preferences.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
            let operation = local[id], preference = preferences[id]
            let existing = next.changes[id]
            let newLibraryChange = operation.map { $0.token != existing?.libraryToken } ?? false
            let newPreferenceChange = preference.map { $0 != existing?.preferenceToken } ?? false
            guard newLibraryChange || newPreferenceChange else { continue }
            let winner = winners[id]
            let receipt = ChangeReceipt(libraryToken: operation?.token, preferenceToken: preference, submission: existing?.submission)
            let mac = rows[id]
            let settings = mac.map { DirectCloudPreferences(mac: $0.id) }
            let minimum: Int64 = operation?.kind == .initial && preference == nil ? 1 : 2

            if operation?.kind == .discovery, preference == nil, winner?.mac == nil {
                // This local enrichment has no live ancestor. Let ordinary migration
                // compare the row with cloud history, or seed it at revision one.
                next.changes[id] = receipt
                continue
            }
            if let operation, operation.kind == .restoreRemoval {
                guard winner != nil else { continue }
                // Only a deletion first observed for this exact waiting intent
                // satisfies it. A new known-history removal gets its own version.
                if satisfiedRemovals[id] == operation.token {
                    next.changes[id] = ChangeReceipt(libraryToken: operation.token)
                    continue
                }
            } else if (!newLibraryChange || operation?.token == id), (!newPreferenceChange || preference == id), let winner,
                      winner.revision >= minimum, winner.mac == mac, winner.preferences == settings {
                // Legacy pending IDs may already have been applied before an interrupted write.
                next.changes[id] = receipt
                continue
            }
            let revision = max(clock + 1, minimum)
            clock = revision
            let value = DirectCloudVersion(id: id, writer: writer, revision: revision, mac: mac, preferences: settings)
            try add(value, receipt: receipt, to: &next)
        }
    }
    private var libraryReceipts: [UUID: UUID] { journal.changes.compactMapValues(\.libraryToken) }

    private func prepareLocalChanges(_ library: DirectMacLibraryV1) throws {
        var next = try knownJournal()
        try stageLocalChanges(library, in: &next, satisfiedRemovals: unpersistedFetch?.satisfiedRemovals ?? [:])
        try persist(next)
        try acknowledgeLocalChanges(library)
    }
    private func acknowledgeLocalChanges(_ library: DirectMacLibraryV1) throws {
        try library.finishCloudChanges(libraryReceipts)
        let preferences = pendingPreferenceChanges
        if !preferences.isEmpty {
            let remaining = preferences.filter { id, token in
                library.macs.contains { $0.id == id } && journal.changes[id]?.preferenceToken != token
            }
            if remaining != preferences { savePendingPreferences(remaining) }
        }
    }

    func refresh() {
        guard !removingCloudCopies, recoverMacReset() else { return }
        #if os(iOS)
        guard !DirectLocalBackupStore.pendingRecovery, !DirectLocalBackupStore.applying,
              reconcileLocalBackup() else { return }
        if enabled { keyboardCloud?.refresh(); savedControlsCloud?.refresh() }
        #endif
        guard !removingCloudCopies, readable, let library, library.readable else { return }
        do { try prepareLocalChanges(library) }
        catch {
            recovery = .make(.cloudUnavailable, message: "The sync change couldn’t be saved. Local Macs are kept. Retry after checking device storage.")
            return
        }
        guard enabled, !busy, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
        busy = true; generation = UUID(); let id = generation, transport = self.transport, prior = refreshTask
        refreshTask = Task {
            defer { if generation == id { busy = false; refreshTask = nil } }
            await prior?.value
            guard enabled, generation == id, !Task.isCancelled,
                  DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
            do {
                let data = try await Task.detached { try transport.read() }.value
                guard enabled, generation == id, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
                guard data.count <= 512, data.allSatisfy({ $0.count <= 4096 }) else { throw DirectCloudError.invalid }
                let remote = try data.map { try JSONDecoder().decode(DirectCloudVersion.self, from: $0) }
                // Commit prior local intents first. If that write fails, keep the
                // validated fetch so later changes still see its clock.
                do {
                    guard library.readable else { return }
                    try prepareLocalChanges(library)
                } catch {
                    try rememberFetch(remote)
                    throw error
                }
                var next = journal
                next.versions = try DirectCloudVersion.merge(versions, remote)
                let fetched = Dictionary(uniqueKeysWithValues: remote.map { ($0.account, $0) })
                let observed = DirectCloudVersion.winners(next.versions)
                // Resolve only durable restore intents, and journal the receipts
                // before applying any fetched rows.
                let satisfied = firstObservedRestoreDeletions(known: versions, observed: next.versions)
                try stageLocalChanges(library, in: &next, satisfiedRemovals: satisfied)
                for mac in library.macs where observed[mac.id] == nil {
                    let revision = next.reseedMacIDs?.contains(mac.id) == true ? next.clock + 1 : 1
                    let seed = DirectCloudVersion(id: mac.id, writer: writer, revision: revision, mac: mac,
                                                  preferences: .init(mac: mac.id))
                    try add(seed, receipt: ChangeReceipt(), to: &next)
                }
                let merged = next.versions
                let winners = DirectCloudVersion.winners(merged)
                let rows = winners.values.compactMap(\.mac)
                guard rows.count <= 64 else { throw DirectCloudError.invalid }
                for (id, receipt) in next.changes {
                    guard let submission = receipt.submission else { continue }
                    if let winner = winners[id], Submission(winner) == submission,
                       fetched[winner.account] != winner { continue }
                    next.changes[id]?.submission = nil
                }
                do { try persist(next) }
                catch {
                    try rememberFetch(remote)
                    throw error
                }
                applying = true
                do {
                    defer { applying = false }
                    try library.applyCloud(rows.sorted { $0.id.uuidString < $1.id.uuidString }, acknowledging: libraryReceipts)
                    for value in winners.values {
                        if let preferences = value.preferences, preferences != DirectCloudPreferences(mac: value.id) {
                            applyPreferences(preferences, value.id)
                        }
                    }
                }
                var submitted: [DirectCloudVersion] = []
                do {
                    for value in merged where value.writer == writer && fetched[value.account] != value {
                        guard enabled, generation == id, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable, !Task.isCancelled else { break }
                        let bytes = try JSONEncoder().encode(value), account = value.account
                        try await Task.detached { try transport.write(bytes, account: account) }.value
                        submitted.append(value)
                    }
                } catch {
                    try acknowledgeSubmissions(submitted)
                    throw error
                }
                try acknowledgeSubmissions(submitted)
                if enabled, generation == id, DirectAppLockV1.shared.canAccess,
                   DirectClientPlatformV1.sessionAvailable, !Task.isCancelled {
                    try prepareLocalChanges(library)
                    recovery = nil; status = "Changes may take a moment to appear on other devices."
                    if versions != merged { busy = false; refresh() }
                }
            } catch { if generation == id { recovery = .make(.cloudUnavailable) } }
        }
    }
    private static func readMacReset(at url: URL) throws -> ResetPhase? {
        do {
            let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
            let data = try file.read(upToCount: 32) ?? Data()
            guard data.count < 32 else { throw DirectCloudError.invalid }
            return try JSONDecoder().decode(ResetPhase.self, from: data)
        } catch where fileIsMissing(error) && !FileManager.default.fileExists(atPath: url.path) { return nil }
    }
    private func markMacReset(_ phase: ResetPhase) throws {
        try DirectClientPlatformV1.write(JSONEncoder().encode(phase), to: resetURL)
        resetPhase = phase; retryResetRead = false
    }
    private func clearMacReset() throws {
        try FileManager.default.removeItem(at: resetURL)
        resetPhase = nil
    }
    private func recoverMacReset() -> Bool {
        do {
            if retryResetRead {
                guard DirectAppLockV1.shared.canAccess else { throw DirectCloudError.locked }
                resetPhase = try Self.readMacReset(at: resetURL)
                retryResetRead = false
                if resetPhase != nil { defaults.set(false, forKey: Self.enabledKey) }
                else if defaults.bool(forKey: Self.enabledKey) {
                    enabled = true
                    #if os(iOS)
                    keyboardCloud?.setEnabled(true); savedControlsCloud?.setEnabled(true)
                    #endif
                }
            }
            guard let resetPhase else { return true }
            // An interrupted request may or may not have reached Keychain. Leave
            // it for explicit deletion retry; it is unsafe to upload or delete again here.
            guard resetPhase == .removed, readable, DirectAppLockV1.shared.canAccess else { throw DirectCloudError.storage }
            #if os(iOS)
            // Startup and foreground callbacks can arrive before backup rollback
            // finishes. The library used for compaction must be authoritative.
            guard !DirectLocalBackupStore.pendingRecovery, !DirectLocalBackupStore.applying else { throw DirectCloudError.storage }
            #endif
            try compactRemovedMacHistory()
            try clearMacReset()
            recovery = nil
            return true
        } catch {
            recovery = .make(retryResetRead ? .cloudUnavailable : .cloudRemoval)
            return false
        }
    }
    private func compactRemovedMacHistory() throws {
        if let library {
            // Another owner may have changed the file during deletion.
            library.reload()
            guard library.readable else { throw DirectCloudError.storage }
        }
        var next = try knownJournal()
        let history = next.versions
        let winners = DirectCloudVersion.winners(history)
        let issued = history.filter { $0.writer == writer }
        let issuedRevision = max(next.issuedRevision ?? 0, issued.map(\.revision).max() ?? 0)
        next.issuedRevision = issuedRevision == 0 ? nil : issuedRevision
        // Remember which saved rows need a new version when reseeded.
        let savedIDs = Set(library?.macs.map(\.id) ?? [])
        let reseed = (next.reseedMacIDs ?? []).union(issued.map(\.id)).intersection(savedIDs)
        next.reseedMacIDs = reseed.isEmpty ? nil : reseed
        // Compact acknowledged history before adding pending versions.
        // Keep the original clocks available during staging.
        var pending: [DirectCloudVersion] = []
        for (id, receipt) in next.changes {
            guard let submission = receipt.submission else { continue }
            if let winner = winners[id], Submission(winner) == submission { pending.append(winner) }
            else { next.changes[id]?.submission = nil }
        }
        next.versions = try DirectCloudVersion.merge([], pending)
        if let library {
            try stageLocalChanges(library, in: &next, against: history,
                                  satisfiedRemovals: unpersistedFetch?.satisfiedRemovals ?? [:])
        }
        try persist(next)
        if let library { try acknowledgeLocalChanges(library) }
    }
    func removeCloudCopies() {
        guard !busy, !removingCloudCopies, DirectAppLockV1.shared.canAccess else { return }
        let prior = refreshTask
        setEnabled(false)
        removingCloudCopies = true; busy = true; let transport = self.transport
        Task {
            defer { removingCloudCopies = false; busy = false }
            await prior?.value
            // Independent cloud services must remain removable when another
            // service or its local journal is unavailable. Report partial failure
            // only after every removal and local-history cleanup was attempted.
            var failed = false, removedMacs = false
            do {
                guard DirectAppLockV1.shared.canAccess else { throw DirectCloudError.locked }
                if resetPhase != .removed {
                    let alreadyPending = retryResetRead || resetPhase != nil
                    try markMacReset(.requested)
                    do { try await Task.detached { try transport.removeAll() }.value }
                    catch {
                        // Keychain reported failure for this request. A preexisting
                        // fence can also represent a previous, unconfirmed deletion.
                        if !alreadyPending { try clearMacReset() }
                        throw error
                    }
                    try markMacReset(.removed)
                }
                removedMacs = true
            }
            catch { failed = true }
            #if os(iOS)
            do {
                if let keyboardCloud { try await keyboardCloud.removeCloudCopies() }
                else {
                    guard DirectAppLockV1.shared.canAccess else { throw DirectCloudError.locked }
                    guard syncIdentityReadable else { throw DirectCloudError.storage }
                    try DirectKeyboardCloudSync.prepareForCloudRemoval(writer: writer)
                    let layoutTransport = keyboardTransport
                    try await Task.detached { try layoutTransport.removeAll() }.value
                }
            } catch { failed = true }
            do {
                if let savedControlsCloud { try await savedControlsCloud.removeCloudCopies() }
                else {
                    guard DirectAppLockV1.shared.canAccess else { throw DirectCloudError.locked }
                    guard syncIdentityReadable else { throw DirectCloudError.storage }
                    try DirectSavedControlsCloudSync.prepareForCloudRemoval(writer: writer)
                    let contentTransport = savedControlsTransport
                    try await Task.detached { try contentTransport.removeAll() }.value
                }
            } catch { failed = true }
            #endif
            if removedMacs, !recoverMacReset() { failed = true }
            if failed { recovery = .make(.cloudRemoval) }
            else {
                recovery = nil; status = "Deletion requested. Sync is off; your local Macs are kept. Other devices may take a moment to update."
            }
        }
    }
}
#endif
