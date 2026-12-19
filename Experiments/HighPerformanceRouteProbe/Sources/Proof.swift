import Foundation
#if HP_ROUTE_DISPLAY_OBSERVATION && os(iOS)
import RFBTransport
#endif

struct ProbeLogin: Codable {
    let account: String
    let password: String
    let binding: Data

    func permitsUse(verifiedDirect: Bool, active: Bool, binding expected: Data) -> Bool {
        verifiedDirect && active && !expected.isEmpty && binding == expected &&
            Proof.fitsMacField(account) && Proof.fitsMacField(password)
    }
}

/// Per run, advanced only by the foreground sampling loop. No input is retried.
struct AutomatedObservation {
    enum Action: String { case wait, left, center, finish, stop }
    private var lastFrame: UInt64 = 0
    private var advancedAt = 0
    private var movedAt: Int?
    private var centered = false
    private var ended = false
    private var pendingDark: (ms: Int, frames: UInt64)?
    private(set) var rechecks = 0
    private(set) var recovered = 0
    var checkingLight: Bool { pendingDark != nil }

    mutating func step(ms: Int, ready: Bool, light: Bool?, frames: UInt64, writes: Int,
                       freshSample: Bool) -> Action {
        guard !ended else { return .stop }
        let result = advance(ms: ms, ready: ready, light: light, frames: frames, writes: writes,
                             freshSample: freshSample)
        ended = result == .stop || result == .finish
        return result
    }

    private mutating func advance(ms: Int, ready: Bool, light: Bool?, frames: UInt64, writes: Int,
                                  freshSample: Bool) -> Action {
        let advanced = frames > lastFrame && lastFrame > 0
        if frames > lastFrame { advancedAt = ms }
        guard frames >= lastFrame, ms - advancedAt < 4000 else { return .stop }
        lastFrame = frames
        // The foreground timer ticks faster than the brightness sampler.
        // Never count a cached observation twice or extend the trial.
        if let pendingDark {
            guard ready, writes == 2, light != nil, ms < 60000,
                  ms >= pendingDark.ms, ms - pendingDark.ms < 2000 else { return .stop }
            guard freshSample else { return .wait }
            guard light == true, frames > pendingDark.frames else { return .stop }
            self.pendingDark = nil
            recovered += 1
            return .wait
        }
#if !HP_ROUTE_DISPLAY_OBSERVATION
        if ready, centered, writes == 2, light == false, freshSample, ms < 60000 {
            pendingDark = (ms, frames)
            rechecks += 1
            return .wait
        }
#endif
        guard ready, light == true else { return movedAt == nil && ms < 10000 ? .wait : .stop }
        if ms >= 10000 && (!centered || writes != 2) { return .stop }
        if ms >= 60000 { return .finish }
        guard advanced else { return .wait }
        if movedAt == nil, ms >= 2000, writes == 0 {
            movedAt = ms
            return .left
        }
        if let movedAt, !centered, ms - movedAt >= 2000, writes == 1 {
            centered = true
            return .center
        }
        return .wait
    }
}

enum DisplaySample {
    static func rate(elapsedMS: Int, totals: [Int], drops: [Int]) -> Double? {
        guard elapsedMS > 0, totals.count == 2, drops.count == 2,
              drops[0] >= 0, drops[1] >= drops[0], totals[0] >= drops[0],
              totals[1] >= totals[0], totals[1] >= drops[1] else { return nil }
        let delivered = (totals[1] - totals[0]) - (drops[1] - drops[0])
        guard delivered >= 0 else { return nil }
        return Double(delivered) * 1000 / Double(elapsedMS)
    }

    static func lit(_ rgba: [UInt8]) -> Bool? {
        guard !rgba.isEmpty, rgba.count.isMultiple(of: 4) else { return nil }
        var found = false
        for i in stride(from: 0, to: rgba.count, by: 4) {
            guard rgba[i + 3] == 255 else { return nil }
            if max(rgba[i], rgba[i + 1], rgba[i + 2]) > 16 { found = true }
        }
        return found
    }
}

