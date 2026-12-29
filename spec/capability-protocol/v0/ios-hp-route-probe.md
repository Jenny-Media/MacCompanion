# iOS High Performance route experiment v1

This disposable target tests one physical iPhone or iPad and one operator-selected
Mac on a private IPv4 LAN. No shipping profile changes. No new pairing,
relay, remote commands, automatic retries or Standard fallback.
The operator starts testing in the foreground. Only the operator types the
Desktop login in the device's secure form. Builds 1–3 never persist it. Stop on
interruption, cancellation, loss of control, deadline or failed protection.

## Optional test login, build 4

The operator may remember the Desktop account and password for verified
direct trials in this isolated app only. Explicit opt-in and a successful
SSH login, fresh direct key match, Mac Authentication and protected control
are required before saving. A dark picture is independent of login success.
Save one generic password item containing the account, password and binding
to this numeric target, ports and exact trusted SSH pin set. Use the test
bundle's private Keychain group, WhenUnlockedThisDeviceOnly protection and
no synchronization. Never copy this item into another app, settings, reports
or backups. Do not use a login retained by the engine. Offer Forget when
idle, including for an obsolete binding.

Check the binding and field bounds before use. Require a protected-data
available, active foreground and explicit test start. Never autofill the
password, reconnect on launch, change the selected Mac, retry rejection or
reuse this login in the direct SRP or forwarded experiments. Missing,
malformed, inaccessible and mismatched items cannot start a saved run. A
saved login cannot replace fresh SSH proof or the current live key check.

The control reference connects directly to the selected Screen Sharing
server with Apple SRP account authentication. The treatment connects to Remote
Login on that same address and checks the Mac's public SSH host key against
OpenSSH SHA256 pins from the exact trusted known_hosts entry on the build
Mac before SSH password authentication. No automatic enrollment. Open only a
direct-tcpip channel to 127.0.0.1:5900 there. The original comparison uses
unmodified Apple SRP (36) on both routes. Require its server proof.

The original operator-started Mac Authentication (33) run uses
a verified, authenticated SSH connection to this same peer, over the live
forwarded channel. It uses the pinned engine's existing MacAuthenticator.
Here the SSH host pin authenticates the server. This run provides no
independent SRP proof and cannot establish a direct type 33 baseline.
Never select this mode automatically or on the direct SRP reference. Reject
unsupported credential sizes before dialing. Do not retry or switch types.

## SSH-verified direct Mac Authentication trial

First compare the Screen Sharing RSA public key returned by type 33 on
the verified SSH channel and on a direct connection to the same numeric
LAN peer. These probes stop before sending any Screen Sharing login. Compare
the complete encoded public keys, never the SSH key with the RSA key.
Stop on mismatch or unavailable identity.

Only after a match may the operator start a separate direct test on the
phone. Obtain a fresh reference over authenticated SSH for that attempt.
Require equality with the key from the very same direct connection on which
credentials would be encrypted, before forming the login response. Keep
reference material in memory only. No retry or automatic downgrade. Reject
an absent or changed key, any other peer, invalid lengths and cancellation.
Only protected direct control and video on that peer qualify. Report this
trial separately from the original forwarded control experiment.

## Media requirements

All video runs require a verified protected control record and protected
configuration write. Keep the engine's existing SRTP/SRTCP implementations. Use the actual authenticated SSH peer as the
UDP destination for the treatment. The reference uses the selected numeric
peer. Allow only symmetric UDP ports 5900 through 5902. A socket opening or
a keepalive proves no media. Drop plaintext and TCP video. Do not display
pixels before accepting protected media. Do not type, click or replay input.
Only explicit on-device pointer moves or the bounded sequence below are allowed.

The indexed control example uses sequential byte ranges 0–15, 16–31 and
32–47 as public synthetic session, stream and IV inputs. Independently
compute the two AES-128-ECB wrapped blocks and two successive AES-128-CBC
records with OpenSSL. For the pinned engine's record format, prefix each
synthetic payload with its big-endian 16-bit length and zero fill to leave
20 bytes up to a block boundary. Append SHA-1 over the big-endian 32-bit
sequence number and padded body. Chain CBC across both records. Check both
directions, altered data, wrong session, wrong sequence after the first
record and incomplete framing. This is a test of the isolated codec.
It gives no authority to use this construction in the product, assume
server identity, or carry an earlier generation's verification across a
key transition.

Request one 1280 by 800 point display at 2x, playback off. The baseline
target is 30 fps. A separate, operator-selected verified direct trial
requests 60 fps with exactly the same key and media requirements. Measure
UDP socket adoption, inbound datagrams, authenticated video, decode,
complete composition and requested geometry separately. Count one-second intervals with new complete frames. A single
frame only proves the route. Compare direct and forwarded runs sequentially. Stop within
a bounded interval and await transport retirement before another run. The
physical display may blank. Confirm restoration locally. Report route proof
separately from a 60-second interactive session and repeatability.

## Repeatability and performance measurements

On the same iPhone, collect three consecutive completed, verified direct
runs with fresh frames throughout the 60-second observation. Record
interaction and restoration separately. Never infer remote movement from
a requested pointer event. Record start-to-frame, intended geometry,
rendering statistics when available and retirement separately. Do not
derive presented fps from decoder outputs or layer commits. Exclude startup
from the display-rate sample. Discard intervals crossing a counter reset.
The operator checks visible motion and restoration of the Mac.

To diagnose an invisible desktop, check display attachment, nonempty bounds,
renderer readiness and failure separately from packet and frame counters.
On the verified direct 30 fps run only, after presentation is permitted
and the requested size is reached, compare a sparse sample of the current
decoded bands with the composed frame locally. Sample at most once per
second during automation and once per five seconds during a manual run.
Classify a sample as lit
if any RGB component exceeds 16 on an 8-bit scale. Invalid or unavailable
samples are unknown. Retain only counts of valid and lit samples. Discard
the temporary pixels immediately. This diagnostic alone never authorizes
input, changes trust, triggers fallback, or proves a usable desktop. Very dark
or sparse desktops may also sample as black. Only the operator can confirm
visible motion. Allow separate explicit pointer moves to the left and
center of the verified display to avoid a no-op when already centered.

