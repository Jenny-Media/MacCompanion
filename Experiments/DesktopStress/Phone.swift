#if DEBUG && DESKTOP_STRESS
  @preconcurrency import Citadel
  import SwiftUI
  import UIKit
  import Foundation
  import CryptoKit
  import Darwin
  import os
  enum Work: String {
    case modes, ssh, standardMirror, standardVirtual, resize, mixed, soak, cold, mirror, cancel,
      address, coldMirror, silentMirror, silentVirtual, missMirror, missLive, lateFirst
  }
  enum SwitchFault {

    static let drop = OSAllocatedUnfairLock(initialState: false)
    static func trigger() -> Bool {
      drop.withLock { flag in
        let hit = flag
        flag = false
        return hit
      }
    }
  }

  @main struct PhoneSwitchQA: App {
    @State private var status = "Waiting for USB test configuration"
    @State private var launched = false
    var body: some Scene {
      WindowGroup {
        VStack(spacing: 16) {
          Image(systemName: "display.2").font(.largeTitle)
          Text("MC Switch QA").font(.title)
          Text(status).multilineTextAlignment(.center)
        }.padding().task {
          guard !launched else { return }
          launched = true
          UIApplication.shared.isIdleTimerDisabled = true
          // A short gap for verified guest restoration or a timed relaunch
          // should not put the dedicated QA device to sleep.
          defer {
            Task { @MainActor in
              try? await Task.sleep(for: .seconds(75))
              UIApplication.shared.isIdleTimerDisabled = false
            }
          }
          let run = PhoneSuite()
          do {
            try await run.start { status = $0 }
            status = "Test finished"
            run.log("done")
          } catch {
            status = "Test stopped at " + run.step
            run.log("failure", run.step)
          }
        }
      }
    }
  }
  @MainActor final class PhoneSuite {
    var step = "prepare"
    var ready = 0, starts = 0
    let base = FileManager.default.temporaryDirectory
    var handle: FileHandle?
    func log(_ values: Any...) {
      let line =
        "QA " + String(Int(Date().timeIntervalSince1970 * 1000)) + " "
        + values.map { String(describing: $0) }.joined(separator: " ")
      print(line)
      try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }
    func address() throws -> String {
      var start: UnsafeMutablePointer<ifaddrs>?
      guard getifaddrs(&start) == 0, let start else { throw POSIXError(.ENETDOWN) }
      defer { freeifaddrs(start) }
      var p: UnsafeMutablePointer<ifaddrs>? = start
      while let q = p {
        let row = q.pointee
        if String(cString: row.ifa_name) == "en0", let a = row.ifa_addr,
          a.pointee.sa_family == AF_INET
        {
          var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
          if getnameinfo(
            a, socklen_t(a.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0
          {
            return String(cString: buf)
          }
        }
        p = row.ifa_next
      }
      throw POSIXError(.ENETDOWN)
    }
    func checkHealth() throws {
      guard ProcessInfo.processInfo.thermalState.rawValue < 2 else {
        step = "thermal"
        throw POSIXError(.ECANCELED)
      }
      guard UIApplication.shared.applicationState == .active else {
        step = "inactive"
        throw POSIXError(.ECANCELED)
      }
    }
    func foreground() async throws -> UIWindowScene {
      step = "foreground"
      for attempt in 0..<150 {
        if UIApplication.shared.applicationState == .active,
          UIApplication.shared.isProtectedDataAvailable,
          let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive && $0.keyWindow != nil })
        {
          try await Task.sleep(for: .milliseconds(200))
          if scene.activationState == .foregroundActive && scene.keyWindow != nil
            && UIApplication.shared.isProtectedDataAvailable
          {
            return scene
          }
        }
        if attempt % 25 == 1 {
          log(
            "awaitingForeground", attempt, UIApplication.shared.applicationState.rawValue,
            UIApplication.shared.isProtectedDataAvailable ? 1 : 0)
        }
        try await Task.sleep(for: .milliseconds(200))
      }
      throw POSIXError(.EAGAIN)
    }
    func sample() {
      var info = task_vm_info_data_t()
      var count = mach_msg_type_number_t(
        MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
      let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
      }
      var usage = rusage()
      _ = getrusage(RUSAGE_SELF, &usage)
      let cpuMS =
        (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000
        + Int(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
      log(
        "resources", ProcessInfo.processInfo.thermalState.rawValue,
        status == KERN_SUCCESS ? info.phys_footprint / 1_048_576 : 0, cpuMS)
    }
    func verify(
      _ viewer: HostedVideoViewer, session: DesktopProtectedSession?, width: Int, height: Int,
      leg: Int
    ) async throws {
      step = "freshness"
      try checkHealth()
      var seen = -1
      // The guest clock changes even with a stationary pointer. Never use a
      // pointer move to wake up an already frozen desktop after an idle hold.
      func marker() -> Int {
        Int(
          ReadMarker(
            session?.startup.video.surface,
            session == nil ? (viewer.value(forKey: "lastFramebuffer") as? UIImage) : nil,
            Double(width)))
      }
      func waitingForVideo() throws -> Bool {
        guard viewer.session.connected else { throw POSIXError(.ECONNRESET) }
        if let session, session.startup.qaVideoRecovery {
          guard viewer.session === session, !session.ordinaryControlInputAvailable else { throw POSIXError(.EPROTO) }
          return true
        }
        guard viewer.session.ordinaryControlInputAvailable else { throw POSIXError(.ECONNRESET) }
        return false
      }
      var before = marker()
      var fresh = false
      let began = CACurrentMediaTime()
      while CACurrentMediaTime() - began < 12 {
        try await Task.sleep(for: .milliseconds(70))
        try checkHealth()
        if try waitingForVideo() { continue }
        let current = marker()
        if current >= 0 {
          if before >= 0 && current >> 2 != before >> 2 {
            fresh = true
            break
          }
          before = current
        }
      }
      let frames = session?.startup.video.surface?.presentedCount ?? 0
      guard fresh else {
        log("stationary", leg, before, frames, width, height)
        throw POSIXError(.ETIMEDOUT)
      }
      log("fresh", leg, Int((CACurrentMediaTime() - began) * 1000), frames)
      step = "response"
      // Move through both axes to require a real change of remote state.
      for quadrant in [0, 3] {
        let x = (quadrant == 0 ? width / 5 : width * 4 / 5) + leg % 19
        let y = quadrant == 0 ? height / 5 : height * 4 / 5
        let begin = CACurrentMediaTime()
        while try waitingForVideo() {
          guard CACurrentMediaTime()-begin < 11 else { throw POSIXError(.ETIMEDOUT) }
          try checkHealth()
          try await Task.sleep(for: .milliseconds(60))
        }
        viewer.session.pointerX(x * 2, y: y * 2, mask: 0)
        if let session { await session.joinInput() }
        log("point", leg, width, height, x, y)
        var matched = false
        for attempt in 0..<185 {
          try await Task.sleep(for: .milliseconds(60))
          if CACurrentMediaTime()-begin > 11.2 { break }
          if attempt % 45 == 44 {
            try checkHealth()
            log("delayed", leg, quadrant, seen, session?.startup.video.surface?.presentedCount ?? 0)
          }
          if try waitingForVideo() { continue }
          let bits = marker()
          seen = bits
          if bits >= 0 && bits & 3 == quadrant {
            log("response", leg, quadrant, Int((CACurrentMediaTime() - begin) * 1000), bits >> 2)
            matched = true
            break
          }
        }
        guard matched else {
          log("stale", leg, quadrant, seen)
          throw POSIXError(.ETIMEDOUT)
        }
        try await Task.sleep(for: .milliseconds(150))
      }
      sample()
    }
    func transfer(_ parent: DesktopSSHSession, path: String) async throws {
      let sftp = try await parent.client.openSFTP()
      let file = try await sftp.openFile(filePath: path, flags: [.read])
      do {
        var offset: UInt64 = 0
        for _ in 0..<128 {
          let part = try await file.read(from: offset, length: 8192)
          guard part.readableBytes == 8192, part.readableBytesView.allSatisfy({ $0 == 0 }) else {
            throw POSIXError(.EBADMSG)
          }
          offset += 8192
          try await Task.sleep(for: .milliseconds(15))
        }
        let reply = try await parent.client.executeCommand("printf stress-ok", maxResponseSize: 32)
        guard String(buffer: reply) == "stress-ok" else { throw POSIXError(.EBADMSG) }
        log("transfer", offset)
      } catch {
        try? await file.close()
        try? await sftp.close()
        throw error
      }
      try await file.close()
      try await sftp.close()
    }
    @MainActor private final class ReturnTrial {
      var left: TimeInterval?
      var returned: TimeInterval?
      var atReturn = 0
      var blocked = true
      var interruptions = 0
      var sessionReady = false
    }
    // Drive the same viewer callbacks as a transient system overlay. Keep
    // decoding real guest pictures while intentionally withholding presentation.
    private func checkInactiveReturn(_ viewer: HostedVideoViewer,
      _ c: VNCRemoteDesktopView.Coordinator, _ s: DesktopProtectedSession) async throws {
      step = "inactive"
      viewer.becameInactive()
      guard !s.canFloatDesktop, !viewer.controlsInputAvailable() else { throw POSIXError(.EPERM) }
      let video = s.startup.video
      let deadline = CACurrentMediaTime() + 4
      while !video.skippedInlinePicture && CACurrentMediaTime() < deadline {
        try await Task.sleep(for: .milliseconds(25))
      }
      guard video.skippedInlinePicture else { throw POSIXError(.ETIMEDOUT) }
      let completed = s.startup.completedPictures
      c.activateAfterSimulatedInactivity()
      guard video.waitingForInlineFrame, !viewer.controlsInputAvailable(),
            !s.ordinaryControlInputAvailable else { throw POSIXError(.EPERM) }
      let limit = CACurrentMediaTime() + 4
      while video.waitingForInlineFrame && CACurrentMediaTime() < limit {
        try await Task.sleep(for: .milliseconds(25))
      }
      guard viewer.session === s, viewer.controlsInputAvailable(), s.ordinaryControlInputAvailable,
            s.startup.completedPictures > completed else { throw POSIXError(.EIO) }
      log("inactiveReturn", completed, s.startup.completedPictures)
    }

    private func appSwitch(
      _ viewer: HostedVideoViewer, _ c: VNCRemoteDesktopView.Coordinator,
      _ s: DesktopProtectedSession, seconds: Int, mode: Int
    ) async throws {
      guard let parent = c.stressSSH, (1...5).contains(mode), [30, 60, 180, 300].contains(seconds),
        parent.isActive, !DirectAppLockV1.shared.enabled
      else { throw POSIXError(.EINVAL) }
      let state = ReturnTrial()

      let center = NotificationCenter.default
      let enabled = (2...4).contains(mode)
      if !enabled { try await checkInactiveReturn(viewer, c, s) }
      let keep = enabled && mode != 4
      guard enabled == DesktopPictureInPicture.optedIn else { throw POSIXError(.EPROTO) }
      let wait = CACurrentMediaTime()
      while enabled && s.startup.video.pictureInPicture?.possible != true
        && CACurrentMediaTime() - wait < 8
      {
        try await Task.sleep(for: .milliseconds(75))
      }
      let screen = s.startup.video.pictureInPicture
      guard enabled ? screen?.possible == true : screen == nil else { throw POSIXError(.ENOTSUP) }
      if let screen {
        guard screen.coveredByCanvas(viewer.playbackHost) else { throw POSIXError(.ERANGE) }
        log("canvasCovered")
      }
      c.observeActivity()
      let bg = center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { _ in
        MainActor.assumeIsolated {
          state.interruptions += 1
          state.left = CACurrentMediaTime()
          if s.ordinaryControlInputAvailable { state.blocked = false }
          self.log(
            "background", parent.isActive ? 1 : 0, s.ordinaryControlInputAvailable ? 1 : 0,
            screen?.active == true ? 1 : 0)
        }
      }
      let fg = center.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in
        MainActor.assumeIsolated {
          if let left = state.left {
            state.returned = CACurrentMediaTime()
            state.atReturn = Int(s.startup.video.surface?.presentedCount ?? 0)
            if s.ordinaryControlInputAvailable { state.blocked = false }
            self.log(
              "window", screen?.starts ?? 0, screen?.backgroundFrames ?? 0, state.blocked ? 1 : 0)
            self.log(
              "back", Int((CACurrentMediaTime() - left) * 1000), parent.isActive ? 1 : 0,
              c.stressSSH === parent ? 1 : 0, self.starts, self.ready)
          }
        }
      }
      viewer.sessionPhaseHandler = { phase in
        MainActor.assumeIsolated {
          guard state.left != nil, phase == "connected", viewer.session !== s else { return }
          c.recordReadyLaunch()
          if !state.sessionReady { self.log("newSessionReady") }
          state.sessionReady = true
        }
      }
      defer {
        center.removeObserver(bg)
        center.removeObserver(fg)
        c.stopObserving()
        viewer.sessionPhaseHandler = nil
      }
      try await Task.sleep(for: .milliseconds(750))
      step = "leave"
      let start = CACurrentMediaTime()
      log("prepared", enabled ? 1 : 0, mode, seconds)
      // Let AVKit end playback while Clock is foreground. The app must
      // observe the closed window and release the desktop on its own.
      var closed = false
      while state.returned == nil && CACurrentMediaTime() - start < Double(seconds + 36) {
        if mode == 4, !closed, let left = state.left, CACurrentMediaTime() - left >= 8 {
          guard screen?.allowBackground == true else { throw POSIXError(.EIO) }
          closed = true
          log("closeWindow")
          screen?.endTestPlayback()
        }
        if state.left == nil && CACurrentMediaTime() - start > 20 { break }
        try await Task.sleep(for: .milliseconds(60))
      }
      guard let a = state.left, let b = state.returned, b - a >= Double(seconds),
        state.interruptions == 1
      else { throw POSIXError(.ETIMEDOUT) }
      step = "return"
      let clean = await s.backgroundDrain?.value
      if s.startup.decoderFailedDuringRelease { log("decoderDuringRelease") }
      if let check = s.startup.failedReleaseCheck {
        log("releaseCheck", check.rawValue)
      }
      log(
        "drained", clean == true ? 1 : 0, s.startup.releaseFailureStage ?? -1, parent.isActive ? 1 : 0
      )
      guard state.blocked else { throw POSIXError(.EPERM) }
      if enabled {
        guard screen?.starts == 1, (screen?.backgroundFrames ?? 0) >= (keep ? seconds : 4)
        else { throw POSIXError(.EPROTO) }
      }
      if keep {
        guard clean == nil, parent.isActive,
          c.stressSSH === parent
        else { throw POSIXError(.EPROTO) }
      } else if clean != true || (mode == 4 && !closed) {
        throw POSIXError(.EIO)
      }
      if mode == 5 {
        // The relay holds the replacement SSH greeting while Clock comes
        // forward again. Returning must now wait for an explicit retry.
        step = "secondInterruption"
        let deadline = CACurrentMediaTime() + 30
        while state.interruptions < 2 || state.returned == b {
          guard CACurrentMediaTime() < deadline else { throw POSIXError(.ETIMEDOUT) }
          try await Task.sleep(for: .milliseconds(80))
        }
        try await Task.sleep(for: .seconds(3))
        let stage = (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?.stage
        guard stage == 102, state.interruptions == 2, starts == 2, ready == 1,
              !viewer.session.running, !viewer.reopeningPausedDesktop else { throw POSIXError(.EPROTO) }
        log("explicitRetry", starts, ready, stage ?? -1)
        return
      }
      while CACurrentMediaTime() - b < 36 {
        try await Task.sleep(for: .milliseconds(65))
        try checkHealth()
        guard state.interruptions == 1, UIApplication.shared.isProtectedDataAvailable,
          DirectAppLockV1.shared.canAccess
        else {
          throw POSIXError(.ECANCELED)
        }
        if let session = viewer.session as? DesktopProtectedSession, (session === s) == keep,
          session.connected,
          session.startup.video.isVisible, session.ordinaryControlInputAvailable,
          let surface = session.startup.video.surface,
          Int(surface.presentedCount) >= state.atReturn + 3, keep || state.sessionReady,
          ready == 1
        {
          log("presentedAgain", Int((CACurrentMediaTime() - b) * 1000), surface.presentedCount)
          guard session.startup.layout.mirror == s.startup.layout.mirror,
            session.startup.layout.width == s.startup.layout.width,
            session.startup.layout.height == s.startup.layout.height
          else { throw POSIXError(.EINVAL) }
          try await verify(
            viewer, session: session, width: 1024, height: session.startup.layout.mirror ? 768 : 640,
            leg: 1)
          log("recovered", starts, ready, c.stressSSH === parent ? 1 : 0)
          if mode == 2 {
            // Do this without yielding. No new video can arrive on the main
            // actor to mask a missing static preview or delayed retirement.
            let video = session.startup.video
            guard let screen, video.pictureInPicture === screen else { throw POSIXError(.EIO) }
            for enabled in [false, true] {
              UserDefaults.standard.set(enabled, forKey: DesktopPictureInPicture.key)
              center.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
            }
            guard !screen.permitted, let renewed = video.pictureInPicture, renewed !== screen,
              renewed.coveredByCanvas(viewer.playbackHost)
            else { throw POSIXError(.ENODATA) }
            c.endSession()
            guard session.stopDrain != nil, video.pictureInPicture == nil, !renewed.permitted,
              !renewed.coveredByCanvas(viewer.playbackHost)
            else { throw POSIXError(.EBUSY) }
            log("inlinePreviewRetired")
            await session.stopDrain?.value
          }
          return
        }
        if !viewer.session.running,
          let st = (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?.stage,
          st > 0, CACurrentMediaTime() - b > 1
        {
          log("interrupted", st, parent.isActive ? 1 : 0, ready, starts)
          throw POSIXError(.ENOTCONN)
        }
      }
      throw POSIXError(.ETIMEDOUT)
    }


    func start(_ update: (String) -> Void) async throws {
      // A suspended launch may have been terminated between USB delivery
      // and consumption. Only accept a configuration sent after our own
      // waiting event, and consume it before waiting for foreground access.
      let file = base.appendingPathComponent("run.txt")
      if FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.removeItem(at: file)
      }
      let out = base.appendingPathComponent("results.txt")
      try Data().write(to: out, options: .completeFileProtection)
      handle = try FileHandle(forWritingTo: out)
      step = "wifi"
      let host = try address()
      try Data(host.utf8).write(
        to: base.appendingPathComponent("wifi"), options: .completeFileProtection)
      guard let executable = Bundle.main.executableURL else { throw POSIXError(.ENOENT) }
      let digest = SHA256.hash(data: try Data(contentsOf: executable, options: .mappedIfSafe))
      log("waiting", digest.map { String(format: "%02x", $0) }.joined())
      step = "config"
      for _ in 0..<450 {
        if let text = try? String(contentsOf: file, encoding: .utf8), text.hasSuffix("\nend") {
          break
        }
        try await Task.sleep(for: .milliseconds(200))
      }
      let input = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
      try FileManager.default.removeItem(at: file)
      if UIApplication.shared.applicationState != .active {
        _ = try await foreground()
      }
      guard input.count == 12, input.last == "end", input[1].starts(with: "ssh-ed25519 "),
        let count = Int(input[3]), (1...30).contains(count),
        let requested = Work(rawValue: input[4]), let screen = Int(input[5]), let ssh = Int(input[6]),
        input[7].range(
          of: "^/private/tmp/desktop-pressure[.][a-zA-Z0-9]+/sample$", options: .regularExpression)
          != nil,
        let record = UUID(uuidString: input[9]), let seconds = Int(input[10]),
        (0...28800).contains(seconds)
      else { throw POSIXError(.EINVAL) }
      let testingReturn = ProcessInfo.processInfo.arguments.contains("--vm-return-qa")
      if testingReturn {
        guard [.cold, .coldMirror].contains(requested), (1...5).contains(count),
              [30, 60, 180, 300].contains(seconds) else { throw POSIXError(.EINVAL) }
        if count != 3 { UserDefaults.standard.set((2...4).contains(count), forKey: DesktopPictureInPicture.key) }
      } else {
        UserDefaults.standard.removeObject(forKey: DesktopPictureInPicture.key)
      }
      let work: Work = switch requested {
      case .missMirror: .coldMirror
      case .missLive: .soak
      case .lateFirst: .cold
      default: requested
      }
      if requested == .missMirror { QAWithholdPair() }
      if requested == .lateFirst { QADelayFirstReceipts() }
      sample()
      update("Testing the isolated Mac")
      try await Task.sleep(for: .milliseconds(350))
      let scene = try await foreground()
      try checkHealth()
      step = "record"
      let addresses = work == .address ? ["127.0.0.1", input[0]] : [input[0]]
      let mac = try DirectMacRecordV1.normalized(
        id: record, name: "QA Mac", addresses: addresses, port: screen, sshPort: ssh)
      step = "hostKey"
      try TerminalSecretStore.write(Data(input[1].utf8), id: mac.id, kind: "host-key")
      defer { try? TerminalSecretStore.remove(mac.id) }
      step = "viewer"
      let prior = scene.keyWindow
      let window = UIWindow(windowScene: scene)
      let viewer = HostedVideoViewer()
      viewer.preventsAutomaticConnection = true
      viewer.macName = mac.name
      viewer.connectionAddresses = mac.addresses
      viewer.servicePort = mac.port
      viewer.sshPort = mac.sshPort
      let originMirror = (work == .standardVirtual && count % 2 == 1)
        || [.mirror, .coldMirror, .silentMirror].contains(work)
      viewer.verifiedVirtualDesktopSizePreset = originMirror ? 0 : 2
      viewer.restoredDesktopSizePreset = originMirror ? 0 : 1
      let c = VNCRemoteDesktopView.Coordinator(mac: mac)
      c.viewer = viewer
      let path = UUID()
      func policy(_ mirror: Bool) {
        var p = DesktopProtectedLaunch.Policy.phoneTrial {
          .init(
            enabled: true, desktop: mirror ? .mirror : .virtual, network: .validatedLAN,
            testedDevice: true, decoderAvailable: true, pathGeneration: path)
        }
        p.observePresentation = { [weak self] s in
          self?.log(
            "surface", s.end.rawValue, s.frames, s.gapsAtLeast250MS, Int(s.longestGapMS ?? 0),
            s.callbackTailMS)
        }
        c.videoPolicy = p
      }
      c.observeLaunch = { [weak self] m in
        self?.log(
          "metrics", String(describing: m.outcome),
          m.fallback.map { String(describing: $0) } ?? "-", m.offsetsMS[.keyMatched] ?? -1,
          m.offsetsMS[.presented] ?? -1, m.childrenOpened)
      }
      viewer.connectHandler = { [weak viewer] user, password, remember in
        MainActor.assumeIsolated {
          policy(viewer?.freshVideoMirror == true)
          self.starts += 1
          self.log("start", self.starts)
          if viewer?.reopeningPausedDesktop == true { self.log("returnDial") }
          c.connect(user: user, password: password, remember: false)
        }
      }
      viewer.disconnectHandler = {
        MainActor.assumeIsolated {
          self.log("ended")
          c.disconnect()
        }
      }
      viewer.connectedHandler = {
        MainActor.assumeIsolated {
          self.ready += 1
          c.saveSuccessfulLogin()
          self.log("connected", self.ready)
        }
      }
      viewer.desktopSizeSelectionHandler = { _ in }
      viewer.desktopSizeVerifiedHandler = { _, _ in }
      window.rootViewController = viewer
      window.makeKeyAndVisible()
      func finish() async {
        viewer.disconnectHandler = nil
        viewer.connectHandler = nil
        viewer.connectedHandler = nil
        c.disconnect()
        if let session = viewer.session as? DesktopProtectedSession {
          await session.stopDrain?.value
        }
        viewer.stop()
        window.isHidden = true
        window.rootViewController = nil
        prior?.makeKeyAndVisible()
      }
      var last = ""
      func wait(_ index: Int, _ old: DesktopProtectedSession?) async throws
        -> DesktopProtectedSession
      {
        for _ in 0..<2400 {
          if let s = viewer.session as? DesktopProtectedSession {
            let phase = String(describing: s.startup.phase)
            if phase != last {
              last = phase
              log("phase", phase)
            }
            if s !== old, ready == index + 1, s.videoChangeAvailable, s.connected,
              s.startup.video.isVisible, s.ordinaryControlInputAvailable
            {
              return s
            }
          } else if ready == index + 1 && viewer.session.desktopFrameReady {
            log("standard", index)
            break
          }
          if starts > index + 1 { break }
          if let stage = (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?
            .stage, !viewer.session.running, stage > 0
          {
            log("stage", stage)
            break
          }
          try await Task.sleep(for: .milliseconds(25))
        }
        throw POSIXError(.ETIMEDOUT)
      }
      do {
        try await Task.sleep(for: .milliseconds(780))
        guard try await foreground() === scene else { throw POSIXError(.EAGAIN) }
        step = "open"
        (viewer.value(forKey: "username") as? UITextField)?.text = input[8]
        (viewer.value(forKey: "password") as? UITextField)?.text = input[2]
        let t0 = CACurrentMediaTime()
        _ = viewer.perform(NSSelectorFromString("start"))
        // The host relay suppresses guest UDP only. Do not force the engine,
        // reserve a local port, or submit a second login to get Standard.
        if work == .silentMirror || work == .silentVirtual {
          step = "automaticFallback"
          for _ in 0..<2400 {
            if ready == 1 && viewer.session.desktopFrameReady { break }
            try await Task.sleep(for: .milliseconds(25))
          }
          guard let standard = viewer.session as? CompanionVNCSession,
            starts == 1, ready == 1, standard.connected, standard.desktopFrameReady,
            !standard.displayHandoffInputBlocked,
            standard.diagnosticCounters["layoutVirtual"] as? Bool == !originMirror,
            viewer.value(forKey: "lastFramebuffer") != nil
          else { throw POSIXError(.ETIMEDOUT) }
          let elapsed = Int((CACurrentMediaTime() - t0) * 1000)
          log("initial", elapsed, 1024, originMirror ? 768 : 640, 0)
          log("standardReady", 0, elapsed)
          try await Task.sleep(for: .seconds(2))
          try await verify(viewer, session: nil, width: 1024, height: originMirror ? 768 : 640, leg: 0)
          guard standard.connected, standard.desktopFrameReady, !standard.displayHandoffInputBlocked
          else { throw POSIXError(.EIO) }
          log("standardPass", 0)
          await finish()
          sample()
          return
        }
        var s = try await wait(0, nil)
        var ids = Set([s.startup.owner.attempt])
        var reserved: Int32 = -1
        defer { if reserved >= 0 { Darwin.close(reserved) } }

        log(
          "initial", Int((CACurrentMediaTime() - t0) * 1000), s.startup.layout.width,
          s.startup.layout.height, s.startup.video.surface?.presentedCount ?? 0)
        guard s.startup.layout.mirror == originMirror, s.startup.layout.width == 2048,
          s.startup.layout.height == (originMirror ? 1536 : 1280)
        else { throw POSIXError(.EINVAL) }
        try await verify(viewer, session: s, width: 1024, height: originMirror ? 768 : 640, leg: 0)
        if testingReturn {
          try await appSwitch(viewer, c, s, seconds: seconds, mode: count)
          await finish()
          sample()
          return
        }
        if requested == .missLive { QAWithholdPair() }
        if work == .cancel {
          viewer.captureMenus = true
          let owner = s.startup.owner.attempt
          guard viewer.testMirror(0) != nil else { throw POSIXError(.EINVAL) }
          viewer.testCancel()
          try await Task.sleep(for: .milliseconds(300))
          guard s.connected, owner == s.startup.owner.attempt, starts == 1 else {
            throw POSIXError(.EIO)
          }
          try await verify(viewer, session: s, width: 1024, height: 640, leg: 1)
          log("cancelled")
        }
        if work == .soak {
          step = "soak"
          guard let surface = s.startup.video.surface, seconds > 0 else { throw POSIXError(.EINVAL) }
          let began = CACurrentMediaTime()
          let end = began + Double(seconds)
          func elapsedMS() -> Int { Int((CACurrentMediaTime() - began) * 1000) }
          func live() throws {
            try checkHealth()
            guard starts == 1, ready == 1, viewer.session === s, s.connected,
              s.startup.video.isVisible, s.startup.video.surface === surface, !surface.isRetired
            else { throw POSIXError(.ECONNRESET) }
          }
          try live()
          log("soakBegin", seconds, surface.presentedCount)
          var segment = 0
          var tick = 0
          var endBaseline: (clock: Int, frames: UInt64)?
          // The quiet guest changes its clock every four seconds. Require
          // fresh progress in every interval and *after* the requested end.
          while true {
            let first = surface.presentedCount
            var before = Int(ReadMarker(surface, nil, 1024))
            var changed: CFTimeInterval?
            var finalClock: Int?
            for _ in 0..<30 {
              try await Task.sleep(for: .milliseconds(250))
              try live()
              if (seconds == 1800 || seconds == 3600) && segment < 2
                && elapsedMS() >= (segment + 1) * (seconds / 3) * 1000
              {
                segment += 1
                log("segment", segment, elapsedMS())
              }
              // A poll just after the deadline can read a frame presented
              // just before it. Start a new comparison at the deadline.
              let afterDeadline = CACurrentMediaTime() >= end
              let next = Int(ReadMarker(surface, nil, 1024))
              if next >= 0 {
                let clock = next >> 2
                if before >= 0 && clock != before >> 2 {
                  changed = CACurrentMediaTime()
                }
                before = next
                if afterDeadline {
                  if let baseline = endBaseline {
                    if clock != baseline.clock, surface.presentedCount > baseline.frames,
                      changed != nil, s.ordinaryControlInputAvailable {
                      finalClock = clock
                      break
                    }
                  } else {
                    endBaseline = (clock, UInt64(surface.presentedCount))
                    log("endBaseline", elapsedMS(), surface.presentedCount, clock)
                  }
                }
              }
            }
            guard let changed, CACurrentMediaTime() - changed <= 5.5, surface.presentedCount > first else {
              step = "freeze"
              log("stationary", tick, before, surface.presentedCount, 1024, 640)
              throw POSIXError(.ETIMEDOUT)
            }
            tick += 1
            log("tick", tick, surface.presentedCount, elapsedMS(), Int((changed - began) * 1000))
            sample()
            if let finalClock {
              try live()
              guard s.ordinaryControlInputAvailable else { throw POSIXError(.EIO) }
              log("soaked", seconds, elapsedMS(), surface.presentedCount, finalClock)
              break
            }
            if tick % 4 == 0 && segment != 1 && end - CACurrentMediaTime() > 5 {
              try await verify(viewer, session: s, width: 1024, height: 640, leg: tick)
              step = "soak"
              try live()
            }
          }
        }
        viewer.captureMenus = true
        for leg in 1...count where ![Work.soak, .cold, .coldMirror, .cancel, .address].contains(work) {
          try checkHealth()
          if work == .resize || work == .mixed {
            var stream: Task<Void, Error>?
            if work == .mixed {
              guard let parent = c.stressSSH else { throw POSIXError(.ENOTCONN) }
              stream = Task { try await self.transfer(parent, path: input[7]) }
            }
            defer { stream?.cancel() }
            let size = [2, 5, 4, 3, 5, 4, 2, 1][(leg - 1) % 8]
            let old = s.startup.layout
            let initialStarts = starts
            let t = CACurrentMediaTime()
            step = "size-confirm-" + String(leg)
            viewer.capturedAlert = nil
            _ = viewer.testSize(size, pixels: nil)
            guard let alert = viewer.capturedAlert, alert.actions.last?.title == "Switch Display",
              let change = viewer.value(forKey: "displayConfirmation"), viewer.testAccept(change)
            else { throw POSIXError(.EINVAL) }
            step = "size-" + String(leg)
            for _ in 0..<800 {
              if s.startup.layout.id != old.id, s.videoChangeAvailable, s.startup.video.isVisible,
                viewer.verifiedVirtualDesktopSizePreset == size
              {
                break
              }
              if starts > initialStarts {
                s = try await wait(initialStarts, s)
                log("reconnected", leg, starts, ready)
              }
              try await Task.sleep(for: .milliseconds(25))
            }
            let dest = s.startup.layout
            log(
              "size", leg, size, dest.width, dest.height, Int((CACurrentMediaTime() - t) * 1000),
              starts, ready)
            guard starts == ready, starts <= initialStarts + 1, s.connected, viewer.session === s,
              viewer.verifiedVirtualDesktopSizePreset == size,
              s.startup.video.isVisible, dest.id != old.id, !dest.mirror,
              dest.landscape == (size != 5),
              s.ordinaryControlInputAvailable, s.startup.video.surface?.isPresented == true
            else { throw POSIXError(.EINVAL) }
            if leg == 5 && work == .resize {
              log("idle-begin", leg)
              try await Task.sleep(for: .seconds(30))
              log("idle-end", leg)
            }
            try await stream?.value
            try await verify(
              viewer, session: s, width: dest.width / 2, height: dest.height / 2, leg: leg)
            guard s.connected, s.ordinaryControlInputAvailable, s.startup.video.isVisible else {
              throw POSIXError(.EIO)
            }
            log(
              "resized", leg, s.startup.video.surface?.presentedCount ?? 0,
              ProcessInfo.processInfo.thermalState.rawValue)
            continue
          }
          let mirror = (leg % 2 == 1) != originMirror
          let preset = mirror ? 0 : 1
          let fault = work == .ssh
          if fault {
            SwitchFault.drop.withLock { $0 = true }
            log("arm-ssh", leg)
          }
          let fallback = (work == .standardMirror || work == .standardVirtual) && leg == count
          if fallback {
            step = "reserve"
            var a = sockaddr_in()
            a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            a.sin_family = sa_family_t(AF_INET)
            a.sin_addr.s_addr = inet_addr("127.0.0.1")
            reserved = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard reserved >= 0 else { throw POSIXError(.EIO) }
            var success = false
            for port in [5902, 5901, 5900] {
              a.sin_port = UInt16(port).bigEndian
              let v = withUnsafePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                  Darwin.bind(reserved, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
              }
              if v == 0 {
                success = true
                break
              }
            }
            guard success else { throw POSIXError(.EADDRINUSE) }
            log("busy", leg)
          }
          step = "prepare-" + String(leg)
          guard s.connected, s.startup.video.isVisible, let alert = viewer.testMirror(preset),
            alert.actions.last?.title == "Switch & Reconnect",
            let confirmation = viewer.value(forKey: "displayConfirmation")
          else { throw POSIXError(.EINVAL) }
          let old = s
          log("switch", leg, mirror ? "mirror" : "virtual")
          let begin = CACurrentMediaTime()
          step = "confirm-" + String(leg)
          guard viewer.testAccept(confirmation) else { throw POSIXError(.EINVAL) }
          step = "replace-" + String(leg)
          if fallback {
            for _ in 0..<2000 {
              if let standard = viewer.session as? CompanionVNCSession, ready == leg + 1,
                standard.desktopFrameReady, !standard.displayHandoffInputBlocked
              {
                break
              }
              if let stage =
                (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?.stage,
                !viewer.session.running, stage > 0
              {
                break
              }
              try await Task.sleep(for: .milliseconds(20))
            }
            guard let standard = viewer.session as? CompanionVNCSession, standard.connected,
              standard.desktopFrameReady,
              !standard.displayHandoffInputBlocked, ready == leg + 1, starts == ready,
              standard.diagnosticCounters["layoutVirtual"] as? Bool == (!mirror),
              viewer.value(forKey: "lastFramebuffer") != nil
            else { throw POSIXError(.ETIMEDOUT) }
            log("standardReady", leg, Int((CACurrentMediaTime() - begin) * 1000))
            try await Task.sleep(for: .milliseconds(2000))
            try await verify(
              viewer, session: nil, width: 1024, height: mirror ? 768 : 640, leg: leg)
            guard standard.connected, standard.desktopFrameReady,
              !standard.displayHandoffInputBlocked
            else { throw POSIXError(.EIO) }
            log("standardPass", leg)
            continue
          }
          s = try await wait(leg, old)
          let visible = CACurrentMediaTime()
          let kept = old.startup.owner.parent == s.startup.owner.parent
          let shape = s.startup.layout
          log(
            "ready", leg, Int((visible - begin) * 1000), kept ? "reuse" : "fresh", shape.width,
            shape.height, s.startup.video.surface?.presentedCount ?? 0)
          step = "verify-" + String(leg)
          guard kept != fault, !old.ordinaryControlInputAvailable,
            ids.insert(s.startup.owner.attempt).inserted,
            shape.mirror == mirror, shape.width == 2048, shape.height == (mirror ? 1536 : 1280),
            starts == leg + 1, ready == starts
          else { throw POSIXError(.EINVAL) }
          step = "pointer-" + String(leg)
          try await verify(viewer, session: s, width: 1024, height: mirror ? 768 : 640, leg: leg)
          guard s.connected, s.startup.video.isVisible, s.ordinaryControlInputAvailable,
            let surface = s.startup.video.surface, surface.presentedCount > 0
          else { throw POSIXError(.EIO) }
          log("pass", leg, surface.presentedCount, ProcessInfo.processInfo.thermalState.rawValue)
        }
        await finish()
        sample()
      } catch {
        log(
          "stop", step,
          (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?.stage ?? -1,
          starts, ready)
        await finish()
        throw error
      }
    }
  }

#endif
