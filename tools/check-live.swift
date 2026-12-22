// Real refresh rate from a display link, brightness, and which of the given pids sit on efficiency cores.
import AppKit
let h=dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",RTLD_LAZY)!
let g=unsafeBitCast(dlsym(h,"DisplayServicesGetBrightness"),to:(@convention(c)(UInt32,UnsafeMutablePointer<Float>)->Int32).self)
var b:Float=0;_=g(CGMainDisplayID(),&b)
final class T:NSObject{var s=[Double]();@objc func t(_ l:CADisplayLink){s.append(l.timestamp)}}
let t=T();let sc=NSScreen.main!;let l=sc.displayLink(target:t,selector:#selector(T.t(_:)));l.preferredFrameRateRange=CAFrameRateRange(minimum:120,maximum:120,preferred:120);l.add(to:.main,forMode:.common)
RunLoop.main.run(until:Date().addingTimeInterval(2))
print(String(format:"refresh measured %.1f Hz, screen max %d Hz, brightness %.4f",t.s.count>1 ? Double(t.s.count-1)/(t.s.last!-t.s.first!):0,sc.maximumFramesPerSecond,b))
for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular {var i=proc_taskinfo();let n=Int32(MemoryLayout<proc_taskinfo>.size);if proc_pidinfo(a.processIdentifier,PROC_PIDTASKINFO,0,&i,n)==n{print(" ",i.pti_priority<=4 ? "E-core":"normal",a.localizedName ?? "?")}}
