import assert from "node:assert/strict"
import { mkdtempSync, readFileSync, rmdirSync, unlinkSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { spawnSync } from "node:child_process"
import { test } from "node:test"
import vm from "node:vm"

// Exercise the actual page with a deterministic animation clock. No browser
// profile or access to a real display, pointer, network or file store.
const page = readFileSync(new URL("../MotionTarget.html", import.meta.url), "utf8")
const source = page.match(/<script>([\s\S]*?)<\/script>/)[1]
const profile = JSON.parse(readFileSync(new URL(
  "../../../spec/fixtures/ios-hp-route-probe-v1.json", import.meta.url))).opticalObservation

function target() {
  const events = {}, queue = new Map()
  let serial = 0
  const ignore = () => {}
  const draws = [], rails = [], marked = [], strips = []
  const ctx = {
    setTransform: ignore, beginPath: ignore, stroke: ignore, fill: ignore,
    arc(x) { this.x = x },
    fillText(value) {
      if (/^\d{5}$/.test(value)) draws.push(value)
      if (this.fillStyle === "#101b2c") marked.push(value)
    },
    fillRect(x, y, w, h) {
      if (this.fillStyle === "#ffb357") rails.push(x)
      if (w === 0.02 * env.innerWidth && h === 0.036 * env.innerHeight) {
        const row = Math.floor(strips.length / 40)
        assert.ok(Math.abs((y + h / 2) / env.innerHeight - profile.centers[row]) < 1e-6)
        assert.ok(Math.abs(x / env.innerWidth - (0.1 + 0.02 * (strips.length % 40))) < 1e-6)
        assert.ok(["#f7f4eb", "#101b2c"].includes(this.fillStyle))
        strips.push(this.fillStyle === "#f7f4eb" ? "1" : "0")
      }
    }
  }
  const canvas = { getContext: () => ctx }
  const addEventListener = (type, callback) => { events[type] = callback }
  const document = { hidden: false, addEventListener, querySelector: () => canvas }
  const env = {
    document, addEventListener, innerWidth: 1280, innerHeight: 800, devicePixelRatio: 2,
    requestAnimationFrame(callback) { queue.set(++serial, callback); return serial },
    cancelAnimationFrame(id) { assert.ok(queue.delete(id)) }
  }
  vm.runInNewContext(source, env, { timeout: 1000 })
  function tick(time) {
    assert.equal(queue.size, 1)
    const [[id, callback]] = queue
    queue.delete(id)
    draws.length = rails.length = marked.length = strips.length = 0
    callback(time)
    assert.equal(draws.length, 3)
    assert.equal(new Set(draws).size, 1)
    assert.equal(rails.length, 2)
    assert.equal(rails[0], rails[1])
    assert.equal(strips.length, 120)
    return { frame: draws[0], x: rails[0], active: marked.slice(), rows: strips.join("").match(/.{40}/g) }
  }
  return { events, queue, canvas, document, tick, env }
}

test("one source draw per distinct timestamp and a four-second round trip", () => {
  const { tick } = target()
  const first = tick(0)
  assert.deepEqual(tick(0), first)
  const far = tick(2000)
  assert.equal(far.frame, "00002")
  assert.ok(far.x > first.x)
  assert.equal(tick(4000).x, first.x)
})

test("the probe's 2560 by 1600 moves mark one target at a time", () => {
  const { canvas, events, tick, env } = target()
  assert.equal(canvas.width, 2560)
  assert.equal(canvas.height, 1600)
  assert.deepEqual(tick(0).active, [])
  events.pointermove({ clientX: 640 / 2, clientY: 800 / 2 })
  assert.deepEqual(tick(100).active, ["LEFT"])
  events.pointermove({ clientX: 1280 / 2, clientY: 800 / 2 })
  assert.deepEqual(tick(200).active, ["CENTER"])
  events.pointermove({ clientX: 1280 / 2, clientY: 42 })
  assert.deepEqual(tick(300).active, [])
  env.innerWidth = 800
  env.innerHeight = 1280
  events.resize()
  assert.equal(canvas.width, 1600)
  assert.equal(canvas.height, 2560)
  events.pointermove({ clientX: 400, clientY: 640 })
  assert.deepEqual(tick(400).active, ["CENTER"])
})

test("a hidden page releases its draw and clears the marker on return", () => {
  const { document, events, queue, tick } = target()
  events.pointermove({ clientX: 640, clientY: 400 })
  assert.deepEqual(tick(0).active, ["CENTER"])
  document.hidden = true
  events.visibilitychange()
  assert.equal(queue.size, 0)
  document.hidden = false
  events.visibilitychange()
  events.visibilitychange()
  assert.deepEqual(tick(10000).active, [])
  assert.equal(queue.size, 1)
})

// Drive the page through the wrap and both pointer transitions. The expected
// bit patterns are independent, indexed examples.
function renderedRows() {
  const { events, tick, env } = target()
  return profile.draws.map(({ counter, marker, rows }, i) => {
    vm.runInContext("counter = " + ((counter + 99999) % 100000), env)
    events.pointermove({ clientX: [0, 320, 640][marker], clientY: 400 })
    const frame = tick(i)
    assert.equal(Number(frame.frame), counter)
    assert.deepEqual(frame.rows, rows)
    return frame.rows
  })
}

test("each optical row encodes the page's counter, highlight and row position", renderedRows)

const reader = process.env.HP_MOTION_READER
const offline = { skip: reader ? false : "Set HP_MOTION_READER to the compiled Mac reader for movie tests" }

// Generate silent, compressed movies from synthetic strips. No camera or user video.
function clip(t, frames, { fps = 100, inset = 0, audio = false } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "motion-"))
  const path = join(dir, "synthetic.mp4")
  const w = 640 + 2 * inset, h = 400 + 2 * inset
  const images = frames.map(rows => {
    const image = Buffer.alloc(w * h, 30)
    for (let row = 0; row < 3; ++row) {
      for (let cell = 0; cell < 40; ++cell) {
        const level = { 0: 30, 1: 235, x: 134 }[rows[row][cell]]
        for (let dy = -7; dy <= 7; ++dy) {
          const offset = (inset + profile.centers[row] * 400 + dy) * w + inset
          const start = offset + Math.round(640 * (0.1 + 0.02 * cell))
          image.fill(level, start, start + 13)
        }
      }
    }
    return image
  })
  const command = spawnSync("ffmpeg", [
    "-v", "error", "-f", "rawvideo", "-pix_fmt", "gray", "-s", w + "x" + h,
    "-framerate", String(fps), "-i", "pipe:0",
    ...(audio ? ["-f", "lavfi", "-i", "anullsrc=duration=1"] : []),
    "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", path
  ], { input: Buffer.concat(images), timeout: 15000 })
  assert.equal(command.status, 0, command.stderr?.toString())
  t.after(() => { unlinkSync(path); rmdirSync(dir) })
  const streams = spawnSync("ffprobe", ["-v", "error", "-show_entries", "stream=codec_type",
    "-of", "csv=p=0", path], { encoding: "utf8", timeout: 5000 })
  assert.equal(streams.status, 0, streams.stderr)
  assert.equal(streams.stdout.trim(), audio ? "video\naudio" : "video")
  return (args = [], status = 0) => {
    const run = spawnSync(reader, [path, ...args], { encoding: "utf8", timeout: 15000 })
    assert.equal(run.status, status, run.stderr)
    assert.ok(!run.stderr.includes(dir))
    if (status === 2) return assert.equal(run.stdout, "")
    const result = JSON.parse(run.stdout)
    for (const key of Object.keys(result)) {
      assert.ok(["samples", "consistent", "unreadable", "mixed", "changes",
        "reversedOrAmbiguous", "longHolds", "clockGaps", "durationMS", "largestSampleGapMS",
        "longestHoldMS", "observedChangesPerSecond", "delayRangeMS"].includes(key))
    }
    return result
  }
}

