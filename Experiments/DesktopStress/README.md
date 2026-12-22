# Physical desktop stress tests

This is a development-only experiment. A separate iPhone app drives the existing desktop viewer, coordinator, SSH sessions, media transport, Metal renderer and display confirmations. The host runs a private relay and a synthetic AppKit workload on a disposable, signed-in Mac VM. No test code is needed on a customer Mac. Do not include this directory in an app target or TestFlight archive.

## Scope

* Use one dedicated USB-paired iPhone 17 Pro Max on the same test Wi-Fi as the relay host. The phone's Wi-Fi carries media and SSH. USB carries app launches, temporary configuration and test events.
* Use only a disposable Apple silicon VM with one 1024 × 768 point Retina display, Screen Sharing and Remote Login enabled. The lab account owns the guest console and has a previously verified SSH host key. The test changes displays, moves the pointer without clicking, reads a synthetic file and runs a constant command in the guest. Don't point it at a personal Mac.
* Run sequentially on an idle device. Reserve it for the entire run, leave it powered, foregrounded and connected. Stop with `touch "$S/stop"`. Check guest restoration before manually removing this flag for another run. No recurring jobs are created.
* The test drives the real viewer through QA entry points. Size changes exercise the desktop-size handler, including portrait and landscape presets. They do not rotate the physical device. My Macs navigation, keyboard interactions, Duo folding, multiwindow, multiple monitors, native 5K, Tailscale, audio, optical latency, thermal recovery and battery life need separate checks. The mixed test uses SSH command execution and SFTP, not the Terminal and Files UI.

## Prepare an isolated lab

Run from the project root. Follow the managed native build workflow. Use a private, unique evidence directory outside this checkout. Never commit credentials, identifiers, raw logs or evidence.

```sh
umask 077
export S=$(mktemp -d /private/tmp/maccompanion-stress.XXXXXXXX)
export A="$PWD/Experiments/DesktopStress"
export G=/absolute/path/to/private-disposable-guest-access
```

In the private access folder provide a one-line `ip`, a single `qa-host` known-hosts entry for that address (Ed25519, independently checked), a `login` file with the disposable password without a trailing newline, and an executable `ask` SSH_ASKPASS helper that reads that file. The private `guest.sh` wrapper must run the supplied command over SSH as the disposable user with that same pin, strict host checking and no SSH agent. Use password authentication through the askpass helper. Preserve stdin for the guest process. Do not put credentials on a command line.

Write `$S/lab.json` locally with these fields.

| Key | Value |
| --- | --- |
| device, udid | Core Device identifier and hardware UDID from the paired, wired phone |
| record | A new random UUID for the saved test Mac |
| access, user | Absolute path to the private access folder and disposable account name (the target preparation script expects resizeqa) |
| host, phone, interface, subnet | Host and phone private Wi-Fi IPv4 addresses, host Wi-Fi interface and matching CIDR |
| guest, upstream, bridge | Guest and host private addresses on the host-only VM network and bridge interface |
| ports | Two unused, distinct TCP ports between 49001 and 64999 for SSH and Screen Sharing respectively |

The relay binds UDP 5900–5902 on those two host addresses, checks source address and port, and maps the Screen Sharing port back to the VM's loopback over a pinned SSH tunnel for key verification. Use a private network. Do not publish ports to the internet. The disposable account and its password are for this VM only. The relay does not log packet data.

```sh
bash "$A/prepare-target.sh"
python3 -B scripts/build_vnc_ios_development.py --source "$VNC" --openssl "$OPENSSL" --output "$S/device" --sdk iphoneos
base=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["evidenceRun"])' "$S/device/build-report.json")
python3 -B "$A/build.py" --build "$base" --team "$TEAM" --transport "$VERIFIED_TRANSPORT"
```

Use the exact signed `Mac Companion Video QA.app` under the VideoDeviceQA evidence path printed by the builder. The installer verifies the build report, hashes and signature before replacing only MC Switch QA.

```sh
python3 -B "$A/install.py" "$S" "$PRODUCT"
python3 -B "$A/driver.py" "$S" smoke modes ssh
```

Allow Local Network on the test phone if prompted. For a dedicated device where prompt automation is authorized, run `bash "$A/permit.sh" "$S"` while the prompt is on screen. It checks for this app and Local Network explicitly. After a permission interruption use a fresh output name. Each case relaunches the QA app and hands it one configuration through the app's private tmp folder. The app consumes and removes the file, checks the saved SSH key and retains the application's Screen Sharing verification.

