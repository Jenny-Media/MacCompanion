#if os(iOS) || os(macOS)
import Foundation
import XCTest
#if os(iOS)
import Security
@testable import Mac_Companion
#else
@testable import MacCompanion
#endif

@MainActor final class MacLibrarySyncRecoveryTests: XCTestCase {
    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for the sync coordinator")
        throw POSIXError(.ETIMEDOUT)
    }

    func testImportedMacStaysDeletedAcrossColdStartAndJournalRecovery() async throws {
        let low = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let high = try XCTUnwrap(UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"))
        for (local, peer) in [(low, high), (high, low)] {
            for journalUnavailable in [false, true] {
                let fixture = try Fixture(writer: local)
                defer { fixture.clean() }
                let mac = try DirectMacRecordV1.normalized(name: "Imported", address: "peer.invalid")
                var remote = DirectCloudVersion(id: mac.id, writer: peer, revision: 1, mac: mac, preferences: .init(mac: mac.id))
                try fixture.transport.write(JSONEncoder().encode(remote), account: remote.account)
                fixture.start()
                fixture.cloud.setEnabled(true)
                try await wait { !fixture.cloud.busy }
                XCTAssertEqual(fixture.library.macs, [mac])
                remote.revision = 2; remote.mac = nil; remote.preferences = nil
                try fixture.transport.write(JSONEncoder().encode(remote), account: remote.account)
                if journalUnavailable { try fixture.blockJournal() }
                fixture.start()
                if journalUnavailable {
                    XCTAssertNotNil(fixture.cloud.recovery)
                    XCTAssertEqual(fixture.library.macs, [mac])
                    try fixture.unblockJournal()
                    fixture.cloud.retry()
                }
                try await wait { !fixture.cloud.busy }
                XCTAssertNil(fixture.cloud.recovery)
                XCTAssertTrue(fixture.library.macs.isEmpty)
                XCTAssertEqual(try fixture.transport.versions(), [remote])
            }
        }
    }

    func testCommittedEditsRemovalsAndPreferencesSurviveJournalFailure() async throws {
        enum Edit: CaseIterable { case rename, remove, preferences }
        for edit in Edit.allCases {
            for restart in [false, true] {
                let fixture = try Fixture()
                defer { fixture.clean() }
                fixture.start()
                let id = UUID()
                defer { VNCSessionPreferences.clear(id) }
                XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "old.invalid"))
                fixture.cloud.setEnabled(true)
                try await wait { !fixture.cloud.busy }
                try fixture.blockJournal()
                switch edit {
                case .rename:
                    XCTAssertTrue(fixture.library.save(id: id, name: "Edited", address: "new.invalid"))
                case .remove:
                    fixture.library.remove(try XCTUnwrap(fixture.library.macs.first))
                case .preferences:
                    VNCSessionPreferences.setSpeed(2.75, mac: id)
                }
                XCTAssertNotNil(fixture.cloud.recovery)
                let records = fixture.library.macs
                fixture.cloud.refresh()
                try await wait { !fixture.cloud.busy }
                XCTAssertEqual(fixture.library.macs, records)
                if restart { fixture.start(); XCTAssertNotNil(fixture.cloud.recovery) }
                try fixture.unblockJournal()
                fixture.cloud.retry()
                try await wait { !fixture.cloud.busy }
                XCTAssertNil(fixture.cloud.recovery)
                let winner = try XCTUnwrap(DirectCloudVersion.winners(fixture.transport.versions())[id])
                XCTAssertEqual(winner.revision, 2)
                XCTAssertEqual(fixture.library.macs, records)
                XCTAssertEqual(winner.mac, records.first)
                switch edit {
                case .rename:
                    XCTAssertEqual(winner.mac?.name, "Edited")
                    XCTAssertEqual(winner.mac?.addresses, ["new.invalid"])
                case .remove:
                    XCTAssertNil(winner.mac)
                case .preferences:
                    XCTAssertEqual(winner.preferences?.speed, 2.75)
                    XCTAssertEqual(VNCSessionPreferences.speed(id), 2.75)
                }
            }
        }
    }

    func testEditAfterFailedRemoteJournalUsesItsObservedClockAcrossRestart() async throws {
        for restart in [false, true] {
            let fixture = try Fixture()
            defer { fixture.clean() }
            fixture.start()
            let id = UUID()
            XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "original.invalid"))
            fixture.cloud.setEnabled(true)
            try await wait { !fixture.cloud.busy }
            var remote = try XCTUnwrap(fixture.transport.versions().first)
            remote.writer = UUID(); remote.revision = 10; remote.mac?.name = "Peer change"
            try fixture.transport.write(JSONEncoder().encode(remote), account: remote.account)
            try fixture.blockJournal()
            fixture.cloud.refresh()
            try await wait { !fixture.cloud.busy }
            XCTAssertNotNil(fixture.cloud.recovery)
            XCTAssertEqual(fixture.library.macs.first?.name, "Original")
            XCTAssertTrue(fixture.library.save(id: id, name: "After the fetch", address: "new.invalid"))
            if restart { fixture.start() }
            // A later transport read need not contain the previously observed records.
            try fixture.transport.removeAll()
            try fixture.unblockJournal()
            fixture.cloud.retry()
            try await wait { !fixture.cloud.busy }
            XCTAssertNil(fixture.cloud.recovery)
            let local = try XCTUnwrap(fixture.transport.versions().first)
            XCTAssertEqual(local.revision, 11)
            XCTAssertEqual(local.mac?.name, "After the fetch")
            // Reintroducing that peer version cannot revert the recovered edit.
            try fixture.transport.write(JSONEncoder().encode(remote), account: remote.account)
            fixture.cloud.refresh()
            try await wait { !fixture.cloud.busy }
            XCTAssertEqual(fixture.library.macs.first?.name, "After the fetch")
        }
    }

    func testUnmarkedLegacyRowsWaitForValidRemoteHistoryBeforeSeeding() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        let orphan = try DirectMacRecordV1.normalized(name: "Imported before upgrade", address: "old.invalid")
        let localOnly = try DirectMacRecordV1.normalized(name: "Local before upgrade", address: "local.invalid")
        let unrelated = DirectCloudVersion(id: UUID(), writer: UUID(), revision: 10, mac: nil, preferences: nil)
        struct OldJournal: Encodable { var schema = 1; let versions: [DirectCloudVersion] }
        try fixture.library.applyCloud([orphan, localOnly])
        let journal = try JSONEncoder().encode(OldJournal(versions: [unrelated]))
        try journal.write(to: fixture.journal)
        fixture.start()
        XCTAssertEqual(try Data(contentsOf: fixture.journal), journal)
        try fixture.transport.write(Data("unreadable".utf8), account: "broken")
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        XCTAssertEqual(try Data(contentsOf: fixture.journal), journal)
        try fixture.transport.removeAll()
        let deletion = DirectCloudVersion(id: orphan.id, writer: UUID(), revision: 2, mac: nil, preferences: nil)
        try fixture.transport.write(JSONEncoder().encode(deletion), account: deletion.account)
        fixture.cloud.retry()
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertEqual(fixture.library.macs, [localOnly])
        let versions = try fixture.transport.versions()
        XCTAssertEqual(versions.filter { $0.id == orphan.id }, [deletion])
        let seed = try XCTUnwrap(versions.first { $0.id == localOnly.id })
        XCTAssertEqual(seed.writer, fixture.writer)
        XCTAssertEqual(seed.revision, 1)
    }

    func testMigrationSeedCannotDefeatALatePeerDeletionButAnActualEditCan() async throws {
        let deletingDevice = try Fixture(), importingDevice = try Fixture()
        defer { deletingDevice.clean(); importingDevice.clean() }
        deletingDevice.start()
        XCTAssertTrue(deletingDevice.library.save(id: UUID(), name: "Legacy Mac", address: "legacy.invalid"))
        let mac = try XCTUnwrap(deletingDevice.library.macs.first)
        deletingDevice.cloud.setEnabled(true)
        try await wait { !deletingDevice.cloud.busy }
        deletingDevice.library.remove(mac)
        try await wait { !deletingDevice.cloud.busy }
        let deletion = try XCTUnwrap(deletingDevice.transport.versions().first { $0.id == mac.id })
        XCTAssertNil(deletion.mac); XCTAssertEqual(deletion.revision, 2)

        importingDevice.start()
        try importingDevice.library.applyCloud([mac])
        let unrelated = DirectCloudVersion(id: UUID(), writer: UUID(), revision: 10, mac: nil, preferences: nil)
        try importingDevice.transport.write(JSONEncoder().encode(unrelated), account: unrelated.account)
        importingDevice.cloud.setEnabled(true)
        try await wait { !importingDevice.cloud.busy }
        let seed = try XCTUnwrap(importingDevice.transport.versions().first { $0.id == mac.id })
        XCTAssertEqual(seed.revision, 1)
        try deletingDevice.transport.write(JSONEncoder().encode(seed), account: seed.account)
        deletingDevice.cloud.refresh()
        try await wait { !deletingDevice.cloud.busy }
        XCTAssertTrue(deletingDevice.library.macs.isEmpty)
        try importingDevice.transport.write(JSONEncoder().encode(deletion), account: deletion.account)
        importingDevice.start()
        try await wait { !importingDevice.cloud.busy }
        XCTAssertNil(importingDevice.cloud.recovery); XCTAssertTrue(importingDevice.library.macs.isEmpty)

        XCTAssertTrue(importingDevice.library.save(id: mac.id, name: "Explicitly saved", address: "new.invalid"))
        try await wait { !importingDevice.cloud.busy }
        let edit = try XCTUnwrap(DirectCloudVersion.winners(importingDevice.transport.versions())[mac.id])
        XCTAssertEqual(edit.revision, 11); XCTAssertEqual(edit.mac?.name, "Explicitly saved")
    }

    func testRemovingUnmarkedMacBeforeFirstFetchBeatsEitherRevisionOneSeed() async throws {
        let low = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let high = try XCTUnwrap(UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"))
        for (local, peer) in [(low, high), (high, low)] {
            let fixture = try Fixture(writer: local)
            defer { fixture.clean() }
            fixture.start()
            let old = try DirectMacRecordV1.normalized(name: "Unmarked Mac", address: "legacy.invalid")
            try fixture.library.applyCloud([old])
            fixture.library.remove(old)
            let seed = DirectCloudVersion(id: old.id, writer: peer, revision: 1, mac: old, preferences: .init(mac: old.id))
            try fixture.transport.write(JSONEncoder().encode(seed), account: seed.account)
            fixture.cloud.setEnabled(true)
            try await wait { !fixture.cloud.busy }
            XCTAssertNil(fixture.cloud.recovery); XCTAssertTrue(fixture.library.macs.isEmpty)
            let deletion = try XCTUnwrap(DirectCloudVersion.winners(fixture.transport.versions())[old.id])
            XCTAssertEqual(deletion.writer, local); XCTAssertEqual(deletion.revision, 2); XCTAssertNil(deletion.mac)
        }
    }

    func testUnpublishedEditSurvivesCloudDeletionAndRestart() async throws {
        let transport = SyncTransport()
        let editor = try Fixture(writer: XCTUnwrap(UUID(uuidString: "fedcba98-0000-4000-8000-000000000002")), transport: transport)
        let peer = try Fixture(writer: XCTUnwrap(UUID(uuidString: "12345678-0000-4000-8000-000000000001")), transport: transport)
        defer { editor.cleanRemovalJournals(); editor.clean(); peer.clean() }
        let id = UUID()
        peer.start()
        XCTAssertTrue(peer.library.save(id: id, name: "Original", address: "original.invalid"))
        peer.cloud.setEnabled(true)
        try await wait { !peer.cloud.busy }
        let original = try XCTUnwrap(transport.versions().first)
        XCTAssertEqual(original.revision, 1)
        peer.cloud.setEnabled(false)

        editor.start()
        editor.cloud.setEnabled(true)
        try await wait { !editor.cloud.busy }
        editor.cloud.setEnabled(false)
        XCTAssertTrue(editor.library.save(id: id, name: "Edited", addresses: ["edited.invalid"], requiresExisting: true))
        let edited = try XCTUnwrap(editor.library.macs.first)
        XCTAssertEqual(try transport.versions(), [original])

        editor.cloud.removeCloudCopies()
        try await wait { !editor.cloud.busy }
        XCTAssertNil(editor.cloud.recovery)
        XCTAssertTrue(try transport.versions().isEmpty)
        XCTAssertEqual(editor.library.macs, [edited])

        peer.cloud.setEnabled(true)
        try await wait { !peer.cloud.busy }
        XCTAssertEqual(try transport.versions(), [original])
        editor.start()
        editor.cloud.setEnabled(true)
        try await wait { !editor.cloud.busy }

        XCTAssertNil(editor.cloud.recovery)
        XCTAssertEqual(editor.library.macs, [edited])
        let winner = try XCTUnwrap(DirectCloudVersion.winners(transport.versions())[id])
        XCTAssertEqual(winner.writer, editor.writer)
        XCTAssertEqual(winner.revision, 2)
        XCTAssertEqual(winner.mac, edited)
    }

    func testOfflineEditAfterCloudDeletionBeatsUnchangedPeerInEitherWriterOrder() async throws {
        let low = try XCTUnwrap(UUID(uuidString: "12345678-0000-4000-8000-000000000001"))
        let high = try XCTUnwrap(UUID(uuidString: "fedcba98-0000-4000-8000-000000000002"))
        for (editingWriter, peerWriter) in [(low, high), (high, low)] {
            for restartBeforeJournalReplay in [false, true] {
                let transport = SyncTransport()
                let editor = try Fixture(writer: editingWriter, transport: transport)
                let peer = try Fixture(writer: peerWriter, transport: transport)
                defer { editor.cleanRemovalJournals(); editor.clean(); peer.clean() }
                let id = UUID()
                peer.start()
                XCTAssertTrue(peer.library.save(id: id, name: "Original", address: "original.invalid"))
                peer.cloud.setEnabled(true)
                try await wait { !peer.cloud.busy }
                let original = try XCTUnwrap(transport.versions().first)
                XCTAssertEqual(original.writer, peerWriter)
                XCTAssertEqual(original.revision, 1)
                peer.cloud.setEnabled(false)

                editor.start()
                editor.cloud.setEnabled(true)
                try await wait { !editor.cloud.busy }
                XCTAssertEqual(editor.library.macs, peer.library.macs)
                editor.cloud.removeCloudCopies()
                try await wait { !editor.cloud.busy }
                XCTAssertNil(editor.cloud.recovery)
                XCTAssertFalse(editor.cloud.enabled)
                XCTAssertTrue(try transport.versions().isEmpty)

                if restartBeforeJournalReplay { try editor.blockJournal() }
                XCTAssertTrue(editor.library.save(id: id, name: "Edited", addresses: ["edited.invalid"], requiresExisting: true))
                let edited = try XCTUnwrap(editor.library.macs.first)
                if restartBeforeJournalReplay {
                    XCTAssertNotNil(editor.cloud.recovery)
                    try editor.unblockJournal()
                    editor.start()
                }
                peer.cloud.setEnabled(true)
                try await wait { !peer.cloud.busy }
                XCTAssertEqual(try transport.versions(), [original])
                editor.cloud.setEnabled(true)
                try await wait { !editor.cloud.busy }
                peer.cloud.refresh()
                try await wait { !peer.cloud.busy }

                let winner = try XCTUnwrap(DirectCloudVersion.winners(transport.versions())[id])
                XCTAssertEqual(winner.writer, editingWriter)
                XCTAssertGreaterThan(winner.revision, original.revision)
                XCTAssertEqual(winner.mac?.name, "Edited")
                XCTAssertEqual(winner.mac?.addresses, ["edited.invalid"])
                XCTAssertEqual(editor.library.macs, [edited])
                XCTAssertEqual(peer.library.macs, [edited])
            }
        }
    }

    func testOfflineEditRetainsItsClockWhenFirstSeeingANewerPeer() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        let id = UUID()
        XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "original.invalid"))
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        fixture.cloud.setEnabled(false)
        XCTAssertTrue(fixture.library.save(id: id, name: "Offline edit", address: "offline.invalid"))
        var peer = try XCTUnwrap(fixture.transport.versions().first)
        peer.writer = UUID(); peer.revision = 10; peer.mac?.name = "Newer peer"
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertEqual(fixture.library.macs.first?.name, "Newer peer")
        XCTAssertEqual(try fixture.transport.versions().first { $0.writer == fixture.writer }?.revision, 2)
    }

    func testReadAlreadyInFlightCannotRevertEditWithUnwritableJournal() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        let id = UUID()
        XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "old.invalid"))
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        fixture.transport.blockNext(.read)
        fixture.cloud.refresh()
        try await wait { fixture.transport.blocked }
        try fixture.blockJournal()
        XCTAssertTrue(fixture.library.save(id: id, name: "New", address: "new.invalid"))
        fixture.transport.release()
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        XCTAssertEqual(fixture.library.macs.first?.name, "New")
        try fixture.unblockJournal()
        fixture.cloud.retry()
        try await wait { !fixture.cloud.busy }
        XCTAssertEqual(try fixture.transport.versions().first?.mac?.name, "New")
    }

    func testDeletionWaitsForWriteAdmittedBeforeDisabling() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanRemovalJournals(); fixture.clean() }
        fixture.start()
        XCTAssertTrue(fixture.library.save(id: UUID(), name: "Saved", address: "saved.invalid"))
        fixture.transport.blockNext(.write)
        fixture.cloud.setEnabled(true)
        try await wait { fixture.transport.blocked }
        fixture.cloud.setEnabled(false)
        fixture.cloud.removeCloudCopies()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(fixture.cloud.busy)
        XCTAssertEqual(fixture.transport.removals, 0)
        fixture.transport.release()
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertTrue(try fixture.transport.versions().isEmpty)
        XCTAssertEqual(fixture.library.macs.count, 1)
    }

    func testUnchangedRefreshSkipsWritesAndPreferencesButRepublishesMissingVersion() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        var applications = 0
        fixture.start { preferences, id in applications += 1; preferences.apply(mac: id) }
        let id = UUID()
        defer { VNCSessionPreferences.clear(id) }
        XCTAssertTrue(fixture.library.save(id: id, name: "Saved", address: "saved.invalid"))
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        let writes = fixture.transport.writes
        for _ in 0..<2 { fixture.cloud.refresh(); try await wait { !fixture.cloud.busy } }
        XCTAssertEqual(fixture.transport.writes, writes)
        XCTAssertEqual(applications, 0)
        try fixture.transport.removeAll()
        fixture.cloud.refresh()
        try await wait { !fixture.cloud.busy }
        XCTAssertEqual(fixture.transport.writes, writes + 1)
        var changed = try XCTUnwrap(fixture.transport.versions().first)
        changed.writer = UUID(); changed.revision += 1; changed.preferences?.speed = 2.5
        try fixture.transport.write(JSONEncoder().encode(changed), account: changed.account)
        fixture.cloud.refresh()
        try await wait { !fixture.cloud.busy }
        XCTAssertEqual(VNCSessionPreferences.speed(id), 2.5)
        fixture.cloud.refresh()
        try await wait { !fixture.cloud.busy }
        XCTAssertEqual(applications, 1)
    }
}

