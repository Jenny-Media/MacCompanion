"""Run the generated QA layout and media parsers with synthetic session state and indexed cases."""
import json
from pathlib import Path
import sys
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]


def main():
    fixtures = ROOT / 'spec/fixtures'
    entries = json.loads((fixtures / 'manifest.json').read_text())['fixtures']
    entry, = (row for row in entries if row['kind'] == 'directScreenSharing.iosHighPerformance.v1')
    probe, = (row for row in entries if row['kind'] == 'experiment.iosHPRoute.v1')
    transition = json.loads((fixtures / probe['path']).read_text())['iosTransportQA']['displayTransition']
    package = Path(sys.argv[1])
    source = (package / 'Sources/RFBTransport/Session/TransportSession.swift').read_text()
    # Compile the same primary catalogue state and native-size checks as the transport.
    parser = source[source.index('    private var nativeIsHeadless:'):
                    source.index('    private var hasVirtualLayout =')]
    parser += source[source.index('    private struct PrimaryMirror {'):
                     source.index('    private func selectPrimaryIfReady(')]
    parser += source[source.index('    private func protectedRectangle('):
                     source.index('    private var protectedMediaReady:')]
    for name in ('readUInt16BE', 'findAppleAVCMediaMessage', 'appleAVCMediaAnswerStreamLengths',
                 'ranges', 'isAppleAVCMediaAnswerPayload'):
        start = source.rindex('\n', 0, source.index('func ' + name + '(')) + 1
        parser += source[start:source.index('\n    }', start) + 6] + '\n'
    steps = source[source.index('    public enum RejectedStep:'):
                   source.index('    public private(set) var rejectedStep:')]
    stub = r"""
import Foundation

struct Rules: Decodable {
    struct Cases: Decodable {
        let physical, virtual: [[UInt32]]
        let invalid: [String]
        struct NativeRepeat: Decodable {
            let beforeReplacement: String
            let repeatCount: Int
            let reject: [String]
        }
        let nativeRepeat: NativeRepeat
    }
    let singleDisplay: Cases
    struct Exchange: Decodable {
        let answerPrefix: [UInt16]
        let answerHeaderBytes: [Int]
        let answerSuffix: [String]
        let offerSizes: [[UInt16]]
        let reject: [String]
    }
    let mediaExchange: Exchange
}

final class Session {
    enum ProtectedControlEpoch: Error { case invalid }
    struct AlternateSize: Equatable { let width, height: UInt16 }
    struct Size {
        let pointWidth: UInt16 = 1280, pointHeight: UInt16 = 800
        let pixelWidth: UInt16 = 2560, pixelHeight: UInt16 = 1600
        let hdr = false
    }
    struct Generation { var generation = 1, isAwaitingAnswer = false }
    struct Epoch { var confirmed = true }
    var protectedEpoch = Epoch(), verifiedMediaControl = true
    var appleMediaGenerationTracker = Generation()
    var appleDecryptedRFBBuffer = Data()
    var protectedMediaReady = true, invalidDisplay = false, registeredVideo = false
    var acceptedAnswer = 1, activeAppleMediaTilesPerFrame = 1
    var fbWidth: UInt16 = 2560, fbHeight: UInt16 = 1600
    var physicalExtent: (width: UInt16, height: UInt16)? { (fbWidth, fbHeight) }
    var virtualGeneration = 2
    var sentAppleVirtualDisplay = false, hasVirtualLayout = false
    var hasBaseline: Bool { hasNativeLayout }
    var mirroring = false, reportedAlternateSize = false
    var mirrorScale: UInt16?
    var physicalExchangeReady = false
    var appleMediaDisplayCount = 1
    struct Receiver { let sources: [UInt32] }
    var activeDisplayReady = false, hasEncryptedAppleMediaControl = false, acceptedAppleMediaStream = false
    var handshakeComplete = false, virtualDisplayReleaseRequested = false
    var replacementSource: UInt32?
    var videoReceiver: Receiver?
    var lastPortAnnouncement: Data?
    var appleDisplayReconfigurationGeneration: Int?
    var alternateSize: AlternateSize?
    var lastSentRemoteDisplaySize: Size? = Size()
    var captureReport: Bool? = true

    var firstRejection: RejectedStep?
    func rejected(_ step: RejectedStep) -> ProtectedControlEpoch {
        if firstRejection == nil { firstRejection = step }
        return .invalid
    }
    func exchange(_ file: String, number: Int, prefix: UInt16, suffix: String = "",
                  offers: [UInt16] = [], header: Int = 20, mutation: String = "") throws {
        var packet = try Data(contentsOf: URL(fileURLWithPath: file))
        let offer = packet[21] == 1
        let audioEnd = 38 + Int(packet[27])
        for (index, size) in offers.enumerated() {
            packet[26 + index * 2] = UInt8(size >> 8)
            packet[27 + index * 2] = UInt8(truncatingIfNeeded: size)
        }
        appleMediaGenerationTracker.generation = number
        appleMediaGenerationTracker.isAwaitingAnswer = !offer
        acceptedAnswer = offer ? number : number - 1
        packet[18] = UInt8(prefix >> 8)
        packet[19] = UInt8(truncatingIfNeeded: prefix)
        if header == 18 {
            packet.removeSubrange(36..<38)
        } else if header == 22 {
            packet.insert(contentsOf: [0, 0], at: 38)
            packet[23] = 2
        } else {
            precondition(header == 20)
        }
        var rest = suffix[...]
        while !rest.isEmpty {
            packet.append(UInt8(rest.prefix(2), radix: 16)!)
            rest = rest.dropFirst(2)
        }
        packet[17] = UInt8(packet.count - 18)
        switch mutation {
        case "wrongOfferVersion": packet[19] = 2
        case "unknownKind": packet[21] = 3
        case "missingKind": packet = Data(packet.prefix(20)); packet[17] = 2
        case "noProof": verifiedMediaControl = false
        case "unconfirmed": protectedEpoch.confirmed = false
        case "invalidDisplay": invalidDisplay = true
        case "notReady": protectedMediaReady = false
        case "notPending": appleMediaGenerationTracker.isAwaitingAnswer = false
        case "wrongGeneration": acceptedAnswer = number
        case "extraVideo": packet[31] = 1
        case "shortAudio": packet[27] = 7
        case "shortVideo": packet[29] = 7
        case "badAudio": packet[38] ^= 1
        case "badVideo": packet[audioEnd] ^= 1
        case "untaggedExtension": packet.insert(contentsOf: [0, 0], at: 38); packet[17] += 2
        case "earlyMarker": packet.replaceSubrange(32..<40, with: "bplist00".utf8)
        case "missingMarker": packet[38] ^= 1; packet[audioEnd] ^= 1
        case "truncatedExtension":
            packet.insert(contentsOf: [0, 0], at: 38); packet[23] = 2
            packet.removeLast(2)
        case "compactWrongKind": packet[21] = 3
        case "compactBadTrailer": packet[audioEnd - 3] ^= 1
        case "compactMissingVideo":
            packet = Data(packet.prefix(audioEnd - 2)); packet[17] = UInt8(packet.count - 18)
        case "markerBeforeTag": packet.removeSubrange(34..<38); packet[17] -= 4
        case "outerTrailing": packet.append(0)
        case "truncatedSlot": packet.removeLast(); packet[17] -= 1
        case "badOffsetTable": packet[audioEnd - 1] ^= 1
        case "counterOverflow": packet[audioEnd - 24] = 255
        case "badRoot": packet[audioEnd - 9] = 3
        case "badWidth": packet[audioEnd - 26] = 0
        case "badVideoTrailer": packet[packet.count - 1] ^= 1
        case "noSecondPayload": packet = Data(packet.prefix(audioEnd)); packet[17] = UInt8(audioEnd - 18)
        case "zeroAudio": packet[27] = 0
        case "zeroVideo": packet[29] = 0
        case "cut": packet.removeLast()
        case "wrongEncoding": packet[15] ^= 1
        case "partialRFB": appleDecryptedRFBBuffer.append(0)
        case "": break
        default: fatalError(mutation)
        }
        guard try shouldProcessMediaExchange(packet) else { throw ProtectedControlEpoch.invalid }
    }
    func checkRepeatedOffer(_ packet: Data, mirror: Bool) throws {
        mirroring = mirror
        appleMediaGenerationTracker.generation = mirror ? 1 : 2
        acceptedAnswer = appleMediaGenerationTracker.generation
        activeDisplayReady = true
        hasEncryptedAppleMediaControl = true
        acceptedAppleMediaStream = true
        handshakeComplete = true
        registeredVideo = true
        replacementSource = 1
        videoReceiver = Receiver(sources: [1])
        lastPortAnnouncement = try protectedRectangle(packet, encoding: 1010)
        let process = try shouldProcessMediaExchange(packet)
        precondition(!process, "A matching live offer must not restart the stream")
        lastPortAnnouncement = nil
        do {
            _ = try shouldProcessMediaExchange(packet)
            fatalError("Accepted a repeat without an earlier announcement")
        } catch ProtectedControlEpoch.invalid {}
    }
    func request() {
        sentAppleVirtualDisplay = true
        appleDisplayReconfigurationGeneration = 2
    }
    func checkComposite(_ packet: Data, mirror: Bool, mutation: String = "") throws {
        mirroring = mirror
        fbWidth = 8144
        fbHeight = 2134
        var p = packet
        switch mutation {
        case "short": p.removeLast(); p[17] -= 1
        case "extra": p.append(0); p[17] += 1
        case "partial": p.removeLast()
        case "outside": p.append(0)
        case "lock": p[18 + 17] = 8
        case "virtual": p[18 + 17] = 1
        case "single": p[18 + 19] = 1
        case "size": fbWidth -= 2
        case "postRequest": request()
        case "multipleVirtual": nativeIsHeadless = false; request(); p[18 + 17] = 1
        case "badPoints": p[18 + 100] = 0
        case "badPixels": p[18 + 110] = 255
        case "wider": p[18 + 99] -= 1
        case "shifted": p[18 + 42] = 255; p[18 + 43] = 255
        case "wrapped": p[18 + 98] = 127
        case "negativePixel": p[18 + 106] = 255
        case "": break
        default: fatalError(mutation)
        }
        try acceptProtectedDisplay(p)
    }
    func checkPendingPrimary() {
        precondition(primaryMirror?.selector == 5 && primaryMirror?.width == 5120 && primaryMirror?.height == 2134)
        precondition(confirmedMonitors.isEmpty)
        precondition(mirrorScale == nil && alternateSize == nil)
    }
    func checkSelection(_ reply: Data, accepted: Bool) throws {
        checkPendingPrimary()
        // The harness supplies the transport state. A layout alone cannot authorize selection.
        for (sent, ready) in [(false, true), (true, false), (true, true)] {
            selectionSent = sent
            physicalExchangeReady = ready
            let valid = sent && ready && accepted
            do {
                try acceptProtectedDisplay(reply)
                precondition(valid && mirrorScale == 2 && alternateSize == nil)
                let screens = confirmedMonitors.sorted { $0.x < $1.x }
                precondition(screens == [
                    MirrorMonitor(pointX: -1512, pointY: 85, x: 0, y: 85, width: 3024, height: 1964),
                    MirrorMonitor(pointX: 0, pointY: 0, x: 3024, y: 0, width: 5120, height: 2134)
                ])
            } catch ProtectedControlEpoch.invalid {
                precondition(!valid)
                checkPendingPrimary()
            }
        }
    }
    func readLayout(_ packet: Data) throws { try acceptProtectedDisplay(packet) }
    func accept(_ ids: [UInt32], virtual: Bool, mutation: String = "") throws {
        var body = Data(repeating: 0, count: 76)
        func store<T: FixedWidthInteger>(_ i: Int, _ n: T) {
            withUnsafeBytes(of: n.bigEndian) { body.replaceSubrange(i..<(i+$0.count), with: $0) }
        }
        let w: UInt16 = mutation == "conflictingSize" ? 1440 : 1280
        store(0, UInt16(5)); store(2, w); store(4, UInt16(800))
        store(6, 2*w); store(8, UInt16(1600))
        store(10, ids[0]); store(14, UInt32(virtual ? 1 : 0)); store(18, UInt16(1))
        store(36, ids[1]); store(44, UInt16(800)); store(46, w)
        store(52, UInt16(1600)); store(54, 2*w)
        switch mutation {
        case "twoScreens": body[19] = 2
        case "shortRecord": body.removeLast()
        case "wrongVersion": body[1] = 6
        case "screenLocked": body[17] |= 8
        case "pointMismatch": body[47] ^= 1
        case "pixelMismatch": body[55] ^= 1
        case "staleGeneration": appleMediaGenerationTracker.generation = 3
        case "notRequested", "noBaseline", "conflictingSize", "": break
        default: fatalError(mutation)
        }
        var packet = Data(repeating: 0, count: 18)
        packet[3] = 1; packet[14] = 4; packet[15] = 81; packet[17] = UInt8(body.count)
        try acceptProtectedDisplay(packet + body)
    }
"""
    checks = r"""
}
let fixture = try JSONDecoder().decode(Rules.self, from: Data(contentsOf:
    URL(fileURLWithPath: CommandLine.arguments[1])))
let rules = fixture.singleDisplay
precondition(rules.physical.count == 6 && rules.virtual.count == 6 && rules.invalid.count == 10)
for physical in rules.physical {
    for virtual in rules.virtual {
        let session = Session()
        try session.accept(physical, virtual: false)
        try session.accept([8, 9], virtual: false)
        precondition(session.hasBaseline && !session.hasVirtualLayout)
        session.request()
        try session.accept([12, 17], virtual: false)
        precondition(!session.hasVirtualLayout && session.alternateSize == nil)
        try session.accept(virtual, virtual: true)
        try session.accept([77, 88], virtual: true)
        precondition(session.hasVirtualLayout && session.alternateSize == nil)
    }
}
for mutation in rules.invalid {
    let session = Session()
    if mutation != "noBaseline" { try session.accept([0, 4], virtual: false) }
    if mutation != "notRequested" { session.request() }
    if mutation == "conflictingSize" { try session.accept([4, 4], virtual: true) }
    do {
        try session.accept([4, 4], virtual: true, mutation: mutation)
        fatalError(mutation)
    } catch Session.ProtectedControlEpoch.invalid {}
}
print("36 display ID combinations with changed repeat reports and 10 invalid layout cases passed.")
let headless = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[5]))
let over5K = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[6]))
func nativeSession(_ mirror: Bool) -> Session {
    let s = Session()
    s.mirroring = mirror
    s.fbWidth = 1920
    s.fbHeight = 1080
    return s
}
let repeatPolicy = rules.nativeRepeat
precondition(repeatPolicy.beforeReplacement == "ignore" && repeatPolicy.repeatCount == 2 && repeatPolicy.reject.count == 6)
for mutation in [""] + repeatPolicy.reject {
    let s = nativeSession(false)
    try s.readLayout(headless)
    s.request()
    var report = headless
    // The Mac can change both opaque IDs between matching reports.
    report[18+13] ^= 1
    report[18+39] ^= 1
    switch mutation {
    case "":
        for _ in 0..<repeatPolicy.repeatCount { try s.readLayout(report) }
        precondition(!s.hasVirtualLayout && s.alternateSize == nil && s.firstRejection == nil)
        precondition(s.acceptedAnswer == 1 && s.appleMediaGenerationTracker.generation == 1)
        try s.accept(rules.virtual[0], virtual: true)
        precondition(s.hasVirtualLayout)
        continue
    case "changedGeometry":
        for offset in [3, 7, 47, 55] { report[18+offset] ^= 2 }
    case "changedFlags": report[18+17] ^= 4
    case "noAnswer": s.acceptedAnswer = 0
    case "wrongGeneration": s.appleMediaGenerationTracker.generation = 2
    case "afterReplacement": try s.accept(rules.virtual[0], virtual: true)
    case "retiring": s.virtualDisplayReleaseRequested = true
    default: fatalError(mutation)
    }
    do { try s.readLayout(report); fatalError(mutation) }
    catch Session.ProtectedControlEpoch.invalid {}
    precondition(s.firstRejection == .originalState)
}
print("Native repeats preserved the pending request and rejected all six conflicting cases.")
for mirror in [false, true] {
    // A native layout can precede an unsolicited 2x report in either mode.
    // Only an actual request makes a failed transition a replacement.
    for requested in [false, true] {
        let early = nativeSession(mirror)
        early.captureReport = nil
        early.lastSentRemoteDisplaySize = nil
        try early.readLayout(headless)
        if requested { early.request() }
        do {
            try early.accept(rules.virtual[0], virtual: true)
            fatalError("Accepted an unbound virtual display")
        } catch Session.ProtectedControlEpoch.invalid {}
        precondition(early.firstRejection == (requested ? .replacement : .initialVirtualDouble))
        precondition(!early.hasVirtualLayout && early.alternateSize == nil)

        for (flags, reason) in [(UInt8(3), Session.RejectedStep.initialVirtualFlags3), (7, .initialVirtualFlags7)] {
            let repeated = nativeSession(mirror)
            repeated.captureReport = nil
            repeated.lastSentRemoteDisplaySize = nil
            try repeated.readLayout(headless)
            if requested { repeated.request() }
            var report = headless
            report[18+17] = flags
            do { try repeated.readLayout(report); fatalError("Accepted unexpected 1x flags") }
            catch Session.ProtectedControlEpoch.invalid {}
            precondition(repeated.firstRejection == (requested ? .replacement : reason))
            precondition(!repeated.hasVirtualLayout && repeated.alternateSize == nil)
        }
    }
    let s = nativeSession(mirror)
    try s.readLayout(headless)
    try s.readLayout(headless)
    precondition(s.hasBaseline && !s.hasVirtualLayout && s.alternateSize == nil)
    precondition(s.mirrorScale == (mirror ? 1 : nil))
    if !mirror {
        s.request()
        try s.accept(rules.virtual[0], virtual: true)
        precondition(s.hasVirtualLayout && s.alternateSize == nil)
    }
    let failures: [String: Session.RejectedStep] = [
        "locked": .displayFlags, "flags3": .initialVirtualFlags3,
        "flags7": .initialVirtualFlags7, "pointOrigin": .displayPoints, "pixelOrigin": .displayPixels,
        "extent": .originalSize, "late": .originalState, "stale": .originalState,
        "changed": .changedOriginal, "unrequested2x": .initialVirtualDouble, "partial": .displayEnvelope,
        "wrongScale": .initialVirtualScale, "unverified": .displayState
    ]
    for (mutation, reason) in failures {
        let bad = nativeSession(mirror)
        var p = headless
        switch mutation {
        case "locked": p[18+17] |= 8
        case "flags3": p[18+17] = 3
        case "flags7": p[18+17] = 7
        case "pointOrigin": p[18+41] = 1
        case "pixelOrigin": p[18+51] = 1
        case "extent": bad.fbWidth -= 2
        case "late": try bad.readLayout(p); bad.request(); bad.captureReport = nil
        case "stale": bad.appleMediaGenerationTracker.generation = 2
        case "changed": try bad.readLayout(p); p[18+17] = 0
        case "unrequested2x":
            for offset in [2, 46] { p[18+offset] = 3; p[18+offset+1] = 192 }
            for offset in [4, 44] { p[18+offset] = 2; p[18+offset+1] = 28 }
        case "partial": p.removeLast()
        case "wrongScale": p[18+3] -= 1; p[18+47] -= 1
        case "unverified": bad.protectedMediaReady = false
        default: fatalError(mutation)
        }
        do { try bad.readLayout(p); fatalError(mutation) }
        catch Session.ProtectedControlEpoch.invalid {}
        precondition(bad.firstRejection == reason, mutation)
        precondition(!bad.hasVirtualLayout && bad.alternateSize == nil)
    }
    // Preserve the over-limit backing rectangle. Only vary the virtual
    // flags and the point rectangle to distinguish rejection reasons.
    let oversized: [(UInt8, Session.RejectedStep)] = [
        (1, .initialVirtualScale), (5, .initialVirtualScale),
        (3, .initialVirtualFlags3), (7, .initialVirtualFlags7), (1, .initialVirtualDouble)
    ]
    for (flags, reason) in oversized {
        let bad = nativeSession(mirror)
        bad.fbWidth = 5120
        bad.fbHeight = 2882
        var p = over5K
        p[18+17] = flags
        let scale = reason == .initialVirtualDouble ? 2 : 1
        for (offset, points) in [(2, 5120), (46, 5120), (4, 2882), (44, 2882)] {
            p[18+offset] = UInt8((points / scale) >> 8)
            p[19+offset] = UInt8(truncatingIfNeeded: points / scale)
        }
        do { try bad.readLayout(p); fatalError("oversized virtual layout admitted") }
        catch Session.ProtectedControlEpoch.invalid {}
        precondition(bad.firstRejection == reason && !bad.hasBaseline && !bad.hasVirtualLayout && bad.alternateSize == nil)
    }
}
print("Headless flags \(headless[18+17]): native Mirror, covered virtual transition, 34 invalid and 10 oversized cases passed.")
let selections = URL(fileURLWithPath: CommandLine.arguments[4])
let cases = try FileManager.default.contentsOfDirectory(at: selections, includingPropertiesForKeys: nil)
precondition(cases.count == 5)
for file in cases.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
    let session = Session()
    try session.checkComposite(Data(contentsOf: file.appendingPathComponent("initial")), mirror: true)
    try session.checkSelection(Data(contentsOf: file.appendingPathComponent("selected")),
                               accepted: ["primary", "primaryReordered"].contains(file.lastPathComponent))
    print(file.lastPathComponent, "primary selection and early replies passed.")
}
for path in CommandLine.arguments.dropFirst(7) {
    let file = URL(fileURLWithPath: path)
    let composite = try Data(contentsOf: file)
    var mutations = ["short", "extra", "partial", "outside", "lock", "virtual", "single",
                     "size", "postRequest", "multipleVirtual", "badPoints", "badPixels", "negativePixel"]
    if file.lastPathComponent.hasPrefix("wideSigned") { mutations += ["wider", "shifted", "wrapped"] }
    for mirror in [false, true] {
        let wide = Session()
        do { try wide.checkComposite(composite, mirror: mirror) }
        catch { print("Rejected layout", file.lastPathComponent, "mirror", mirror); exit(1) }
        precondition(wide.hasBaseline && !wide.hasVirtualLayout && wide.mirrorScale == nil)
        if mirror && file.lastPathComponent.hasPrefix("wideSigned") {
            wide.checkPendingPrimary()
        } else if mirror {
            precondition(wide.alternateSize == .init(width: 8144, height: 2134))
        } else {
            precondition(wide.alternateSize == nil)
            wide.request()
            try wide.accept(rules.virtual[0], virtual: true)
            precondition(wide.hasVirtualLayout && wide.alternateSize == nil)
        }
        for mutation in mutations {
            let rejected = Session()
            do {
                try rejected.checkComposite(composite, mirror: mirror, mutation: mutation)
                fatalError(mutation)
            } catch Session.ProtectedControlEpoch.invalid {}
            precondition(rejected.alternateSize == nil && !rejected.hasVirtualLayout)
            precondition(rejected.hasBaseline == (mutation == "multipleVirtual"))
        }
    }
    print(file.lastPathComponent, "Mirror and Virtual Display plus", mutations.count * 2, "invalid variants passed.")
}
let offer = CommandLine.arguments[2], answer = CommandLine.arguments[3]
try Session().exchange(offer, number: 0, prefix: 1)
for mirror in [false, true] {
    let session = Session()
    session.mirroring = mirror
    try session.accept(rules.physical[0], virtual: false)
    if mirror {
        try session.accept(rules.physical[1], virtual: false)
        precondition(session.mirrorScale == 2 && !session.hasVirtualLayout)
    } else {
        session.request()
        try session.accept(rules.virtual[0], virtual: true)
    }
    try session.checkRepeatedOffer(Data(contentsOf: URL(fileURLWithPath: offer)), mirror: mirror)
}
print("Repeated Mirror and Virtual Display port announcements passed.")
precondition(fixture.mediaExchange.answerHeaderBytes == [18, 20, 22])
var accepted = 0, rejected = 0
for prefix in fixture.mediaExchange.answerPrefix {
    for generation in 1...2 {
        for suffix in fixture.mediaExchange.answerSuffix {
            for offers in fixture.mediaExchange.offerSizes {
                for header in fixture.mediaExchange.answerHeaderBytes {
                    if header == 18 && prefix != 2 {
                        do {
                            try Session().exchange(answer, number: generation, prefix: prefix, suffix: suffix,
                                                   offers: offers, header: header)
                            fatalError("Invalid compact header tag")
                        } catch Session.ProtectedControlEpoch.invalid { rejected += 1 }
                        continue
                    }
                    try Session().exchange(answer, number: generation, prefix: prefix, suffix: suffix,
                                           offers: offers, header: header)
                    accepted += 1
                }
            }
        }
    }
}
for mutation in fixture.mediaExchange.reject {
    do {
        let isOffer = mutation == "wrongOfferVersion"
        let compact = mutation.hasPrefix("compact")
        try Session().exchange(isOffer ? offer : answer, number: isOffer ? 0 : 1, prefix: compact ? 2 : 1,
                               header: compact ? 18 : 20, mutation: mutation)
        fatalError(mutation)
    } catch Session.ProtectedControlEpoch.invalid { rejected += 1 }
}
print("Media offer and both generations passed. Accepted \(accepted) valid answers and rejected \(rejected) invalid exchanges.")
"""
    with tempfile.TemporaryDirectory() as d:
        path = Path(d) / 'main.swift'
        path.write_text(stub + steps + parser + checks)
        exe = Path(d) / 'rules'
        subprocess.run(['xcrun', 'swiftc', '-module-cache-path', str(Path(d) / 'modules'),
                        str(path), '-o', str(exe)], check=True)
        offer, answer = Path(d) / 'offer', Path(d) / 'answer'
        offer.write_bytes(bytes.fromhex(transition['after'][1]['plain']))
        answer.write_bytes(bytes.fromhex(transition['before'][1]['plain']))
        composites = [Path(d) / name for name in ('wideSigned', 'wideSignedExtended', 'wideMultiple')]
        for composite in composites:
            composite.write_bytes(bytes.fromhex(transition['mirror'][composite.name][0]['plain']))
        selections = Path(d) / 'selections'
        for name in ('primary', 'primaryReordered', 'wrongSelector', 'changedGeometry', 'wrongExtent'):
            records = transition['nativeMirror']['cases'][name]['records']
            case = selections / name
            case.mkdir(parents=True)
            for index, stage in ((0, 'initial'), (2, 'selected')):
                (case / stage).write_bytes(bytes.fromhex(records[index]['plain']))
        oversized = Path(d) / 'over5K'
        oversized.write_bytes(bytes.fromhex(transition['nativeMirror']['cases']['over5K']['records'][0]['plain']))
        for name in ('headless', 'headlessCombined'):
            headless = Path(d) / name
            headless.write_bytes(bytes.fromhex(transition['nativeMirror']['cases'][name]['records'][0]['plain']))
            subprocess.run([exe, fixtures / entry['path'], offer, answer, selections, headless, oversized, *composites], check=True)


if __name__ == '__main__':
    main()
