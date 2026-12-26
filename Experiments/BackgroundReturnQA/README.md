# App switching and automatic Picture in Picture

This isolated Debug app uses an animated HEVC chart, a TCP control socket and a UDP sender.
It sends no remote input and cannot log in to a Mac. It exercises the pinned video decoder,
Mac Companion's complete-frame assembler and an AVKit sample-buffer layer. The two profiles
are 640 × 400 and 640 × 480. These stand in for two desktop shapes. They do not exercise
Virtual Display creation, physical monitor mirroring, authentication or desktop release.

Automatic Picture in Picture starts off. Enabling it once persists the choice in this QA
app on this device. AVKit decides whether it can start a window. There is no audio track.
If the window closes in the background the lab requests a pause. App Lock disables this
experiment and losing access to protected data ends the trial. All samples are synthetic.
Use one window and a dedicated QA simulator containing only test data.

## Simulator

Use the development builder's pinned dependencies, XcodeGen and FFmpeg with libx265.
Choose an already booted, idle QA simulator according to the project instructions.
Pass the exact UUID, device type identifier and runtime identifier from CoreSimulator.
Keep the evidence directory outside the checkout.

```sh
A=Experiments/BackgroundReturnQA
python3 -B scripts/build_vnc_ios_development.py --source "$VNC" --openssl "$OPENSSL" \
    --output "$S/sim" --sdk iphonesimulator
base=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["evidenceRun"])' "$S/sim/build-report.json")
python3 -B "$A/build.py" --build "$base" --transport "$VERIFIED_TRANSPORT"
```

Set `QA` to the dated BackgroundReturnQA directory printed by the builder.
Each run needs a new output directory. The launcher holds one simulator lease,
opens Settings between trials, and terminates only its own QA app. Create an empty
`stop` file inside the output directory to stop after the current trial.

```sh
python3 -B "$A/run.py" --simulator "$UDID" --model "$MODEL" --runtime "$RUNTIME" \
    --build "$QA" --out "$S/matrix"
python3 -B "$A/results.py" "$S/matrix" > "$S/summary.csv"
```

The matrix covers both profiles at 30, 60, 180 and 300 seconds, with and without
automatic PiP. It enables the preference once, checks it across app launches,
then disables it. No debugger is attached. Optional `--screenshots` saves the
simulator screen halfway through each interval. The default saves no screenshots.
On iPhone Duo, even `--screenshots` skips capture unless you select a display
with a command such as `--screenshots --display 1`. Capture errors produce a
warning and the return checks continue. Use synthetic QA content only.

For individual trials, V and M select the two chart shapes. The second character
is y to enable PiP, n to disable, or r to require a previous opt-in without setting it.
The number specifies time in the background, starting at the OS notification.
Two optional sender behaviors exercise adverse conditions with PiP off.

```sh
python3 -B "$A/run.py" --simulator "$UDID" --model "$MODEL" --runtime "$RUNTIME" \
    --build "$QA" --out "$S/continuous" --behavior stream --cases Vn30 Mn30
python3 -B "$A/run.py" --simulator "$UDID" --model "$MODEL" --runtime "$RUNTIME" \
    --build "$QA" --out "$S/dropped" --behavior drop --cases Vn30 Mn30
```

## Reading the results

* The default sender honors a lab-only pause command. The continuous sender
  ignores it. The drop case closes the connection and expects one fresh connection
  after the client waits three seconds for a new frame.
* Frame timestamps carry a generation returned by the peer after each resume.
  This excludes stale frames queued before the app switch. The lab sender starts
  each generation with a keyframe. The time to the first sample ends at AVKit
  enqueue and excludes display latency. Actual macOS keyframe timing can differ.
* The receiver checks for one session across a normal return. A second session
  is a failure unless the test specifically requested a dropped connection.
  For PiP the 10 fps test clip must sustain at least 8 fps with no gap over
  1.5 seconds. For ordinary retention no samples should enter AVKit while away.
* The UDP byte counter includes headers added by the sender and excludes IP and
  link overhead. The total before return includes startup. CPU milliseconds are
  per-process and cannot establish battery cost. A simulator cannot establish
  actual background execution time, device lock behavior or Mac wake behavior.
* The optional generic device build uses a managed iphoneos base and `--team`.
  Its bundle replaces MC Switch QA only. This tool never installs on hardware.
  Never point it at a real desktop. Only the lab sender speaks this protocol.

Production needs its own decisions about user consent, suspending input, privacy,
multi-band composition, route changes and resource release. In particular, leaving
a virtual session open can keep the Mac's physical display dark.
