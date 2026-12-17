# Duo workspace validation

The iOS client uses the active UIKit `.division` reserved region. Its frame already includes interactive margins. A horizontal division retains the established Tabletop content/input regions; a vertical division with at least 280 points on each side creates a Book workspace. No orientation, device-name, screen-aspect, or hinge-angle heuristic selects the layout.

In Book, Screen Sharing keeps the remote display on the left and the relative trackpad plus customized keyboard bar on the right. The native connection sheet uses one page at the input edge while retaining its existing form owner; the standalone fallback also keeps its fields together. Terminal keeps its existing terminal instance and buffer on the left and the customized keyboard bar on the right. The shared floating menu stays on the input page. The keyboard reduces usable space; it does not create a new session or send pending text. Layout changes continue to release held pointer input through the existing viewport adaptation path.

The Screen Sharing host leaves keyboard avoidance to its UIKit controller; SwiftUI does not also shrink that controller for the keyboard. The normal session and local sample share this safe-area policy. Automatic reflow keeps the intended crop-relative zoom and center even when an intermediate size temporarily clamps the visible offset. The hidden keyboard text input shares the scroll delegate but cannot select the desktop as its zoom target or overwrite its viewport. A deliberate user zoom or pan still updates that viewport, and keyboard dismissal retains the existing crop-checked restoration behavior.

Without an active usable division, the ordinary iPhone/iPad layout remains in use. Existing Tabletop Terminal behavior is retained: a closed or hardware-only keyboard leaves the whole terminal usable; an onscreen keyboard reserves the upper content region. New UIKit class resolution stays dynamic and availability guarded so the iOS 26 deployment target and iOS 27.0 launch remain supported.

## Virtual desktop sizing

With a verified Device Landscape or Device Portrait desktop, a change of
pane or a change of at least 12% in either the long or short edge can offer
**Resize Desktop**. The viewer waits 500 ms for geometry to settle, uses
the orientation of the desktop pane and compares the resulting pixel size
with the verified desktop. An ordinary quarter turn keeps its immediate
orientation shortcut. Fixed sizes and Mirror keep their existing behavior.

Use Device Hub to open a closed Duo, partially fold it, rotate between Book
and Tabletop, then unfold and close it. Verify that the action and dismissal
fit in the desktop pane. Leave the offer alone for three seconds or dismiss
it. The viewer should keep its session without requesting a resize. Confirm
a change separately and check that changing the pane while the confirmation
is open invalidates that request.

On the iOS 27.3 Duo simulator, a hosted local viewer observed 13 offers
across six layouts during this sequence. Both full-screen orientations on
each screen, Book and Tabletop retained one owner with zero resize requests.
The close button dismissed the offer after both opening and closing the
device. The viewer used a synthetic session. Remote delivery and physical
device acceptance remain separate checks.

### Confirmed High Performance resize

On the build 249 source, the iOS 27.3 Duo simulator completed both
directions with a stable viewport. Changing the viewport immediately
after confirming landscape reproduced stage 123 with both a controlled
peer and a macOS guest. The old desktop had closed when the viewer
compared the confirmed pixels with the new screen dimensions.

Run `DesktopSSHTransportTests/testConfirmedDeviceSizeSurvivesFoldDuringRelease`
with the protected transport. A stale prompt must leave the old desktop
running. After confirmation, the approved viewport must survive release
and startup. Check both the rotation shortcut and the size menu. The same
2040-pixel viewport produces 2048 pixels in High Performance and 2040
pixels with Standard fallback. Verify the fresh picture before saving.

With the fix, all 24 switches on the live guest delivered the requested
High Performance size and enabled input. Twelve used controlled viewport
changes or stable controls. Twelve used Device Hub with the actual scene
and pane geometry, including closed, open, Book and Tabletop. On three
of these, the screen changed again while the replacement was connecting.
The hosted test used live SSH, control, UDP, decoding and frame composition
with simulated presentation callbacks. Physical display timing and the
reported intermittent failure of the local UI to rotate remain unverified.

### Live High Performance size changes

