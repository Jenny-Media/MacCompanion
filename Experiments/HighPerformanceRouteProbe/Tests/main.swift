import Foundation

struct Fixture: Decodable {
    struct Admission: Decodable {
        let forwarded, pinned, channelOpen, permitted: Bool
    }
    let macAuthenticationAdmission: [Admission]
    struct DirectAdmission: Decodable {
        let name: String
        let verifiedSSH, samePeer, hasReference, matchingKey, active, allow: Bool
    }
    let directKeyAdmission: [DirectAdmission]
    struct Case: Decodable {
        let name: String
        let flags: [Bool]
        let route: Bool
    }
    let fields: [String]
    let cases: [Case]
    struct Rate: Decodable {
        let name: String
        let elapsedMS: Int
        let totals, drops: [Int]
        let expected: Double?
    }
    struct Light: Decodable {
        let rgba: [UInt8]
        let lit: Bool?
    }
    let rendererSamples: [Rate]
    let lightSamples: [Light]
    struct Login: Decodable {
        let name: String
        let verifiedDirect, active, matchingBinding, fieldsValid, allowed: Bool
    }
    struct Observation: Decodable {
        let name: String
        let ms, writes: [Int]
        let frames: [UInt64]
        let ready: [Bool]
        let light: [Bool?]
        let freshSamples: [Bool]?
        let rechecks, recovered: Int?
        let displayObserverExpected: [String]?
        let expected: [String]
    }
    let savedLoginAdmission: [Login]
    let automatedObservation: [Observation]
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let manifest = try JSONSerialization.jsonObject(
    with: Data(contentsOf: folder.appendingPathComponent("manifest.json"))) as! [String: Any]
let entries = manifest["fixtures"] as! [[String: Any]]
let path = entries.first { $0["kind"] as? String == "experiment.iosHPRoute.v1" }!["path"] as! String
let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: folder.appendingPathComponent(path)))
precondition(fixture.fields == ["forwarded", "pinned", "controlBytesBothWays", "authenticated",
                                "protectedConfiguration", "videoSRTP", "decoded", "completeFrame",
                                "udpSocket", "receivedDatagram"])
for item in fixture.cases {
    let f = item.flags
    let proof = Proof(forwarded: f[0], pinned: f[1], controlIn: f[2] ? 1 : 0, controlOut: f[2] ? 1 : 0,
                      authenticated: f[3], protectedRecord: f[4], configurationSent: f[4],
                      udpSockets: f[8] ? 1 : 0, udpReceived: f[9] ? 1 : 0,
                      videoSRTP: f[5] ? 1 : 0, decoded: f[6] ? 1 : 0, completeFrames: f[7] ? 1 : 0)
    precondition(proof.routeProved == item.route, item.name)
    if item.route {
        for field in [\Proof.controlIn, \Proof.controlOut] {
            var bad = proof
            bad[keyPath: field] = 0
            precondition(!bad.routeProved)
        }
        for field in [\Proof.protectedRecord, \Proof.configurationSent] {
            var bad = proof
            bad[keyPath: field] = false
            precondition(!bad.routeProved)
        }
    }
}
print("Passed \(fixture.cases.count) indexed route cases and separate control direction and protection checks")
for row in fixture.macAuthenticationAdmission {
    var trial = Proof(forwarded: row.forwarded, macAuthentication: true, pinned: row.pinned)
    precondition(trial.allowsMacAuthentication(channelOpen: row.channelOpen) == row.permitted)
    trial.macAuthentication = false
    precondition(!trial.allowsMacAuthentication(channelOpen: row.channelOpen))
}
precondition(Proof.fitsMacField(String(repeating: "a", count: 63)))
precondition(!Proof.fitsMacField(String(repeating: "é", count: 32)))
precondition(!Proof.fitsMacField("a\0b") && !Proof.fitsMacField(""))
print("Passed \(fixture.macAuthenticationAdmission.count) SSH-only admission cases and field bounds")
for row in fixture.directKeyAdmission {
    var trial = Proof(macAuthentication: true, pinned: row.verifiedSSH, referenceReceived: row.hasReference,
                      authenticated: true, protectedRecord: true, configurationSent: true,
                      udpSockets: 2, udpReceived: 10, videoSRTP: 9, decoded: 2, completeFrames: 1,
                      sshChannelsClosed: true)
    precondition(!trial.canPresent)
    let candidate = row.matchingKey ? Data([1]) : Data([2])
    let result = trial.acceptsDirectKey(active: row.active, expectedPeer: "expected",
                                        peer: row.samePeer ? "expected" : "other",
                                        reference: row.hasReference ? Data([1]) : Data(), presented: candidate)
    precondition(result == row.allow, row.name)
    trial.directKeyMatched = result
    precondition(trial.canPresent == row.allow && !trial.routeProved)
    if result {
        precondition(!trial.acceptsDirectKey(active: true, expectedPeer: "expected", peer: "expected",
                                              reference: candidate, presented: candidate))
        trial.sshChannelsClosed = false
        precondition(!trial.canPresent)
    }
}
print("Passed \(fixture.directKeyAdmission.count) direct key cases and one-use admission checks")
for row in fixture.rendererSamples {
    precondition(DisplaySample.rate(elapsedMS: row.elapsedMS, totals: row.totals,
                                    drops: row.drops) == row.expected, row.name)
}
for row in fixture.lightSamples {
    precondition(DisplaySample.lit(row.rgba) == row.lit)
}
print("Passed \(fixture.rendererSamples.count) renderer intervals and \(fixture.lightSamples.count) light checks")
for row in fixture.savedLoginAdmission {
    let login = ProbeLogin(account: "test", password: row.fieldsValid ? "example" : "", binding: Data([1]))
    precondition(login.permitsUse(verifiedDirect: row.verifiedDirect, active: row.active,
                                  binding: row.matchingBinding ? Data([1]) : Data([2])) == row.allowed, row.name)
}
#if HP_ROUTE_DISPLAY_OBSERVATION
let runs = fixture.automatedObservation.filter { $0.rechecks == nil || $0.displayObserverExpected != nil }
precondition(runs.count == 10)
#else
let runs = fixture.automatedObservation
precondition(runs.count == 19)
#endif
for row in runs {
#if HP_ROUTE_DISPLAY_OBSERVATION
    let expected = row.displayObserverExpected ?? row.expected
    let counts = (0, 0)
#else
    let expected = row.expected
    let counts = (row.rechecks ?? 0, row.recovered ?? 0)
#endif
    var observation = AutomatedObservation()
    for i in row.ms.indices {
        let action = observation.step(ms: row.ms[i], ready: row.ready[i], light: row.light[i],
                                      frames: row.frames[i], writes: row.writes[i],
                                      freshSample: row.freshSamples?[i] ?? true)
        precondition(action.rawValue == expected[i], row.name)
    }
    precondition(observation.rechecks == counts.0 && observation.recovered == counts.1, row.name)
    precondition(observation.step(ms: 62000, ready: true, light: true, frames: 9, writes: 2, freshSample: true) == .stop)
}
var batch = Proof(macAuthentication: true, pinned: true, referenceReceived: true, directKeyMatched: true,
                  authenticated: true, protectedRecord: true, configurationSent: true, udpSockets: 2,
                  udpReceived: 2, videoSRTP: 2, decoded: 2, completeFrames: 2, balanced: true,
                  videoSeconds: 60, sshChannelsClosed: true, stage: "Observation finished",
                  layerAttached: true, layerReady: true, playbackFailed: false, litDecoded: 1,
                  litComposed: 1, automatedRun: 1, writtenMoves: 2, udpReleased: true)