@MainActor private final class Fixture {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let writer: UUID
    let transport: SyncTransport
    var cloud: DirectCloudSyncV1!
    var library: DirectMacLibraryV1!
    var journal: URL { directory.appending(path: "journal.json") }
    var originalJournal: URL { directory.appending(path: "saved-journal.json") }

    init(writer: UUID = UUID(), transport: SyncTransport = SyncTransport()) throws {
        self.writer = writer
        self.transport = transport
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }
    func start(apply: @escaping @MainActor (DirectCloudPreferences, UUID) -> Void = { $0.apply(mac: $1) }) {
        cloud = DirectCloudSyncV1(defaults: defaults, url: journal, transport: transport, writerID: writer,
            keyboardTransport: SyncTransport(), savedControlsTransport: SyncTransport(),
            localBackupDirectory: directory.appending(path: "backup"), applyPreferences: apply)
        library = DirectMacLibraryV1(url: directory.appending(path: "library.json"), removeLogin: { _ in })
        cloud.attach(library)
    }
    func blockJournal() throws {
        try FileManager.default.moveItem(at: journal, to: originalJournal)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
    }
    func unblockJournal() throws {
        try FileManager.default.removeItem(at: journal)
        try FileManager.default.moveItem(at: originalJournal, to: journal)
    }
    func cleanRemovalJournals() {
        #if os(iOS)
        // Cloud deletion resets these device-local journals for the synthetic writer.
        for kind in ["keyboard-cloud-journal-v1", "saved-controls-cloud-journal-v1"] {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "media.jenny.maccompanion.ssh-\(kind).v1",
                kSecAttrAccount as String: writer.uuidString.lowercased(),
                kSecAttrSynchronizable as String: false] as CFDictionary)
        }
        #endif
    }
    func clean() {
        transport.release()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class SyncTransport: DirectCloudTransport, @unchecked Sendable {
    enum Operation { case read, write }
    private let condition = NSCondition()
    private var pending: Operation?
    private var waiting = false
    private var storage: [String: Data] = [:]
    private var writeCount = 0
    private var removalCount = 0
    var blocked: Bool { condition.withLock { waiting } }
    var writes: Int { condition.withLock { writeCount } }
    var removals: Int { condition.withLock { removalCount } }
    func blockNext(_ operation: Operation) { condition.withLock { pending = operation } }
    func release() { condition.withLock { pending = nil; condition.broadcast() } }
    private func waitIfBlocked(_ operation: Operation) throws {
        let deadline = Date.now.addingTimeInterval(5)
        while pending == operation {
            waiting = true
            if !condition.wait(until: deadline) { throw DirectCloudError.storage }
        }
        waiting = false
    }
    func read() throws -> [Data] {
        try condition.withLock { try waitIfBlocked(.read); return Array(storage.values) }
    }
    func write(_ data: Data, account: String) throws {
        try condition.withLock {
            try waitIfBlocked(.write)
            storage[account] = data; writeCount += 1
        }
    }
    func versions() throws -> [DirectCloudVersion] {
        try read().map { try JSONDecoder().decode(DirectCloudVersion.self, from: $0) }
    }
    func removeAll() throws { condition.withLock { storage = [:]; removalCount += 1 } }
}
#endif