### Optical observation of a synthetic desktop

Keep optical measurements independent of transport and viewer counters.
Only analyze operator-supplied, silent, real-time views of the synthetic
motion target on the receiving screen. No camera access, screen capture,
upload, user input collection or image export. Keep only aggregate results.
Use the same target and receiving geometry for Standard and both requested
rates. Do not use the optical result to grant admission or authorize input.

Render three strips on the same canvas draw as the five-digit counter
and pointer highlight. Each contains 40 equal cells between 10% and 90%
of the target width. Centers are at 15%, 60.5% and 85% of its height.
Read left to right, high bit first. Use the fixed prefix `110100`, a
two-bit row number (1 through 3), the 17-bit draw counter modulo 100000,
two bits for the synthetic highlight (none, left or center as 0, 1 or 2),
an eight-bit check and the suffix `01001`. For the check, divide the
21 data bits followed by eight zeros by the binary polynomial 0x107
and use the remainder. Reject wrong position, low contrast, ambiguous
levels, malformed checks and out-of-range codes. All rows must agree
on draw and highlight. Count conflicting rows separately from unreadable
rows. A rolling shutter can produce conflicts.

Use increasing presentation times from an independent observation.
Count a forward change once even if it skips numbers. Handle wrap,
exclude repeats, and flag a reverse or ambiguous half-range jump.
Include leading and trailing holds in the observation duration. Never
join a confirmed hold across a conflict, unreadable sample or clock gap
above 100 ms. Count confirmed holds of at least 250 ms. Report sampling
gaps and omit the rate across any such clock gap or ambiguous order.
Exclude inconclusive intervals from any claim of sustained cadence.
A change rate describes observed target changes only.

Optionally bracket one deliberate action at a known time on the same
observation clock. Require a prior different highlight, a continuous
observation and a matching transition after the action. Require a sample
still showing the earlier state at or after the action. Never infer a
start time from the response, network writes or the automated pause.
Withhold the interval if the action or response is ambiguous.

### Automated observation, build 4

One foreground action can authorize up to three successive 30 fps verified
direct runs. No automatic start on launch or resume. Attempt a fresh SSH
connection and key comparison every time. Require active protected data,
the current verified route, requested dimensions, a ready attached layer,
advancing complete frames and positive decoded and composed light samples
before issuing two pointer moves. Move left then to center at least two
seconds apart. Use zero buttons. Do not queue another move after loss of
readiness. Count client writes separately from remote visual confirmation.
Stop early on missing usable evidence after ten seconds of video, stalled
frames, renderer failure, a dark sample after readiness, any failed stage,
interruption, cancellation or uncertain retirement. Do not retry any
failure. Always allow Stop, including during the pause and teardown.

Build 8 refines the brightness observation only after the two requested
pointer moves have both been written. Keep the original rule before
that point. A dark reading is ambiguous. Hold all actions on the same
connection pending the very next independent light sample. Polling the
same sample cannot count again. Require a newly advanced complete picture,
positive decoded and composed readings, the original ready layer, both
writes and less than two seconds since the dark reading. A second dark
sample, unavailable observation, lost readiness or missed deadline ends
the sequence. Never extend the 60-second video interval, count a pending
check as success or start a new connection to repeat a measurement.
Keep only counts of rechecks and recoveries. All other stop conditions
still apply. The operator must confirm visible video and restoration.

Only after a full minute, both writes and local shutdown may the next run
begin. Check that the acquired UDP ports can be locally rebound without
reuse or sending traffic, then immediately close those check sockets.
Builds 4 and 5 leave a 15-second foreground pause for the operator to
check restoration and stop the sequence. Build 6 increases only that
test pause to 60 seconds to check whether repeatability depends on spacing.
Never turn this diagnostic interval into a production wait or a retry on
failure. No unattended loop. No retained test authorization
between batches. Neither the pause nor port availability proves Mac cleanup.
Require independent operator confirmation before counting a physical pass.

Only fixed stage labels, booleans, timings and aggregate counts may leave
the phone through its development container. No raw errors, host names,
addresses, login data, input coordinates, media or captures. Use the sole
fixture index and the pinned engine's synthetic reference tests listed in
ios-hp-route-probe-v1.json. Those upstream tests stay external to this repo.

### Build 7 display observations

Keep the build 6 sequence, deadlines, credentials, input and route
requirements unchanged. An optional build of the isolated probe observes
the shape and order of display changes for the verified direct route.
Build 7 is a separate observation cohort. Retain its first-dark stop
after pointer motion. Never merge it with the three build 6 or build 8
trials. The option belongs to project generation, with no user
setting. Never include the observer in the offline candidate or a product.

Record a bounded sequence of fixed labels only. Distinguish a media offer,
its protected configuration, an answer, the initial physical layout, the
virtual display write and a replacement layout. Compare display geometry
with the fixed 1280 × 800 point and 2560 × 1600 pixel target. Distinguish
the relative display identity, virtual flag, record framing, display
count, screen restrictions and exact rectangle coverage. Classify the
negotiated picture count, video before an answer, multiple sources and
an unexpected socket separately. A repeated configuration, a changed
port pair, a nonzero initial control counter or a previous control context
is a diagnostic difference. No such label proves verification.

Never keep a payload, display or source ID, port, key, address, dimension
or raw flag in this report. A baseline display ID and initial port pair
may be compared in memory for the current attempt only. Use only the
indexed event vocabulary, with a terminal overflow label at the cap.
Omit observations for other routes or without a fresh verified direct
key comparison. A partial or missing report is inconclusive. Stop taking
observations at retirement. No diagnostic may influence success, input,
login persistence, route selection, retries, session timing or cleanup.
Confirm compatibility on a physical Mac separately from offline checks.

