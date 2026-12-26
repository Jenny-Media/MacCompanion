#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT
import CryptoKit
import Observation
import SwiftUI
import UIKit

/// Standard can leave its virtual desktop alive after the viewer exits.
/// Preserve the remaining quiet interval across relaunch, never a route
/// or login. A missing cache doesn't change the required layout checks.
struct PendingVirtualReleases {
    private let file: URL
    private let interval: TimeInterval
    // This key can only add a wait. Each record must still verify its own
    // SSH pin and the Screen Sharing service before it can open a desktop.
    struct Service {
        fileprivate let timingID: String

        init?(key: String?, port: Int) {
            guard let key, let identity = TerminalSecretStore.HostIdentity(key: key),
                  (1...65535).contains(port) else { return nil }
            let scope = "virtual-release-v1\0\(identity.keyType)\0\(identity.fingerprint)\0\(port)"
            timingID = "service:" + Data(SHA256.hash(data: Data(scope.utf8))).base64EncodedString()
        }
    }
    private var deadlines: [String: ContinuousClock.Instant] = [:]

    init(file: URL, interval: TimeInterval, date: Date = .now, now: ContinuousClock.Instant = .now) {
        self.file = file
        self.interval = interval
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        let saved: [String: Date]
        if let entries = try? decoder.decode([String: Date].self, from: data) {
            saved = entries
        } else if let legacy = try? decoder.decode([UUID: Date].self, from: data) {
            saved = Dictionary(uniqueKeysWithValues: legacy.map { ($0.key.uuidString, $0.value) })
        } else { return }
        for (id, expiry) in saved {
            let remaining = expiry.timeIntervalSince(date)
            if remaining > 0, remaining <= interval { deadlines[id] = now + .seconds(remaining) }
        }
        if deadlines.count != saved.count { persist(date: date, now: now) }
    }

