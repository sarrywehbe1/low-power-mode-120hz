// How fast an app's own frames reach the glass: draws a 2-point dot in the corner with Metal and reads each frame's on-screen time.
// usage: appdraw [seconds per line] [lines]. Start it before switching modes to test an app that was already open.
import AppKit
import Metal
import QuartzCore
setvbuf(stdout, nil, _IOLBF, 0); let app = NSApplication.shared; _ = app.setActivationPolicy(.accessory)
let sc = NSScreen.screens.first { $0.localizedName.contains("Built-in") } ?? NSScreen.main!
let w = NSWindow(contentRect: NSRect(x: sc.frame.maxX - 7, y: sc.frame.minY + 1, width: 2, height: 2), styleMask: .borderless, backing: .buffered, defer: false)
w.level = .statusBar; w.ignoresMouseEvents = true; w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
let dev = MTLCreateSystemDefaultDevice()!, queue = dev.makeCommandQueue()!, layer = CAMetalLayer(); layer.device = dev; layer.drawableSize = CGSize(width: 4, height: 4); layer.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
let v = NSView(frame: w.contentView!.bounds); v.layer = layer; v.wantsLayer = true; w.contentView = v; w.orderFrontRegardless()
let lock = NSLock(); var shown = [Double]()
final class T: NSObject { var n = 0; @objc func t(_ l: CADisplayLink) { n += 1; guard let d = layer.nextDrawable(), let c = queue.makeCommandBuffer() else { return }
  let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = d.texture; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store; let g = n % 2 == 0 ? 0.0 : 0.6; p.colorAttachments[0].clearColor = MTLClearColor(red: g, green: g, blue: g, alpha: 1)
  c.makeRenderCommandEncoder(descriptor: p)!.endEncoding(); d.addPresentedHandler { d in if d.presentedTime > 0 { lock.lock(); shown.append(d.presentedTime); lock.unlock() } }; c.present(d); c.commit() } }
let t = T(), l = sc.displayLink(target: t, selector: #selector(T.t(_:))); l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120); l.add(to: .main, forMode: .common)
let secs = Double(CommandLine.arguments.dropFirst().first ?? "2")!, lines = Int(CommandLine.arguments.dropFirst(2).first ?? "3")!
for _ in 0..<lines {
  RunLoop.main.run(until: Date().addingTimeInterval(secs)); lock.lock(); let s = shown.sorted(); shown = []; lock.unlock()
  let gaps = zip(s.dropFirst(), s).map { $0 - $1 }; let fast = gaps.filter { $0 < 0.0105 }.count
  print(String(format: "app's own frames: %.0f Hz on the glass (%.0f%% at 120), Low Power Mode seen: %@", s.count > 1 ? Double(s.count - 1) / (s.last! - s.first!) : 0, 100 * Double(fast) / Double(max(gaps.count, 1)), ProcessInfo.processInfo.isLowPowerModeEnabled ? "yes" : "no"))
}
