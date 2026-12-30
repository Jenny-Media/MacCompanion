# iOS and iPadOS High Performance profile v1

This conditional revision to [direct Screen Sharing](direct-screen-sharing.md)
applies to eligible fresh Virtual Display and Mirror starts. Standard is the default
build and the rollback path. The eligibility set starts empty. A separate
development build may test an explicitly admitted combination. Production
admission requires independent protocol and dependency review, synthetic
vectors, physical coverage, feature parity, tested rollback and approval.
A successful experiment does not grant admission. Neither the experiment
target nor its private login store is a product dependency.

Rollback uses the Standard project, package pins and viewer without any
High Performance development flags, renderer, adapter or engine. Verify the
generated Standard project, inspect its unstripped development executable
and run the hosted viewer and SSH tests in that configuration.
A hosted test build that includes the experimental renderer alone is useful
for presentation tests but cannot establish rollback. No data migration or
remembered engine choice is required.

## Signed App Store candidates

An explicit App Store archive may select the pinned High Performance package
in [the iOS release policy](../../dependency-policy/v0/ios-app-store.json).
Build a new optimized device binary with its own production selector.
The development trial and Internal Only archive cannot be promoted.
Use the same iPhone and iPad admission, SSH verification, protected media,
fallback and teardown rules below. No wire formats or decisions change.
Exclude simulator and trial hooks, diagnostic logging and test targets.
Require matching distribution profiles, package pins, license and debug
symbols. The Standard rollback archive must omit the package and renderer.
Default development builds stay Standard. Xcode Cloud archives the same
optimized High Performance App Store configuration with automatic signing,
the pinned transport and the PiP background declaration. Internal TestFlight
delivery and subsequent manual selection for App Review use the same upload.
Creating or testing a candidate does not approve customer distribution.

## One action and one owner

- The same coordinator handles saved Macs, Quick Connect, shortcuts and
  explicit reconnects. Preserve the existing progress, cancel, trust, login,
  save, unsaved credential, permission and error UI. No extra sign-in action,
  automatic enrollment or settings. Connection Details may name the active
  engine. Never persist or sync the choice, route history, measured timings,
  address outcomes or negotiated capabilities.
- Scope authority to the selected Mac UUID, account and current SSH lifetime.
  Use separate desktop attempt, media generation, layout and input epochs.
  Revalidate foreground, access, active owner and attempt at every delayed
  completion and just before any credential, output, input or save action.
  The only foreground exception for a new login is an already initiated,
  pinned SSH return during brief inactivity as defined below. Late callbacks
  from a retired generation have no effect.
- Preserve the ordered address, trust, approval and login rules and deadlines
  of the direct profile. Record the actual connected numeric peer while the
  socket is owned. Preserve address bytes, family and scope. Associate that
  peer with the owner only after verifying the SSH key and authenticating
  the Desktop account. Retain the user-selected address separately for UI.
  No re-resolution, alternate host, relay, new listener or remote command.
- Trackpad & Keyboard, a closed gate, unvalidated route or
  device class, unsupported decoder or unresolved target start Standard without
  probing. Loopback is ineligible for direct media. Shared address space alone
  cannot qualify a route as a validated VPN. Preserve the existing
  [sizing policy](ios-desktop-size.md) for Standard. Resolve device-dependent
  High Performance sizes as specified below.
- A validated path has an in-memory generation supplied by the connection
  owner. Change it whenever the selected path is replaced, including a
  change between two LANs or a return to the same class. Withhold it if
  continuity is unknown. Never derive it from a host name, record network
  identifiers or persist it. A class label alone cannot authorize video.
- Bind an attempt to the route class and generation. If eligibility has
  changed before the key query and access is still authorized, use the
  untouched Standard channel. For an automatic fresh SSH return, select
  the route after verification as described below. Once the query starts, stop on path change
  through first presentation, including during cleanup and fallback.
  Access revocation always stops. Do not redial, move the media sockets
  or start another login on a stale path. The Standard worker must
  recheck the same attempt immediately before releasing credentials.
  A malformed direct RSA envelope fails verification at stage 122 before
  login. Only a submitted login can be reported as rejected.
- A path observation alone cannot switch the engine of a presented
  desktop. Keep the verified peer and protected streams while they are
  healthy. An actual connection failure uses recovery. On foreground
  return take a fresh eligibility snapshot before waiting for restoration.
  Hold it through first presentation when reusing the same SSH connection.
  A changed path cancels that replacement. Only the verified idle SSH
  closure described below permits a new path snapshot.
- The parent owns SSH, not the viewer's forwarded child. Only one desktop
  child can be opening, live or retiring. Preserve bridge flow control and
  resource bounds, EOF propagation, cancellation and the two-second close
  watchdog. Closing one child must leave the parent usable for [Files](direct-files.md).
  A forced or uncertain close never authorizes a replacement child. Losing
  the parent revokes all children and direct media. Retire owned resources
  once, with no implicit replacement or saving of a failed connection.

### Development startup measurements

Only a developer observer installed before the connection action can
receive one in-memory sample per attempt. The sample contains fixed
stage codes, monotonic millisecond offsets from coordinator entry, a
route class, an optional fallback reason and a terminal result. Derive
counts from these stages. Never collect an endpoint, identifier, key,
credential, peer error, packet, input, desktop content or wall time.
Never put samples in the existing display diagnostic file, preferences,
logs or the next attempt. Observations have no authority over policy.

Measure first trust separately within SSH. Mark forwarding after the
first child opens. Mark selection before the key query, successful direct
key comparison before login, and desktop acceptance only after Mac
Authentication and the desktop handshake. Distinguish protected control,
UDP readiness, covered capture, confirmed layout, authenticated target
video, complete decoded update and foreground presentation. Do not count
an earlier capture as the usable picture.

Fallback starts when the owner selects retirement. Record completed
retirement before the second forwarded child opens. Include Standard
startup and its first usable picture in the original sample. Cancellation
or an unsuccessful launch never emits a ready result. A retry starts a
new sample with no history. Report only the active engine in the existing
Connection Details after readiness. A timing sample is neither a
device eligibility signal nor an independent input-to-display measurement.

### Development presentation measurements

The transport QA driver can request a separate in-memory summary for
each uninterrupted foreground interval of one protected display. The
startup sample remains one per launch. Keep only aggregate counts and
relative times. Apply the same privacy and storage restrictions as for
startup. Never use either sample to select an engine or admit input.

Count a distinct complete update only after its positive Metal presentation
receipt and successful foreground reveal for the current owner and layout.
Recheck after synchronous viewer callbacks. Never count a submitted
buffer, decoded region, hidden receipt, repeated callback or superseded
generation. Between the first and last counted receipts report the number
of intervening complete decoder updates without a counted receipt. This
does not measure missing network packets or motion that the Mac never sent.

Compute the rate as the number of intervals divided by the difference
between last and first drawable presentation times. Report the longest
gap and count gaps of at least 250 ms as a diagnostic for the moving
target. With only one receipt the rate and longest gap are unknown.
Independently measure elapsed time from first callback to observation
end and silence since the last callback on a continuous clock. Do not
subtract times from different clocks or hide a frozen tail in an average.
These values do not establish physical visibility or interaction latency.

Close the interval at review, interruption, loss of visibility, display
change or retirement. A fresh visible receipt can start another interval.
Do not bridge a pause, emit empty samples or carry counters into a
replacement. A failed startup or Standard connection emits no such sample.

## Verified direct session

1. Open one temporary SSH direct-tcpip child to 127.0.0.1 on the saved
   Screen Sharing port. Request only the type 33 public key. Send no
   Screen Sharing login through this child. Bound response bodies to 8192
   bytes before allocation. Require exact, consistent framing and a complete
   valid DER RSA public key of at least 2048 bits. Reject unsupported and
   malformed encodings. Keep the reference only in memory for this attempt.
   Join child retirement before direct login. Keep the SSH parent alive.
2. Connect TCP directly to the verified numeric SSH peer on the saved
   Screen Sharing port. Verify the actual peer, family, scope and port.
   Compare the full type 33 key bytes from this live connection to the fresh
   reference before forming the credential response. The SSH host key
   authenticates a different service. Never compare those two kinds of keys.
   Bind the check to this stream and consume it once. Every replacement
   requires a fresh reference and comparison. Discard all reference material
   at consumption or retirement. Never cache a successful comparison.
3. Admit only Mac Authentication (33) on that direct stream, with the current
   Desktop login, original UTF-8 bounds and no truncation. No transport
   reconnect, alternate authentication, password typing, clipboard action,
   automatic file sharing or internal engine fallback. Standard alone uses
   Apple ARD (30) over SSH. Require an unambiguous authorized existing session
   for the intended user. Do not switch users, choose another session,
   unlock the Mac, approve a prompt or start a new login session implicitly.
   For a direct High Performance connection only, after successful Mac
   Authentication, successful SecurityResult and the original ClientInit,
   a completely silent ServerInit header read may trigger one TCP greeting
   check after 1500 ms. A new accept can wake a stalled Screen Sharing
   service. Use only the same numeric peer and port on the still-authorized
   route. Send zero application bytes and discard the greeting. Close within
   500 ms or the earlier original deadline. Cancel on progress or retirement.
   Never transfer the new socket, accept its data as a desktop response,
   repeat credentials, extend a deadline or authorize fallback. The original
   connection alone must complete every handshake and verification step.