    func deadline(for id: UUID, service: @autoclosure () -> Service? = nil,
                  now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant? {
        guard deadlines.values.contains(where: { $0 > now }) else { return nil }
        let record = deadlines[id.uuidString] ?? now
        let shared = service().flatMap { deadlines[$0.timingID] } ?? now
        let until = max(record, shared)
        return until > now ? until : nil
    }

    mutating func record(_ id: UUID, service: Service? = nil, date: Date = .now,
                         now: ContinuousClock.Instant = .now) {
        deadlines = deadlines.filter { $0.value > now }
        let until = now + .seconds(interval)
        deadlines[id.uuidString] = until
        if let service { deadlines[service.timingID] = until }
        persist(date: date, now: now)
    }

    private func persist(date: Date, now: ContinuousClock.Instant) {
        let saved = deadlines.mapValues { until in
            date.addingTimeInterval(now.duration(to: until) / .seconds(1))
        }
        if let data = try? JSONEncoder().encode(saved) {
            try? data.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }
}

// UIKit owns keyboard occlusion and restores the desktop viewport. Keep its
// controller at the container size instead of also shrinking it in SwiftUI.
extension View {
    func directDesktopSafeArea() -> some View {
        ignoresSafeArea(.container, edges: .top).ignoresSafeArea(.keyboard)
    }
}

/// Let the native backdrop cover the status area as well as the canvas. The
/// native controller keeps its login card and controls inside the safe area.
/// SwiftUI's presenting controller also gets the matching status text style.
struct DirectDesktopSessionView: View {
    let mac: DirectMacRecordV1
    var inputOnly = false
    var autoConnect = true
    var displayMode: DirectDesktopLaunchMode?
    var quickDesktopPreset: Int?
    var connectionMacNames: [String] = []
    let showMacs: @MainActor () -> Void
    var connectionPanel: DirectConnectionPanelHost?
    var loginRetentionAllowed = true
    var connectionEstablished: @MainActor () -> Bool = { true }
    @State private var immersive = false
    @State private var appearance = DirectAppearanceV1.shared
    @State private var files: DirectFilesSession
    init(mac: DirectMacRecordV1, inputOnly: Bool = false, autoConnect: Bool = true, displayMode: DirectDesktopLaunchMode? = nil, quickDesktopPreset: Int? = nil, connectionMacNames: [String] = [], files: DirectFilesSession? = nil, libraryURL: URL = DirectMacLibraryV1.defaultURL, connectionPanel: DirectConnectionPanelHost? = nil, loginRetentionAllowed: Bool = true, connectionEstablished: @escaping @MainActor () -> Bool = { true }, showMacs: @escaping @MainActor () -> Void) {
        self.connectionPanel = connectionPanel; self.loginRetentionAllowed = loginRetentionAllowed; self.connectionEstablished = connectionEstablished
        self.mac = mac; self.inputOnly = inputOnly; self.autoConnect = autoConnect; self.displayMode = displayMode
        self.quickDesktopPreset = quickDesktopPreset
        self.connectionMacNames = connectionMacNames; self.showMacs = showMacs
        _files = State(initialValue: files ?? DirectFilesWorkspace.session(mac, libraryURL: libraryURL))
    }
    var body: some View {
        ZStack {
            (immersive ? Color.black : connectionPanel == nil ? Color(uiColor: .systemBackground) : Color.clear).ignoresSafeArea()
            if !files.macRemoved {
                VNCRemoteDesktopView(mac: mac, inputOnly: inputOnly, autoConnect: autoConnect, displayMode: displayMode,
                                     quickDesktopPreset: quickDesktopPreset,
                                     connectionMacNames: connectionMacNames, files: files,
                                     showMacs: showMacs, connectionPanel: connectionPanel, loginRetentionAllowed: loginRetentionAllowed, connectionEstablished: connectionEstablished, chromeChanged: { immersive = $0 })
                    .directDesktopSafeArea()
            }
            if files.macRemoved, files.hasUnsavedDownloads {
                DirectFilesView(mac: mac, session: files, closeOwnerWindow: showMacs)
            }
        }
        .preferredColorScheme(immersive ? .dark : appearance.app.colorScheme)
        .onChange(of: files.shouldCloseAfterRemoval) { _, close in if close { showMacs() } }
    }
}

struct VNCRemoteDesktopView: UIViewControllerRepresentable {
    let mac: DirectMacRecordV1
    var inputOnly = false
    var autoConnect = true
    var displayMode: DirectDesktopLaunchMode?
    var quickDesktopPreset: Int?
    var connectionMacNames: [String] = []
    let files: DirectFilesSession
    let showMacs: @MainActor () -> Void
    var connectionPanel: DirectConnectionPanelHost?
    var loginRetentionAllowed = true
    var connectionEstablished: @MainActor () -> Bool = { true }
    var chromeChanged: @MainActor (Bool) -> Void = { _ in }
    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(mac: mac, files: files, showMacs: showMacs)
        coordinator.connectionEstablished = connectionEstablished; coordinator.saveMacRequested = loginRetentionAllowed
        return coordinator
    }
    func makeUIViewController(context: Context) -> CompanionVNCTextNavigation {
        let viewer = CompanionVNCViewer()
        viewer.preventsAutomaticConnection = !autoConnect
        viewer.connectionPanelHost = connectionPanel; viewer.preventsLoginRetention = !loginRetentionAllowed
        viewer.macName = mac.name
        viewer.connectionMacNames = connectionMacNames.isEmpty ? [mac.name] : connectionMacNames
        viewer.connectionAddresses = mac.addresses
        viewer.servicePort = mac.port
        viewer.sshPort = mac.sshPort
        viewer.inputOnly = inputOnly
        viewer.chromeHandler = { value in
            // Native state can change while SwiftUI mounts this controller.
            Task { @MainActor in chromeChanged(value) }
        }
        viewer.preferenceID = mac.id.uuidString.lowercased()
        viewer.pointerSpeed = VNCSessionPreferences.speed(mac.id)
        viewer.trackpadPrecisionAndReach = VNCSessionPreferences.precisionAndReach(mac.id)
        viewer.trackpadVolumeHandler = { [weak coordinator = context.coordinator] rawValue, reply in
            MainActor.assumeIsolated {
                guard let coordinator, let operation = DirectTrackpadVolume(rawValue: rawValue) else { reply(nil); return }
                coordinator.runTrackpadVolume(operation, reply: reply)
            }
        }
        viewer.retireTrackpadVolumeHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.retireTrackpadVolume() }
        }
        viewer.scrollSpeed = VNCSessionPreferences.scrollSpeed
        viewer.showsTouchPoints = VNCSessionPreferences.showsTouchPoints
        viewer.trackpadHapticsEnabled = VNCSessionPreferences.trackpadHaptics
        viewer.restoredDisplayID = VNCSessionPreferences.display(mac.id)
        let virtualSize = VNCSessionPreferences.virtualDesktopSize(mac.id)
        let requestedSize = quickDesktopPreset == nil ? VNCSessionPreferences.requestedDeviceDesktopSize(mac.id) : nil
        viewer.preferredVirtualDesktopSizePreset = virtualSize
        viewer.requestedVirtualDesktopSizePreset = requestedSize ?? 0
        viewer.restoredDesktopSizePreset = quickDesktopPreset ?? displayMode?.preset(virtualSize: virtualSize) ?? VNCSessionPreferences.desktopSize(mac.id)
        viewer.verifiedVirtualDesktopSizePreset = VNCSessionPreferences.verifiedVirtualDesktopSize(mac.id)
        viewer.verifiedVirtualDesktopPixels = VNCSessionPreferences.verifiedVirtualDesktopPixels(mac.id)
        viewer.desktopSizeVerifiedHandler = { selected, pixels in
            MainActor.assumeIsolated { VNCSessionPreferences.setVerifiedVirtualDesktopSize(selected, pixels: pixels, mac: mac.id) }
        }
        viewer.desktopSizeRejectedHandler = { rejected in
            MainActor.assumeIsolated { VNCSessionPreferences.finishRequestedDesktopSize(rejected, mac: mac.id) }
        }
        viewer.desktopSizeSelectionHandler = { selected in
            MainActor.assumeIsolated {
                VNCSessionPreferences.saveVerifiedDesktopSize(selected, launchMode: displayMode, mac: mac.id)
            }
        }
        viewer.fullscreen = VNCSessionPreferences.fullscreen(mac.id)
        viewer.presentationHandler = { value in MainActor.assumeIsolated { VNCSessionPreferences.setFullscreen(value, mac: mac.id) } }
        viewer.preferredTrackpad = VNCSessionPreferences.trackpad(mac.id)
        viewer.followCursorEnabled = VNCSessionPreferences.followCursor(mac.id)
        viewer.settingsHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.showInputSettings() }
        }
        viewer.accessEditingAllowed = { MainActor.assumeIsolated { !DirectMacConnections.shared.isActive(mac.id) } }
        viewer.accessHandler = { [weak coordinator = context.coordinator] in MainActor.assumeIsolated { coordinator?.showAccess() } }
        viewer.requestExitHandler = { [weak coordinator = context.coordinator] in MainActor.assumeIsolated { coordinator?.confirmExitIfNeeded() ?? false } }
        viewer.filesHandler = { [weak coordinator = context.coordinator] in MainActor.assumeIsolated { coordinator?.showFiles() } }
        viewer.filesTransferActiveHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.files.isBorrowed == true && coordinator?.files.transferActive == true }
        }
        viewer.retireDesktopStreamHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.retireDesktopStream() }
        }
        context.coordinator.files.activityChanged = { [weak coordinator = context.coordinator] value in
            coordinator?.filesActivityChanged(value)
        }
        viewer.appSettingsHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.showAppSettings() }
        }
        viewer.displaySelectionHandler = { selected in
            MainActor.assumeIsolated { VNCSessionPreferences.setDisplay(selected, mac: mac.id) }
        }
        viewer.inputModeHandler = { trackpad in
            MainActor.assumeIsolated { VNCSessionPreferences.setTrackpad(trackpad, mac: mac.id) }
        }
        viewer.diagnosticHandler = { [weak coordinator = context.coordinator] counters in
            MainActor.assumeIsolated { coordinator?.recordDiagnostics(counters) }
        }
        context.coordinator.viewer = viewer
        viewer.sessionPhaseHandler = { [weak coordinator = context.coordinator] phase in
            MainActor.assumeIsolated {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                if phase == "connected" { coordinator?.recordReadyLaunch() }
#endif
                coordinator?.activity.setPhase(phase)
            }
        }
        if let login = DesktopCredentialStoreV1.read(mac.id) {
            viewer.savedUsername = login.username; viewer.savedPassword = login.password
        }
        viewer.connectHandler = { [weak coordinator = context.coordinator] user, password, remember in
            MainActor.assumeIsolated { coordinator?.connect(user: user, password: password, remember: remember) }
        }
        viewer.connectedHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.saveSuccessfulLogin() }
        }
        viewer.disconnectHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.disconnect() }
        }
        viewer.macsHandler = { [weak coordinator = context.coordinator] in
            MainActor.assumeIsolated { coordinator?.endSession() }
        }
        context.coordinator.observeActivity()
        let navigation = CompanionVNCTextNavigation(rootViewController: viewer); navigation.view.backgroundColor = .clear
        return navigation
    }
    func updateUIViewController(_ controller: CompanionVNCTextNavigation, context: Context) {}
    static func dismantleUIViewController(_ controller: CompanionVNCTextNavigation, coordinator: Coordinator) {
        // Removal tears down the remote controller while its SwiftUI parent
        // owns the download-only recovery presentation.
        if !coordinator.files.macRemoved { coordinator.files.disconnectBorrowed(coordinator.authenticatedGeneration) }
        coordinator.disconnect(); coordinator.stopObserving(); coordinator.activity.finish()
        coordinator.viewer?.stop()
    }

    @MainActor @Observable final class Coordinator {
        private static var retiringVirtualDisplays = PendingVirtualReleases(
            file: URL.cachesDirectory.appending(path: "PendingVirtualReleases-v1.json"),
            interval: CompanionVNCViewer.virtualDisplayReleaseDelay)
        @ObservationIgnored private var verifiedHostKey: String?
        @ObservationIgnored private weak var standardDesktop: CompanionVNCSession?
        let files: DirectFilesSession
        let mac: DirectMacRecordV1
        @ObservationIgnored weak var viewer: CompanionVNCViewer?
        private let accessOwnerID = UUID()
        private var accessLease: UUID?
        var authenticatedGeneration = UUID()
        private var work: Task<Void, Never>?
        private var generation = UUID()
        private var diagnosticTicket = UUID()
        private var desktopSSH: DesktopSSHSession?
        private var tunnel: DirectDesktopSSHTunnel?
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
#if !MACCOMPANION_DEVICE_TRIAL && !MACCOMPANION_INTERNAL_HP_BETA && !MACCOMPANION_APP_STORE_HP
        // Only hosted QA can inject a policy or observe launch measurements.
        @ObservationIgnored var videoPolicy: DesktopProtectedLaunch.Policy?
        @ObservationIgnored var observeLaunch: DesktopLaunchMetrics.Observer?
#endif
        // Retirement owns this offer until the synchronous viewer restart
        // claims it. An interrupted switch cannot leave a cached SSH session.
        @MainActor private final class ModeSwitch {
            weak var viewer: CompanionVNCViewer?
            let parent: DesktopSSHSession
            let pin: String
            let origin: HighPerformanceRoute.Eligibility
            var claimed = false
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
            var path: DesktopDeviceTrial.PathObservation?
#endif
            init(_ viewer: CompanionVNCViewer, _ parent: DesktopSSHSession, _ pin: String,
                 _ origin: HighPerformanceRoute.Eligibility) {
                self.viewer = viewer
                self.parent = parent
                self.pin = pin
                self.origin = origin
            }
        }
        @ObservationIgnored private weak var pendingSwitch: ModeSwitch?
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
        @ObservationIgnored private weak var activePath: DesktopDeviceTrial.PathObservation?
#endif
        @ObservationIgnored private var videoLaunch: DesktopProtectedLaunch?
        @ObservationIgnored private var launchMetrics: DesktopLaunchMetrics?
#endif
        private var trackpadVolumeWork: Task<Void, Never>?
        private var retirement: Task<Void, Never>?
        private var trustReply: CheckedContinuation<Bool, Never>?
        private var trustController: UIViewController?
        private var login: DesktopCredentialStoreV1.Login?
        private var remember = false
        private var observers: [NSObjectProtocol] = []
        let activity: VNCSessionActivityController
        private enum BackgroundPause {
            case idle
            case awaitingRelease(UUID, any CompanionDesktopSession)
            case released(UUID)

            var id: UUID? {
                switch self {
                case .idle: nil
                case .awaitingRelease(let id, _), .released(let id): id
                }
            }
        }
        private var backgroundTask = UIBackgroundTaskIdentifier.invalid
        private var backgroundPause = BackgroundPause.idle
        private let showMacs: @MainActor () -> Void
        var connectionEstablished: @MainActor () -> Bool = { true }
        /// False for an intentional temporary Quick Connect session.
        var saveMacRequested = true
        private var macSaveFailureReported = false
        private var removed = false
        private var removalObserver: DirectMacRemovalObservation?
        private var forgetObserver: DirectMacAccessForgetObservation?
        init(mac: DirectMacRecordV1, files: DirectFilesSession? = nil, activityController: VNCSessionActivityController? = nil, showMacs: @escaping @MainActor () -> Void = {}) {
            self.mac = mac; self.files = files ?? DirectFilesWorkspace.session(mac); self.showMacs = showMacs; activity = activityController ?? VNCSessionActivityController(mac: mac)
            forgetObserver = DirectMacAccessForgetObservation(macID: mac.id) { [weak self] in
                guard let self else { return }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                self.viewer?.discardReturnBackdrop()
#endif
                self.login = nil; self.remember = false
                self.viewer?.savedUsername = nil; self.viewer?.savedPassword = nil
                if self.viewer?.isViewLoaded == true { self.viewer?.reloadAccessUsername("", password: "") }
            }
            removalObserver = DirectMacRemovalObservation(macID: mac.id, libraryURL: self.files.libraryURL) { [weak self] in
                guard let self else { return }
                self.removed = true; self.disconnect(); self.viewer?.stop(); self.activity.finish()
                self.viewer?.dismiss(animated: false); self.stopObserving()
            }
        }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        @ObservationIgnored private weak var floating: DesktopProtectedSession?

        private static var canPreviewDesktop: Bool {
            !DirectAppLockV1.shared.enabled && UIApplication.shared.isProtectedDataAvailable
        }

        func configureDesktopReturn(supportsPiP: Bool = DesktopPictureInPicture.supported) {
            viewer?.returnBackdropAllowed = {
                MainActor.assumeIsolated {
                    Self.canPreviewDesktop && UIApplication.shared.applicationState != .background
                }
            }
            viewer?.pictureInPictureMenuItem = {
                MainActor.assumeIsolated { () -> [String: any Sendable] in
                    let detail: String
                    if !supportsPiP { detail = "Unavailable on this device." }
                    else if DirectAppLockV1.shared.enabled { detail = "Unavailable while Require Unlock is on." }
                    else { detail = "Show the desktop over other apps. Applies to all Macs on this device." }
                    return ["kind": "automaticPiP", "title": "Automatic Picture in Picture", "symbol": "pip",
                            "subtitle": detail, "toggle": DesktopPictureInPicture.optedIn,
                            "disabled": !supportsPiP || !Self.canPreviewDesktop]
                }
            }
            viewer?.automaticPiPHandler = { enabled in
                MainActor.assumeIsolated {
                    guard supportsPiP, Self.canPreviewDesktop, UIApplication.shared.applicationState == .active else { return }
                    UserDefaults.standard.set(enabled, forKey: DesktopPictureInPicture.key)
                }
            }
        }

        private func leaveInline() -> Bool {
            guard let owner = viewer?.session as? DesktopProtectedSession,
                  owner.canFloatDesktop, let player = owner.startup.video.pictureInPicture,
                  player.allowBackground else { return false }
            viewer?.discardReturnBackdrop()
            activity.setForeground(false)
            floating = owner
            player.onClose = { [weak self, weak owner] in
                guard let self, let owner, self.floating === owner, self.viewer?.session === owner,
                      UIApplication.shared.applicationState == .background else { return }
                self.pause()
            }
            return true
        }

        private func returnInline() {
            defer { floating = nil }
            guard let owner = viewer?.session as? DesktopProtectedSession, owner.running else { return }
            let video = owner.startup.video
            guard let surface = video.surface else { return }
            let suspended = surface.isRenderingSuspended
            surface.isRenderingSuspended = false
            guard owner === floating || video.waitingForInlineFrame || video.skippedInlinePicture ||
                    (suspended && video.hasUnpresentedPicture(after: surface.lastPresentedUpdate)) else { return }
            owner.startup.video.returnInline { [weak self, weak owner] in
                guard let self, let owner, self.viewer?.session === owner, owner.running,
                      UIApplication.shared.applicationState == .active, DirectAppLockV1.shared.canAccess else { return }
                // A stale floating picture must not re-enable input. Use the normal
                // release and verified recovery if inline rendering doesn't resume.
                self.pause()
                self.finishBackgroundWork()
                self.activity.setForeground(true)
                self.viewer?.foregrounded()
            }
        }

        private func updatePlaybackPreference() {
            if !Self.canPreviewDesktop { viewer?.discardReturnBackdrop() }
            guard let owner = viewer?.session as? DesktopProtectedSession else { return }
            owner.startup.video.pictureInPicturePreferenceChanged()
            guard let player = owner.startup.video.pictureInPicture,
                  !player.permitted || !DesktopPictureInPicture.optedIn else { return }
            if floating === owner { pause() }
            else { owner.startup.video.stopPictureInPicture() }
        }
#endif
        func observeActivity() {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            configureDesktopReturn()
#endif
            observers = [NotificationCenter.default.addObserver(forName: DirectMacConnections.changed, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.viewer?.refreshAccessEditing() }
            }, NotificationCenter.default.addObserver(forName: VNCSessionPreferences.scrollSpeedChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.viewer?.scrollSpeed = VNCSessionPreferences.scrollSpeed }
            }, NotificationCenter.default.addObserver(forName: VNCSessionPreferences.trackpadFeedbackChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.viewer?.showsTouchPoints = VNCSessionPreferences.showsTouchPoints
                    self?.viewer?.trackpadHapticsEnabled = VNCSessionPreferences.trackpadHaptics
                }
            }, NotificationCenter.default.addObserver(forName: VNCSessionPreferences.actionsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshControls() }
            }, NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    (self?.viewer?.session as? DesktopProtectedSession)?.startup.video.suspendInlineRendering()
