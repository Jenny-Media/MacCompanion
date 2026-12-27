#if os(iOS)
import XCTest
import Observation
import SwiftUI
import UIKit
import Vision
import NIOSSH
@preconcurrency @testable import Citadel
@testable import Mac_Companion

@MainActor final class DirectFilesCompanionPresentationTests: XCTestCase {
    func testIdentityMismatchProvidesVerificationBeforeAuthentication() async throws {
        let probe = FilesDirectoryTestProbe()
        let hostKey = NIOSSHPrivateKey(ed25519Key: .init())
        let server = try await filesDirectoryTestServer(probe: probe, hostKey: hostKey)
        defer { Task { await probe.shutdown(); try? await server.close().get() } }
        let offered = String(openSSHPublicKey: hostKey.publicKey)
        let oldPin = TerminalSSHKey.create().publicKey
        let root = try DirectFilesLocalStore.root(); defer { try? FileManager.default.removeItem(at: root) }
        let library = DirectMacLibraryV1(url: root.appendingPathComponent("macs.json"), removeLogin: { _ in })

        for temporary in [false, true] {
            let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Mac", addresses: ["127.0.0.1"],
                sshPort: try XCTUnwrap(server.localAddress?.port))
            try TerminalSecretStore.approveHostKey(oldPin, id: mac.id)
            defer { try? TerminalSecretStore.removeTemporaryIdentity(mac.id) }
            if !temporary {
                XCTAssertTrue(library.save(id: mac.id, name: mac.name, addresses: mac.addresses, sshPort: mac.sshPort))
            }
            let files = DirectFilesSession(mac: mac, libraryURL: library.storageURL)
            defer { files.close() }
            if !temporary {
                files.connect(username: "synthetic", password: "synthetic-only", key: nil, remember: true)
                try await wait { !files.busy }
                XCTAssertEqual(files.connectionRecovery?.reason, .identityChanged)
                XCTAssertEqual(files.connectionRecovery?.presentedIdentity?.fingerprint, TerminalSecretStore.fingerprint(offered))
                XCTAssertEqual(files.connectionRecovery?.presentedIdentity?.keyType, "ssh-ed25519")
                try await wait { !DirectMacConnections.shared.isActive(mac.id) }
            }

            let panel = DirectConnectionPanelHost()
            let presenter = UIViewController()
            let mount = try CompanionFilesMount(controller: presenter)
            let coordinator = VNCRemoteDesktopView.Coordinator(mac: mac, files: files)
            let viewer = CompanionVNCViewer()
            do {
                panel.attach(presenter)
                viewer.connectionPanelHost = panel
                viewer.preventsAutomaticConnection = true
                viewer.macName = mac.name
                viewer.sshPort = mac.sshPort
                presenter.addChild(viewer); viewer.view.frame = mount.window.bounds
                presenter.view.addSubview(viewer.view); viewer.didMove(toParent: presenter)
                viewer.foregrounded()
                coordinator.viewer = viewer
                coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
                let verify = try XCTUnwrap(viewer.value(forKey: "connect") as? UIButton)
                try await waitForRecovery("desktop identity mismatch") {
                    verify.currentTitle == "How to Verify" && verify.window != nil && presenter.presentedViewController?.isBeingPresented == false
                }
                verify.sendActions(for: .touchUpInside)
                try await waitForRecovery("verification guide") {
                    presenter.presentedViewController?.presentedViewController?.isBeingPresented == false
                }
                var text = ""
                let step = temporary ? "End the temporary session" : "Forget the old key"
                try await waitForRecovery(step, diagnostics: { text }) {
                    text = (try? mount.recognizedText(in: mount.snapshot())) ?? ""
                    return text.contains("Presented by the server") && text.contains("ssh-ed25519") && text.contains("SHA256:") && text.contains(step)
                }
                XCTAssertEqual(probe.authentications, 0)
                XCTAssertEqual(try TerminalSecretStore.hostKey(mac.id), oldPin)
                XCTAssertEqual(library.macs.contains { $0.id == mac.id }, !temporary)
                try await wait { !DirectMacConnections.shared.isActive(mac.id) }
            } catch {
                viewer.stop()
                await mount.close(afterDismissing: panel)
                throw error
            }
            viewer.stop()
            await mount.close(afterDismissing: panel)
        }
    }

    func testSavedLoginRecoveryRequiresAChangeToTheSelectedCredential() {
        let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Login", addresses: ["127.0.0.1"])
        let files = DirectFilesSession(mac: mac)
        defer { files.close() }
        let saved = DirectMacAccessProfile.Password(username: "synthetic", password: "synthetic-only")
        let previous = DirectMacAccessProfile(login: saved, sshMethod: .password)
        let rejected = DirectFilesSession.SavedLogin(profile: previous, useSSH: false)
        let message = "Synthetic login rejection"
        files.reportConnectionRecovery(.rejectedLogin, message: message)
        files.updateSavedLoginRecovery(previous: rejected, current: rejected)
        XCTAssertEqual(files.connectionRecovery?.reason, .rejectedLogin)

        var current = previous
        current.sshPassword = .init(username: "alternate", password: "synthetic-alternate")
        files.updateSavedLoginRecovery(previous: rejected, current: .init(profile: current, useSSH: false))
        XCTAssertEqual(files.connectionRecovery?.reason, .rejectedLogin)
        XCTAssertEqual(files.message, message)
        current.login?.password = "synthetic-changed"
        files.updateSavedLoginRecovery(previous: rejected, current: .init(profile: current, useSSH: false))
        XCTAssertNil(files.connectionRecovery)

        current.sshMethod = .key
        current.keyID = UUID()
        let blankAccount = DirectFilesSession.SavedLogin(profile: current, useSSH: true)
        files.reportConnectionRecovery(.missingLogin, message: "Select a key")
        files.updateSavedLoginRecovery(previous: .missing("Select a key"), current: blankAccount)
        XCTAssertEqual(files.connectionRecovery?.reason, .missingLogin)
        XCTAssertTrue(files.message?.contains("Add the Terminal account") == true)
        current.keyUsername = "synthetic"
        files.updateSavedLoginRecovery(previous: blankAccount, current: .init(profile: current, useSSH: true))
        XCTAssertNil(files.connectionRecovery)
    }

    func testFilesUsesNoSeparateCredentialFormAtNarrowAndAccessibilitySizes() async throws {
        for large in [false, true] {
            let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Files Companion", addresses: ["127.0.0.1"])
            let session = DirectFilesSession(mac: mac)
            defer { session.close() }
            var view = DirectFilesView(mac: mac, session: session, retainWhenDismissed: true)
            view.sessionAvailable = { false }
            let mount = try CompanionFilesMount(view.dynamicTypeSize(large ? .accessibility5 : .large))
            defer { mount.close() }
            try await Task.sleep(for: .milliseconds(150))
            mount.layout()
            XCTAssertTrue(mount.fields.isEmpty, "Files must not add its own account, password or key-selection form")
            XCTAssertEqual(session.phase, .signIn); XCTAssertFalse(session.busy)
            XCTAssertFalse(DirectMacConnections.shared.isActive(mac.id))
            XCTAssertGreaterThan(mount.window.bounds.height, 0)
        }
    }
    func testSheetDismissalAndRemountKeepAuthenticatedFilesAndDirectory() async throws {
        let probe = FilesDirectoryTestProbe()
        let server = try await filesDirectoryTestServer(probe: probe)
        defer { Task { await probe.shutdown(); try? await server.close() } }
        let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Retained Companion", addresses: ["127.0.0.1"], sshPort: try XCTUnwrap(server.localAddress?.port))
        let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: mac.sshPort,
            authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") }, hostKeyValidator: .acceptAnything()))
        defer { Task { try? await client.close() } }
        let files = DirectFilesSession(mac: mac); defer { files.close() }
        let context = DirectFilesConnectionContext(client: client, macID: mac.id, account: "synthetic", keyID: nil, generation: UUID())
        files.connectBorrowed(context)
        try await wait { !files.busy }
        XCTAssertEqual(files.phase, .ready)
        let path = files.directory?.path
        let mount = try CompanionFilesMount(DirectFilesView(mac: mac, session: files, retainWhenDismissed: true))
        defer { mount.close() }
        try await Task.sleep(for: .milliseconds(100))
        mount.hide()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(files.phase, .ready); XCTAssertFalse(files.isClosed)
        XCTAssertEqual(files.directory?.path, path)
        mount.show(DirectFilesView(mac: mac, session: files, retainWhenDismissed: true))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(files.phase, .ready); XCTAssertEqual(files.directory?.path, path)
        XCTAssertTrue(mount.fields.isEmpty)
    }
    func testStandaloneFilesReopensWithTerminalSignInAndWaitsWhenItChanges() async throws {
        let previousMac = UserDefaults.standard.string(forKey: "direct-free-mac-v1")
        let previousKey = UserDefaults.standard.string(forKey: "direct-free-key-v1")
        defer {
            UserDefaults.standard.set(previousMac, forKey: "direct-free-mac-v1")
            UserDefaults.standard.set(previousKey, forKey: "direct-free-key-v1")
        }
        for usesKey in [false, true] {
            let key = usesKey ? TerminalSSHKey.create() : nil
            let keyID = try key.map { try TerminalKeyLibraryStore.add($0, name: "Synthetic Files Reopen") }
            // A reused simulator may already have another key selected for free access.
            if let keyID { DirectProAccess.shared.chooseFreeKey(keyID) }
            defer { if let keyID { try? TerminalKeyLibraryStore.delete(keyID) } }
            let hostKey = NIOSSHPrivateKey(ed25519Key: .init())
            let probe = FilesDirectoryTestProbe()
            let server = try await filesDirectoryTestServer(probe: probe, hostKey: hostKey, publicKey: key?.publicKey)
            defer { Task { await probe.shutdown(); try? await server.close().get() } }
            let root = try DirectFilesLocalStore.root()
            defer { try? FileManager.default.removeItem(at: root) }
            let library = DirectMacLibraryV1(url: root.appendingPathComponent("macs.json"), removeLogin: { _ in })
            let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Files Reopen", addresses: ["127.0.0.2", "127.0.0.1"],
                                        sshPort: try XCTUnwrap(server.localAddress?.port))
            XCTAssertTrue(library.save(id: mac.id, name: mac.name, addresses: mac.addresses, sshPort: mac.sshPort))
            defer { try? TerminalSecretStore.removeTemporaryIdentity(mac.id) }
            try TerminalSecretStore.approveHostKey(String(openSSHPublicKey: hostKey.publicKey), id: mac.id)
            let terminalPassword = DirectMacAccessProfile.Password(username: "synthetic", password: "synthetic-only")
            let macPassword = DirectMacAccessProfile.Password(username: usesKey ? "synthetic" : "other-account", password: "synthetic-only")
            let profile = DirectMacAccessProfile(login: macPassword, sshMethod: usesKey ? .key : .password,
                                                 sshPassword: usesKey ? nil : terminalPassword, keyID: keyID, keyUsername: usesKey ? "synthetic" : "")
            try DirectMacAccessStore.write(profile, id: mac.id)
            let files = DirectFilesWorkspace.session(mac, libraryURL: library.storageURL)
            defer { files.close() }
            files.connect(username: "synthetic", password: key == nil ? "synthetic-only" : "", key: key, remember: key == nil)
            try await wait { !files.busy }
            XCTAssertEqual(files.phase, .ready, files.message ?? files.status)
            let endpoint = DirectConnectionEndpoint(address: "127.0.0.1", port: mac.sshPort)
            XCTAssertEqual(files.activeEndpoint, endpoint)
            XCTAssertNil(files.attemptingAddress)
            func filesHost() -> StandaloneFilesHost {
                StandaloneFilesHost(rootView: DirectFilesView(mac: mac, session: files, retainWhenDismissed: true))
            }
            let mount = try CompanionFilesMount(controller: filesHost())
            defer { mount.close() }

            // Changing the root before UIKit finishes presenting it can leave
            // an appearance transition unfinished when SwiftUI tears it down.
            func waitForAppearance() async throws {
                try await waitForRecovery("Files presentation") {
                    (mount.window.rootViewController as? StandaloneFilesHost)?.appeared == true
                }
            }
            try await waitForAppearance()

            func dismissAndInterrupt() async throws {
                mount.hide()
                await Task.yield()
                NotificationCenter.default.post(name: DirectClientPlatformV1.didEnterBackground, object: nil)
                try await waitForRecovery("Files interruption") { files.phase == .interrupted && !DirectMacConnections.shared.isActive(mac.id) }
                XCTAssertNil(files.activeEndpoint)
                XCTAssertNil(files.attemptingAddress)
            }

            try await dismissAndInterrupt()
            let passwordAttempts = probe.authentications, keyAttempts = probe.keyAuthentications
            mount.window.rootViewController = filesHost()
            try await waitForAppearance()
            try await waitForRecovery("Files reauthentication") { !files.busy && (probe.authentications > passwordAttempts || probe.keyAuthentications > keyAttempts) }
            XCTAssertEqual(files.phase, .ready, files.message ?? files.status)
            XCTAssertEqual(files.activeEndpoint, endpoint)
            XCTAssertEqual(files.account, "synthetic")
            XCTAssertEqual(probe.authentications, passwordAttempts + (usesKey ? 0 : 1))
            XCTAssertEqual(probe.keyAuthentications, keyAttempts + (usesKey ? 1 : 0))

            try await dismissAndInterrupt()
            let beforeChange = probe.authentications + probe.keyAuthentications
            var changed = try DirectMacAccessStore.load(mac.id)
            changed.sshMethod = usesKey ? .password : .inherit
            changed.sshPassword = usesKey ? terminalPassword : nil
            changed.keyID = nil
            changed.keyUsername = ""
            try DirectMacAccessStore.save(changed, id: mac.id, replacing: try DirectMacAccessStore.load(mac.id))
            mount.window.rootViewController = filesHost()
            try await waitForAppearance()
            try await waitForRecovery("changed Files sign-in") { files.message?.contains("previous Files sign-in changed") == true }
            XCTAssertEqual(files.phase, .interrupted)
            XCTAssertFalse(files.busy)
            XCTAssertEqual(probe.authentications + probe.keyAuthentications, beforeChange)
        }
    }
    func testDownloadsStayWithTheirAccountAndSurviveMacRemoval() async throws {
        let probe = FilesDirectoryTestProbe(), bytes = Data([1, 2, 3])
        let server = try await filesDirectoryTestServer(probe: probe, downloadBytes: bytes)
        defer { Task { await probe.shutdown(); try? await server.close() } }
        let root = try DirectFilesLocalStore.root(); defer { try? FileManager.default.removeItem(at: root) }
        let library = DirectMacLibraryV1(url: root.appendingPathComponent("macs.json"), removeLogin: { _ in })
        let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Account Boundary", addresses: ["127.0.0.1"], sshPort: try XCTUnwrap(server.localAddress?.port))
        XCTAssertTrue(library.save(id: mac.id, name: mac.name, addresses: mac.addresses, sshPort: mac.sshPort))
        let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: mac.sshPort,
            authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") }, hostKeyValidator: .acceptAnything()))
        defer { Task { try? await client.close() } }
        let files = DirectFilesWorkspace.session(mac, libraryURL: library.storageURL); defer { files.close() }
        let context = DirectFilesConnectionContext(client: client, macID: mac.id, account: "synthetic", keyID: nil, generation: UUID())
        files.connectBorrowed(context); try await wait { !files.busy }
        XCTAssertEqual(files.phase, .ready)
        files.download(.init(name: "sample.bin", kind: .file, size: UInt64(bytes.count)))
        try await wait { !files.busy }
        XCTAssertTrue(files.hasUnsavedDownloads)
        let download = try XCTUnwrap(files.results.first?.localDownload)
        XCTAssertEqual(try Data(contentsOf: download), bytes)
        // Files can disconnect while its parent is still connected.
        files.disconnect()
        do {
            let parent = FilesParentFixture(context)
            var view = DirectFilesView(mac: mac, session: files, retainWhenDismissed: true).usingConnection { parent.context }
            view.sessionAvailable = { false }
            let mount = try CompanionFilesMount(view)
            defer { mount.close() }
            var text = ""
            try await waitForRecovery("Open Files before the parent ends", diagnostics: { text }) {
                text = (try? mount.recognizedText(in: mount.snapshot())) ?? ""
                return text.contains("Open Files")
            }
            parent.context = nil
            try await waitForRecovery("Back to Session after the parent ends", diagnostics: { text }) {
                text = (try? mount.recognizedText(in: mount.snapshot())) ?? ""
                return text.contains("Back to Session") && text.contains("Ready to save")
            }
            XCTAssertEqual(try Data(contentsOf: download), bytes)
        }

        files.reportConnectionRecovery(.identityChanged, message: "The Mac’s SSH identity changed.")
        files.reportConnectionRecovery(.missingLogin, message: "Add a saved login.")
        XCTAssertEqual(files.connectionRecovery?.reason, .missingLogin)
        files.reportConnectionRecovery(.identityChanged, message: "The Mac’s SSH identity changed.")
        files.connectBorrowed(.init(client: client, macID: mac.id, account: "another-account", keyID: nil, generation: UUID()))
        XCTAssertNil(files.connectionRecovery, "A standalone login failure cannot override a verified parent")
        XCTAssertTrue(files.message?.contains("Save or discard") == true)
        XCTAssertEqual(files.phase, .interrupted); XCTAssertEqual(files.resultsAccount, "synthetic")
        XCTAssertEqual(files.account, "synthetic"); XCTAssertEqual(probe.authentications, 1)
        try library.applyCloud([])
        try await wait { files.macRemoved }
        XCTAssertFalse(files.isClosed); XCTAssertTrue(files.hasUnsavedDownloads)
        XCTAssertEqual(DirectFilesWorkspace.recoverableDownloads(libraryURL: library.storageURL).map(\.mac.id), [mac.id])
        XCTAssertTrue(DirectFilesWorkspace.recoverableDownloads(libraryURL: root.appendingPathComponent("another-library.json")).isEmpty)
        XCTAssertEqual(try Data(contentsOf: download), bytes)
        files.discardResults()
        XCTAssertTrue(files.shouldCloseAfterRemoval)
        XCTAssertTrue(DirectFilesWorkspace.recoverableDownloads(libraryURL: library.storageURL).isEmpty)
    }
    func testTerminalDropKeepsPresentedFilesUntilDismissal() async throws {
        let probe = FilesDirectoryTestProbe(), bytes = Data([7, 8, 9])
        let server = try await filesDirectoryTestServer(probe: probe, downloadBytes: bytes)
        defer { Task { await probe.shutdown(); try? await server.close().get() } }
        let root = try DirectFilesLocalStore.root(); defer { try? FileManager.default.removeItem(at: root) }
        let library = DirectMacLibraryV1(url: root.appendingPathComponent("macs.json"), removeLogin: { _ in })
        let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Terminal Mac", addresses: ["127.0.0.1"],
            sshPort: try XCTUnwrap(server.localAddress?.port))
        XCTAssertTrue(library.save(id: mac.id, name: mac.name, addresses: mac.addresses, sshPort: mac.sshPort))
        let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: mac.sshPort,
            authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") }, hostKeyValidator: .acceptAnything()))
        defer { Task { try? await client.close() } }
        let files = DirectFilesWorkspace.session(mac, libraryURL: library.storageURL)
        let terminal = DirectTerminalSession(mac: mac, libraryURL: library.storageURL)
        defer { files.close(); terminal.stop() }
        let context = DirectFilesConnectionContext(client: client, macID: mac.id, account: "synthetic", keyID: nil, generation: UUID())
        files.connectBorrowed(context)
        try await wait { files.phase == .ready }
        files.download(.init(name: "sample.bin", kind: .file, size: UInt64(bytes.count)))
        try await wait { files.hasUnsavedDownloads }
        let download = try XCTUnwrap(files.results.first?.localDownload)
        terminal.connected = true

        let panel = DirectConnectionPanelHost()
        let mount = try CompanionFilesMount(TerminalDownloadRecoveryHarness(mac: mac, library: library,
            terminal: terminal, files: files, panel: panel, exited: { XCTFail("A dropped shell should offer recovery") }).directAppearance())
        func terminalController(in controller: UIViewController) -> TerminalController? {
            (controller as? TerminalController) ?? controller.children.lazy.compactMap { terminalController(in: $0) }.first
        }
        do {
            let presenter = try XCTUnwrap(mount.window.rootViewController)
            try await waitForRecovery("Terminal controls") { terminalController(in: presenter) != nil }
            try XCTUnwrap(terminalController(in: presenter)?.controls.actionHandler)(["kind": "files"])
            try await waitForRecovery("Files sheet") { presenter.presentedViewController?.viewIfLoaded?.window != nil }
            let filesSheet = try XCTUnwrap(presenter.presentedViewController)
            try await waitForRecovery("Files presentation to settle") { !filesSheet.isBeingPresented }

            terminal.stop()
            files.disconnectBorrowed(context.generation)
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertTrue(presenter.presentedViewController === filesSheet)
            XCTAssertFalse(panel.isVisible)
            let recovery = try mount.recognizedText(in: mount.snapshot())
            XCTAssertTrue(recovery.contains("Back to Session"), recovery)
            XCTAssertTrue(recovery.contains("sample.bin Save"), recovery)
            XCTAssertEqual(try Data(contentsOf: download), bytes)

            if presenter.presentedViewController === filesSheet {
                filesSheet.dismiss(animated: true)
                try await waitForRecovery("Terminal login after Files closes") { panel.isVisible && presenter.presentedViewController !== filesSheet }
            }
        } catch {
            await mount.close(afterDismissing: panel)
            throw error
        }
        await mount.close(afterDismissing: panel)
    }

    func testStandaloneRecoverySurvivesBackgroundAndDiscard() async throws {
        let probe = FilesDirectoryTestProbe()
        let server = try await filesDirectoryTestServer(probe: probe, downloadBytes: Data([1]))
        defer { Task { await probe.shutdown(); try? await server.close().get() } }
        let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Files Mac", addresses: ["127.0.0.1"],
            sshPort: try XCTUnwrap(server.localAddress?.port))
        let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: mac.sshPort,
            authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") }, hostKeyValidator: .acceptAnything()))
        defer { Task { try? await client.close() } }
        let files = DirectFilesSession(mac: mac); defer { files.close() }
        let context = DirectFilesConnectionContext(client: client, macID: mac.id, account: "synthetic", keyID: nil, generation: UUID())
        files.connectBorrowed(context)
        try await wait { files.phase == .ready }
        files.download(.init(name: "sample.bin", kind: .file, size: 1))
        try await wait { files.hasUnsavedDownloads }
        XCTAssertEqual(files.connectionSummary.encrypted, true)
        files.disconnectBorrowed(context.generation)
        try await wait { !DirectMacConnections.shared.isActive(mac.id) }
        files.connect(username: "second", password: "synthetic-only", key: nil, remember: false)
        let summary = files.connectionSummary.text(name: mac.name, addresses: mac.addresses,
            endpoint: files.activeEndpoint, sshPort: mac.sshPort, screenPort: nil)
        XCTAssertTrue(files.message?.hasPrefix("Save or discard files") == true)
        XCTAssertEqual(files.resultsAccount, "synthetic")
        XCTAssertTrue(summary.contains("Username: second"))
        XCTAssertFalse(summary.contains("Username: synthetic"))
        XCTAssertFalse(summary.contains("synthetic-only"))

        for reason in [DirectFilesSession.ConnectionRecovery.Reason.identityChanged, .rejectedLogin] {
            let message = "Synthetic connection recovery explanation"
            files.reportConnectionRecovery(reason, message: message)
            NotificationCenter.default.post(name: DirectClientPlatformV1.didEnterBackground, object: nil)
            XCTAssertEqual(files.connectionRecovery?.reason, reason)
            XCTAssertEqual(files.message, message)
            files.discardResults()
            XCTAssertEqual(files.connectionRecovery?.reason, reason)
            XCTAssertEqual(files.message, message)
        }
        XCTAssertFalse(files.hasUnsavedDownloads)
    }

    func testRemovedMacDownloadsReplaceNativeTerminalLoginUntilSavedOrDiscarded() async throws {
        for save in [false, true] {
            let outcome = save ? "export" : "discard"
            let probe = FilesDirectoryTestProbe(), bytes = Data([7, 8, 9])
            let server = try await filesDirectoryTestServer(probe: probe, downloadBytes: bytes)
            defer { Task { await probe.shutdown(); try? await server.close() } }
            let root = try DirectFilesLocalStore.root(); defer { try? FileManager.default.removeItem(at: root) }
            let library = DirectMacLibraryV1(url: root.appendingPathComponent("macs.json"), removeLogin: { _ in })
            let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Terminal Download Recovery", addresses: ["127.0.0.1"], sshPort: try XCTUnwrap(server.localAddress?.port))
            XCTAssertTrue(library.save(id: mac.id, name: mac.name, addresses: mac.addresses, sshPort: mac.sshPort))
            let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: mac.sshPort,
                authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") }, hostKeyValidator: .acceptAnything()))
            defer { Task { try? await client.close() } }
            let files = DirectFilesWorkspace.session(mac, libraryURL: library.storageURL)
            let terminal = DirectTerminalSession(mac: mac, libraryURL: library.storageURL)
            defer { files.close(); terminal.stop(); try? TerminalSecretStore.remove(mac.id) }
            let context = DirectFilesConnectionContext(client: client, macID: mac.id, account: "synthetic", keyID: nil, generation: UUID())
            files.connectBorrowed(context)
            try await waitForRecovery(outcome + ": borrowed Files ready", diagnostics: { files.message ?? files.phase.rawValue }) { !files.busy }
            XCTAssertEqual(files.phase, .ready)
            files.download(.init(name: "sample.bin", kind: .file, size: UInt64(bytes.count)))
            try await waitForRecovery(outcome + ": completed download", diagnostics: { files.message ?? files.phase.rawValue }) { !files.busy }
            let result = try XCTUnwrap(files.results.first), download = try XCTUnwrap(result.localDownload)
            // Completed downloads can outlive their original shell. Reopening
            // Terminal must not let its native login portal cover removal recovery.
            files.disconnectBorrowed(context.generation)
            let panel = DirectConnectionPanelHost()
            var exits = 0
            let mount = try CompanionFilesMount(TerminalDownloadRecoveryHarness(mac: mac, library: library,
                terminal: terminal, files: files, panel: panel, exited: { exits += 1 }).directAppearance())
            do {
                try await waitForRecovery(outcome + ": native login panel presented") {
                    panel.isVisible && mount.window.rootViewController?.presentedViewController != nil
                }
                try library.applyCloud([])
                try await waitForRecovery(outcome + ": owners observe cloud removal") { terminal.macRemoved && files.macRemoved }
                try await waitForRecovery(outcome + ": native login panel dismissed", diagnostics: {
                    "visible=\(panel.isVisible), presented=\(String(describing: mount.window.rootViewController?.presentedViewController))"
                }) { !panel.isVisible && mount.window.rootViewController?.presentedViewController == nil }
                var recoveryImage: UIImage?, recoveryText = ""
                try await waitForRecovery(outcome + ": recovery message visibly rendered", diagnostics: { recoveryText }) {
                    let image = mount.snapshot()
                    do { recoveryText = try mount.recognizedText(in: image).lowercased() }
                    catch { recoveryText = "OCR failed: \(error)" }
                    let visible = recoveryText.contains("save or discard your downloads") && recoveryText.contains("close files")
                    if visible { recoveryImage = image }
                    return visible
                }
                XCTAssertFalse(terminal.connected); XCTAssertFalse(terminal.connecting)
                XCTAssertEqual(exits, 0, "Removal keeps the recovery owner until its downloads are handled")
                XCTAssertTrue(files.hasUnsavedDownloads); XCTAssertFalse(files.isClosed)
                XCTAssertEqual(try Data(contentsOf: download), bytes)
                XCTAssertFalse(mount.fields.contains { $0.accessibilityIdentifier == "terminal-login-username" || $0.accessibilityIdentifier == "terminal-login-password" })
                let attachment = XCTAttachment(image: try XCTUnwrap(recoveryImage))
                attachment.name = "terminal-native-panel-download-recovery-" + outcome
                attachment.lifetime = .keepAlways; add(attachment)
                if save {
                    let exported = root.appendingPathComponent("exported.bin")
                    try FileManager.default.copyItem(at: download, to: exported)
                    files.markSaved(result.id)
                    XCTAssertEqual(try Data(contentsOf: exported), bytes)
                } else { files.discardResults() }
                try await waitForRecovery(outcome + ": parent exits after download handled") { exits > 0 }
                XCTAssertTrue(files.shouldCloseAfterRemoval)
                try await waitForRecovery(outcome + ": unmounted owner clears staged download") { !FileManager.default.fileExists(atPath: download.path) }
                await mount.close(afterDismissing: panel)
            } catch {
                let attachment = XCTAttachment(image: mount.snapshot())
                attachment.name = "terminal-native-panel-download-recovery-failure-" + outcome
                attachment.lifetime = .keepAlways; add(attachment)
                await mount.close(afterDismissing: panel)
                throw error
            }
        }
    }
    func testUnsavedQuickConnectDownloadsRemainReachableAfterParentExit() async throws {
        for export in [false, true] {
            let probe = FilesDirectoryTestProbe(), bytes = Data([4, 5, 6])
            let server = try await filesDirectoryTestServer(probe: probe, downloadBytes: bytes)
            defer { Task { await probe.shutdown(); try? await server.close() } }
            let root = try DirectFilesLocalStore.root(); defer { try? FileManager.default.removeItem(at: root) }
            let libraryURL = root.appendingPathComponent("macs.json")
            let library = DirectMacLibraryV1(url: libraryURL, removeLogin: { _ in })
            let mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Unsaved Quick Connect", addresses: ["127.0.0.1"], sshPort: try XCTUnwrap(server.localAddress?.port))
            let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: mac.sshPort,
                authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") }, hostKeyValidator: .acceptAnything()))
            defer { Task { try? await client.close() } }
            let files = DirectFilesWorkspace.session(mac, libraryURL: libraryURL); defer { files.close() }
            files.connectBorrowed(.init(client: client, macID: mac.id, account: "synthetic", keyID: nil, generation: UUID()))
            try await wait { !files.busy }; XCTAssertEqual(files.phase, .ready)
            files.download(.init(name: "sample.bin", kind: .file, size: UInt64(bytes.count)))
            try await wait { !files.busy }
            let result = try XCTUnwrap(files.results.first), download = try XCTUnwrap(result.localDownload)
            XCTAssertTrue(library.macs.isEmpty)
            XCTAssertTrue(DirectFilesWorkspace.recoverableDownloads(libraryURL: libraryURL).isEmpty)
            DirectFilesWorkspace.endTemporarySession(mac.id, libraryURL: libraryURL)
            try await wait { !DirectMacConnections.shared.isActive(mac.id) }
            XCTAssertFalse(files.isClosed); XCTAssertTrue(files.macRemoved)
            XCTAssertEqual(DirectFilesWorkspace.recoverableDownloads(libraryURL: libraryURL).map(\.mac.id), [mac.id])
            XCTAssertTrue(DirectFilesWorkspace.session(mac, libraryURL: libraryURL) === files)
            XCTAssertEqual(try Data(contentsOf: download), bytes)
            // A new quick connection has a different UUID and cannot claim the download.
            let next = DirectMacRecordV1(id: UUID(), name: mac.name, addresses: mac.addresses, sshPort: mac.sshPort)
            let nextFiles = DirectFilesWorkspace.session(next, libraryURL: libraryURL); defer { nextFiles.close() }
            XCTAssertTrue(nextFiles.results.isEmpty)
            if export {
                let saved = root.appendingPathComponent("exported.bin")
                try FileManager.default.copyItem(at: download, to: saved)
                files.markSaved(result.id)
                XCTAssertEqual(try Data(contentsOf: saved), bytes)
            } else { files.discardResults() }
            XCTAssertTrue(files.shouldCloseAfterRemoval)
            XCTAssertTrue(DirectFilesWorkspace.recoverableDownloads(libraryURL: libraryURL).isEmpty)
            files.close(); XCTAssertFalse(FileManager.default.fileExists(atPath: download.path))
            DirectFilesWorkspace.endTemporarySession(next.id, libraryURL: libraryURL)
            XCTAssertTrue(nextFiles.isClosed, "An ended temporary session with no downloads needs no recovery owner")
        }
    }
    private func waitForRecovery(_ label: String, file: StaticString = #filePath, line: UInt = #line,
                                 diagnostics: () -> String = { "" }, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(8)
        while !condition() {
            guard Date() < end else {
                XCTFail("Timed out waiting for " + label + ". " + diagnostics(), file: file, line: line)
                throw DirectFilesFailure.timedOut
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
    private func wait(_ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(8)
        while !condition() { guard Date() < end else { throw DirectFilesFailure.timedOut }; try await Task.sleep(for: .milliseconds(20)) }
    }
}

@MainActor @Observable private final class FilesParentFixture {
    var context: DirectFilesConnectionContext?
    init(_ context: DirectFilesConnectionContext) { self.context = context }
}

/// Match the library's exit ownership: handling the last download removes the
/// whole Terminal subtree, rather than merely recording an exit callback.
@MainActor private struct TerminalDownloadRecoveryHarness: View {
    let mac: DirectMacRecordV1
    let library: DirectMacLibraryV1
    let terminal: DirectTerminalSession
    let files: DirectFilesSession
    let panel: DirectConnectionPanelHost
    let exited: @MainActor () -> Void
    @State private var showingTerminal = true
    init(mac: DirectMacRecordV1, library: DirectMacLibraryV1, terminal: DirectTerminalSession,
         files: DirectFilesSession, panel: DirectConnectionPanelHost, exited: @escaping @MainActor () -> Void) {
        self.mac = mac; self.library = library; self.terminal = terminal
        self.files = files; self.panel = panel; self.exited = exited
    }
    var body: some View {
        ZStack {
            // An opacity-zero recovery surface must not pass as visible content.
            Color(uiColor: .magenta).ignoresSafeArea()
            if showingTerminal {
                DirectTerminalView(mac: mac, macLibrary: library, session: terminal, files: files,
                    autoConnect: false, connectionPanel: panel, exit: {
                        panel.close(); showingTerminal = false; exited()
                    })
            }
        }.background(DirectConnectionPanelAnchor(host: panel).frame(width: 0, height: 0))
    }
}

@MainActor private final class StandaloneFilesHost: UIHostingController<DirectFilesView> {
    private(set) var appeared = false
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appeared = true
    }
}

@MainActor private final class CompanionFilesMount {
    let window: UIWindow
    private let previous: UIWindow?
    convenience init(_ view: some View) throws {
        try self.init(controller: UIHostingController(rootView: view))
    }
    init(controller: UIViewController) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        previous = scene.windows.first { $0.isKeyWindow }
        window = UIWindow(windowScene: scene); window.frame = .init(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = controller; window.makeKeyAndVisible()
    }
    var fields: [UITextField] {
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        return descendants(window).compactMap { $0 as? UITextField }
    }
    func snapshot() -> UIImage {
        layout()
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }
    func recognizedText(in image: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
    func close(afterDismissing panel: DirectConnectionPanelHost) async {
        // Do not deinitialize SwiftUI's sheet host during UIKit's animated
        // dismissal; otherwise a timeout's real failure can be masked by deinit.
        panel.close()
        for _ in 0..<100 {
            if window.rootViewController?.presentedViewController == nil { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        await Task.yield()
        close()
    }
    func show(_ view: some View) { window.rootViewController = UIHostingController(rootView: view) }
    func hide() { window.endEditing(true); window.rootViewController = nil }
    func close() { hide(); window.isHidden = true; previous?.makeKeyAndVisible() }
    func layout() { window.layoutIfNeeded() }
}
#endif