4. Key equality alone is insufficient. Require cryptographic confirmation
   of possession and binding of fresh protected control and media to that
   same successful login. Validate authenticated control before trusting
   offers, configuring media or accepting remote actions. Require protected
   output including input and feedback. Fail closed if the implementation
   cannot demonstrate these properties. No new protocol, improvised key
   derivation, application pairing or legacy grant semantics.
5. Use connected UDP only on the same verified numeric peer, retaining the
   same scoped interface. Require equal negotiated local and remote ports in
   5900–5902. A custom TCP port never broadens this set. No redirects, reuse
   of another connection's descriptor or unprotected video. Transfer each
   socket exactly once and close on every failed transfer. Authenticate SRTP
   and SRTCP per direction, generation and source. Reject duplicates, retired
   contexts and invalid packets before changing playback or replay state.
   Check the UDP socket, payload type and negotiated receive context
   before consuming a packet index, including in batched and buffered input.
   Keep readiness, codec and pending frame queues bounded. Discard isolated
   invalid packets. A confirmed integrity failure cannot become a timeout.
6. For Virtual Display request one exact size. For Mirror leave the
   physical layout untouched. Use adaptive quality up to 60 fps. Discard
   required audio traffic and never play Mac audio. Keep the audio session
   inactive except for the opt-in AVKit presentation described below.
   Do not change the Mac's speaker settings. Disable content-bearing logs,
   diagnostic dumps, trace payloads and engine credential retention. Preserve
   privacy covers and the app's existing interruption and recovery rules.

   Keep adaptive rate control on the active protected video stream.
   Send feedback only after identifying its authenticated video source
   and only on that stream's socket, using its current outgoing SRTCP
   context. A replacement display must establish its own source and
   counters. Confirmed packet gaps may affect quality feedback. They
   cannot authorize an engine change, a new login or a resize. Stop
   feedback when the stream retires.

## Development wire subset

The simulator profile accepts the Apple greeting `RFB 003.889\n` only.
Read one unsigned byte, then exactly that many distinct, nonzero security
types. A zero count is failure. Only a well-formed list containing type 30
can establish Standard support. The type 33 request is the indexed
`sshTransportPolicy.ownership.keyOnlyRequest` in the direct profile.
The bounded key query has one monotonic deadline across all reads and writes.
A partial reply, cancellation or unconfirmed channel close yields no key.

### Development control connection

Only after the forwarded query has retired may the attempt create its
single direct control stream. Dial the saved numeric socket address with
only its port replaced. Check the connected address, family, scope and
port before the first write. Never resolve a host name or retry a dial.
Loss of SSH ownership or cancellation closes the stream. A confirmed
connection refusal before any handshake may enter the existing retirement
policy. A deadline, an uncertain endpoint or any later I/O error cannot
stand in for a refusal.

Use one absolute monotonic setup deadline through protected confirmation,
including partial reads and writes. Bound each transfer and permit
only one outstanding read and one write. After the current viewer presents
the confirmed desktop, waiting for the first byte of the next
protected control record is idle time. Video travels independently over UDP.
Only the protected parser at an empty record and message boundary can
identify this wait. Apply the rule also to a boundary read already pending
at first presentation. Never extend setup, media, presentation, write,
partial record or partial cursor deadlines. A local stop, loss of the SSH
parent or remote close still interrupts the idle read. A replacement
connection starts with its own deadlines. A short read must never reorder
bytes left over from a longer receive. Limit exact transfers to 16 MiB,
individual receive chunks and unsolicited read-ahead to 64 KiB each.
During protected negotiation, cap each ordinary framebuffer update at
16 MiB including headers and 4,096 rectangles, counting actual rectangles
through LastRect. Reject legacy resize encodings. Preserve ServerInit
dimensions for protected physical layout checks and derive input bounds
only from the confirmed display. The first fragment after an empty
protected boundary starts one operation budget. Subsequent reads share
that deadline until both record and message parsing are complete.
Backpressure must not block the opposite direction. The first local close
or cancellation fences further writes, interrupts outstanding work and
joins socket retirement. Local close must not emit an unsolicited loss.
Report an idle remote disconnect once. All subsequent opens on the same
stream fail. Loopback tests of the transport do not qualify loopback for
selection or grant direct login.

### Key framing and media progress

Require a four-byte big-endian body length (8 through 8192), two version
bytes, a four-byte big-endian DER length, exactly that many key bytes
and one final zero byte. The request remains unchanged. Accept only
these reply pairs on both paths.

- `00 01` with canonical DER SubjectPublicKeyInfo as observed on the
  physical Mac. Require rsaEncryption with explicit NULL parameters
  and one byte-aligned BIT STRING containing the canonical PKCS#1 key.
- `01 00` with canonical bare PKCS#1 as exercised in the offline profile.

Require an RSA public key of at least 2048 bits. Reconstruct the expected
encoding from the exported public key and compare every byte. Reject
crossed pairs, unknown versions, noncanonical encodings, extra data and
length mismatches. Compare the original complete DER bytes across both
connections, including the wrapper. A different encoding of the same
key cannot authorize login. A failure ends the attempt without fallback.

Use a 64-packet replay window per verified context, source and direction
with authenticated extended 48-bit SRTP or 31-bit SRTCP indices. A bad
tag or stale context cannot advance the window. A new key generation
invalidates prior protected-control confirmation, media and presentation
authority. Require new protected confirmation before configuration.
No-media expiry requires a current verified configuration, ready UDP,
elapsed budget and no accepted video. A stale timer has no authority.
A terminal failure during retirement overrides a pending handoff.
A Standard handoff also requires advertised type 30 support.
Bind each query to the SSH parent, configured port, Mac, exact account
bytes and attempt. Reject a stale owner before taking the child socket.
Only an active owner may use a completed response. Standard selected
up front takes the original unconsumed child.

After the first authenticated video packet, replace the no-media deadline
with one bounded presentation deadline. Progress must not reset this
deadline. If it expires without a specific eligible failure, stop. Cover
again on requested layout changes and require fresh video for the new
layout. A display timeout after commitment uses same-engine recovery.
A confirmed protection or authority failure always wins over retirement.

## Datagram transfer in the development adapter

Before the forwarded key query, an eligible fresh launch checks local
capacity for the whole permitted port range in the verified peer's address
family. The negotiated pair is unknown at this point. Bind and immediately
close one temporary datagram socket at a time without reuse, connection,
reads, writes, or transfer. An occupied candidate keeps the original
verified Standard stream, even if a later offer might have omitted that port.
Check again on every launch. Other socket errors remain terminal.
This check grants no media authority and cannot eliminate a later bind race.

Require the verified configuration epoch before creating a connected UDP
descriptor. Construct the remote endpoint from the frozen numeric peer and
the negotiated port. Require an exact match to the offer before opening a
socket. Use the corresponding address family and no port reuse. Check the
actual peer and local port again after connecting and before transfer. Permit
only one transfer per negotiated port per generation. Keep ownership local
through cancellation and failed adoption. The engine owns a descriptor only
after synchronous acceptance and must join closure at retirement. A port in
use is a specific availability signal. Treat endpoint uncertainty and
unclassified socket errors as terminal. An event from a retired media
generation cannot configure, open a socket or request fallback.

### Occupied UDP port during protected startup

Only a local bind reporting `EADDRINUSE` for one of the exact ports
in the first verified offer can signal an occupied port. Carry this
result separately from an end of stream, a network error or a media
quality event. Finish adopting or abandoning the descriptor before
reporting the conflict. Require the original authenticated control
context, no pending record, no earlier media configuration or display
request and no input or presentation. No media timer may turn another
failure into a port conflict.

Stop reading that offer and join the direct stream and any earlier UDP
socket. Recheck the control context and both the actor and socket receive
counters during retirement. Include zero-length datagrams and any unread
datagram still queued when the socket reader stops. A final receive check
that cannot establish an empty queue must veto handoff. A datagram on
the first socket or a terminal failure vetoes this handoff. Only after
successful cleanup and fresh
owner, viewer and parent checks may the same single replacement procedure
as silent startup begin. Never reuse either desktop stream or reopen a
UDP port on the failed attempt.

## Selection and commitment

