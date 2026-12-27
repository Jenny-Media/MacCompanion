# Automatic High Performance readiness

The [Xcode Cloud archive](xcode-cloud.md) uses the High Performance App Store
configuration. Standard remains the development default and rollback. The
[conditional route contract](../spec/capability-protocol/v0/ios-high-performance.md)
starts with no admitted configurations. Key and engine choices must be made
again on each new launch. No changes to the macOS handoff, legacy grants or
production login store are part of the experiment.

## App Store release candidate

Use the [managed device build](build-cache-workflow.md) with freshly generated
OpenSSL symbols. The [archive builder](../scripts/prepare_vnc_internal_testflight.py)
requires the exact device evidence run, a fresh output path, version and build
number, distribution team and certificate, and the app and widget profiles.
Choose one explicit mode for the optimized, signed Release configuration.

- `--app-store-transport <verified engine directory>` uses the same automatic
  local Wi-Fi selection, protected session and Standard fallback as the internal
  trial. Only the [pinned library, notice and package lock](../spec/dependency-policy/v0/ios-app-store.json)
  are admitted. The separate `MACCOMPANION_APP_STORE_HP` flag excludes the
  trial, beta and Debug selectors. The shared decoder and protected transport
  compilation flags select the same modules tested internally.
- `--app-store-standard` builds the rollback client. It checks the generated
  project and signed archive symbols for absence of the renderer and engine.
  Use a fresh build number if distributing a rollback.

The [shared adapter and iOS patch](../Native/Dependencies/HighPerformance)
are native dependency inputs. The offline package uses the same adapter.
The release package checks it against the native source before applying the
pinned patch and comparing the whole generated dependency to the release pin.
The probe application and tests stay outside the archive.

All signed archives require matching OpenSSL source symbols. Verify
`archive-report.json`, the archive and `AppStoreUpload.plist` before a
separately authorized upload. An App Store candidate can be tested internally
without submitting it for review. Customer release still requires signoff.
The default local development project remains Standard. The original
`--high-performance-transport` option still produces Internal Only builds.

