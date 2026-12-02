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

    func testUnsubmittedLegacyMigrationSurvivesWriterTransfer() async throws {
        struct Journal: Decodable { let versions: [DirectCloudVersion] }
        let donor = try Fixture()
        let recipient = try Fixture()
        defer { donor.clean(); recipient.clean() }
        let mac = try DirectMacRecordV1.normalized(id: UUID(), name: "Legacy", addresses: ["legacy.invalid"], port: 5900, sshPort: 22)
        let snapshot = try JSONEncoder().encode(DirectMacLibraryV1.Snapshot(macs: [mac]))
        try FileManager.default.createDirectory(at: donor.directory, withIntermediateDirectories: true)
        try snapshot.write(to: donor.directory.appending(path: "library.json"))
        donor.start()
        donor.transport.blockNext(.write)
        defer { donor.transport.release() }
        donor.cloud.setEnabled(true)
        try await wait { donor.transport.blocked }
        let pending = try Data(contentsOf: donor.journal)
        let seed = try XCTUnwrap(JSONDecoder().decode(Journal.self, from: pending).versions.first)
        XCTAssertEqual(seed.writer, donor.writer)
        XCTAssertEqual(seed.revision, 1)

        try FileManager.default.createDirectory(at: recipient.directory, withIntermediateDirectories: true)
        try snapshot.write(to: recipient.directory.appending(path: "library.json"))
        try pending.write(to: recipient.journal)
        recipient.start()
        recipient.cloud.setEnabled(true)
        try await wait { !recipient.cloud.busy }
        XCTAssertNil(recipient.cloud.recovery)
        XCTAssertEqual(recipient.library.macs, [mac])
        let recipientVersion = try recipient.transport.versions().first
        XCTAssertEqual(recipientVersion?.writer, recipient.writer)
        XCTAssertEqual(recipientVersion?.revision, 1)
        donor.transport.release()
        try await wait { !donor.cloud.busy }
    }

    func testNewKnownRestoreRemovalOutranksOldTombstone() async throws {
        struct Journal: Encodable { let schema = 1; let versions: [DirectCloudVersion] }
        let fixture = try Fixture()
        defer { fixture.clean() }
        let mac = try DirectMacRecordV1.normalized(id: UUID(), name: "Returning peer Mac", addresses: ["peer.invalid"], port: 5900, sshPort: 22)
        // A cloud refresh can journal a tombstone and be interrupted before the library sees it.
        let older = DirectCloudVersion(id: mac.id, writer: fixture.writer, revision: 3, mac: nil, preferences: nil)
        let clock = DirectCloudVersion(id: UUID(), writer: fixture.writer, revision: 10, mac: nil, preferences: nil)
        // A genuine backup commit now removes the still-visible row.
        let snapshot = DirectMacLibraryV1.Snapshot(macs: [], cloudChanges: [mac.id: .init(kind: .restoreRemoval)])
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: fixture.directory.appending(path: "library.json"))
        try JSONEncoder().encode(Journal(versions: [older, clock])).write(to: fixture.journal)
        let peer = DirectCloudVersion(id: mac.id, writer: UUID(), revision: 8, mac: mac, preferences: .init(mac: mac.id))
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)
        fixture.start()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        let winner = DirectCloudVersion.winners(try fixture.transport.versions())[mac.id]
        XCTAssertNil(winner?.mac)
        XCTAssertEqual(winner?.revision, 11)
        XCTAssertTrue(fixture.library.macs.isEmpty)
    }

    func testDeviceLocalSettingsSaveDoesNotOverridePeerEdit() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        let id = UUID()
        defer { VNCSessionPreferences.clear(id) }
        XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "original.invalid"))
        XCTAssertTrue(fixture.library.save(id: id, name: "Local", addresses: ["original.invalid"], requiresExisting: true))
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        fixture.cloud.setEnabled(false)
        let local = try XCTUnwrap(DirectCloudVersion.winners(fixture.transport.versions())[id])
        XCTAssertEqual(local.revision, 2)
        var edited = try XCTUnwrap(local.mac)
        edited.name = "Peer Edit"
        let peer = DirectCloudVersion(id: id, writer: UUID(), revision: 3, mac: edited, preferences: local.preferences)
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)

        // The per-Mac setter sequence used by the pointer settings panel
        // when an app-wide scroll or haptics setting changes.
        VNCSessionPreferences.setSpeed(VNCSessionPreferences.speed(id), mac: id)
        VNCSessionPreferences.setFollowCursor(VNCSessionPreferences.followCursor(id), mac: id)
        VNCSessionPreferences.setTrackpad(VNCSessionPreferences.trackpad(id), mac: id)

        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        let winner = DirectCloudVersion.winners(try fixture.transport.versions())[id]
        XCTAssertEqual(winner?.revision, 3)
        XCTAssertEqual(fixture.library.macs, [edited])
    }

    func testCloudResetRecoversFromAFullJournal() async throws {
        struct Journal: Encodable { let schema = 1; let versions: [DirectCloudVersion] }
        let fixture = try Fixture()
        defer { fixture.cleanRemovalJournals(); fixture.clean() }
        let rows = try (0..<64).map { index in
            try DirectMacRecordV1.normalized(id: UUID(), name: "Mac " + String(index), addresses: ["mac" + String(index) + ".invalid"], port: 5900, sshPort: 22)
        }
        let writers = (0..<8).map { _ in UUID() }
        let versions: [DirectCloudVersion] = rows.flatMap { row -> [DirectCloudVersion] in
            writers.enumerated().map { index, writer in
                DirectCloudVersion(id: row.id, writer: writer, revision: Int64(index + 1), mac: row, preferences: .init(mac: row.id))
            }
        }
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(DirectMacLibraryV1.Snapshot(macs: rows)).write(to: fixture.directory.appending(path: "library.json"))
        try JSONEncoder().encode(Journal(versions: versions)).write(to: fixture.journal)
        fixture.start()
        XCTAssertNil(fixture.cloud.recovery)
        let original = try XCTUnwrap(rows.first)
        XCTAssertTrue(fixture.library.save(id: original.id, name: "Edited", addresses: original.addresses, requiresExisting: true))
        XCTAssertNotNil(fixture.cloud.recovery)
        fixture.cloud.removeCloudCopies()
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)

        fixture.start()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        let afterReset = DirectCloudVersion.winners(try fixture.transport.versions())
        XCTAssertEqual(afterReset[original.id]?.revision, 9)
        XCTAssertEqual(afterReset[original.id]?.mac?.name, "Edited")
    }

    func testResetDoesNotReusePublishedRevision() async throws {
        let transport = SyncTransport()
        let writer = try Fixture(transport: transport)
        let peer = try Fixture(transport: transport)
        defer { writer.cleanRemovalJournals(); writer.clean(); peer.clean() }
        writer.start()
        let id = UUID()
        XCTAssertTrue(writer.library.save(id: id, name: "Original", address: "original.invalid"))
        XCTAssertTrue(writer.library.save(id: id, name: "Before Reset", addresses: ["original.invalid"], requiresExisting: true))
        writer.cloud.setEnabled(true)
        try await wait { !writer.cloud.busy }
        let earlier = try XCTUnwrap(transport.versions().first)
        XCTAssertEqual(earlier.revision, 2)
        peer.start()
        peer.cloud.setEnabled(true)
        try await wait { !peer.cloud.busy }
        XCTAssertEqual(peer.library.macs.first?.name, "Before Reset")
        peer.cloud.setEnabled(false)

        writer.cloud.removeCloudCopies()
        try await wait { !writer.cloud.busy }
        XCTAssertNil(writer.cloud.recovery)
        XCTAssertTrue(try transport.versions().isEmpty)
        XCTAssertTrue(writer.library.save(id: id, name: "After Reset", addresses: ["original.invalid"], requiresExisting: true))
        writer.cloud.setEnabled(true)
        try await wait { !writer.cloud.busy }
        let later = try XCTUnwrap(transport.versions().first)
        XCTAssertEqual(later.mac?.name, "After Reset")
        XCTAssertGreaterThan(later.revision, earlier.revision)
        peer.cloud.setEnabled(true)
        try await wait { !peer.cloud.busy }
        XCTAssertEqual(peer.library.macs.first?.name, "After Reset")
        peer.cloud.setEnabled(false)

        // Reseeding an already-published Mac also uses a fresh revision.
        writer.cloud.removeCloudCopies()
        try await wait { !writer.cloud.busy }
        writer.cloud.setEnabled(true)
        try await wait { !writer.cloud.busy }
        let reseeded = try XCTUnwrap(transport.versions().first)
        XCTAssertEqual(reseeded.mac?.name, "After Reset")
        XCTAssertGreaterThan(reseeded.revision, later.revision)
    }

    func testFirstObservedDeletionResolvesTheSameRestoreAfterInterruptedJournalWrite() async throws {
        struct Journal: Encodable { let schema = 1; let versions: [DirectCloudVersion] }
        let fixture = try Fixture()
        defer { fixture.clean() }
        let mac = try DirectMacRecordV1.normalized(id: UUID(), name: "Peer Mac", addresses: ["peer.invalid"], port: 5900, sshPort: 22)
        let known = DirectCloudVersion(id: UUID(), writer: fixture.writer, revision: 1, mac: nil, preferences: nil)
        let snapshot = DirectMacLibraryV1.Snapshot(macs: [], cloudChanges: [mac.id: .init(kind: .restoreRemoval)])
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: fixture.directory.appending(path: "library.json"))
        try JSONEncoder().encode(Journal(versions: [known])).write(to: fixture.journal)
        var peer = DirectCloudVersion(id: mac.id, writer: UUID(), revision: 5, mac: nil, preferences: nil)
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)
        fixture.start()
        try fixture.blockJournal()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        XCTAssertEqual(fixture.library.pendingRestoreRemovals, [mac.id])
        fixture.cloud.setEnabled(false)
        try fixture.unblockJournal()

        peer.revision = 6; peer.mac = mac; peer.preferences = .init(mac: mac.id)
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)
        fixture.start()
        XCTAssertTrue(fixture.library.pendingRestoreRemovals.isEmpty)
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertEqual(DirectCloudVersion.winners(try fixture.transport.versions())[mac.id], peer)
        XCTAssertEqual(fixture.library.macs, [mac])
    }

    func testResetCannotRepublishALiveEditSupersededByARestore() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanRemovalJournals(); fixture.clean() }
        fixture.start()
        let id = UUID()
        XCTAssertTrue(fixture.library.save(id: id, name: "Saved Mac", address: "saved.invalid"))
        let peer = DirectCloudVersion(id: id, writer: UUID(), revision: 8, mac: nil, preferences: nil)
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)

        try fixture.blockJournal()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        XCTAssertEqual(fixture.library.macs.map(\.id), [id])
        fixture.cloud.setEnabled(false)
        try fixture.unblockJournal()

        // Reconstruct the library a committed backup restore writes before sync acknowledges it.
        let restored = DirectMacLibraryV1.Snapshot(macs: [], cloudChanges: [id: .init(kind: .restoreRemoval)])
        try JSONEncoder().encode(restored).write(to: fixture.library.storageURL, options: .atomic)
        fixture.cloud.removeCloudCopies()
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertTrue(try fixture.transport.versions().isEmpty)
        fixture.start()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertTrue(fixture.library.macs.isEmpty)
        let deletion = try XCTUnwrap(DirectCloudVersion.winners(fixture.transport.versions())[id])
        XCTAssertEqual(deletion.revision, 9)
        XCTAssertNil(deletion.mac)
    }

    func testPartialAcknowledgmentDoesNotRestampAnAlreadyJournaledEdit() throws {
        struct Journal: Decodable { let versions: [DirectCloudVersion] }
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        let id = UUID()
        defer { VNCSessionPreferences.clear(id) }
        XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "original.invalid"))
        try fixture.blockJournal()
        XCTAssertTrue(fixture.library.save(id: id, name: "Edited", addresses: ["edited.invalid"], requiresExisting: true))
        VNCSessionPreferences.setSpeed(2, mac: id)
        let key = "direct-cloud-pending-library-preferences-v1"
        let pending = try XCTUnwrap(fixture.defaults.dictionary(forKey: key) as? [String: String])
        try fixture.unblockJournal()
        fixture.cloud.retry()
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertTrue(fixture.library.cloudChanges.isEmpty)
        let committed = try Data(contentsOf: fixture.journal)
        let value = try XCTUnwrap(JSONDecoder().decode(Journal.self, from: committed).versions.first)
        XCTAssertEqual(value.revision, 2)
        XCTAssertEqual(value.preferences?.speed, 2)

        // Exit after the library acknowledgment and before clearing the preference token.
        fixture.defaults.set(pending, forKey: key)
        fixture.start()
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertNil(fixture.defaults.dictionary(forKey: key))
        XCTAssertEqual(try Data(contentsOf: fixture.journal), committed)
    }

    func testPendingRestoreRemovalAfterTwoLibraryFailures() async throws {
        struct Journal: Decodable { let versions: [DirectCloudVersion] }
        let writer = try XCTUnwrap(UUID(uuidString: "fedcba98-0000-4000-8000-000000000002"))
        let peer = try XCTUnwrap(UUID(uuidString: "12345678-0000-4000-8000-000000000001"))
        let fixture = try Fixture(writer: writer)
        defer { fixture.clean() }
        let mac = try DirectMacRecordV1.normalized(id: UUID(), name: "Original", addresses: ["peer.invalid"], port: 5900, sshPort: 22)
        let libraryURL = fixture.directory.appending(path: "library.json")
        let heldURL = fixture.directory.appending(path: "held-library.json")
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        let restoredLibrary = DirectMacLibraryV1.Snapshot(macs: [], pendingRestoreRemovals: [mac.id])
        try JSONEncoder().encode(restoredLibrary).write(to: libraryURL)
        fixture.start()

        var peerVersion = DirectCloudVersion(id: mac.id, writer: peer, revision: 1, mac: mac, preferences: .init(mac: mac.id))
        try fixture.transport.write(JSONEncoder().encode(peerVersion), account: peerVersion.account)
        try FileManager.default.moveItem(at: libraryURL, to: heldURL)
        try FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: false)
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        let first = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: fixture.journal))
        XCTAssertEqual(DirectCloudVersion.winners(first.versions)[mac.id]?.revision, 2)
        XCTAssertNil(DirectCloudVersion.winners(first.versions)[mac.id]?.mac)
        XCTAssertEqual(fixture.library.pendingRestoreRemovals, [mac.id])

        peerVersion.revision = 3
        peerVersion.mac?.name = "Newer Peer Edit"
        try fixture.transport.write(JSONEncoder().encode(peerVersion), account: peerVersion.account)
        fixture.cloud.retry()
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        let second = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: fixture.journal))
        XCTAssertEqual(DirectCloudVersion.winners(second.versions)[mac.id], DirectCloudVersion.winners(first.versions)[mac.id])
        XCTAssertEqual(fixture.library.pendingRestoreRemovals, [mac.id])

        try FileManager.default.removeItem(at: libraryURL)
        try FileManager.default.moveItem(at: heldURL, to: libraryURL)
        fixture.start()
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        let final = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: fixture.journal))
        XCTAssertEqual(DirectCloudVersion.winners(final.versions)[mac.id], peerVersion)
        XCTAssertEqual(fixture.library.macs.first?.name, "Newer Peer Edit")
    }

    func testUnchangedLegacySaveWaitsForRemoteHistory() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let legacy = try DirectMacRecordV1.normalized(id: UUID(), name: "Legacy", addresses: ["legacy.invalid"], port: 5900, sshPort: 22)
        let other = DirectCloudVersion(id: UUID(), writer: fixture.writer, revision: 5, mac: nil, preferences: nil)
        struct Journal: Codable { var schema = 1; let versions: [DirectCloudVersion] }
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Journal(versions: [other])).write(to: fixture.journal)
        try JSONEncoder().encode(DirectMacLibraryV1.Snapshot(macs: [legacy])).write(to: fixture.directory.appending(path: "library.json"))
        fixture.start()
        let peerRemoval = DirectCloudVersion(id: legacy.id, writer: UUID(), revision: 2, mac: nil, preferences: nil)
        try fixture.transport.write(JSONEncoder().encode(peerRemoval), account: peerRemoval.account)
        XCTAssertTrue(fixture.library.save(id: legacy.id, name: legacy.name, addresses: legacy.addresses, requiresExisting: true))
        XCTAssertEqual(fixture.library.macs, [legacy], "The saved fields were unchanged")
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        let winner = DirectCloudVersion.winners(try fixture.transport.versions())[legacy.id]
        XCTAssertEqual(winner, peerRemoval)
        XCTAssertTrue(fixture.library.macs.isEmpty)
    }

    func testDiscoveryOnUnversionedRowsDefersToFirstValidFetch() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        let removed = try DirectMacRecordV1.normalized(name: "Legacy", address: "legacy.invalid")
        let local = try DirectMacRecordV1.normalized(name: "Local", address: "local.invalid")
        try fixture.library.applyCloud([removed, local])
        let unrelated = DirectCloudVersion(id: UUID(), writer: UUID(), revision: 10, mac: nil, preferences: nil)
        struct OldJournal: Encodable { var schema = 1; let versions: [DirectCloudVersion] }
        try JSONEncoder().encode(OldJournal(versions: [unrelated])).write(to: fixture.journal)
        fixture.start()
        let peer = DirectCloudVersion(id: removed.id, writer: UUID(), revision: 2, mac: nil, preferences: nil)
        try fixture.transport.write(JSONEncoder().encode(peer), account: peer.account)
        fixture.library.updateDetectedMetadata([removed, local].map {
            .init(name: "Detected " + $0.name, host: $0.addresses[0], addresses: [], port: 5900,
                  connection: .desktop, modelIdentifier: "Macmini9,1")
        })
        fixture.start()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        let versions = try fixture.transport.versions()
        XCTAssertEqual(versions.filter { $0.id == removed.id }, [peer])
        XCTAssertEqual(fixture.library.macs.map(\.id), [local.id])
        let seed = try XCTUnwrap(versions.first { $0.id == local.id })
        XCTAssertEqual(seed.revision, 1)
        XCTAssertEqual(seed.mac?.detectedName, "Detected Local")
    }

    func testInterruptedResetCannotUploadAcknowledgedHistoryToAFreshObserver() async throws {
        for interruptedBeforeReceipt in [false, true] {
            let owner = try Fixture()
            defer { owner.cleanRemovalJournals(); owner.clean() }
            owner.start()
            let id = UUID()
            XCTAssertTrue(owner.library.save(id: id, name: "Old", address: "old.invalid"))
            owner.cloud.setEnabled(true)
            try await wait { !owner.cloud.busy }
            let removal = DirectCloudVersion(id: id, writer: UUID(), revision: 2, mac: nil, preferences: nil)
            try owner.transport.write(JSONEncoder().encode(removal), account: removal.account)
            owner.cloud.refresh()
            try await wait { !owner.cloud.busy }
            XCTAssertTrue(owner.library.macs.isEmpty)
            try owner.blockJournal()
            owner.cloud.removeCloudCopies()
            try await wait { !owner.cloud.busy }
            XCTAssertEqual(owner.cloud.recovery?.reason, .cloudRemoval)
            XCTAssertTrue(try owner.transport.versions().isEmpty)
            if interruptedBeforeReceipt {
                // Recreate the last durable state before the service returned success.
                try JSONEncoder().encode("requested").write(to: owner.journal.appendingPathExtension("reset"))
            }
            try owner.unblockJournal()
            owner.start()
            owner.cloud.setEnabled(true)
            if interruptedBeforeReceipt {
                XCTAssertFalse(owner.cloud.enabled)
                XCTAssertEqual(owner.cloud.recovery?.reason, .cloudRemoval)
                XCTAssertTrue(try owner.transport.versions().isEmpty)
                owner.cloud.removeCloudCopies()
                try await wait { !owner.cloud.busy }
                owner.cloud.setEnabled(true)
            }
            try await wait { !owner.cloud.busy }
            XCTAssertTrue(owner.cloud.enabled)
            XCTAssertNil(owner.cloud.recovery)
            let fresh = try Fixture(transport: owner.transport)
            defer { fresh.clean() }
            fresh.start()
            fresh.cloud.setEnabled(true)
            try await wait { !fresh.cloud.busy }
            XCTAssertTrue(fresh.library.macs.isEmpty)
            XCTAssertTrue(try owner.transport.versions().isEmpty)
        }
    }

    func testUnreadableResetStatePausesUntilTheUsersOptInCanResume() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        fixture.start()
        XCTAssertTrue(fixture.library.save(id: UUID(), name: "Pending", address: "test.invalid"))
        fixture.defaults.set(true, forKey: DirectCloudSyncV1.enabledKey)
        let marker = fixture.journal.appendingPathExtension("reset")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        fixture.start()
        XCTAssertFalse(fixture.cloud.enabled)
        XCTAssertEqual(fixture.cloud.recovery?.reason, .cloudUnavailable)
        XCTAssertTrue(fixture.defaults.bool(forKey: DirectCloudSyncV1.enabledKey))
        XCTAssertTrue(try fixture.transport.versions().isEmpty)
        try FileManager.default.removeItem(at: marker)
        fixture.cloud.retry()
        try await wait { !fixture.cloud.busy }
        XCTAssertTrue(fixture.cloud.enabled)
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertEqual(try fixture.transport.versions().first?.mac?.name, "Pending")
    }

    func testLegacyPendingIDsNeverRebindAWinningPeer() async throws {
        let oldWriter = try XCTUnwrap(UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"))
        let peerWriter = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let otherWriter = try XCTUnwrap(UUID(uuidString: "55555555-5555-4555-8555-555555555555"))
        for (writer, includeUnambiguousID) in [(oldWriter, false), (UUID(), true), (UUID(), false)] {
            let fixture = try Fixture(writer: writer)
            defer { fixture.clean() }
            fixture.start()
            let mac = try DirectMacRecordV1.normalized(name: "Pending local edit", address: "test.invalid")
            var updated = mac; updated.name = "Peer edit"
            let local = DirectCloudVersion(id: mac.id, writer: oldWriter, revision: 1, mac: mac, preferences: .init(mac: mac.id))
            let peer = DirectCloudVersion(id: mac.id, writer: peerWriter, revision: 2, mac: updated, preferences: .init(mac: mac.id))
            let deletion = DirectCloudVersion(id: mac.id, writer: otherWriter, revision: 2, mac: nil, preferences: nil)
            var versions = [local, peer]
            if includeUnambiguousID {
                versions.append(DirectCloudVersion(id: UUID(), writer: oldWriter, revision: 3, mac: nil, preferences: nil))
            }
            struct OldJournal: Encodable { var schema = 1; let versions: [DirectCloudVersion]; let unpublishedMacIDs: Set<UUID> }
            try fixture.library.applyCloud([mac])
            try JSONEncoder().encode(OldJournal(versions: versions, unpublishedMacIDs: Set(versions.map(\.id)))).write(to: fixture.journal)
            for value in [peer, deletion] { try fixture.transport.write(JSONEncoder().encode(value), account: value.account) }
            fixture.start()
            fixture.cloud.setEnabled(true)
            try await wait { !fixture.cloud.busy }
            let fetched = try fixture.transport.versions()
            XCTAssertEqual(DirectCloudVersion.winners(fetched)[mac.id], deletion)
            XCTAssertTrue(fixture.library.macs.isEmpty)
            let submitted = fetched.first { $0.id == mac.id && $0.writer == writer }
            if writer == oldWriter || includeUnambiguousID {
                XCTAssertEqual(submitted?.revision, 1)
                XCTAssertEqual(submitted?.mac, mac)
            } else { XCTAssertNil(submitted) }
        }
    }

    func testCloudDeletionKeepsObservedClockForUnjournaledEdit() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanRemovalJournals(); fixture.clean() }
        fixture.start()
        let id = UUID()
        XCTAssertTrue(fixture.library.save(id: id, name: "Original", address: "original.invalid"))
        let original = try XCTUnwrap(fixture.library.macs.first)
        let updated = try DirectMacRecordV1.normalized(id: id, name: "Peer Edit", addresses: ["peer.invalid"], port: 5900, sshPort: 22)
        let peerVersion = DirectCloudVersion(id: id, writer: UUID(), revision: 8, mac: updated, preferences: .init(mac: id))
        try fixture.transport.write(JSONEncoder().encode(peerVersion), account: peerVersion.account)

        try fixture.blockJournal()
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNotNil(fixture.cloud.recovery)
        XCTAssertEqual(fixture.library.macs, [original])
        let sidecar = fixture.library.storageURL.appendingPathExtension("pending-cloud-fetch")
        let observation = try Data(contentsOf: sidecar)
        XCTAssertTrue(fixture.library.save(id: id, name: "Local Edit", addresses: ["local.invalid"], requiresExisting: true))
        XCTAssertEqual(fixture.library.cloudChanges[id]?.kind, .edit)

        fixture.cloud.removeCloudCopies()
        try await wait { !fixture.cloud.busy }
        XCTAssertEqual(fixture.cloud.recovery?.reason, .cloudRemoval)
        XCTAssertTrue(try fixture.transport.versions().isEmpty)
        XCTAssertEqual(try Data(contentsOf: sidecar), observation)
        XCTAssertEqual(fixture.library.cloudChanges[id]?.kind, .edit)

        try fixture.unblockJournal()
        let postReset = DirectCloudVersion(id: UUID(), writer: UUID(), revision: 1, mac: nil, preferences: nil)
        try fixture.transport.write(JSONEncoder().encode(postReset), account: postReset.account)
        fixture.cloud.removeCloudCopies()
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        XCTAssertEqual(try fixture.transport.versions(), [postReset], "Retry finishes local cleanup after confirmed deletion")
        // Model interruption after the reset journal write but before sidecar cleanup.
        try observation.write(to: sidecar)
        fixture.start()
        struct Journal: Decodable { let versions: [DirectCloudVersion] }
        let reset = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: fixture.journal))
        XCTAssertEqual(reset.versions.map(\.revision), [9])
        try fixture.transport.write(JSONEncoder().encode(peerVersion), account: peerVersion.account)
        fixture.cloud.setEnabled(true)
        try await wait { !fixture.cloud.busy }
        XCTAssertNil(fixture.cloud.recovery)
        let winner = DirectCloudVersion.winners(try fixture.transport.versions())[id]
        XCTAssertEqual(winner?.revision, 9)
        XCTAssertEqual(fixture.library.macs.first?.name, "Local Edit")
    }

    func testRestoredJournalSubmitsUnpublishedMacUnderNewWriter() async throws {
        let source = try Fixture()
        let target = try Fixture()
        defer { source.clean(); target.clean() }
        source.start()
        let id = UUID()
        XCTAssertTrue(source.library.save(id: id, name: "Offline Mac", address: "offline.invalid"))
        let saved = try XCTUnwrap(source.library.macs.first)
        let removedID = UUID()
        XCTAssertTrue(source.library.save(id: removedID, name: "Removed Mac", address: "removed.invalid"))
        source.library.remove(try XCTUnwrap(source.library.macs.first { $0.id == removedID }))
        XCTAssertTrue(try source.transport.versions().isEmpty)
        try FileManager.default.createDirectory(at: target.directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source.journal, to: target.journal)
        try FileManager.default.copyItem(at: source.library.storageURL, to: target.directory.appending(path: "library.json"))
        target.start()
        target.cloud.setEnabled(true)
        try await wait { !target.cloud.busy }
        XCTAssertNil(target.cloud.recovery)
        XCTAssertEqual(target.library.macs, [saved])
        let versions = try target.transport.versions()
        let winner = DirectCloudVersion.winners(versions)[id]
        XCTAssertEqual(winner?.writer, target.writer)
        XCTAssertEqual(winner?.revision, 1)
        XCTAssertEqual(winner?.mac, saved)
        let deletion = try XCTUnwrap(DirectCloudVersion.winners(versions)[removedID])
        XCTAssertEqual(deletion.writer, target.writer)
        XCTAssertEqual(deletion.revision, 3)
        XCTAssertNil(deletion.mac)
        XCTAssertTrue(versions.allSatisfy { $0.writer == target.writer })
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