test("compressed target, crop, wrap, trailing hold and independent action clock", offline, t => {
  const rows = renderedRows(), spec = profile.clean
  const frames = spec.drawIndices.map(i => rows[i])
  frames.push(...Array(spec.trailingRepeats).fill(frames.at(-1)))
  const read = clip(t, frames, { fps: 1000 / spec.sampleMS, inset: 96 })
  const rect = ["--rect", "96", "96", "640", "400"]
  const report = read([...rect, "--move", String(spec.moveMS), spec.expectedMarker])
  assert.equal(report.consistent, frames.length)
  assert.equal(report.changes, spec.changes)
  assert.equal(report.durationMS, spec.durationMS)
  assert.equal(report.observedChangesPerSecond, spec.changesPerSecond)
  assert.equal(report.longestHoldMS, spec.longestHoldMS)
  assert.equal(report.longHolds, spec.longHolds)
  assert.deepEqual(report.delayRangeMS, spec.delayRangeMS)
  assert.equal(read(rect).delayRangeMS, undefined)
  // A change between 30 and 40 ms could already have occurred before a 35 ms action.
  assert.equal(read([...rect, "--move", "35", "left"], 1).delayRangeMS, undefined)
  assert.equal(read([...rect, "--move", "45", "left"], 1).delayRangeMS, undefined)
  assert.equal(read([...rect, "--move", "25", "center"], 1).delayRangeMS, undefined)
  read([], 2)
  read(["--rect", "97", "96", "9999999", "400"], 2)
})