## Run

```sh
python3 -B -m unittest discover -s Experiments/DesktopStress -p 'test_*.py'
caffeinate -i python3 -B -u "$A/suite.py" "$S" openings --startup-only &&
  caffeinate -i python3 -B -u "$A/suite.py" "$S" campaign --seed 255 --then-overnight --stop-on-failure --endurance-hours 1
```

In a second shell use `python3 -B "$A/report.py" "$S/campaign" "$S/results.md" --watch` to publish a local aggregate report every 20 seconds. The watcher exits when the campaign finishes or stops.

The independent startup check runs 10 rounds of 10 launches. It verifies 20
Virtual and 20 Mirror starts, 10 confirmed guest display sleeps and wakes,
20 delayed starts, 10 automatic Standard handoffs with incoming UDP blocked,
10 SSH replacements and 10 immediate reopens after a Virtual launch. The
relay holds incoming media until 2.2 seconds after observing UDP readiness.
It keeps a bounded queue in memory and records only counts and times. No
port is reserved on the phone for the blocked tests. The reopen uses the
same record and bypasses the usual intervening guest restoration check.
Check restoration after the pair. Use `openings` for its report directory.

Startup stops on the first failed case. For the pilot and matrix,
`--stop-on-failure` also stops after saving the first classified product
failure. Without this option the normal measurement rules below apply.
The single-hour endurance option exercises 20 minutes of motion, 20 minutes
without pointer input and 20 minutes of resumed activity in the same session.
Omitting the duration option keeps the original eight-hour endurance check.

For isolated renderer checks run `python3 -B "$A/driver.py" "$S" draw-check missMirror missLive`.
The QA build withholds two drawable callbacks after Mirror begins presenting
behind its cover and, separately, after the first Virtual pointer pair.
Require a newer, positively presented picture on the same connection and a
subsequent guest-confirmed input pair. A keyframe request, new login or
pointer action during the redraw cannot earn recovery credit. Ordinary
launches do not suppress receipts.

Use a separate launch for a delayed first presentation.

```sh
python3 -B "$A/driver.py" "$S" delayed-first lateFirst
```

This case delays delivery of positive Metal presentation callbacks by
1.25 seconds until the first accepted picture. It preserves the drawable's
reported time, including zero for a skipped presentation. Require a stale
positive callback followed by a positive callback from the current draw
after layer replacement, one connection and no input before reveal.
The usual two guest-confirmed movements and display restoration still
apply. This checks a controlled timing failure. It cannot establish that
callbacks discarded in an earlier physical run had positive timestamps.

### Comparing Standard initialization after High Performance

Use separate run directories for these checks. Finish the scheduled matrix
before installing a different binary. The checks below earn no matrix credit.

```sh
# On the original build, before updating the dedicated test app
python3 -B "$A/header.py" "$S" before-silent silent --baseline
# On the candidate
python3 -B "$A/header.py" "$S" after-silent silent
python3 -B "$A/header.py" "$S" after-partial partial
python3 -B "$A/header.py" "$S" after-normal normal
```

Each check starts Virtual Display, switches to Mirror and reserves a local
video port to force the return to Virtual Display through Standard. Only
this experiment routes the guest's reverse forward through an additional
ephemeral loopback listener. It waits for the initial desktop reply on
the original session, then holds it in the socket for up to 4.5 seconds.
The silent case releases it when a single extra greeting arrives. The
baseline must reach the full 4.5 seconds without a greeting. The partial
case forwards one byte immediately and delays the rest for 2.6 seconds.
Partial and normal replies must trigger no extra greeting. The auxiliary
stream may receive a banner and must close without writing client data.
Require one SSH connection, the original three desktop starts, six
guest-confirmed movements and display restoration. This checks the
client's response to a controlled delay. Record spontaneous stalls
separately.

Omit `--then-overnight` for just the pilot. Use a new campaign name for every attempt. There is no skip-pilot switch. The seed fixes the matrix order. Wall-clock phases finish their current group before moving on. Expect some overrun. The final matrix plus a separate continuous eight-hour run can take substantially longer than eight hours.

For a focused physical regression run, use a new output name each time.
The first command repeats the original ten switches, two forced SSH
replacements and four resizes with transfers. The second cycles through
these plus ordinary resizes, Standard handoffs, address fallback, cancel,
video loss and a clean Mirror opening for at least 30 minutes. Time starts
after setup and includes restoration between launches. Each command stops
on the first failure and keeps the events. Neither counts as a pilot.