struct Proof: Codable {
    var attempt = UUID()
    var forwarded = false
    var macAuthentication = false
    var pinned = false
    var referenceReceived = false
    var directKeyMatched = false
    var controlIn = 0
    var controlOut = 0
    var authenticated = false
    var protectedRecord = false
    var configurationSent = false
    var udpSockets = 0
    var udpReceived: UInt64 = 0
    var rejectedPackets: UInt64 = 0
    var videoSRTP: UInt64 = 0
    var decoded: UInt64 = 0
    var completeFrames: UInt64 = 0
    var balanced = false
    var videoSeconds = 0
    var freshIntervals = 0
    var firstVideoMS: Int?
    var sshChannelsClosed: Bool?
    var milestones: [String] = []
    var elapsedMS = 0
    var pointerRequested = false
    var ended = false
    var stage = "Preparing"
    var targetFPS: Int?
    var firstBalancedMS: Int?
    var firstReadyMS: Int?
    var firstRenderedMS: Int?
    var pointerMS: Int?
    var retirementMS: Int?
    var layerAttached: Bool?
    var layerReady: Bool?
    var playbackFailed: Bool?
    var lightSamples: Int?
    var litDecoded: Int?
    var litComposed: Int?
    var rendererFPS: Double?
    var rendererSampleMS: Int?
    var rendererDrops: Int?
    var rendererCorruption: Int?
    var rendererDelayMS: Int?
    var automatedRun: Int?
    var lightRechecks: Int?
    var lightRecoveries: Int?
    var writtenMoves: Int?
    var udpReleased: Bool?
#if HP_ROUTE_DISPLAY_OBSERVATION
    private(set) var displayEvents: [ProbeDisplayEvent]?
    private(set) var observationBuild: Int?

    mutating func observe(_ sequence: ProbeDisplaySequence, retire: Bool = false) {
        let events = sequence.snapshot(retire: retire)
        guard verifiedDirectTrial, pinned, referenceReceived, directKeyMatched, sshChannelsClosed == true else {
            displayEvents = nil
            observationBuild = nil
            return
        }
        observationBuild = 7
        displayEvents = events
    }
#endif

    // Match only engine-owned error categories. Never persist a peer's error or raw bytes.
    static func protocolStop(_ reason: String, after step: String) -> String {
        switch reason {
        case "Separate session decision required": return "Mac requests session selection"
        case "The Mac did not negotiate protected media control": return "Protected media control unavailable"
        case "Apple session key is unavailable": return "No protected session key"
        case "Apple media ComCryption channel is unavailable": return "Protected channel unavailable"
        case "High Performance input requires protected control": return "Protected input unavailable"
        case "Apple clipboard size is out of range": return "Unexpected clipboard framing"
        default:
            if reason.hasPrefix("Unknown server message type:") { return "Unknown control message after " + step }
            if reason.hasPrefix("Unsupported framebuffer encoding ") { return "Unsupported frame before media" }
            if reason.hasPrefix("Unsupported Tight compression control ") { return "Unexpected Tight frame" }
            if reason.hasPrefix("media socket failed:") { return "Media socket unavailable" }
            if reason.hasPrefix("sustained loss ") { return "Sustained loss" }
            if reason.contains("stream desynchronization") { return "Control record exceeds limit" }
            return "Protocol stopped after " + step
        }
    }

    var canRemember: Bool {
        verifiedDirectTrial && pinned && referenceReceived && directKeyMatched &&
            sshChannelsClosed == true && authenticated && protectedRecord && !ended
    }

    var mayContinueBatch: Bool {
        guard let run = automatedRun, (1..<3).contains(run), lightRechecks == lightRecoveries else { return false }
        return ended && stage == "Observation finished" && directRouteProved && balanced &&
            layerAttached == true && layerReady == true && playbackFailed == false &&
            udpReleased == true && videoSeconds >= 60 && writtenMoves == 2 &&
            rejectedPackets == 0 && (litDecoded ?? 0) > 0 && (litComposed ?? 0) > 0
    }

    func allowsMacAuthentication(channelOpen: Bool) -> Bool {
        macAuthentication && forwarded && pinned && channelOpen
    }
    var verifiedDirectTrial: Bool { macAuthentication && !forwarded }
    func acceptsDirectKey(active: Bool, expectedPeer: String, peer: String?,
                          reference: Data, presented: Data) -> Bool {
        verifiedDirectTrial && active && pinned && referenceReceived &&
            sshChannelsClosed == true && peer == expectedPeer &&
            !reference.isEmpty && reference == presented && !directKeyMatched
    }
    static func fitsMacField(_ text: String) -> Bool {
        (1...63).contains(text.utf8.count) && !text.utf8.contains(0)
    }
    var protectedVideo: Bool {
        authenticated && protectedRecord && configurationSent &&
            udpSockets > 0 && udpReceived > 0 && videoSRTP > 0 &&
            decoded > 0 && completeFrames > 0
    }
    var routeProved: Bool {
        forwarded && pinned && controlIn > 0 && controlOut > 0 && protectedVideo
    }
    var directRouteProved: Bool {
        verifiedDirectTrial && pinned && referenceReceived && directKeyMatched &&
            sshChannelsClosed == true && protectedVideo
    }
    var canPresent: Bool {
        if verifiedDirectTrial { return directRouteProved }
        return forwarded ? routeProved : protectedVideo
    }

    // No user-supplied text, raw errors, credentials, packet contents or identifiers of the Mac.
    func save() throws {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let path = directory.appendingPathComponent("route-" + attempt.uuidString + ".json")
        let payload = try JSONEncoder().encode(self)
        try payload.write(to: path, options: [.atomic, .completeFileProtection])
        var url = path
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
    }
}
