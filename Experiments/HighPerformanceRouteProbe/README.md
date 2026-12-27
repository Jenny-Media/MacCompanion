# High Performance route probe

This development-only iPhone and iPad experiment has no link to a shipping
target, no automatic retries and no Standard fallback. See the
[contract](../../spec/capability-protocol/v0/ios-hp-route-probe.md) for the
required protections and [manifest](../../spec/fixtures/manifest.json) for
the route cases and upstream revision.

## Reproduce locally

Use a Mac with stable Xcode, XcodeGen, a paired development iPhone and an
existing signing profile. The generator reads the SSH bridge and authentication
delegates from Mac Companion main at
`e0254635377d8941411294b0329527d9056825a8` independently of later app
changes. The engine shares the direct client's package revisions.
The two additional offline dependencies (NIO SSL and NIO Transport Services)
come from the experimental branch at
`ce98a221bf210287121cfff36dde0fba1a613a75`. The generator carries those two
pins so shallow checkouts reproduce the same indexed lock. The patch adapts that branch's
protection checks to the pinned upstream engine and adds aggregate
instrumentation, including a refusal to choose another console session.

Set `HOST` to the exact previously trusted SSH name, `IP` to its current
private IPv4 address and `TEAM` to the development team. Confirm the
destination and trusted host keys out of band before testing. Keep
generated files, device reports and build products outside Git.

```sh
P=$(mktemp -d)
E=Experiments/HighPerformanceRouteProbe
git clone https://github.com/kitknox/rootshell-vnc.git "$P/upstream"
python3 "$E/prepare.py" --output "$P/ios" --upstream "$P/upstream" \
  --address "$IP" --known-host "$HOST" --team "$TEAM"
python3 scripts/validate_fixtures.py
swiftc "$E/Sources/Proof.swift" "$E/Tests/main.swift" -o "$P/proof-test"
"$P/proof-test" spec/fixtures
HP_PROBE_FIXTURES="$PWD/spec/fixtures" swift test --package-path "$P/ios/Engine" --filter \
  'AppleSRPAuthenticatorTests|AppleComCryptionChannelTests|AppleSRTPContextTests|AppleSRTCPContextTests|AppleMediaRTPIngressTests|AppleMediaSRTPReceiveContextStoreTests|PosixUDPChannelAdoptedDescriptorTests|DirectKeyTests|testAutomaticSecurityKeepsMacAuthenticationWhenAppleSRPIsAlsoOffered|testMacAuthenticationHasHigherPriorityThanAppleDH'
```

Open `$P/ios/HPRoute.xcodeproj` and build the HPRoute scheme in Release
for the physical phone. Check the development ID
`dev.maccompanion.experiment.hproute` before installing. The upstream MIT
notice is included here and in the generated application.

## Optional display observations