Exercise the observer through the generated transport before using its
reports. Feed the indexed protected display transition through a scripted
control stream with local datagram pairs. Require the complete ordered
event list across both media configurations and no video source event
for a rejected packet. Retire the observer before closing the transport.
This exercises the observer on the custom stream in the test target.
It cannot establish direct peer verification, actual display behavior
or receipt of a frame on a phone.

## Offline protected transport candidate

Keep build 6 unchanged while testing a separate development variant against
the same pinned sources. No new route, phone installation or admission.
Use only ephemeral synthetic accounts and keys and the indexed public
known answers. The strict path is limited to the verified direct profile.
Do not let process switches select DH, SRP or an alternate login response.

Verify the manifest, dependency lock, license, patches and added transport
sources against the indexed candidate digests. After generation, check the
entire Sources and Tests trees before building. Each tree digest is SHA-256
over sorted relative paths, one record per file. Each record contains the
lowercase hex SHA-256 of the contents, two spaces, the UTF-8 path with
forward slashes and one LF. Reject symbolic links, alternate manifests
and the candidate's local optimization override. Do not include compiler
output or SwiftPM state in these tree digests. These are reproducibility
checks for offline QA only.

The offline candidate must ignore every sensitive trace or dump option,
including in a debug build. Keep the system logger disabled. Never install
or call an application log relay. Exercise the indexed switches using an
in-memory dictionary and fixed synthetic messages. Never write a trace,
key or media dump for this check. Retain only test status and the existing
fixed milestones. This policy does not change the installed probe.

* Start each protected control epoch at counter zero in both directions.
  Require contiguous counters. Never search for a different first counter,
  reinterpret an invalid record as a different cipher, or discard an
  authentication failure as ordinary lack of video. Keep partial framed
  records until complete. Reject impossible lengths and counter exhaustion.
  A transition must carry fresh wrapped material. Discard the prior proof
  and release prior media authority on a key change. No old-channel record
  may authorize the new session. Reject a transition to an already used key.
* Treat the first stream-key envelope as tentative. Require a valid record
  for the matching login before acting on media setup. Do not open default
  UDP sockets based on the envelope or accept an unprotected configuration.
  Reject the direct message-one startup observed on the phone. Do not
  infer that waiting longer or a successful key comparison makes it safe.