#endif
                    self?.viewer?.becameInactive()
                }
            }, NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    if self?.leaveInline() == true { return }
#endif
                    self?.pause()
                }
            }, NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { [weak self] _ in
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.viewer?.discardReturnBackdrop()
                    let owner = self.viewer?.session as? DesktopProtectedSession
                    if self.viewer?.reopeningPausedDesktop == true || owner?.startup.video.pictureInPicture != nil {
                        self.pause()
                    }
                }
#endif
            }, NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.finishBackgroundWork()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    self.returnInline()
#endif
                    self.activity.setForeground(true)
                    if DirectAppLockV1.shared.canAccess { self.viewer?.foregrounded() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    (self.viewer?.session as? DesktopProtectedSession)?.startup.video.retryPictureInPictureOnActivation()
#endif
                }
            }, NotificationCenter.default.addObserver(forName: DirectAppLockV1.unlocked, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.viewer?.foregrounded() }
            }, NotificationCenter.default.addObserver(forName: DirectAppLockV1.locked, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    self?.viewer?.discardReturnBackdrop()
#endif
                    self?.pause()
                }
            }, NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.activity.preferenceChanged()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    self?.updatePlaybackPreference()
#endif
                }
            }, NotificationCenter.default.addObserver(forName: RemoteSessionActivityActions.endRequested, object: nil, queue: .main) { [weak self] notification in
                guard let id = notification.object as? String else { return }
                MainActor.assumeIsolated {
                    guard let self, self.activity.ownsActivity(id) else { return }
                    self.endSession()
                }
            }]
        }
        func stopObserving() { observers.forEach(NotificationCenter.default.removeObserver); observers = []; finishBackgroundWork() }
        private func pause() {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            floating = nil
            (viewer?.session as? DesktopProtectedSession)?.startup.video.stopPictureInPicture()
#endif
            activity.setForeground(false)
            guard backgroundPause.id == nil, let viewer else { return }
            let token = UUID()
            backgroundPause = .awaitingRelease(token, viewer.session)
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish session pause") { [weak self] in
                MainActor.assumeIsolated { self?.expireBackgroundPause(token) }
            }
            viewer.background(completion: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, case .awaitingRelease(let current, _) = self.backgroundPause, current == token else { return }
                    self.backgroundPause = .released(token)
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    // Input release is complete. Keep the remainder of the
                    // existing one-second allowance for protected wake and
                    // socket shutdown, even if the activity has no pending work.
                    let drain = (self.viewer?.session as? DesktopProtectedSession)?.backgroundDrain
#endif
                    Task { [weak self] in
                        guard let self else { return }
                        await self.activity.waitForUpdates()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                        _ = await drain?.value
#endif
                        if self.backgroundPause.id == token { self.finishBackgroundWork() }
                    }
                }
            })
            Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.expireBackgroundPause(token)
            }
        }
        private func expireBackgroundPause(_ token: UUID) {
            guard backgroundPause.id == token else { return }
            if case .awaitingRelease(_, let owner) = backgroundPause, viewer?.session === owner {
                if viewer?.retireVirtualSource(forBackgroundPause: owner) != true { owner.stop() }
                activity.setPhase("ended")
            }
            finishBackgroundWork()
        }
        private func finishBackgroundWork() {
            backgroundPause = .idle
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
        }
        func recordDiagnostics(_ counters: [AnyHashable: Any]) {
#if !MACCOMPANION_PROTECTED_TRANSPORT_QA
            let ticket = UUID(); diagnosticTicket = ticket
            let generation = generation, owner = tunnel
            Task { [weak self] in
                let transport = try? await owner?.diagnosticCounters()
                guard let self, self.diagnosticTicket == ticket, self.generation == generation,
                      self.tunnel === owner, !self.removed else { return }
                // Fixed numeric aggregates and geometry only; latest owner wins.
                var snapshot = counters
                if let transport { snapshot["desktopSSH"] = transport }
                let url = URL.cachesDirectory.appending(path: "VNCDisplayDiagnostics-v1.json")
                if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]) {
                    try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }
            }