The default generator produces build 8. Finish the three-run
spacing test on that build first. Build 7 records the order of display
changes and media negotiation as fixed labels. Keep its results separate.
It has the same one-minute pauses and stops on the first failure. The
[observation contract](../../spec/capability-protocol/v0/ios-hp-route-probe.md#build-7-display-observations)
defines what the labels can establish.

For an offline check, use a fresh output directory with the pinned
upstream clone above. No team, address or trusted host is needed.
The unsigned project cannot start a connection. The SwiftPM test uses
the generated transport with a scripted peer and local datagram pairs.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 -B "$E/prepare.py" --output "$P/display" --upstream "$P/upstream" \
  --compile-only --observe-display
HP_PROBE_FIXTURES="$PWD/spec/fixtures" swift test --package-path "$P/display/Engine" \
  --disable-automatic-resolution --filter DisplayObservationTests
xcrun swiftc -D HP_ROUTE_DISPLAY_OBSERVATION "$E/Observation/ProbeDisplaySequence.swift" \
  "$E/Sources/Proof.swift" "$E/Tests/main.swift" -o "$P/display-proof"
"$P/display-proof" spec/fixtures
```

For a separate physical observation after the spacing test, use the
original physical generation command with a new output directory and
`--observe-display`. The `--compile-only` option excludes physical targets.
Only a fresh verified direct comparison can produce the additional report
fields. Compare `displayEvents` to the indexed `displayObservation.expected`
and record any difference. Always confirm the visible desktop, pointer
motion and restoration with the operator.

## Offline candidate

Use a separate scratch path on a Mac with stable Xcode. The same upstream
clone described above is required. No device,
signing, host information or SSH access is needed. SwiftPM may need to
download the pinned dependencies on its first build.

```sh
Q=Experiments/HighPerformanceRouteProbe
W=$(mktemp -d)
python3 scripts/validate_fixtures.py
python3 -B "$Q/verify_candidate_vectors.py"
python3 "$Q/prepare_candidate.py" --upstream "$P/upstream" --output "$W/Engine"
PYTHONPATH="$Q" HP_CANDIDATE_PACKAGE="$W/Engine" python3 -B -m unittest discover -s "$Q/Tests"
python3 -B "$Q/prepare_candidate.py" --verify "$W/Engine"
HP_PROBE_FIXTURES="$PWD/spec/fixtures" DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --package-path "$W/Engine" --disable-automatic-resolution \
  -Xswiftc -DHP_ROUTE_ENGINE_QA --filter \
  'AppleSRPAuthenticatorTests|AppleComCryptionChannelTests|AppleSRTPContextTests|AppleSRTCPContextTests|AppleMediaRTPIngressTests|AppleMediaSRTPReceiveContextStoreTests|PosixUDPChannelAdoptedDescriptorTests|DirectKeyTests|ProtectedTransportTests|testAutomaticSecurityKeepsMacAuthenticationWhenAppleSRPIsAlsoOffered|testMacAuthenticationHasHigherPriorityThanAppleDH|AppleMediaFeedbackTests|AppleMediaReceiveBandwidthEstimatorTests|testNativeScreenSharingReceiverFlagsTrackSixtyFPSCapability|testReceiverFlagsClearCursorBitWhenServerSendsCursor|TaggedVideoTests|HEVCPresentationTimelineTests|CompoundHEVCDONReorderBufferTests|SequentialHEVCAccessUnitAssemblerTests|VNCDiagnosticsTests|ControlSocketTests'
```

The generator verifies the indexed profile, six patches, added sources,
license and SwiftPM lock. It checks the final Sources and Tests trees in
the new directory. Use `--verify` to repeat the output check in place.
The mutation tests operate only on temporary copies. This check excludes
compiler output and package-manager state. It does not audit the resolved
dependency checkouts or establish trust in the original sources.
The independent calculation uses the system OpenSSL binary and Python on
public test material. It never writes fixtures. The transport tests use
scripted control streams and local datagram socket pairs. A separate
control test uses IPv4 and IPv6 loopback listeners with ephemeral ports,
temporary public keys and rejected synthetic logins. It imports the same
numeric TCP stream and one-time key comparison as the iOS QA target. The
RFB adapter is also available in a separate iOS QA configuration. The decoder
tests need a Mac with HEVC encoding, decoding and Metal. They generate
two-tone frames locally and use no Mac login or captured media. The
offline transport test target also links the rendering library so the
same tests can check protected delivery through VideoToolbox. The harness
supplies an explicit source map for a single picture and four regions.
It does not infer a real Mac layout. Keep this package separate from
the installed probe and all shipping targets.

To compile the six decoder files into a separate unsigned QA app, use a
current managed Standard device build as described in the
[device procedure](../../docs/ios-high-performance-status.md#shared-viewer-and-exact-sizes).
Point `--decoder` at the verified `$W/Engine` directory. The QA app has no
packet source, Screen Sharing engine login or input grant for this decoder.

For combined SSH, direct TCP and protected UDP checks, pass the verified candidate to
the opt-in transport variant instead. Use current managed Standard runs,
stable Xcode and the existing simulator reservation procedure. Run one
reserved simulator at a time. Only ephemeral synthetic accounts and local
loopback servers participate in these tests.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 -B scripts/verify_terminal_pro_simulator.py --build "$SIM_RUN" \
  --transport "$W/Engine" --simulator "$SIMULATOR_UUID" --test-diagnostics never \
  --only-testing DirectClientTests/DesktopSSHTransportTests
python3 -B scripts/verify_high_performance_device.py --build "$DEVICE_RUN" \
  --transport "$W/Engine"
```

Both variants regenerate or verify the private library and check the
existing package pins, license and linked symbols. The unsigned device
check performs no installation. The [iOS-specific patch](../../Native/Dependencies/HighPerformance/ios.patch)
applies only to the transport projection and is independently indexed
alongside the package digest. It cannot enable this engine in Standard.
Do not use these tests as evidence of LAN delivery or host recovery.

For a Standard rollback check, reuse the current managed simulator run
and reserve one simulator at a time. The following example exercises
the Standard viewer over SSH, concurrent file transfers and input.

```sh
python3 -B scripts/verify_terminal_pro_simulator.py --build "$SIM_RUN" \
  --standard-only --simulator "$SIMULATOR_UUID" --test-diagnostics never \
  --only-testing DirectClientTests/DesktopSSHTransportTests \
  --only-testing DirectClientTests/DirectFilesTests \
  --only-testing DirectClientTests/ViewportTests \
  --only-testing DirectClientTests/SessionControlsTests \
  --only-testing DirectClientTests/TextComposerTests
```

`--standard-only` excludes the experimental renderer, startup policy,
transport and their test sources. Omitting both options still includes
the private renderer and startup policy for isolated presentation tests.
Only `--transport` adds the protected transport. The two explicit modes
verify their linked application and preserve the project, report and
test log beside the result bundle under `$SIM_RUN/QA`. Keep that evidence
outside the repository.

The focused `DirectClientTests/DesktopSSHTransportTests/testSSHBoundProtectedPicture`
test needs HEVC encoding and decoding plus Metal on the simulator host.
It generates two-tone pictures at runtime. The signed-in Mac, phone
Keychain and saved probe login are never involved. Only the XCTest bundle
gets the indexed synthetic packet writer and picture generator. One
negative case changes the first protected control record. Two positive
cases use one full picture or four regions. Confirm their orientation and
ordering through the existing viewer's composition path. This picture
test does not grant input or report a physical presentation.

Use `DirectClientTests/DesktopSSHTransportTests/testProtectedViewerInputWithFiles`
to check the development session through the UIKit viewer. Run it with
the same transport command above. Only the test bundle injects the
drawable receipt, after validating the actual decoded replacement picture.
The loopback peer compares the ordered input batches with
`iosTransportQA.viewerInput` after decrypting the protected control
records. A separate Python check rebuilds those examples. No physical
Mac receives this input. Do not interpret a local write as a remote effect.
The isolated phone app and Standard build do not include this adapter.

For gesture coverage select both
`DirectClientTests/DesktopSSHTransportTests/testProtectedViewerGesturesWithFiles`
and `DirectClientTests/NativeGestureTests`. The first uses the protected
viewer and the same loopback setup. It checks the inner events against
the indexed Standard scroll examples plus the public command 16 vectors.
The second covers Standard, including remote pinch in Trackpad & Keyboard
mode. Keep Desktop pinch local. Run `verify_candidate_vectors.py` to
check the fixture hashes and reconstruct the command bitmap, scroll fields,
drag coordinates and encrypted input examples independently of Swift.

For the cursor path run `DirectClientTests/CursorStreamingTests` with
`DirectClientTests/DesktopSSHTransportTests/testProtectedViewerCursorWithFiles`
and `DirectClientTests/DesktopSSHTransportTests/testProtectedCursorEvictionAndLocalRevision`.
The latter two require the protected transport. The synthetic peer sends the
indexed cursor records after the replacement display has been confirmed.
Check the image bytes, hotspot, position ownership, cache eviction and
retirement assertions. Rebuild the encrypted examples with the vector
verifier above. Use a physical test to judge alignment with the Mac.

For background return select
`DirectClientTests/DesktopSSHTransportTests/testProtectedViewerRecoveryWithFiles`
with the transport. Include `DirectClientTests/SessionLifecycleTests`,
`DirectClientTests/RecoveryTests` and `DirectClientTests/SessionActivityTests`
in the regression selection. Use the indexed cases for renewed eligibility,
key rotation, denied return, cancellation and cleanup. Check both display
releases and the one pending SFTP transfer. The loopback peer cannot
confirm that macOS actually restored the display or speakers.

Run `DirectClientTests/HighPerformanceRouteTests/testAdmissionOnEachLaunch`,
`DirectClientTests/DesktopSSHTransportTests/testProtectedPathChanges`
and the background return test together for network changes. The hosted
policy supplies an ephemeral generation and route class. Check the
original Standard channel before the key query, cancellation after the
query, and the second presentation on an established stream. During
return, change the class while waiting for cleanup or replace one LAN
with another before login. Also try a fresh VPN snapshot on entry.
These tests leave the device's real network unchanged.

For deliberate display changes select
`DirectClientTests/DesktopSSHTransportTests/testProtectedViewerSwitchWithFiles`
and `DirectClientTests/DesktopSizeTests`. Include a phone for Device Portrait.
The hosted viewer records the existing menu and alert declarations, then
drives their confirmation handlers. The loopback peer checks a protected
release and a held Files read. Two cases also run the Standard coordinator
with the same synthetic peer after the first SSH connection closes.
Allow the full Mirror cleanup interval. The size cases in this method
check staging only.

Run `DirectClientTests/DesktopSSHTransportTests/testProtectedVirtualReconnect`
to follow a confirmed size change on the same viewer through a second
connection. Check `iosTransportQA.virtualReconnect` on both phones and
iPad. The synthetic Mac confirms the new size, receives one corner click
and sees no input on the retired connection. Exercise the changed-key and
lost-control cases as well. Verify actual menus, physical presentation,
rotation, cursor, transfer interruption and Mac recovery on devices.

For the full connection action select
`DirectClientTests/DesktopSSHTransportTests/testProtectedCoordinatorLaunch`
and `DirectClientTests/ClientAdditionsTests/testStandaloneInputOnlyStartsAndResumesWithoutADesktopImage`.
These tests inject temporary policy, timing and loopback media sockets in
the hosted simulator. Check the counters against `iosTransportQA.coordinator`.
Include `DirectClientTests/DirectConnectionTests` and
`DirectClientTests/FrameReadinessTests`. The simulated Mac sends the
Standard viewer a virtual layout and an image in two parts. Keep the
last row pending while verifying that input, readiness and writes of the
new size remain blocked. Check both colors after the real Standard
decoder finishes. Device Portrait runs on phones only. The protected
path uses a synthetic drawable receipt and host recovery decision.
Do not infer device eligibility or production deadlines from these results.

For Copy Text include `DirectClientTests/ScreenTextTests` and
`DirectClientTests/ScreenTextSelectionTests` on both builds. Add
`DirectClientTests/DesktopSSHTransportTests/testProtectedCopyText` on
the transport build. The test generates two pictures in memory and
uses the same coordinator as the other launch tests. Confirm the first
two light regions in the overview and full image, then the opposite
regions on Back. Run the indexed interruption cases, including a
disconnect on each side of the input release. Check that the app
shows recovery immediately if the review hasn't opened. If it has
opened, verify local copying and use Back to see recovery.

On a physical device use a nonprivate desktop with a moving clock.
Check that the overview tracks the live desktop, then open Copy Text.
The clock in the review should stay fixed and word selection should
work. Return to the live desktop and confirm the displayed time has
advanced. Exercise the same disconnect and interruption cases on both
engines. Record only outcomes, never the recognized text or images.

For startup measurements also run
`DirectClientTests/DesktopSSHTransportTests/testLaunchMeasurementIsRelativeAndOneShot`
and `DirectClientTests/DesktopSSHTransportTests/testFirstUseTrustApprovalCancellationAndChangedKeyInNormalCoordinator`.
The transport QA host can install `Coordinator.observeLaunch` before
connecting. Use a fresh observer sink for each comparison. The observer
receives one summary after the action finishes. Only the caller sees it.
Do not send the summary to the display diagnostic file or use it to
choose the next route.

Read `offsetsMS[.finished]` together with the outcome. For successful
launches it measures from coordinator entry through viewer readiness.
`trustMS` is available only when the operator answered the SSH prompt.
`retirementMS` measures retirement through confirmation, before opening
the new Standard channel. `selectionToReadyMS` includes the remaining
work through the Standard or protected desktop. It is a duration within
one launch. The paired comparison below requires two separate launches
and a common physical start point. Keep failures and unresolved cleanup
in the results. Never infer a display or audio restoration from timing.

For ongoing video, select
`DirectClientTests/DesktopSSHTransportTests/testProtectedPresentationMeasurements`.
Also run the Copy Text, coordinator, display switch and foreground return
tests. They check different ways an observation can end. The test injects
drawable times and intentionally stalls one synthetic update. Never use
these numbers to rate a device or network.

On a transport QA device, the test driver can set
`DesktopProtectedLaunch.Policy.observePresentation` before the action.
Use a separate sink per action. Do not retain the viewer in the closure.
Accept the final callback after disconnect before closing the comparison.
The driver receives aggregates only. There is no automatic logging or
change to the existing probe. Use the moving desktop target and hold
the app in front without switching displays or opening other controls
for a timed run.

* Compare `frames` and `drawableSpanMS` with `framesPerSecond`. The rate
  uses the intervals between receipts. One picture gives no rate.
* Report `longestGapMS` and `gapsAtLeast250MS` even when the rate is high.
  An idle source can have long gaps. Use the moving target throughout.
* Check `callbackTailMS` against `callbackWindowMS` for silence before
  the observation ended. These durations use the receiver's continuous
  clock. Keep them separate from drawable times. A single early picture
  followed by silence can otherwise look like a short successful test.
* `unpresentedBetween` counts complete decoder updates between the
  endpoints without a counted presentation. It cannot detect source
  or network loss. Record the interval's `end` reason. A review, pause,
  hidden picture, display change or retirement ends an interval. Never
  merge the gap across separate intervals into sustained performance.

Missing observation, missing motion, an unexplained interruption or a
failed connection belongs in the trial report. Keep the independent
visual check and use a common clock for input-to-image latency.

For adaptive video run
`DirectClientTests/DesktopSSHTransportTests/testProtectedAdaptiveFeedback`
in the protected simulator suite. The peer uses ephemeral loopback
sockets. Check both receiver configurations and the return reports on
the virtual display. Expect no confirmed loss for ordered delivery or
for one swapped pair. A three-packet gap must produce a burst of three
followed by two clear reports. Verify a second decoded picture, delivery
of the indexed right click, one protected wake and closed media readers.
Keep the first source-identification packet out of the picture count.
These trials use synthetic content and simulated presentation times.
Check actual bitrate, frame cadence and input latency separately on
the Mac and device.

The same suite contains `testEarlyStandardHandoff`,
`testProtectedSilentHandoffWithFiles` and `testProtectedPortHandoffWithFiles`.
They use a test-only loopback
entry point in the simulator to exercise the actual startup owner.
The silent path provides the viewer before startup and withholds video.
The startup owner arms its deadline before any decoder can bind. Check
that only a complete initial protected exchange followed by silence and
confirmed cleanup can open Standard. Check that an empty datagram
prevents a silent handoff. Keep a Files read pending and hold the
replacement channel in two trials to check revocation. The port test
uses an OS-assigned loopback port to exercise real bind conflicts on
both requests. Check that the first reader is released before Standard
and generic socket failures cannot repeat a login. The separate
picture case waits for the display request and subsequent protected wake
message. These tests supply synthetic cleanup observations. They cannot
provide a production cleanup acknowledgement or set a production delay.

Run `DirectClientTests/DesktopSSHTransportTests/testProtectedAudioOnlyWithFiles`
with the same viewer and media deadline. The local peer sends synthetic
type 101 packets with the negotiated audio material. Check the accepted
packet and byte counts for one packet and a burst. Require zero video
socket reads and a precise match between authenticated audio and socket
reads through shutdown. The test requires no playback or microphone.

Run `DirectClientTests/DesktopSSHTransportTests/testProtectedDecoderHandoffWithFiles`
in the same suite. The scripted peer supplies the initial desktop,
replacement display and second media answer. A per-instance simulator
hook supplies the first VideoToolbox creation status after HEVC format
parsing. Check both eligible statuses, stale packets, partial control
before or during the protected wake and revocation during cleanup.
The builder checks the binary's platform and confines the hook to
simulator builds. The decoder-only package uses the original six files.

Run `DirectClientTests/DesktopSSHTransportTests/testProtectedDecoderRuntime`
in the protected simulator suite. It feeds a complete picture first and
then applies the indexed `iosTransportQA.decoderRuntime` statuses to the
bound decoder. Check that a late first presentation cannot grant input,
that queued and new clicks are rejected after failure and that the peer
receives the protected wake before shutdown. Recoverable damage must let
the second picture through. Disconnect during failure must produce one
release without a stale recovery alert. No case may open Standard.

Run `DirectClientTests/DesktopSSHTransportTests/testInitialCaptureWithoutReceiver`
in the same transport suite. The test withholds the layout and the
decoder, delivers protected synthetic video on loopback and checks the
display and wake messages at the peer. It covers one and four sources,
retirement, loss of access and a missing layout confirmation. No synthetic
source order is a mapping for a real Mac.

`DirectClientTests/DesktopSSHTransportTests/testProtectedDisplayTransition`
continues through a synthetic display replacement. It supplies a viewer
before connection, sends independently verified control records, checks
the second protected configuration and sends a new full-frame picture.
The startup owner must attach the decoder automatically. Only the XCTest
bundle has the synthetic encoder. Run `verify_candidate_vectors.py` to
check the control chain before running the hosted test. A passing result
applies only to the indexed record shapes.

`DirectClientTests/DesktopSSHTransportTests/testProtectedGeometryHandoffWithFiles`
reuses the initial exchange. The peer sends a separate indexed chain
for each alternate layout. Verify that the configuration alone cannot
authorize Standard, the requested layout stays intact and no alternate
picture reaches the viewer. Check the wake at the peer and both local
socket releases before accepting any replacement channel.

Compare the original and adapted dimensions with the pinned engine for every valid
Standard point size. The comparison checks both backing pixels and points.
It cannot establish which sizes a real host will accept.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc \
  -module-cache-path "$W/size-modules" -D MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT \
  -D MACCOMPANION_VNC_DEVELOPMENT -Xcc -DMACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT=1 \
  -import-objc-header Native/VNC/CompanionVNCDesktopSize.h \
  Native/HighPerformance/HighPerformanceLayout.swift "$Q/Tests/FixedSizeParity.swift" \
  "$W/Engine/Sources/rootshellVNC/API/RemoteDisplaySize.swift" -o "$W/compare-sizes"
"$W/compare-sizes"
```

## Automated observation from build 4

Leave the Mac unlocked, displaying a nonuniform desktop. Close any other
Screen Sharing connection. Enter the Mac login on the device. To reuse it
across launches, select **Remember on this iPhone** (or iPad). The app only
saves after successful SSH verification, direct key comparison, login and
protected control. It uses a single private Keychain item while unlocked,
without synchronization, bound to the configured address, ports and trusted
pin set. Use **Forget saved login** before changing target or removing the
app. The old comparison routes cannot use this item. Without saving, the
login stays in memory only for the requested test sequence.

Tap **Run automatic test** once. Leave the app in the foreground. Observe
three 30 fps trials with a separate SSH and Screen Sharing verification
each time. Each trial lasts up to one minute after the first protected frame.
The viewer samples light approximately once per second, checks for advancing
frames at the correct size, then moves the pointer left and back to center.
The diagnostic counts successful writes without recording input content.
Confirm visible movement independently. No clicks or keyboard events.

In build 8 a single dark sample after both pointer writes pauses progress.
The next sample must show light in both the decoder and composition on
an advancing picture within two seconds. A cached reading cannot clear
the check. The timer never extends past the observation interval to
wait for a recovery. Check the recheck and recovery counts in the
report. Stop the sequence yourself if the desktop goes black.

The app awaits local retirement and checks that the acquired UDP ports can
be rebound. Use each pause (15 seconds in builds 4 and 5, 60 seconds in
builds 6 through 8) to check physical display and speaker
restoration. Tap **Stop sequence** promptly if the mini hasn't recovered.
Stop, interruption, loss of protection, or an unsuccessful trial ends the
sequence. Neither automation nor the report alone proves physical success.
No test starts on launch or foreground return.

## Compare runs

Use a test account already logged into an unlocked Apple silicon Mac.
The operator should be present. Close other Screen Sharing sessions. A
virtual display may temporarily blank the physical display. Verify Apple
High Performance separately and record whether the shipping Standard
client works. Keep the account, Mac, network and display unchanged.

1. Allow Local Network and run **Direct reference**. Re-enter the test
   login if the permission sheet interrupted the run. This reference uses
   Apple SRP over direct Screen Sharing without SSH.
2. Wait for shutdown and local display restoration. Run **SSH + UDP**.
   A match to a pre-existing SSH pin is required before SSH login. Only
   the control stream uses the SSH forwarding channel. UDP sockets are
   connected directly to that SSH peer, with symmetric ports 5900–5902.
   The first two runs use Apple SRP (type 36).
3. Keep the phone in front. When the desktop is visible, tap **Move left**
   then **Move to center**. Check the response visually. Neither button
   sends a click. Verify display and speaker restoration after each run.
4. Read only the test container's Documents/route-*.json files. The
   attempt ID is random. No screen data, account, address, host key, raw
   error text or keystrokes are collected by the report. Retain aggregate
   observations separately from the device and build cache.

**SSH + UDP · Mac Authentication** is a third, independent test. Start it
explicitly only after the preceding session closes. It uses the engine's
Mac Authentication (type 33) inside the verified SSH channel. SSH supplies
host identity in this run. It does not provide a second SRP server proof.
Never treat this run as a direct reference or as an automatic retry.

**4 · Verified direct High Performance** is the independent follow-up.
First verify that the same Mac returns the same type 33 RSA public key
when queried through trusted SSH and directly, stopping before login.
The phone repeats that check for every attempt. After SSH host verification
and login, it requests the Screen Sharing public key over an SSH channel
without sending a Screen Sharing login on that channel. It closes the
channel and connects directly to the same numeric Mac peer. Only the
matching RSA key on that live TCP connection permits the engine to
encrypt the Mac login. No public key from this check is saved. The SSH
host key and Screen Sharing RSA key have different roles.

For this test, confirm `forwarded == false`, `macAuthentication`,
`pinned`, `referenceReceived`, `sshChannelsClosed`, `directKeyMatched` and
the protected video counters. Use `Proof.directRouteProved` for this route.
The SSH control counters are for forwarded sessions only. Verify fresh
video, the requested geometry, pointer response, and local display
restoration separately from the initial media proof.

Since build 3 the live view is outside the scrolling form. On manual run 4,
it samples the protected decoded bands and composed surface at most once
every five seconds at the requested size. Each sample is reduced in memory
to presence of light. The report contains only counts. Zero valid samples
means unknown. Lit output with a black phone picture points to presentation.
Lit bands with a dark composition warrant a compositor check. If both
are dark, inspect the source and decoder before changing the viewer. Verify
with a visible, nonuniform desktop. No brightness threshold determines
whether a real connection is usable.

Use **5 · Verified direct · 60 fps** only for a separate moving-content
trial. It omits light sampling. The layer's first ready signal, its first
positive frame count, the operator's first move request and confirmation of
motion are separate observations. Report the longest uninterrupted interval
of renderer totals minus drops at the requested size. A missing rate means
unavailable. It cannot measure end-to-end latency or certify visible motion.
Retirement time covers the app's shutdown work, not physical Mac recovery.

A forwarded run needs a verified SSH host, both byte directions, Apple
login, a verified encrypted control record and configuration write,
connected UDP, authenticated video, decoding and a complete composed
frame. Check `Proof.routeProved` separately from the 60-second observation,
geometry, visual interaction, closure and repeatability. Fresh intervals
count sampled seconds with new frame commits. A pointer request alone
cannot confirm movement. Failure before UDP opens leaves the return path
untested. With no Mac-side observation, missing packets cannot establish
that the host sent video to loopback.

## Moving desktop comparison

[MotionTarget.html](MotionTarget.html) is an optional local-only target
for the later Standard, 30 fps and 60 fps comparison. The build 8 spacing
trial does not depend on it. Use a full-screen window on the shared Mac
display, with the same display, browser, power state and network across
the three trials. The page has no external assets, network requests,
storage, keyboard listener or click action. Leave other windows covered.

1. Check all three source counters are visible and the orange markers
   move in sync. A visible mix of numbers or offset bars is a reason to
   check band composition. Verify on the receiving display. A camera with
   a rolling shutter can also show two numbers during one refresh.
2. At 2560 × 1600, the probe's **Move left** and **Move to center**
   should light the corresponding circles. Verify the highlight changes
   on the phone. This checks the event reached the remote page. A local
   cursor overlay can move without the page changing. A missed highlight
   also warrants checking the window placement and active display.
3. For cadence use an independently timed observation of the receiving
   display, after sizing settles. Count changes to a consistent three-row
   number, excluding repeats. Do not subtract the first number from the
   last. Skipped numbers are source updates that the observer did not
   see. The five-digit counter wraps and is not a clock. Record stalls
   and mixed readings separately. A browser callback alone does not prove
   a source or receiver presentation.
4. For manual input latency, measure the time from a deliberate pointer
   action to the matching highlight on the same receiving device, using
   a common clock. A requested move timestamp, pointer write count or
   the automatic two-second gap cannot establish this interval. Keep only
   aggregate observations. If independent timing is unavailable, record
   visual results only and leave fps or latency unmeasured.

Run `node --test Experiments/HighPerformanceRouteProbe/Tests/motion_target.test.mjs`
from the repository root to check scheduling, markers, resize and visibility.

### Measuring visible changes

The three light and dark strips encode the draw number, row and pointer
highlight. [OpticalMotion.swift](OpticalMotion.swift) reads an independently
timed view of those strips on the receiving display. The tool runs on a
Mac outside the app. It does not operate a camera or start a connection.

Use only a silent, real-time local MOV or MP4 of the synthetic target,
without personal content. Keep the movie outside the checkout. Exclude
login, notifications and other windows. Use a stationary, upright view
square to the display, with the full page visible and the same framing
throughout. Prefer 120 samples per second or higher for a 60 fps trial.
Do not use slow-motion playback or a movie with a rotation transform.
Use the same observation setup for Standard, 30 and 60 fps.

On Apple silicon with macOS 26 or later, build from the repository root.
Only the optional synthetic movie tests require FFmpeg with libx264 and
ffprobe. They generate their own test inputs.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
E=Experiments/HighPerformanceRouteProbe
W=$(mktemp -d)
xcrun swiftc -parse-as-library -O -target arm64-apple-macos26.0 \
  -module-cache-path "$W/modules" "$E/OpticalMotion.swift" -o "$W/optical-motion"
HP_MOTION_READER="$W/optical-motion" node --test "$E/Tests/motion_target.test.mjs"
"$W/optical-motion" "$MOVIE"
```

If the page occupies part of the view, add `--rect X Y WIDTH HEIGHT`
in movie pixels from the top left. Use the actual page bounds, excluding
bezel, letterboxing and browser controls. The minimum area is 400 × 200.
For a single deliberate action timed independently on the same clock,
add e.g. `--move 1250 left` for a move to the left target at 1,250 ms
from the first sample. Use `center` for the other target. The optional
`delayRangeMS` brackets the transition between a still unchanged sample
and the first matching highlight. It excludes uncertainty in the action
timestamp, camera exposure and scanout. Leave it unmeasured if those
uncertainties are too large.

The reader reports changes per second over the whole observation,
including a frozen tail. Skipped counter numbers count as one change.
Inspect the counts of mixed and unreadable samples. Either can hide motion
or interrupt a hold. A hold counts as long at 250 ms. A clock gap over
100 ms or ambiguous counter order suppresses the rate. Exit 1 indicates
an unavailable rate or requested delay. Exit 2 indicates an invalid
observation or invocation. Only aggregate results belong in evidence.
No result proves source fps, packet loss, physical recovery or admission.

## Paired startup measurements

Use [paired_startup.py](paired_startup.py) offline once both the Standard
and automatic build are available. The isolated probe cannot supply a
Standard comparison. Keep a separate CSV per physical configuration
outside the checkout. Use the following header only.

```csv
scenario,first,standard_ms,automatic_ms,restored
```

Record each pair chronologically, alternating `standard` and `automatic`
as the first launch within each scenario. Collect at least 20 pairs for
`unsupported` and 20 for `udp_unavailable`. Verify the intended failure
stage independently. On an already trusted Mac measure from the same
connection action to the first correctly sized interactive presentation.
Use positive whole milliseconds or `failed` for each launch. Record
`yes` for recovery only when the Mac display and audio recovered after
both launches. Otherwise record `no` or `unknown` and stop live testing
until the Mac is usable. Retain failures in the series. No addresses,
account details, timestamps or content belong in this file.

```sh
cd Experiments/HighPerformanceRouteProbe
python3 -B -m unittest discover -s Tests -p test_paired_startup.py
python3 -B paired_startup.py "$MEASUREMENTS"
```

The script reports the median and nearest-rank p95 of automatic minus
Standard within each pair. A missing series, a failed launch, unconfirmed
recovery, repeated order, insufficient coverage or added p95 at least
2,000 ms returns status 1. This timing check cannot certify the other
release gates.
