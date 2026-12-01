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
    private struct Journal: Codable {
        var schema = 1
        var versions: [DirectCloudVersion]
        var unpublishedMacIDs: Set<UUID>?
        var reconciledRestoreID: UUID?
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
    private var unpublishedMacIDs: Set<UUID> { journal.unpublishedMacIDs ?? [] }
    // A validated fetch that could not be committed must still precede subsequent local edits.
    private var unpersistedFetch: [DirectCloudVersion]?
    private var readable = true
    private weak var library: DirectMacLibraryV1?
    private var applying = false
    private var generation = UUID()
    private var observers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?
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
            guard let (ids, receipt) = try DirectLocalBackupStore.reconciliation(in: localBackupDirectory) else { return true }
            guard readable, DirectAppLockV1.shared.canAccess, let library else { throw DirectCloudError.storage }
            // Session settings can restore through another library instance.
            // Observer order must not make a stale cached list authoritative.
            library.reload()
            guard library.readable else { throw DirectCloudError.storage }
            if journal.reconciledRestoreID != receipt {
                var next = try knownVersions()
                var pending = unpublishedMacIDs
                let knownIDs = Set(next.map(\.id))
                for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
                    let mac = library.macs.first { $0.id == id }
                    guard mac != nil || knownIDs.contains(id) else { continue }
                    let value = DirectCloudVersion(id: id, writer: writer, revision: (next.map(\.revision).max() ?? 0) + 1,
                        mac: mac, preferences: mac.map { DirectCloudPreferences(mac: $0.id) })
                    next = try DirectCloudVersion.merge(next.filter { $0.account != value.account }, [value])
                    pending.insert(id)
                }
                try persist(next, unpublished: pending, reconciledRestoreID: receipt)
            }
            try library.finishRestoreRemovals(ids.intersection(versions.map(\.id)))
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
            guard journal.schema == 1 else { throw DirectCloudError.invalid }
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
    // This protected recovery file contains only validated records, and only on failure.
    private var pendingFetchURL: URL? { library?.storageURL.appendingPathExtension("pending-cloud-fetch") }
    private func knownVersions() throws -> [DirectCloudVersion] {
        if unpersistedFetch == nil, let pendingFetchURL { unpersistedFetch = try Self.readJournal(at: pendingFetchURL).versions }
        guard let unpersistedFetch, !unpersistedFetch.isEmpty else { return versions }
        return try DirectCloudVersion.merge(versions, unpersistedFetch)
    }
    private func writeJournal(_ journal: Journal, to target: URL) throws {
        let data = try JSONEncoder().encode(journal)
        guard data.count <= 2_097_152 else { throw DirectCloudError.invalid }
        try DirectClientPlatformV1.write(data, to: target)
    }
    private func persist(_ values: [DirectCloudVersion], unpublished: Set<UUID>? = nil,
                         observed: [DirectCloudVersion]? = nil, reconciledRestoreID: UUID? = nil) throws {
        guard readable else { throw DirectCloudError.storage }
        let checked = try DirectCloudVersion.merge([], values)
        let pending = (unpublished ?? unpublishedMacIDs).intersection(checked.lazy.filter { $0.writer == self.writer }.map(\.id))
        let next = Journal(versions: checked, unpublishedMacIDs: pending.isEmpty ? nil : pending,
                           reconciledRestoreID: reconciledRestoreID ?? journal.reconciledRestoreID)
        do { try writeJournal(next, to: url) }
        catch {
            if let observed { unpersistedFetch = observed }
            if let unpersistedFetch, !unpersistedFetch.isEmpty, let pendingFetchURL {
                try writeJournal(Journal(versions: unpersistedFetch), to: pendingFetchURL)
            }
            throw error
        }
        journal = next
        if unpersistedFetch?.isEmpty != true, let pendingFetchURL {
            do { try FileManager.default.removeItem(at: pendingFetchURL) }
            catch where Self.fileIsMissing(error) { }
        }
        unpersistedFetch = []
    }
    private func acknowledgeSubmissions(_ submitted: [DirectCloudVersion]) throws {
        guard !submitted.isEmpty, !unpublishedMacIDs.isEmpty else { return }
        // A local edit may replace a version while its detached submission is in flight.
        let current = Dictionary(uniqueKeysWithValues: versions.map { ($0.account, $0) })
        let acknowledged = submitted.filter { current[$0.account] == $0 }.map(\.id)
        let pending = unpublishedMacIDs.subtracting(acknowledged)
        if pending != unpublishedMacIDs { try persist(versions, unpublished: pending) }
    }
    private func preferencesChanged(_ id: UUID) {
        #if os(iOS)
        guard !DirectLocalBackupStore.applying else { return }
        #endif
        guard !applying, library?.macs.contains(where: { $0.id == id }) == true else { return }
        // Preferences themselves live in defaults. Keep their pending IDs there
        // too, including when the journal is temporarily unreadable.
        var pending = pendingPreferenceChanges
        if pending.insert(id).inserted {
            defaults.set(pending.map(\.uuidString), forKey: Self.pendingPreferencesKey)
        }
        refresh()
    }
    private static let pendingPreferencesKey = "direct-cloud-pending-library-preferences-v1"
    private var pendingPreferenceChanges: Set<UUID> {
        Set((defaults.stringArray(forKey: Self.pendingPreferencesKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Stamp explicit local changes against the history the device has already observed.
    /// A later fetch retains the ordinary revision/writer ordering for concurrent offline edits.
    private func prepareLocalChanges(_ library: DirectMacLibraryV1) -> Bool {
        do {
            var next = try knownVersions()
            var pending = unpublishedMacIDs
            let winners = DirectCloudVersion.winners(next)
            let preferences = pendingPreferenceChanges
            let changes = library.pendingCloudChanges.union(preferences.intersection(library.macs.map(\.id)))
            let hasPendingFetch = unpersistedFetch?.isEmpty == false
            guard !changes.isEmpty || !preferences.isEmpty || hasPendingFetch else { return true }
            for id in changes.sorted(by: { $0.uuidString < $1.uuidString }) {
                let mac = library.macs.first { $0.id == id }
                let settings = mac.map { DirectCloudPreferences(mac: $0.id) }
                // An edit to an existing Mac or its preferences, like a removal,
                // follows an unchanged revision-one copy even after a sync reset.
                let followsInitialVersion = mac == nil || library.pendingCloudEdits.contains(id) || preferences.contains(id)
                let minimumRevision: Int64 = followsInitialVersion ? 2 : 1
                // A crash after journal commit but before acknowledgment replays the same intent.
                if let winner = winners[id], winner.revision >= minimumRevision,
                   winner.mac == mac, winner.preferences == settings { continue }
                let revision = max((next.map(\.revision).max() ?? 0) + 1, minimumRevision)
                let value = DirectCloudVersion(id: id, writer: writer, revision: revision,
                    mac: mac, preferences: settings)
                next = try DirectCloudVersion.merge(next.filter { $0.account != value.account }, [value])
                pending.insert(id)
            }
            if next != versions || hasPendingFetch { try persist(next, unpublished: pending) }
            try library.finishCloudChanges()
            if !preferences.isEmpty { defaults.removeObject(forKey: Self.pendingPreferencesKey) }
            return true
        } catch {
            recovery = .make(.cloudUnavailable, message: "The sync change couldn’t be saved. Local Macs are kept. Retry after checking device storage.")
            return false
        }
    }

    func refresh() {
        #if os(iOS)
        guard !DirectLocalBackupStore.pendingRecovery, !DirectLocalBackupStore.applying,
              reconcileLocalBackup() else { return }
        if enabled { keyboardCloud?.refresh(); savedControlsCloud?.refresh() }
        #endif
        guard !removingCloudCopies, readable, let library, library.readable, prepareLocalChanges(library) else { return }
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
                // A local save can commit (and its journal write can fail) while the read is in flight.
                guard library.readable, prepareLocalChanges(library) else { return }
                let observed = try DirectCloudVersion.merge(versions, remote)
                let fetched = Dictionary(uniqueKeysWithValues: remote.map { ($0.account, $0) })
                let remoteWinners = DirectCloudVersion.winners(observed)
                // Old releases could import a Mac without journaling its writer.
                // Seed an unmarked local row only after a valid fetch also has no history for it.
                let missing = library.macs.filter { remoteWinners[$0.id] == nil }
                let seeds = missing.map { mac in
                    // Migration is an initial value for this Mac, not a new user edit.
                    DirectCloudVersion(id: mac.id, writer: writer, revision: 1, mac: mac, preferences: .init(mac: mac.id))
                }
                // A partial Keychain read cannot settle a restore removal with unknown ancestry.
                // Resolve it once this Mac is observed, before applying the merged library.
                let resolved = library.pendingRestoreRemovals.intersection(remoteWinners.keys)
                var revision = observed.map(\.revision).max() ?? 0
                var removals: [DirectCloudVersion] = []
                let previousWinners = resolved.isEmpty ? [:] : DirectCloudVersion.winners(versions)
                for id in resolved.sorted(by: { $0.uuidString < $1.uuidString }) where remoteWinners[id]?.mac != nil {
                    // If the prior journal commit succeeded but the library acknowledgment failed,
                    // keep normal ordering for genuine edits made after that tombstone.
                    if let previous = previousWinners[id], previous.mac == nil { continue }
                    revision += 1
                    removals.append(DirectCloudVersion(id: id, writer: writer, revision: revision, mac: nil, preferences: nil))
                }
                let merged = try DirectCloudVersion.merge(observed, seeds + removals)
                let winners = DirectCloudVersion.winners(merged)
                let next = winners.values.compactMap(\.mac)
                guard next.count <= 64 else { throw DirectCloudError.invalid }
                let pending = unpublishedMacIDs.filter { id in
                    guard let winner = winners[id], winner.writer == writer else { return false }
                    return fetched[winner.account] != winner
                }.union(removals.map(\.id))
                // Keep fetched ancestry independently of speculative migration seeds.
                if merged != versions || pending != unpublishedMacIDs {
                    try persist(merged, unpublished: pending, observed: observed != versions ? observed : nil)
                }
                applying = true
                do {
                    defer { applying = false }
                    try library.applyCloud(next.sorted { $0.id.uuidString < $1.id.uuidString }, resolvingRestoreRemovals: resolved)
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
                   DirectClientPlatformV1.sessionAvailable, !Task.isCancelled, prepareLocalChanges(library) {
                    recovery = nil; status = "Changes may take a moment to appear on other devices."
                    if versions != merged { busy = false; refresh() }
                }
            } catch { if generation == id { recovery = .make(.cloudUnavailable) } }
        }
    }
    func removeCloudCopies() {
        guard !busy, !removingCloudCopies, DirectAppLockV1.shared.canAccess else { return }
        let prior = refreshTask
        setEnabled(false)
        let restoreRemovals = library?.pendingRestoreRemovals ?? []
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
                try await Task.detached { try transport.removeAll() }.value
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
            // Keep the Mac clocks/tombstones if that service could not be
            // removed. Losing them would let a later refresh revive old records.
            if removedMacs {
                do {
                    // Keep local versions that have never been submitted, at their original revisions.
                    let pending = unpublishedMacIDs
                    try persist(versions.filter { $0.writer == writer && pending.contains($0.id) })
                    if !restoreRemovals.isEmpty, let library {
                        // Another owner may have changed the file while cloud deletion was in flight.
                        library.reload()
                        guard library.readable else { throw DirectCloudError.storage }
                        try library.finishRestoreRemovals(restoreRemovals)
                    }
                } catch { failed = true }
            }
            if failed { recovery = .make(.cloudRemoval) }
            else {
                recovery = nil; status = "Deletion requested. Sync is off; your local Macs are kept. Other devices may take a moment to update."
            }
        }
    }
}
#endif