precondition(batch.canRemember && !batch.mayContinueBatch)
for key in [\Proof.pinned, \Proof.referenceReceived, \Proof.directKeyMatched, \Proof.authenticated, \Proof.protectedRecord] {
    var denied = batch
    denied[keyPath: key] = false
    precondition(!denied.canRemember)
    denied.ended = true
    precondition(!denied.mayContinueBatch)
}
batch.ended = true
precondition(!batch.canRemember && batch.mayContinueBatch)
batch.lightRechecks = 1
precondition(!batch.mayContinueBatch)
batch.lightRecoveries = 0
precondition(!batch.mayContinueBatch)
batch.lightRecoveries = 1
precondition(batch.mayContinueBatch)
for run in [0, 1, 2, 3, 4] {
    batch.automatedRun = run
    precondition(batch.mayContinueBatch == (1...2).contains(run))
}
batch.automatedRun = 2
batch.udpReleased = false
precondition(!batch.mayContinueBatch)
batch.udpReleased = true
batch.stage = "Interrupted"
precondition(!batch.mayContinueBatch)
print("Passed \(fixture.savedLoginAdmission.count) login gates, \(runs.count) automated runs and batch limits")
for prefix in ["Unknown server message type: ", "Unsupported framebuffer encoding ", "media socket failed: ", ""] {
    let label = Proof.protocolStop(prefix + "untrusted-text", after: "RFB handshake complete")
    precondition(!label.contains("untrusted-text"))
}
precondition(Proof.protocolStop("The Mac did not negotiate protected media control", after: "Handshake")
             == "Protected media control unavailable")
print("Passed fixed-label diagnostics and raw error exclusion")

#if HP_ROUTE_DISPLAY_OBSERVATION
struct DisplayFixture: Decodable {
    struct Rules: Decodable {
        struct Route: Decodable {
            let direct, pinned, reference, matched, closed, include: Bool
        }
        let build, eventLimit: Int
        let events, expected, lifecycle: [ProbeDisplayEvent]
        let rejected: [String: ProbeDisplayEvent]
        let profiles: [Route]
    }
    struct Record: Decodable {
        let plain: String
        var bytes: Data {
            let hex = Array(plain.utf8)
            precondition(hex.count.isMultiple(of: 2))
            return Data(stride(from: 0, to: hex.count, by: 2).map {
                UInt8(String(decoding: hex[$0..<($0 + 2)], as: UTF8.self), radix: 16)!
            })
        }
    }
    struct Transport: Decodable {
        struct Transition: Decodable {
            let before, after: [Record]
            let rejected: [String: Record]
        }
        let displayTransition: Transition
    }
    let displayObservation: Rules
    let iosTransportQA: Transport
}