```sh
caffeinate -i python3 -B -u "$A/focused.py" "$S" targeted --rounds 3 &&
  caffeinate -i python3 -B -u "$A/focused.py" "$S" mixed-check --mixed30
```

For a separate 30-minute single-session check, the driver accepts `soak30` as a workload.
One Virtual Display session stays open for ten minutes of motion, ten quiet
minutes without pointer input, then ten minutes of motion with a single
bounded 2% loss window on the existing video stream. The workload starts
with motion even if its output name begins with `quiet`. Timing starts after
the first picture and pointer checks. The guest clock continues to change
every four seconds during quiet time. The driver checks phase boundaries,
the eleven expected drops and a new pointer action after the relay records
the last drop. Both the guest position and the phone response must match.
A verified early failure with a zero-drop relay report counts as a failed
workload with no injection credit. The driver checks display restoration
and exits unsuccessfully. This standalone check earns no pilot or overnight
credit.

Each soak requires a single connected viewer and the same visible surface.
At or after the requested duration, the phone records the displayed clock
and frame count as `endBaseline`. A later frame must show a different clock
before the phone reports `soaked`. An early
disconnect, stale marker or missing teardown evidence invalidates the run.
A verified refresh followed by exhausted recovery, matching guest samples
and complete teardown is recorded as a `video-exhausted` failure. Other
unexplained disconnects still stop the runner.
Overlapping greeting probes share the session's loss counters. The relay
reports them once, when the last overlapping control socket closes.

At verified restoration boundaries the driver periodically wakes only the guest console. It does not change energy settings. If the second injected SSH replacement in the pilot's mixed phase stops at stage 144, the runner saves the failed launch as `silent-replacement` and stops with `mixed-ssh-interrupted`. Check guest power and run independent fresh SSH and mode controls. After resolving the interruption, use a new campaign name with the same seed and `--resume-mixed prior-name`. The runner checks the recorded failure against the phone events, closed streams, two restored guest samples after the final relay close and input evidence. It copies the validated history of event files into the next campaign so another interrupted attempt can resume independently. It keeps that failure once, credits only the first 40 minutes, and reruns the full 15-minute mixed phase and five-minute final controls. Paused time does not count. Other pilot interruptions require a new pilot.

| Pilot minutes | Exercise |
| --- | --- |
| 0–10 | Alternate HP modes, force Standard in both directions, resize through five sizes, monitor motion |
| 10–25 | Delay one packet by 63, 64, 65 or 100 positions or delay a 15-packet burst in the second video source seen by the relay. Include clean controls |
| 25–40 | Reopen after Standard Virtual with 1, 5, 15, 16 and 17 second targets for both original and alternate records. Keep actual request and SSH timings including launch overhead |
| 40–55 | Resize while reading and checking every byte of a synthetic MiB and exercising SSH command execution. Force fresh SSH recovery, address fallback and cancellation |
| 55–60 | Reopen clean desktops, sample resources and verify guest restoration |

After a complete pilot, run 250 mode changes (125 per direction), 200 size changes, 150 recovery scenarios, 150 impaired video sessions, 150 startup/SSH cases and 100 mixed operations. One counted operation can have multiple setup steps. Recovery attempts never inflate the count. In addition to packet reordering, the matrix tests a short loss burst, a two-second interruption and evenly spaced drops at nominal rates of 0.5%, 2% and 5% within a bounded 520-packet window. The endurance case monitors one Virtual session for eight hours, with a changing marker in both high-motion and quiet intervals.

## Read results

`status.json` describes the current batch and any stop reason. `manifest.json` records the verified app binary and transport package hashes, harness sources, seed and scheduled groups. The phone reports its executable digest before the driver delivers the test configuration. Both resume paths reject changed builds and older checkpoints missing build evidence. `results.jsonl` records each completed launch, including classified video failures. Failed prerequisites are recorded as `setup-failure` outside the scheduled reopen count. `summary.json` reports per-workload counts, median, p95 and worst latency in milliseconds. `pilot.json` records the summary and elapsed time at the successful pilot check, including any final wait. A batch can contain multiple switches. Retain the unfinished batch's event file on an abort. Inspect the tagged events, relay counters and guest observations together.