Start one High Performance attempt after SSH login only if all admission
conditions hold. Before consuming the verified Standard child, reserve the
local renderer for the selected size. If local allocation fails, keep that
child on Standard. Do not attach the renderer before layout confirmation.
An early valid capability response without type 33 or a
confirmed direct TCP refusal may permit Standard. After protected setup,
a local media port conflict, unavailable UDP, no arriving video, unsupported
exact geometry or local decoder unavailability may permit Standard. Require
positive evidence for each category. A generic timeout, dark pixels, unknown
failure, partial handshake or ambiguous session decision is insufficient.
Bound the no-media interval from protected configuration and UDP readiness.
Give authenticated decode and display progress their own bounded interval.
For a fresh device trial, allow three seconds from UDP readiness for
initial capture in both Virtual Display and Mirror. The duration of the SSH
reference exchange does not affect this deadline. If the staged device trial has received
authenticated audio from the current initial exchange but no video by this
cutoff, allow five additional seconds once, measured from that cutoff.
Later audio must never renew the timer. Total silence receives no extension.
This timer can only request the existing verified silent-media handoff.
Positive capture cancels that window. Preserve the separate ten-second
display and decoder budget.
Set production budgets from paired physical measurements.

An interruption after the SSH reference query begins, including before
a Standard fallback presents its first picture, must end that attempt.
An interrupted display change or a second interruption during recovery
must leave an explicit retry on return. Never replay a display change.
This includes the time spent waiting for the previous display to close
and establishing the new SSH connection. Retirement of an interrupted
owner must finish even if the viewer has already removed its surface.
Keep the verified address and encryption details during a replacement
on the same SSH parent. A new parent must establish its own details.

Reject changed, missing or malformed keys, substituted peers, rejected or
ambiguous logins, malformed negotiation, denied forwarding, failed protection,
revoked access, cancellation, backgrounding during startup and unsafe cleanup
without fallback. Close a failed generation to input and callbacks, cancel
timers, retire all of its surfaces, display work, sockets and channels and
await cleanup. Only a known-safe pre-presentation failure on a live verified
parent can start one Standard login. Use one fresh child except for the
explicit pre-authentication Mirror greeting exception below.
Reserve the single opening before waiting on the SSH parent. Exclude
duplicate requests during that wait. Check the attempt, account, parent,
access and cancellation again after opening, before synchronous delivery.
An integrity failure from the retiring generation may veto an outstanding
opening through this boundary. If a late child cannot be delivered, close
only that child and join its retirement. Do not close an active Files
transfer or open another replacement after an unsuccessful handoff.
Never reuse a consumed stream or retry a rejected login. Verify an existing
virtual layout before requesting a resize. Do not apply the Mirror delay to
a Virtual-to-Virtual handoff.

Commit only after the foreground viewer has presented a complete protected
frame matching the current attempt, generation, orientation, scale and
layout. Packet counts, a decoded band, a compositor commit or a ready layer
alone are insufficient. Keep content covered and input blocked until then.
Publish ready and fulfill requested saving once. Preserve the shared canvas,
viewport, visibility badge, Copy Text, keyboard, pointer, shortcuts, pending
input cancellation, Files and one Live Activity. No automatic engine switch
within a presented session. Adapt quality in place. On interruption release
input. Apply the protected background return rules below.

## Virtual desktop sizing

Resolve the requested preset with the existing iOS Device Viewport size
function using the current scene's usable pixel dimensions. This includes
Standard's four-point alignment and bounds. Keep the original viewport for
a possible Standard startup. An unresolved viewport
for a device-specific preset cannot qualify. Fixed presets do not require
a viewport. Keep the chosen orientation even for a square viewport.

The pinned fixed-size codec profile requires at least 640 by 480 points,
whole 16-pixel columns and 8-pixel rows, at most 5120 pixels per axis and
at most 3840 × 2160 pixels in total at 60 fps. Apply those constraints to
the three fixed presets unchanged. For Device Landscape and Device Portrait,
keep a compatible result exactly. Otherwise use the nearest width divisible
by eight points while keeping the height. On a tie prefer the higher width
unless it exceeds the pixel budget or violates orientation, then use the
lower width. For a portrait width below 640 points, grow to 640 and scale
the height proportionally, rounding to the nearest four points and clamping
at the existing 1664-point limit. Retain 2× density, orientation, the
six-million-pixel budget and the user's preset. Never adjust a received
layout to make it pass. Require the exact chosen pixels for the protected
viewer, input and verified-size persistence. A future engine version
must be checked again. These checks establish representability only.

Reject an incompatible target before the SSH key query and give the
untouched child to Standard. During a session reject an incompatible
resize before changing layout, input permissions or saved preferences.
Use the existing recovery UI. An admitted change still requires a fresh
layout identifier, a verified host layout and a matching presentation.

## Shared desktop presentation

The iOS viewer binds handlers to one session object before startup. Only
Standard accepts a forwarded consumer socket. A replacement must never
receive its predecessor's socket, UI events or pending input. Keep the
Standard image path. A video surface in the development build belongs to
one owner, generation and layout. A replacement or background pause retires
the surface. A retired surface cannot be reused. Its late callbacks cannot
restore visibility, publish connection status or supply a snapshot.

Attach the video layer inside the existing zoomable canvas, behind a cover
until a full current frame has been presented. Use the exact target pixels.
A complete source update covers the entire layout once with no holes or
overlap. Accept a single buffer or aligned bands of the same update,
with origins measured from the top left. Keep source buffers immutable
while rendering. Bound work in flight. Reject stale completions and zero
presentation times. A command buffer completion by itself is insufficient.

Until reveal, the viewer may resubmit its newest complete immutable picture
after a skipped or missing drawable or a transiently hidden window. Drain
prior rendering first, invalidate prior draw callbacks and check the current
visible attachment. Require a fresh positive presentation before reveal.
Bound retries by count and the original presentation deadline. Never infer
permission for Standard from a missing presentation.

If the first two covered redraws still yield no positive presentation,
the third may replace the Metal layer once, in place under the same
cover. Keep the same surface owner, layout, protected stream, retained
picture and retry budget. Drain GPU work first. Discard callbacks from
the old layer, including failures for a resubmitted picture. Never replace
a layer that has presented or credit the replacement itself as a receipt.

Bind the decoder output to the attempt, protected generation and verified
host layout before submitting buffers. Use a new surface identity for each
binding even when the dimensions repeat. A delivered callback cannot
assign an old buffer to the current identity. Require authenticated media
before submitting an update. At presentation, check the exact surface,
session, layer, active scene and viewer window. Verify that the viewer
actually removed its cover for that frame before publishing readiness or
permitting input. Recheck ownership after synchronous viewer callbacks.
For a physical Mirror session, keep the cover and input gate through
the first two seconds from media readiness. Count decoding toward this
window. Recheck the presented surface and owner before revealing it.
Never queue or replay user input during the wait.
Retire an old binding immediately on replacement, key rotation, resize or
failure. Await all outstanding GPU work before handing off to Standard.

If an authenticated, confirmed video stream has not delivered its first
complete picture, the client may request a keyframe on that stream up to
three times at 900 ms intervals. Stop on first complete decode, failure,
replacement or retirement. Do not extend the presentation deadline.

After first decode, an authenticated loss notification may arm one
observer for that display binding. A gap alone, idle video, or continued
decoder output with no presentation does not justify a loss refresh.
The separate inline refresh requires a lifecycle transition. After
at least 350 ms with at least three more submissions but no decoder
output, fence ordinary input, discard queued actions and release held
input. Request a fresh reference on the same protected stream. If output
remains stalled, retry after 700 ms and 1400 ms, then allow 2100 ms for
recovery before ending through normal failure handling. Never extend
startup deadlines, reopen a connection, or change engine on this path.
Stop requests when decoding resumes. Require presentation of a newer
complete picture on the same current surface before lifting the input
fence. Replaying an old drawable cannot authorize input. Revoke recovery
with its binding, including on resize, owner change and retirement.
Cancel ongoing viewer gestures at the fence. Only a new touch may press
again. Once decoding resumes behind the fence, allow twelve foreground
observation intervals for presentation. Retry drawing only the newest
complete update newer than the fence, on the same visible binding, at
intervals 1, 3 and 6 after that picture becomes available. No receipt
by interval 12 from decoder progress ends the session through
ordinary recovery. Additional decode progress cannot extend this wait.
Pause the presentation budget and redraw attempts while Copy Text covers
the viewer. A hidden receipt cannot lift the input fence. Resume the
remaining budget on return to the same visible desktop. A missing
drawable on a live retry counts as a skipped presentation. It cannot
release input or end the wait early. GPU encoding failures remain fatal.
While waiting, count submissions since the last decoder or complete
picture advance, including during Copy Text. On another qualifying
stall, raise the fence to the latest complete picture and restart only
the redraw schedule. Share the original three-request limit and
foreground deadline across stalls until a newer picture is presented.

For decoded bands, use the agreed source-to-region mapping and require
the same stream, media generation and RTP timestamp for an update. Never
infer source order from arrival order. Reject duplicate sources, unknown
regions, incorrect buffer dimensions, unsupported formats and updates at
or behind the last completed timestamp in 32-bit serial arithmetic. Treat
a half-range difference as ambiguous. Retain at most two pending source
updates. If the UI falls behind, replace a queued complete update with the
newest complete one. Do not enqueue one main-thread task per band.

