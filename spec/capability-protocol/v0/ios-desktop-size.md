# Direct iOS desktop size

The direct iOS client may request a landscape virtual desktop from the built-in
Mac Screen Sharing service. Standard retains SSH forwarding, host-key verification,
ARD authentication, foreground ownership and the existing input/frame epochs.
No authentication, pairing, cryptographic record layer or host helper is added.

The gated [High Performance route](ios-high-performance.md) must satisfy the
same five virtual size choices, density, orientation, foreground ownership,
viewport and input epochs. Select Standard before a key query when the
exact target cannot be represented. Never clip, round, swap orientation or
persist a substitution. A staged size can arrive after initial video. Keep
that video covered until a fresh complete presentation matches the intended
layout. A deliberate switch to Mirror reevaluates the route after normal retirement.
An unsupported in-session resize preserves the last verified size and uses
the existing recovery UI. The Standard-specific wire messages below remain
confined to Standard.

The independent bounded message-29 builder and message-13 selection vectors in
`ios-dynamic-resolution-prototype-v1.json`, indexed by the sole fixture manifest,
remain authoritative wire facts. The tested resize handoff is promoted from the
isolated experiment; no `Experiments/` source is linked into the application.

## Product behavior

Edit Mac → Screen Sharing Display remembers a device-local choice for each Mac:
Virtual Display (recommended, Balanced by default) or Mirror Mac Screen (value 0).
The Mac’s physical screen may go dark in Virtual Display.
Mirror Mac Screen preserves its physical resolution and layout. Existing stored
presets 1–3 retain their meaning. A missing or invalid setting defaults to Balanced;
an explicit zero means mirror. Cancel in Edit Mac must not save a draft choice.