test("mixed rows, corruption, ambiguity and row swaps cannot stand in for motion", offline, t => {
  const [a, b, c] = renderedRows()
  const flip = bit => [a[0].slice(0, 20) + bit + a[0].slice(21), a[1], a[2]]
  const read = clip(t, [a, [a[0], b[1], b[2]], flip("1"), flip("x"), a.toReversed(), c, c])
  const result = read(["--move", "5", "center"], 1)
  assert.equal(result.mixed, 1)
  assert.equal(result.unreadable, 3)
  assert.equal(result.consistent, 3)
  assert.equal(result.changes, 1)
  assert.equal(result.delayRangeMS, undefined)
  assert.ok(Math.abs(result.longestHoldMS - 10) < 0.001)
})

test("reverse draw order, observer gaps and audio are distinguished", offline, t => {
  const [a, b] = renderedRows()
  const reverse = clip(t, [b, a, b])([], 1)
  assert.equal(reverse.reversedOrAmbiguous, 1)
  assert.equal(reverse.observedChangesPerSecond, undefined)
  const gap = clip(t, [a, a, b], { fps: 3 })(["--move", "450", "left"], 1)
  assert.equal(gap.clockGaps, 2)
  assert.equal(gap.longHolds, 0)
  assert.equal(gap.observedChangesPerSecond, undefined)
  assert.equal(gap.delayRangeMS, undefined)
  clip(t, Array(100).fill(a), { audio: true })([], 2)
})

test("a static target keeps the full interval and a blank movie has no rate", offline, t => {
  const [a] = renderedRows()
  const still = clip(t, Array(31).fill(a), { fps: 30 })([])
  assert.equal(still.changes, 0)
  assert.equal(still.observedChangesPerSecond, 0)
  assert.equal(still.longestHoldMS, 1000)
  assert.equal(still.longHolds, 1)
  clip(t, Array(4).fill(Array(3).fill("0".repeat(40))))([], 2)
})

test("a 120 Hz observer distinguishes 30 and 60 changes per second", offline, t => {
  for (const rate of [30, 60]) {
    const { tick } = target()
    const frames = Array.from({ length: 121 }, (_, i) => tick(Math.floor(i * rate / 120)).rows)
    const sample = clip(t, frames, { fps: 120 })([])
    assert.equal(sample.samples, 121)
    assert.equal(sample.durationMS, 1000)
    assert.equal(sample.consistent, sample.samples)
    assert.equal(sample.observedChangesPerSecond, rate)
  }
})
