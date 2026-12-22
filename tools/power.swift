// Power meter, no admin rights. usage: power <seconds> [label]
// Battery watts (median, mean) from the battery gauge, CPU speeds from IOReport. Its chip energy counters read zero on this Mac, so they are not shown.
import Foundation
import IOKit
let lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY)!
func fn<T>(_ n: String, _ t: T.Type) -> T { unsafeBitCast(dlsym(lib, n)!, to: t) }
typealias CopyG = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
typealias Sub = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> UnsafeRawPointer?
typealias Samp = @convention(c) (UnsafeRawPointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
typealias Str = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
typealias Int1 = @convention(c) (CFDictionary, Int32) -> Int64
typealias Cnt = @convention(c) (CFDictionary) -> Int32
typealias StN = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
let copyG = fn("IOReportCopyChannelsInGroup", CopyG.self)
let chans = copyG("CPU Stats" as CFString, "CPU Complex Performance States" as CFString, 0, 0, 0)!.takeRetainedValue()
var subbed: Unmanaged<CFMutableDictionary>?
let sub = fn("IOReportCreateSubscription", Sub.self)(nil, chans, &subbed, 0, nil)!
let sample = { fn("IOReportCreateSamples", Samp.self)(sub, subbed!.takeUnretainedValue(), nil)!.takeRetainedValue() }
func battery() -> Double {
  let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); defer { IOObjectRelease(s) }
  func g(_ k: String) -> Int64 { (IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() as? NSNumber)?.int64Value ?? 0 }
  return Double(g("InstantAmperage") * g("Voltage")) / -1e6
}
let secs = Double(CommandLine.arguments.dropFirst().first ?? "10")!
let label = CommandLine.arguments.dropFirst(2).first ?? ""
let a = sample(), t0 = Date(); var b = [Double]()
while -t0.timeIntervalSinceNow < secs { Thread.sleep(forTimeInterval: 1); b.append(battery()) }
let d = fn("IOReportCreateSamplesDelta", Delta.self)(a, sample(), nil)!.takeRetainedValue() as NSDictionary
let el = -t0.timeIntervalSinceNow
let name = fn("IOReportChannelGetChannelName", Str.self)
let sc = fn("IOReportStateGetCount", Cnt.self), sn = fn("IOReportStateGetNameForIndex", StN.self), sr = fn("IOReportStateGetResidency", Int1.self)
var out = String(format: "%@ battery median %.2fW mean %.2fW", label, b.sorted()[b.count / 2], b.reduce(0, +) / Double(b.count))
for c in d["IOReportChannels"] as! [NSDictionary] {
  let n = (name(c)!.takeUnretainedValue() as String).trimmingCharacters(in: .whitespaces)
  if sc(c) > 0 {
    let st = (0..<sc(c)).map { (sn(c, $0)!.takeUnretainedValue() as String, Double(sr(c, $0))) }
    let tot = st.reduce(0) { $0 + $1.1 }; guard tot > 0 else { continue }
    out += "\n  \(n): " + st.filter { $0.1 / tot > 0.03 }.map { "\($0.0) \(Int($0.1 / tot * 100))%" }.joined(separator: " ")
  }
}
print(out)