Use the visible crop and the same cursor and viewport math on either path.
Copy Text takes one immutable snapshot on demand from the last presented
image in the active crop. The visibility badge may request a small preview
at most four times per second, only while visible. Drop the preview when
hidden or retired. No snapshots or previews enter persistent storage or
diagnostics. Never convert each video update to a full-resolution UIImage.

### Protected viewer input in the iOS development host

Keep the generic input entry points closed. Only the attached viewer for
the confirmed replacement display can submit typed key and pointer events.
Require the complete, revealed presentation and the active attempt, layout,
generation, stream and source at admission and at the serialized
write turn. Require a live SSH owner and an active protected decoder binding.
Never derive coordinates from points or scale them again. Reject coordinates
outside the confirmed backing pixels. Translate standard RFB secondary and
middle button bits exactly once for Apple. Use the negotiated command 16
format for supported events when advertised. Its failure must stop the write.
For this restricted profile use only the input key of the current
confirmed protected control offer. Never substitute the login key.
Command 16 uses a two-byte header (16, 0) followed by one AES-128 ECB
block with no padding. The keysym payload is 0xff, down flag, big-endian
uint32 keysym and ten zero bytes. Mouse blocks use six zeros, elapsed
microseconds as a big-endian uint32 (zero for the first move), 0xff,
the Apple button mask and big-endian uint16 pixel coordinates. The
negotiated inner format never replaces protected framing.
Enclose every batch, including release events, in the current confirmed
ComCryption stream. Never send an unprotected input record.

Keep one ordered writer per viewer with the Standard limit of 512 queued
user events. Coalesce only adjacent pointer motion with the same held
button state. Preserve wheel pulses. A click is one press and release in
one batch. Preserve each composed pair and the original modifier order.
Never move a button transition to the coordinates of a later motion.
Reserve exclusive shortcut input locally. Honor cancellations even if the
reserved work has not yet reached the writer. Completion means the local
write finished for the same owner. It cannot prove delivery to a Mac app.
On suspension invalidate pending input, then release only controls already
written on that same live display. During brief inactivity only those
releases may use an attached, previously presented surface without foreground
visibility. Never release or replay onto another display or stream. A packet
discarded for the previous media keys grants no authority and does not
invalidate a later authenticated, confirmed presentation. A confirmed
integrity error revokes pending input. Retire on an ambiguous write.
No synthetic presentation can enable the physical client. Keep the
adapter out of release builds.

### Desktop gestures in the protected development session

