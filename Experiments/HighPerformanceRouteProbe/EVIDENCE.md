# Phase 1 route tests · 11 December 2026

**Two consecutive automated sessions displayed the desktop. Attempts 18
and 19 stopped on brightness checks. Phase 1B remains open.** The
[direct follow-up](#direct-control-and-udp-with-an-ssh-verified-screen-sharing-key)
uses SSH for per-attempt host verification and then closes the tunnel.
The original forwarded route below failed on this same LAN.

## SSH-forwarded control with direct UDP

**Do not integrate this route.** The iPhone established protected High
Performance control through verified SSH. The mini addressed both media
sockets to its own loopback interface. The iPhone received no UDP datagrams.

## Scope

- Physical iPhone 18 Pro Max on iOS 27.3 and an operator-selected Mac mini
  running macOS 27.2.1 on a private IPv4 LAN. Stable Xcode 27.2. The
  installed Mac Companion 1.1.5 (205) remained in place alongside HP Route Test.
- Main `e025463`, experimental policy reference `ce98a22`, engine
  `d77ebf5`. See [build and test instructions](README.md) for full pins.
- Single virtual display staged at 1280 × 800 points, 2×, 30 fps, audio
  playback off. No automatic reconnection, Standard fallback or saved login.
  The operator reported Apple's High Performance client works separately.
  Its traffic was not used to attribute results to this probe.

## Nine explicitly initiated attempts

| Attempt | Control and login | Last observation |
|---|---|---|
| 1 | Direct · Apple SRP | Disconnected during negotiation |
| 2 | SSH · Apple SRP | Operator stopped during negotiation |
| 3 | Direct · Apple SRP | Negotiation timed out |
| 4 | SSH · Apple SRP | Disconnected after opening forwarding |
| 5 | Direct · Apple SRP | Disconnected after selecting SRP |
| 6 | SSH · Apple SRP | Timed out after selecting SRP |
| 7 | SSH · Mac Authentication | Protected configuration sent, two UDP sockets, zero received in 30.45 s total |
| 8 | SSH · Mac Authentication | Handshake completed, channel closed before media offer in 1.63 s |
| 9 | SSH · Mac Authentication | Protected configuration sent, two UDP sockets, zero received in 30.56 s total |

The first four attempts had coarser checkpoints. None of the SRP attempts
established a direct video baseline. Their failure cause remains unknown.
The operator then authorized a separate Mac Authentication trial inside
verified SSH. No direct type 33 login or automatic downgrade was used.

## What the final run established

- The iPhone verified an existing SSH host pin. Its forwarding channel to
  the mini's loopback Screen Sharing service carried 2,216 bytes outbound
  and 2,223 inbound. Mac Authentication succeeded. The client parsed a
  media offer, verified an encrypted control record and sent the protected
  media configuration. Both iPhone UDP sockets targeted the SSH peer.
- During that same attempt, 17 active samples of the mini's UDP 5900–5902
  counters showed two loopback destinations on the loopback interface.
  Aggregate outgoing bytes rose from 5,717,560 to 12,795,437, an increase
  of 7,077,877. A separate socket-list check showed two loopback destinations
  and zero LAN destinations. The sockets disappeared after the attempt.
  Only destination categories, counts and byte totals were retained. No
  packet capture or host configuration changes were made.
- The phone received zero datagrams. It could not authenticate video,
  decode a picture, confirm a display size, test pointer movement or complete
  a minute of live video. Every forwarded attempt recorded closure of the
  SSH child and its local bridge. Full display restoration was not independently
  verified. The operator reported an unchanged display in attempt 8.

The engine [queues the virtual display size](https://github.com/kitknox/rootshell-vnc/blob/d77ebf5fc8a4bc72e9219d0fe1a8df4dd033f1ce/Sources/RFBTransport/Session/TransportSession.swift#L1994-L2002)
and [applies it after initial video](https://github.com/kitknox/rootshell-vnc/blob/d77ebf5fc8a4bc72e9219d0fe1a8df4dd033f1ce/Sources/RFBTransport/Session/TransportSession.swift#L8203-L8215).
The tested one-display path never reached that step. Two displays were
not tested. No conclusion is drawn about other macOS versions or networks.

## Forwarded route decision

Keep the shipping Standard route unchanged. A further experiment would
need to establish a protected direct Screen Sharing reference with a
verified host identity and a control peer reachable from the Mac. Do not
assume an independent SSH login authenticates a separate direct connection.
The original direct SRP failure remains unexplained. A separate test below
uses the Screen Sharing public key obtained over verified SSH.

Repository validation passed on stable Xcode, along with 32 focused engine
tests, 12 indexed route cases and five SSH-only admission cases. These
checks establish the harness behavior. Physical acceptance failed.

## Direct control and UDP with an SSH-verified Screen Sharing key

Two pairs of new connections to the same mini compared the type 33 RSA
public key obtained via strict SSH forwarding to the local Screen Sharing
service against the key retrieved directly on the LAN. All four returned
the same 2048-bit RSA public key. Both the full DER bytes and SHA-256
digests matched. Each connection stopped before the Screen Sharing login.
This establishes consistency across these attempts only. No future key
stability is assumed.

The isolated application was updated to build 2. Each run obtains a fresh
reference through a host-verified SSH session, closes the tunnel and checks
the numeric peer and exact key in the direct login exchange. An offline
test with two different ephemeral keys confirmed that the direct side
sent only the key request on mismatch. Separate tests accepted a matching
key and rejected an oversized reply. The 35 focused engine tests and 23
indexed route and admission cases passed.

### Physical result on the same phone and mini

The operator confirmed the test worked. The phone's report from attempt 10
passed `Proof.directRouteProved` and finished normally. The SSH host pin
matched. The phone received a fresh Screen Sharing key over SSH, retired
the forwarding channel and local bridge, and verified the direct peer and
key before Mac Authentication. The direct session accepted the login,
verified an encrypted control record and sent the protected configuration.
The SSH stream did not carry the active Screen Sharing session.

| Measurement | Build 2 · Verified direct High Performance |
|---|---|
| First protected complete frame from Start | 5.220 seconds, including SSH verification |
| Final observed video size | 2560 × 1600 pixels |
| Connected UDP sockets | 2 |
| Inbound datagrams | 35,613 |
| Authenticated video packets | 29,373 |
| Media unprotect failures reported | 0 |
| Decoder outputs / complete frame commits | 2,575 / 2,546 |
| Sampled seconds with new frame commits | 60 of 60 |
| Total elapsed time | 65.833 seconds |

Frame commits count renderer updates. They do not measure the physical
display refresh rate. This run recorded no pointer request. Pointer response
and restoration of the physical display were not independently verified.
This is one successful direct run on a single private LAN. It does not
establish repeatability, performance on other networks or readiness for
automatic selection in the main app.

## Phase 1B · Repeatability

Attempt 11 used build 2 and the same 30 fps configuration on the same pair.
The operator reported a black mini display and a black iPhone picture.
Tapping the pointer button produced no visible feedback. The report
confirms the request only. This is a failed interactive run. The repeat
count is zero. The operator confirmed the iPhone never showed the desktop
and the mini's display returned. Speaker restoration remains unconfirmed.

SSH verification, fresh direct key matching, channel closure, login and
protected configuration succeeded. The first composed protected frame
arrived at 4.712 s. Two UDP sockets received 32,794 datagrams, including
26,546 authenticated video packets with zero reported unprotect failures.
There were 2,335 decoder outputs, 2,329 commits, and new commits in 59
of 60 sampled seconds. The last sampled geometry was 2560 × 1600 and the
report ended at 65.321 s. Build 2 could not distinguish a black source,
composition error or presentation failure. A complete frame and even
continued frame delivery cannot establish a usable desktop.

Attempt 12, also build 2, matched the direct key and reached the end of
the RFB handshake. It stopped on a protocol error at 1.623 s before a
media offer. No video or interaction result can be inferred.

Build 3 added layer readiness, renderer metrics and on-device light sampling.
There is no physical observation for build 3. Build 4 retains these checks,
adds optional local test login storage and a foreground sequence of up to
three trials. Neither build changes the installed Mac Companion client.

### Build 4 · First automatic sequence

The operator confirmed a visible desktop on both completed runs, observed
the cursor move to the center, confirmed the mini's display and speakers
recovered and saw the saved-login indicator. These reports do not establish
the cause of the earlier black picture. The isolated app changed its viewer
layout and added presentation diagnostics between these runs.

| On-device measurement | Attempt 13 | Attempt 14 | Attempt 15 |
|---|---:|---:|---:|
| Fresh SSH reference and direct key match | Yes | Yes | Yes |
| First protected complete frame | 5.318 s | 1.604 s | — |
| First observed 2560 × 1600 surface | 5.318 s | 2.128 s | — |
| First ready layer at size | 5.910 s | 2.128 s | — |
| First positive renderer count | 5.928 s | 2.176 s | — |
| First move requested | 7.465 s | 4.253 s | — |
| Completed pointer writes | 2 | 2 | 0 |
| Authenticated video packets | 31,459 | 31,950 | 0 |
| Detected unprotect failures | 0 | 0 | — |
| Lit samples at decoder and compositor | 58/58 | 58/58 | — |
| Seconds with advancing commits | 60/60 | 59/60 | — |
| Renderer totals less drops per second | 45.93 | 43.03 | — |
| Renderer interval | 59.134 s | 59.331 s | — |
| Reported drops / corruption | 0 / 0 | 0 / 0 | — |
| Local retirement including port check | 427 ms | 437 ms | 17 ms |
| Media ports available after shutdown | Yes | Yes | None acquired |

The display layer can count recomposed updates from individual bands. These
rates exceeded the 30 fps request and cannot establish distinct source
frames per second, visually perceived cadence or input latency. Attempt 14
also illustrates why initial composition is insufficient for readiness.
Attempt 15 passed Mac Authentication and the RFB handshake, then stopped
at 1.580 s before a parsed media offer. No automatic retry, downgrade or
pointer input followed. The sequence failed its three-run objective.

### Build 5 · Saved login and first classified failure

After the app update and relaunch, the operator reported success during
the first run. Attempt 16 completed all 60 seconds with advancing commits,
two pointer writes, 59/59 lit samples at both stages, 13,993 authenticated
video packets and zero reported unprotect failures. First frame 5.267 s,
layer ready 5.855 s, initial positive renderer count 5.870 s and first
move request 7.407 s. The renderer reported 17.26 updates/s over 59.335 s.
The app retired in 436 ms and verified UDP port availability.

After a 15-second pause, attempt 17 matched a fresh key, completed Mac
Authentication and the RFB handshake, and received a video control header
followed by media setup without a preceding accepted protected offer.
The mandatory protection check ended the sequence at 1.056 s before
any media socket, pointer event or automatic replacement. This identifies
the immediate reason for this run only. Earlier coarse protocol failures
cannot be assigned the same cause from their reports. The next experiment
increases the inter-run pause while keeping every protection check intact.

### Build 6 · Early stop during visible video

Attempt 18 on 12 December was the first automated trial at 30 fps.
The operator confirmed a visible desktop throughout, pointer movement
and recovery of the mini's display and speakers. The probe stopped at
35 seconds of video on a dark reading. The trial did not reach the
60-second pause, so it cannot test spacing or count as a completed run.

The installed build was 6. Its offline proof check confirmed fresh SSH
verification, a matching direct key, protected control and video, two
pointer writes and local retirement. First protected picture took
3.141 s, layer readiness 3.654 s, first positive renderer count 3.706 s
and first move request 5.800 s. The app reported 34,239 authenticated
video packets with zero reported unprotect failures, 651 decoder outputs
and 626 complete commits. The renderer reported 17.93 updates/s over
34.076 s with no reported drops or corruption. Teardown took 451 ms
and the UDP ports were available again.

Both the decoded and composed totals were 33 lit samples out of 34.
The totals do not identify whether the two dark observations coincided
or what caused them. One dark reading after pointer automation began
could stop build 6. This evidence does not explain the earlier black
picture on attempt 11. No replacement or Standard session started.

### Build 8 · Rechecking an isolated dark reading

Build 8 keeps the same 30 fps target, 60-second trials, 60-second
pauses and two pointer moves. After both writes only, a dark reading
holds progress for the next independent light sample. That sample
must show light at both stages on a later complete frame within two
seconds and before the end of the trial. A cached reading cannot
clear the check. Pending checks block completion. The report counts
checks and recoveries without storing images. Stop the sequence if the
desktop goes black or the Mac does not recover during a pause.

The standalone suite passed 19 indexed observation cases. The separate
display observer passed 10 cases, including the existing stop at the
first dark reading after input. Both passed route, login and sample
checks. A fresh package built from the same isolated engine sources
passed 61 transport tests and two protocol tests. The development
signature and entitlements were checked locally against build 6.
The generated app retained the same host binding, app identifier,
engine source files and 12 package pins. This checks continuity of
the app configuration. It cannot verify access to a saved login or
the visibility and cleanup of the next physical session.

On 12 December, repository validation passed with stable Xcode 27.2.
The isolated iPhone app was updated in place from build 6 to build 8.
Device receipts confirmed the installed version and launch. All 18
existing report names and modification times matched across the update.
Launch alone starts no Mac session. Mac Companion was left untouched.

#### Attempt 19 · First run stopped at 36 seconds

The operator reported three successful runs and recovery of the mini.
The iPhone inventory showed one additional report. That report identified
run 1 of 3 and ended with a failed brightness recheck. It cannot establish
three consecutive runs or the effect of the one-minute spacing.

The offline check of the device report confirmed a fresh SSH reference,
matching direct key, protected video, two pointer writes, SSH channel
closure and release of both media ports. First complete protected video
took 3.119 s, first ready layer 3.653 s, first positive renderer count
3.706 s and first pointer request 5.759 s. There were 25,576 authenticated
video packets, zero reported unprotect failures, 485 decoder outputs
and 480 complete commits. The renderer reported 12.78 updates/s over
34.964 s with zero reported drops or corruption. Local retirement took
442 ms.

Each light counter recorded 33 positive readings out of 35. One recheck
started and none recovered. Both trials stopped near the same point,
with the video layer still ready. The counters cannot tell us what was
visible on the phone at either sample. Neither report permits a next
automatic trial. Keep the same stop rule and compare with a continuously
moving, well-lit source before changing the sampling policy again.

### Build 7 · Offline display observations

On 12 December, the optional observation project compiled for generic
iOS Release with stable Xcode 27.2, signing disabled and no Mac target.
The default generator reproduced the build 6 engine Sources tree. The
optional engine added the observer and changed only TransportSession
in that tree. The iPhone stayed on build 6.

The generated package passed 62 focused transport tests and two protocol
tests. A scripted peer delivered the indexed protected display records
and two media configurations over an in-memory control stream with Unix
datagram pairs. The observer produced all 13 expected labels in order,
including the initial physical display, virtual display request,
replacement layout and first source in each configuration. An invalid
packet before the first source produced no source label. Disconnect
after retirement left the sequence unchanged.

Both standalone proof suites passed. The optional suite also checked 11
layout variations, truncated input, the reporting limit, route and trust
conditions and retirement. These are synthetic checks of the reporting
path. They do not establish the sequence used by the mini, live UDP
delivery, presentation or restoration. No build 7 run counts toward
build 6 repeatability.

### Offline checks

Stable Xcode 27.2 passed 63 focused tests on the patched engine (61 transport
and two protocol tests). They cover key comparison before login, oversized,
missing and malformed replies, cancellation after comparison, a single
rejected login, media protection and receive context handling. The indexed
synthetic SRTP and SRTCP cases use [RFC 6188 §7.2](https://www.rfc-editor.org/rfc/rfc6188.html#section-7.2)
test material with independently calculated packet bytes. The tests reject
wrong keys and modified feedback. Two more checks against independently
calculated control records cover key and IV unwrapping, chained records,
incomplete framing, a different session, changed data and an incorrect
second counter. They do not establish the complete Apple
control exchange, key possession, media binding, replay protection or
real-device recovery. See [readiness](../../docs/ios-high-performance-status.md).

### Separate offline transport candidate

The [candidate](README.md#offline-candidate) is a Swift package with no
installed viewer. Its changes are absent from build 6. A second generation
matched the tested Sources, Tests, license, package manifest and SwiftPM
lock byte for byte. Stable Xcode 27.2 passed 106 focused transport and two
protocol tests. There was a BigInt manifest warning for the deprecated
watchOS 4 target. The [independent calculation](verify_candidate_vectors.py)
reproduced the indexed control, SRTP and SRTCP bytes with OpenSSL and
Python. It does not independently validate the proprietary login protocol.

The [synthetic session test](Tests/ProtectedTransportTests.swift) passed
in the suite and in five additional runs. Each execution created ten
disposable scripted peers. It used in-memory streams for the reference
query and direct login, then local datagram socket pairs. No SSH handshake,
LAN delivery, decoding or presentation was involved in this test.

| Synthetic condition | Observation |
|---|---|
| Matching peer, key and session | The protected offer led to two sockets and four distinct sets of media material. One video packet authenticated. A packet under a different key and a duplicate did not advance acceptance. |
| Missing or different peer, different public key | Stopped before the login write. |
| Session choice, wrong session material, altered control or missing envelope | Stopped without opening a media socket. |
| Second port busy | The first socket closed. No media configuration was sent. |
| Cancellation while handing off the second socket | Retirement waited for the late handoff. Both descriptors were closed on return. No media configuration was sent. |

The candidate rejected a second connect on the same transport, blocked
clipboard, file transfer and input without a presentation owner, and
released its stored login references. Tests checked descriptor closure
and the absence of short, plain Receiver Reports on the synthetic links.
The stricter envelope, counter, session choice and port assumptions and
the removal of the initial plain keepalive all need real Mac testing.
These results do not count toward the three consecutive physical runs.

### Offline decoder and hosted presentation

The next isolated revision preserves each picture's RTP timestamp, SSRC,
stream and media generation through VideoToolbox. Regeneration matched
the indexed hashes for 154 source files and 107 test files. Stable Xcode
27.2 passed all 130 selected Swift tests, including 106 transport, two
protocol and 22 rendering and packet ordering tests.

The [round trip](Tests/TaggedVideoTests.swift) generated an HEVC picture
from two local gray regions. The initial run decoded 640 × 480 with the
correct source and timestamp, then the frame assembler rejected the native
lossless 8-bit 4:2:0 video-range pixel format (`&8v0`). With support for
that format, a Metal-backed Core Image context sampled a light upper
region and a dark lower region with the correct orientation. An access
unit buffered before its parameter sets also passed. Four independently
tagged regions arriving in order 4, 1, 3, 2 completed one update. The
decoder rejected a feed after stop.

All four new decoder tests passed in five additional executions. The
checkout verifier matched all seven SwiftPM source trees and their origins
before and after the final 130-test suite. The disposable device package
used only six pinned video sources and inert logging declarations.

The hosted tests used real viewer windows and synthetic drawable receipts.
The unsigned device build linked the decoder and presentation code with
no candidate transport. No login or physical presentation occurred in
these checks. They do not explain the earlier black screen on the phone
or prove real Mac source ordering, protected delivery or sustained fps.

### Protected video through VideoToolbox

The [offline integration tests](Tests/ProtectedTransportTests.swift)
connected the synthetic peer to the decoder through the negotiated
datagram sockets. The video path verified the session and protected
configuration before accepting a packet. A single 640 × 480 picture
passed through batch authentication. Four 640 × 480 regions arrived
in order 4, 1, 3, 2 through the individual datagram path. The decoder
produced a single complete 640 × 1920 update. Both cases preserved the
expected timestamp. The initial four-region test used identical pictures
and could miss a source swap. The revised test uses all four combinations
of light and dark upper and lower halves. Rotating the source map by one
region in a disposable test copy produced 18 failed color comparisons.
The original map passed with the same four patterns.

Audio stayed out of the video callback. Crossed receive keys, the wrong
socket or payload type, an unassigned source, an unrelated session and
replay produced no additional video. The generic callbacks stayed idle.
Cancellation revoked the receiver while socket adoption was suspended.
Stopping before login also released the receiver exactly once. The
receiver could not be replaced on that transport.

Stable Xcode 27.2 passed 133 selected Swift tests. The two new picture
tests and pre-login retirement test passed five more times each. The
seven dependency checkouts matched before and after. A fresh generation,
eight Python tests, three motion-target tests and the independent control,
SRTP and SRTCP examples passed. The updated unsigned device QA app linked
only the decoder and shared viewer code from this path.

These checks used local socket pairs and predeclared source maps. They
establish no real SSH handshake, LAN interoperability, physical display
update or input permission. The installed probe and attempts 1–17 are
unchanged. The physical repeatability gate remains open.

### Offline diagnostics

The next offline package disabled the independent host log relay and
the sensitive debug settings in the library. Stable Xcode 27.2 passed
136 selected tests, including the picture tests and three diagnostics
checks. In-memory options could not enable any of the 12 indexed traces
or dumps. An attempted relay installation remained inactive and received
no records at any level. No diagnostic files were requested. The unsigned
device build selected the same six video sources, with inert logging and
no transport. Both Standard builds excluded the candidate and decoder.

### Numeric TCP and SSH ownership

The first hosted run of the 12 indexed stream cases found duplicate
notifications for a failed dial and blocked write. Operations after
local close also returned the earlier failure. After the fix, the idle
disconnect callback ran once, active I/O received its own result and
later sends reported closure. The suite also covered partial replies,
blocked writes with reverse traffic, bounded transfers, cancellation,
one dial, explicit refusal and ordered IPv4 and IPv6 reads.

With a temporary SSH server on loopback, the iOS test obtained a public
key from the forwarded channel, joined the child, checked the same key
on an independent local TCP stream and lost the SSH parent during a
pending read. The stream closed and no login followed. This is an
ownership test outside the automatic route selector.

The separate [pinned-engine checks](Tests/ControlSocketTests.swift) used
one TCP socket per scenario, an ephemeral loopback listener and a scripted
reference. They counted bytes without recording any login content.

| Local TCP scenario | Public query bytes | Synthetic login bytes |
|---|---:|---:|
| Different port at adapter handoff | 0 | 0 |
| Changed key or invalid key framing | 27 | 0 |
| Ownership revoked at comparison | 27 | 0 |
| Matching key and rejected login, IPv4 | 27 | 398 |
| Matching key and rejected login, IPv6 | 27 | 398 |

Each listener observed one connection and one close. A second adapter
could not claim the same socket. No media socket opened or login was
retried. The shared comparison consumed the reference once. These tests
do not establish successful direct login, a real SSH-to-media handoff,
timing on the LAN or physical restoration.

### Integrated iOS transport

The [opt-in iOS suite](../NormalVNCViewportQA/DesktopSSHTransportTests.swift)
used a synthetic SSH server, freshly generated RSA public keys and a
separate loopback TCP peer. The iPhone simulator passed the following
twelve cases with the [restricted library](../../Native/Dependencies/HighPerformance/ios.patch). The
engine and viewer in the installed phone probe are unchanged.

| Endpoint or response | Direct public query bytes | Synthetic login bytes | Observation |
|---|---:|---:|---|
| Different port when claiming the stream | 0 | 0 | Closed before protocol negotiation |
| Changed key, malformed length or owner revocation | 27 | 0 | Stopped before a credential response |
| Matching key and denial | 27 | 398 | Rejected once and retired |
| Session selection, observe only, missing capability prefix or missing virtual display command | 27 | 398 | No accepted desktop event |
| Desktop handshake without a protected offer | 27 | 398 | Setup deadline closed the stream |
| Cancellation after the desktop handshake | 27 | 398 | Local shutdown joined and SSH remained active |
| SSH loss after the desktop handshake | 27 | 398 | Direct control closed while waiting for proof |

Every case used exactly one public-key child and one direct connection.
None opened a media socket. Synthetic ServerInit came from the indexed
profile. No credential responses were saved. Tests supplied the
preconnected stream to the adapter below automatic route selection.
This cannot establish a usable desktop, successful protected control or
video through that adapter on a real host. The separate offline Swift
tests still cover a synthetic protected session through VideoToolbox.

The generic unsigned device build included the adapter, restricted
transport and decoder, and retained the existing app package pins. The
QA library omitted the engine's default connector and both extra NIO
packages. The isolated tests and device compile have no route to enable
this configuration in the release application.

### Protected picture in the hosted viewer

The [hosted picture test](../NormalVNCViewportQA/DesktopProtectedPictureTests.swift)
used the [same SSH test suite](../NormalVNCViewportQA/DesktopSSHTransportTests.swift).
The iPhone simulator completed one fresh SSH public-key query and one
direct connection for each of three synthetic cases. The test used
ephemeral TCP and UDP ports on loopback. The viewer policy used an
in-memory private route and an explicit 2560 × 1600 source map. No
connection to a physical Mac or phone took place.

| Case | Observed result |
|---|---|
| Changed first control record | The desktop handshake succeeded. Neither UDP socket opened. |
| Single source | One protected full-size picture passed both light and dark pixel checks. |
| Four regions | Four 2560 × 400 bands arrived out of order. One composed update matched the expected timestamp, positions and orientations. |

Both valid cases required verified control and media setup before
registering a single receiver. The stale layout and duplicate registration
were rejected. A video packet before registration, the wrong route and an
altered tag produced no complete update. A replay produced no second
update. Direct teardown completed with SSH still active. Input stayed
disabled throughout.

In the first run both valid cases reached authenticated UDP. VideoToolbox
returned one full-size buffer and four region buffers, all video-range
10-bit bi-planar 4:2:0 (`x420`). The update and viewer format checks
excluded these buffers. After adding that format to both checks, the
pixel tests passed. A separate test checked both stages with five formats,
including rejection of a single-component buffer. This result does not
identify the cause of the earlier black picture in the separate phone probe.

The test verifies composition using Core Image and Metal. It cannot
establish physical presentation, display restoration, live source mapping,
input, sustained frame rate or automatic fallback on a real network.

### Startup handoff on the same SSH parent

The [hosted transport tests](../NormalVNCViewportQA/DesktopSSHTransportTests.swift)
used the opt-in QA library and the simulator's synthetic IPv4 loopback
peer. They exercised the startup owner through its real key query,
direct TCP connection, retirement and replacement logic. Normal route
selection still excludes this endpoint. The test provided ephemeral UDP
pairs and a synthetic host. No physical Mac configuration was changed.

On 12 December the phone simulator reproduced a gap in the first six
protected trials. Those trials installed an explicit decoder binding
before checking for silence. When the same peer sent the indexed physical
layout and first answer without any UDP or artificial binding, startup
stopped without a Standard handshake. A live client has no source map
at that point. The revised owner arms the timer at media configuration
and requires the protected physical layout and full answer before inferring
silence. The test supplies the viewer before connecting. No test callback
starts the timer or supplies a source map.

| Observation on the iPhone simulator | New Standard handshakes |
|---|---:|
| Only Standard offered on the forwarded connection | 1 |
| Direct TCP refused after a fresh SSH key query | 1 |
| Same refusal followed by a late integrity failure | 0 |
| Verified first exchange, no UDP, no receiver and confirmed local cleanup | 1 |
| Damaged video tag, empty datagram or traffic on the other socket | 0 in each case |
| Absent, partial or corrupted answer, or a partial next record | 0 in each case |
| Cancellation, revocation or viewer replacement while waiting | 0 in each case |
| Missing display cleanup confirmation | 0 |
| Revocation, cancellation, changed viewer or late integrity failure during cleanup | 0 in each case |
| Changed viewer or late integrity failure with a replacement child pending | 0 in each case |

In the 18 protected cases one 4096-byte Files read was held across
retirement and completed with the expected bytes. Each used one SSH login
and one key-only query. Both UDP receive addresses could be rebound after
the engine closed. For the successful replacement the viewer had drained,
the direct peer had observed closure and the new child used the same
SSH session. In the two delayed-open cases the server saw the second
forwarding request and the late child close without application data.
The 750 ms test deadline is unrelated to the rollout latency target.

An empty datagram originally allowed a second login. The receive loop
counted only payloads with positive length. The restricted iOS package
now records a zero-length receive as traffic without passing it to the
decoder. After the serial reader stops, a nonblocking peek checks for a
queued datagram immediately before close. An uncertain receive result
also blocks the handoff. The previously failing case now stops after
the protected login. A separate package test rejected substitution of
the original UDP reader.

The initial run incorrectly expected a wake message on a silent connection.
The engine stages the virtual display until the initial video sources
arrive. The corrected check requires no display or wake command in the
silent case. A separate four-region run observed the protected display
command after initial video and a protected SetEncodings wake message
before normal TCP shutdown. The test peer checks command types in memory.
Only a physical test can establish whether the Mac's display arrangement,
speakers and local usability recovered. No automatic product path is enabled.

### Verified audio without video

On 12 December the iPhone 17 simulator initially stopped on both a
single protected audio packet and a burst of eight. The only accepted
case had been total silence. The revised engine accounts for each fresh
type 101 packet and its wire bytes after the protected answer and
physical layout. It checks a single audio source and a matching context
and socket. Before opening Standard it compares the authenticated count
with processed traffic and the independent final count on each reader.
Queued data, an empty datagram or an uncertain close prevents handoff.
No audio is played or retained.

All 12 local trials completed the original 4096-byte Files read.
The single packet and the eight-packet burst matched the peer's byte
counts and each opened one new Standard child on the same SSH parent.
Wrong context, wrong port, wrong payload type, replay, damaged tag,
second source, an empty datagram after audio, noise on the video port,
missing answer and cleanup refusal opened none. No display was requested
and no picture or input was admitted. This does not establish real Mac
audio traffic patterns or speaker recovery.

### Occupied ports before configuration

On 12 December, a real second-socket bind conflict on the iPhone 17
simulator reproduced a stalled retirement. The direct peer observed
closure but the startup owner had no cleanup completion and requested
no replacement. The owner had retired the attempt inside the provider
before the engine finished adopting or abandoning the socket.

The revised test exercises 12 cases with the same scripted SSH parent
and direct peer. A second socket holds an OS-assigned loopback port to
make the regular media bind fail on demand. No trial binds a Screen
Sharing port. Each trial keeps a 4096-byte Files read pending and checks
the returned bytes. The media timer budget is 30 seconds while the test
allows at most ten seconds for the decision.

| Observation on the iPhone simulator | New Standard handshakes |
|---|---:|
| First or second media port occupied with cleanup confirmed | 1 each |
| Unclassified local failure or canceled provider | 0 each |
| Altered offer or incomplete following control record | 0 each |
| Packet queued on the first socket | 0 |
| Access revoked while binding or no replacement handler | 0 each |
| Refused cleanup, viewer change or late integrity failure | 0 each |

Both successful replacements used one fresh child on the original SSH
session. The first reader could be rebound before taking Standard when
the second port was occupied. No trial sent a media configuration,
display command or wake message. This covers the initial protected
offer only. No user-facing route, deployment or physical acceptance
follows from these simulator checks.

### Decoder creation after the display change

On 12 December the iPhone 17 simulator exercised 11 first-session
creation failures with a synthetic SSH parent, fresh key query, direct
control, two real loopback UDP sockets and an outstanding 4096-byte
Files read. A locally encoded picture supplied the HEVC parameter sets
after the protected replacement display and second media answer. The
simulator injected a status into that decoder's first creation call
after CoreMedia parsed the format. The test used no physical host.

The first run unexpectedly stopped in the two eligible cases. The
existing transition test sent duplicate packets around the second
answer, and the engine recorded a media protection failure. The clean
cases now omit those sends. The replay trial retains them and still
requires a stop. No protection check was relaxed.

| Condition | New Standard handshakes |
|---|---:|
| Decoder temporarily unavailable or missing at the confirmed size | 1 each |
| Unrelated status or incorrect coded dimensions | 0 each |
| Stale packets, partial control before shutdown or during wake | 0 each |
| No replacement handler, cleanup refusal, late integrity failure or viewer change | 0 each |

Every case checked two configurations, one display request, receipt of
the protected wake, removal of the receiver and surface, release of both
UDP sockets and completion of the original Files read. No trial
presented a picture or admitted input. Both replacement handshakes used
new children on the original SSH parent. Host cleanup was simulated.
This cannot establish how often hardware decoders are unavailable, the
latency of replacement, or whether a real Mac restores its display.

### Confirmed alternative display size

On 12 December the iPhone 17 simulator first reproduced a stop on both
consistent alternative sizes and on an identical repeated report.
The earlier display parser treated every nonmatching size as invalid.
After the change all 17 synthetic trials passed. The independently
checked control records use the initial physical display, one display
request, a new virtual ID and matching point and backing rectangles.
The requested size remained 2560 × 1600 throughout.

| Result on the synthetic peer | New Standard handshakes |
|---|---:|
| 2048 × 1280, 2880 × 1800 or a repeated identical smaller layout with a complete second media exchange | 1 each |
| Conflicting alternatives, an alternate after an exact report or reserved fields | 0 each |
| Too small, rotated or unaligned reply | 0 each |
| Missing or damaged answer, or incomplete record while waking | 0 each |
| Missing replacement handler, cleanup refusal, viewer change, late integrity failure or access loss | 0 each |

Each trial verified one display request, no alternate binding, no
presentation or input, UDP reader retirement and an uninterrupted
4096-byte Files read. Successful trials observed the protected wake and
used one fresh Standard stream on the same SSH parent. The scripted
peer cannot confirm whether macOS actually offers these variants or
restores the display before a replacement session.

### Initial capture before layout confirmation

The integrated transport QA engine originally discarded all video before
receiver registration. This also suppressed the signal that the Mac had
started its initial capture. The staged virtual display request could
therefore depend on a confirmed layout that had never been requested.
On the iPhone 17 simulator, the new loopback test observed zero requests
instead of one for both the 2560 × 1600 and 5120 × 2880 initial captures.
The peer also saw no wake on those two runs. This reproduction applies to
the integrated QA package. The separate physical probe uses a different
engine and these results do not explain the black picture on attempt 11.

The revised test passed all five cases on the same simulator. The
requested display was 2560 × 1600 in each. Neither a damaged tag nor
delivery to the audio socket completed the source set. In the four-source
case, three distinct sources plus duplicate and replay traffic produced
zero requests over 500 ms. The fourth permitted one request. One valid
source sufficed for the smaller initial capture. Further packets triggered
no additional request. The peer saw the protected wake on shutdown.
Retirement or lost access during the 350 ms delay yielded zero commands.
Withholding the new layout through a 1.8 s test budget ended in a wake
and automatic shutdown. No case bound a decoder, revealed a picture,
enabled input or opened Standard. Both UDP readers retired and the held
SFTP read finished on the same SSH connection.

The test does not identify the host's actual virtual display or map its
sources to regions. Those checks, visible presentation, usable input
and physical display and speaker recovery still need independent evidence.

### Protected display transition

The hosted iPhone 17 test completed 15 synthetic sessions. Each opened
one SSH connection and one direct connection. A held Files read completed
on that parent after the media readers retired. No Standard login occurred.
The five protected server records after the initial offer and the 11
rejection variants have independent checks of their chained ciphertext,
packet counters and framing in `verify_candidate_vectors.py`.

The positive case used the same dimensions for the initial and requested
desktop. The peer sent a protected physical layout with ID 41 and a
media answer. After command 29, it reported a single virtual display with
ID 44, 1280 × 800 points and 2560 × 1600 backing pixels, then renegotiated
on the same port pair. The peer checked for a fresh video key. Traffic
before the second answer and a packet from the old configuration did
not establish a binding. One authenticated source in the new single-picture
configuration allowed automatic decoder attachment to the original viewer.
The test checked a full decoded update and the orientation of the two
light levels in the composited image. A second source stopped the attempt.

The peer separately sent a stale ID, a physical display, lock flags,
wrong point and backing sizes, a cropped rectangle, an incomplete list,
an unknown version, premature media messages and an extra rectangle.
All 11 cases stopped without a binding. Replacing the viewer session
during the transition caused a protected wake without attachment. A
decoded frame without a presentation receipt expired on the original
three-second test deadline, retired the surface and sent a protected
wake. No simulated frame granted input.

These are local synthetic exchanges. A Mac has yet to confirm this
particular record sequence and the single-picture assumption. Display
confirmation supports neither multi-monitor selection nor multi-band
placement in this profile. The four-band simulator test uses an explicit
map. No physical presentation, change to the isolated phone probe or
production admission follows from the hosted checks.

## Protected viewer input

The isolated iPhone probe has a separate [build 6 check](#build-6--early-stop-during-visible-video).
These results come from a separate hosted simulator test using the
development transport and existing UIKit viewer. No remote Mac or stored
login participated.

In `testProtectedViewerInputWithFiles` each of four fresh loopback
connections held an SFTP read on its own verified SSH parent. The
protected replacement display produced a complete, locally generated
picture at 2560 × 1600. Input was refused before decode and after decode
without presentation. Only the XCTest bundle queued that update and
injected a positive drawable time. The test then used the viewer's
session and keyboard to submit synthetic controls.

- A clean exchange and a second exchange with discarded old packets each
  produced exactly 13 indexed batches. The peer checked the protected
  record sequence, the last pixel, Apple button ordering, a chord with
  Option and Command, an exclusive shortcut, drag and key releases, a
  composed pair and both wheel directions. Canceled input, an invalid
  revision and the 512 events discarded for review produced no extra
  writes. The Files read completed after the desktop closed.
- Replacing the viewer and reporting a confirmed integrity failure each
  canceled the pending pair with one negative completion. No input was
  received and no Standard channel was opened.

Two failures were reproduced before the passing run. A rejected packet
from the first configuration incorrectly vetoed the first input on an
otherwise verified replacement. The protected writer now verifies the
current receiver and presentation separately from cumulative discard
statistics. The real viewer's inactive callback also closed the ordinary
input gate before release, leaving the peer waiting for button-up and
key-up. Only releases derived from completed writes may use the attached
presentation during brief inactivity. The same tests then passed.

This exercises the conventional inner messages in protected control
records. It cannot verify command 16, physical Metal presentation, actual
Mac input effects, speaker or display restoration, or background resume.

## Protected desktop gestures

The focused stable-Xcode run passed both protected viewer tests and
33 existing Standard gesture tests on the iPhone 17 simulator.
`testProtectedViewerGesturesWithFiles` used eight new local, synthetic
sessions. Each presented the validated replacement picture using an
explicit test receipt. Each verified the order of protected control
records, completed a pending Files read on the original SSH parent and
closed without opening a Standard child.

The previous adapter failed the scroll admission check. Its pointer
test delivered the press but the peer rejected the next coordinates.
The canceled shortcut case also failed to deliver the expected sequence.
With the updated writer the same tests preserved the release position
and the events on either side of cancellation.

| Synthetic case | Observed at the peer |
| --- | --- |
| Drag | Press and release at the same pixel, followed by the newest ordinary motion |
| Shortcut | Earlier key pair, scroll begin and change, cleanup end and a new key pair, with no canceled pair |
| Viewer pan | Both axes, speed change, fixed anchor and bounded fast swipe, with exactly one end |
| Local cancellation | Completed fractional scroll retained, unsent begin removed, invalid change ended the delivered gesture |
| Queue pressure | End after a full 512-event queue, followed by a complete new scroll |
| Inactive viewer | One end for the written begin, no delayed change and normal input after returning |
| No precise-scroll command | One wheel press and release from the same viewer callback |
| Commands 16 and 23 | Encrypted first move and modifier chord, then precise scroll |

The structured command examples use the indexed public stream key.
Python independently rebuilt both encrypted batches and the referenced
Standard scroll messages. The Desktop viewer kept its local pinch
recognizer enabled and remote pinch disabled. These checks cannot
establish the commands advertised by a real Mac, host cursor accuracy,
physical gesture feel or successful resume after backgrounding. The
isolated iPhone probe was unchanged.

## Protected viewer cursor

The build 223 hosted checks changed cursor presentation. Both 60 fps
configurations request the Mac's embedded cursor. The peer checks that
protected wake does not request a separate cursor. The viewer keeps the
local indicator hidden through shape changes and clears. The Standard
SSH test still requires the received shape to be shown. These checks
cannot establish actual pointer visibility or latency on the Mac.

The iPhone 17 simulator passed both protected cursor tests and 42
existing Standard cursor tests. All 44 passed again with the split
record test synchronized to an observed control read and the startup
handoff callback enabled. Each of eight synthetic connections kept Files
on the SSH parent and opened exactly one Screen Sharing query channel.
None opened Standard or sent pointer input.

| Example | Observation |
| --- | --- |
| Cursor under cover | The cursor arrived before HEVC. It neither opened the viewer nor enabled input. A test presentation receipt delivered the held position and shape once. |
| Apple store and selection | Both compressed examples matched the indexed premultiplied pixels and hotspots. Replacing the same ID changed the selected image. A missing ID containing the media marker cleared the shape. |
| Classic shapes | XCursor, RichCursor and a fully transparent mask matched Standard's fixtures, including nine-pixel rows. |
| Local aim | A local contact began and ended during a split update. The image changed without moving the pointer. A later valid host position arrived normally. |
| Lifetime | The cache evicted by age and byte cost. Replacing the viewer retired the clock and cleared images. A delayed observation could not update the replacement. |
| Rejected updates | Mixed encodings, trailing bytes, oversized length, failed decompression, excessive rectangle count, invalid hotspot and oversized dimensions each stopped before presentation. |

The vectors use synthetic positions and images. This evidence covers
the hosted adapter and the common viewer. It cannot establish which
shapes a Mac will send, physical pointer alignment or perceived latency.
Build 6 on the iPhone still uses the isolated probe.

## Protected background return

Ten synthetic connections on the iPhone 17 simulator exercised the
shared viewer's inactive, background and foreground callbacks. Each
kept an SFTP read outstanding through the entire transition. All ten
finished the read on the same SSH connection without selecting Standard.

| Return condition | Verified observation |
| --- | --- |
| Normal return | The old peer received the held drag and Option release. The queued key pair was discarded. The new peer received no input. |
| Foreground before cleanup | The new attempt waited for separate cleanup confirmation. A new synthetic RSA key matching on both new connections worked. |
| Access denied, failed host cleanup, expired confirmation, replaced viewer or ineligible route | No second query, direct login or Standard connection. |
| Direct key mismatch | A fresh SSH query ran. No login bytes reached the second direct peer. |
| No new picture or second background entry | The new display stayed covered, input stayed unavailable and the confirmed display received its release message before viewer disconnect. |

The two successful returns used new attempts, queries, direct connections,
media sockets, layout identities and presented pictures. The viewer did
not request a second login save. The deadline includes waiting for cleanup.
The simulator used shorter deadlines for the two timeout cases.

The first explicit check for the second display's release failed in both
the missing-picture and cancellation cases. The failed attempt had lost
its normal control authority before sending the wake. The close path now
uses only that attempt's confirmed display on the existing protected
stream. Both cases passed again with the disconnect ordering assertion.
The wire observation confirms a release request only. Host restoration,
real background timing, app unlock and presentation require physical QA.

### Confirmed display changes

On the iPhone 17 simulator the first 14 cases passed. The expanded
17-case run included Device Portrait, a cleanup deadline and a transfer
starting while waiting for restoration. These checks used a synthetic
presentation receipt, a simulated restoration decision and a held SFTP
read. No Mac or physical device took part.

| Action | Observed result |
| --- | --- |
| Current size | The active session stayed connected without another display request. |
| Larger Text, More Space or a device size | One confirmed reconnect request staged the chosen preset. No persistent selection preceded a new verified presentation. |
| Cancel, stale geometry, inactivity, replacement, denied access or unannounced transfer | No reconnect request or preference write. |
| Cleanup refused, expired, interrupted, access lost or a transfer starting during cleanup | The old connection ended without a new connection request or preference write. |
| Mirror | The normal coordinator observed the 16-second interval. The new forwarded connection delivered a synthetic frame and the viewer accepted Mirror. |
| Trackpad & Keyboard | The new forwarded connection supplied geometry without a framebuffer allocation or video request. |

The harness completed the held read and closed the old parent before
continuing the last two requests through the coordinator. Both used one
new SSH login, one Standard exchange and no second direct connection.
This does not establish real transfer interruption, matching pixels on a
new virtual display, menu usability or host restoration. These cases used
a separately supplied restoration check. For later trial behavior and
live guest checks, see [recovery after build 237](../../docs/ios-high-performance-status.md#recovery-after-build-237).

### Development coordinator

On the iPhone 17 simulator, 19 indexed scenarios exercised the existing
viewer and SSH coordinator with the transport build's policy supplied by
the test. All peers and logins were synthetic. An isolated UDP adapter
connected only to loopback. The test generated and decoded a complete
HEVC update before injecting a presentation receipt.

| Condition | Result |
| --- | --- |
| Virtual launch and deliberate Mirror to Virtual change | The previous verified size survived decoding. Presentation verified Balanced at 2560 × 1600, issued one virtual selection callback and admitted input. Mirror used only Standard before the switch. |
| Trackpad or an ineligible device | One SSH login and one Standard child. No direct TCP connection. Trackpad requested no picture. |
| Standard-only capability or direct TCP refusal | One SSH login and two forwarded children. Only the second performed Standard authentication. |
| Completed protected setup with silent UDP | No Standard connection until cleanup confirmation. The next child on the original parent reached the Standard virtual-size request. |
| Changed direct key | No direct login bytes or Standard exchange. |
| Denied or expired cleanup, canceled or backgrounded startup, access loss before presentation | No new Standard child or save callback. A late presentation could not enable input. |
| Explicit fresh launch after fallback | A new SSH login, new key query and direct connection led to a protected picture. |
| Lost connection or revoked access after presentation | Input stopped and the surface retired. No automatic second login. |

The first silence trial omitted the protected setup reply. It correctly
failed to reach a cleanup decision. The corrected peer completes setup
and withholds only UDP. A separate Trackpad trial observed two readiness
callbacks from one Standard login. The viewer now delivers the save
decision once per session while still updating status and Live Activity
freshness. The tests count callbacks. They do not save a real login.

Fallback through a second complete Standard virtual picture, real
display or speaker restoration, physical input timing and the broader
network and device matrix remain open. No shipping route is enabled.

### Complete Standard picture after selection

On 12 December, the hosted iPhone 17 coordinator test continued the
Standard connection through a complete, decoded image and a click.
The synthetic Mac used the normal SSH child, Standard authentication
exchange, display metadata, resize messages and Hextile decoder. The
simulated account, restoration decision and loopback peers cannot
establish acceptance on a real Mac.

| Start | Standard result on the simulator |
| --- | --- |
| Standard-only capability | Larger Text at 2048 × 1280 |
| Refused direct TCP connection | More Space at 2880 × 1800 |
| Protected setup followed by silent UDP and confirmed cleanup | Balanced at 2560 × 1600 |
| Ineligible device | Device Landscape or Device Portrait through one Standard child, with no direct connection |
| Matching virtual display | Fresh Balanced image without sending a resize |
| Existing 2048 × 1280 virtual display | Received its complete image before sending one resize for Balanced |
| Cancel during an incomplete Standard image | No readiness, input or size save |

In each fallback trial the peer counted one SSH connection and login,
two children and one Standard exchange. The original landscape and
portrait viewports survived the transition. Where a resize was needed,
the peer checked all 196 bytes against the shared size encoder. A held
last row left input blocked and the previous size intact. Completing
the row delivered both expected colors to the viewer, one readiness
decision, one verified size and one click. Reporting connected again
did not repeat the save. No user pixels or credentials were used.

The first synthetic resize announced the larger layout before the
framebuffer grew. Sending NewFBSize first fixed the test peer. An
additional check initially sampled the empty viewport before the
coordinator prepared the viewer. It now samples after preparation,
before the SSH task runs. No client behavior changed for these tests.

### Development launch measurements

On 12 December the iPhone 17 simulator ran the real coordinator against
synthetic peers with an in-memory measurement observer. First-use SSH
approval was timed separately. An unapproved identity produced no
forwarded child. A mismatched direct key stopped before login, with
no fallback or usable-picture duration. With the test-only loopback
override removed, the verified loopback peer used the original Standard
child without a direct query or a High Performance timing.

The first timing test incorrectly waited for a successful render
submission to count a decode. The simulator cannot supply an actual
Metal presentation receipt. Recording delivery of a complete decoded
update separately allowed the test to verify the covered interval
before injecting its presentation receipt. No render or readiness rule
changed. The real Connection Details text named an engine only after
readiness. The test checked the labels without storing the alert text.

The observer counted a single attempt through cleanup, replacement
forwarding and Standard readiness. Denied and expired restoration checks
produced no completed retirement duration. A disconnected partial
Standard picture produced no success. A new explicit action after
fallback had a fresh measurement and no previous fallback reason.
These tests establish event ordering. Physical startup delay, distinct
display cadence and input latency still require measurements on devices.

### Copy Text and desktop overview

On the iPhone 17 simulator, delaying the input release reproduced an
unreachable recovery card. Disconnecting before presentation retained
the image and deferred recovery to a Back button that never appeared.
The same harness passed when the review was already on screen and
when a live display reset took place while waiting for the release.

After the viewer change, a pending disconnect showed recovery immediately.
The discarded review never loaded its view, even after a late release.
An open review could still copy an edited synthetic string locally and
showed recovery on Back. The display reset retained the frozen original.

The protected coordinator ran seven cases through the app's navigation
controller. Back and remote loss also ran with a modal viewer. Each
used a new synthetic SSH parent, one query channel, one direct control
connection and no Standard login. The first picture had a light top and
dark bottom. The overview was 80 by 50 pixels and repeated layout reused
it. Opening Copy Text cleared that preview. A second protected picture
reversed both regions. The 2560 by 1600 review stayed unchanged while
input was blocked. Back exposed the new picture on the original session.

The late failure case closed the peer's TCP connection. The earlier
case injected the disconnection on the main actor before the release
completion could run. Inactivity, backgrounding, replacement and closure
removed the private snapshot. Presentation used simulator callbacks.
Physical display, input, app lock and network behavior remain open.

On the iPhone 17 simulator the first broader run logged 30 invalid
drawing transforms. The backtrace led from the Live Text initializer
to VisionKit highlighting before analysis. Enabling highlights only
after recognition and clearing them on cancellation removed the warning.
Tests verified recognition, cancellation and the interaction state.

Stable Xcode 27.2 passed 445 tests per simulator on iPhone 17,
13-inch iPad Pro (M5) and iPhone Duo, sequentially. The six focused
tests passed again on each after a test-only change to wait for window
appearance and teardown. Neither drawing nor transition warnings
appeared in those focused runs. The broader suite still logged UIKit
transition warnings from other test windows. The engine-free rollback
passed 425 tests on iPhone 17. Standard simulator and unsigned device
builds, all three unsigned development variants, 142 indexed fixtures,
15 offline tests, three motion tests and `bash scripts/validate.sh`
passed. No device installation or physical connection was part of
these checks.

### Foreground presentation measurements

The development observer receives a summary when a foreground interval
ends. The hosted iPhone 17 tests used synthetic clocks and generated
video. The indexed arithmetic case delivered four receipts over one
second with two intervening complete updates missing from presentation.
The measured three intervals included gaps of exactly 250 ms and 625 ms.
The receiver clock independently recorded 700 ms without another callback
at the end. Invalid, duplicate and backwards readings did not change
the totals. A single picture followed by three seconds of silence reported
the silence and no rate.

Through the coordinator, an injected interval of 250 ms between two
complete protected updates yielded four frames per second by construction.
Duplicate receipts did not increase the count. Hiding the viewer ended
the interval. Inactivity without another picture produced no extra
sample. Presenting another picture after return gave two independent
single-picture samples. Copy Text ended the previous interval before a
second generated frame arrived behind the review. Startup failures and
Standard paths produced no protected presentation summary.

The Files tests checked that a confirmed display change ended measurement
before the old display paused. A presented protected return used the
same observer with fresh counters. A rejected or canceled return contributed
no additional interval. These checks do not establish actual cadence,
network loss, input latency, physical visibility or host restoration.

The first iPad run observed the Mirror frame before the queued viewer
notification had committed its preset. Input was still blocked and no
selection had been saved. The revised test checked both states. During
the first draw input was blocked and nothing was saved. After the
verified selection callback the same Standard session had a complete
frame, unblocked input and exactly one Mirror save. The focused iPad
rerun passed. No application handoff or timeout changed for this check.

Stable Xcode 27.2 passed `bash scripts/validate.sh`, all 142 indexed
fixtures and 446 tests on each of the same iPhone 17, 13-inch iPad
Pro (M5) and iPhone Duo simulators, sequentially. The engine-free
rollback passed 425 tests on iPhone 17. Both Standard builds and three
unsigned device variants passed. Only the transport variant contained
the presentation observer. The offline checks passed 15 Python and
three moving-target tests. No device was installed or connected to
the Mac for this measurement run.

### Standard-only rollback

The earlier 425-test run removed the protected transport but kept the
development renderer and startup policy. Its archived host passed the
normal viewer and SSH symbol checks and failed the new exclusion check.
The original Standard simulator and unsigned device applications passed
both checks. The earlier hosted result establishes coverage without the
transport only.

The explicit `--standard-only` run now omits the development sources,
test bridge and video fixtures. It builds the viewer with the normal
Standard compilation conditions. The SSH tests that require the gated
key query run in the experimental host. The Standard suite includes
the original SSH tests, late child cancellation and unconfirmed retirement.
The launcher checks the generated project, dependency revisions and
unstripped executable and saves the per-run project and report outside Git.

Both fresh Standard builds passed with stable Xcode 27.2. The unsigned
device binaries for presentation, decoder and protected transport passed
their separate inclusion and exclusion checks. Cloud checks also rejected
experimental flags, source and engine references in project copies with
refreshed digests. These checks did not modify cloud projects, dependency
pins, installed apps or login data.

The transport configuration passed 527 tests on the iPhone 17 simulator.
The Standard-only suite ran sequentially on the three existing iOS 27.3
simulators. Each included the 31 original SSH cases. All 474 tests passed
on iPhone 17 and iPhone Duo. On the 13-inch iPad Pro (M5), 472 passed and
the two phone keyboard rotation cases explicitly skipped on iPad.
The separate Standard-only ComposerSheetQA rotation journey passed
on the same iPad simulator with the software keyboard, retained draft
and reachable Send button.
The first iPhone attempt had one failure in the terminal composer's
simulated StoreKit setup. Its Pro assertion passed both alone and in the
full unchanged rerun. The cause of the first failure remains unknown.
No timeout, assertion or entitlement changed.

`bash scripts/validate.sh`, the 142 indexed fixtures, 15 offline Python
tests and three motion tests passed. No new physical probe report was
present beyond attempt 17. This evidence covers local development builds
and synthetic peers. Physical rollback, repeatability and admission remain
open.

### Virtual display reconnection

The same viewer and coordinator started on a synthetic protected
2560 × 1600 Balanced desktop. Each confirmed size change waited for
protected display release, reader retirement and an explicit test
restoration signal before opening the second SSH connection. The test
held that signal to check for extra logins and premature input. Virtual
changes owed no Mirror delay.

| New request | Hosted observation |
|---|---|
| Larger Text or More Space, eligible | Fresh SSH key query, direct key match and protected setup. A complete 2048 × 1280 or 2880 × 1800 picture was decoded and composed. A delayed old callback could not commit it. |
| Device Landscape or Device Portrait, newly ineligible | Standard used the new SSH connection directly, with the exact requested resize and no new direct connection. Portrait applies to phones. |
| Larger Text, Standard-only capability | Two children on the new SSH connection and one Standard handshake. No additional SSH login. |
| New SSH reference differs from the direct key | The second direct peer received no login and the receiver opened no media ports. The last verified size remained Balanced. |
| Loss of control after decode | Retirement rejected the late presentation. No Standard retry or second preference write followed. |

The first focused run produced both correct fixed sizes but the image
checker still expected Balanced for every picture. It now checks the
composition and both color samples against the requested replacement
dimensions, retaining the original fixture for other images.

During each successful replacement, input remained blocked until the
final Standard row or the protected simulator presentation callback.
One ready event and one saved size per complete desktop were observed.
The new synthetic peer verified a press and release on its last backing
pixel. The retired peer received no input. The focused run passed seven
cases on iPhone 17 and iPhone Duo and six on 13-inch iPad Pro (M5).
The host restoration signal and protected presentation callbacks were
synthetic. These checks do not establish actual display recovery, rotation
or physical pointer accuracy.

The gated regression selection passed 462 tests per simulator, including
62 SSH transport tests. The Standard-only iPhone 17 host passed a separate
76 tests covering SSH, Files and the viewport. Stable Xcode 27.2 passed
both managed Standard builds, the three unsigned QA device variants and
`bash scripts/validate.sh`. All 142 indexed fixtures, the independent
corner-click calculation, 15 Python tests and three motion tests passed.
The test changes did not alter product code. The isolated phone still had
17 reports at the last check and no build 6 repeatability result.

### Network changes during startup and return

12 December 2026. The development coordinator used to compare network
classes at launch. During foreground recovery it accepted any currently
eligible class. On the iPhone 17 simulator three focused tests exposed
19 failed assertions before the fix. A replacement LAN could receive a
synthetic login. A change during cleanup could allow a new Standard
channel and a delayed picture could make a stale desktop ready.

The same three tests passed on iPhone 17, 13-inch iPad Pro M5 and
iPhone Duo in sequence after binding each pending launch to its own
eligibility snapshot. The tests supplied a fresh path generation on
replacement. No network names or results were stored.

| Simulated change | Observed result |
|---|---|
| Missing generation or replacement before the SSH key query | One SSH login and one forwarded channel. Standard displayed the requested size and accepted a click. No key query or direct connection. |
| LAN replacement before the direct login | No login reached the synthetic direct peer, no media port opened and no Standard retry followed. |
| Replacement during cleanup or before the first presentation | No second channel, ready notification or size write. |
| Path became unclassified after presentation | A second update on the same protected stream reached the presentation callback. Input stayed available. |
| LAN changed to VPN during return cleanup | No second query or replacement login. |
| New LAN after the return query | The new direct connection closed before login or media setup. |
| Fresh eligible VPN before foreground return | A new key query and direct exchange on the same SSH parent yielded another protected presentation. |

The three return cases ran within 13 background recovery trials with
an outstanding Files read in each. These were loopback tests with
synthetic network observations, display recovery and presentation
callbacks. They do not establish physical network detection, VPN
performance or host restoration. The app supplies no path generation.

The follow-up selection passed 99 tests per simulator. It included
connection policy, trust, startup fallback, Files, presentation and
reconnect. One admission test ran in both selections. The separate
coordinator and path tests covered 30 launch scenarios on each phone
and 29 on iPad, where the phone-only portrait case is excluded.
Stable Xcode 27.2 passed the two managed Standard builds, all three
unsigned video variants and `bash scripts/validate.sh`. All 142 indexed
fixture files, 15 offline Python tests and three motion tests passed.
The separate Standard-only iPhone 17 build passed 35 SSH transport
tests, 26 Files tests and 15 viewport tests.
The physical phone still had 17 reports. No build 6 result was available.

### Optical motion reader

12 December 2026. The new [offline measurement](README.md#measuring-visible-changes)
uses the synthetic motion target and an independent observation clock.
It is outside both app targets. It cannot promote a physical trial.

Nine tests passed with the Mac reader compiled using stable Xcode 27.2.
At 120 samples per second the synthetic movies yielded exactly 30 and
60 distinct changes in one second. Another movie with a counter wrap
and a frozen tail yielded four changes over 400 ms and one 340 ms hold.
The known action at 25 ms yielded a 5–15 ms delay range. An action at
35 ms overlapped that same change and correctly yielded no range.
Swapped, damaged or mixed strips, an absent signal, a static image,
reverse order, a clock gap and a movie containing audio were tested.

In a separate check, headless Chrome rendered the page at 1280 × 800
and 800 × 1280. The first frozen-clock harness produced a blank canvas
after resizing and the reader rejected it. Drawing again on the final
resize produced the three expected states. Half-size H.264 movies made
from these browser renders gave 30 consistent observations and two
changes per orientation. Both bracketed the scripted responses at
35–45 ms for left and 50–60 ms for center. A variable-rate version
spanned 670 ms. The last unchanged and first changed samples were at
210 and 230 ms. With a scripted action at 165 ms the reader returned
45–65 ms. All timings in this section were constructed. No device
display, real pointer latency or network performance was measured.

Stable Xcode 27.2 passed `bash scripts/validate.sh`. Both standalone
probe proof suites, 142 indexed fixtures, candidate package verification,
the independent control and media calculations and 15 Python tests
also passed. The iPhone still had 17 reports. The installed build 6
and the app projects were unchanged. No simulator was used for this
measurement change.

## Runtime decoder failure

12 December 2026. In the protected simulator host, the first run of
`testProtectedDecoderRuntime` reproduced a late first presentation
marking a failed session ready. Both the covered and visible viewer
accepted input after a terminal decoder error. The synthetic peer
rejected the unexpected control records. The test had 13 assertion
failures across the two scenarios.

After the change the same iPhone 17 test passed, including an additional
click queued immediately before the failure. The viewer checked the
decoder before admitting input or publishing a frame. Both fatal cases
ended once, sent no clicks, released both media readers and sent a
protected wake to the peer. The covered case saved nothing. Repeated
failure after presentation did not reopen login. A user disconnect
kept ownership of teardown. Two recoverable errors allowed the next
protected picture to reach the same viewer. None opened Standard.

The test injects statuses into the current decoder on the simulator.
It does not reproduce a hardware fault, explain the earlier black
display or establish physical recovery on the mini.

Stable Xcode 27.2 passed `bash scripts/validate.sh`, both managed
Standard builds and the unsigned surface, decoder and transport device
builds. The device binaries excluded the simulator injection hooks.
The existing iPhone 17, 13-inch iPad Pro M5 and iPhone Duo simulators
each passed the same 103 tests sequentially. These included the four
runtime cases and 11 initial decoder handoff trials with Files active.
The iPhone 17 simulator also passed six protected viewer tests covering
input, gestures, cursor, Copy Text and display switching. Its separate
Standard-only run passed 35 SSH, 26 Files and 15 viewport tests.

The offline package passed 137 selected tests. Both probe proof suites,
142 indexed fixtures, independent example calculations, 15 Python tests,
nine motion tests and all 46,761 display size comparisons passed. The
iPhone report inventory still ended at attempt 17. No app was installed
on physical hardware and no live connection was attempted in this check.

## Adaptive video feedback

12 December 2026. The iPhone 17 simulator passed
`testProtectedAdaptiveFeedback` through the hosted coordinator and
the existing protected engine. The scripted peer read from its own
connected loopback sockets and authenticated return reports using the
replacement configuration. This original run advertised one 60 fps display
and a separate cursor during both configurations. Build 223 repeats these
checks with the Mac rendering the cursor. No video rate report
arrived on the audio socket.

| Delivery of the second picture | Confirmed loss in observed reports | Result |
|---|---|---|
| In order | Zero | Second picture and right click |
| Three sequence numbers omitted | Three, then two clear reports | Second picture and right click |
| First two packets reversed | Zero | Second picture and right click |

The initial test incorrectly counted the source-identification packet
as part of the first picture. This profile discards that packet before
attaching the receiver. The updated test counts only picture packets.
The click check initially used the Apple button value as viewer input.
The final test sends viewer mask 4 and checks the existing Apple mask 2
press and release at the bottom-right pixel.

Each case used one SSH login, one direct session, a single display
request and no Standard start. The peer received the protected wake.
Both readers released their ports and the return path stayed quiet
for 160 ms after draining queued traffic. The picture receipts used
simulated times. The exercise proves neither the mini's bitrate
response nor visible 60 fps operation.

The same selection of 36 tests passed sequentially on the existing
iPhone 17, 13-inch iPad Pro M5 and iPhone Duo simulators. The separate
Standard-only iPhone suite passed 76 tests. Stable Xcode 27.2 passed
`bash scripts/validate.sh`. The pinned offline package passed 145
tests, including six bandwidth estimator checks and two receiver
capability checks. Both probe proof suites, the 142 indexed fixtures,
independent example checks, 15 Python tests, nine motion tests and
46,761 display size comparisons passed.