Run `HighPerformanceRouteTests/testLiveSizesRequireFreshPresentationEvenWhenReturningToOriginalPixels`
and `DesktopSSHTransportTests/testLiveResizeMissingPictureRequiresCleanRelease`
with the protected transport. Check that a delayed receipt cannot restore
input. A silent replacement can restart once after clean release. A corrupt
reply or a brief interruption must end the change without another login.

For the live check, open Larger Text on the isolated guest and alternate
Device Portrait and Device Landscape using the rotation shortcut and the
menu. Include Balanced, More Space and Larger Text. Change the local
viewport again during a pending request. Check for one connection, one
ready callback, no input until the approved size is visible, and a fresh
media generation for every change. Move the pointer without clicking and
compare the Mac's cursor position to the requested point after each size.
Wait 30 seconds on the last size, move again, then disconnect. Independently
check the guest's original display bounds. Repeat once withholding the
presentation callback and require one verified restart for the same size.

On December 17 the hosted Duo viewer completed 12 consecutive live changes
on one connection, five via the rotation shortcut. All 12 guest cursor
positions matched. It responded after 30 seconds idle and restored the
original guest bounds on exit. Withholding presentation on a separate
run produced a single reconnect. These runs used controlled Duo viewport
changes, real SSH and media, and simulated presentation callbacks. Check
physical folding, Metal presentation and Mac recovery separately.

### Screen Sharing restart during a size change

Run the four `DesktopSSHTransportTests/testRotation` cases with the protected
transport. The controlled SSH peer can briefly refuse forwarding or close
a greeting before the viewer is ready. Check that a recovered switch
presents the confirmed size and that a click reaches its far corner.
Only an empty or version-only close can repeat automatically. Count one
SSH login per user action and at most one key request per action.

For the manual case, a partial greeting stops at stage 122. Tap Reconnect
and expect the injected forwarding denial to stop at stage 114. A second
Reconnect must retain the requested size. A network change, a byte of
security negotiation followed by a close, or exhausted retries must leave
the previous saved size intact. These tests simulate the peer and viewer
presentation callbacks. They cannot establish the cause on a physical Mac.

## Safe local sample

A Debug build can launch with `--duo-workspace-sample`. This opens a labelled local synthetic workspace and never loads or connects a saved Mac. Its session subclass opens no transport, discards all input locally, and stores no input contents. Release builds exclude this entry point. It uses real system regions; it does not fabricate physical posture.

This is suitable for checking reachability, keyboard presentation, and native layout during the grouped physical acceptance session. It cannot establish real Screen Sharing delivery, SSH behavior, connection lifetime, or remote application consumption.

## Automated checks

Run the existing native QA generator using an isolated build/cache and an explicitly owned Simulator. Relevant suites are `VNCKeyboardHostingTests`, `AdaptiveLayoutTests`, `TerminalDuoLayoutTests`, `ViewportTests`, `TextComposerTests`, and `SessionLifecycleTests`. The new cases cover vertical region admission, frame margins, viewport/owner continuity, balanced local pointer events, retained login fields, menu reachability, retained terminal output, and real hosted keyboard presentation on an iPad Book geometry fixture. Ordinary iPhone keyboard tests remain separate from the iPad Book geometry fixture.

Run `bash scripts/validate.sh` before handoff. Results from the installed Xcode 27.1 toolchain do not establish the separate stable Xcode lane.

## Physical acceptance

Keep this PR in draft until the grouped five-app session records all ten landing positions: closed portrait and both landscape directions, fully open portrait and both landscape directions, both Book directions, and both Tabletop resting halves. Record actual OS orientation and active system region separately from the owner's posture confirmation. Preserve earlier captures.

Cover the connection sheet, remote view, keyboard toggle and custom controls, trackpad click/drag/scroll, control-menu reachability, foreground/background transition, and transitions among closed/open/Book/Tabletop while retaining the same session and pending input. The local sample can prove only layout. A real session requires the owner to configure a Mac and explicitly approve any remote input; no live-session pass is implied by synthetic tests or screenshots.

Comparison PNGs, typed/input logs, credentials, signing material and profiles must remain outside this application repository, as required by `AGENTS.md`.