| Phase | Evidence and outstanding checks |
|---|---|
| 1 | [Physical record](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md) documents the loopback destination for forwarded control and the feasibility of a verified direct connection. |
| 1B | Open. Two visible consecutive direct sessions, recovered display and speakers, cursor motion, then an early stop. One later sequence stopped on missing protected negotiation. Require three consecutive complete runs, cancellation, interruption, resize, occupied and locked desktops, an alternate active user, moving content, Standard comparison, physical iPad, another macOS version and private VPN. |
| 2 | Conditional profiles and 143 indexed policy decisions, 23 size cases and nine frame coverage cases exercised in hosted QA. Independent control, SRTP and SRTCP calculations and [synthetic login through video acceptance](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#separate-offline-transport-candidate) passed. Require independent review of the proprietary exchange and key lifetime, integrated SSH binding and physical validation. |
| 3 | The Standard-only ownership refactor and hosted tests cover a key query followed by a new Standard child and concurrent Files transfer. Production High Performance remains disabled. |
| 4 | The [gated control stream](../Native/HighPerformance/DesktopControlStream.swift) shares the SSH owner’s numeric peer. Local TCP tests covered both address families and one-time login submission. The [integrated QA build](#integrated-transport-qa) verified a synthetic SSH key query, protected control and UDP video through viewer composition for one and four sources. Require independent review, a verified live layout and source map, real presentation and bounded teardown before admission. |
| 5 | [Hosted handoff](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#startup-handoff-on-the-same-ssh-parent) reached Standard after a Standard-only reply, direct TCP refusal, busy media port, complete UDP silence, verified audio without video, confirmed alternative size or unavailable first decoder. A pending Files read survived teardown. The [development coordinator](#development-coordinator) verified complete Standard pixels and input after capability refusal, TCP refusal and silent UDP. Require actual device and host behavior, display restoration, paired timings and end-to-end product handoff. Shipping remains Standard. |
| 6 | The shared iOS viewer has a Standard implementation and a [development session with protected input](#protected-viewer-input). Adaptive virtual sizes match the pinned engine. Require live video, input and cursor integration, all launch routes and controls, interruption, recovery, Files and host restoration on devices. |
| 7 | [Local rollback checks](#release-measurements-and-rollback) cover the Standard configuration. Physical network, performance, energy, host cleanup and rollback on existing installations remain open. Require final stable validation, sequential phone, iPad and Duo coverage, device builds, dependency, cloud, privacy and compliance review. External distribution requires separate authorization. |

## Mac Companion device trial

The signed development trial uses Virtual Display and Mirror Mac Screen.
Build 243 adds iPad to the iPhone trial. It considers the selected Mac
on the device's local Wi-Fi link. Both devices support the three fixed
sizes and Device Landscape. Device Portrait is available on iPhone.
Rotating an iPad refits the viewport without changing the Mac's desktop.
The device presets use the nearest compatible dimensions for the
protected request while retaining the original viewport for Standard.
Missing required viewport data or an unsupported size selects Standard.
From **My Macs**, the Mac's menu has a **Virtual Display** action
independent of a tap shortcut that may explicitly request Mirror.
Use **Connection Details** to read the active engine once the first
desktop is visible. Confirm motion, deliberate pointer input and normal
disconnect. Check the Mac's display, speakers and local usability again.
Virtual Display can blank the Mac. The app has no automatic pointer
movement, brightness threshold, run timer or stored probe login.

The [device policy](../Native/HighPerformance/DesktopDeviceTrial.swift)
is shared by the signed Debug trial and an opt-in internal TestFlight build.
For the latter, give [the archive builder](../scripts/prepare_vnc_internal_testflight.py)
the current managed device evidence, both distribution profiles, signing
identity and `--high-performance-transport` pointing to the verified candidate.
It checks the pinned library, license, matching app symbols and signatures.
The app uses `MACCOMPANION_INTERNAL_HP_BETA` without Debug diagnostics.
Only use the generated `InternalOnlyUpload.plist` for an authorized upload.
Xcode Cloud uses the separate production selector for its archive.

For local development the
[device builder](../scripts/verify_high_performance_device.py) defaults
to an unsigned QA target with a different identifier. For an authorized
in-place test, add both `--transport` and `--device-trial` to the
managed device check. The latter takes a private, external JSON file.
Supply only `team`, `version` and `build` as strings. The marketing version
accepts two or three numeric components, including `1.2` and `1.2.0`.
The builder rejects address, name and key lists. Keep the file and generated project outside
Git. Neither command installs an app. Verify signatures, extension,
provisioning, app identifiers, Keychain groups and pinned package inputs
before any authorized installation.

Build 206 restricted even a hostname to the probe's original IPv4 peer.
Build 207 allowed the designated name to use the SSH peer on the current
Wi-Fi link. Starting with build 208, the app uses the selected Mac's
normal SSH verification, including first-use approval. Every connection
requires a fresh successful check for that Mac on the live SSH parent.
No test hostname, address, fingerprint or prior eligibility result is an
input to selection. The app checks both ends of the SSH socket against
the Wi-Fi interface and prefix. It preserves the IPv6 scope. It neither
resolves the name again nor substitutes a preferred numeric address.

The direct socket must reach the exact peer used by SSH. A new forwarded
child supplies the Screen Sharing key for this attempt. A changed key,
loss of the selected path during startup or failed authentication stops
the attempt. The [post-237 development changes](#recovery-after-build-237)
allow one verified startup fallback and one protected foreground return
under different conditions. Trackpad, custom-port and
unsupported route requests continue to use Standard.

Build 240 adds [native mirroring](../spec/capability-protocol/v0/ios-high-performance.md#mirroring-the-physical-desktop-in-development)
to the iPhone development trial. Only a fresh Mirror intent can bind the
original capture. It never sends a virtual display request. The first
protected layout determines the native pixel size, independently of
the saved virtual preset. Trackpad retains its Standard connection.
Live hardware checks still need to confirm that the monitor stays lit,
the local speakers keep working, input aligns at different scales and
switching back releases the previous desktop.

The [trial rule tests](../Experiments/HighPerformanceRouteProbe/Tests/DeviceTrialRules.swift)
cover 59 indexed decisions including both device families, all presets,
scoped IPv6, changed addresses, mismatched interfaces and per-attempt proof. The device
builder rejected ten malformed configurations. Run the checks with a
scratch directory in `$W` and stable Xcode.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcrun swiftc -parse-as-library -D MACCOMPANION_TRIAL_RULE_TESTS \
  -import-objc-header Native/VNC/CompanionVNCDesktopSize.h \
  Native/HighPerformance/DesktopDeviceTrial.swift \
  Experiments/HighPerformanceRouteProbe/Tests/DeviceTrialRules.swift \
  -o "$W/trial-rules"
"$W/trial-rules" spec/fixtures
```

On 12 December the iPhone reported Mac Companion 1.1.5 build 206 after
an in-place development update from build 205. The signed app and
widget retained their bundle identifiers and declared Keychain groups.
Stable Xcode 27.2 validation and both the Standard and signed device
builds passed. The development app launched after device unlock.

The first two observed starts reached Standard. SSH was ready in
476 and 516 ms. The coordinator used the original forwarded child at
493 and 530 ms and finished at 5.256 and 2.227 seconds. Neither start
reported a High Performance selection or fallback. These timings are
unpaired. They do not measure High Performance latency, identify the
ineligible condition or establish Mac cleanup. The release configuration
stays on Standard.

The iPhone then installed and opened the signed 1.1.5 build 207.
Both the Standard control build and the signed trial passed their
dependency and binary checks. Repository validation passed on stable
Xcode 27.2 for this revision.
Its first start reported the preset exclusion. SSH was ready at 892 ms,
the existing forwarded child entered Standard at 908 ms and startup
finished at 6.246 seconds. The operator confirmed Standard. A preset
exclusion precedes the LAN and name checks, so this run cannot establish
which address family the hostname selected or whether media works.

In 1.1.5 build 208 the first launch used Standard because the requested
size was outside the Balanced-only trial. SSH was ready at 511 ms and
Standard started at 609 ms. Two more launches selected High Performance
on IPv6. SSH was ready at 617 and 470 ms. Selection occurred at 629 and
481 ms and both attempts ended before the reference query completed,
at 810 and 518 ms. Neither attempted a Standard fallback. The screen
incorrectly reported a Remote Login failure.

A read-only type 33 check through existing trusted SSH confirmed that
the mini returned version `00 01` and a 294-byte DER SubjectPublicKeyInfo
with a final zero outside the DER. No Screen Sharing login was sent.
The old parser required `01 00` and bare PKCS#1. Either difference would
have stopped that build. The old timing counters cannot distinguish
all failures at the same stage.

Build 209 uses the [same encoding check](../Native/HighPerformance/DesktopRSAEnvelope.swift)
in the SSH and direct readers. It compares the original DER, including
the SPKI wrapper. It also distinguishes key setup failure from SSH login
failure and removes the Balanced-only restriction. Stable Xcode built
the Standard control and signed development app. Both app and widget
signatures, identifiers, provisioned device and Keychain groups were
checked before the in-place update. The phone reported 209 and launched
the app. Two High Performance attempts using the saved hostname
selected the connected IPv6 peer and matched the full Screen Sharing
key. Both stopped before a confirmed initial capture. Neither started
Standard. A separate interrupted start had no route selection.

| Elapsed time from connection action | First attempt | Second attempt |
| --- | ---: | ---: |
| SSH ready | 296 ms | 759 ms |
| Reference channel closed | 773 ms | 834 ms |
| Direct key matched | 821 ms | 882 ms |
| Desktop login accepted | 1,255 ms | 1,451 ms |
| Protected control verified | 1,436 ms | 1,609 ms |
| UDP sockets ready | 1,440 ms | 1,616 ms |
| Stopped | 1,451 ms | 1,984 ms |

The operator saw “Screen sharing ended before desktop ready.” The UDP
milestone confirms socket setup only. It does not prove reception, frame
presentation or remote cleanup. The first attempt ended 11 ms after
socket setup and the second after 368 ms, both before the media timeout.

Build 210 adds a fixed rejection category to the iOS QA transport. Only
the device trial prints it. The record contains no packet values, keys,
credentials, screen data or endpoint details. The same signed development
app and widget passed verification, updated in place and launched.
The first attempt reported a display ID rejection eight milliseconds
after opening UDP. The second stopped after login, before protected
control confirmation. Stable Xcode repository validation passed on retry
after the first run exhausted disk space.

**Build 211** ignores both Mac display ID fields. A single complete,
authenticated physical layout can precede the requested virtual layout
even when the header names All Displays, the record has a different ID,
or macOS reuses an ID. The viewer has a local slot for its single
display. Input and release still require the current viewer, protected
stream and video source. The Standard monitor picker is unchanged.

The signed app and widget passed verification and the phone launched
the in-place update. All three attempts selected the LAN IPv6 route,
matched the Screen Sharing key and completed desktop login. Two reached
UDP readiness and stopped during protected record processing 401 ms
and 135 ms later. One stopped after login before control confirmation.
None reported a confirmed initial capture or a Standard fallback.
The operator reported that Screen Sharing ended before the desktop was
ready. Physical video, pointer control and host restoration remain open.

The build 211 diagnostic reset its current step during error unwinding.
Its generic record category does not establish a cryptographic failure.
An isolated test of the loop reproduced that result for cursor, viewer,
display and framebuffer handler errors. Resetting the step at the start
of the next read distinguished all four failures, a subsequent read
failure and a specific display rejection. Build 212 contains only this
diagnostic change relative to 211. It does not fix the transport failure.
The managed Standard build, signed diagnostic app and widget, package
integrity tests, 142 indexed fixtures and full stable Xcode validation
passed. The latest validation rerun reclaimed idle compiler output
between stages after a prior run exhausted disk space. Build 212 was
checked locally. The iPhone updated directly from 211 to 213.

**Build 213** fixed Reconnect for a failed protected startup. The viewer
kept the stopped video owner for diagnostics. The display switch guard
then required a live owner to approve a manual retry, and the wake path
could only resume a paused owner. The viewer now starts a fresh connection
for an explicit retry of the same failed preset on a stopped session.
Live changes still require confirmation. Automatic fallback is unchanged.

The hosted button test closed the synthetic peer after login and UDP
setup. Before the fix two taps started zero further attempts. After the
fix two taps started exactly one new attempt. Two SSH authentications
and key queries led to one presented High Performance desktop with input
enabled. The operator confirmed that tapping Reconnect in the iPhone app
also retried. All four observed starts matched the key and accepted login.
Two stopped before control confirmation. The others stopped in the
media exchange 477 and 45 ms after opening UDP, before initial capture.
These counters do not identify the actual header values.

**Build 214** separates validation of the fixed port offer from the
answer layout, following the reference receiver. Only an authenticated
answer in the right sequence can use the two declared stream slots.
An offline parser test exercises both generations with five synthetic
prefixes and rejects 18 malformed or out-of-order cases. It also retains
the display tests below. On the iPhone four of six starts stopped at the
answer length check after verified control and UDP setup. Two ended
sooner, after login. No desktop was presented.

**Build 215** tested whether the two counters underreported the size
of an answer containing extra metadata. The verified phone attempt
still stopped at the lower-bound check, 330 ms after UDP setup. The
sum plus the header exceeded the actual reply. This rules out a simple
suffix as the cause. Neither these checks nor the development console
recorded lengths, packets or screen contents.

The 215 simulator rerun includes the narrower Reconnect change. An
initial implementation invoked a separate resume method for all display
restarts and skipped the existing override in three display tests. Only
a stopped protected retry now uses that method. Ordinary restarts
continue through the original entry point. The rerun passed all 66 SSH
and 142 display tests on the existing iPhone 17 simulator.

**Build 216** keeps the authenticated outer record and the pending
negotiation checks. It uses the two offer counters as presence indicators
and checks the inner binary plist envelopes independently. The local
parser accepted 200 synthetic combinations across both generations and
rejected 27 invalid cases. The focused hosted tests passed on the
existing iPhone 17 (7), iPad Pro 13-inch M5 (5) and iPhone Duo (5)
simulators in sequence. Stable Xcode repository validation, the
142-fixture check and the signed app and widget checks passed.

The iPhone launched the in-place update. One protected session passed
the SSH and desktop key checks, desktop login and control confirmation,
then rejected the first expected answer envelope 351 ms after opening
UDP. The label covers the envelope location, signature and trailer.
It cannot distinguish them or establish an audio playback failure.
Another protected start stopped after login before control confirmation.
No protected desktop was presented. The exact Mac reply is unknown.

The working probe recognizes an answer relative to the first binary
plist marker. Build 216 also required its first envelope
to start at a fixed offset. In a local comparison the probe recognized
a synthetic longer header that the integrated parser refused. Both
recognized the original and the changed offer counters, and neither
recognized a truncated record. This demonstrates a difference between
the implementations. It does not establish which header the Mac sent.

One separate Standard start passed the on-link IPv6 and SSH checks but
had no eligible layout. The operator reported a device-dependent virtual
preset on another Mac. That is consistent with the size preflight.
Another Standard start had no fresh virtual request. These cases precede
the High Performance key query. The counters omit hostnames, dimensions
and account details. The build has no fixed hostname, address or host
key. The operator separately reported a failed Balanced connection,
then Connecting and another failure after tapping Reconnect. The
anonymous events cannot tie either failure to a particular Mac. Balanced
already fits the codec, so size alignment cannot explain that failure.

**Build 217** adapts the two device presets before the protected request.
The hosted viewer verified separate protected and Standard dimensions
for the same viewport and input at the last pixel. With two forced
disconnects during media startup, each manual retry made one new
connection and a fresh key query. Both retired pairs of UDP readers
exited before retry. The third synthetic launch presented the desktop.

The integrated parser now calls the reference answer recognizer on the
same authenticated record before checking both envelopes. In the local
comparison both accepted the original, changed counters and longer
header. Both rejected the truncated record. The expanded parser tests
passed 400 synthetic combinations and rejected 31 invalid exchanges.
The hosted regression passed 149 tests on iPhone 17 followed by six
focused tests each on iPad Pro 13-inch M5 and iPhone Duo. The signed
trial and widget passed signature, identifier and Keychain checks.

The operator confirmed the same startup error after the iPhone updated
in place. Both attempts selected the local IPv6 route, matched the key
and completed desktop login. One began UDP setup at 2.010 seconds and
stopped at 2.908 seconds with the first marker present but the header
check unsatisfied. The other stopped 12 ms after login before control
confirmation. Neither produced a desktop or a Standard handoff. No
packet data, credentials or screen contents were collected by the
diagnostic console.

**Build 218** corrects a remaining difference. A complete answer with
the first marker at body offset 18 and both leading words equal to 2
passes the probe's recognition check. Build 217 rejected this synthetic
case before consulting that check. The gated parser now requires the
reference tag to lie entirely in the body and permits offset 18 only
with that tag. It records a distinct rejection for a misplaced tag.
The reference and integrated code agreed on seven comparison cases.
Both generations passed 440 valid cases and rejected 195 invalid ones.

A separate offline comparison used the transport source saved alongside
each signed app. With the indexed first answer, set the first word to 2,
remove the last two header bytes and correct the rectangle length. Keep
the two inner envelopes and counters unchanged. That single synthetic
reply reproduced the recorded rejection category at the media stage in
every affected build. The earlier transport stops remain unexplained.

| Build | iPhone after UDP setup | Same synthetic compact reply |
|---|---|---|
| 213 | `exchangeType` | `exchangeType` |
| 214 and 215 | `answerLengths` | `answerLengths` |
| 216 | `answerAudio` | `answerAudio` |
| 217 | `answerHeader` | `answerHeader` |
| 218 | Both exchanges completed | Accepted |

This comparison cannot establish which variant a physical Mac sent.
The build 218 app and widget passed signing and identity checks. The
app's generated transport source matched the offline parser byte for
byte. Full repository validation passed with stable Xcode 27.2, along
with 142 indexed fixtures and 15 offline probe tests. The phone verified
the in-place update from 217. After a manual attempt the operator saw
an error and confirmed that the mini's screen had returned to normal.

Two subsequent instrumented starts reached protected video. The phone
stayed on the login screen. Times are seconds since each attempt began.

| Stage | First | Second |
|---|---:|---:|
| Screen Sharing key matched | 1.036 | 1.127 |
| Desktop accepted | 1.807 | 1.406 |
| UDP ready | 1.947 | 1.443 |
| Initial capture under cover | 2.595 | 1.661 |
| Replacement display confirmed | 5.193 | 3.846 |
| Authenticated replacement video delivered to the decoder | 5.271 | 4.017 |
| Attempt ended | 13.015 | 12.075 |

Neither attempt delivered a complete decoded update to the viewer before
the presentation deadline. Neither granted input or fell back to Standard.
These timings identify where progress stopped. They do not establish
which HEVC packets the Mac sent or whether VideoToolbox produced output.

**Build 219** changes the handoff from the authenticated replacement
stream to the decoder. The previous tests sent a synthetic packet to
announce the source, waited for the receiver to attach and only then
sent the first picture. Starting with the picture's parameter sets
instead reproduced zero decoded frames and a timeout on the iPhone 17
simulator with the 218 parser. The original control case still passed.

The development transport now keeps up to 2 MiB or 2,048 ordered packets
while the receiver attaches, starting only after the replacement answer
and verified source binding. It drains once to the matching decoder.
The initial physical capture never enters this queue. The same synthetic
picture decoded once after the change. Replacing the viewer blocked
delivery. Release selection remains disabled.

The first-picture, queue-limit and adaptive feedback tests passed in
sequence on the existing iPhone 17, iPad Pro 13-inch M5 and iPhone Duo
simulators. Three additional iPhone 17 tests passed for Reconnect,
protected input and decoder handoff with Files. The generated device
transport matched the tested source. The signed app and widget passed
identifier, signature, provisioning and Keychain checks. The phone
confirmed an in-place update to 219 and launch. On retirement the
development console distinguishes a decoder waiting for a submission,
a submitted picture and decoder output, without collecting video or
identifiers. Stable Xcode 27.2 passed full repository validation. The
142 indexed fixtures, independent examples, 15 offline checks and
control parser cases passed.

The operator reported failure after signing in. The instrumented 219
attempt matched the key at 903 ms, accepted desktop login at 1,565 ms
and opened both UDP sockets by 1,702 ms. Covered capture began at
2,145 ms. The session confirmed the replacement at 5,242 ms and
delivered authenticated video at 5,372 ms. The decoder reported output
but no complete update reached the viewer. The attempt ended at
12,567 ms with no input or Standard handoff. The trial did not yet
distinguish a missing time tag from a rejected buffer.

**Build 220** shares one native pixel format check between the
assembler and the Core Image compositor. In a local Metal test, all
17 indexed color formats reproduced a synthetic red patch. The 219
assembler rejected 12 of them, including full-range 4:4:4 and lossless
variants. The new assembler accepted all 17 and rejected the grayscale
control. This reproduces a way for decoded frames to be discarded.
The original phone event does not identify a specific pixel format.
The trial now distinguishes missing tags, binding, dimensions, format,
assembly and completed updates using only fixed stage labels.

The iPhone 17 simulator rejected allocation of a lossless surface
with `kCVReturnInvalidPixelFormat`. The hosted color test now queries
Core Video for compressed format availability before allocation. It
requires all nine uncompressed color cases and the grayscale rejection
on every destination. Each supported color case passes through the
update assembler and the app's compositor, with a red pixel read back
from the resulting image. The Mac test above exercised all eight
compressed formats as well.

The viewer and protected display transition suites passed sequentially
on the existing iPhone 17, iPad Pro 13-inch M5 and iPhone Duo simulators
(12 each). Reconnect after a protected startup closes also passed on
iPhone 17. The signed app and widget passed identity, profile, signature
and Keychain group checks. The phone confirmed the in-place update
from 219 and launched 220. The Standard binary remained separate.

The operator reported another failure. Of four recorded starts, one
parsed the key and ended before the reference-closed milestone. The
other three matched the key, completed the desktop handshake and then
ended 26, 11 and 12 ms later. No start reached verified control, UDP
or the decoder. The generic transport category in this build includes
both peer closure and some local protocol errors. The color change
still needs confirmation on a physical device. Full stable Xcode
validation passed.

**Build 221** addresses a possible timing issue before protected
control. The previous app awaited four separate writes after ServerInit.
In particular, the Mac could receive the viewer configuration while
the app was suspended before the request for encryption. The gated
client now submits one buffer, retaining the same messages and order.
TCP can still split the stream. The client still rejects video setup
without protected control, including an early encoding 1010 message.
The trial distinguishes this event, an invalid key offer, a closed
connection, timeouts and other error categories without error text.

The simulator counted four writes in each of the four cases completing
ServerInit before the change. The same iPhone 17 test observed one
write in all four afterward. One of those cases presents the first
indexed video setup payload before protection. It produced the expected
early media rejection, with no media socket or further login. The
ordering is a test case and a possible explanation for the early stops.
The old phone trace cannot identify what the Mac sent.

All 14 focused checks passed on each existing iPhone 17, iPad Pro
13-inch M5 and iPhone Duo simulator. These cover the handshake,
display transition, Reconnect, frame assembly and viewer. The 15
offline package tests, control and layout cases and 142 indexed
fixtures passed. Full repository validation passed on stable Xcode
27.2. The signed app and widget passed profile, identifier,
signature and Keychain checks. The generated iOS transport matched
the tested package. The first device check ended before installation
because the paired phone was unreachable.

After Xcode reconnected, the in-place update from 220 to 221 and launch
were verified. The operator confirmed High Performance on the iPhone.
A later connection failed and worked on retry. Switching between
landscape and portrait then showed the generic desktop startup error.
There was no stage trace for those attempts.

The device trial cannot confirm physical display restoration. Even a
successful protected release therefore stopped a confirmed size change
before the next connection. The earlier hosted tests provided a positive
restoration signal. Using the actual phone policy reproduced the stop for
both target orientations. **Build 222** handles a confirmed virtual size
change as a continuation of the virtual desktop request, with a new
verified connection after clean release. It also distinguishes a stop
before reconnect from failures during protected setup, display negotiation,
video delivery, decoding and presentation. This does not explain a
separate intermittent failure when opening a new desktop.

The seven focused tests passed on each existing iPhone 17, iPad Pro
13-inch M5 and iPhone Duo simulator. The phone tests exercised both
directions with synthetic desktops. They checked release of both old
media sockets before the new connection, fresh SSH and Screen Sharing
key checks, the new geometry, presentation and pointer mapping. A further
iPhone 17 run used the size menu to request portrait and the rotation
shortcut to request landscape from a portrait desktop. It confirmed
that simulated rotation alone left the desktop active before confirmation.
The suite also covers startup failure reporting, Reconnect and switching or
recovering with Files. Stable Xcode 27.2 validation, 142 indexed fixtures,
15 offline tests and the control and layout checks passed.

The phone confirmed installation over 221 and launch. The first recorded
High Performance connection matched the key at 1,108 ms, verified control
at 2,068 ms, opened UDP at 2,075 ms, confirmed the display at 5,502 ms
and presented a complete picture at 5,668 ms. This trace alone cannot
verify a second connection or physical display recovery.

The operator subsequently reported **Display change stopped** and two
arrows. The trailing arrow matched the larger cursor configured on the
Mac. Stage 123 places the stop before the next connection. Build 222
could not distinguish which retirement check failed.

**Build 223** addresses a reproducible cause. In the iPhone 17 test, a
delayed packet from the covered capture arrived after the stream keys
changed. The receiver discarded it. After successful presentation of the
new picture, both confirmed size changes still stopped because retirement
required zero rejected packets over the entire media generation.

The protected transport now records the rejection count when it first
authenticates the virtual video source. For a confirmed virtual size
change from a presented trial desktop only, require the count to remain
unchanged from that point through protected wake. Other paths still
require zero. Repeating the test allowed both switches. Injecting the
delayed packet during wake instead prevented the second login, released
the original sockets and kept the saved size. This demonstrates a cause
of stage 123, without establishing the packet history of the phone.
Stages 131 through 135 distinguish display ownership, rejected media,
control state, wake and shutdown. The viewer retains stage 123 for
other eligibility or intent changes.

The trial requests one Mac-rendered pointer throughout the session.
The viewer keeps its input coordinates and hides the added arrow. Pointer
motion now follows the video latency and the Mac controls the rendered
cursor size. Standard retains its separate cursor. The signed app and
widget passed profile, signature and Keychain checks. Installation over
222 and launch were confirmed.

All seven focused checks passed on each of the existing iPhone 17,
iPhone Duo and 11-inch iPad Pro M5 simulators. The 13-inch simulator
was in use. Seven additional iPhone 17 tests passed for reconnect,
input, gestures, display changes and recovery with Files, decoder and
geometry handling. All 84 transport sources in the signed device build
matched the tested package. The 142 indexed fixtures, offline package,
layout and exchange checks and full stable Xcode 27.2 validation passed.
The initial phone console window contained no connection stages.
The operator later reported **Display change stopped (stage 135)**.
The cursor was not checked. This stage follows the wake write and its
settle interval but precedes the replacement connection. It is distinct
from the packet rejection covered by stage 132.

**Build 224** covers a Mac that replies while the current display is
closing. On the existing iPhone 17 simulator, the 223 transport produced
stage 135 for four valid replies to the protected wake. These were the
current virtual layout, the current port announcement, both together
and a fragmented layout. Earlier tests used a silent peer. The phone's
stage does not identify which reply, if any, the live Mac sent.

The disconnect flag blocked normal media processing before the wake
message was sent. The live layout parser therefore rejected even an
unchanged report, and the negotiation parser treated a repeated port
announcement as another offer. During an explicitly confirmed virtual
resize, the receiver now validates a repeat of the confirmed virtual
layout or the last verified port announcement as a shutdown reply only.
Neither reopens media, restarts the timer, changes the saved size or
proves physical display recovery. Other shutdown paths retain their
previous rules. Stage numbers appear in the development error title.
Stages 136–141 distinguish a conflicting layout, unexpected media setup,
unverified control data, partial message, interrupted connection and a
change to the protected session.

The hosted wake test passed all nine cases on the existing iPhone 17,
13-inch iPad Pro M5 and iPhone Duo simulators. Each matching reply led
to a single new connection. A conflicting layout, changed port,
unexpected answer, bad record or truncated message stopped the switch
without a new login. Eight focused tests passed per destination, including
rotation, Reconnect, Standard and High Performance cursor presentation,
adaptive feedback and failure details.
Five additional iPhone 17 tests passed for handshake ordering, decoder
and layout changes, switching and recovery with Files. The 142 indexed
fixtures, 15 offline checks and full stable Xcode 27.2 validation passed.

The signed iPhone app and its widget passed identifier, signature,
provisioning and Keychain checks. All 84 Swift transport sources matched
the tested offline package. The in-place update from 223 and launch
were verified. The operator saw one arrow and confirmed a live desktop
in the new orientation after switching. The filtered console recorded
four consecutive High Performance presentations, each with fresh SSH,
matching Screen Sharing key, protected control and UDP. First presentation
occurred at 5,636, 6,292, 5,560 and 4,447 ms respectively. None switched
to Standard. Timings are per connection, not end-to-end switch durations.
The counters do not identify each requested orientation or record the
Mac's reply contents. Physical display and speaker recovery after final
disconnect were not reported in this run.

**Builds 225 and 226** share the same iOS controls for both engines. A
device-size rotation suggestion expires after three seconds. The close
button dismisses it immediately. A desktop touch dismisses it and keeps
the original gesture. Changing the Mac's desktop still requires confirmation.
After a pinch, a cropped view offers **Fit**. Only that button captures
touches in the visibility badge. Fit restores the local viewport without
resizing the Mac or opening a connection.

**Session → Connection Details** shows the active engine when ready,
the display mode, resolution, in-use address, SSH verification and ports.
The sheet closes on interruption. Through build 227, **Copy Summary** omitted
addresses and names. Starting in 228, an explicit copy includes the Mac name,
configured addresses, the connected IP when known and the submitted username.
Passwords, key material, tokens and free-form errors remain excluded.
For a failed attempt, expand Connection Details on the recovery screen
to copy its numeric stage and locally defined reason. Editing the login clears the previous failure.
The 226 layout puts both ports in one row and keeps the copy action visible
while scrolling. The simulator captures use synthetic sessions.

For 226, the Standard-only iPhone 17 run passed 32 checks. The build
with High Performance passed 38 checks per destination on the existing
iPhone 17, iPad Pro 13-inch M5 and iPhone Duo simulators. The rotation
checks apply to phones. The signed build matched the tested package.
Full stable Xcode 27.2 validation, the in-place iPhone update and launch
passed. These checks do not establish live user acceptance of the controls.

The [layout check](../Experiments/HighPerformanceRouteProbe/Tests/check_display_selection.py)
compiles the generated iOS parser with synthetic session state. It passed
36 combinations of missing, changed, reused and conflicting IDs, including
changed repeat reports. All ten invalid geometry, phase and session
cases stopped. The same check covers repeated port announcements during
Mirror and Virtual Display sessions, 440 valid media answers and 195
rejected exchanges. Run against the verified iOS QA package directory.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  python3 -B Experiments/HighPerformanceRouteProbe/Tests/check_display_selection.py "$W/HPTransportQA"
```

The [offline key checks](../Experiments/HighPerformanceRouteProbe/Tests/PublicKeyReplyRules.swift)
used ephemeral RSA keys. Both indexed formats passed. Thirteen malformed
or weak replies and two mismatches failed, including the same key
encoded differently. The one-use comparison rejected reuse. The IPv6
loopback control test exercised the physical reply format with a synthetic
key through both readers. It expected rejection of its synthetic login.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcrun swiftc -parse-as-library -D HP_ROUTE_ENGINE_QA \
  Native/HighPerformance/DesktopRSAEnvelope.swift \
  Native/HighPerformance/ScreenSharingKeyQuery.swift \
  Experiments/HighPerformanceRouteProbe/Tests/PublicKeyReplyRules.swift \
  -o "$W/key-replies"
"$W/key-replies" spec/fixtures
```

### First picture on a fresh Virtual Display connection

Stage 130 records a complete decode without a confirmed viewer reveal.
The stage alone cannot identify the cause. Hosted tests reproduced two
stalls with a static desktop and injected presentation receipts. A skipped
drawable or a receipt while the window was hidden could leave no work
pending when the viewer became visible.

The development client reserves its Metal renderer before consuming the
verified Standard channel. A local allocation failure keeps that channel
and the original Standard display request. Once video is underway, a
covered viewer can redraw its latest complete picture up to ten times
within the original presentation budget. It must still get a fresh positive
drawable receipt and reveal the current surface before accepting input.
The trial records submission, deferred reveal and redraw milestones.
No presentation timeout authorizes another login or an engine change.

In one local build 229 iPhone launch, the first complete decode arrived
at 4,460 ms, submission at 4,461 ms and confirmed presentation at 4,542 ms.
This connection used High Performance without a redraw or Standard fallback.
It demonstrates the normal presentation path. The skipped and hidden
picture recovery cases still rely on simulated receipts.

### Saved address and connection recovery in build 230

In build 230, a failed lookup with multiple addresses advanced to the next saved
address in order. The 16-second overall budget reserves time for later
addresses. A single configured .local name can retry a temporary lookup
failure or no answer once within the original lookup budget. Neither path
retries a login. The chosen socket supplies the SSH peer and the address
used by the client. Failed Connection Details and Copy Summary distinguish
tried addresses from those the dialer never reached.

A repeated equal Wi-Fi path observation no longer cancels a launch.
A changed path before selection leaves the verified Standard channel
available. After selection, a path change stops startup. Once the desktop
has opened, a path update alone leaves healthy bound streams running.
A confirmed virtual resize requires the same eligible path through release.
Stage 142 distinguishes a disconnect after presentation from a startup
failure even after the viewer has cleared the retired surface.

Stable Xcode 27.2 validation passed. The Standard-only iPhone simulator
passed 40 tests. The transport QA build passed 83 tests each on iPhone 17,
iPad Pro 13-inch M5 and iPhone Duo. The Duo count uses the rerun with a
verified package cache. Three additional runs of six focused tests on
iPhone 17 passed. They covered saved address fallback, presentation,
coordinator launch, path changes, Reconnect and confirmed virtual resize.
The signed build matched the tested transport package. These 307 executions
used controlled peers and simulated presentation receipts. Physical-device
acceptance remains outstanding.

### Live macOS guest follow-up after build 230

An iPhone 17 simulator hosted the viewer and coordinator against a single
host-only Tahoe guest with built-in Remote Login and Screen Sharing. The
host key was pinned out of band. The harness supplied eligibility for the
test network and exercised the viewer's actions directly. It did not
exercise physical Wi-Fi selection or the My Macs navigation stack.

On the original Standard path, none of five live orientation switches
produced the requested desktop. Immediate reconnection could recover
the prior size. Waiting sixteen seconds for retirement allowed both
directions but took about nineteen seconds per change. The first message
29 had limited each axis to the starting mode. The revised descriptor
advertises the supported per-axis limits independently of the single
active mode. The six-million-pixel limit still applies to every mode.
This change is specific to Standard.

With the revised descriptor all eight switches completed on the same
connections in 1.63–1.74 seconds from the simulated switch action to
verified geometry and fresh pixels. Viewer captures confirmed both
orientations. Four launches with an unresolvable first name reached the
second saved address and skipped the third. Three of those launches
held a candidate UDP port busy. All three kept the untouched Standard
channel before the key query. A bind conflict after the preflight still
requires normal cleanup. Stage 143 identifies that conflict when no
Standard desktop started. Three further launches with the renderer
unavailable reached Standard and restored Fit from a cropped view.

Two protected launches also reached the second address, verified the
Screen Sharing key and decoded 266 and 402 complete updates respectively.
The captures showed the desktop and the guest lock screen. Simulator
Metal cannot supply the required presentation receipt. Both attempts
ended at stage 130 without enabling input. This evidence covers transport
and decoding only. First presentation, intermittent disconnects and
High Performance rotation still require physical-device testing.

### Read-only simulator preview and connection stress

The protected hosted test bundle can show the current complete picture
on a labeled, read-only overlay. In an isolated viewer test, retain a
`SimulatorVideoPreview(frame: .zero)`, call
`preview.observe(owner.startup, in: viewer)` after installing the
protected session, and call `preview.stop()` in teardown. Use a fresh
observer per attempt. The test must own the complete-update observer.
The overlay reuses the validated tile compositor. It allows one render
and one pending picture, samples at most 15 times per second, and clears
on deactivation, surface retirement or loss of the viewer. It cannot
supply a presentation receipt, change a deadline, save a login or grant
input. The normal presentation timeout still ends a long preview.
The preview is absent from the app and all physical-device builds.

On the host-only Tahoe guest, 44 of 50 fresh starts showed a preview
with the previous setup order. All six failures received media setup
before the protected control exchange completed (stage 124). Moving
the protection request just ahead of viewer information still produced
two early offers. That experiment also included 25 failures before layout
confirmation (stage 127). One timed out. The remaining 24 began on run
27, in the same second as a WindowServer crash report on the guest. The
guest was locked when inspected afterward. The timing does not establish
what caused the crash. The guest had no further WindowServer crash reports
at the end of this test session.

The gated transport now requests full protection first in the same
single write, before advertising encodings. The key comparison, verified
control requirement and rejection of early offers are unchanged. With
the guest unlocked, all 50 fresh starts showed a preview, alternating
25 landscape and 25 portrait requests. Time from starting the connection
to the first preview was 2.39 s median, 2.52 s p95 and 3.29 s maximum.
Each attempt ended after a short preview. These are startup results on
one guest, with no evidence of sustained device rendering or live
High Performance rotation.

With a missing first address and a locally occupied media port, Standard
reached the second address and handled 30 consecutive orientation
switches on one session. The shortcut was available for every switch.
The displayed image matched the received frame at the new dimensions
each time (median 1.75 s, maximum 1.78 s). Native UI automation also
opened Virtual Display from My Macs using a saved QA login, backgrounded
the app and returned to a visible desktop. Quick Connect reached the
guest lock screen. Both UI journeys used Standard.

Opening a new Mirror viewer immediately after closing a Standard virtual
desktop failed on this guest. A protected start also encountered an
existing virtual layout before requesting its own. A new viewer for the
same saved Mac now honors the remaining part of the existing 16-second
release interval when it needs the physical layout. Another saved entry
with the same independently pinned SSH identity and Screen Sharing port
also waits for the remaining time. The protected local cache stores
expirations under the record ID and a separate digest of the verified
service identity. A match can only add a wait. Each entry still needs its
own trust and login checks. Ordinary Standard
virtual reuse and starts following a protected session do not set up
another wait. Only the outgoing session's observed layout counts. A draft
virtual preset on a departing Mirror session must not trigger a wait.
In the final repeat, Mirror opened in 15.14 s and the protected preview
after a separate Standard virtual session and address fallback appeared
in 18.96 s. A fresh start without that wait took 2.39 s. Two further live
rotations completed while a Files read loop used the same SSH parent.
Inactivity cleared the preview. After a separate deliberate
stage 130 timeout, two taps on Reconnect produced one new verified start
and a second read-only preview.

In a temporary simulator build, delaying each UDP receiver by 450 ms
still delivered the preview. Restricting both socket receive buffers
prevented media delivery. At 12.31 s the app reported stage 144, kept
input off and did not start Standard because display restoration could
not be confirmed. The artificial socket settings are absent from the
final build. A preflight port conflict and an unavailable renderer both
reached Standard on the guest. The post-login handoff with confirmed
restoration is covered by the controlled peer tests. The later
[recovery trials](#recovery-after-build-237) repeated this fault.

### Quiet control after a portrait switch

The iPhone operator reported a visible portrait desktop followed by an
error on build 231. No console trace was available for that occurrence.
The hosted phone test with a controlled peer reproduced a disconnect
by holding the replacement open for eleven seconds after its first
presentation. The incoming TCP read expired on the ten-second operation
budget even though a High Performance desktop uses UDP for video.

Build 232 treats waiting for the next control record as idle only on a
presented, verified replacement with no partial message. The parser
identifies the boundary and the viewer confirms presentation. Either
event can arrive first. The extended test kept the original portrait
surface active and the peer received the following input. Setup, partial
records and blocked writes remain bounded.

After an in-place update to build 232 on the iPhone 18 Pro Max, the
operator switched from landscape to portrait, waited 30 seconds without
input and confirmed that the desktop remained connected and the pointer
moved. This is one successful device check. It does not identify the
original termination with certainty or establish long-session reliability.

### Rotation with the native keyboard open

On the iPhone 17 simulator, the build 232 viewer passed six ordinary
rotations with the software keyboard open. A controlled layout sequence
reproduced the missing suggestion. The first landscape pass still had
the taller keyboard frame. It dismissed the suggestion before either
button fit, and the later keyboard update had no new orientation to
trigger it again.

The shared viewer in build 233 defers a suggestion for up to three
seconds when space is temporarily unavailable. The three-second visible
timer starts once the switch and dismiss buttons fit. Layout changes
cannot extend that timer or override dismissal. The controlled sequence
and six native keyboard rotations passed in the simulator. The keyboard
kept focus and the tests sent no resize without confirmation.

### Local discovery and Standard startup in build 234

A build 233 iPhone report showed both addresses tried and an SSH peer on
the fallback route. The app records that peer after verification and
forwarding. Stage 102 alone cannot distinguish missing layout, mismatched
dimensions and a slow first image. It also cannot explain why the local
route failed. The following reproductions used synthetic data.

The shared dialer now gives the preferred `.local` hostname one retry
after a quick temporary or no-name lookup failure, even with a fallback
saved. The 300 ms pause and retry share the original lookup budget. The
dialer never repeats a lookup after receiving answers and never switches
addresses following a successful TCP connection. The SSH trust and local
Wi-Fi requirements for High Performance are unchanged.

On iPhone 17 Simulator the old Standard viewer returned stage 102 after
eight seconds despite fresh partial coverage during Virtual Display
startup. Build 234 lets this source image progress for up to twenty
seconds while waiting for layout. A single probe pixel alone still times
out after eight seconds. Duplicate pixels cannot reset the idle timer.
The existing deadlines for a confirmed virtual layout and resize remain.
The error card and Copy Summary use the current session's counters to
identify the missing step without copying the counters or any pixels.

In a hosted test the preferred loopback endpoint failed. The second
endpoint sent distinct rows for 8.5 seconds before its physical display
layout. The viewer held input, requested one virtual display, then
presented the complete 2048 × 1280 desktop over one SSH login and one
forward. This exercises Standard. Device discovery and the user's network
conditions require separate confirmation.

### Preferred local address and route diagnostics in build 235

Build 234 could show both addresses as tried without explaining why the
preferred route failed. With fallbacks saved, the first `.local` name
now gets up to five seconds for lookup and four seconds shared between
the permitted IPv4 and IPv6 answers. The sixteen-second total reserves
time for later addresses. A successful TCP connection ends address
selection. SSH host verification is still required on every connection.

Connection Details and Copy Summary show the outcome and elapsed time
for each attempted address. The time covers lookup through TCP setup.
SSH verification and desktop startup have separate status indicators.
Each new attempt clears the previous results.

On iPhone 17 Simulator, two fresh High Performance connections to the
signed-in macOS guest used its preferred local name in 115 ms and 33 ms.
Both decoded and painted video in the read-only simulator preview, one
landscape and one portrait. With a missing local name and High Performance
unavailable, lookup timed out in 5,004 ms. The saved fallback opened a
verified Standard desktop. The summary included both results, and the
desktop stayed live through portrait and back to landscape. The host-only
test network does not reproduce a physical iPhone's Wi-Fi or VPN routing.

### Recovery after build 237

These changes are in the development trial. The shipping app remains on
Standard. See the [replacement rules](../spec/capability-protocol/v0/ios-high-performance.md#evidence-for-a-replacement-in-the-device-trial).
Before presentation the coordinator can replace an unavailable stream
once on the same SSH connection. It checks the original request and
viewport again, joins media and input shutdown, and requires a fresh
virtual layout and complete Standard picture before enabling input.
An authentication error, uncertain cleanup or a picture that fails to
appear after decoding still stops the attempt.

The initial silence window starts when UDP is ready and ends on authenticated
capture. The old twelve-second window could outlast the ten-second control
read. Build 238 used 1.5 seconds. Build 243 shortened that window to
as little as one second based on the SSH reference exchange. A Mac can
answer the key query quickly while video capture is still starting.
The device trial now allows three seconds for both Virtual Display and
Mirror. Authenticated video advances startup immediately. If no media
arrives, the verified Standard handoff can take 1.5 to 2 seconds longer
to begin.

On an iPhone 17 Pro Max connected through a test relay to a macOS guest,
losing the opening video burst left several seconds without another video
packet. The staged trial now allows five extra seconds once if authenticated
audio has already arrived at the initial cutoff. This gives audio-only
startup a maximum of eight seconds. Total silence gets no extension.
The separate ten-second presentation budget is unchanged.
Dropping 12 packets from the first Virtual Display picture also reproduced
stage 129. While waiting for the first complete decode, the receiver can
request a fresh keyframe up to three times, 900 ms apart.

After that first decode, a video gap starts a separate check on the
current display. If three or more new submissions produce no decoder
output over 350 ms, the app releases held input and asks for a fresh
reference picture. While stalled it can retry after 700 ms and then
1400 ms. After a final 2100 ms without output the session ends through
normal recovery. A quiet desktop or a renderer falling behind a working
decoder does not trigger those requests. Input remains blocked until
the current viewer presents a newer complete picture. A resize or
disconnect cancels the old display's recovery work.

The guest also ignored pointer movement just after establishing Mirror.
Keep the cover in place for two seconds from media setup, overlapping
decoding, and recheck the current presentation before enabling input.
Do not delay Virtual Display or replay early input. Verify these timings
on additional physical Macs and unrelayed networks before release.

The iPhone 17 simulator and signed-in, host-only macOS guest produced
the following results.

* Fifty consecutive read-only High Performance starts alternated between
  Balanced and Device Portrait. All fifty painted a preview. Median first
  preview was 2.391 s, p95 was 2.548 s and the maximum was 3.405 s.
  All 49 checks between attempts found the previous viewer, coordinator,
  preview and session released. These were fresh starts, with input locked.
* A missing first host and a busy media port led to a working Standard
  desktop on the second address. All 16 subsequent orientation switches
  matched the framebuffer with Files reads on the same SSH connection.
  Median switch time was 1.715 s and the maximum was 1.779 s.
* An injected decoder creation failure exposed a repeated authenticated
  layout during display release. At that point the receiver accepted a repeat of the
  active layout and ports during the verified wake exchange. It
  rejects a changed layout. A fresh capture identifier no longer prevents
  matching the requested size. Both retests reached Standard, in 7.321 s
  and 20.679 s, including a previous display retirement wait on the latter.
* Two starts with temporary 450 ms receiver delays painted protected
  previews. Two more with initial UDP delivery suppressed reached a ready
  Standard desktop in 4.446 s with a working preferred address and
  9.478 s with an unavailable preferred address.
  Each used one SSH connection and a single fallback. Fault injection
  and the guest driver are excluded from the app and checked-in sources.
* On the unmodified network path, a missing first address led to a
  protected preview on the second address. Inactivity cleared the
  preview and kept input off. After an intentional presentation timeout,
  two rapid Reconnect taps started exactly one replacement and delivered
  a new preview.

In an earlier signed-out guest check, the initial display flags were
unrecognized. The client stopped at stage 127 without a downgrade.
Standard Mirror could show the login screen. The successful protected
runs above used a signed-in account.

Stable Xcode 27.2 passed repository validation, 41 offline device
eligibility checks and both unsigned generic iPhone SDK builds. The
following selected simulator runs used the final package. Each row
counts test executions, including shared regressions across destinations.

| Simulator | Profile | Passed | Skipped | Failed |
|---|---|---:|---:|---:|
| iPhone 17 | Standard | 154 | 0 | 0 |
| iPhone 17 | Protected transport | 190 | 0 | 0 |
| 13-inch iPad Pro M5 | Protected transport | 173 | 0 | 0 |
| iPhone Duo | Protected transport | 172 | 1 | 0 |

The native keyboard rotation case passed on iPhone 17. Duo accepted
focus but did not display the software keyboard, including on a focused
rerun. The controlled keyboard rotation case passed there. All three
protected runs exercised the trial replacement policy, including changed
keys, interrupted Trackpad confirmation and foreground return. The
controlled viewer tests simulate presentation receipts.

These VM checks do not establish physical presentation, protected input,
speaker recovery or whether a real display has lit up. Confirm those on
hardware along with interruption timing and active protected rotation.

### Physical iPhone recovery checks

On 18 December 2026 the [isolated stress viewer](../Experiments/DesktopStress/README.md)
ran on a USB-connected iPhone 17 Pro Max. A Wi-Fi relay connected the
phone to a signed-in macOS VM and applied the scheduled packet changes.
The two groups from seed 255 took 2 hours 29 minutes, including one
separate control launch. Every scheduled case passed on its first run.

| Exercise | Passed | What the test checked |
| --- | ---: | --- |
| Disconnect and recovery | 150/150 | 25 cancellations, 25 cold opens and 100 timed reopens after Standard Virtual Display, split equally between the original record and another record for the same Mac |
| Video packet impairment | 150/150 | 15 sessions each for four packet delays, one reordered burst, a 12-packet loss, a two-second pause and three spaced loss rates |

The guest confirmed all 1,250 pointer responses across 400 scheduled
launches. All 45 spaced-loss sessions recovered. The longest interval
from a refresh request to a new presentation was 2.31 seconds. No pointer
motion was sent during those intervals. Both SSH and Screen Sharing
connections closed and the guest returned to its original layout.

* **Stage 130.** If the viewer still has no confirmed presentation on
  its third covered redraw, it replaces the Metal layer once after GPU
  work drains. The cover and input restrictions remain until a real
  presentation. All 30 surfaces that reached a third redraw showed live
  video. A separate test withholding usable receipts on the first layer
  passed 40/40 times.
* **Stage 146.** If the Mac sends no desktop header bytes for 1.5 seconds
  after login, the app can open one short-lived connection to the same
  verified endpoint. It sends no application data and discards the greeting.
  Only the original connection can supply the header. In three separate
  controlled tests the relay released the held header when it saw this
  second connection. Partial headers needed no extra connection. A
  permanently silent peer still timed out. No spontaneous stall recurred
  in the two groups, so recovery from a real macOS stall remains unconfirmed.

The two groups exercised repeated short sessions. Continuous one-hour
and eight-hour sessions and direct testing against a physical Mac remain
separate checks.

### Live media announcements after a size change in build 238

On the iPhone the second High Performance desktop opened, then stage 142
followed an `offerSequence` rejection about four seconds later. The log
does not contain the offer body. The client could not distinguish a
repeat of the current ports from a request to negotiate different ones.

On the iPhone 17 simulator, the pre-fix client completed 14 ordinary
switches against the host-only Mac, including eight holds of at least
12.5 seconds. It did not spontaneously reproduce the phone failure.
One separate experiment sent an extra SetEncodings request during the
live session. The guest returned to login with a new WindowServer crash
report and the viewer rejected display flags. That is a different failure.
The experiment was removed and the guest was signed back in.

With a controlled peer the same pre-fix viewer stopped at stage 142
after switching from Balanced to More Space in three cases. These were
a repeat after four seconds, a fragmented repeat and a repeat following
a matching layout. Each offer arrived in a fresh authenticated record.
The receiver now consumes an exact repeat on the active display without
changing the decoder, sockets or saved size. A different offer body
reports `changedOffer`. Release checks remain separate.

The fixed client completed 20 consecutive menu switches on the restored
guest, once in each direction for every pair of Larger Text, Balanced,
More Space, Device Landscape and Device Portrait. All stayed in High
Performance and matched the selected size. Median time from confirmation
to the first simulated presentation was 3.862 s and the maximum was
4.041 s. Every switch produced more complete pictures and presentation
callbacks between 4.1 and 8.1 seconds after the desktop opened.

The temporary guest driver used real control, UDP and decoding, with
simulated presentation callbacks and no remote input. It is excluded
from the app. The controlled test also checks a subsequent authenticated
cursor update, picture and input. Confirm visible video and pointer
response on the iPhone. Whether the phone saw identical settings or a
different announcement remains unknown.

### Build 243 simulator and guest checks

The iPhone 17 and 13-inch iPad Pro M5 simulators connected sequentially
to a signed-in macOS 26.6.2 guest on a host-only network. The guest
tests supply LAN eligibility. The indexed device tests separately check
eligibility, including rejection of unsupported hardware, changed paths
and unverified hosts.

| Fresh read-only previews | Correct size | Median first picture | Longest |
|---|---:|---:|---:|
| iPhone Virtual Display, five presets | 10/10 | 2.419 s | 3.085 s |
| iPad Virtual Display, four presets | 12/12 | 2.392 s | 3.348 s |
| iPad Mirror, native size | 12/12 | 0.840 s | 1.506 s |

The read-only preview showed decoded frames with input disabled. All 31
checks between starts found the previous session, viewer, coordinator
and preview released. Separate interactive checks used simulated
presentation callbacks on complete decoded frames. The Mac ran the real
Screen Sharing session. The simulator cannot confirm physical presentation.

* Five iPhone and four iPad size changes each kept the new desktop
  open for at least eight seconds. The iPhone also held Mirror, Virtual
  Display and Mirror again for 15 seconds each.
* Requesting landscape from inside the hosted test left the iPad scene
  in portrait. A separate UI test rotated the simulator itself six times
  per session. One Virtual Display session and three Mirror sessions
  kept a single High Performance connection across all six rotations.
  The viewer bounds followed the device. The Mac stayed at 2560 × 1600.
* On both devices a missing first address reached the next saved address.
  A busy UDP port or failed initial decoder brought up Standard. Inactivity
  removed the preview. After a forced presentation timeout, two rapid
  Reconnect taps started one replacement and delivered a fresh preview.
* With the preferred address unavailable and a busy UDP port, the phone
  completed four more rotations on Standard. A concurrent Files read
  continued across each change. The guest's original display size was
  first observed again 13.6 seconds after this batch.

**Open issue with Mirror startup.** In a separate iPad UI run SSH
connected, but protected setup ended at stage 146 before UDP readiness.
The trial did not downgrade after an ambiguous handshake. The counters
available on that run cannot distinguish the underlying causes. Two
subsequent instrumented sessions and the twelve fresh previews above
passed. Earlier UI runs missed the initial or final status label. They
are inconclusive and excluded from the successful rotations. Repeat
fresh Mirror starts and switches after Standard on physical devices.

For the network comparison an isolated simulator build delayed receiver
setup or restricted the receive buffer. All six delayed starts kept High
Performance. All six starts with silent UDP opened Standard on the same
verified SSH parent. The test used one fixed-window control, one adaptive
run and one adaptive run with a missing preferred address per simulator.
Each cell below measures UDP readiness to the start of Standard. It
excludes DNS, SSH login and drawing the Standard desktop.

| Simulator | Previous window | Adaptive window | Adaptive on second address |
|---|---:|---:|---:|
| iPhone | 1.508 s | 1.020 s | 1.013 s |
| iPad | 1.505 s | 1.015 s | 1.021 s |

With a working preferred address, the adaptive runs reached a usable
Standard desktop in about 5.1 seconds. A missing preferred address added
about five seconds. Some delayed High Performance starts immediately
following Standard took 17–18 seconds including the guest's display
retirement interval. Keep this separate from the silence deadline.
The sample sizes establish behavior on this guest only.

Before and after each batch, the test compared the guest's display
geometry, default audio output availability, volume and mute state.
Virtual Display muted the guest during a live check. Each completed
batch returned to the original display and audio settings. A virtual
machine cannot verify light from a monitor or sound from a speaker.
Check both on hardware, including after cancellation, switching,
background return and disconnect.

### Mirror startup after build 245

Build 245 stopped at stage 127 on a two-monitor desktop. The Mac reported
an 8144 × 2134 desktop and a display information size of 164 bytes. The
app did not record which check failed. Offline, its parser rejected both
the existing signed-coordinate catalogue and a synthetic two-display
layout with a 32-byte extension. These are separate reproductions using
indexed fixtures. The live message contents remain unknown.

For a valid composite desktop, expect **Standard** over the existing
verified SSH connection after protected setup and retirement. The app
keeps both monitors in place. Check one fresh Mirror connection with a
monitor to the left of the main display, then check the display picker,
pointer alignment and disconnect. Repeat with a supported single monitor
to confirm **High Performance** remains available. Physical checks are
pending. If setup stops, Connection Details now distinguishes layout
format (147), dimensions (148), session state (149) and media answer
(150). Other unconfirmed layouts still use 127.

### Two-monitor startup after build 246

On a Mac with two monitors, Virtual Display stopped at stage 147.
Build 246 accepted the physical catalogue only for Mirror. Its parser
rejected all three valid wide test profiles with `displayCount` when the
goal was Virtual Display. Both modes now validate the same initial
physical layout. Virtual Display keeps the composite hidden and waits
for a separate, single-screen virtual confirmation and new video.

Mirror also stopped before presenting a desktop. Service events showed
another connection arriving while the previous viewer was disconnecting.
The precise cause on hardware remains unconfirmed. A synthetic peer that
refuses a replacement during the first 750 ms reproduced an early handoff.
Only a verified Mirror geometry fallback now waits one second after local
teardown. It rechecks the original request before opening Standard on
the same SSH connection. If the Mac closes that channel before the
greeting or just after the version exchange, the app waits one more second
before a second attempt and two more before a final attempt. This gives
the Mac up to four seconds of deliberate waiting. Actual connection time
also includes setup and retirement. No login is repeated.

The hosted regression uses an 8144 × 2134 two-monitor catalogue, a
complete Standard picture and busy windows of 0.75, 1.5, 3 and 10 seconds.
It also exercises cancellation, route changes, partial or malformed
greetings, a partial security offer, login rejection, forwarding denial
and a silent peer. The
Virtual Display test continues three encrypted physical layouts through
four initial sources, one virtual request and a decoded replacement.
On hardware, test both modes with the two monitors attached. Check
High Performance for Virtual Display and Standard for Mirror, then check
pointer alignment and restoration after disconnect.

### Isolated Mirror experiments following build 247

The client used a temporary simulator-only copy of the transport and a
host-only macOS 26.6.2 guest. The signed-in, single-screen baseline
decoded 58 complete updates and painted 13 in the read-only preview at
2560 × 1600. The experiments retained SSH verification and protected media.
Preview counts establish picture delivery only. They are not frame rates
or evidence of presentation on a physical device.

| Question | Observation | Decision |
|---|---|---|
| Can the server halve the stream? | An RFB SetScale divisor of two during startup produced a 0 × 0 layout and stage 149. After first video, the same request left 2560 × 1600 and 5120 × 2880 streams at their original sizes during the observation window. | This request did not demonstrate independent downscaling. Keep the current fallback. |
| Can the client select one monitor? | The guest had a 2560 × 1600 main display and a 1280 × 800 secondary display. The initial combined extent was 3840 × 1600. Allowing up to two seconds for a SetDisplay reply revealed a changed extent with both records still present. The current layout checks rejected it at stage 148. | A read-only test limited to this exact guest layout painted 15 frames at the main display's size when selecting it. The secondary request reported 1280 × 800 but delivered 99 buffers at 2560 × 1600, even with a fresh keyframe request. The receiver rejected them at stage 129. Verify screen identity, mapping and transitions before allowing input. |
| Can the decoder exceed 4K? | Requesting one source and raising the area limit to 5120 × 2880 in the isolated copy produced 34 decoded updates and 14 preview paints on the iPhone simulator and 23 updates and 14 paints on the iPad simulator. The original transport opened Standard on the same 5K guest. | Keep the existing limits until physical devices have passed sustained decoding, memory, thermal, latency and recovery checks. |

### Native 5K and automatic primary selection after build 247

Mirror Mac Screen now requests a single video stream. A supported monitor
can use up to 5120 pixels per side and 5120 × 2880 pixels in total, in
either orientation. The app leaves the Mac's resolution alone. Virtual
Display keeps its existing budget.

For multiple displays, the Mac reports the primary at point origin (0, 0).
The client selects it once per session. The reply still contains all
monitor rectangles, which caused the previous stage 148 failure when the
smaller stream size was used to check their bounds. The client now checks
the catalogue against the original desktop and uses the confirmed primary
size for video and input. It never remembers a monitor identifier.

Unsupported sizes, ambiguous primary selection and an unanswered selection
after 500 ms use the existing Standard startup handoff if the protected
session can retire cleanly. A conflicting reply or broken authentication
stops the connection. The app never changes engines on a presented desktop.

The hosted simulator connected to the host-only macOS guest through the
verified Mirror path. Each start required a decoded picture painted at
the exact native size. The second monitor was 1280 × 800.

| Guest display setup | iPhone 18 Pro Max | 13-inch iPad Pro M5 |
| --- | ---: | ---: |
| 2560 × 1600 primary and second monitor | 5/5 | 3/3 |
| 5120 × 2880 alone | 4/4 | 4/4 |
| 5120 × 2880 primary and second monitor | 4/4 | 4/4 |

At 5120 × 3200, each simulator also completed three automatic Standard
handoffs. All six checks observed the High Performance attempt, a live
Standard session and a 5120 × 3200 framebuffer. An earlier harness check
expected a metrics summary before it was available and was excluded.

These are short startup and reconnect checks. The read-only simulator
preview does not authorize input. Physical acceptance still needs sustained
5K playback, hardware decode and memory checks, pointer alignment at the
edges of the primary, and recovery after disconnect. High Performance
still has one physical source and no server-side downscaling.

### Monitor selection in Mirror

Display → Monitor shows the confirmed physical arrangement. The main display
can use High Performance. Secondary and All Displays require a confirmed
reconnect to Standard. Standard keeps the entire desktop available so the
viewer can change the crop without reconnecting. This can use more bandwidth
than requesting a single Standard monitor. A confirmed return to Main tries
High Performance again, with the usual startup fallback. A Standard session
opened independently keeps its existing monitor streaming controls.

The hosted simulator tests used a macOS 26.6.2 guest with a bright main
display and dark secondary, each with a moving contrasting rectangle. They
checked the displayed choice, engine, connection count, crop and image
samples across repeated switches. The secondary was 1280 × 800 at 1×.

| 2× main display | Secondary position | iPhone 18 Pro Max | 13-inch iPad Pro M5 |
| --- | --- | ---: | ---: |
| 2560 × 1600 | Right | 20/20 | 20/20 |
| 5120 × 2880 | Left | 20/20 | 20/20 |

Each set included 12 changes of local crop, four switches to Standard,
three returns to High Performance and one return to Main with High
Performance deliberately unavailable. The latter selected the main region
of the new Standard framebuffer. Each run also cancelled the first switch
and checked that a stale action could not reopen it on a new connection.

The test bundle supplied a synthetic presentation callback for complete
decoded frames on an attached simulator surface. These checks exercise
session transitions and image contents. Physical testing still needs to
confirm Metal presentation, touch and trackpad alignment, sustained 5K
playback and the Mac's display and audio state after disconnect.

## Isolated probe repeatability

The [build 6 trial](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#build-6--early-stop-during-visible-video)
stopped on a dark reading after 35 seconds. The [build 8 trial](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#attempt-19--first-run-stopped-at-36-seconds)
stopped at 36 seconds after a second reading. The operator observed
pointer movement and recovery. Both device reports confirm local teardown
and end before the first one-minute pause. Attempt 17 on build 5 stopped
before media after a 15-second interval. A timing dependency is still a
hypothesis.

Keep the probe evidence separate from the actual client trial. Use the
[moving source](../Experiments/HighPerformanceRouteProbe/MotionTarget.html)
for a later comparison. Confirm continued motion past 35 seconds,
remote pointer highlights and recovery of the display and speakers.
Require three complete reports with local cleanup and matching operator
observations before counting the sequence.

The [optional build 7 observer](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#build-7--offline-display-observations)
has passed offline checks only. Use a separate cohort to compare a Mac's
actual display and media sequence with the synthetic transition. A
matching sequence alone cannot justify enabling the route.

## Standard SSH regression

Rechecked main at `e025463` before production edits. All 31 original SSH
transport tests passed on iPhone 17 before refactoring. Managed simulator
and generic iOS builds passed with stable Xcode 27.2. No engine dependency,
login option or new viewer was added to the product.

The same 253 tests passed sequentially on each existing iOS 27.3 QA
simulator (iPhone 17, 13-inch iPad Pro M5 and Duo). The suite covers SSH
transport, direct connections, Files, desktop sizing, frame readiness,
lifecycle and recovery. This does not replace physical coverage.

The hosted [transport tests](../Experiments/NormalVNCViewportQA/DesktopSSHTransportTests.swift)
use a synthetic server and an ephemeral RSA key. A query sends no desktop
login and joins child retirement. A new channel on the same verified SSH
parent carries the Standard client handshake while an SFTP read is
outstanding. The read completes and a delayed close cannot retire the new
stream. Separate tests cover cancellation during replacement and a remote
close watchdog that blocks further desktop use without revoking Files.
These checks exercise the Standard owner and child lifecycle only.

The gated replacement code checks the original parent, Mac, account
and active attempt before opening and before taking the new channel. In
the hosted test, revocation during a delayed SSH open closed the new
child before desktop login. The pending 4096-byte SFTP read completed.
The server recorded one SSH authentication and two forwarded channels.
Separate policy tests check cancellation, integrity failure, revocation
and duplicate delivery during opening. Loopback never qualifies for direct
video through selection. The protected tests use a simulator-only entry
point restricted to their local synthetic SSH peer.

## Hosted High Performance checks

The [simulator](../scripts/verify_terminal_pro_simulator.py) and
[generic device](../scripts/verify_high_performance_device.py) QA projects
share [the native sources](../Native/HighPerformance) with App Store candidates.
Release archives use the dedicated production selector. Standard builds
exclude the renderer and engine. The
[indexed cases](../spec/fixtures/ios-high-performance-v1.json) are consumed
by [hosted tests](../Experiments/NormalVNCViewportQA/HighPerformanceRouteTests.swift).
The positive eligibility inputs come from tests only.

- An SSH child on a synthetic server carries the bounded type 33 public
  key query. A complete response, a type 30-only server, an oversized
  length, a partial reply at deadline and cancellation all join retirement.
  The Standard-only selection test proves that an ineligible route hands
  its original untouched child to the real Standard viewer. The distinct
  sequential-child test opens a fresh Standard stream with Files active.
- The strict public-key parser is a **candidate subset**. Confirm framing,
  DER encoding and capability advertisement on additional physical Macs. Tests
  generate public keys locally. They supply simulated direct connections,
  authorization, control confirmation, authenticated packet indices,
  presentation and cleanup. The offline package also uses this replay
  window after actual packet authentication. Hosted tests alone cannot
  establish proof of possession, channel binding, initial counters,
  rollover derivation or key erasure.
- The state machine permits a single Standard start after positive
  compatibility evidence and confirmed cleanup. A stale timer or revoked
  owner cannot start it. Cancellation covers each startup boundary. The
  first complete current presentation commits once. A layout or protected
  generation change closes input until fresh video is presented. The
  proposed media and presentation budgets are injected by tests. Production
  budgets await physical measurements.
- Datagram transfer tests use local descriptors and injected endpoints to
  exercise ownership, cancellation, redirection, port conflicts and stale
  generations. The offline engine separately closed adopted socket pairs.
  Require the same result on the actual connected UDP sockets.
  No simulation establishes routing, visible content or host restoration.

The broader iPhone Simulator run passed 241 tests covering SSH, desktop
size, direct connections, frame readiness, startup policy, recovery and
lifecycle. One existing CoreGraphics numeric warning appeared during a
Copy Text interruption test and in earlier runs. Its cause is unresolved.
An earlier focused run passed 41 tests on each of the three existing
simulators in sequence. This included 26 Files tests, three hosted SSH
tests and 12 High Performance tests. A separate low-level socket test
bound an OS-assigned port on IPv4 and IPv6 loopback, confirmed the busy
error, verified the connected peer and rebound after rejected adoption.
It sent no payload. It does not change the exclusion of loopback from
media admission. The local Standard device build passed.

Stable Xcode 27.2 passed `bash scripts/validate.sh`. The fixture validator
accepted all 142 indexed files. The isolated probe's Swift proof checks
passed again. The simulator QA tests and the offline timing calculator
were run separately from repository validation. The physical history
and remaining checks are recorded under [Isolated probe repeatability](#isolated-probe-repeatability).

## Direct control checks

The development startup owner can reserve one direct control stream after
joining its key-only child. It reuses the SSH socket address with only the
port replaced, checks the TCP peer before delivery and revokes the direct
stream on parent loss. The startup deadline remains in force through the
protected control check. The caller must supply both that deadline and a
per-operation budget. The app has no production timeout values.

The [hosted transport tests](../Experiments/NormalVNCViewportQA/DesktopControlStreamTests.swift)
cover ordered reads, backpressure, cancellation, deadlines, refusal,
retirement, size limits and idle disconnect. A second test obtains a
temporary public key through the real local SSH bridge, checks the key on
a separate local TCP connection and disconnects the SSH parent during a
pending direct read. The test uses the transport primitive on loopback.
It never authorizes a direct login or bypasses the route policy.

The [separate RFB adapter](../Native/HighPerformance/DesktopRFBControl.swift)
is shared by offline and opt-in iOS transport QA. Its connection operation claims
an existing checked stream and cannot redial. The [local TCP tests](../Experiments/HighPerformanceRouteProbe/Tests/ControlSocketTests.swift)
share the app's one-time key comparison and exercise rejected synthetic
logins on IPv4 and IPv6. The reference for those tests is scripted. The
integrated tests below combine both channels on loopback. The Standard
product has no active route to these development components.

## Development coordinator

In the transport QA target the [normal coordinator](../Native/VNC/VNCRemoteDesktopView.swift)
can receive an explicit in-memory policy. The [launch owner](../Native/HighPerformance/DesktopProtectedLaunch.swift)
captures the viewer's preset and viewport before SSH opens. The user still
starts one connection. After SSH verification it uses the same parent and
first child for selection. An eligible attempt consumes that child only for
the key query. An allowed fallback opens a new child after retirement.
Only the [signed device trial](#mac-companion-device-trial) supplies a
policy outside hosted tests. Production has no engine dependency, new
setting or remembered route.

The development policy supplies an in-memory path generation. A missing
generation or a change before the key query leaves the original Standard
channel available if access is still authorized. A change during the
query, login, cleanup or first presentation stops the pending attempt.
An established healthy stream stays on its current engine. Foreground
recovery evaluates the path again before waiting for the Mac to recover.
See the [simulated path checks](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#network-changes-during-startup-and-return).
The device trial observes Wi-Fi and checks the connected peer against the
active interface subnet. Physical LAN and VPN transitions remain unverified.

The [hosted action tests](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#development-coordinator)
exercise the coordinator's existing credential form, trust validation,
display handoff and readiness callbacks. A complete synthetic Balanced
picture unlocked the viewer and verified the requested size. The
[Standard picture checks](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#complete-standard-picture-after-selection)
cover all three fixed sizes after fallback and both device sizes during
ineligible startup on a phone. A missing final row blocks input and
persistence. A matching virtual desktop needs no resize. A different
virtual desktop must deliver its complete baseline before correction.
A production policy still requires independently reviewed protection,
physical route eligibility, a reliable restoration check and measured
deadlines. No elapsed time alone confirms restoration.

On stable Xcode 27.2, 412 hosted tests passed on each existing iOS 27.3
simulator in sequence. The iPhone 17 and iPhone Duo each exercised 24
coordinator scenarios in one XCTest method. The 13-inch iPad Pro M5
exercised 23 because Device Portrait is phone-only. The suite includes
12 frame-readiness and eight direct connection tests. Removing the
protected transport and decoder left 393 tests, all passing on iPhone 17.

The managed Standard simulator and unsigned device builds, three unsigned
device QA variants and repository validation passed. The device transport
build excluded the simulator's loopback adapter. The iPhone still had 17
physical reports. No build 6 spacing result was available.

## Integrated transport QA

The [package builder](../scripts/high_performance_qa_package.py) checks the
offline candidate before extracting protocol, transport and six decoder
sources. The [iOS patch](../Native/Dependencies/HighPerformance/ios.patch)
removes the default dialer from the initializer and fixes the configuration
to one virtual display, adaptive video up to 60 fps, type 33 and mandatory
protection. The local package excludes the upstream TCP and proxy code.
It uses the existing pinned BigInt. No NIOSSL, NIOTransportServices, audio
player, upstream viewer or offline test hook is required. The separate
decoder-only verifier remains available. Cloud and local High Performance
release archives link the approved transport and rendering subset.

[Adaptive feedback](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#adaptive-video-feedback)
was checked at the simulated Mac. In the protected viewer, a three-packet
gap produced an authenticated video loss report. Reordering two packets
did not. Both paths kept the same session and delivered the next picture
and a right click. The receiver flags advertise 60 fps. Physical evidence
of encoder response, frame cadence, latency and recovery remains open.

The [startup owner](../Native/HighPerformance/HighPerformanceStartup.swift)
can supply a preconnected stream, one-use comparison and exact staged size
to [the adapter](../Native/HighPerformance/DesktopProtectedTransport.swift).
It keeps the deadline through a verified control record. Media setup must
use the original generation and two distinct connected sockets. The engine
must confirm the authenticated configuration before reporting readiness.
The owner must join the engine before it can reserve Standard.
Shipping builds exclude this development path.

[Hosted checks](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#integrated-ios-transport)
exercise the adapter below route selection. Automatic selection still
excludes loopback. They cover rejection, cancellation, SSH loss and
missing protection. The [positive picture cases](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#protected-picture-in-the-hosted-viewer)
use a synthetic peer, two pairs of connected local UDP sockets and an
explicit layout. A [single receiver](../Native/HighPerformance/DesktopProtectedPicture.swift)
binds after protected setup. Its first verified video batch ends the
no-media wait. Only complete updates with the bound source map and
timestamp reach the viewer. The viewer and update assembler now both
accept video-range 10-bit bi-planar 4:2:0 on their SDR composition path.
The simulator does not produce a physical presentation receipt or
authorize input. The live host's source map remains unverified.

The [initial capture test](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#initial-capture-before-layout-confirmation)
also exercises startup before there is a confirmed viewer layout.
The QA transport counts distinct authenticated video sources without
queuing the initial picture. It rechecks the SSH owner and protected
configuration before requesting the staged virtual display. This traffic
ends the silence timer. While the layout is unconfirmed, the desktop
remains covered and input stays disabled. A missing confirmation ends
the attempt.

The [protected display transition](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#protected-display-transition)
now connects the startup owner to the viewer for a restricted single-picture
profile. It requires two complete protected media exchanges and an exact
single-display version 5 layout. The owner uses a new layout ID and checks
the original viewer and session again before attaching the decoder.
The second configuration uses fresh media keys on the same two sockets.
The initial desktop and packets from the previous configuration cannot
supply the new picture. The transition does not infer the positions of
multiple bands. The four-region composition test still supplies its map
explicitly. Only the simulator build permits that substitution.

This sequence remains conditional on physical evidence of record order,
rectangles, media answers and packetization. It may
decline valid Macs whose replies differ. It does not establish first-frame
latency, display restoration or live input readiness.

The [startup owner](../Native/HighPerformance/HighPerformanceStartup.swift)
arms the initial video deadline at protected configuration with a viewer
attached. A silent connection has no source map and no decoder. The
original bound-receiver test concealed a failure to start Standard on
this path. A complete first physical layout and protected answer must
arrive with no partial record, display request or decoder binding. The
engine closes the direct session and rechecks both UDP channels after
shutdown. The [audio-only case](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#verified-audio-without-video)
uses the bounded wait described above. Only authenticated packets on the audio context
from one source can account for reads on the first socket. The second
socket must remain empty. Any unexplained traffic blocks this fallback.
The first accepted video switches to a separate presentation wait.
The owner checks display, input
and timer cleanup, joins local work and rechecks the same viewer and
session before delivering Standard.
The 750 ms synthetic interval exercises ordering only. The app has no
production timer, physical cleanup proof or admitted route.

The [occupied port check](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#occupied-ports-before-configuration)
now reaches the same cleanup boundary without waiting for a video
timeout. The restricted transport requires a typed local bind conflict
on the first protected offer. The engine checks for partial records and
joins any adopted socket before Standard can open. Both this check and
the silence check reject empty or queued datagrams and inconclusive
reader shutdown. Other socket errors stop the attempt.

The [alternative size check](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#confirmed-alternative-display-size)
requires a consistent virtual display and complete second exchange.
An alternate size cannot acquire a video receiver. The owner preserves
the requested layout and checks release of the alternate display before
opening Standard. Inconsistent 2× geometry, a different orientation,
conflicting records or an incomplete exchange stop the attempt.

The [decoder handoff](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#decoder-creation-after-the-display-change)
requires a first session creation failure with an unavailable or missing
decoder status and matching HEVC dimensions. The receiver reports it
after leaving the decode lock. The owner checks the same authenticated
replacement display, current covered surface and presentation deadline.
The engine verifies the source, stream, record boundary and wake write.
The owner checks release against the [current request](#recovery-after-build-237).
A stale packet, unrelated creation error, malformed control or missing presentation
cannot authorize this replacement. The simulator injects an error per
decoder instance. The device verifier rejects that injection hook.

[Runtime decoder failure](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#runtime-decoder-failure)
uses a separate signal. The viewer checks the bound decoder before
presenting, committing readiness or sending queued input. A terminal
error ends the attempt after protected display release. It cannot open
Standard, even when the same status during initial creation could allow
handoff. Recoverable damage leaves the decoder running. Device behavior
and actual Mac display restoration remain unverified for this path.

The engine stages a display until video arrives. On normal shutdown
of a live configured session, keep protected TCP open for the wake
message before closing the stream. The hosted four-region test checks
the order on the peer. The early silent test verifies that neither a
display command nor a wake message was needed. Physical recovery is a
separate requirement in both cases.

## Protected viewer input

The opt-in transport build includes [DesktopProtectedSession](../Native/HighPerformance/DesktopProtectedSession.swift).
This session implements the viewer contract without a Standard socket or
another login. Only startup can bind it to the confirmed display. At the
front of the control write queue the engine checks the live SSH owner,
attempt, presentation, protected receiver, stream, source and
generation. It rechecks the input epoch immediately before framing.
Ordinary input requires a visible foreground canvas. Brief inactivity
permits release of previously written controls on the same attached
presentation. By default, background entry retires the stream and surface.
The optional Picture in Picture path below keeps a visible stream read-only.

The viewer keeps the Standard limit of 512 queued events. Clicks and
key groups are atomic at admission. Reservations fence ordinary controls
and stale revisions. The adapter cancels unwritten groups and reports
local write outcomes to the caller. Only an explicitly hosted test
injects presentation receipts. The existing generic transport methods
still reject input. See the [loopback evidence](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#protected-viewer-input).

The indexed peer exercises both conventional inner input messages and
command 16 inside protected control records. The [desktop gesture tests](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#protected-desktop-gestures)
verify a fixed scroll anchor, speed, both axes, precise and wheel variants,
local Desktop pinch mode and isolated cancellation. The structured host
bitmap must advertise command 23 before the protected viewer uses precise
scrolling. A missing bit leaves the existing wheel path in place. Remote
pinch remains in Standard's Trackpad & Keyboard mode.

The gated [cursor adapter](../Native/HighPerformance/DesktopProtectedCursor.swift)
still validates unsolicited host shapes and positions. It uses Standard's
pixel converters and the viewer's existing local aim policy. The protected
profile requests the pointer in the Mac's video. Neither a received shape
nor an absent shape enables a second pointer over that video.
Each confirmed display has its own bounded image cache. A partial update
blocks clean handoff. A cursor cannot satisfy the presentation requirement.
See [protected cursor coverage](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#protected-viewer-cursor).

Physical command support and scroll feel, live host cursor alignment,
mid-session resize, all launch routes and physical control parity remain
open. There is no automatic route in the shipping app.

### Copy Text and desktop overview

The [viewer](../Native/VNC/CompanionVNCViewer.m) clears the small
desktop preview when opening Copy Text. A disconnect while the viewer
is still releasing held input discards the pending snapshot and shows
recovery immediately. Once the review is on screen, the image and
local edits survive a remote disconnect until Back. Leaving the app
or replacing the session retires the review. Live Text enables word
highlighting only after it has results.

The [hosted cases](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#copy-text-and-desktop-overview)
exercise the app's navigation stack, a standalone presentation and
two distinct generated pictures. Confirm visible pixels, real input
release, text selection, lock and recovery on physical devices before
counting these toward feature parity.

### Protected background return

The [recovery owner](../Native/HighPerformance/DesktopProtectedRecovery.swift)
uses one automatic replacement after a clean protected release. The normal
pause spends the remainder of the one-second background allowance on release
after draining input. The nine-second replacement window starts on foreground
return and includes any remaining shutdown. With a live SSH connection the
viewer renews eligibility, queries the Screen Sharing key over a new forwarded
channel, compares it on a new direct connection and waits for a confirmed
display and presentation. A path change during this same-connection
replacement cancels the attempt.

If SSH has closed before that query, the coordinator can start one fresh
connection using the original trusted host key and the current session login.
It checks access, ownership, account, protected data and foreground state
before handing off. The normal opener applies its own time limits, resolves
addresses again and selects the engine on the route SSH actually reached.
Network changes during cleanup or the fresh SSH dial are allowed. High
Performance requires current on-link Wi-Fi evidence. Otherwise Standard
uses the verified tunnel. After the protected key query starts, the
normal continuity rules apply.

During a brief interruption such as Control Center, the fresh SSH login
may finish. Keep the verified parent while waiting for activation before
starting Screen Sharing. End, access loss, background entry during the
new dial or expiry of the startup budget cancels the attempt. A
rejected key or login, interrupted release or changed owner cannot trigger
this handoff. Only an idle parent lost before channel reservation permits
a new dial. A fresh SSH connection does not restore pending file reads.
An interruption during that dial or its startup requires explicit retry.
Keep the last confirmed device viewport and the main monitor intent on
replacement, even across a fold or a fallback to Standard. The new
connection publishes readiness without repeating the user's save action.

### Automatic Picture in Picture

App Settings → Controls stores the opt-in on this device. It defaults to off.
Require Unlock disables the feature. The High Performance app declares the
AVKit playback background mode. Standard-only builds and widgets stay unchanged.
The viewer feeds complete single-buffer pictures from the current confirmed
display to AVKit. Multi-band video, unsupported devices and failed automatic
starts use the usual pause. Only an eligible opted-in desktop can activate
the shared playback session while preparing AVKit inline or showing PiP.
It mixes with other apps and is released when the player retires. Mac
audio packets are discarded and Mac speaker settings stay unchanged.

The playback layer stays behind the exact canvas bounds even when the
keyboard or toolbar changes the available space. A pending input release
uses normal pause. Otherwise only an active, unsuspended PiP window can
retain a session in the background. The viewer blocks input when inactive
and skips Metal presentation in the background. Closing, suspending or
pausing the window, losing protected data or revoking the preference
releases the session. On return from PiP or a brief interruption that
skipped a picture, keyboard and pointer input wait for a presentation
newer than the decoder's synchronized count at activation. A queued
older receipt cannot unlock input. Report a partial text send on inline
return without resending it. If the desktop is static,
the viewer requests a keyframe after 900 ms. A further three seconds without
presentation starts the normal pause and recovery path.

The [hosted trials](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#protected-background-return)
use synthetic presentation receipts. The trial policy also runs without
the separate simulated restoration callback. The development coordinator
binds the parent, access and generation. Physical display, audio,
viewport and latency checks, background execution limits, actual access
revocation and Live Activity continuity remain open.

### Confirmed display changes

The protected viewer exposes the confirmed single display after presentation.
The rotation shortcut and Desktop Size menu ask before changing the
virtual desktop. The current size needs no request. An eligible High
Performance session requests another size on its existing protected
connection, keeping SSH and the media sockets open. A turn or fold alone
does nothing to the remote desktop. A stale prompt leaves the current
desktop running. A fold after confirmation cannot change the target.

The viewer keeps a bounded preview when available. It blocks input while
the old picture drains and waits for the Mac to confirm the requested
layout and a new protected video source. Only a complete presentation
for that layout enables input and saves the size. Successful live changes
do not run the login or connected callbacks again.

If the renderer cannot be reserved, the requested layout or decoder is
unavailable, or the new picture misses its nine-second deadline, a clean
release can authorize one reconnect. This includes closing media sockets,
draining input and video, and checking the owner, access, path, confirmed
size and any active transfer again. An interrupted change, broken
verification or uncertain release stops the switch. The physical display
need not light up between virtual sizes. Verify display and speaker
restoration separately after disconnecting.

Switching between Virtual Display and Mirror starts a new Screen Sharing
session. After a clean High Performance release in either direction the
same viewer can keep its authenticated SSH connection. The replacement
waits for input, video and the previous channel to drain, then opens a new
channel immediately. It rechecks the host pin, access and uninterrupted
network path, obtains a fresh Screen Sharing key through SSH and checks
the direct peer before login. Mirror still requires a new physical layout
and matching picture before input. The normal Standard fallback remains
available. A Standard virtual desktop still needs the existing 16-second
release interval before Mirror.

If the idle SSH connection has already dropped before the replacement
channel is reserved, join its close and allow one fresh verified SSH
connection. A local close, an unresolved channel, a forwarding refusal,
a partial reply or a trust failure cannot authorize another login.
The offer expires at the end of the confirmed restart. It cannot carry
over to manual retry, background return, monitor selection or Trackpad.

For a confirmed switch from a presented virtual desktop to Mirror, use
the rejection count recorded when the displayed video source first
authenticated. A discarded packet from the earlier, hidden capture
could previously stop the switch at stage 132 before another login.
On the current virtual video route, the receiver separately counts
authenticated packets that arrive at least 64 sequence positions behind
the newest packet. These are outside the replay window and are discarded.
They cannot advance the stream. They no longer veto a confirmed switch
or resize after the virtual desktop has been presented. Any other
rejection after source binding, or any rejection during protected wake,
still stops the change.
Trackpad and outgoing Mirror connections still require zero rejections.
The hosted test `testVirtualReleaseUsesOnlyPresentedSourceForMirror`
checks eight cases with a pending Files read.

Trackpad & Keyboard has no picture, so the trial asks the user to confirm
that the Mac's screen is back on after release. Losing ownership or
interrupting the confirmation cancels the switch. Rotation alone
cannot trigger a new login. Each new connection verifies SSH and the
Screen Sharing key afresh before showing a new protected desktop.

On December 17, 2026, an initial isolated iPhone 17 simulator experiment compared
the normal restart with retaining the authenticated SSH connection and
opening a fresh forwarded channel for the Screen Sharing key on every
switch. Both variants used the same host-only macOS guest, 16-second
Mirror wait, High Performance video and simulated presentation callbacks.
The runs alternated Virtual Display (2048 × 1280) and Mirror (2048 × 1536).
Each cell gives the median time from confirmation to a ready viewer across
three switches. All twelve switches succeeded. The guest reported its
original display bounds after each of the four runs.

| Target | Fresh SSH | Reused SSH |
|---|---:|---:|
| Mirror | 17.45 s | 16.84 s |
| Virtual Display | 3.57 s | 3.62 s |

That initial experiment held the wait, route and account fixed. It measured
only the cost of establishing SSH. Its timings predate the removal of the
fixed wait for clean High Performance releases.

The integrated switch was tested on the iPhone 17 and iPhone Duo simulators
against one host-only macOS 26.6.2 guest. Each simulator ran ten scenarios
in both directions. All 16 expected desktop openings succeeded, including
eight after simulated SSH loss. The other 24 stopped as intended on changed
trust, denied forwarding, partial replies or a failed recovery. No switch
retried SSH more than once. One pre-switch pointer sample was missing during
an interrupted greeting. Two separate repeats confirmed the source move
and stopped at stage 122. The QA build injected failures only on the client.

| Destination | Median video ready | Median first pointer probe matched by the guest |
|---|---:|---:|
| Mirror | 1.96 s | 4.03 s |
| Virtual Display | 3.63 s | 3.63 s |

Times start at confirmation. Video used real decoding with simulated
presentation. The observer matched the first movement the Mac reported
to probes sent roughly 300 ms apart. Check early Mirror input separately
on hardware. The iPad Pro simulator completed two sequences of ten
alternating switches, including four more recovered SSH drops. Four
iPhone trials limited the capability response to advertised Standard
support. Both modes reached a verified Standard frame on both retained
and recovered SSH connections. The guest confirmed the two final pointer
positions on every successful switch. Physical display and audio recovery
still need hardware verification.

The [hosted checks](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#confirmed-display-changes)
include a fresh Standard frame for Mirror and a geometry-only Standard
connection for Trackpad. The first switch checks stopped at staging for
virtual targets. The [virtual reconnect checks](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#virtual-display-reconnection)
now follow the same viewer through fresh SSH verification and a second
desktop. Larger Text and More Space use protected video. Untested device
sizes use Standard. A Standard-only capability reply also exercises the
one-time fallback. Input stays blocked through the final Standard row or
the synthetic protected presentation. The previous verified choice
survives a changed direct key or lost control before presentation.

Confirm physical presentation, rotation, transfer interruption and host
recovery on real devices. The shipping coordinator continues to supply
Standard.

Stable Xcode 27.2 passed the Standard simulator and unsigned device
builds and three separate unsigned device variants for QA. The same
379 hosted tests passed sequentially on the iOS 27.3 iPhone 17, 13-inch
iPad Pro M5 and iPhone Duo simulators. The display-change test included
17 cases on each phone and 16 on iPad, where Device Portrait is omitted.
The iPhone 17 build without the protected transport passed 362 tests.
Both selections included 142 existing desktop-size tests. These results
cover the development viewer with and without its transport. Physical device and
release checks remain open.

## Shared viewer and exact sizes

The shipping coordinator still supplies a Standard session. It checks that the
viewer owns the same object before transferring its socket. The iOS
[session interface](../Native/VNC/CompanionVNCSession.h) separates
viewer actions from the Standard connection methods. Mac and visionOS
retain the original concrete interface. Both Standard project snapshots
exclude the engine, development sources and experiment. The simulator
and device binaries had no symbols for the concrete development renderer,
High Performance startup or candidate transport.

The [development surface](../Native/HighPerformance/DesktopVideoSurface.m)
accepts a full decoder buffer or disjoint buffers from one update covering
the entire display. Its queue holds at most two pending updates. The
viewer uses the same zoom, crop and cursor coordinate system as Standard.
Copy Text takes a frozen crop on demand. The badge requests a preview
up to 80 pixels across at most four times per second while visible.
Backgrounding or replacement retires the layer. A copied callback cannot
attach to a later binding, even if the session object is reused.

The simulator cannot provide the Metal drawable presentation receipt
required here. Simulator submission therefore declines live video. The
[six surface tests](../Experiments/NormalVNCViewportQA/DesktopVideoSurfaceTests.m)
combine synthetic receipts, nine indexed coverage cases and an actual
offscreen Metal render. Red above blue was correct in all 48 sampled
texture rows and in top and bottom snapshot crops. Rendering alone left
the surface unpresented. A generic iOS build linked the device presentation
callback and startup policy. These checks do not verify physical display,
hardware decode, source cadence, YUV color or user-visible latency.

The [video owner](../Native/HighPerformance/HighPerformanceVideo.swift)
captures the attempted connection, key generation, host-confirmed layout
and a fresh decoder binding. It requires an exact match before accepting a
frame, then checks the real foreground window, layer and cover. The first
ready event follows the synchronous viewport update and another ownership
check. A pure policy result cannot enable viewer input. Changing layout
or keys retires the binding before a new surface can attach. Startup
waits for renderer retirement before opening a replacement child.

Hosted coverage includes 16 indexed binding scenarios, including removal
during reveal and a same-size resize. Nine indexed band sequences exercise
reordering, duplicates, gaps, timestamp rollover and stale output. The
[assembler](../Native/HighPerformance/DesktopVideoUpdates.swift) keeps
at most two incomplete updates and one complete update awaiting delivery.
With 250 complete updates submitted before the main thread could run, it
delivered only update 250. These counters do not measure screen refresh.

After a managed Standard `iphoneos` build, point the device verifier at
its current evidence run. It reuses the leased compiler workspace, checks
the pinned dependencies and writes an unsigned QA snapshot and build log
under `VideoDeviceQA`. It performs no installation or network session.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  python3 scripts/verify_high_performance_device.py --build "$DEVICE_RUN"
```

For the decoder variant add `--decoder "$W/Engine"` from the
[offline generation procedure](../Experiments/HighPerformanceRouteProbe/README.md#offline-candidate).
The verifier checks the complete candidate, selects the six video sources,
uses inert logging declarations, checks the upstream license in the app
and confirms the linked decoder symbols. The evidence includes the local
Swift package and its hash. Only the explicit device trial signs the
transport build. Installation is always separate.
The decoder-only build has no live packet source. It cannot select a
route, log in or send input. The simulator's mock session stays in tests.

The [size preflight](../Native/HighPerformance/HighPerformanceLayout.swift)
uses the existing five presets and usable scene dimensions. The
[offline comparison](../Experiments/HighPerformanceRouteProbe/Tests/FixedSizeParity.swift)
checked all 46,761 valid Standard point sizes against the pinned
`RemoteDisplaySize.fixed` function. Exactly 22,383 fit unchanged, including
all three fixed presets. The other 24,378 produced compatible sizes
that held steady on a second pass. A device width between two supported
widths moves by eight pixels. A narrow portrait request grows to 640
points wide with proportional height up to the existing axis limit.
These are combinations of dimensions, independent of the frequency of
any real device or network. The engine must still confirm the exact
host layout before display or input.

## Shared viewer regression results

Stable Xcode 27.2 passed repository validation, the managed Standard
simulator and device builds and the unsigned video QA device build.
The normal app still uses Standard. No build was distributed.

After the viewer binding change, the same 318 hosted tests passed on
iPad, Duo and iPhone in that order. They include 39 SSH cases, sizing,
viewport, pointer, controls, Live Text, route policy and video. Both
Standard snapshots matched their binary hashes and all 652 recorded
inputs each. The separate unsigned decoder build matched its 14 inputs
and package digest. Temporary copies with changes to the package
manifest, decoder, logging declarations or license, or with an extra
source, were rejected by the device package check.

The combined run exposed an appearance warning from closing windows
before UIKit finished presenting them. Both video test viewers now
wait for `viewDidAppear`. The final 24 route, assembler and surface
tests passed on each of the three simulators without that warning.
They also check that no decoder sink opens before authenticated video
and that key or layout changes reject late output. These hosted checks
use synthetic input and cannot count toward physical repeatability.

The following table records distinct test names with their latest results
across the earlier broad and focused runs. These counts predate the new
binding cases. The same 23 tests passed on each simulator in sequence, covering
video, layout, route policy, Live Text and revocation during replacement.

| Existing iOS 27.3 simulator | Hosted results | Additional check |
|---|---|---|
| iPhone 17 | 589 passed | The broad 586 passed before the final size and replacement changes. The 85 focused tests included three new cases. |
| 13-inch iPad Pro M5 | 587 passed, two phone rotation cases skipped by design | The dedicated ComposerSheetQA rotation test passed with the software keyboard, retained draft and Send button. |
| iPhone Duo | 589 passed across Book and closed postures | All three failed composer cases passed on the closed device with Device Hub showing another device. |

Live Text returned text but missed the expected hostname on iPad, including
an unchanged isolated run. The synthetic input previously varied with the
display scale. Both selection tests passed after fixing the test image at
2400 × 900 pixels with the same assertion. No recognition code changed.

On Duo, three composer cases required a portrait transition that failed in
Book posture. One also failed to observe the synthetic Pro purchase. The
first closed-device rerun restored rotation but measured a 34-point
keyboard guide. With Device Hub showing another device, all three passed
unchanged. The initial purchase failure is unexplained. The prior Book
posture and Device Hub selection were restored. The simulators were reused
sequentially and retained. None were created, reset or deleted.

## Viewer regression history

The final selection of 169 viewer, cursor, input and SSH peer tests passed
on each of the same three simulators. Counting unique passing XCTest names
across the 253-test ownership run, this final selection and the broader
307-test iPhone viewer run gives 562 on iPhone, 422 on iPad and 422 on Duo.
These are cumulative counts for Standard across runs. The physical phone
probe is a different app. No simulators were created, reset or deleted.

The first broader iPhone run failed in 17 of 307 tests. A separate build
from an unmodified archive of main reproduced 16 of those failures on the
same simulator. The tests searched for an obsolete scroll-view identifier
or simulated a connected desktop without completing the input readiness
transition. Updated test setup now finds the scroll view inside the visible
Trackpad slot, models the first presented frame and checks input admission.
The original wire, gesture, minimum size and lifecycle expectations remain.
No product input gate changed.

The other failure was a Compose Text panel height of 242 points against
the 156-point limit in the compact test. It passed on main in isolation,
in focused reruns and in the full 307-test rerun without a composer or
threshold change. The first broader iPad run passed 166 of 167 tests. Its
cursor-history test replaced a 200-pixel framebuffer with another of the
same size on the 2× screen. That test now doubles the starting pixel
dimensions and verifies the resize before checking history retirement.
The corrected case and the other 166 passed on iPad.

On Duo the keyboard and follow tests also failed on main. Book mode
separates the toolbar and canvas horizontally. Check both pane boundaries
on the pixel grid, keyboard clearance and non-overlap. Keep the single
surface opt-out test flat because the separate trackpad stays active on
divided layouts. Dedicated split-view tests still run. The composer height
check also failed once on Duo at 416 points. Its flat-size test now
specifies the synthetic division and keyboard and waits for editor focus,
resignation and draft delivery. Waiting for the native guide height timed
out on iPhone and iPad. That guide does not establish editor focus.
All four revised checks passed together on each simulator. The initial
intermittent composer height remains unexplained.

The two additional SSH peer checks passed on all three simulators. The
same localhost label reached separate IPv6 and IPv4 listeners and the
parent recorded the actual address and port in both cases. A local
socket pair was rejected as an IP peer. This does not admit loopback
for direct media or establish scoped IPv6 behavior on real networks.

## Evidence boundaries

[Apple's Mac guide](https://support.apple.com/en-ie/guide/mac-help/mchl1883115d/27/mac/27)
describes the supported Mac configuration and UDP ports. It does not establish
interoperability or authentication properties on iOS. The source review below
refers to [the pinned engine](https://github.com/kitknox/rootshell-vnc/tree/d77ebf5fc8a4bc72e9219d0fe1a8df4dd033f1ce)
and the isolated experiment patch only.

- The isolated type 33 trial checks the exact direct key before creating
  the login response. The engine returns the client-generated key following
  a successful login result. Neither that result nor a matching public key
  suffices to approve direct control. Require independent known-answer
  coverage of key possession, fresh record verification and binding of the
  negotiated media to the verified session. No shipping exception based
  solely on an experiment success or an implementation round trip.
- The [pinned transport](https://github.com/kitknox/rootshell-vnc/blob/d77ebf5fc8a4bc72e9219d0fe1a8df4dd033f1ce/Sources/RFBTransport/Session/TransportSession.swift)
  takes the login result's session key, unwraps a stream key and IV, and
  uses those for the control records. Build 6 tests start from synthetic
  session material. The separate offline candidate also exercises a
  successful synthetic login through a current offer.
  During key changes the engine can still accept trailing records from the
  previous channel. The probe's verification flag spans that boundary.
  Require explicit current-generation verification before acting on any
  configuration, feedback, input or video in the app. Review the initial
  packet counter policy and require retirement of prior key material.
- The experimental bridge closes SSH before direct login. The app requires
  a live authenticated SSH parent throughout. A short query may not close
  Files or transfer ownership of the parent to a desktop stream.
- The engine has separate protected-record, media authentication and ingress
  ordering paths. Confirm replay enforcement for every source, direction,
  key rotation and generation before release. Receipt counts, renderer
  metrics and an ingress duplicate counter cannot prove those properties.
- A video setup message without the accepted protected offer is terminal.
  Never turn it into an ordinary no-UDP timeout. Do not infer availability
  from a dark picture or use the experiment's light check to admit users.

## Candidate dependency review

This inventory records what the isolated build used. It grants no release
approval. The [generator](../Experiments/HighPerformanceRouteProbe/prepare.py)
extracts the exact upstream commit from the indexed fixture, then applies
the [experiment patch](../Experiments/HighPerformanceRouteProbe/protection.patch).
A fresh generation reproduced the project definition, app inputs, engine
sources and added test file. The generated target references the probe's
Swift sources directly. None of these hashes identify a signed app.

| Input | Identity |
|---|---|
| rootshell-vnc revision | `d77ebf5fc8a4bc72e9219d0fe1a8df4dd033f1ce` |
| Upstream Sources Git tree | `cf29ac9d939a3ceae47d26338abbde75877922f8` |
| Package.swift SHA-256 | `827d467d62891ff3165f60505cec71ce9f305f4d681300beae6895ea919a02ac` |
| Probe patch SHA-256 | `4f7e9a438532f4e1d5120a85b0aaecaf29b123a91c7969fde7553b9163068857` |
| MIT license SHA-256, byte-matched to upstream | `a262166dbf148a28d773f62b48decef801c7c7f319fe3429f3bafe16ade12be1` |
| Probe Xcode Package.resolved SHA-256 | `67db62752d71882b806a955ddfced7b04d5679d7f1e94680dc717dc8b6f5b025` |

The beta at `ce98a22` customized upstream `93d900f`, an ancestor of
`d77ebf5`. The beta differed in the manifest, state machine, transport,
configuration and session, and added a privacy manifest and license resource.
The new baseline already includes upstream pointer, session choice and
fixed-display changes (#17, #20 and #27). Review the overlapping session,
configuration and transport edits against those changes before porting.
The probe also modifies logging, the display view and Mac Authentication.
Its manual login UI, credentials, diagnostics and test helpers are excluded
from any product port. Reassess the privacy declarations on the final build.

| Swift package | Minimum | Probe pin | Revision | Main iOS development and cloud |
|---|---|---|---|---|
| BigInt | 5.3.0 | 5.7.0 | `e07e00fa1fd435143a2dcf8b7eec9a7710b2fdfe` | Same |
| swift-nio | 2.95.0 | 2.103.0 | `21de5f08c1a166a6dd293d0e587ad977bf8dac5d` | Same |
| swift-nio-ssl | 2.36.0 | 2.36.0 | `173cc69a058623525a58ae6710e2f5727c663793` | Absent |
| swift-nio-transport-services | 1.26.0 | 1.26.0 | `60c3e187154421171721c1a38e800b390680fb5d` | Absent |

All eleven existing cloud pins match their development counterparts.
The development lock additionally contains ColorizeSwift. The probe omits
SwiftTerm and ColorizeSwift. Preserve both existing graphs and add only
required products in an isolated iOS development configuration. Review the
Apache 2.0 license files of both added packages and the swift-nio-ssl NOTICE,
including bundled third-party code. Update notices, provenance, cloud
verification, dependency policy and the generated project together.

The probe disables the reconnect policy and guards the engine's scheduler
and adaptive step-down. It still uses the public session API, which holds
active credentials and exposes manual retry, configuration changes, clipboard
and file transfer. Do not expose those routes through the app. Verify that
media bootstrap, foreground resume, profile changes and session replacement
cannot create another connection, even if the public API is called. Check
credential lifetime, content logging, debug dumps and environment overrides
separately. Playback is off. Confirm audio transport and speaker behavior
on each physical configuration.

## Offline transport changes

Only [prepare_candidate.py](../Experiments/HighPerformanceRouteProbe/prepare_candidate.py)
applies the additional changes below, over the same revision and probe
patch. It builds no Xcode app. The package uses seven exact SwiftPM pins
from the historical cloud lock, with a manifest hash for the isolated
package. No target imports a disposable experiment. The candidate imports
the same replay window and RSA encoding validator as hosted QA.

| Additional input | SHA-256 |
|---|---|
| Candidate/transport.patch | `f959adb09f4d8a77bb3e9fd9751e99f717bb5ed4ac986050dcda8ede42350e63` |
| Candidate/video.patch | `dc7e62ad13b95ddfa30e58b85d39ef364ed2f52e1c2897b156cb0afb480f72ca` |
| Candidate/delivery.patch | `a56856eb576505be1b1ad7edb9b9fd634d5b4ddcec55c06b344a8a7fe82d5660` |
| Candidate/privacy.patch | `04233c45f7785e673a252e002ab3a7def98fccbb4e0e83e9a4263b822e615208` |
| Candidate/control.patch | `f4826d49403e8574c05d9a3ad93c1d334169a1d016e68d32105f0265675da209` |
| Tests/ControlSocketTests.swift | `667220938a96ab8df08c96554baa6f7f9f15c645a2d2f6808a58c154041ce2e5` |
| Native/HighPerformance/DesktopControlStream.swift | `7afe5f376808ec96579db763853723333c29b953820e4c541e7f7f5d81f0c1e7` |
| Native/HighPerformance/DesktopRFBControl.swift | `22381e6a68712cad106de953a1e92470715044ea9f370cf4ee69f6ab906b0b46` |
| Native/HighPerformance/ScreenSharingKeyQuery.swift | `3545aeceb589813a15e5a2c911a34a517e27ab6b5e5842fb71944b81ef8b5868` |
| Tests/ProtectedTransportTests.swift | `6aa5e79d4ca8aec64935a6379d885837e27faca14c9bb57793cde8b2c9c32935` |
| Tests/TaggedVideoTests.swift | `d9f548d6a1150ed365405d81adc6489ec5e73a389219a9624875387d43cf3f48` |
| Native/HighPerformance/DesktopVideoUpdates.swift | `24a45199c1b5523c75f701849564a68a114e73793e66701d79d92e1af9cf58e9` |
| Native/HighPerformance/DesktopHEVCDecoder.swift | `84c08062234aa2b50050b715c95343517773ce26b5a68ff189d8fab420f7c5a4` |
| Native/Dependencies/HighPerformance/ios.patch | `3093b09c6f197debd989d76d2a7e0919269df7bc8f64ace66c7bb970985aed1b` |
| Restricted iOS QA package | `3a699901545945f952ad3c1dda1a81630024d2cda85ec1dc3f92b49fd8e69cc3` |
| Unsigned device decoder package | `26e1446389b8085b9c331f0fc0e55b8c6c6a282729d7d03c66fc8b1ac4d6881d` |
| Native/Dependencies/HighPerformance/ProtectedTransport.swift | `db45655f5d90a8e69efcb2421f7b85962a64c8e1249e362d5cb65c077fa3e0de` |
| Native/HighPerformance/DesktopRSAEnvelope.swift | `dac9928f0dce68bcc7486570b164cfc0867632727d9f96e7e15424d1ce05a17c` |
| Native/HighPerformance/DesktopReplayWindow.swift | `c49d091647ab3f79574dbdfea675f95dc16c95a347c59f7f35bb406fd813d47c` |
| Candidate SwiftPM Package.resolved | `5eae90ea2e87ecd6dabeffa4ee184f1722c8298447574c049dacb7bc4e5ac51a` |

The [indexed package hashes](../spec/fixtures/ios-hp-route-probe-v1.json)
also cover the complete generated Sources and Tests trees. The tested
package and a new generation passed verification of 155 source files and
111 test files, the manifest, license and lock. Three tests rejected
altered copies, including a link to identical contents, additional or
renamed files and local build overrides. The package verifier excludes
dependency checkouts and compiler state. A separate check with the
[checkout verifier](../scripts/dependency_checkout_provenance.py)
matched the seven SwiftPM origins, Git revisions and source trees before
and after the earlier 137-test run. The updated offline suite passed 145 tests,
including 123 transport, four protocol and 18 rendering checks. All seven
source trees matched the pinned revisions after the run. The product
dependency graph and independent review remain open.

The candidate enforces an exact first record counter and rejects a prior
key after rotation. Authenticated media tests cover rollover, bounded
source histories, feedback direction and unchanged-key route rebuilds.
The transport test target now links the rendering library for offline
QA only. The handshake and delivery cases use a synthetic
peer and explicit source maps. The app still needs a verified source map
for each live layout.
The synthetic server and the reference
arithmetic do not certify Apple's private protocol or live key handling.
The transport drops account, password and verification closure references.
Other copies in frameworks, upstream APIs or a caller may survive.

The probe patch disables the system logger in the library. The library
also offers a process-wide relay independent of that logger and a Debug
diagnostics policy. The offline candidate makes the relay inert and
disables sensitive diagnostics in every configuration. Its Debug tests
attempted to install a relay and supplied all 12 indexed trace and dump
options in memory. No callback fired and no option was accepted. This
does not cover other libraries, caller diagnostics or crash reports.

The offline candidate has no presentation owner. It denies all user input,
even after accepting video. It suppresses the unprotected UDP keepalive
and rejects a change to the negotiated port pair. Check return traffic,
renegotiation and display release on physical Macs before admitting either
assumption. The app still needs live owner verification, bounded provider and
teardown deadlines, integrated media and presentation callbacks and input
permissions tied to the current layout. No timing or fallback decision
can be based on the synthetic sessions.

## Development launch measurements

The [observer](../Native/HighPerformance/DesktopLaunchMetrics.swift)
is confined to the protected transport QA build. Install it in the test
driver before a launch. The sample contains only elapsed milliseconds
and fixed route, fallback and outcome categories. It has no access to
credentials, images or user input. The development viewer identifies
the active engine in Connection Details. The Standard simulator and
device binaries omit the timing class and the engine label. No user
settings changed.

The [hosted results](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#development-launch-measurements)
cover approval, rejection, fallback, cancellation and fresh retries.
Timing begins at entry to the connection coordinator. For a full
tap-to-image comparison also measure the interval before that entry.
See the [rerun instructions](../Experiments/HighPerformanceRouteProbe/README.md)
for the observer and the independent paired comparison.

## Development presentation measurements

The transport QA policy can request [per-interval measurements](../Native/HighPerformance/DesktopPresentationMetrics.swift).
The observer counts distinct complete updates after a Metal presentation
receipt and the foreground reveal check. It records the rate between
the first and last receipts, skipped complete decoder updates, long gaps
and time without another callback before the observation ends. The
last value can identify a freeze after a burst of frames. Rendering and
connection policy never read this sample.

[Synthetic tests](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#foreground-presentation-measurements)
cover interruptions, recovery, display changes and hidden video.
Use the [measurement procedure](../Experiments/HighPerformanceRouteProbe/README.md)
with moving content on physical devices. A receipt cannot establish
that the desktop changed, a person saw it, a packet was lost or an
input reached the Mac. The isolated build 6 probe has its own renderer
counters. Keep those results separate.

## Release measurements and rollback

Run the [Standard-only simulator check](../Experiments/HighPerformanceRouteProbe/README.md#offline-candidate)
with `--standard-only` on a managed Standard run. The default simulator
QA host still includes experimental startup and presentation. The
earlier 425-test result covered that host with the transport removed.
Only the explicit Standard profile also removes the development flags,
native video sources, supplemental bridging header and video fixtures.

The [dependency verifier](../scripts/verify_direct_client_dependencies.py)
checks the cloud project and its source specification in addition to
their pinned hashes. The [iOS builder](../scripts/build_vnc_ios_development.py)
applies the same exclusions to its generated project. For the unstripped
Standard simulator and device builds and the Standard-only test host,
require the normal viewer, session and SSH symbols and reject known
experimental symbols and the candidate notice. These checks cover
development binaries. The release archive still needs its own review.

The [rollback run](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#standard-only-rollback)
passed all 474 selected Standard tests on iPhone 17 and Duo and 472 on
iPad Pro, with two planned iPad skips. The dedicated iPad keyboard
rotation UI test also passed. The iPhone result includes a full
rerun after an intermittent simulated purchase failure. The gated
transport host passed 527 tests on iPhone 17. No physical device or
existing installation was used to establish rollback.

Use the [moving desktop target](../Experiments/HighPerformanceRouteProbe/README.md#moving-desktop-comparison)
on the same hardware. The [offline reader](../Experiments/HighPerformanceRouteProbe/README.md#measuring-visible-changes)
counts coherent target changes on the receiving display. Nine synthetic
tests covered the draw clock, markers, visibility, holds, clock gaps and
response timing. The [optical checks](../Experiments/HighPerformanceRouteProbe/EVIDENCE.md#optical-motion-reader)
include compressed portrait and landscape browser renders.
Physical cadence and latency remain unmeasured. Record foreground tap
to usable presentation, input-to-image delay, distinct presentation cadence,
stalls, bitrate, loss, CPU, memory, thermal state and battery. Report failures
separately. For unsupported capability and unavailable UDP each, alternate
at least 20 paired Standard and automatic launches and report median and p95
paired delay. The [offline calculator](../Experiments/HighPerformanceRouteProbe/README.md#paired-startup-measurements)
has five arithmetic and failure-handling tests. No paired physical data
has been collected. Target under two seconds of added p95. Separate first trust
approval. Confirm restoration after each run, including physical display
arrangement and audio on sleeping, clamshell and multi-display systems.

Keep the previous Standard-only build reproducible without the engine.
Rollback must require no data migration. Do not promote if protection,
ownership, fallback latency, lifecycle, verification or parity is unresolved.