#endif
        }
        // A forwarded child can install a virtual layout before it receives
        // the pixels that permit saving the login.
        func trackStandardDesktop(_ child: CompanionVNCSession) {
            guard !removed, let viewer, !viewer.inputOnly, viewer.session === child else { return }
            standardDesktop = child
        }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        // Automatic recovery reports readiness without asking to save a login.
        func recordReadyLaunch() {
            guard let launchMetrics, !removed, let session = viewer?.session, session.connected else { return }
            launchMetrics.finish(session is DesktopProtectedSession ? .highPerformance : .standard)
            self.launchMetrics = nil
        }
#endif
        func saveSuccessfulLogin() {
            guard !removed else { return }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            recordReadyLaunch()
#endif
            let canRetain = connectionEstablished()
            guard canRetain else {
                let loginRequested = remember
                self.login = nil; remember = false
                if saveMacRequested && !macSaveFailureReported {
                    macSaveFailureReported = true
                    viewer?.showMacSaveFailure(loginRequested)
                }
                return
            }
            guard remember, let login, let owner = accessLease else { return }
            remember = false
            do { try DirectMacAccessStore.retain(.init(username: login.username, password: login.password), macID: mac.id, ssh: false, owner: owner) }
            catch { viewer?.showLoginRetentionFailure() }
            self.login = nil
        }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        private func restartAfterSSHClosure(_ owner: DesktopProtectedSession) -> Bool {
            guard !removed, work == nil, let viewer, viewer.session === owner,
                  let parent = desktopSSH, parent.lostIdleConnection, parent.id == owner.startup.owner.parent,
                  parent.macID == mac.id, parent.account.utf8.elementsEqual(owner.startup.owner.account.utf8),
                  let pin = verifiedHostKey, let accessLease,
                  DirectMacConnections.shared.owns(accessLease, macID: mac.id),
                  DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable,
                  UIApplication.shared.isProtectedDataAvailable,
                  (try? TerminalSecretStore.matchesTrustedHostKey(pin, id: mac.id)) == true else { return false }
            return viewer.restartPausedDesktop(owner) {
                self.disconnect()
                // verifyHost requires this exact pin on the new connection.
                self.verifiedHostKey = pin
            }
        }

        // A transient overlay can interrupt the opener before or after SSH
        // authentication. Only a still-owned, unlocked return may wait. End
        // and background entry cancel work and close the registered socket.
        private func awaitReturnActivation(_ viewer: CompanionVNCViewer, parent: DesktopSSHSession?,
                                           budget: Duration) async throws {
            let deadline = ContinuousClock.now + budget
            while true {
                try Task.checkCancellation()
                guard self.viewer === viewer, viewer.videoStartupCheck?() == true,
                      parent?.isActive != false, ContinuousClock.now < deadline else { throw CancellationError() }
                if viewer.connectionForegroundAvailable && DirectClientPlatformV1.sessionAvailable { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            if let parent {
                guard parent.macID == mac.id, let pin = verifiedHostKey,
                      try TerminalSecretStore.matchesTrustedHostKey(pin, id: mac.id) else {
                    throw TerminalSecretStore.Failure.rejectedKey
                }
            }
        }

        private func offerModeSwitch() -> ModeSwitch? {
            guard let viewer, viewer.switchingProtectedDisplayMode, viewer.connectionForegroundAvailable,
                  let video = viewer.session as? DesktopProtectedSession,
                  let policy = video.recoveryPolicy, policy.replacement.stagesReplacement,
                  policy.ownsConnection(), let origin = policy.eligibility(), origin.admitsVideo,
                  let parent = desktopSSH, parent.id == video.startup.owner.parent,
                  parent.macID == mac.id, let verifiedHostKey, let accessLease,
                  DirectMacConnections.shared.owns(accessLease, macID: mac.id),
                  !(files.isBorrowed && files.transferActive) else { return nil }
            let offer = ModeSwitch(viewer, parent, verifiedHostKey, origin)
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
            offer.path = activePath
#endif
            return offer
        }

        private func checkModeSwitch(_ handoff: ModeSwitch, request: DesktopProtectedLaunch.Request,
                                     pending: CompanionVNCSession, generation token: UUID,
                                     user: String, password: String) throws {
            let parent = handoff.parent
            var target = handoff.origin
            target.desktop = target.desktop == .virtual ? .mirror : .virtual
            guard !Task.isCancelled, generation == token, !removed, let viewer, viewer === handoff.viewer,
                  viewer.canReplacePending(pending, preset: request.preset),
                  request.selection == target, request.policy.eligibility() == target,
                  desktopSSH === parent, parent.macID == mac.id, parent.account.utf8.elementsEqual(user.utf8),
                  parent.screenSharingPort == mac.port, parent.endpoint.port == mac.sshPort,
                  mac.addresses.contains(parent.endpoint.address), DirectAppLockV1.shared.canAccess,
                  DirectClientPlatformV1.sessionAvailable, let accessLease,
                  DirectMacConnections.shared.owns(accessLease, macID: mac.id) else { throw CancellationError() }
            try DirectMacAccessStore.checkConnection(macID: mac.id, username: user, password: password,
                key: nil, ssh: false, ownerID: accessOwnerID)
            guard try TerminalSecretStore.matchesTrustedHostKey(handoff.pin, id: mac.id) else {
                throw TerminalSecretStore.Failure.rejectedKey
            }
        }
#endif
        func connect(user: String, password: String, remember: Bool) {
            guard !removed, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
            guard work == nil else { return }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            let entered = ContinuousClock.now
            let offer = viewer?.switchingProtectedDisplayMode == true ? pendingSwitch : nil
            pendingSwitch = nil
#endif
            // An automatic return consumes the existing login without a new
            // persistence decision. In particular, remember=false normally deletes.
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            let returning = viewer?.reopeningPausedDesktop == true
#else
            let returning = false
#endif
            let u = Array(user.utf8), p = Array(password.utf8)
            guard (1...63).contains(u.count), (1...63).contains(p.count), !u.contains(0), !p.contains(0) else {
                viewer?.showInvalidLogin(); return
            }
            do {
                try DirectMacAccessStore.checkConnection(macID: mac.id, username: user, password: password, key: nil, ssh: false, ownerID: accessOwnerID)
                if !returning && !remember { try DesktopCredentialStoreV1.remove(mac.id) }
            }
            catch { viewer?.showLoginRetentionFailure(); return }
            let token = UUID(); generation = token
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            launchMetrics?.finish(.interrupted)
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
            let trial = DesktopDeviceTrial(viewer: viewer, macID: mac.id, sshPort: mac.sshPort,
                                           screenPort: mac.port, continuing: offer?.path)
            activePath = trial?.path
            let measurement: DesktopLaunchMetrics? = DesktopLaunchMetrics(start: entered, observer: DesktopDeviceTrial.observe)
#else
            let measurement = observeLaunch.map { DesktopLaunchMetrics(start: entered, observer: $0) }
#endif
            launchMetrics = measurement
#endif
            viewer?.identityVerificationGuide = nil
            authenticatedGeneration = token
            accessLease = DirectMacConnections.shared.begin(macID: mac.id, kind: "desktop", ownerID: accessOwnerID,
                pendingAccessChange: !returning && DirectMacAccessStore.willRetainChange(macID: mac.id, username: user, password: password, key: nil, ssh: false, remember: remember), disconnect: { [weak self] in self?.disconnect() })
            self.remember = !returning && remember
            login = self.remember ? .init(username: user, password: password) : nil
            if !returning { macSaveFailureReported = false }
            let previous = viewer?.session
            previous?.stop()
            let retiring = retirement
            let mirrorGrace = viewer?.mirrorRetirementDelay ?? 0
            if viewer?.restoredDesktopSizePreset == 0 {
                viewer?.restoredDisplayID = VNCSessionPreferences.display(mac.id)
            }
            let standard = CompanionVNCSession()
            viewer?.prepareConnection(with: standard)
            let beforeForward: DirectDesktopSSHTunnel.BeforeForward?
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
            let policy = trial?.policy
#else
            let policy = videoPolicy
#endif
            if returning, let viewer, let policy {
                DesktopProtectedLaunch.guardAutomaticReturn(standard, viewer: viewer, policy: policy) { [weak self] in
                    guard let self, self.generation == token, !self.removed, let lease = self.accessLease,
                          DirectMacConnections.shared.owns(lease, macID: self.mac.id) else { return false }
                    return DirectAppLockV1.shared.canAccess && UIApplication.shared.isProtectedDataAvailable &&
                        UIApplication.shared.applicationState != .background
                }
                beforeForward = { [weak self, weak viewer] parent in
                    guard let self, let viewer else { throw CancellationError() }
                    try await self.awaitReturnActivation(viewer, parent: parent, budget: policy.setup)
                }
            } else { beforeForward = nil }
            let request = DesktopProtectedLaunch.Request(viewer: viewer, policy: policy)
            let handoff = request?.policy.replacement.stagesReplacement == true ? offer : nil
            if let handoff {
                handoff.claimed = true
                desktopSSH = handoff.parent
                verifiedHostKey = handoff.pin
                viewer?.finishMirrorCleanup()
            }
#else
            beforeForward = nil
#endif
            work = Task { [weak self] in
                guard let self, let viewer else {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    await retiring?.value
                    await handoff?.parent.close()
#endif
                    return
                }
                do {
                    // Join native input, the desktop channel and any retiring SSH owner.
                    await retiring?.value
                    for _ in 0..<200 {
                        if previous?.running != true { break }
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    try Task.checkCancellation()
                    guard generation == token, viewer.session === standard else { throw CancellationError() }
                    var cleanupDeadline: ContinuousClock.Instant?
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    let needsCleanup = handoff == nil
#else
                    let needsCleanup = true
#endif
                    if needsCleanup && mirrorGrace > 0 {
                        cleanupDeadline = .now + .seconds(mirrorGrace)
                    } else if needsCleanup, let until = Self.retiringVirtualDisplays.deadline(
                        for: mac.id, service: .init(key: try? TerminalSecretStore.hostKey(mac.id), port: mac.port)) {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                        let needsPhysicalLayout = request != nil
#else
                        let needsPhysicalLayout = false
#endif
                        if viewer.beginPendingDisplayCleanupIfNeeded(needsPhysicalLayout) {
                            cleanupDeadline = until
                        }
                    }
                    if let deadline = cleanupDeadline {
                        // Stay completely disconnected beyond the inspected host's
                        // no-viewer exit timer. Reopening during this interval can
                        // preserve the very virtual display we are trying to retire.
                        var displayed = -1
                        while ContinuousClock.now < deadline {
                            try Task.checkCancellation()
                            guard generation == token, viewer.connectionForegroundAvailable,
                                  DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { throw CancellationError() }
                            let remaining = ContinuousClock.now.duration(to: deadline).components
                            let seconds = max(1, Int(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0))
                            if displayed != seconds { viewer.showMirrorCleanupRemaining(UInt(seconds)); displayed = seconds }
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        try Task.checkCancellation()
                        guard generation == token, viewer.connectionForegroundAvailable,
                              DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { throw CancellationError() }
                        viewer.finishMirrorCleanup()
                    }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    // Local release can finish before macOS accepts another
                    // Screen Sharing viewer. Never stack this on a cleanup wait.
                    if cleanupDeadline == nil, let request, request.resizingVirtual {
                        try await Task.sleep(for: HighPerformanceStartup.VirtualResize.settle)
                        guard viewer.canReplacePending(standard, preset: request.preset),
                              request.policy.eligibility() == request.selection else { throw CancellationError() }
                    }
#endif
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    if returning, let policy {
                        try await awaitReturnActivation(viewer, parent: nil, budget: policy.setup)
                    }
#endif
                    try Task.checkCancellation()
                    guard generation == token, viewer.session === standard, previous?.running != true, viewer.connectionForegroundAvailable, DirectAppLockV1.shared.canAccess,
                          DirectClientPlatformV1.sessionAvailable else { throw CancellationError() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    if returning && viewer.videoStartupCheck?() != true { throw CancellationError() }
                    measurement?.mark(.sshStart)
                    var reused: DirectDesktopSSHTunnel?
                    let reuseStart = ContinuousClock.now
                    if let handoff, let request {
                        try checkModeSwitch(handoff, request: request, pending: standard,
                                            generation: token, user: user, password: password)
                        reused = try await handoff.parent.openModeSwitchStream()
                        if reused == nil {
                            try checkModeSwitch(handoff, request: request, pending: standard,
                                                generation: token, user: user, password: password)
                        }
                    }
#else
                    let reused: DirectDesktopSSHTunnel? = nil
#endif
                    let opened: DirectDesktopSSHTunnel
                    if let reused {
                        opened = reused
                    } else {
                        opened = try await DirectDesktopSSHTunnel.open(addresses: mac.addresses,
                            sshPort: mac.sshPort, screenSharingPort: mac.port, username: user, password: password,
                            coordinatorOwnsParent: true, macID: mac.id,
                            beforeForward: beforeForward,
                            validateHost: { [weak self] key in
                                guard let self else { throw CancellationError() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                                if returning && self.viewer?.videoStartupCheck?() != true { throw CancellationError() }
#endif
                                try await self.verifyHost(key, generation: token)
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
                                trial?.didVerifyHost(for: self.mac.id)
#endif
                            }, attemptingAddress: { [weak self] address in
                                guard let self, self.generation == token else { return }
                                self.viewer?.showAttemptingAddress(address)
                            }, routeReport: { [weak self] address, outcome, ms in
                                guard let self, self.generation == token else { return }
                                self.viewer?.recordRoute(address, outcome: outcome, elapsedMS: ms)
                            }, progress: { [weak self] message in
                                guard let self, self.generation == token else { return }
                                self.viewer?.showConnectionProgress(message)
                            })
                    }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    if returning, let policy {
                        // Inactivity can also begin while the forward is opening.
                        do { try await awaitReturnActivation(viewer, parent: opened.session, budget: policy.setup) }
                        catch { await opened.close(); throw error }
                    }
#endif
                    guard generation == token, !Task.isCancelled, viewer.connectionForegroundAvailable,
                          DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else {
                        if generation == token, !Task.isCancelled, !viewer.connectionForegroundAvailable {
                            // Publish the pause before awaited channel retirement:
                            // activation during close must resume that pause,
                            // not turn the original interruption into cancellation.
                            viewer.background(completion: {})
                        }
                        await opened.close(); throw CancellationError()
                    }
                    guard viewer.session === standard else {
                        await opened.close()
                        throw CancellationError()
                    }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    if returning && viewer.videoStartupCheck?() != true {
                        await opened.close()
                        throw CancellationError()
                    }
                    if let handoff, let request {
                        do {
                            try checkModeSwitch(handoff, request: request, pending: standard,
                                                generation: token, user: user, password: password)
                        } catch {
                            await opened.close()
                            throw error
                        }
                        if reused != nil {
                            viewer.showAttemptingAddress(opened.session.endpoint.address)
                            viewer.showConnectionProgress("Opening encrypted connection…")
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
                            trial?.didVerifyHost(for: mac.id)
#endif
                        }
                    }
#endif
                    desktopSSH = opened.session
                    tunnel = opened
                    viewer.connectionPeerIP = opened.session.peer.ipAddress
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                    measurement?.mark(.sshReady, at: reused == nil ? opened.session.authenticatedAt : reuseStart)
                    measurement?.mark(.forwarded)
#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
                    let admitted = try trial?.admit(opened.session) == true
#if MACCOMPANION_DEVICE_TRIAL
                    if admitted && request == nil { print("DesktopGate layout") }
#endif
#else
                    let admitted = true
#endif
                    let selected = returning ? request?.selectingVerifiedReturn() : request
                    if let selected, admitted {
                        let candidate = DesktopProtectedLaunch(request: selected, viewer: viewer, initial: standard, metrics: measurement,
                            ownsConnection: { [weak self, weak viewer, weak parent = opened.session] in
                                guard let self, let viewer, let parent else { return false }
                                return self.generation == token && !self.removed && self.viewer === viewer &&
                                    self.desktopSSH === parent
                            }, takeStandard: { [weak self] child in
                                self?.tunnel = child
                                self?.videoLaunch = nil
                                if let desktop = self?.viewer?.session as? CompanionVNCSession {
                                    self?.trackStandardDesktop(desktop)
                                }
                            })
                        candidate.restartAfterSSHClosure = { [weak self] in self?.restartAfterSSHClosure($0) == true }
                        videoLaunch = candidate
                        let handled = try await candidate.start(child: opened, mac: mac.id, user: user, password: password)
                        guard generation == token else { return }
                        if handled { work = nil; return }
                        videoLaunch = nil
                    }
                    measurement?.mark(.standardStarted)
#endif
                    trackStandardDesktop(standard)
                    standard.connectSocket(opened.takeSocket(), username: user, password: password)
                    work = nil
                } catch {
                    if generation == token {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                        measurement?.failedOpening(error)
#endif
                        if error is CancellationError, !Task.isCancelled, !viewer.connectionForegroundAvailable {
                            // Control Center and other temporary inactivity are a
                            // lifecycle pause, not explicit cancellation of login.
                            // This retires the opener and resumes with the same
                            // private credentials and cleanup requirement on return.
                            viewer.background(completion: {})
                        } else {
                            disconnect()
                            if let mismatch = error as? TerminalSecretStore.HostKeyMismatch {
                                let macName = mac.name
                                let library = DirectMacLibraryV1(url: files.libraryURL)
                                let temporary = library.readable && !library.macs.contains { $0.id == mac.id }
                                viewer.identityVerificationGuide = {
                                    MainActor.assumeIsolated {
                                        DirectRecoveryBridgeV1.verificationGuide(macName: macName, presentedIdentity: mismatch.presented, temporary: temporary)
                                    }
                                }
                            }
                            viewer.showConnectionFailureStage(error is CancellationError ? 113 : DirectDesktopSSHTunnel.failureStage(error))
                        }
                    }
                }
            }
        }
        func refreshControls() {
            guard let viewer else { return }
            viewer.refreshControlsMenu()
        }
        func showInputSettings() { viewer?.showControlsSettings() }
        func showAccess() {
            guard let viewer, viewer.presentedViewController == nil else { return }
            let root = DirectMacAccessView(mac: mac, saved: { [weak self, weak viewer] in
                guard let self, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
                let login = DesktopCredentialStoreV1.read(self.mac.id)
                viewer?.reloadAccessUsername(login?.username ?? "", password: login?.password ?? "")
            })
            let controller = UIHostingController(rootView: root); controller.modalPresentationStyle = .pageSheet
            if let panel = viewer.connectionPanelHost, panel.isVisible { panel.presentSecondary(controller) }
            else { viewer.present(controller, animated: true) }
        }
        func confirmExitIfNeeded() -> Bool {
            guard files.isBorrowed, files.transferActive, let viewer, viewer.presentedViewController == nil else { return false }
            let alert = UIAlertController(title: "End this session?", message: "The active file transfer will be interrupted. Completed downloads are kept in Files.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Keep Session", style: .cancel))
            alert.addAction(UIAlertAction(title: "End Session", style: .destructive) { [weak self] _ in
                guard let self else { return }
                CompanionVNCPlayInterfaceFeedback("end")
                self.endSession()
            })
            viewer.present(alert, animated: true); return true
        }
        func showFiles() {
            guard let viewer, viewer.presentedViewController == nil, DirectAppLockV1.shared.canAccess else { return }
            let controller = UIHostingController(rootView: DirectFilesView(mac: mac, session: files, retainWhenDismissed: true).usingConnection { [weak self] in
                guard let self, let parent = self.desktopSSH, parent.isActive,
                      parent.macID == self.mac.id, self.viewer?.session.running == true else { return nil }
                let generation = self.authenticatedGeneration
                return .init(client: parent.client, macID: self.mac.id, ownerID: self.accessOwnerID, account: parent.account,
                    keyID: nil, generation: generation, endpoint: parent.endpoint, isCurrent: { [weak self, weak parent] in
                        guard let self, let parent, parent.isActive else { return false }
                        // Files borrows the SSH owner. The desktop channel can end while an admitted transfer finishes.
                        return self.desktopSSH === parent && self.authenticatedGeneration == generation
                    })
            }.directAppearance())
            controller.modalPresentationStyle = .pageSheet
            controller.sheetPresentationController?.detents = [.medium(), .large()]
            controller.sheetPresentationController?.prefersGrabberVisible = true
            viewer.present(controller, animated: true)
        }
        func filesActivityChanged(_ value: String) {
            viewer?.filesStatus = value == "Ready" ? "" : value
            guard !files.transferActive, let owner = tunnel else { return }
            // Let Files finish publishing its settled batch before ending its connection.
            Task { [weak self, weak owner] in
                guard let self, let owner, self.tunnel === owner else { return }
                self.viewer?.finishDeferredDisplayFailureAfterFiles()
            }
        }
        fileprivate func runTrackpadVolume(_ operation: DirectTrackpadVolume, reply: @escaping (String?) -> Void) {
            guard trackpadVolumeWork == nil, let viewer, let tunnel else { reply(nil); return }
            let session = viewer.session
            let nativeRevision = session.ordinaryControlInputRevision
            let inputEpoch = viewer.controlsEpoch
            let connection = viewer.controlsConnectionID
            let current: @MainActor @Sendable () -> Bool = { [weak self, weak viewer, weak tunnel] in
                guard let self, let viewer, let tunnel else { return false }
                return !self.removed && self.tunnel === tunnel && !connection.isEmpty
                    && viewer.session === session && viewer.controlsConnectionID == connection && viewer.controlsEpoch == inputEpoch
                    && session.ordinaryControlInputRevision == nativeRevision
                    && viewer.trackpadVolumeInputAvailable()
                    && DirectAppLockV1.shared.canAccess && UIApplication.shared.applicationState == .active
            }
            guard current() else { reply(nil); return }
            trackpadVolumeWork = Task { [weak self] in
                let response = await operation.run(client: tunnel.client, isCurrent: current) { action in
                    session.performWithOrdinaryControlInput(atRevision: nativeRevision, action: action)
                }
                self?.trackpadVolumeWork = nil
                reply(current() && !Task.isCancelled ? response : nil)
            }
        }
        fileprivate func retireTrackpadVolume() {
            trackpadVolumeWork?.cancel()
        }
        func showAppSettings() {
            guard let viewer, viewer.presentedViewController == nil else { return }
            viewer.view.endEditing(true)
            let controller = UIHostingController(rootView: DirectSessionSettingsV1().directAppearance())
            controller.modalPresentationStyle = .pageSheet
            viewer.present(controller, animated: true)
        }
        private func verifyHost(_ key: String, generation token: UUID) async throws {
            guard generation == token, !Task.isCancelled, DirectAppLockV1.shared.canAccess else { throw CancellationError() }
            let trusted = try TerminalSecretStore.matchesTrustedHostKey(key, id: mac.id)
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            // A recovered parent must present the original key. Revoking trust
            // during the dial must never turn recovery into a first-use prompt.
            if let verifiedHostKey {
                guard trusted else { throw TerminalSecretStore.Failure.rejectedKey }
                guard key == verifiedHostKey else { throw TerminalSecretStore.HostKeyMismatch(key: key) }
            }
#endif
            if !trusted {
                guard let fingerprint = TerminalSecretStore.fingerprint(key), let viewer else { throw TerminalSecretStore.Failure.rejectedKey }
                // UIKit reports an ancestor's presented connection sheet here.
                // The shared panel replaces its contents for trust; only the
                // legacy presentation path needs an unused modal presenter.
                guard viewer.connectionPanelHost?.isVisible == true || viewer.presentedViewController == nil else { throw TerminalSecretStore.Failure.rejectedKey }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                launchMetrics?.mark(.trustPrompt)
#endif
                let accepted = await withCheckedContinuation { reply in
                    trustReply = reply
                    let controller = UIHostingController(rootView: TerminalServerTrustView(macName: mac.name,
                        fingerprint: fingerprint, answer: { [weak self] accepted in
                            guard let self, self.generation == token else { return }
                            self.answerTrust(accepted)
                        }).directAppearance())
                    controller.modalPresentationStyle = .pageSheet
                    trustController = controller
                    if let panel = viewer.connectionPanelHost { panel.showTrust(controller) }
                    else { viewer.present(controller, animated: true) }
                }
                guard generation == token, !Task.isCancelled, DirectAppLockV1.shared.canAccess else { throw CancellationError() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                launchMetrics?.mark(.trustDecision)
#endif
                guard accepted else { throw TerminalSecretStore.Failure.rejectedKey }
                do { try TerminalSecretStore.approveHostKey(key, id: mac.id) }
                catch TerminalSecretStore.Failure.changedKey { throw TerminalSecretStore.HostKeyMismatch(key: key) }
            }
            verifiedHostKey = key
            viewer?.showConnectionProgress("Verifying SSH server…")
        }
        func answerTrust(_ accepted: Bool) {
            let reply = trustReply; trustReply = nil
            let controller = trustController; trustController = nil
            if let controller, let panel = viewer?.connectionPanelHost { panel.finishTrust(controller) }
            else { controller?.dismiss(animated: false) }
            reply?.resume(returning: accepted)
        }
        func retireDesktopStream() {
            tunnel?.retireDesktopStream()
        }
        func disconnect() {
            retireTrackpadVolume()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            launchMetrics?.finish(.interrupted)
            launchMetrics = nil
            let offer = offerModeSwitch()
            pendingSwitch = offer
            (viewer?.session as? DesktopProtectedSession)?.reserveDisplayRelease()
#endif
            let pendingConnection = work
            generation = UUID(); work?.cancel(); work = nil; answerTrust(false)
            viewer?.showAttemptingAddress(nil)
            let native = viewer?.session
            // The viewer can already hold the next requested preset. Only the
            // layout of the outgoing desktop can require a release interval.
            if let standardDesktop, native === standardDesktop,
               (standardDesktop.diagnosticCounters?["layoutVirtual"] as? NSNumber)?.boolValue == true {
                Self.retiringVirtualDisplays.record(mac.id, service: .init(key: verifiedHostKey, port: mac.port))
            }
            verifiedHostKey = nil
            standardDesktop = nil
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
            videoLaunch?.cancel()
            videoLaunch = nil
#endif
            native?.stop(); login = nil; remember = false
            let lease = accessLease; accessLease = nil
            let retired = tunnel; tunnel = nil
            let parent = desktopSSH; desktopSSH = nil
            files.disconnectBorrowed(authenticatedGeneration)
            let earlier = retirement
            retirement = Task { [weak self] in
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                if self?.pendingSwitch === offer { self?.pendingSwitch = nil }
                let keepParent = offer?.claimed == true
#else
                let keepParent = false
#endif
                await earlier?.value
                // A cancelled opener can own a forwarded channel before it has
                // published `tunnel`. Its cleanup must finish before our quiet
                // interval or the next connection, just like an established one.
                await pendingConnection?.value
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
                if let video = native as? DesktopProtectedSession {
                    _ = await video.backgroundDrain?.value
                    await video.stopDrain?.value
                }
#endif
                for _ in 0..<200 {
                    if native?.running != true { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                await retired?.closeStream()
                if !keepParent { await parent?.close() }
                DirectMacConnections.shared.end(lease)
            }
        }
        func endSession() {
            activity.finish(); disconnect(); viewer?.stop(); stopObserving(); showMacs()
        }
    }
}
#endif