The guest draws a six-cell clock and pointer marker. The phone samples the source of a presented Metal drawable or the Standard viewer framebuffer. Each pointer pair must match the guest geometry and coordinates and the expected changes in the image. This measures software-observed response, not glass-to-glass latency. Resource samples include physical footprint in MiB, cumulative process CPU in milliseconds and thermal state. A large reported presentation gap may include the covered Mirror startup interval. Inspect the actual visible response separately.

The pilot gate measures the test harness. Product failures remain failures. In particular, opening a different saved record for the same physical VM before its display has retired can produce stage 149. The driver records this separately only if it observes the verified key, both streams, an early SSH open, no decoder and no input. A failure for the original record stops the test.

If the host reports a guest input mismatch, inspect the two sets of events before continuing. Do not treat a matching quadrant alone as a response. The target reserves an off-target value for the pointer at the origin and waits for the exact target row. An unchanged guest origin with continuous guest observations and advancing frames after an input is a failed move. An unverified sample stops the matrix. Once the observation problem is resolved, a new campaign with the same seed and `--then-overnight --resume-matrix previous-name` can retain a verified pilot and completed groups. It checks the previous schedule and counts and replays the entire uncredited batch. Keep both directories.

Both resume modes require the same verified app, transport package, phone code, marker reader, QA builder, guest target, lab configuration code and relay. If you change `Target.swift` to repair the guest measurement, rebuild and deploy the target and start a fresh pilot. The earlier measurements are no longer comparable.

Before each pointer pair, require the displayed clock to change. If it stalls before input, validate the stationary marker, active guest geometry and decoder teardown, end that session, and require a restored host before starting an independent case. Keep the failure in the report. The pilot requires successful clean coverage in addition to any such isolated failures. Consecutive clean freezes, failed final controls, missing evidence, unconfirmed input, a lost device, serious thermal pressure, unclassified errors or failed restoration stop the campaign. No retries erase a failed result.

After testing stop the relay and guest target, verify display restoration, remove only this run's temporary guest files and dedicated QA installation, and preserve private evidence.

## Background return and Picture in Picture

Use the same private lab, pinned guest and installed MC Switch QA app as above.
Run each command separately with a fresh output name. Leave the device unlocked.
The runner opens Clock on the phone, waits for the chosen duration and returns
to the same app process. It uses USB event files without attaching a debugger.

```sh
python3 -B Experiments/DesktopStress/returns.py "$S" pause-30 virtual pause 30
python3 -B Experiments/DesktopStress/returns.py "$S" drop-60 mirror drop 60
python3 -B Experiments/DesktopStress/returns.py "$S" pip-180 mirror pip 180
python3 -B Experiments/DesktopStress/returns.py "$S" saved-300 virtual saved 300
python3 -B Experiments/DesktopStress/returns.py "$S" close-30 virtual close 30
python3 -B Experiments/DesktopStress/returns.py "$S" idle-30 mirror idle 30
python3 -B Experiments/DesktopStress/returns.py "$S" interrupt-30 virtual interrupt 30
```

Each policy works with `virtual` or `mirror` and 30, 60, 180 or 300 seconds.

* `pause` checks desktop release and a new video connection over the original SSH session.
* `drop` closes only the test relay's idle SSH connection six seconds after video release. It requires exactly one new SSH connection on return.
* `pip` enables the local preference. `saved` requires the opt-in to survive a relaunch. Run it immediately after `pip`.
* `close` withdraws the AVKit media source eight seconds into PiP. This exercises a system stop without tapping the Close button. The relay must observe video shutdown before the phone returns to the viewer.
* `idle` reduces guest animation near foreground return to exercise a quieter desktop.
* `interrupt` drops idle SSH and holds the replacement greeting. A second trip to Clock must leave an explicit retry with no third dial or extra desktop login.

With PiP off, a preflight calls the viewer's inactivity callback while guest
video continues. It requires the pending release to prevent floating, then
checks that keyboard and pointer input stay blocked until a fresh receipt.
This models a transient system overlay. Clock transitions use the actual
iOS lifecycle. PiP runs also check that the playback view is directly
behind the canvas with matching geometry. Each recovery may issue only
one save callback across the original connection and its replacement.

The reader checks the background interval, input availability, AVKit start and
buffer counts, SSH and video connection counts, new inline presentations,
guest clock changes, both remote pointer positions and final guest layout.
An enqueued sample does not prove that iOS displayed every individual frame.
The driver sends one disposable login. All reconnection decisions belong to
the app. The lab supplies a fixed local route and does not exercise WAN routing.