Display directly offers the same two choices on supported Apple hosts.
Desktop Size is shown directly in Display only for Virtual Display and offers Larger Text
(1024 × 640 points), Balanced (1280 × 800, recommended), and More Space
(1440 × 900), all landscape 16:10 at density 2. Device Landscape and, on iPhone,
Device Portrait size the virtual desktop for the scene’s usable viewing area in
the chosen orientation. Include safe areas and space reserved for the shortcut
rows. In a divided workspace, size the desktop from its own pane and exclude
the separate input pane. For the opposite orientation on a flat screen,
project the current safe area and reserve the
rows below the projected desktop. The docked software keyboard does not contribute
to the requested size. Measure at connection time or when explicitly choosing a
preset. Convert the viewing area to pixels using the scene’s screen, then use the
bounded message-29 builder to convert to density-2 points and round down to the
four-point alignment. The gated [High Performance path](ios-high-performance.md#virtual-desktop-sizing)
adapts device-dependent dimensions for the encoder while preserving the
original viewport for Standard. Preserve the aspect ratio within the supported range. For
an unusually wide or tall viewport use the closest supported aspect ratio. The requested
orientation must match the Mac’s layout for these choices. Older presets
continue to accept host-rotated layouts. A portable backup represents the
device-specific choices as Balanced. Same-device recovery and restore rollback
preserve the default size, remembered virtual size, pending choice, and last
verified size.

In Edit Mac, Quick Connect’s Screen Sharing options and the connected Display
menu, place the Desktop Size picker
immediately below the selected Virtual Display mode. Show each available
preset with the same name and symbol in each menu. During a session, open
the choices in place, mark the verified preset and include the target
dimensions in pixels. Confirm a reconnect with the preset name and pixel dimensions.
Keep the main Quick Connect sheet compact. Only an explicit choice in
Connection Options overrides the saved settings for a Screen Sharing launch.
With multiple monitors in Mirror mode, show the active monitor directly under
Mirror Mac Screen. Offer All Displays and individual monitors in place, using
only geometry for previews. A menu selection still requires a current layout.
Mirror Mac Screen hides the picker while retaining the chosen virtual size.
Edit Mac can stage a device-specific request for the next Virtual Display
connection. Edits to other Mac settings preserve the default size and the
shortcut's remembered virtual size. A verified layout and complete image
promote the request to the saved virtual size, including when a Virtual Display
shortcut starts the connection. An explicit Mirror Mac Screen default remains
Mirror. The editor shows the default or pending size while Virtual Display is
selected. A device size remembered by a shortcut still needs verification when
selected to replace a Virtual Display default. A rejected request leaves the
previous saved sizes in place.

Rotation, keyboard, composer, Fit and Zoom refit the local viewport and preserve
the session and host window positions. On iPhone, after rotating to a different
orientation while a verified device-size preset is active, briefly offer **Switch to
Landscape** or **Switch to Portrait** at the bottom of the viewport. The shortcut
disappears after three visible seconds, on explicit dismissal, on returning to desktop
input, or when rotating back. A native keyboard frame may settle after
the scene rotates. Allow up to three seconds for space above the keyboard
and toolbar to fit both 44-point targets. Recheck eligibility before showing
the suggestion. Start the display timer when both controls first fit.
Further layout changes must not extend it or revive a dismissed suggestion.
On iPhone, a change between flat, Book and Tabletop layouts or a substantial
change in the viewing area can offer **Resize Desktop** even without a turn.
Use the desktop pane's orientation in a divided workspace. Wait for 500 ms
of stable geometry. Ignore keyboard, toolbar, zoom and transient changes.
Require a verified device preset and a different target. Recheck the owner,
dimensions and workspace before acting. Keep the same dismissal behavior
and confirmation as a rotation. Never resize or reconnect just because the
user folds or unfolds the phone.
Dismissal never resizes or consumes the next
desktop gesture. A tap on the switch action opens a confirmation
sheet explaining that screen sharing may pause or reconnect and open windows may move. Cancel
keeps the current desktop. On Standard, switch orientations in place. Keep the
same SSH connection and any active transfers. The first virtual display
descriptor must accommodate both orientations even if the first mode is
short on one axis. Only the requested mode determines the active size.
Preserve the previous verified preference until matching fresh pixels arrive.
Revalidate the connection, target dimensions and orientation
before sending the resize. Evaluate the rotation shortcut after layout releases
any active pointer gesture. The Desktop Size checkmark follows the active
verified host geometry and identifies one active preset. If the locally
available space has changed, the selected row shows the dimensions a new
request would use. Refresh the menu before applying a selection whose shown
dimensions no longer match the viewport.
In Mirror Mac Screen and Virtual Display at any resolution, show a brief
visibility badge after the first usable frame and when the shared area or
available viewport dimensions change. In All Displays, a monitor rearrangement
counts as a change even at the same combined resolution. Use the selected
display or All Displays to calculate coverage. Show Full desktop visible when
the entire shared area is visible, including when it is letterboxed, or Cropped
view when an edge is clipped. Wait for a usable frame after a stream switch.
The upper-right badge shows a small schematic of the visible portion and can
appear alongside the rotation shortcut. It fades after two seconds and takes no
layout space. Only the **Fit** button in a cropped view receives touches.
It applies the existing local Fit to Window action without resizing the Mac,
changing displays or restarting the session. Keep the button unavailable
while pinching, during a transition or in a viewport too small for the target.
For a fixed viewport and text size, reserve one badge frame for both labels
and the Fit action. Keep Fit visible but inactive while pinching a cropped
view with space for the button. During a pinch the badge reappears and
tracks the visible portion. It fades two
seconds after the gesture ends. User-initiated smart zoom and Fit to Window
also bring it back. Repeated frames, panning alone, and automatic viewport
fitting do not restart it.

If a device-specific request fails verification, try one replacement connection
at the last verified dimensions if they differ from the failed request, or
Balanced otherwise. Preserve the exact orientation even when the Mac rotated a
fixed preset. Older saved fixed presets without dimensions use their normal
preset geometry. A verified device-size preset with unknown dimensions uses
Balanced. Preserve the remembered preference and report the effective size after
the fallback frame. Pending resize dimensions do not change the verified size
used for fallback or rotation shortcuts. When a Standard background connection
is lost, recover a verified fallback at its working size even if the remembered
preference is Mirror. Preserve that preference across the replacement.
While a borrowed Files transfer is
active, close the failed desktop stream's forwarded channel and keep the shared
SSH connection available to Files. Offer the working-size retry after the
transfer finishes when verification failed, using the existing bounded session
login if available. If the desktop stream closes after the resize is written
without a verification failure, preserve the transfer, keep the staged choice,
and offer normal connection recovery when the transfer finishes. An initial
image timeout or socket failure before the resize is written keeps the staged
choice for retry and uses normal connection recovery. Trust failures,
interruptions, and a failed fallback use their existing recovery paths.

Explicit successful virtual changes are saved
only after matching layout and a fresh complete frame; failures retain the previous
choice. A configured virtual choice is restored at most once per replacement owner.

An explicit active-session change between Virtual Display and Mirror Mac Screen
first presents a confirmation. Titles are "Switch to Virtual Display?" and
"Switch to Mirror Mac Screen?". Messages are "Your connection will restart. Your
Mac’s screen may go dark." and "Your connection will restart to show your Mac’s
displays.". Actions are Cancel and Switch & Reconnect. If borrowed Files has an
active transfer, append "File transfers using this connection will stop." Cancel,
inactivity, exit and stale-owner confirmations cannot save or start a change.
Ordinary reconnects, initial saved choices and physical monitor selection have no
confirmation. Revalidate the captured owner and foreground readiness on acceptance.

Both confirmed mode changes restart Screen Sharing, preserving transient login
(including unremembered credentials), a dimmed preview and the target mode.
Retire input and old native callbacks and join all prior retirement including
cancelled opening tasks. Create a fresh native owner and a new SSH connection
except for the verified parent handoff in ios-high-performance.md.
Do not restore the old mode's crop, zoom, selected ID or pending resize. Keep one
"Switching display mode…" status through the whole transition. Save a new mode
only after its validated layout and complete fresh image have been presented.
Failed changes keep the previous saved preference and allow explicit retry of
the failed target using session login recovery. Transport failures during an
active mode restart retain this private recovery without refilling unremembered
form fields; credential/trust rejection and explicit cancellation still end it.
Deliberate form edits discard the old private recovery before a new attempt.
The display failure card offers a retry and connection details. Normal connection
progress shows identity, status and Cancel only. Trackpad & Keyboard is available
from My Macs and the Display menu. Selecting it from the Display menu during a
failed display transition abandons that operation, retires its native and SSH
owners, and opens a fresh input-only connection using the existing bounded login
recovery. No virtual-display request, physical-display verification, pixel baseline
or host cleanup delay is required. Keep the previous saved display choice.
Background, app lock and exit cannot start a replacement. If session credentials
are unavailable, show the normal input-only login form; never bypass authentication
or server trust.
If replacing that owner will interrupt an active borrowed Files transfer, confirm
that interruption first. Cancellation leaves its owner and transfer unchanged; a
confirmation cannot cross owner replacement, backgrounding or exit.
Interruption discards pending monitor/size preference commits, including late
reconciliation. On foreground return, an interrupted Virtual Display mode switch
with valid transient login replaces the interrupted owner and continues the same
mode intent. Only the replacement's validated layout and complete fresh image
can save the choice. Matching late virtual frames may reconcile either timeout
outcome (3 or 4) on an uninterrupted owner.

Outside the staged High Performance handoff, Virtual to Mirror permits a bounded 16-second quiet
allowance after all known retirement work, without a promised completion countdown.
The allowance is not a host readiness acknowledgement. If a fresh complete layout
is still virtual, retire it and permit one additional full quiet/reconnect attempt
within the same operation. Initial saved Mirror with an unexpected virtual layout
uses that same bounded recovery once. No network/login retry, general reconnect
loop, helper, UDP negotiation, new wire packet or host process control is added.
Another connection can reset the host's idle exit timer; do not infer its source.

For Standard, a single complete v5 record with flags exactly 1 or 5, coincident
full zero-origin point and pixel rectangles at 1× and native Mirror size
bounds describes a headless native desktop. Apply the same framebuffer
match and fresh-image requirements as for a physical desktop. Mirror must
not wait for its release. Virtual Display still requests its own preset,
and this 1× layout cannot confirm it. Existing 2× virtual desktops keep
their normal reuse and release behavior. Trackpad & Keyboard retains its
input-only initialization and never requests a virtual display.

When a known desktop changes between native and virtual, retire its pixel
coverage and queued frames even if the display ID and backing rectangle
are unchanged. This includes Mirror before any resize request. Require a
complete new image before admitting input. Repeated reports of the same
desktop preserve partial coverage. For both Mirror and Virtual Display,
a fresh connection whose input has remained blocked must not send a
pointer release on a layout change. Once input has been admitted, preserve
the usual release of held input even if a later handoff blocks it again.

The independent native handoff gate blocks all user input while receiving frames.
A fresh Virtual Display connection to a verified Apple Screen Sharing protocol
requests a single pixel at the origin to solicit display metadata. Retain that
rectangle for routine pulls while waiting for the first layout, including after
an explicit full refresh retry. Each retry requests the whole canvas once.
While awaiting the source layout for an initial Apple Virtual Display request,
the one-pixel probe alone keeps the ordinary eight-second baseline limit.
If additional new pixels are being decoded, allow up to twenty seconds from
the start of that baseline, expiring after eight seconds without new coverage.
Repeated pixels do not count. This does not extend any existing layout
deadline, permit a partial image, send another login or enable input.
An already virtual desktop still receives its complete new image. Mirror and
non-Apple connections use their normal initial update.
On a fresh authenticated Apple owner, a Virtual Display handoff may issue its
preset request after an update ends with validated physical display metadata
matching the current framebuffer geometry. If the server changes that geometry before the
first image, use its new dimensions to validate the layout and keep user input
blocked. The first size-only announcement, even when it repeats the initial
dimensions, solicits the layout with a non-incremental single-pixel request so
an idle host can answer it. This applies to both NewFBSize and ExtendedDesktopSize,
including an extended screen with ID zero. At the same dimensions, subsequent
size-only announcements preserve pixel coverage and the original full-refresh
fallback deadline and do not trigger another non-incremental single-pixel request.
A complete fallback image may arrive before display metadata. Until matching
metadata arrives, the first same-size announcement still solicits the layout,
and duplicates retain the presented image without requesting it again.
A repeated physical catalogue whose dimensions disagree with the framebuffer
cannot establish a new framebuffer size. A genuine change in framebuffer
dimensions starts a new probe at the new size.
While user input has remained blocked since connection, startup
and geometry changes must not send a pointer event for a button the client
never pressed. Even after a fallback image is presented, the owner finishes
decoding the entire framebuffer update. If the final layout is physical and
matches the framebuffer, the owner yields to the foreground viewer before
subscribing to updates or waiting for pixels from the old desktop. All input,
review, pause and stop guards still apply. When the Mac already reports a virtual
display, verification continues to require a complete fresh image matching that layout before the
viewer accepts the mode or requests a different size. If metadata probes and
full-refresh retries yielded no pixels, the first validated single-display
virtual layout starts one fresh baseline with a new retry allowance. Repeated
matching layouts retain that allowance. Request the full image once the
framebuffer dimensions match.
On ordinary Virtual Display startup, the first validated single-display virtual
layout starts one twenty-second deadline for presenting a complete image matching
the current virtual layout. If the framebuffer dimensions differ, keep reading
for a size correction with input blocked and suppress full refreshes for the
obsolete size, including retries. Size corrections, repeated or changing display
metadata, and pixel progress all use the time remaining from that first layout.
If the Mac switches to a physical display during this wait, discard the partial
image and keep reading for a virtual layout within the original deadline. Even
at the same dimensions, the next virtual image needs fresh pixels for every
part of the display before the client can present it or request another size.
The deadline also applies while a socket read or write is blocked. At expiry,
end the pending startup with its recoverable desktop loading error. Presentation,
interruption or retirement disarms this owner's deadline. A late timer cannot
interrupt a completed startup or a replacement connection. Explicit virtual-size
requests and their replacement connections follow the image deadlines below.
While assembling this first image, a classic NewFBSize announcement matching
both the framebuffer and the validated layout preserves received pixels and the
deadline without requesting another full image.
An ExtendedDesktopSize correction matching that virtual layout may carry screen
ID zero. Apply the corrected geometry and wait for a complete frame at that size.
Generic resize APIs remain blocked during a handoff.
When the requested image is complete, keep that message boundary until the
viewer confirms the mode and enables input. Only a
non-Apple protocol may take the initial metadata-free legacy fallback.
A known Apple owner must await display metadata even when a complete image
arrives first. Mirror requires positive layout dimensions matching the fresh
framebuffer, just as Virtual does. Once that gate opens, immediately retry a
saved physical-monitor selection without waiting for another screen update.
Unsupported legacy hosts retain ordinary connection behavior and are not marked
as verified mode changes.

Failure stage 116 means the host still reports a virtual display after Mirror
recovery; 117 means the requested virtual display could not be established; 118
means display metadata did not arrive within forty foreground seconds after
establishment or resumption. Stage 119 means the connection ended before the
virtual request was written. Stage 120 means the matching virtual layout arrived
during a mode switch but its first image reached a deadline. With a foreground
viewer and valid transient login, permit one fresh connection for that failure
within the mode switch. Verify an already-matching virtual display on the new
owner before considering another resize. A resize within
Virtual Display uses the desktop reconnect notice on image timeout and retains
the previous saved size. Stage 121 is the interruption fallback when the viewer
cannot resume the display switch with its existing login. Keep the previous
choice and offer an explicit retry. The interrupted owner is retired.
Once the request is written, an owner-bound foreground watchdog enforces the
same layout and image budgets even when a socket operation is blocked. This
includes device-size requests on an existing Virtual Display connection.
Preparing and writing a live device-size request has its own twenty-second
transport bound. Expiry before the write completes uses ordinary connection
recovery.
Interruptions invalidate the old timer. An interrupted live request is canceled
at a message boundary. The ordinary recovery baseline does not time out while
inactive. On return, bound the time for that owner to recover its input and
baseline. Resumed mode-switch verification gets its own bounded timer
on its replacement owner. Preserve
these failures across intentional stop callbacks and manual retry, including
pre-frame failures. Stop/reconnect errors cannot replace them with a generic
connection-ended notice. Keep bounded numeric target, attempt, phase and last
failure diagnostics; no endpoint, credential, pixels or input values are retained.
Exit, owner replacement, inactivity or app locking cancels pending work. Cleanup
requirements and private login survive temporary inactivity, including Control Center.
Retire pending transport work without reporting explicit user cancellation, and restart
the required quiet allowance on foreground recovery before opening a new connection.
If a background pause retires the owner before admitting a virtual resize,
resume verification on a fresh owner after foregrounding and transport retirement.
Explicit cancellation still clears recovery. Stale callbacks cannot
complete another owner's operation or save a preference.

The Monitor picker sends the indexed message-13 request on the existing authenticated
socket. IDs must come from validated metadata retained for this owner. ID zero
requests All Displays. Retain the full physical catalogue while a single display
is streamed, so another display and All Displays remain available. Menu visibility
must use this retained catalogue, not the one-monitor selected-stream layout. Selecting a
monitor must not crop an unrelated framebuffer using old catalogue coordinates.
Acceptance requires matching fresh geometry and complete pixels; all-display
acceptance additionally requires the retained catalogue's original dimensions and
IDs. Do not save a selection on a timeout, send failure, interruption or stop.
Unsupported Apple selection reports failure and recovers the current baseline.
Hosts without validated Apple metadata retain their existing local crop behavior.

## Admission and handoff

Only an established Apple desktop with a validated layout and ready foreground
input may admit a request. Input-only, text review, interruption, paused, stopping,
concurrent resize and active pointer interaction states reject it. The sole socket
owner releases actually-sent input before sending one request. Pending input and
old presentation epochs are retired. Physical monitor selection and fixed-preset
same-mode requests do not reconnect or replay a resize. A device-specific
verification failure may use the single replacement described above. Mode
changes use the full restart specified above. Generic packet building stays
bounded at 6 million pixels. The preset API admits the three fixed landscape
sizes, Device Landscape, and Device Portrait on iPhone.

Validated single-display metadata may announce backing dimensions without a
standard DesktopSize rectangle. For requested virtual or selected streams, adopt
those dimensions only during the corresponding explicit operation on the socket
owner within framebuffer limits. The bounded physical All Displays recovery
below handles unsolicited catalogue changes separately. A matching late virtual
layout may be adopted on this owner while its original request is still current,
up to thirty seconds from the write; only complete matching fresh pixels may
reconcile the earlier timeout into success. A newer request, interruption or
retirement cancels that late-result window. A same-size transition
from physical to virtual also retires old pixels. Acceptance requires a matching
single virtual layout and fresh complete pixels at the reported orientation.
Fixed presets allow their requested dimensions in either orientation. Match
This Device and Portrait require the requested width and height in order. The
accepted framebuffer must match the validated layout dimensions. Physical selection
still requires its exact catalogue geometry in order.
While a device-size resize is pending, a virtual layout at a different size or
orientation does not acknowledge the request or change the framebuffer allocation.
Keep the existing bounded one-pixel layout probes available until the requested
layout arrives. A stale reply keeps the original twenty-second layout deadline.
A different host-selected size is reported as different, not accepted. Physical
monitor selection retains its six-second layout bound. Virtual display creation
and same-mode virtual resizing allow twenty seconds for layout. Device-size
requests retain this deadline during a partial message read. On timeout recover
the current baseline, or end a pending mode change with its specific recovery. Once the exact
virtual layout arrives, allow thirty seconds for the complete first image and
expire after eight seconds without progress. If recovery from a first-image
timeout opens a new connection that reports the requested virtual layout
already in place, apply the same image deadlines from the first matching
layout on that connection, including a fallback to a working size. The replacement
may adopt those validated dimensions within the framebuffer limits even if it has
sent no resize request. The first
matching report retires any already presented or queued startup image and its
coverage. Only a fresh matching image can finish the switch. Complete
coverage at stale dimensions cannot pause reads while the matching image is
pending. Decoded new coverage and incoming
payload bytes for a pixel rectangle with uncovered required area count as
progress. Repeated metadata, cursor updates and already-covered rectangles do
not extend the allowance. Complete pixels for a different layout do not excuse
the deadline. A layout reset within this request cannot restart the hard cap.
Physical monitor baselines keep their existing timing.
Never stretch old pixels or reopen input before the new frame is usable.

## Evidence boundary

The physical iPhone experiment successfully resized the test Mac after correcting
small-mode sizing and metadata handoff. The initial attempt timed out and then
reconnected at 1600 × 1200 rather than the requested 880 × 1912. Reconnection alone
is not evidence of acceptance and need not restore a physical desktop. These
results do not establish support on every Mac, a high-performance video engine,
or production/release admission. Simulator and stable-toolchain checks remain
separate from physical acceptance and distribution.

## Selected monitor metadata with a retained physical catalogue

Apple 1105 may retain all physical display records and their global backing
rectangles after message 13 selects one display. The header's backing size then
names only that display's stream, while its logical size may still describe the
combined desktop. A record outside the selected stream is not necessarily corrupt.
The current display ID is the big-endian uint32 at header offset 10.

For a nonzero, explicitly selected ID in this socket owner's previously validated
catalogue, accept this form only when header current ID matches, stream width and
height exactly match that display's bounded rectangle, and every retained catalogue
ID and rectangle still matches the validated catalogue. Normalize just the active
display to stream origin (0,0); keep the full catalogue separately for the picker
and All Displays. Compute the active display's backing scale from its own logical
and backing widths, not the combined logical width in the header.

Do not relax the ordinary all-display parser, admit unknown IDs/versions, accept
malformed companion records, or infer geometry from pixels. A fresh normalized
layout and complete selected-stream baseline must reopen input without reconnect.
Repeated identical catalogue-bearing metadata must not invalidate a ready baseline.
While selecting another monitor or All Displays, validate a repeated report for the
currently proven selected stream against its retained catalogue and geometry. Keep
its existing delivery subscription; it is not acknowledgement of the new selection.
Unknown IDs, changed rectangles or malformed companion records remain invalid.
Virtual-to-mirror retirement/reconnect stays automatic; no manual reconnect is a
normal part of the display choice. An initial pixel baseline for the selected
monitor must not wait for unstreamed physical monitors or desktop gaps.

Each UI layout callback owns an immutable snapshot and captures its connection
generation and presentation epoch as its version. Discard callbacks from retired
versions and stopped or paused owners. Deliver current-version callbacks in order,
including repeated metadata: a frame queued between two same-version reports must
receive its preceding layout. No callback can consume or clear another snapshot.
Deliver the selected stream's normalized layout before its matching fresh image.
Pause, resume, Stop and replacement reject old callbacks.

## Repeated selection and update ordering

Selecting the already active, fully presented physical stream is an immediate
success. Keep its input and pixels ready, do not send message 13, and do not start
a new deadline. This applies to All Displays only with the full matching catalogue.
An in-flight or incompletely presented stream is never treated as a no-op.

For an actual physical display selection, release held input and send selection
on the sole socket owner. Retain an already active, validated physical automatic
subscription until matching metadata arrives: disabling it first can silence the
path that reports the new layout. Never start or renew an old-bounds subscription
or send old-canvas full-frame requests while awaiting that metadata. Retire the
old subscription when adopting changed bounds, then arm only matching dimensions.
Routine incremental pulls remain suppressed during the switch, and old pixels
cannot reopen input. Pause, input-only and retirement still disable delivery.
Virtual sizing retains its stop-before-request handoff. Fresh-pixel watchdog retries must not request old bounds
while awaiting that layout; the existing bounded selection deadline still applies.

After selecting a new stream, one non-incremental standard framebuffer request
for the bounded 1 × 1 origin rectangle may solicit the new metadata while old
bulk delivery is stopped. Do not treat its pixels as a new complete baseline.
Send it once initially, then at most twice more at 0.5 and 1.5 seconds after
the write if matching metadata is still missing. A host may consume an early
request before its display handoff finishes. These tiny bounded requests do not
replay selection, rearm the old canvas, or extend the six-second layout deadline.
Normal full refresh and automatic delivery still wait for matching new layout.

## Switch refresh scheduling

While a selected-display baseline is incomplete, permit one initial full refresh
for that baseline. Coalesce repeated full-refresh flags for the same baseline.
Retry only after at least one second without newly covered required pixels, and
at least one second after the previous full request, with the same two-retry and
eight-second absolute baseline bounds. Repeated or out-of-bounds rectangles are
not progress. The eight-second deadline is not extended by progress.

During an actual Apple display switch, suppress LibVNCClient's automatic routine
incremental request after each incoming update until the fresh image is presented.
The explicit new-baseline request and Apple automatic delivery remain active.
After presentation (or bounded fallback), restart the ordinary incremental chain
exactly once on the sole socket owner; steady-state cursor-only pulls remain
unchanged. Paused, input-only and retiring owners must not restart it.

Diagnostic switch history is bounded to twelve numeric records for the current
socket owner. It may contain sequence, display ID, dimensions, owner-queue and
layout/frame durations, local unread-byte count, full-refresh/retry counts and
outcome. It never contains payloads, screenshots, endpoint names or input content.

## Per-switch timing diagnostics

The optional post-authentication read-service descriptor may collect counters
for successful plaintext RFB socket reads, bytes delivered to the parser, and
monotonic time spent explicitly waiting for socket readability. A buffered parser
read must not count the same socket bytes twice. Counters include no byte values
or payloads. SSH ciphertext, encryption overhead and physical network traffic
are outside this measurement. Disabled counters preserve ordinary read behavior.

Capture snapshots on the sole owner at selection write, matching layout and
complete fresh pixels. Retain bounded numeric deltas in the existing twelve-entry
switch history, alongside frame-copy and main-queue time. Socket waiting includes
inner partial-message and outer owner waits, and cannot distinguish host image
production, network transit, SSH relay scheduling or thread scheduling. Worker
thread CPU after layout is processing time, including parsing, decoding, coverage
bookkeeping and cooperative input service; it is not a pure decoder benchmark.
Do not label wall time minus CPU as network latency. Mark incomplete measurements
unavailable; never reuse a preceding switch or socket owner's values.

These counters do not modify packet order, compression, pixel quality, update
pacing, readiness, retry bounds or authentication. They are absent throughout the
handshake and detached before socket cleanup. No endpoint, cursor trajectory,
credential, typed text, screenshot or image bytes are retained by diagnostics.

## Local menu and pointer handoff

Opening the local control panel or a modal menu retires active remote pointer,
scroll and magnification recognizers and releases held input. Late pointer
callbacks while that local interface is open must not reactivate touch ownership.
An explicit display-picker choice retires any remaining previous interaction
before checking ordinary session readiness. This is a local UI handoff; direct
session requests during an actual pointer interaction remain rejected.

A rejected enabled choice must retain a visible four-second notice and a bounded
numeric rejection count/reason. No request, reconnect, preference save or readiness
relaxation is inferred from tapping a row. Foreground, review, pause, owner and
fresh-image requirements remain authoritative.

## Unsolicited physical catalogue recovery

An established Apple physical All Displays stream may announce a different full
physical catalogue without a standard DesktopSize rectangle. When there is no
pending or awaiting explicit operation, accept its backing dimensions only if an
ordinary validated version-5 body identifies All Displays with current ID
UINT32_MAX, is nonvirtual, and follows this owner's validated physical catalogue.
The previous layout must match the current framebuffer dimensions in every
mode, including Mirror. Repeating an initial mismatched report cannot
establish that match. A separate framebuffer size correction can establish it.
On a fresh, authenticated Standard Apple Mirror connection with input
continuously blocked, allow an explicit ExtendedDesktopSize correction
with screen ID zero when its size differs from the framebuffer and exactly
matches a validated physical or headless native layout within the framebuffer
limit. No desktop operation may be pending or have been requested. Require
a new complete image at the corrected size before admitting input.
Selected-catalogue normalization, preauthentication, virtual and selected-ID
headers cannot authorize this recovery. Keep the existing framebuffer byte bound.

This applies equally to a new Standard Mirror owner replacing a lost
background connection. Verify the replacement without changing the saved
mode or monitor, admitting input early or adding a reconnect attempt.
Preserve the cached viewport under the ordinary foreground restoration rules.
An interim image at the obsolete framebuffer size must not consume that
viewport or make a later matching image wait for another layout report.
This applies to both a selected monitor and All Displays. If the viewer
backgrounds again during the replacement handshake, retire that owner
without treating its intentional stop as a login failure. The next
foreground transition keeps its ordinary single replacement attempt.
A failed native resume alone does not require a virtual display release delay.
Retire the old image's readiness and presentation generation atomically
with the change of framebuffer dimensions. Deliver the matching validated
All Displays snapshot in the new generation before its first image, even
when the server never repeats the layout. An unsolicited selected header
cannot replace the full catalogue or invalidate its pending correction,
even if the selected dimensions match the obsolete framebuffer.
Classify a report before changing the active layout, coverage or presentation
epoch. Once a full native catalogue is in effect, a native selected-stream
report without a monitor selection is diagnostic only. This holds before
and after a size correction, while the full image is arriving, after input
opens and while preparing a Standard Virtual Display from that catalogue.
It cannot restart a timer, move the viewport or retire partial pixels.
Keep handling explicit monitor choices, full catalogue changes, invalid
layouts and native/virtual transitions under their existing rules.
Repeated identical layout callbacks must preserve a restored crop and zoom.
During an input-blocked Standard Mirror startup or reconnect, a classic
NewFBSize that repeats both the framebuffer size and the validated native
catalogue size is a no-op. Preserve the queued layout, partial image and
verification deadline, including immediately after a real size correction.
The repeat cannot verify a frame or open input. If the framebuffer must be
reallocated, deliver the matching native layout in the new presentation
generation before its first image.
An ordinary physical catalogue with header current ID zero also retains its
monitor choices after a matching classic NewFBSize or independently accepted
nonzero-screen-ID correction. It cannot authorize a screen ID zero resize.

The sole owner stops old automatic delivery, reallocates at the validated bounds,
retires pending input/presentation and requests a fresh complete baseline. Adopt
the new full catalogue for subsequent selections. Input remains unavailable until
that baseline is presented. No selection packet, reconnect, preference save or
successful explicit-switch result is inferred. Track only a numeric adoption count.

## Stable picker targets and reconnect diagnostics

Repeated unchanged catalogue/selection refreshes must preserve visible picker rows
and the user's touch highlight. Update changed checkmarks in place. Actual display
catalogue changes still refresh the list; a chosen ID is admitted against the
latest validated owner, never guessed from a row position.

Retain at most one numeric post-authentication connection-failure snapshot across
reconnects in the same viewer. Clean intentional disconnects do not replace it.
The next normal diagnostic includes this snapshot so reconnecting does not erase
the failure evidence. No state text, endpoints, credentials, pixels or input
content is retained; the existing bounded numeric switch history remains bounded.