* In the protected candidate, authenticate each SRTP and SRTCP datagram
  and enforce separate 64-packet windows per source, key and direction,
  including at RTP rollover. Only commit successful reads. Reject feedback
  without encryption or with a mismatched sender. Do not wrap a sender index.
  Preserve receive histories and the outbound SRTCP counter when rebuilding
  routes with unchanged keys. Retire the contexts on replacement. Keep
  source tracking bounded to 32 authenticated sources per key and never
  evict a live window to admit a new source. Stop the sender before its
  31-bit counter would wrap. Limit a session to 64 distinct control keys.
  Use only the two single-display ports carried by the verified media
  configuration and require distinct, symmetric ports in 5900–5902.
  Accept only the 36-byte version-one stream-key envelope in offline tests.
  For both reference and direct key replies require the [development
  framing subset](ios-high-performance.md#development-wire-subset).
  See [RFC 3711 §§3.3–3.4](https://www.rfc-editor.org/rfc/rfc3711.html#section-3.3)
  and [RFC 6188 §7.2](https://www.rfc-editor.org/rfc/rfc6188.html#section-7.2).

These stricter assumptions require physical interoperability checks. The
offline cases establish properties of the tested implementation only.

For the offline login-to-media check, require the actual numeric endpoint
on the connected stream and a direct key check even with an injected
transport. No name resolution, alternate security type or second login.
A synthetic peer creates a disposable key pair and answers only in memory.
Verify that only the session associated with this login can open the
indexed protected control sequence. Stop before any media socket on
a wrong session, a missing envelope or invalid protected data. Verify that
the client uses fresh, independent media material and admits video only
from the bound protected configuration. No recorded credentials, media,
private key or raw login messages become fixtures.

In a separate local TCP check, use an ephemeral loopback listener and a
synthetic public-key reference to exercise the same numeric control client
as the device QA target. The RFB adapter may claim the already connected
stream only once and must compare the actual socket endpoint again. Its
connect operation must never dial. Require zero login writes after a
different key, revoked ownership, malformed response or endpoint mismatch.
A matching key followed by a rejected synthetic login permits one login
write and no retry. Count bytes without retaining login content. Never
use this listener to establish route eligibility or contact a real Mac.

Treat the offline candidate as single-use, including on error. A second
connect on the same transport must fail before any write. Drop references
to the account, password and public-key check after authentication or an
early exit. Discard session and media authority on terminal close. This
does not claim zeroization of Swift storage or framework allocations.
The offline transport has no presentation owner. Even after verified video,
keep all user input closed. Do not exchange clipboard or file messages,
start another media negotiation or change curtain mode. Exercise the same
restrictions before the first protected offer. These constraints apply to
the offline tests only. The build 6 pointer test is unchanged.

Exercise successful adoption, a busy second port and cancellation while
the second socket provider is suspended. Require closure of all adopted
descriptors before retirement completes, including any returned late.
No media configuration may follow a partial or canceled transfer. Hold
the symmetric port pair fixed for this connection. Suppress the engine's
plain Receiver Report and its recurring keepalive. Only protected feedback
is eligible. Check physical return traffic separately.

## Offline decoder and presentation

Exercise the candidate decoder with synthetic, locally encoded HEVC and
in-memory RTP packets. No media capture, new wire format or network input.
For this path keep the RTP timestamp of each submitted access unit, its
SSRC and stream and media generations across asynchronous decoding.
Reserve metadata before submitting normal and buffered access units.
Use the decoder's existing unique presentation time as the lookup key
within a generation. Drop stale, unmatched or ambiguous output. Limit
pending metadata to 64 submissions and clear it on restart. A caller using
timestamped delivery may never also receive the untagged callback.

The raw decoder test checks preservation of update identity. Keep it
disconnected from logins, automatic routing and remote input.

For a separate offline integration test, permit the synthetic peer above
to send a locally generated picture to a single-use decoder through the
adopted datagram sockets. Predeclare its exact region map in the harness.
This provides no evidence about a real host's layout or source identifiers.
Use a fresh receiver identity for each connection. Install at most one
consumer before startup, with one or four expected sources. Bind it only
to the first confirmed control and media configuration. No output to the
generic media callbacks or pre-registration buffer. Retire the receiver
on replacement, failure or disconnect, before suspension. Discard pending
output and join the decoder before reusing any viewer resources.

Require the current receive context, socket, payload type and source to
agree before binding a video route or admitting packets to reordering.
Keep audio on the first socket with its own context and payload type 101.
Only ordered packets for display zero from the second socket, authenticated
by the video context with payload type 100, can reach the bound decoder.
Reject replay, wrong routes and delivery to a different connection even
if its local stream and media generation numbers match. Check the decoded
timestamp, dimensions and orientation with synthetic pixels. Cover both
batched authentication and the session's individual datagram path with
logging disabled. For four sources require the same group timestamp and
all four disjoint regions before delivering the update. Give each region
a distinct pair of upper and lower light levels. Verify those samples at
the expected vertical position even when packet order differs. Test revocation
while socket adoption is suspended and before any login. No real
accounts, screen content, physical presentation or input in this test.

For unsigned device compilation, allow only the verified engine video
sources and their logging declarations. Include the upstream notice.
Use a single-use decoder per binding with one or four regions. On
retirement, invalidate output synchronously and join decoder shutdown
away from the main thread. A later packet cannot restart the decoder.
No transport, upstream user interface, network extension, signing,
installation or production dependency change is part of this check.

## Integrated iOS transport QA

Use a separate, opt-in QA project for hosted simulator tests and generic
unsigned device compilation. The decoder-only check above remains available.
The transport check requires the same verified candidate, a local package
with an indexed tree digest, its MIT notice and the existing app's exact
BigInt pin. Exclude the upstream connector, proxy, TLS products, public
viewer, test helpers and automatic retry path. Require an injected stream,
direct key callback, datagram provider and the strict protected profile.
Build one virtual display at up to 60 fps with adaptive bandwidth. Exclude
audio playback. An app connection action cannot start this QA profile.

For the indexed simulator sessions use only a synthetic account, ephemeral
keys and an in-process loopback server. Keep automatic route eligibility
unchanged. Request only the key through the authenticated SSH child, join
its closure, and retain the same SSH parent. Accept the preconnected stream
once. Check its endpoint and the fresh key before constructing a login.
A changed key, invalid body length, different endpoint or lost owner permits
no credential response. For the one matching case, reject the single
synthetic login. No case may open media, send input, redial or switch
authentication methods. Record only byte counts and categorical outcomes.
Retire the stream before releasing the SSH parent. Neither compilation nor
these checks authorize physical connections or release integration.

A second group of local sessions tests the boundary after a synthetic
login response. Each consumes exactly one login on the checked connection
and receives only an indexed, synthetic ServerInit. Require command 29,
no observe-only flag and no session-selection request before reporting
the desktop handshake. Reject an absent or malformed capability prefix.
None of these cases offers protected media. A successful handshake alone
leaves the startup deadline armed and authorizes neither UDP nor input.
Terminate when the peer withholds the protected offer. Rechecking
the owner or receiving an event twice cannot create another login.

For the iOS trial, count writes after ServerInit and before reporting
the desktop handshake. Expect one write for the entire initial setup.
Request full protection exactly once at the start of the setup.
The initial viewer information can trigger an immediate media offer.
Keep the media update request immediately after viewer information.
The normal framebuffer request can follow. Check the ordered bytes against
`initialProtection`, `initialViewer` and `initialUpdate` on the peer.
In `mediaBeforeProtection`, append the first indexed control payload to
the successful ServerInit without its protected envelope. Reject it as
early media setup before opening either socket. A missing offer with
no further bytes must still end by the startup deadline.

Repeat the valid desktop response with explicit cancellation and with
SSH parent loss, both before protection. Join retirement in both cases.
The synthetic peer must receive no second login. Cancellation keeps the
SSH parent available to its owner. Loss of the actual SSH session closes
the direct stream even if no further protocol bytes arrive.

### Protected picture in the hosted QA app

For the separate positive test, use the existing synthetic key query,
ServerInit, first control epoch and authenticated media vectors. Require
a fresh ephemeral key on every test invocation. Only the in-process
synthetic client and test peer participate. Restrict both TCP and paired
UDP sockets to loopback. Bind ephemeral test ports so the test cannot
claim a host service port. The test provider maps the negotiated audio
and video routes to those separate pairs. Production endpoint policy
does not admit this mapping.

Check that a wrong first record stops before either UDP provider call.
For a valid negotiation require the key, desktop, verified control and
ready video port events in order. Require authenticated configuration
before binding the declared source map in the hosted variant. Accept
only one decoder for the lifetime of the session. A manually supplied
source map cannot claim any traffic received before registration.
Keep the offline variant's pre-start-only registration test separate.

Generate a synthetic two-tone HEVC picture locally. Use the existing
single-source identifier and timestamp, and exercise the four-region
mapping with distinct per-region values. Check dimensions, position,
timestamp and orientation after authenticated delivery. Test an altered
tag on the correct route, the wrong UDP route and replay. None may
generate another update. Retire the binding and join receiver and
decoder work. No simulator callback may stand in for physical presentation.
Keep input disabled. Do not save pictures, credentials, keys or protocol
messages in the test evidence.

For the separate hosted viewer-input case use the confirmed replacement
sequence with one locally generated picture and the real UIKit viewer.
First deny input both before decoding and after decoding without a receipt.
Only the simulator test bundle may explicitly call the drawable receipt
handler. Use the indexed synthetic inputs and compare the ordered inner
messages after the peer verifies each successive protected record. Cover
the Apple button ordering, both modifiers, exclusive reservations, local
write completions, cancellation, releases and stale viewer rejection.
Keep Files on the same verified parent throughout. Retain only test
outcomes. Repeat with rejected old packets preceding good video. Check
that the real viewer's inactive callback releases held controls before
resuming. Separately revoke the generation on confirmed integrity loss
before a deferred write. Require zero input records on that path and
on replacement by another viewer. Verify coalesced motion, separate wheel
pulses, a full queue canceled before writing and an input barrier during
local review. This test provides no evidence of physical presentation or
Mac input consumption.

The separate protected gesture test references the indexed Standard
`nativeScrollCases` by name. Reuse those bytes as the expected inner
messages after protected peer verification. Exercise the viewer's
real pan callback, including a change of speed and cursor position.
Check both axes, fractional rounding, bounded movement, rejection of
overlapping gestures, canceled and completed prefixes, shortcut barriers,
pressure, drag release coordinates and interruption. Require a pending
Files read to finish on the original parent after the desktop retires.
Use indexed synthetic ServerInit variants advertising command 23 alone,
commands 16 and 23, and neither. In the last case require wheel press and
release only. For command 16 compare the first pointer event and a complete
modifier chord with independently generated examples under the public test
stream key. Validate the outer protected record sequence for each variant.

Include a deterministic video-range 10-bit bi-planar 4:2:0 (`x420`)
case even when the local encoder chooses another supported format.
Both the complete-update check and the viewer must accept that buffer.
Verify that an unsupported single-component buffer still fails at both
checks. This tests SDR composition only. It makes no HDR claim.

### Hosted silent video handoff

Use only the isolated simulator transport tests. Supply the synthetic
SSH server's exact IPv4 loopback peer and ephemeral UDP pairs under a
simulator-only test entry point. Ordinary selection must still exclude
loopback. Run through the same SSH child retirement, direct connection,
protected login, socket adoption, viewer ownership and timeout as the
adapter. Keep a Files read in progress. Validate that only the silent
case with confirmed cleanup reaches Standard, using one new child and
one Standard handshake. Reject a damaged UDP packet, refused cleanup,
owner revocation and cancellation during cleanup. Check direct channel
closure, UDP port reuse and viewer drainage before confirming cleanup.
The synthetic peer and owner can verify local release only. Keep real
routes disabled until the Mac display and speaker checks pass.

Distinguish staging a requested size from transmitting a display command.
In a silent session require no initial display command and no wake
message. In the four-region case wait for the protected display command
after all initial sources arrive. On normal shutdown verify a subsequent
protected SetEncodings wake message before the control stream closes.
Do not equate this message with restoration of the physical display.

### Initial capture with no receiver

Use the same protected peer, staged size and ephemeral sockets without
installing a decoder or providing a source map. Test both the original
2560 × 1600 initial capture (one source) and a 5120 × 2880 initial
capture (four sources). The requested size stays 2560 × 1600. For both
profiles deliver a damaged packet and a packet on the wrong route.
For the four-source case send three distinct video sources, duplicate one source and replay a
packet. No display command may be observed through the coalescing delay.
The fourth distinct authenticated source permits one display command.
Continue sending after the request and check that no second command
appears. Disconnect or revoke access in separate trials during the
delay and require zero commands. For a one-source capture, one valid
source is sufficient. Withhold layout confirmation until the 1.8 s
test presentation deadline in a further trial. Require a protected
wake and closure, even if fresh packets continue. No trial can uncover
the initial desktop, grant input, open Standard or satisfy physical acceptance.

### Protected virtual display transition

Use the indexed synthetic chained records in
`iosTransportQA.displayTransition`. Start after the existing first
configuration. Check an initial physical layout and a completed media
answer. After command 29, send the protected virtual display followed by a
new offer using the original port pair. Withhold the second answer until
the client sends a fresh configuration. Neither a packet from the retired
configuration nor traffic arriving before the second answer may create
a decoder binding. Send a fresh authenticated source, install only the
confirmed full-frame map and deliver synthetic HEVC to the hosted viewer.
Verify independent packet counters and chained encryption with the
fixture verifier. These records are test inputs, not Mac captures.

Also start the authenticated replacement with the HEVC parameter sets
and a single picture, without sending a preliminary packet to announce
the source. Require one decoded update without resending any packet.
Repeat with the viewer replaced before that picture and require zero
updates. Test the indexed initial video types, byte and packet limits,
one-time ordered drain and discard on overflow. Only the approved new
source may retain its first burst while the decoder attaches.

Require zero presentation and input permissions on the simulator.
Reject the indexed wrong geometry, stale identity, physical or locked
screen, malformed, additional and out-of-order cases. Keep a Files read
pending through the transition. No case may open a replacement login.
Replace the attached session while waiting for the new source and
require a protected release with no receiver. In a separate trial with
a decoded frame but no receipt from the screen, require the original
presentation deadline to retire the receiver and wake the peer.

### Alternative protected geometry

Use the indexed physical layout and answer followed by the separately
chained records in `iosTransportQA.geometryHandoff`. The requested backing
is 2560 × 1600. Exercise two other valid virtual sizes, an identical
repeat, changes to an already reported size, out-of-profile dimensions
and reserved fields. Withhold or corrupt the second answer and interrupt
the protected release in separate trials. Never bind an alternate
source, present a frame, admit input or change the requested size.
Require a single protected display request and keep a Files read pending.
Only a fully confirmed alternate layout with successful cleanup may
start Standard once on the same SSH parent. The indexed wrong point,
backing, origin, display identity and locked cases remain terminal.

### Initial silence without a source map

Use the same indexed physical layout and first answer as the protected
display transition. Supply the viewer before connecting. The startup
owner arms the first video deadline without help from the test. Never
install a synthetic map or bind a decoder in the silence trials.
Require exactly one new forwarded Standard handshake after complete
negotiation, sustained silence and confirmed cleanup. Withhold, truncate
or corrupt the answer, leave a partial next record, send traffic on
either socket, replace the viewer or revoke access. Each must prevent
the handoff. Check cleanup refusal, cancellation and late integrity
failure separately. Withhold the replacement channel after the server
receives the second forwarding request. Replace the viewer or report
an integrity failure before returning the channel. Require closure of
that child with no login or delivered socket. Include a zero-length
datagram as a separate case. Keep a Files read pending in every trial.

### Audio without initial video

Use the same no-video deadline and complete first protected exchange.
Generate synthetic type 101 packets from the scripted peer's ephemeral
audio material. No audio session, decoder or playback is permitted.
Verify a single packet and a batch, and ensure the authorized replacement
uses the original SSH parent. Include wrong keys, ports, payload types,
duplicate sequence, damaged tag, additional source, zero-byte datagram
after valid audio, a missing answer and refused cleanup. These trials
must not start Standard. Keep a Files read pending through each decision.

### Local media port conflicts

Use the hosted simulator transport and the indexed first protected
offer. Exercise real bind conflicts on OS-assigned loopback ports at
the first and second socket requests. Keep a Files read pending across
retirement. Require zero configurations, no display request and no
decoder. Prove the first socket can be rebound before opening Standard
when the second socket is unavailable. Verify that generic local errors,
an altered control record, access loss, failed cleanup, a retired viewer,
late integrity failure and an absent replacement handler cannot hand off.
Also cancel the socket provider, queue a datagram before adoption and
leave an incomplete control record behind a valid offer in separate
trials. None may start Standard.
Use an initial media timeout longer than the test wait to keep the
socket failure path distinct from silence.

### Initial decompression session

Use the indexed protected display transition and a locally encoded HEVC
picture. On the simulator only, inject a failure at the first decoder
creation call on that instance after CoreMedia parses the parameter sets.
Exercise the two unavailable statuses, a different status, incorrect
dimensions, partial control before and during release, stale packets,
missing handoff, cleanup refusal, late integrity error and viewer
replacement. Keep the clean cases free of deliberate packet replays.
Require the original display
request, a protected wake for a healthy stream, no input or presentation,
both UDP sockets closed and an uninterrupted Files read. Only a confirmed
local availability error with a clean retirement may open Standard once.
Do not infer physical hardware availability or host restoration.

### Early availability

Exercise the pre-media decisions separately with the same synthetic
SSH server. A Standard-only capability reply must avoid direct TCP.
A refused TCP connection after a key-only query permits a single
replacement. Both must use a fresh forwarded channel on the same parent.
A late integrity failure for a retiring generation must veto opening a
replacement even if the other cleanup checks pass.

### Protected cursor acceptance

Continue the indexed replacement control stream at counter 6 using
`iosTransportQA.viewerCursor`. Rebuild examples from the manifest's
desktop tunnel shapes and positions. Verify exact image pixels and
hotspots, cache selection and misses, row padding, transparency, position
ownership, a fragmented update crossing local input and rejection of
invalid framing. Include a cursor ID whose bytes resemble a media marker.
Exercise the attached viewer while Files shares SSH. A synthetic
presentation receipt is only a test of ordering. Physical cursor alignment
and motion still require a real viewer and Mac.

### Protected background return

Use `iosTransportQA.viewerRecovery` to drive the real viewer's inactive,
background and return callbacks with synthetic accounts and loopback
channels. Every trial starts with the indexed replacement picture and
a pending Files read. Check the presentation and input gates, forwarded
query and direct connection counts, stale-owner exclusion, bounded wait,
clean shutdown, and retention of the SSH parent. Simulated host cleanup
and a synthetic presentation cannot grant device admission. Verify
display and speaker restoration separately on physical hardware.

Use the indexed input batches for the initial pointer, held Option,
drag and combined release. A queued key pair must be discarded. After
the first wake, a restored owner must not inherit any of these events.
For a mismatched direct key, observe only whether any login bytes arrived.
Require a display release on the confirmed replacement even if the
picture deadline expires or the operator backgrounds it before reveal.
For the positive key rotation case, use a newly generated synthetic RSA
key on both new connections. Neither its value nor an earlier observation
may be persisted. For confirmed replacements, verify display release
before the viewer notifies the connection owner to disconnect.

Change the synthetic route class while restoration is pending and the
path generation alone between direct connect and the replacement login.
Both attempts must end with the original Files read intact, no new
desktop login and no Standard retry. A fresh, already validated VPN path
on entry to foreground return can present using the same SSH parent.

### Viewer display changes

Drive `iosTransportQA.viewerSwitch` after a synthetic protected presentation.
Verify menu state, advertised pixels, confirmation ownership, transfer
warnings, refusal of a live resize, shutdown ordering and the new
connection request. Keep a synthetic SFTP read open for the decision.
Exercise cancellation, revoked rights, loss of foreground, unconfirmed
cleanup and a stale viewer. Record a connection request separately from
a successful second desktop and from physical display restoration.
After the held read completes, close the synthetic SSH parent. For
approved Mirror and Trackpad changes run the normal coordinator on that
viewer against the same synthetic peer with a fresh parent. Verify the
Mirror quiet interval and frame. Observe the first image in the viewer
before the Standard session marks its baseline ready. Input must still
be blocked and no preset saved. Wait for the subsequent verified selection
callback, then require the same session, complete frame, unblocked input
and one Mirror save. Verify that Trackpad receives geometry without
requesting pixels. Require no second direct connection. Exercise
the Portrait action on phones only. Withhold restoration beyond the
test budget and start a new transfer during cleanup in separate cases.

For `iosTransportQA.viewerSwitch.protectedModeSwitch`, exercise confirmed
staged switches in both directions. Keep verification on the existing SSH
parent with a new child and no added wait. Disconnect the idle parent before
child reservation and verify one fresh open. Deny forwarding, interrupt the
key proof, fail the fresh open or change trust and verify no further open.
Block input and persistence until the requested display is presented.

For `iosTransportQA.virtualReconnect`, keep the original viewer and its
coordinator throughout. Start on the complete protected Balanced desktop
and confirm a different size from its menu. Hold the restoration check
open after both media readers close. No new connection, input or size
decision is allowed while cleanup is pending. A Virtual to Virtual change
owes no Mirror delay. Require a fresh SSH login, new eligibility decision
and, if attempting protected video, a fresh key query on the new parent.

Use the indexed smaller and larger layouts as exact replacement targets
in these cases. Decode the new picture before its synthetic presentation
receipt. For untested device routes verify the exact Standard resize and
withhold the last row. Use the indexed unaligned viewport for both a
protected device-sized reconnect and a capability refusal. Verify the
protected menu, actual new size and last valid input pixel. Require
Standard to use the original viewport on refusal. Exercise a separate eligible request that receives
a Standard-only capability reply. A stale receipt must not unlock input
or change the saved preset. Only the complete matching desktop can
publish a second ready event and one corresponding size decision. On a
changed direct key or lost control before presentation, keep the previous
verified size and require explicit recovery. No third login is allowed.

Repeat the protected landscape and phone portrait changes with the iPhone
trial policy, which has no physical restoration signal. For portrait use
the indexed rotated geometry as the requested target and as the starting
desktop for the return to landscape on a phone. Retain the negative case
for that same reply when landscape was requested. Require
the original protected wake and released sockets, two SSH and key checks,
an exact replacement presentation, and input at its last pixel. For the
portrait replacement, leave the server control channel quiet for eleven
seconds after presentation. Verify that the same surface and connection
are still active before sending that input. No physical restoration
result may be synthesized. Run the indexed phone replacement cases with the trial policy as well
as the independent confirmation tests. Exercise the same Standard child
after silent initial media, a protected return with fresh verification,
a rejected return, a confirmed Mirror change and a cancelled Trackpad
confirmation. Require the release barrier, a single replacement at most,
no input before target validation and no automatic retry after commitment.
Replay authenticated wake repeats on a confirmed display with an
unavailable decoder too. Keep the pending request bound to its session,
orientation, dimensions and scale across the freshly generated capture
identity. An incomplete or changed wake reply must still prevent fallback.
In a separate live trial, switch from Balanced to More Space, present
the new picture and keep the session open. Deliver the indexed
`liveOfferReplies` on the new stream. Include a delayed repeat, a
fragmented repeat and a second authenticated copy. Require the next
cursor update on the same control stream, another complete picture
and working input on the same receiver without another login,
configuration or display request. Changed ports,
changed non-port bytes, duplicate answers and invalid records must
stop the session with input disabled and no fallback.
Repeat the phone switch with the delayed covered-capture packet from
`inputOldPackets` before the first replacement picture. Require the
rejected packet to remain under cover. Only a fresh, verified picture
can precede the explicit change. Exercise a drop during release separately.
Run `viewerSwitch.virtualRelease` with the same covered-capture packet.
A confirmed Mirror switch may proceed after verified virtual presentation.
Repeat the packet after source binding or during the protected wake and
require stage 132, both sockets released, no new login and no save.
Trackpad still requires a clean history, even for a pre-binding drop.
Check the protected viewer with both an unsolicited cursor shape and a
cleared shape. Neither may place a second arrow over the video.
For a confirmed change from the default virtual desktop, continue the
indexed replacement exchange at record 6 with `displayTransition.wakeReplies`.
Only send these synthetic replies after receipt of the protected wake.
Check matching layout, matching port announcement, both in the same read
and a fragmented report. Expect a single fresh connection and no new
configuration on the old one. Changed geometry, a changed port, another
answer, corrupt or truncated data must leave the original size saved
without another login.
Reject a click while the new display is covered. Once ready, send one
synthetic primary click on the new bottom-right backing pixel. Check the
press and release at the synthetic recipient. The protected fixtures
include the batch for each exact fixed size. For Standard, derive both
coordinates from the confirmed layout, including device-dependent sizes.
No click may reach the previous connection.

### Hosted coordinator

Use `iosTransportQA.adaptiveFeedback` to check the pinned engine's
existing rate control with connected loopback sockets. Require a
single display advertising 60 fps and a Mac-rendered cursor for both
configurations. Check that the protected release does not re-enable
separate cursor encodings. Drain old traffic at the transition. Wait for the
replacement video source before accepting feedback. Authenticate
rate reports with the synthetic peer's current video return context.
Check the echoed frame timestamp, the count of packets preceding it
and a bounded bandwidth estimate. Never accept video reports on
the audio socket. Exclude the pre-attachment source discovery packet
from the frame count. After presentation, omit the indexed number of
video packets or swap the first two packets of the second picture.
Confirm the loss burst and its return to zero. Reordering alone must
not produce a confirmed loss. Require a second complete picture on
the same session and receive the indexed right-click press and release
at the last pixel (viewer mask 4, Apple wire mask 2). Check release
and silence after teardown. This does not
measure actual host bitrate or the physical presentation rate.

Exercise the pinned decoder's failure classifier on the simulator after
actual decode, both before and after a synthetic presentation. Include
a status that would permit Standard only during initial creation. A
latched failure must reject a pending presentation and further input
before the main actor processes the failure. Check one protected display
release and no Standard login. For nonterminal damage and reference loss,
decode a second complete picture on the same session and retain input.
Retire the owner before delayed delivery in a separate trial. Keep the
injection path out of the unsigned device build and Standard.

Use the policy provider to simulate a missing path generation, a path
replacement before the first query, a new LAN during direct setup, a
change while confirming cleanup, a change before first presentation and
a change after presentation. Count logins and children as well as direct
connections. Test a decoded second update on the established stream.
These cases check the consumer of path observations. They do not validate
network detection, real interface changes or a VPN route.

Use `iosTransportQA.coordinator` to drive the normal viewer connection
action with an ephemeral synthetic SSH server. The simulator-only loopback
adapter may substitute the UDP endpoints for that server only. Never
change the production address checks. Count SSH logins, forwarded
children, direct connections, Standard exchanges and connection saves.
Include a real Standard Mirror to protected virtual switch and an explicit
new connection after fallback. Use a synthetic presentation receipt only
after decoding a complete update. The original size and login decisions
must survive until presentation. During a cancellation or failed cleanup
no delayed callback may install a replacement.
Exercise background entry both before first presentation and while
awaiting fallback cleanup. Foreground return from an interrupted startup
requires explicit recovery. Only an already presented protected session
uses the automatic protected return.
Exercise access loss both immediately before a pending presentation
receipt and on a committed desktop. Stop input and further presentation.
Neither case may start a new login or select Standard automatically.

For the coordinator cases with a Standard picture, exercise the existing
Standard protocol through the real SSH child. Use generated single-display
metadata and two distinct solid Hextile regions. Hold the final row until
the session counts all other pixels. Input, readiness, and size persistence
must still be blocked. A matching virtual display requires no resize.
A different virtual display requires a fresh complete baseline before
the one correction. Check the exact resize packet, both regions in the
resulting image, one readiness and size decision, and input delivery.
Cancel a separate incomplete image and verify that it cannot commit.
Include both device sizes where supported and all three fixed choices.
This test uses no live desktop or recorded framebuffer.

Use the indexed `iosTransportQA.launchMeasurement` stage sequences to
check both engine outcomes, first-use trust, early refusal, silent media
and changed direct key. Require nondecreasing relative offsets, one
terminal sample per launch and no prior outcome on a new user action.
Delay the Standard last row and protected presentation receipt separately.
Neither delay may produce a ready report or an active engine label.
In the unsupported peer case omit the simulator's media override. Even
with a tested device and exact supported size, the normal peer policy
must reject loopback for direct media before the key query. Expect the
same one-child Standard measurement as an ineligible device.

For `iosTransportQA.copyText`, use the same protected coordinator and
first complete generated picture. Copy Text is unavailable before the
first presentation. Verify the full frozen image and the bounded overview
against the two light regions. Clear the preview on entry, suspend both
ordinary and composed input, and reject a second request while in review.
Follow the shared Copy Text disconnect rules during release and after
presentation. On Back, a newer complete picture with the opposite light
regions must be available without a second connection or readiness event.
It must never replace the review's frozen image. Discard the snapshot
on interruption, background, owner replacement and closure. Use explicit
simulator presentation callbacks. Run all cases in the app's navigation
controller and repeat Back and remote loss with a standalone modal viewer.
No captured desktop is required.

Use `iosTransportQA.presentationMeasurement` to exercise the aggregate
clock with skipped complete updates, an exact threshold gap, a longer
gap and a final pause. Inject duplicate, reversed and nonfinite receipts
and check a fresh single receipt after a break. In the hosted viewer
send a second generated protected picture, hold its presentation for
an independent synthetic interval and deliver a duplicate callback.
Repeat with the second picture behind Copy Text. Check both the count
and the reason for each interval ending. Include failure before reveal,
Standard fallback and interruption without new media as negative cases.

### Native mirroring in the development client

Exercise the protected first exchange without a staged resize, including
native input bounds, repeated live offers, clean shutdown without wake,
Mirror to Virtual and back, and startup handoff for a valid unsupported
layout. A malformed layout or a changed live announcement stops. Keep
Trackpad on Standard and the release client unchanged. Check the guest
console independently during the session. Physical display and audio
behavior still need real hardware verification.

Pair `displayTransition.wideMirrorReply` with the synthetic `wideMultiple`,
`wideSigned`, `wideSignedExtended` and `wideOutOfBounds` records. Both
signed examples use the Standard selected-display catalogue with a second
monitor to the left of the main one. The composite backing is 8144 × 2134. Send
the complete two-monitor layout separately from the answer. Verify that
neither a display request nor a handoff occurs on the layout alone. Only
the bounded layout plus a complete verified answer and clean retirement
can start Standard over the same SSH parent. Reject a damaged answer or
an out-of-bounds second monitor. Keep input and the receiver disabled.

For Mirror, model a server still releasing its viewer for 750 ms after
the direct connection ends. Check the full coordinator through the first
Standard picture with one SSH authentication, no virtual request and no
early channel. Exercise `mirrorBusyTrials` with a clean close before the
greeting and after the viewer version. Use `mirrorRetryMS` only after
retiring a closed greeting. Check the maximum of three Standard children,
one SSH login and at most one Standard authentication. Loss of authority
during either wait, cancellation, a partial greeting, a security byte or
a rejected login must prevent any additional channel.

For Virtual Display, reuse the first two records of each valid wide
profile. The indexed `nativeMirror.cases.headless` and `headlessCombined`
each start with a single 1920 × 1080 1× native desktop, with flags 1 and 5
respectively. Mirror keeps this stream. Each corresponding entry under
`displayTransition.headlessVirtualFrames` continues that layout and answer
with the requested 2× replacement and media negotiation.
`displayTransition.wideVirtualFrames` continues each encrypted
chain using the same replacement messages as `after`. Send the four
authenticated initial sources before expecting one display request.
Check that the composite stays covered and only the single confirmed
replacement reaches the decoder. Reject a multi-monitor virtual reply.