let observations = try JSONDecoder().decode(DisplayFixture.self,
    from: Data(contentsOf: folder.appendingPathComponent(path)))
let rules = observations.displayObservation
let records = observations.iosTransportQA.displayTransition
precondition(rules.events == ProbeDisplayEvent.allCases && rules.eventLimit == ProbeDisplaySequence.limit)
precondition(Set(records.rejected.keys) == Set(rules.rejected.keys))
let offer = records.after[1].bytes
let answer = records.after[2].bytes
let physical = records.before[0].bytes
let virtual = records.after[0].bytes
func observeLayout(_ record: Data, on sequence: ProbeDisplaySequence) {
    sequence.display(record.dropFirst(16), canonical: ProbeDisplaySequence.displayEnvelope(record),
                     width: 2560, height: 1600)
}
func initialDisplay() -> ProbeDisplaySequence {
    let sequence = ProbeDisplaySequence()
    sequence.controlKey(replacing: false)
    sequence.controlCounter(unexpected: false)
    sequence.media(offer, kind: 1)
    sequence.configuration(tiles: 1)
    observeLayout(physical, on: sequence)
    sequence.media(records.before[1].bytes, kind: 2)
    sequence.newVideoSource(first: true, awaitingAnswer: false, videoSocket: true)
    sequence.command()
    return sequence
}
let sequence = initialDisplay()
observeLayout(virtual, on: sequence)
sequence.media(offer, kind: 1)
sequence.configuration(tiles: 1)
sequence.media(answer, kind: 2)
sequence.newVideoSource(first: true, awaitingAnswer: false, videoSocket: true)
precondition(sequence.snapshot() == rules.expected)
for (name, record) in records.rejected {
    let trial = initialDisplay()
    if name == "earlyOffer" { trial.media(record.bytes, kind: 1) }
    else if name == "earlyAnswer" { trial.media(record.bytes, kind: 2) }
    else { observeLayout(record.bytes, on: trial) }
    precondition(trial.snapshot().last == rules.rejected[name], name)
}
let cycle = ProbeDisplaySequence()
cycle.controlCounter(unexpected: true)
cycle.controlKey(replacing: true)
cycle.previousControl()
cycle.duplicateOffer()
cycle.configuration(tiles: 4)
cycle.newVideoSource(first: true, awaitingAnswer: true, videoSocket: false)
cycle.newVideoSource(first: false, awaitingAnswer: false, videoSocket: true)
cycle.configuration(tiles: 3)
precondition(cycle.snapshot() == rules.lifecycle)

// All truncated prefixes and nonzero Data offsets must remain bounded.
for record in [offer, answer, physical, virtual] {
    for n in 0..<record.count {
        let trial = ProbeDisplaySequence()
        let slice = (Data([1]) + record.prefix(n)).dropFirst()
        trial.media(slice, kind: 1)
        trial.media(slice, kind: 2)
        observeLayout(slice, on: trial)
        precondition(trial.snapshot() == [.offerShape, .answerShape, .displayEnvelope])
    }
}
let relative = ProbeDisplaySequence()
relative.command()
observeLayout(virtual, on: relative)
precondition(relative.snapshot().last == .displayWithoutBaseline)
var changedID = physical
changedID[changedID.count - 37] ^= 1
observeLayout(changedID, on: relative)
precondition(relative.snapshot().last == .displayID)
var changedPorts = offer
changedPorts.swapAt(27, 33)
relative.media(offer, kind: 1)
relative.media(changedPorts, kind: 1)
precondition(relative.snapshot().suffix(2) == [.portChange, .offer])
for _ in 0..<(rules.eventLimit * 2) { relative.command() }
let full = relative.snapshot(retire: true)
precondition(full.count == rules.eventLimit && full.last == .overflow)
let frozen = sequence.snapshot(retire: true)
sequence.media(answer, kind: 2)
sequence.newVideoSource(first: true, awaitingAnswer: false, videoSocket: true)
sequence.command()
precondition(sequence.snapshot() == frozen)
for route in rules.profiles {
    var report = Proof(forwarded: !route.direct, macAuthentication: true, pinned: route.pinned,
        referenceReceived: route.reference, directKeyMatched: route.matched, sshChannelsClosed: route.closed)
    report.observe(sequence)
    let encoded = try JSONEncoder().encode(report)
    let restored = try JSONDecoder().decode(Proof.self, from: encoded)
    precondition(restored.displayEvents == (route.include ? rules.expected : nil))
    precondition(restored.observationBuild == (route.include ? rules.build : nil))
    precondition(!restored.canPresent && !restored.canRemember && !restored.mayContinueBatch)
}
for (stage, expected) in [("Interrupted", false), ("Observation finished", true)] {
    var trial = batch
    trial.stage = stage
    precondition(trial.mayContinueBatch == expected)
    trial.observe(relative)
    precondition(trial.mayContinueBatch == expected)
}
print("Passed display observations, \(records.rejected.count) variations, truncation, privacy and retirement")
#endif
