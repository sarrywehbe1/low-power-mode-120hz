// True refresh rate from the display controller's own frame counters (no admin rights).
// Moves a 2-point dot in the corner in four ways, because Low Power Mode may cap some kinds of motion and not others.
import AppKit
let lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY)!
func fn<T>(_ n: String, _ t: T.Type) -> T { unsafeBitCast(dlsym(lib, n)!, to: t) }
typealias S1 = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
let chans = fn("IOReportCopyChannelsInGroup", (@convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?).self)("DCP" as CFString, nil, 0, 0, 0)!.takeRetainedValue()
var subbed: Unmanaged<CFMutableDictionary>?
let sub = fn("IOReportCreateSubscription", (@convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> UnsafeRawPointer?).self)(nil, chans, &subbed, 0, nil)!
let sampF = fn("IOReportCreateSamples", (@convention(c) (UnsafeRawPointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?).self)
let val = fn("IOReportSimpleGetIntegerValue", (@convention(c) (CFDictionary, UnsafeMutableRawPointer?) -> Int64).self), nameF = fn("IOReportChannelGetChannelName", S1.self), subF = fn("IOReportChannelGetSubGroup", S1.self)
func read() -> [String: Int64] {
  var r = [String: Int64](); let d = sampF(sub, subbed!.takeUnretainedValue(), nil)!.takeRetainedValue() as NSDictionary
  for c in d["IOReportChannels"] as! [NSDictionary] { let s = (subF(c)?.takeUnretainedValue() as String?) ?? "", n = (nameF(c)?.takeUnretainedValue() as String?) ?? ""
    if s.contains("scanout") || s.contains("swap") || n.contains("frame_count") { r[s.trimmingCharacters(in: .whitespaces) + " " + n] = val(c, nil) } }
  return r
}
let app = NSApplication.shared; _ = app.setActivationPolicy(.accessory)
let sc = NSScreen.screens.first { $0.localizedName.contains("Built-in") } ?? NSScreen.main!
let w = NSWindow(contentRect: NSRect(x: sc.frame.maxX - 3, y: sc.frame.minY + 1, width: 2, height: 2), styleMask: .borderless, backing: .buffered, defer: false)
w.level = .statusBar; w.ignoresMouseEvents = true; w.isOpaque = false; w.backgroundColor = .clear; w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
let v = NSView(frame: w.contentView!.bounds); v.wantsLayer = true; w.contentView = v; w.orderFrontRegardless()
final class T: NSObject { var n = 0, a = 0.0, z = 0.0; @objc func t(_ l: CADisplayLink) { if n == 0 { a = l.timestamp }; z = l.timestamp; n += 1; CATransaction.begin(); CATransaction.setDisableActions(true); v.layer!.backgroundColor = NSColor(white: n % 2 == 0 ? 0.1 : 0.2, alpha: 1).cgColor; CATransaction.commit() } }
let secs = Double(CommandLine.arguments.dropFirst().first ?? "1.2")!
var out = [String](), verbose = CommandLine.arguments.contains("-v")
func run(_ label: String, _ range: CAFrameRateRange?, link: Bool) {
  let t = T(); var l: CADisplayLink?
  if link { l = sc.displayLink(target: t, selector: #selector(T.t(_:))); if let r = range { l!.preferredFrameRateRange = r }; l!.add(to: .main, forMode: .common) }
  else { let a = CABasicAnimation(keyPath: "backgroundColor"); a.fromValue = NSColor(white: 0, alpha: 1).cgColor; a.toValue = NSColor(white: 1, alpha: 1).cgColor; a.duration = 1; a.autoreverses = true; a.repeatCount = .infinity; if let r = range { a.preferredFrameRateRange = r }; v.layer!.add(a, forKey: "x") }
  RunLoop.main.run(until: Date().addingTimeInterval(0.3)); let b = read(), t0 = Date()
  RunLoop.main.run(until: Date().addingTimeInterval(secs)); let e = read(), s = -t0.timeIntervalSinceNow; l?.invalidate(); v.layer!.removeAllAnimations()
  let d = e.mapValues { $0 }.merging(b) { $0 - $1 }.filter { $0.value > 0 }
  // subframes(k) = frames that stayed on the glass for k+1 ticks of 1/240 s, so 1 = 120 Hz and 3 = 60 Hz.
  let c = (0...10).map { Double(d["scanout subframes(\($0))"] ?? 0) }, n = max(c.reduce(0, +), 1)
  out.append(String(format: "%@ %.0f Hz (%.0f%% at 120)", label, n / s, (c[0] + c[1]) / n * 100))
  if verbose { print(label, d.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", ")) }
}
let r120 = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
if verbose { run("control-60", CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60), link: true) }
run("app-drawn", r120, link: true); run("system-animation", nil, link: false)
print(out.joined(separator: " | "))