Keep the existing Desktop distinction between local pinch zoom and
two-finger remote scroll in Trackpad pointer mode. Remote magnification
is exclusive to the input-only Standard connection. For the confirmed
desktop use the [precise scroll message](direct-screen-sharing.md#optional-precise-two-finger-scrolling)
with its existing ranges, signed fixed-point rounding, point fields and
phases. The protected profile requires the verified Apple 3.889 connection,
type 33, a confirmed single display layout and a visible presentation.
Additionally require command 23 in the structured server command bitmap
for precise scroll. Without it retain the viewer's existing balanced
wheel path without changing the connection, saving a decision or
emitting a partial precise gesture.
It never changes the Standard authentication gate. Send one 58-byte inner
message per sample. Never duplicate it as a second gesture, simulated
momentum or a wheel pulse. Honor the existing viewer's speed, fractional
accumulation and bounds exactly once. Keep the initial anchor in backing
pixels through end, including a host cursor move during the gesture.

Use the same bounded writer as pointer and keyboard input. Canceling a
local recognizer retires only that active scroll. A completed gesture or
a prefix accepted before a shortcut must retain its order. Shortcut
cancellation removes only its unwritten groups. It cannot replay or
discard unrelated controls. A full queue, invalid change, cancellation
or suspension must still end a written begin exactly once on its own
display. No end is owed for an unsent begin. On interruption, discard
unwritten user input before releasing sent state. A release may include
only a zero-delta end at the original anchor, button-up and key-up.
Confirmed integrity or owner loss invalidates the entire input epoch.

## Review boundary

[SSH host verification](https://www.rfc-editor.org/rfc/rfc4253.html#section-8),
[forwarded channels](https://www.rfc-editor.org/rfc/rfc4254.html#section-7.2)
and [SRTP replay handling](https://www.rfc-editor.org/rfc/rfc3711.html#section-3.3.2)
motivate separate checks. These standards do not establish Apple's type 33
session binding. Independent evidence of that binding, the authenticated
record and media formats, and golden cryptographic vectors are release gates.
The indexed decision cases are policy examples only. They cannot substitute
for cryptographic or physical evidence.

### Protected QA adapter events

The QA transport uses one attempt, layout and control generation. Only a
successful comparison on the claimed stream permits a login event. Require
the current SSH owner at each callback. After the existing desktop handshake,
require the first accepted current-key control record before authorizing
socket transfer. Check the record context again after any actor suspension.
Require both negotiated channels, the current authenticated configuration
and no pending adoptions before reporting media readiness. The second
binding is the video port. This event is distinct from authenticated video,
layout confirmation, rendering and input readiness. Unexpected termination
invalidates the generation. Join the engine, its control stream and media
before reserving a Standard child. No production entry point is enabled.

For the protected iOS trial, send the initial pixel format, encodings,
viewer configuration, protected stream request and first framebuffer
request in order in one application write. Do not yield between the
configuration and the request for protection. TCP may still split or
combine messages. A type 1 video setup rectangle before the accepted
protected offer and verified control record remains terminal. Distinguish
that ordering failure from an end of stream without logging payloads.

### Binding a verified picture in transport QA

Require a confirmed layout identifier, exact size and complete source
map for the current attempt and generation. The iOS transport may bind
one receiver only after both protected routes are ready. Never infer
source placement from arrival order. Drop video before source binding.
After that binding, only the protected replacement described below may
hold its first ordered packets until the decoder attaches. A verified, ordered video delivery
ends the no-media wait even if decode has yet to complete. It cannot
authorize input. Submit only complete current-generation updates to the
original viewer binding. A retired receiver must synchronously discard
pending output before any asynchronous decoder shutdown or handover.
A new layout or key must never inherit the old delivery authority.

Use a single pixel format check for decoded updates and viewer bands.
Allow BGRA and the indexed native 8- and 10-bit bi-planar 4:2:0 and
4:4:4 formats in video or full range, including their indexed lossless
surface formats. The approved bi-planar buffers must have two planes.
Preserve the original buffer for Core Image and the existing SDR surface.
Do not reinterpret compressed data as planar bytes or ask the decoder
to convert frames to BGRA. Reject other formats before they can count as
a complete update. Neither a supported format nor a decoder callback
replaces exact source, generation, size, timestamp or presentation checks.

### Initial capture before a virtual layout

The Mac may send video of the initial capture before accepting a virtual
display request. Keep this content covered. The QA engine may observe
only distinct RTP source identifiers from the current authenticated video
context, expected payload type and exact video socket. Do not store a
picture, forward a payload to the decoder, feed the reorder queue, infer
band placement or grant input from this observation. Audio, an altered
tag, the wrong socket and repeated identifiers cannot complete the set.

For the initial single-stream negotiation, allow one or four expected
sources according to the negotiated media profile. Recheck the same
protected configuration, pending target, source count, attempt and
connection before sending the single staged request. Cancel and join
pending work on retirement. Initial traffic ends the silence test and
starts a bounded wait for the requested layout. It does not satisfy the
presentation requirement. No receiver can subsequently bind to that
initial capture. Require separate evidence of the requested host layout,
source mapping and current media generation before decoding it.

### Initial native layout for both display modes

The initial desktop can also be the Mac's headless backing display. macOS
can mark that desktop virtual even when no viewer has requested a display.
Accept it as a native baseline only in generation one before any display
request, with flags exactly 1 or 5, one complete v5 record, full zero-origin
point and pixel rectangles, equal point and pixel extents (1×), and an
exact ServerInit match within the native Mirror size limits. Require the
usual protected control and media checks. The additional flag 4 can be set
when macOS combines displays even on a single headless desktop. Flags 3
and 7 remain ineligible. A repeat cannot change between
physical and headless. Do not infer hardware presence or display ownership
from an ID, persist this classification, or treat a 2× virtual layout as
a native baseline.

Mirror can bind this native 1× source without creating or releasing a
display. Virtual Display keeps it covered until the normal requested 2×
replacement, fresh media exchange and source are verified. The baseline
cannot acknowledge a request or resize, even at matching pixel dimensions.
The initial physical layout requirements below include this narrowly
defined headless case wherever the original capture is required.

Before any virtual request, a protected v5 physical layout matching
ServerInit can describe 1–16 monitors. A two-monitor physical body may
contain 32 opaque bytes after the 20-byte header and both complete 56-byte
monitor records, as permitted by the Standard layout format. Multi-monitor
point rectangles use signed 16-bit coordinates relative to the main display.
Check positive dimensions in widened arithmetic. For negative origins,
require a monitor at (0, 0) and a bounding box matching the declared logical
width and height. Pixel rectangles remain unsigned and framebuffer-relative.
Keep the exact outer length, both bounded point and pixel rectangles per monitor,
physical session flags, ServerInit match and completed protected answer
mandatory. Never use the extension for rendering, input or display selection.
For Virtual Display this is the covered starting geometry only. The
monitor count cannot change the number of requested displays, negotiated
sources or media streams. A virtual reply always requires one monitor.
Reject other lengths, an extension on a single display or a partial record.

### Mirroring the physical desktop in development

Only an explicit fresh Mirror request on an eligible route can use the
first capture. A missing size alone conveys no intent. Apply the same
SSH peer, key comparison, encrypted control and authenticated media
requirements as Virtual Display. Never request a new layout, resize,
wake or persist a virtual size for Mirror. Rotate the local viewport only.

Require a complete protected v5 physical layout matching ServerInit. Request
one video tile for Mirror irrespective of the aggregate framebuffer size.
Admit one native monitor at integral scale 1 or 2 with positive even pixel
dimensions up to 5120 per side and at most 5120 × 2880 pixels. The Virtual
Display and multi-tile budgets remain unchanged. Require the completed
first offer and answer and one authenticated nonzero source.
Bind the renderer and input to these exact native pixels and this generation.
The first complete presentation and normal foreground checks gate input.
Identical port announcements for the live generation are idempotent.

For a physical catalogue, use the unique monitor at point origin (0, 0).
Coordinates are signed in points. Neither array order nor the leftmost
pixel identifies the primary. Only use a unique, nonzero, non-global
selector from this exchange. Never cache it. Permit one encrypted
non-global SetDisplay for that monitor, with no resize or virtual request.
Keep the aggregate geometry for catalogue validation. Discard media until
a protected reply confirms the same catalogue, primary and native extent.
Only the selected extent supplies the receiver, renderer and input bounds.
A High Performance stream cannot select a secondary monitor or switch
displays live. Only after confirmation may the viewer expose the physical
catalogue's geometry (without selectors) in the Mirror monitor menu. The
active image and pointer space remain the single native primary. Selecting
another screen or All Displays requires confirmation, clean retirement and
a fresh Standard Mirror connection. After local retirement allow the same
one-second viewer release window as Mirror geometry fallback. Switch only
the local crop between secondary screens and the whole Standard desktop.
Resolve the choice against that
connection's physical layout by point origin and dimensions. Never replay
a selector across connections. If no unique secondary matches, show the
whole desktop and tell the user. Returning to the main display may offer
a confirmed fresh High Performance attempt with normal startup fallback.
Monitor choices are scoped to this viewer and are not route preferences.
The initial global selector is 0xffffffff with physical catalogue flags 4.
After the first answer at a clean control boundary send 0d 00 00 00 and
the current selector in big endian order. Allow 500 ms after writing it.
The reply retains the aggregate point size, flags and all monitor selectors
and rectangles, but replaces the pixel size and active selector in the
header. Check pixel rectangles against the original aggregate even when
the stream is smaller. Repeated global announcements do not renew the
deadline. Changed or contradictory acknowledgements stop the exchange.

A well-formed unsupported initial physical geometry or unanswered selection
can use the existing Standard startup handoff after clean retirement, before
presentation. For this Mirror handoff only, allow one second after local
retirement for the Mac to release its viewer. Recheck ownership, route,
foreground and target before opening the first Standard channel. Time
alone never proves cleanup or authorizes another login.

Only for this Mirror geometry handoff, a clean peer close before any
RFB bytes or immediately after exchanging the exact Apple greeting and
viewer version may restart the greeting on the same verified SSH parent.
Join each child first. Wait one additional second before the second
channel and two more before the third and final channel. Recheck the
original permission, route, owner, pending viewer and target after each
wait and after opening. Keep one startup sample and count every child.
Reject partial or unrecognized greetings, any security bytes, credential
requests, login failures, forwarding errors, timeouts and uncertain
retirement. Never repeat authentication, change addresses or restart
High Performance as part of these retries.
Never reinterpret a virtual reply, broken authentication,
changed layout, source or incomplete control record as a compatibility issue.
Keep the existing fallback limits and address ordering. Never change
engines on a presented desktop. A confirmed mode change retires the desktop
and evaluates the new request afresh. Physical retirement needs no virtual
wake and still requires a clean control boundary and media shutdown.

### Confirming a replacement display in transport QA

For the first virtual display only, permit a transition on the original
protected control stream. Require the first media exchange to finish, a
valid initial native layout in protected version 5 DisplayInfo2, and one
staged display request. An outbound size or a local resize event cannot
confirm the host. Require the virtual flag in a subsequent protected
DisplayInfo2. The single-display High Performance path ignores both
macOS display ID fields throughout startup, video, input and retirement.
They may be unset, disagree, change or be reused. Never use them to
distinguish a new layout or to establish continuity. A change to IDs
alone cannot advance or invalidate the local layout generation.
Require exactly one complete record, zero origin, matching point dimensions,
matching 2× pixel dimensions and both full rectangles. Reject a lock or
login screen, a partial record, ambiguity or a later change. A repeated
identical report does not create an additional display or restart a timer.

While awaiting the first requested virtual layout, an identical repeat
of the validated single native display is an observation only. Require
the original flags, point and pixel extents, both complete rectangles,
the original media generation and its accepted answer. Ignore display IDs
as above. This repeat cannot acknowledge a request, restart a deadline,
release video, or change the target. Reject a changed original, a repeat
after the replacement layout, or a report from a different generation.

The restricted profile accepts one pending media negotiation at a time
on the same verified control key and connected UDP port pair. Require
one complete control rectangle for each negotiation message, a fresh
second media configuration, and an answer with the audio and single
video slots present before accepting the replacement source. Preserve
the original presentation deadline. Reset the previous receiver,
reorder state and receive contexts. Never transfer buffered initial
capture content to the replacement decoder.

In the gated iOS transport, dispatch a complete authenticated encoding
1010 rectangle by its 16-bit message kind at body offset 2. Only a kind 1
offer has the fixed 36-byte port layout with the initial word 1. Keep its
version and port checks. For a kind 2 answer, require the outstanding configuration
on this control epoch, both connected media sockets, the expected
generation, and at least 18 bytes of answer header followed by two binary
plist envelopes. Use the reference engine's answer recognition on this
same authenticated rectangle. The first binary plist marker must have a
kind-2 tag 18 bytes before it, in addition to the kind at body offset 2.
The tag must lie inside the body. With an 18-byte header this requires
the first word to be 2. With a 20-byte header the kind itself serves as
the tag. Longer headers require a tag at the corresponding position.
Reject a missing or misplaced marker. Never skip a failed first marker
to search for an acceptable one. The offer counters at offsets 8, 10 and 12 must
indicate audio, one video and no second video. They do not establish
byte offsets into the reply. Check each envelope's signature and use
its bounded offset table and trailer to find its end, without decoding
the objects. The outer rectangle length must match the entire record
exactly. Discard remaining bytes inside the answer as opaque metadata.
Never interpret them as another command or use them for keys, destinations
or input. Reject every
other kind and malformed, premature or repeated answers. A rejection stops
the attempt without an automatic switch to Standard.

After the second answer and receiver registration, the Mac may announce
the same fixed ports again. Consume a fresh, authenticated, complete
1010 record as a duplicate only when its entire 36-byte body equals the
last validated replacement offer. Require the same live control epoch,
verified virtual layout, connected UDP pair, bound video source and
receiver, with no answer outstanding. Do not start another negotiation,
send a new configuration, replace a socket, reset the decoder or extend
a deadline. Reject changed bytes even if the ports are unchanged. Keep
the separate release-time rules below. Never treat replayed ciphertext
as a new authenticated announcement.

Only when one display, one video route and one full-frame picture per
update are negotiated does the protected route have a unique region.
The new context must authenticate an RTP source on that route. Bind
its ID once to the whole verified backing rectangle. The identifying
packet may itself carry the only HEVC parameter sets. After the verified
second answer and this source binding, pass the start of the replacement
stream through the existing authentication, replay and ordering checks.
While the decoder attaches, allow a parameter set, random access picture,
aggregation or fragmentation packet to begin a short in-memory queue.
Ignore leading predictive pictures until the decoder attaches or the
queue starts. Never enqueue covered video, audio, an alternate size or
packets preceding the replacement answer. Limit the queue to 2,048
packets and 2 MiB per attempt. Overflow invalidates the attempt. Clear
on source conflict, capture retirement or shutdown. Only the decoder for
this exact approved source and current generation may consume the queue
once, in order, before live delivery. Holding a packet grants no readiness,
input access, fallback or additional time.

No source order or position can be inferred for
a multi-band layout. A conflicting source invalidates this single-source
profile. Require fresh layout identity and exact dimensions of every
decoded frame. Recheck the active attempt, protection and owner before
installing the receiver and before delivering output. The initial capture
cannot authorize the new layout. A missing confirmation expires covered.
No transport event grants visibility, input or a credential save.

### Confirmed alternative virtual size in transport QA

A different size can never become the user's target or a decoder
binding. Distinguish a valid alternative from inconsistent geometry.
After the covered initial capture and the single display request, the
host may report one new virtual display with two complete zero-origin
rectangles at precisely 2×, but a different point size. Require the
same orientation and an independently representable size under the
fixed profile. Require only the virtual flag and the supported single
display record shape. Reject reserved or ambiguous fields, conflicting
reports, invalid dimensions and inconsistent scaling. Repeating an
identical record cannot restart a timer or create another request.

Keep that display covered. Require a second complete protected exchange
on the original key and sockets before treating the alternate size as
confirmed. Neither the layout alone nor a missing answer authorizes
fallback. Discard the alternate capture before mapping any source,
creating a receiver, or delivering any picture. Retain the original
target, including its identity, scale and orientation. Confirm no prior
receiver or presentation, the original deadline, viewer and authority.
Recheck the control boundary and protection through the display wake.
Join local retirement and apply the owner cleanup rules below before
one fresh Standard child. Do not send another High Performance
resize, expose the alternate dimensions, save or admit input.

### Silent media handoff in transport QA

Arm the first video deadline during the initial authenticated media
configuration, once both sockets are ready. The initial capture is
covered. It has no source map or decoder. The first authenticated video
observation cancels this deadline and starts the bounded presentation
wait. A later display transition never restarts the first deadline.

Permit a silent handoff only for a complete protected first exchange
with the current physical display confirmed, the answer accepted and
no outstanding partial record or display change. Require the original
viewer and running session through delivery. No display request, video
binding or presentation may have started. Any datagram on either socket,
including a malformed or unverified one, prevents the inference of total
silence. A missing answer, decoder timeout or renderer failure cannot
establish network unavailability. Stop on ambiguous evidence.

Treat verified audio without video separately from total silence. Use
the bounded initial wait defined above, keeping the original owner and
completed first exchange. Every
observed datagram must be fresh authenticated RTP for one nonzero audio
source on the negotiated audio socket and context, with payload type
101. Count qualifying packets and wire bytes only after the first answer
and physical layout, before any video or display request. Never play or
store the audio. Require the processed count to match this audio count
at the deadline and through retirement. After joining both readers,
require the audio socket to have read exactly that count and the video
socket zero. Require empty final receive queues and successful closure.
Any uncounted, damaged, replayed, zero-length or wrongly routed packet,
source change, ambiguous read, counter overflow or late traffic vetoes
the handoff. A bind conflict still requires complete silence.

Reserve retirement once. Fence callbacks and revoke input before yielding.
Keep the current protected control stream open through the engine's
bounded display release. A failed send, interrupted release, unexpected
disconnect or late media invalidates the handoff. Join the stream, UDP
channels, decoder and renderer before asking the owner to confirm display,
input and timer cleanup. A completed wake write does not establish that
the physical display recovered. Require positive cleanup confirmation and
recheck the current authorization, parent, attempt and cancellation before
opening and delivering each allowed Standard child. Never pass the initial
key query or direct connection to Standard. Files retains the same parent.

On local cancellation after authenticated initial capture, including
while waiting for the virtual replacement source or resizing, allow only
the original session's bounded protected disconnect on its live verified
parent. This includes both interruption and deliberate foreground exit
during the input drain before the resize request, when the old virtual
display is still active. A cancelled resize task must yield cleanup to
the disconnect owner.
The engine must still check the sent virtual request and encrypted
control epoch before waking the display. This cleanup conveys no authority
to send input, retry login, switch engines or claim a successful handoff.
For Standard, record an outgoing verified child's observed virtual layout
even if cancellation precedes the first complete framebuffer. Apply the
same remaining physical-layout release interval to matching saved aliases.

### Unavailable local decoder after display confirmation

In the restricted transport, accept only an explicit unavailable or
missing decoder status from the first VideoToolbox decompression session
creation for a freshly parsed HEVC format. Require the complete parameter
sets and the exact dimensions of the protected, single-source replacement
display. A format error, partial picture, property failure, later decoder
failure, asynchronous frame error or slow presentation cannot grant this
permission. Never attempt a different decoder or retry the login.

A terminal failure latched by the current decoder blocks further
presentations and ordinary input, including queued events, immediately.
Check the latch even before the failure callback reaches the viewer.
Discard output from the failed binding. Retire its own protected display
and join the transport before notifying the existing recovery UI. A
terminal failure during covered startup must not commit, save or fall
back. After commitment it must not switch engines or start another login.
Duplicate and retired callbacks cannot close another session. Continue
the same stream for a damaged frame or a missing reference that the
decoder classifies as recoverable. An idle picture alone is no evidence
of a decoder failure.

Require a current authenticated receiver, attached viewer, live protected
control, complete replacement answer, unexpired presentation deadline and
no committed frame. Seal the old generation before shutdown. Recheck
control integrity, record boundaries, media ownership and successful
protected display release during retirement. Join the receiver, decoder,
surface and both sockets. Require the owner's separate confirmation that
the display, input and timers are retired before opening Standard once
on the same SSH parent. The wake write alone is insufficient. A failed
cleanup, late integrity error or viewer replacement cancels the handoff.

### Protected viewer cursor

For the protected iOS video profile, request that the Mac draw the
pointer into both streams, preserving the Mac's chosen cursor size.
Keep the single-display 60 fps flag and clear the viewer-composites-cursor
bit. Omit cursor shape and position encodings from initial and later
encoding lists. Do not draw a local arrow, fallback or click pulse above
these frames. Preserve pointer targeting, trackpad scrolling, viewport
following and input release independently of the arrow. Standard keeps
its existing cursor presentation.

Apply the direct desktop cursor rules to verified control data only. A
cursor update carries no desktop coverage, media progress, proof of input
delivery, request credit or permission to switch engines. A cursor must
never open the viewer, extend a startup deadline or trigger reconfiguration.
Associate updates with one connection and confirmed virtual display. Drop
initial-capture observations. Hold at most the latest shape and one fresh
position under cover and publish only to the attached, presented owner.
Retire cached images and pending positions with that owner.

Accept cursor-only framebuffer updates at a record boundary, before
looking for embedded media or file markers. Require a complete first
rectangle header in the first record. Subsequent verified records can
continue the body or remaining rectangles. Limit an update to 64
rectangles, 1 MiB of wire data and 4 MiB of expanded RGBA. Require an
exact end at a record boundary. A partial update prohibits clean fallback.
Reject mixed, malformed, oversized or trailing data without downgrade.
Do not add a classic update request or store cursor data in diagnostics.

Use Apple position 1100 or PointerPos -232 with zero size in backing
pixels. For Apple 1104, use the shared alpha decoder and a per-owner
least recently used cache limited to 64 images and 4 MiB. A zero length
selects an existing identifier or clears the shape on a miss. Accept
RichCursor -239 and XCursor -240 with row-padded MSB-first masks.
Bound images to 256 by 256 with an interior hotspot. A zero-size classic
shape clears the image. An out-of-bounds position is unknown.

Sample the local pointer revision when receiving the first bytes of an
update. Reject stale positions after local motion, contact, suspension,
review or replacement, even when an image finished decoding later.
Never replay a delivered position with a shape change. Leave viewport,
settling time and local aim decisions with the common viewer. Unsolicited
cursor records still require validation and cannot enable an overlay.

### Evidence for a replacement in the device trial

The owner distinguishes an unchanged desktop, a continuing virtual
desktop and a request for a physical desktop. Do not set a general
restoration flag. A release is scoped to one action and one owner.
A timer, a closed socket, an image or a successful wake write alone cannot
authorize any replacement. The transport must accept the exact cause,
finish authenticated retirement, and join all resources. Reject uncertain
shutdown, late corruption, cancellation, supersession and lost authority.

* For a verified bind conflict or silent initial media, require the
  transport's before-initial-capture checks including no virtual display
  command, pending request, source or receiver. There is no virtual
  display to restore. Only that still-pending request may continue.
* For alternate geometry or an unavailable decoder after virtual setup,
  require retirement of the exact authenticated replacement, including
  its protected wake, intact control boundary and zero rejected media.
  Only the same foreground virtual request on the same SSH parent may
  continue once to Standard. Recheck the original preset and pixel size
  before opening and delivering the child. Hold input and saving for
  a fresh matching virtual layout and full picture. Do not treat a legacy
  physical framebuffer as a completed handoff.
* A return to the same virtual desktop may continue after successful
  retirement of the presented stream. Require a new authenticated physical
  layout in the protected exchange before requesting a virtual display,
  and a fresh matching presentation. A live-parent return cannot use Standard.
* A confirmed switch to Mirror uses the existing cleanup interval and
  requires new nonvirtual layout metadata matching a complete
  framebuffer before input. Trackpad has no picture or layout request.
  Require explicit confirmation that the physical screen returned after
  release before starting its geometry-only connection. Cancel a pending
  confirmation on interruption or ownership change.

None of these decisions attests to the physical display or speaker state.
Keep external confirmation mandatory for policies that require it.

### Background return on the protected path

Stop user input on inactivity. A foreground-only interruption must not
lose a desktop update and then permit input against stale pixels.
After skipping a picture or returning from Picture in Picture, snapshot
the binding's decoder completion count at activation. Require an inline
receipt for a later update before accepting any input, including keyboard
events. Allow one request for a fresh picture after 900 ms without a
receipt. After another three seconds use normal pause and replacement.
Report interrupted text delivery once. Never replay input.

Only when the user opts in and the desktop is eligible for Picture in
Picture may the app activate a mixed playback audio session to prepare
AVKit inline and support silent floating video. Release that session when
the player retires. This does not enable Mac audio or grant permission
to continue a remote session in the background.

Only an explicitly enabled, active and unsuspended Picture in Picture
window may keep an established single-buffer desktop running read-only
in background. Keep the opt-in device local and off by default. Display in a
High Performance session and Settings edit the same preference for all Macs
on this device. Changing it never starts a second desktop connection.
Require protected data and disable this path with Require Unlock.
Use normal pause if held input still needs cleanup. Also pause on
playback loss, suspension, stop, revoked permission or loss of access.
Do not present Metal in the background.

On normal pause, capture cleanup authority only from the attached,
presented owner before detaching the surface. Invalidate queued work and
release only already-written controls on that exact stream. Retire the
picture, cursor, decoder and media readers. Signal the background input
completion independently of display cleanup. Never retain decoded frames
to show on return. Entry before presentation cancels startup.

For a brief automatic return, the viewer may keep one blurred, dimmed
backdrop in memory for up to 60 seconds. Derive it once from the visible
part of the last presented desktop before backgrounding. Suspend input
and request release of held keys and buttons before creating the backdrop.
Skip capture for held input, pending input writes or in-flight rendering. Bound the longer
edge to 64 pixels and render an independent image without retaining a video
buffer. Never use the backdrop as a framebuffer, readiness receipt, PiP
source, Copy Text input, diagnostic or persistent image. Attach it only
after activation, in the same viewer, during automatic recovery. Retire it
on fresh readiness, failure, exit, memory pressure or lost access. Skip it
for active PiP, Require Unlock or unavailable protected data. A missing
backdrop never delays recovery or changes the input rules.

At that boundary, stop submitting video and accepting decoder callbacks
before detaching the surface or waiting for input release. A failure already
latched by the live decoder still stops recovery. A later callback from an
in-flight decode cannot start a second teardown. Keep the original receiver
bound only for held input release and verified display cleanup. Revocation
of that receiver still prevents a clean handoff.

The protected profile uses the viewer's single replacement allowance
on return. There is no retained media stream to probe. The nine-second
deadline includes waiting for the old owner to finish. Require clean
protected display release, drained operations, closed media sockets,
confirmation of cleanup by the connection owner, current app
access, fresh eligibility and the same Mac and account.
Reject a stale viewer, missing confirmation or unsuccessful shutdown.

Only when SSH is definitively closed before reserving the new forwarded
channel may the staged viewer use its single replacement for a fresh
verified connection. A path change before this handoff, including during
cleanup, is permitted. Require the original trusted host key. Hand off
within the nine-second budget and apply normal startup limits. Keep the
confirmed display intent while SSH connects. Network observations during
the dial do not cancel it. Select the engine using the authenticated socket,
current Wi-Fi observation and local subnet when ready to start the desktop.
Use High Performance only with a confirmed eligible route. Otherwise use
the untouched Standard channel over that same verified SSH parent. Standard
does not require Wi-Fi continuity. Do not change routes or repeat login once
the protected key query begins. Keep the existing startup checks from then on.

A foreground-initiated automatic SSH return may finish authentication
through brief inactivity, such as Control Center, while access, protected
data and the original pin remain valid. Wait for activation before opening
the desktop forward and again before starting Screen Sharing if interrupted
during forwarding. Bound each wait by the startup budget. Recheck ownership,
access, the trusted key and the same live parent on return. Do not accept
input while inactive. Cancel on background entry during this attempt, End,
loss of access or timeout. Never make a second SSH attempt automatically.
Never redial on ambiguous open or close,
after reservation, or on a login or trust failure. Preserve Main for
Mirror and the confirmed viewport for device sizing. A second background
entry during any replacement, including the initial dial, requires
explicit retry. Do not repeat saving or transfer a pending file read.

With a live SSH parent use a new attempt, forwarded key query, direct comparison and protected
login. Require a fresh matching virtual display and a complete presented
picture before restoring input. Preserve the viewport and existing Files
owner. Do not replay input, request a second save, start another activity,
retry on failure or enter Standard. A new background entry during recovery
invalidates that attempt. A future explicit connection makes a new choice.

### Deliberate changes from a protected virtual display

Expose the confirmed virtual display in the shared viewer only after a
complete current presentation. Use its backing pixels, scale and normalized
full-display bounds. Keep the existing size choices, including Device
Portrait on iPhone. A matching choice needs no transport change. Require
confirmation for another size and recheck its advertised pixels. A turn
or fold alone, automatic restore and stale prompts never send a request.

For an eligible, presented virtual desktop prefer one live size request on
the same verified SSH parent, direct protected control and connected media
sockets. Keep the previous image covered from input. Revoke queued input,
finish held releases on the previous binding and drain the old decoder
and renderer. Do not use the preview as presentation evidence. Allow one
outstanding change. Freeze the accepted viewport and block duplicate
requests, unverified input and preference changes while switching.

The first virtual media generation is 2. A live request names the exact
current stream, source and generation. Require the last authenticated
source, encrypted control, a clean virtual release check as defined below
and no pending offer.
Use the existing 2× virtual display command. Accept only the next
generation after a matching single virtual layout and protected media
offer and answer. Keep the original control epoch. Retire the old source
map and install a fresh decoder and surface. Never authorize the new
layout from a local frame size, a previous receipt or an old cursor.
Require a complete visible presentation on the original eligible viewer
before saving or resuming input. Never repeat login, initial connection
callbacks or the first save on live success.

Allow at most nine seconds for a live replacement. If a renderer cannot
be reserved before sending, or a replacement times out or reports a
verified unsupported layout or decoder, allow at most one verified
reconnect for the confirmed target, subject to the release checks below.
A timed-out request awaiting a layout or its first packet must still
have intact protected control, no partial offer or rejected media since
its verified baseline, a completed protected wake and joined retirement.
Never infer permission from the timeout. Stop on an identity or integrity
failure, ambiguous write, cancellation, changed ownership, interruption or
uncertain cleanup. Do not switch an active stream directly to Standard.

Switching to Mirror, Trackpad & Keyboard or another virtual size requires
explicit confirmation. Warn about a transfer that will stop. Reject
confirmation after owner replacement, inactivity, access loss, a change
in the target geometry or a newly active transfer without a warning.
For a device-size change, validate the current workspace and advertised
pixels at confirmation. Keep that viewport for this replacement, including
Standard fallback. Once release begins, a local fold or turn may refit the
viewer. It cannot cancel or retarget the accepted size. Revalidate the
target against the confirmed viewport and verify the new Mac layout and
picture before saving anything. Discard the viewport on a new user attempt.
Before releasing the SSH parent, fence input, retire the picture, finish
protected display release and join the old stream. Require separate host
cleanup confirmation or the scoped device evidence described above.
Never authorize a replacement merely because a timer elapsed.
Recheck intent, identity, geometry, foreground and access
after waiting. On uncertainty terminate the change without automatic
retry or a preference write.

When a reconnect is necessary, a confirmed switch between virtual sizes continues
the user's request for a virtual desktop. It does not require the physical
display to be visible between sizes. Require the active, verified owner,
successful protected release of its presented display, drained video and
input, closed media sockets, and an unchanged eligible path. Only the
confirmed size menu or rotation shortcut may make this request. A release
is not proof of host restoration. Never reuse a resize result to authorize
any other operation. No approval or connection result carries over
to a subsequent action.

For a confirmed High Performance virtual-to-virtual reconnect, allow the
Mac one second after local retirement before opening the replacement.
An explicit Reconnect for this pending size uses the same rule. This
interval grants no authority. Recheck foreground, access, target and
ownership before proceeding. A refusal to open an SSH channel is terminal.

Only during this replacement's forwarded *reference* check, a clean
remote close with zero bytes exchanged or just the exact Apple RFB
greeting in both directions can restart that greeting. Allow at most
two new channels after waits of one and two seconds, respectively,
within the original setup deadline. Join each retired child and check
the same authenticated SSH parent, account, route generation, pending
viewer and access before and after each wait and open. Keep a single
launch measurement and count every forwarded channel. A partial greeting,
any security negotiation or key bytes, a timeout, an uncertain close or a
failed verification ends the attempt. Never retry an SSH login, direct
connection, key request or Screen Sharing login. Keep ordinary launches,
background recovery and Standard fallback unchanged.

For a presented virtual desktop continuing in virtual mode or explicitly
switching to Mirror under the staged replacement policy, distinguish dropped packets
before the first authenticated replacement video source from drops on
the displayed stream. Snapshot the cumulative reject count once at that
source binding. A discarded packet under cover cannot authorize anything
and need not veto a later change after verified presentation. Before
retirement, separately count only authenticated video packets for that
bound source, negotiated socket and current key rejected as at least
64 extended indices behind the newest authenticated packet. The receiver
cannot distinguish a late arrival from an old replay. Discard both without
changing replay state, forwarding pixels, or granting any progress.
Require every rejection since binding to be accounted for by that count.
An in-window duplicate, failed authentication, wrong route or other source
cannot qualify. Freeze the total at retirement. Any further rejection
through protected wake stops the change. Do not reset counters, ignore
partial control records or continue after an integrity failure.
For Virtual to Mirror this comparison only
authorizes retirement of the exact presented virtual source. Require
the usual protected wake, clean retirement, fresh verification and physical
picture before input. Keep the zero-reject rule for other retirements,
including Trackpad and any outgoing Mirror stream. Both the caller and
the retiring transport must enforce this distinction.

After leaving a Standard virtual desktop, a viewer that requires an
initial physical layout must honor the remainder of the existing
16-second no-viewer interval for the same saved Mac even after a clean
app restart. Also record the same expiration under a domain-separated
digest of the outgoing verified SSH key identity and Screen Sharing port.
A different entry with its own matching pin and port observes the later
of the live deadlines, without extending either. Keep record-only
deadlines readable. Cache only timing identifiers and expirations, never
a route, host key, credential or trust decision. Ignore expired or
implausible deadlines. A match can only delay connection. Independently
verify trust, login, Screen Sharing identity and initial layout as usual.

During verified release of an authenticated replacement display,
including a decoder or geometry failure and an explicit mode switch,
keep authenticating complete control records through the bounded wake.
Require the previously verified single virtual geometry, including
the same alternate size for an unsupported geometry. Never infer a
layout, register a new source or relax rejected media checks from a repeat.
The Mac can repeat the current single virtual layout or the current fixed
media port announcement in response to SetEncodings. Validate the layout
with the same geometry and flag rules as a live repeat, ignoring display
IDs. Accept only an exact repeat of the last verified 36-byte media offer
on the same control epoch and port pair. Consume either repeat without
publishing a display, changing generation, issuing another request,
opening a socket or extending the deadline. Neither proves host recovery.
Reject a changed layout or offer, unexpected answer, invalid record or
incomplete boundary. Keep all other disconnect checks.

An approved change starts a new Screen Sharing session, distinct from
background return. For a clean staged High Performance switch between
Virtual and Mirror in either direction, join the previous stream and input
drains, then proceed immediately. Do not add the Standard quiet interval.
Only this synchronous confirmed handoff may transfer the authenticated
SSH connection. Require the same viewer, selected Mac, account, endpoint,
ports, trusted host key, access, foreground and uninterrupted eligible
path. Reevaluate eligibility for the requested mode. Invalidate old
borrowers and callbacks. Close unclaimed parents. Never pool connections.

Use a new forwarded child and obtain a new Screen Sharing key proof before
direct login. Only a definitively inactive transport observed before reserving
the child, after clean child retirement, permits one ordinary fresh verified
SSH open. Join its close and recheck the authorization and pin first. Require
the original pin on recovery. Never redial after reserving the child, after
a forwarding refusal, on key or login errors, on cancellation or with uncertain
retirement. Preserve the existing verified Standard fallback rules and exact
target presentation checks. Standard, independent restoration, monitor
selection, explicit retry and Trackpad keep their existing restart rules.
Input-only stays on Standard.
Reevaluate a virtual target against its exact pixels and the
current route. A new selection persists only after matching presentation.

### Development coordinator

The development transport build may supply an attempt policy to the
existing connection coordinator. No shipping build, saved Mac or UI action
supplies a policy. Missing policy and ineligible requests keep the original
Standard child. Only fresh foreground Mirror or virtual requests can participate.
Freeze the viewer's chosen preset and viewport before the SSH open. A
working-size retry, same-parent resume or Trackpad must never start
a fresh engine selection. Replacing a provisional owner must preserve the
frozen dimensions and must not count as another user connection.

Use the current SSH parent and the existing query, direct transport and
startup retirement rules. A valid capability refusal or direct connection
refusal can retire the unused attempt before media. For later permitted
failures, require affirmative, time-limited evidence of cleanup under
the applicable replacement policy above.
Recheck the exact viewer, generation, access and staged request after each
wait. Fail closed on an expired, replaced or interrupted attempt, changed
key or ambiguous failure. An engine choice cannot survive a disconnect.
Only the first presentation of the confirmed target can complete a pending
display change and publish readiness. A later failure uses recovery.
Release pending login material on success, failure, cancellation or handoff.

### iPhone and iPad development trial

Use either the signed Debug transport QA target or an explicitly authorized
TestFlight Internal Only development archive. The latter must use its own
device-only flag, the same pinned transport and the same per-attempt rules.
Exclude Debug, console tracing, simulator hooks and the probe application.
Require Internal Only export with no external beta or production promotion.
The cloud archive uses the separate App Store configuration above.
Never include a test address, hostname or address digest in its configuration.
Every attempt belongs to the Mac the user selected. Require the app's
normal SSH host validation for that Mac UUID, including first-use approval.
A rejection, changed key or unavailable trust store ends the connection.
Never import the probe's login or approval. Require a live authenticated
SSH parent for that same Mac before examining the route.

Limit the trial to fresh Mirror or Virtual Display with hardware HEVC, normal
ports and the current local Wi-Fi subnet. Allow only iPhone and iPad.
Offer the existing preset list for that device. Both support Larger Text,
Balanced, More Space and Device Landscape. Device Portrait remains iPhone-only.
On iPad rotation refits the viewport without changing the remote display.
Use the same verification, release and replacement rules for both devices. Require the resolved virtual geometry to fit the
protected profile before consuming the SSH child. Keep unknown presets,
missing required viewport geometry and unrepresentable sizes on Standard.
Apply the same rule to saved addresses, local hostnames, aliases and
numeric literals. The address actually reached by SSH is authoritative
for this attempt, including after DHCP changes or selection of a later
address in the saved list. Use its private IPv4, scoped link-local IPv6
or unique-local IPv6 peer on that Wi-Fi link. Never look up the name
again or force an address family. Require the local SSH socket address on the Wi-Fi
interface, the on-link prefix and a matching zone for link-local IPv6.
Carry the original socket address including scope through control and
media. Keep unsupported routes and ineligible requests on
Standard. Recheck path continuity before consuming the forwarded child.
Treat repeated equal path observations as a single observation. A fresh
automatic return uses the latest observation at selection. A subsequent
change before the key query leaves the original verified Standard channel
available. Revoke a selected startup when its path changes. Once presented,
a route observation alone cannot close a healthy authenticated session or
move it to another path. Require unchanged eligibility for a new size change
through release. An access revocation still stops the session. The comparison of the
live Screen Sharing key with a fresh SSH reference remains mandatory.
Never infer display restoration from socket closure. Decline handoff or
recovery that needs affirmative remote restoration until it can be
confirmed. Report failed Screen Sharing key setup separately from SSH
login failure. A rejected direct key comparison uses the same pre-login
failure as a failed reference check. Keep direct transport and Screen
Sharing setup errors distinct from failures opening SSH. These labels
never authorize a retry, a trust change or a fallback.
Use only fixed eligibility reasons, aggregate stages and timings in a local
development console. The trial may show a fixed failure reason for the
current attempt on the existing recovery screen. For stage 149, distinguish
unsupported flags, display sequencing, the original desktop and a rejected
replacement. For an unexpected initial virtual desktop, distinguish the
known extra flag combinations at 1×, an unrequested 2× layout and other
scaling. A 2× virtual report before a virtual request was sent is still
unrequested after a native layout, including in Mirror. Keep the 1× flags
and scale diagnostics for later unsolicited reports too. Only a sent
request can make a report a rejected replacement.
For these failure labels only, compare the exact point and pixel
ratios independently of the native size limit. An oversized layout remains
ineligible. Use only fixed local labels on the failure card and in its summary.
These observations do not change layout acceptance, fallback or cleanup.
Do not store diagnostics
on the device or display remote error text. Brightness has no role in admission or teardown.
No production admission, release flag or persistent choice follows.
