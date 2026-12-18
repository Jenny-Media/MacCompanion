// A local-only AppKit workload in the disposable macOS guest. No network
// listeners or input injection. Sampled coordinates belong to synthetic tests.
import AppKit
import Darwin

@MainActor
final class Workload: NSView {
  var code = 0
  var moving = true
  var tick = 0

  override func draw(_ dirtyRect: NSRect) {
    NSColor.darkGray.setFill()
    bounds.fill()
    if moving {
      for row in 0..<12 {
        let phase = CGFloat((tick * (row + 1)) % 100) / 100
        NSColor(hue: phase, saturation: 0.55, brightness: 0.75, alpha: 1).setFill()
        NSRect(
          x: phase * (bounds.width - 90), y: CGFloat(row) * bounds.height / 12,
          width: 90, height: bounds.height / 12
        ).fill()
      }
    }
    let bits = 1 | code << 2
    for i in 0..<6 {
      (bits & (1 << i) != 0 ? NSColor.white : NSColor.black).setFill()
      NSRect(x: 200 + i * 40, y: Int(bounds.height) - 280, width: 40, height: 40).fill()
    }
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
window.ignoresMouseEvents = true
window.hasShadow = false
window.level = .floating
let view = Workload()
window.contentView = view
window.orderFrontRegardless()
let begin = ProcessInfo.processInfo.systemUptime
var last = ""
var lastReport = begin - 1
// The host sends a one-byte heartbeat over the owning SSH session.
var heartbeat = begin
let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
source.setEventHandler {
  var data = [UInt8](repeating: 0, count: 64)
  let n = read(STDIN_FILENO, &data, data.count)
  if n <= 0 { exit(0) }
  heartbeat = ProcessInfo.processInfo.systemUptime
  MainActor.assumeIsolated { view.moving = data[n - 1] == 77 }
}
source.resume()
Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
  MainActor.assumeIsolated {
    let t = ProcessInfo.processInfo.systemUptime
    if t - heartbeat > 45 || t - begin > 18 * 3600 { exit(0) }
    guard let pos = CGEvent(source: nil)?.location else { return }
    let size = CGDisplayBounds(CGMainDisplayID()).size
    if window.frame.size != size {
      window.setFrame(NSRect(origin: .zero, size: size), display: true)
      window.orderFrontRegardless()
    }
    let x = Int(pos.x.rounded())
    let y = Int(pos.y.rounded())
    let key = "\(Int(size.width)) \(Int(size.height)) \(x) \(y)"
    // On a fresh virtual desktop the system can park the pointer at
    // (0,0). That must never acknowledge the upper-left test action.
    // Only light a target on its exact row within the scheduled range.
    // The host separately requires the exact per-leg x coordinate.
    let w = Int(size.width), h = Int(size.height)
    let left = y == h / 5 && (0..<19).contains(x - w / 5)
    let right = y == h * 4 / 5 && (0..<19).contains(x - w * 4 / 5)
    let code = left ? 0 : right ? 3 : 1
    let clock = Int(t * (view.moving ? 4 : 0.25)) % 4
    if key != last || t - lastReport > 0.5 {
      print(Int(Date().timeIntervalSince1970 * 1000), key)
      fflush(stdout)
      last = key
      lastReport = t
    }
    let next = code + 4 * clock
    if view.moving || next != view.code {
      view.tick += 1
      view.code = next
      view.needsDisplay = true
    }
  }
}
app.run()
