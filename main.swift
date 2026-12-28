import AppKit
import CoreAudio
import IOKit.ps
import IOKit.pwr_mgt
import notify

let dry = CommandLine.arguments.contains("--menu-test")   // opens the menu invisibly with separate settings and touches nothing else
let prefs = dry ? UserDefaults(suiteName:"local.wehbe.MotionSaver.menutest")! : UserDefaults.standard
let ws = NSWorkspace.shared
let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let agent = home.appendingPathComponent("Library/LaunchAgents/local.wehbe.MotionSaver.plist")
let folder = home.appendingPathComponent("Library/Application Support/Motion Saver")
let file = folder.appendingPathComponent("restore.json")
// Apps that never get slowed: their work (builds, games, transfers, virtual machines) runs in child processes or matters while in the background.
let alwaysFull:Set<String>=["com.apple.finder","com.apple.systempreferences","local.wehbe.MotionSaver","com.apple.loginwindow","com.apple.Terminal","com.googlecode.iterm2","dev.warp.Warp-Stable","com.mitchellh.ghostty","com.apple.dt.Xcode","com.apple.iphonesimulator","com.apple.ActivityMonitor","com.vmware.fusion","com.parallels.desktop.console","com.utmapp.UTM","com.valvesoftware.steam","org.localsend.localsendApp","com.apple.FaceTime","us.zoom.xos"]
// Apple's photo and suggestion helpers. Not iCloud Drive (bird, cloudd), photolibraryd or Spotlight: apps in front wait on those.
let syncHelpers:Set<String>=["photoanalysisd","mediaanalysisd","cloudphotod","suggestd","knowledgeconstructiond"]
prefs.register(defaults:["mode":1,"dim":12,"manage":true,"sync":true,"lpm":true,"asked":1,"full":[String]()])
let logFile=home.appendingPathComponent("Library/Logs/Motion Saver.log")
func log(_ text:String){
    let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="yyyy-MM-dd HH:mm:ss"
    let line=Data((f.string(from:Date())+" "+text+"\n").utf8)
    if let size=(try? fm.attributesOfItem(atPath:logFile.path))?[.size] as? Int,size>400_000,let old=try? Data(contentsOf:logFile){try? Data(old.suffix(200_000)).write(to:logFile,options:.atomic)}
    if let h=try? FileHandle(forWritingTo:logFile){h.seekToEndOfFile();h.write(line);try? h.close()} else{try? line.write(to:logFile)}
}
// The admin helper (helper/lpm120d.c) switches Apple's Low Power Mode and hides it from the display server, which keeps 120 Hz.
let helperPath="/Library/PrivilegedHelperTools/local.wehbe.motionsaver.lpm120d"
var helperInstalled:Bool {fm.fileExists(atPath:helperPath)}
// The helper, its installer and its remover travel inside the app.
let bundledHelper=Bundle.main.resourceURL!.appendingPathComponent("Helper")
func helperVersion(_ path:String)->Int {
    let p=Process(),out=Pipe();p.executableURL=URL(fileURLWithPath:path);p.arguments=["version"];p.standardOutput=out;p.standardError=FileHandle.nullDevice
    guard (try? p.run()) != nil else{return 0}
    let d=out.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
    return Int(String(decoding:d,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)) ?? 0
}
var helperOutdated:Bool {helperInstalled && helperVersion(helperPath)<helperVersion(Bundle.main.bundlePath+"/Contents/Helpers/lpm120d")}
func signalToken(_ name:String)->Int32 {var t:Int32=0;notify_register_check("local.wehbe.motionsaver."+name,&t);return t}
let wantToken=signalToken("want"),statusToken=signalToken("status"),fullToken=signalToken("full")
func helperStatus()->UInt64 {var s:UInt64=0;notify_get_state(statusToken,&s);return helperInstalled ? s:0}
func wanted(_ mode:Int,_ lpm:Bool)->UInt64 {lpm && (1...2).contains(mode) ? UInt64(mode+1):1}
let displayLib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",RTLD_LAZY)
func brightness(_ id:UInt32) -> Float? {
    guard let lib=displayLib, let addr=dlsym(lib,"DisplayServicesGetBrightness") else{return nil}
    let get=unsafeBitCast(addr,to:(@convention(c)(UInt32,UnsafeMutablePointer<Float>)->Int32).self)
    var value:Float=0
    return get(id,&value)==0 && (0...1).contains(value) ? value : nil
}
func setLight(_ id:UInt32,_ level:Float)->Bool {
    guard let lib=displayLib,let addr=dlsym(lib,"DisplayServicesSetBrightness"),CGDisplayIsBuiltin(id) != 0 else{return false}
    return unsafeBitCast(addr,to:(@convention(c)(UInt32,Float)->Int32).self)(id,level)==0
}
func internalScreen() -> NSScreen? { NSScreen.screens.first { CGDisplayIsBuiltin(screenID($0)) != 0 } }
func screenID(_ s:NSScreen)->UInt32 { s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0 }
func desired(_ starting:Float,_ percent:Int)->Float { min(starting,max(0.24,starting * (1-Float(percent)/100))) }
func active(_ mode:Int,_ battery:Bool)->Bool {mode==2 || (mode==1 && battery)}
func eligible(_ a:NSRunningApplication)->Bool {
    guard a.activationPolicy == .regular, let id=a.bundleIdentifier,let url=a.bundleURL, !a.isTerminated else{return false}
    let name=[id,url.path,a.localizedName ?? "",a.executableURL?.path ?? ""].joined().lowercased()
    return !(prefs.stringArray(forKey:"ignore") ?? []).contains{name.contains($0.lowercased())} && !alwaysFull.contains(id)
}
func path(_ pid:Int32)->String {
    var b=[CChar](repeating:0,count:4096)
    return proc_pidpath(pid,&b,4096)>0 ? String(cString:b):""
}
// Safari and others play sound from a helper outside the app, so ask macOS which app a helper works for.
let owner:(Int32)->Int32={
    guard let f=dlsym(UnsafeMutableRawPointer(bitPattern:-2),"responsibility_get_pid_responsible_for_pid") else{return {$0}}
    return unsafeBitCast(f,to:(@convention(c)(Int32)->Int32).self)
}()
func audioProperty(_ s:AudioObjectPropertySelector)->AudioObjectPropertyAddress {AudioObjectPropertyAddress(mSelector:s,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)}
func audioPids()->Set<Int32> {
    var at=audioProperty(kAudioHardwarePropertyProcessObjectList),size:UInt32=0
    let sys=AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sys,&at,0,nil,&size)==0,size>0 else{return []}
    var list=[AudioObjectID](repeating:0,count:Int(size)/4)
    guard AudioObjectGetPropertyData(sys,&at,0,nil,&size,&list)==0 else{return []}
    func read(_ o:AudioObjectID,_ s:AudioObjectPropertySelector)->UInt32 {
        var at=audioProperty(s),v:UInt32=0,n:UInt32=4
        return AudioObjectGetPropertyData(o,&at,0,nil,&n,&v)==0 ? v:0
    }
    return Set(list.filter{read($0,kAudioProcessPropertyIsRunning) != 0}.map{Int32(bitPattern:read($0,kAudioProcessPropertyPID))}.filter{$0>1})
}
func awake()->[Int32:Set<String>] {
    var raw:Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&raw)==kIOReturnSuccess,let d=raw?.takeRetainedValue() as? [NSNumber:[[String:Any]]] else{return [:]}
    var out=[Int32:Set<String>]()
    for (pid,list) in d {out[pid.int32Value]=Set(list.compactMap{$0["AssertType"] as? String})}
    return out
}
let busyTypes:Set<String>=["PreventUserIdleSystemSleep","PreventSystemSleep","NoIdleSleepAssertion","PreventUserIdleDisplaySleep","NoDisplaySleepAssertion"]
let screenTypes:Set<String>=["PreventUserIdleDisplaySleep","NoDisplaySleepAssertion"]
func watts()->Double? {
    let s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"))
    guard s != 0 else{return nil};defer{IOObjectRelease(s)}
    func n(_ k:String)->Int64? {(IORegistryEntryCreateCFProperty(s,k as CFString,nil,0)?.takeRetainedValue() as? NSNumber)?.int64Value}
    guard let a=n("InstantAmperage"),let v=n("Voltage"),a<0 else{return nil}
    return Double(-a*v)/1_000_000
}
struct Target:Codable,Hashable {
    let pid:Int32
    let birth:UInt64
    let label:String
    init?(_ p:Int32,_ name:String){
        var info=proc_bsdinfo()
        let size=Int32(MemoryLayout<proc_bsdinfo>.size)
        guard p>1,proc_pidinfo(p,PROC_PIDTBSDINFO,0,&info,size)==size,info.pbi_uid==getuid() else{return nil}
        pid=p; birth=info.pbi_start_tvsec*1000000+info.pbi_start_tvusec;label=name
    }
    var valid:Bool {Target(pid,label)==self}
    var priority:Int32 {
        var t=proc_taskinfo()
        let size=Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(pid,PROC_PIDTASKINFO,0,&t,size)==size ? t.pti_priority : -1
    }
    func apply(_ low:Bool)->Bool {valid && setpriority(PRIO_DARWIN_PROCESS,UInt32(pid),low ? PRIO_DARWIN_BG:0)==0}
}
// CPU seconds used so far by an app and every helper working for it.
func cpuSeconds(_ app:Int32)->Double {
    var pids=[Int32](repeating:0,count:8192),base=mach_timebase_info()
    mach_timebase_info(&base)
    let n=proc_listallpids(&pids,Int32(pids.count*4)),size=Int32(MemoryLayout<proc_taskinfo>.size)
    return pids.prefix(max(0,Int(n))).filter{$0>1 && ($0==app || owner($0)==app)}.reduce(0){sum,p in
        var t=proc_taskinfo()
        guard proc_pidinfo(p,PROC_PIDTASKINFO,0,&t,size)==size else{return sum}
        return sum+Double(t.pti_total_user+t.pti_total_system)*Double(base.numer)/Double(base.denom)/1e9
    }
}
func candidates(_ a:NSRunningApplication)->[Target] {
    guard eligible(a),let root=a.bundleURL?.path,let name=a.localizedName else{return []}
    var kids=[Int32](repeating:0,count:2048)
    let n=proc_listchildpids(a.processIdentifier,&kids,8192)
    var result=[Target]()
    for pid in kids.prefix(max(0,Int(n))) {
        let str=path(pid)
        if str.hasPrefix(root+"/Contents/"), str.hasSuffix("Renderer)"),let t=Target(pid,name){result.append(t)}
    }
    // Chromium and Electron renderers carry page work. Avoid their audio, GPU and browser processes.
    if !result.isEmpty || fm.fileExists(atPath:root+"/Contents/Frameworks/Electron Framework.framework") || ["com.openai.codex","com.anthropic.claudefordesktop","com.google.Chrome","com.brave.Browser","com.microsoft.edgemac"].contains(a.bundleIdentifier ?? "") {return result}
    return [Target(a.processIdentifier,name)].compactMap{$0}
}
func syncTargets()->[Target] {
    var pids=[Int32](repeating:0,count:8192)
    let n=proc_listallpids(&pids,Int32(pids.count*4))
    return pids.prefix(max(0,Int(n))).compactMap{pid in
        let p=path(pid)
        guard p.hasPrefix("/System/"),let name=p.split(separator:"/").last.map(String.init),syncHelpers.contains(name) else{return nil}
        return Target(pid,"Photo analysis and suggestions")
    }
}
struct Light:Codable {let id:UInt32;let original:Float;let target:Float}
struct State:Codable {
    var tasks=Set<Target>()
    var light:Light?
    func save()->Bool {
        do {try JSONEncoder().encode(self).write(to:file,options:.atomic);return true} catch{return false}
    }
}
// A menu row that keeps the menu open when clicked. macOS closes a menu after every normal row, so this one draws itself to look the same.
final class StayRow:NSView {
    unowned let item:NSMenuItem
    let check=NSImageView(),icon=NSImageView(),label=NSTextField(labelWithString:""),glow=NSView()
    var pressed=false,shownOn:Bool?,lit=false
    static let height:CGFloat={
        func h(_ n:Int)->CGFloat {let m=NSMenu();for _ in 0..<n {m.addItem(NSMenuItem(title:"Row",action:nil,keyEquivalent:""))};return m.size.height}
        return max(20,h(2)-h(1))
    }()
    init(_ i:NSMenuItem){
        item=i
        let h=StayRow.height
        super.init(frame:NSRect(x:0,y:0,width:200,height:h))
        autoresizingMask=[.width]
        glow.wantsLayer=true;glow.layer?.cornerRadius=h/3;glow.layer?.cornerCurve = .continuous;glow.isHidden=true
        check.image=NSImage(systemSymbolName:"checkmark",accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:11,weight:.semibold))
        label.font = .menuFont(ofSize:0);label.lineBreakMode = .byTruncatingTail
        for v in [glow,check,icon,label] {addSubview(v)}
        setAccessibilityElement(true);setAccessibilityRole(.menuItem)
        refresh()
        setFrameSize(NSSize(width:label.frame.minX+label.intrinsicContentSize.width+24,height:h))
    }
    required init?(coder:NSCoder){nil}
    override func layout(){
        super.layout()
        let h=bounds.height,hasIcon=item.image != nil
        glow.frame=bounds.insetBy(dx:5,dy:0)
        check.frame=NSRect(x:11,y:(h-14)/2,width:14,height:14)
        icon.frame=NSRect(x:30,y:(h-16)/2,width:16,height:16)
        let t=label.intrinsicContentSize,x:CGFloat=hasIcon ? 51:28
        label.frame=NSRect(x:x,y:((h-t.height)/2).rounded(),width:max(t.width,bounds.width-x-14),height:t.height)
    }
    func refresh(){
        let on=item.state == .on
        label.stringValue=item.title;icon.image=item.image
        label.textColor=lit ? .selectedMenuItemTextColor:.labelColor
        check.contentTintColor=label.textColor
        glow.isHidden = !lit
        effectiveAppearance.performAsCurrentDrawingAppearance{glow.layer?.backgroundColor=NSColor.selectedContentBackgroundColor.withAlphaComponent(pressed ? 0.7:1).cgColor}
        if shownOn != on {
            let animate=shownOn != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            NSAnimationContext.runAnimationGroup{c in c.duration=animate ? 0.15:0;check.animator().alphaValue=on ? 1:0}
            shownOn=on
        }
        setAccessibilityLabel(item.title);setAccessibilityValue(on ? "on":"off")
        needsLayout=true;layoutSubtreeIfNeeded()
    }
    override func hitTest(_ p:NSPoint)->NSView? {super.hitTest(p)==nil ? nil:self}
    override func acceptsFirstMouse(for e:NSEvent?)->Bool {true}
    override func mouseDown(with e:NSEvent){pressed=true;refresh()}
    override func mouseUp(with e:NSEvent){
        pressed=false
        if bounds.contains(convert(e.locationInWindow,from:nil)) {fire()} else {refresh()}
    }
    func fire(){
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange,performanceTime:.now)
        if let a=item.action {NSApp.sendAction(a,to:item.target,from:item)}
        refresh()
    }
    override func accessibilityPerformPress()->Bool {fire();return true}
}
// Lights the row under the pointer or arrow keys, in the main menu and in submenus.
func light(_ m:NSMenu,_ item:NSMenuItem?){for i in m.items {if let v=i.view as? StayRow,v.lit != (i===item) {v.lit=i===item;if !v.lit {v.pressed=false};v.refresh()}}}
final class Lights:NSObject,NSMenuDelegate {
    func menu(_ m:NSMenu,willHighlight item:NSMenuItem?){light(m,item)}
    func menuDidClose(_ m:NSMenu){light(m,nil)}
}
let lights=Lights()
final class Saver:NSObject,NSApplicationDelegate,NSMenuDelegate {
    var bar:NSStatusItem!
    let menu=NSMenu()
    var state=State()
    var appliedDim=0
    var battery=false
    var running=false
    var warning=""
    var source:CFRunLoopSource?
    var spared=[String:String]()
    var lastLine=""
    var signals=[DispatchSourceSignal]()
    var screens=Set<UInt32>()
    var powerNow=""
    var usage=[Int32:(Double,Date)]()
    var hot=Set<Int32>()
    var lastNeeded=Date.distantPast
    var fullTimer:Timer?
    var full:Set<String>{Set(prefs.stringArray(forKey:"full") ?? [])}
    var mode:Int {prefs.integer(forKey:"mode")}
    func applicationDidFinishLaunching(_ n:Notification){
        try? fm.createDirectory(at:folder,withIntermediateDirectories:true)
        if let data=try? Data(contentsOf:file),let old=try? JSONDecoder().decode(State.self,from:data){state=old}
        bar=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(showMenu),name:Notification.Name("local.wehbe.MotionSaver.show"),object:nil)
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(press(_:)),name:Notification.Name("local.wehbe.MotionSaver.press"),object:nil)
        menu.delegate=self;bar.menu=menu
        for event in [NSWorkspace.didActivateApplicationNotification,NSWorkspace.didWakeNotification,NSWorkspace.didTerminateApplicationNotification,NSWorkspace.didUnhideApplicationNotification] {
            ws.notificationCenter.addObserver(self,selector:#selector(update),name:event,object:nil)
        }
        NotificationCenter.default.addObserver(self,selector:#selector(update),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(update),name:.NSProcessInfoPowerStateDidChange,object:nil)
        if let s=IOPSNotificationCreateRunLoopSource({ctx in
            guard let ctx=ctx else{return}
            Unmanaged<Saver>.fromOpaque(ctx).takeUnretainedValue().update()
        },Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue(){
            source=s;CFRunLoopAddSource(CFRunLoopGetMain(),s,.commonModes)
        }
        ws.notificationCenter.addObserver(self,selector:#selector(holdRefresh),name:NSWorkspace.screensDidWakeNotification,object:nil)
        var changed:Int32=0
        notify_register_dispatch("local.wehbe.motionsaver.status",&changed,.main){[weak self] _ in self?.update()}
        let timer=Timer.scheduledTimer(withTimeInterval:30,repeats:true){[weak self] _ in self?.update()}
        timer.tolerance=6
        // Being stopped by macOS or a script must also put brightness and speeds back.
        for s in [SIGTERM,SIGINT] {
            signal(s,SIG_IGN)
            let d=DispatchSource.makeSignalSource(signal:s,queue:.main);d.setEventHandler{[weak self] in self?.leave()};d.resume();signals.append(d)
        }
        // Sound starting in a background app gives it full speed back right away, not at the next 30-second check.
        var at=audioProperty(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&at,.main){[weak self] _,_ in self?.update()}
        var out=audioProperty(kAudioHardwarePropertyDefaultOutputDevice),device=AudioObjectID(0),size:UInt32=4
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&out,0,nil,&size,&device)==0 {
            var on=audioProperty(kAudioDevicePropertyDeviceIsRunningSomewhere)
            AudioObjectAddPropertyListenerBlock(device,&on,.main){[weak self] _,_ in self?.update()}
        }
        log("open v"+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?")+" mode="+String(mode)+" dim="+String(prefs.integer(forKey:"dim"))+" leftover="+String(state.tasks.count))
        restoreBrightness()
        update()
        if Bundle.main.bundlePath.contains("/AppTranslocation/") {_=say("Move Motion Saver to Applications","macOS is running it from a temporary place. Drag it into your Applications folder, then open it again.");NSApp.terminate(nil);return}
        welcome()
    }
    // Ask the helper only when the choice changes, so Low Power Mode set by hand in System Settings is respected.
    func askLowPower(_ value:UInt64){
        guard helperInstalled else{if prefs.integer(forKey:"asked") != 1 {prefs.set(1,forKey:"asked")};return}
        guard helperStatus()>0,Int(value) != prefs.integer(forKey:"asked") else{return}
        prefs.set(Int(value),forKey:"asked");notify_set_state(wantToken,value);notify_post("local.wehbe.motionsaver.want");log("low power asked="+String(value))
    }
    // A woken or newly connected display starts by reading Low Power Mode again, so have the helper hide it again.
    @objc func holdRefresh(){if helperInstalled && ProcessInfo.processInfo.isLowPowerModeEnabled {notify_post("local.wehbe.motionsaver.reapply")}}
    // Apps on the Full Power list lift the chip limit while in front, or while working hard in the background.
    // macOS has one limit for the whole chip, so it lifts for everything during that time; background apps stay on efficiency cores.
    func updateFullPower(){
        guard helperInstalled else{return}
        let ids=full,on=running && prefs.bool(forKey:"lpm") && helperStatus()>0
        let chosen=on ? ws.runningApplications.filter{$0.activationPolicy == .regular && ids.contains($0.bundleIdentifier ?? "")}:[]
        let front=ws.frontmostApplication?.processIdentifier
        for a in chosen {
            let p=a.processIdentifier
            guard p != front else{usage[p]=nil;continue}
            let used=cpuSeconds(p),now=Date()
            if let (old,at)=usage[p] {
                let span=now.timeIntervalSince(at);if span<8 {continue}
                let load=(used-old)/span
                if load>0.4 {hot.insert(p)} else if load<0.2 {hot.remove(p)}
            }
            usage[p]=(used,now)
        }
        let live=Set(chosen.map{$0.processIdentifier});hot.formIntersection(live);usage=usage.filter{live.contains($0.key)}
        let need=chosen.filter{$0.processIdentifier==front || hot.contains($0.processIdentifier)}
        if !need.isEmpty {lastNeeded=Date();powerNow=need.map{$0.localizedName ?? "?"}.sorted().joined(separator:", ")}
        // A few seconds of grace, so switching windows back and forth does not flip the chip each time.
        let want:UInt64 = !need.isEmpty || (on && !powerNow.isEmpty && Date().timeIntervalSince(lastNeeded)<5) ? 1:0
        if want==0 {powerNow=""}
        var current:UInt64=0;notify_get_state(fullToken,&current)
        if current != want {notify_set_state(fullToken,want);notify_post("local.wehbe.motionsaver.full");log(want==1 ? "full power for "+powerNow:"full power ended")}
        let watch = !chosen.isEmpty
        if watch && fullTimer==nil {fullTimer=Timer.scheduledTimer(withTimeInterval:10,repeats:true){[weak self] _ in self?.updateFullPower()};fullTimer?.tolerance=2}
        if !watch {fullTimer?.invalidate();fullTimer=nil}
        if want==1 && need.isEmpty {Timer.scheduledTimer(withTimeInterval:5.2,repeats:false){[weak self] _ in self?.updateFullPower()}}
    }
    func say(_ title:String,_ text:String,_ buttons:[String]=["OK"])->Bool {
        let a=NSAlert();a.messageText=title;a.informativeText=text;buttons.forEach{a.addButton(withTitle:$0)}
        NSApp.activate();return a.runModal() == .alertFirstButtonReturn
    }
    // Shows macOS's own password window. Motion Saver never sees the password.
    func runAsAdmin(_ script:String,_ prompt:String,_ done:String){
        let p=Process(),out=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/osascript")
        p.arguments=["-e","on run argv","-e","do shell script \"/bin/zsh \" & quoted form of (item 1 of argv) & \" 2>&1\" with prompt (item 2 of argv) with administrator privileges","-e","end run",bundledHelper.appendingPathComponent(script).path,prompt]
        p.standardOutput=out;p.standardError=out
        p.terminationHandler={p in
            let text=String(decoding:out.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            DispatchQueue.main.async{
                log("helper "+script+" result="+String(p.terminationStatus)+" "+text.replacingOccurrences(of:"\n",with:" | ").suffix(300))
                self.update()
                if text.contains("-128") {return}   // cancelled
                _=p.terminationStatus==0 ? self.say(done,script=="install.sh" ? "Low Power Mode now follows Motion Saver’s setting, and your screen keeps its full refresh rate.":"Low Power Mode is off, and nothing of the helper is left on this Mac."):self.say("That didn’t work",String(text.suffix(400)))
            }
        }
        do{try p.run()}catch{_=say("That didn’t work",error.localizedDescription)}
    }
    func installHelper(){runAsAdmin("install.sh","Motion Saver needs your password to install the helper that keeps Low Power Mode at 120 Hz.","Helper installed")}
    func welcome(){
        guard !dry,!helperInstalled,!prefs.bool(forKey:"welcomed") else{return}
        prefs.set(true,forKey:"welcomed")
        if say("Keep 120 Hz in Low Power Mode","Motion Saver turns on Apple’s Low Power Mode and keeps your screen at its full refresh rate.\n\nThat needs a small helper that runs in the background with administrator rights. Low Power Mode turns on as soon as it is installed and you are on battery. You can remove it any time from the leaf in the menu bar.",["Install Helper…","Not Now"]) {installHelper()}
    }
    func restoreBrightness(){
        guard let l=state.light else{return}
        guard let current=brightness(l.id) else{warning="Waiting for built-in display";return}
        if abs(current-l.target)<0.009 && !setLight(l.id,l.original) {warning="Couldn’t restore brightness";return}
        state.light=nil; _=state.save()
    }
    func dim(_ amount:Int){
        if amount==appliedDim && (amount>0 || state.light==nil){return}
        restoreBrightness()
        guard state.light==nil else{return}
        appliedDim=0
        if amount==0{return}
        guard let s=internalScreen(),let v=brightness(screenID(s)) else{warning="Brightness control unavailable";return}
        let id=screenID(s), goal=desired(v,amount)
        if v-goal>0.005 {
            state.light=Light(id:id,original:v,target:goal)
            guard state.save(),setLight(id,goal) else{state.light=nil;_=state.save();warning="Couldn’t dim display";return}
        }
        appliedDim=amount
    }
    func reconcile(_ wanted:Set<Target>){
        let before=state.tasks
        for t in before.subtracting(wanted) {
            if !t.valid || t.apply(false) {state.tasks.remove(t)} else{warning="Couldn’t restore "+t.label}
        }
        let adding=wanted.subtracting(state.tasks).filter{$0.priority>4}
        state.tasks.formUnion(adding)
        if before != state.tasks && !state.save() {state.tasks.subtract(adding);warning="Can’t save recovery data";return}
        for t in adding where !t.apply(true) {state.tasks.remove(t);warning="Couldn’t lower priority for "+t.label}
        if !adding.isSubset(of:state.tasks){_=state.save()}
    }
    @objc func update(){
        // macOS reports a Low Power Mode change on a background thread, and only the main thread may touch the menu.
        guard Thread.isMainThread else{DispatchQueue.main.async{self.update()};return}
        defer{refreshMenu()}
        if dry {return}
        warning=""
        battery=(IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() as String?)=="Battery Power"
        running=active(mode,battery)
        askLowPower(wanted(mode,prefs.bool(forKey:"lpm")))
        let now=Set(NSScreen.screens.map(screenID))
        if now != screens {if !screens.isEmpty{holdRefresh()};screens=now}
        var wanted=Set<Target>()
        spared=[:]
        if running && prefs.bool(forKey:"manage"),let front=ws.frontmostApplication {
            let audio=audioPids(),sound=audio.union(audio.map(owner)),paths=audio.map(path),holds=awake(),keep=full
            for a in ws.runningApplications where eligible(a) && !a.isActive && a.bundleIdentifier != front.bundleIdentifier {
                guard let id=a.bundleIdentifier,let root=a.bundleURL?.path,!keep.contains(id) else{continue}
                let name=a.localizedName ?? id
                if sound.contains(a.processIdentifier) || paths.contains(where:{$0.hasPrefix(root+"/")}) {spared[name]="using sound";continue}
                let found=candidates(a)
                // An app that asked macOS not to sleep is mid-export, mid-download or on a call. Page renderers are safe to lower regardless.
                if found.contains(where:{$0.pid==a.processIdentifier}),!busyTypes.isDisjoint(with:holds[a.processIdentifier] ?? []) {spared[name]="busy";continue}
                wanted.formUnion(found)
            }
        }
        if running && prefs.bool(forKey:"sync") {wanted.formUnion(syncTargets())}
        reconcile(wanted)
        dim(running ? prefs.integer(forKey:"dim"):0)
        updateFullPower()
        let symbol=running ? "leaf.fill":"leaf"
        bar.button?.image=NSImage(systemSymbolName:symbol,accessibilityDescription:"Motion Saver")
        bar.button?.toolTip="Motion Saver • "+(running ? "Active":"Inactive")
        let slowed=Dictionary(grouping:state.tasks,by:{$0.label}).map{$0.key+":"+String($0.value.count)}.sorted().joined(separator:", ")
        let left=spared.map{$0.key+":"+$0.value}.sorted().joined(separator:", ")
        let low=ProcessInfo.processInfo.isLowPowerModeEnabled,hz=internalScreen()?.maximumFramesPerSecond ?? 0
        var line="active=\(running) battery=\(battery) lpm=\(low) helper=\(helperStatus()) full=\(powerNow.isEmpty ? "-":powerNow) hz=\(hz) dimmed=\(state.light != nil)"
        line+=" lowered=[\(slowed)] spared=[\(left)]"+(warning.isEmpty ? "":" warning="+warning)
        if line != lastLine {lastLine=line;log("state "+line)}
    }
    // "MotionSaver --press <title>" presses a menu row without opening the menu; with no title it only logs what the menu shows.
    @objc func press(_ n:Notification){
        menuNeedsUpdate(menu)
        func rows(_ m:NSMenu)->[NSMenuItem] {m.items.flatMap{[$0]+($0.submenu.map(rows) ?? [])}}
        let all=rows(menu)
        if let title=n.object as? String,!title.isEmpty {
            guard let i=all.first(where:{$0.title==title && $0.action != nil && !($0.identifier?.rawValue ?? "").isEmpty}) else{log("press not found: "+title);return}
            choose(i);menuNeedsUpdate(menu)
        }
        log("menu "+rows(menu).filter{!$0.isSeparatorItem}.map{($0.state == .on ? "✓":"")+$0.title}.joined(separator:" | "))
    }
    // Opening the menu waits until it closes. Done straight from a message, that wait held up everything else sent to the app
    // (Low Power Mode changes, quitting) and queued more menus, so it starts from a timer, once, and only if the menu is closed.
    @objc func showMenu(){
        NSObject.cancelPreviousPerformRequests(withTarget:self,selector:#selector(openMenu),object:nil)
        if !menuOpen {perform(#selector(openMenu),with:nil,afterDelay:0,inModes:[.default])}
    }
    @objc func openMenu(){if !menuOpen {bar.button?.performClick(nil)}}
    // Quitting closes an open menu first, so macOS hears that it closed.
    @objc func leave(){
        if menuOpen {menu.cancelTrackingWithoutAnimation();perform(#selector(leave),with:nil,afterDelay:0.05,inModes:[.default])} else {NSApp.terminate(nil)}
    }
    func applicationWillTerminate(_ n:Notification){notify_set_state(fullToken,0);notify_post("local.wehbe.motionsaver.full");askLowPower(1);reconcile([]);restoreBrightness();log("quit restored="+String(state.tasks.isEmpty && state.light==nil))}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        // macOS holds this request while the menu is open, so one that arrives right after a close was made during that menu.
        if Date().timeIntervalSince(menuClosed)>0.5 {showMenu()}
        return false
    }
    @discardableResult func row(_ m:NSMenu,_ title:String,_ key:String="",_ value:Any?=nil,_ checked:Bool=false)->NSMenuItem {
        let i=NSMenuItem(title:title,action:key.isEmpty ? nil:#selector(choose(_:)),keyEquivalent:"")
        i.target=self;i.identifier=NSUserInterfaceItemIdentifier(key);i.representedObject=value;i.state=checked ? .on:.off;m.addItem(i);return i
    }
    var menuOpen=false,menuClosed=Date.distantPast
    var header:NSMenuItem?,lowRow:NSMenuItem?,appsRow:NSMenuItem?
    func menuWillOpen(_ m:NSMenu){if m===menu {menuOpen=true;log("menu opened")}}
    func menuDidClose(_ m:NSMenu){if m===menu {menuOpen=false;menuClosed=Date();log("menu closed")};light(m,nil)}
    func menu(_ m:NSMenu,willHighlight item:NSMenuItem?){light(m,item)}
    func isOn(_ key:String,_ value:Any?)->Bool {
        switch key {
        case "mode","dim":return prefs.integer(forKey:key)==value as? Int
        case "manage","sync","lpm":return prefs.bool(forKey:key)
        case "app":return full.contains(value as? String ?? "")
        case "login":return fm.fileExists(atPath:agent.path)
        default:return false
        }
    }
    // Every row that changes a setting keeps the menu open. Only Quit and the helper rows, which open a window, close it.
    func stay(_ m:NSMenu){
        for i in m.items {
            if let sub=i.submenu {sub.delegate=lights;stay(sub)}
            else if let k=i.identifier?.rawValue,!k.isEmpty,!["quit","install","remove"].contains(k) {i.view=StayRow(i)}
        }
    }
    var headerTitle:String {running ? "Motion Saver   •   Active":(mode==0 ? "Motion Saver   •   Off":"Motion Saver   •   Standby")}
    var lowTitle:String {
        let hz=String(internalScreen()?.maximumFramesPerSecond ?? 120)
        if ProcessInfo.processInfo.isLowPowerModeEnabled {return helperStatus()>=2 ? "Low Power Mode on   ·   Up to "+hz+" Hz":"Low Power Mode on   ·   Limited to 60 Hz"}
        return "Built-in display   ·   Up to "+hz+" Hz"
    }
    var appsTitle:String {full.isEmpty ? "Full Power Apps":"Full Power Apps   ·   \(full.count)"}
    // Updates the open menu in place, so it neither closes nor jumps.
    func refreshMenu(){
        guard menuOpen else{return}
        header?.title=headerTitle;lowRow?.title=lowTitle;appsRow?.title=appsTitle
        func walk(_ m:NSMenu){for i in m.items {
            if let sub=i.submenu {walk(sub)}
            else if let v=i.view as? StayRow {i.state=isOn(i.identifier?.rawValue ?? "",i.representedObject) ? .on:.off;v.refresh()}
        }}
        walk(menu)
    }
    func menuNeedsUpdate(_ menu:NSMenu){
        update()
        menu.removeAllItems()
        let top=NSMenuItem.sectionHeader(title:headerTitle);menu.addItem(top);header=top
        var power=battery ? "Battery":"Power adapter"
        if battery,let w=watts() {
            power+=String(format:"   ·   %.1f W",w)
            let left=IOPSGetTimeRemainingEstimate()
            if left>0 {power+=String(format:"   ·   %d:%02d left",Int(left)/3600,Int(left)/60%60)}
        }
        row(menu,power)
        lowRow=internalScreen()==nil && !ProcessInfo.processInfo.isLowPowerModeEnabled ? nil:row(menu,lowTitle)
        if !powerNow.isEmpty {row(menu,"Full power now   ·   "+powerNow)}
        let holders=(dry ? [:]:awake()).filter{!screenTypes.isDisjoint(with:$0.value)}.keys.compactMap{NSRunningApplication(processIdentifier:$0)?.localizedName}.sorted()
        if battery && !holders.isEmpty {
            let i=row(menu,"Screen kept on by "+holders.joined(separator:", "))
            i.image=NSImage(systemSymbolName:"exclamationmark.triangle.fill",accessibilityDescription:"Warning")?.withSymbolConfiguration(.init(paletteColors:[.systemOrange]))
        }
        if !warning.isEmpty {row(menu,warning)}
        menu.addItem(.separator())
        for (k,label) in ["Off","On Battery Only","Always On"].enumerated(){row(menu,label,"mode",k,mode==k)}
        menu.addItem(.separator())
        let levels=NSMenu()
        for x in [0,8,12,20,30]{row(levels,x==0 ? "No Dimming":"Reduce by \(x)%","dim",x,x==prefs.integer(forKey:"dim"))}
        row(menu,"Display Dimming").submenu=levels
        if helperInstalled {row(menu,"Low Power Mode at 120 Hz","lpm",nil,prefs.bool(forKey:"lpm"))}
        if !helperInstalled {row(menu,"Install 120 Hz Helper…","install")} else if !dry && helperOutdated {row(menu,"Update 120 Hz Helper…","install")}
        row(menu,"Slow Background Apps","manage",nil,prefs.bool(forKey:"manage"))
        row(menu,"Slow Photo Analysis and Suggestions","sync",nil,prefs.bool(forKey:"sync"))
        let apps=NSMenu()
        apps.addItem(.sectionHeader(title:"Full power, never slowed"))
        let ids=full
        // Every open app, plus chosen ones that are closed, so a choice can always be undone.
        var listed=[String:(String,NSImage?)]()
        for a in ws.runningApplications where a.activationPolicy == .regular {
            guard let id=a.bundleIdentifier,eligible(a) || (alwaysFull.contains(id) && !["com.apple.finder","local.wehbe.MotionSaver","com.apple.loginwindow"].contains(id)) else{continue}
            listed[id]=(a.localizedName ?? id,a.icon)
        }
        for id in ids where listed[id]==nil {
            let url=ws.urlForApplication(withBundleIdentifier:id)
            listed[id]=(url.map{fm.displayName(atPath:$0.path)} ?? id,url.map{ws.icon(forFile:$0.path)})
        }
        for (id,(name,icon)) in listed.sorted(by:{$0.value.0.localizedCaseInsensitiveCompare($1.value.0) == .orderedAscending}) {
            let item=row(apps,name,"app",id,ids.contains(id))
            item.image=icon?.copy() as? NSImage;item.image?.size=NSSize(width:16,height:16)
        }
        apps.addItem(.separator());row(apps,"Clear All","defaults")
        appsRow=row(menu,appsTitle);appsRow?.submenu=apps
        if !state.tasks.isEmpty {let list=NSMenu();for (name,tasks) in Dictionary(grouping:state.tasks,by:{$0.label}).sorted(by:{$0.key<$1.key}) {row(list,"\(name)   ·   \(tasks.count)")};row(menu,"Slowed Now   ·   "+String(list.items.count)).submenu=list}
        if !spared.isEmpty {let list=NSMenu();for (name,why) in spared.sorted(by:{$0.key<$1.key}) {row(list,name+"   ·   "+why)};row(menu,"Left Alone Now   ·   "+String(spared.count)).submenu=list}
        menu.addItem(.separator())
        row(menu,"Open at Login","login",nil,fm.fileExists(atPath:agent.path))
        if helperInstalled {row(menu,"Remove 120 Hz Helper…","remove")}
        row(menu,"Quit and Restore","quit").keyEquivalent="q"
        stay(menu)
    }
    @objc func choose(_ i:NSMenuItem){
        guard let key=i.identifier?.rawValue else{return}
        switch key{
        case "mode","dim":prefs.set(i.representedObject,forKey:key)
        case "manage","sync","lpm":prefs.set(!prefs.bool(forKey:key),forKey:key)
        case "app":
            if let id=i.representedObject as? String{prefs.set(Array(full.symmetricDifference([id])).sorted(),forKey:"full")}
        case "defaults":prefs.removeObject(forKey:"full")
        case "quit":NSApp.terminate(nil);return
        case "install":log("choice install helper");installHelper();return
        case "remove":
            log("choice remove helper")
            if say("Remove the 120 Hz helper?","Low Power Mode turns off. Motion Saver keeps dimming the screen and slowing background apps, and you can install the helper again any time.",["Remove…","Cancel"]) {runAsAdmin("uninstall.sh","Motion Saver needs your password to remove its helper.","Helper removed")}
            return
        case "login":
            do{
                if fm.fileExists(atPath:agent.path){try fm.removeItem(at:agent)}
                else{
                    let info:[String:Any]=["Label":"local.wehbe.MotionSaver","ProgramArguments":["/usr/bin/open","-g",Bundle.main.bundlePath],"RunAtLoad":true]
                    try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:agent,options:.atomic)
                }
            }catch{NSAlert(error:error).runModal()}
        default:break
        }
        log("choice "+key+" "+(i.representedObject.map{String(describing:$0)} ?? ""))
        update()
    }
}
if CommandLine.arguments.contains("--quit-running"){
    NSRunningApplication.runningApplications(withBundleIdentifier:"local.wehbe.MotionSaver").filter{$0.processIdentifier != getpid()}.forEach{$0.terminate()}
    exit(0)
}
if let k=CommandLine.arguments.firstIndex(of:"--press"){
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.wehbe.MotionSaver.press"),object:CommandLine.arguments.count>k+1 ? CommandLine.arguments[k+1]:"",userInfo:nil,deliverImmediately:true)
    exit(0)
}
if CommandLine.arguments.contains("--test"){
    precondition(active(1,true) && !active(1,false) && !active(0,true) && active(2,false))
    precondition(wanted(0,true)==1 && wanted(1,true)==2 && wanted(2,true)==3 && wanted(2,false)==1)
    precondition(desired(0.1,12)==0.1 && abs(desired(0.5,12)-0.44)<0.001)
    let p=Process();p.executableURL=URL(fileURLWithPath:"/bin/sleep");p.arguments=["3"];try p.run();usleep(150000)
    let t=Target(p.processIdentifier,"Test")!
    let start=t.priority
    guard t.apply(true),t.priority==4,t.apply(false),t.priority==start else{fatalError("Priority test failed")}
    print("Modes, dimming and process restoration passed",start,t.priority)
    precondition(cpuSeconds(getpid())>0)
    p.terminate()
    precondition(owner(getpid())>0 && !owner(getpid()).description.isEmpty)
    print("audio pids",audioPids().sorted(),"sync helpers",syncTargets().map{$0.pid},"watts",watts() ?? -1)
    for a in ws.runningApplications where eligible(a){print(a.localizedName ?? "",candidates(a).map{$0.pid})}
    exit(0)
}
// Opens the real menu fully transparent, clicks rows in it with real mouse events, and checks that it stays open and the ticks change.
if dry {
    prefs.removePersistentDomain(forName:"local.wehbe.MotionSaver.menutest")
    let app=NSApplication.shared;_=app.setActivationPolicy(.accessory)
    let t=Saver();t.menu.delegate=t;t.battery=true;t.running=true
    var failed=false
    func check(_ what:String,_ ok:Bool){print(ok ? "ok  ":"FAIL",what);if !ok {failed=true}}
    func hide(){for w in app.windows where w.level.rawValue>=NSWindow.Level.popUpMenu.rawValue || String(describing:type(of:w)).contains("Menu") {w.alphaValue=0;w.ignoresMouseEvents=true}}
    func shot(_ v:NSView,_ name:String){
        guard CommandLine.arguments.count>2,let root=v.window?.contentView,let b=root.bitmapImageRepForCachingDisplay(in:root.bounds) else{return}
        root.cacheDisplay(in:root.bounds,to:b);try? b.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:CommandLine.arguments[2]+"/"+name+".png"))
    }
    func click(_ v:StayRow){
        guard let w=v.window else{check("row is on a window: "+v.item.title,false);return}
        let at=v.convert(NSPoint(x:v.bounds.midX,y:v.bounds.midY),to:nil)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            if let e=NSEvent.mouseEvent(with:type,location:at,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) {NSApp.postEvent(e,atStart:false)}
        }
    }
    func item(_ key:String,_ value:Int)->StayRow? {
        func find(_ m:NSMenu)->StayRow? {for i in m.items {if let sub=i.submenu {if let f=find(sub){return f}} else if i.identifier?.rawValue==key,i.representedObject as? Int==value || value<0 {return i.view as? StayRow}};return nil}
        return find(t.menu)
    }
    var step=0
    let timer=Timer(timeInterval:0.12,repeats:true){timer in
        hide();step+=1
        switch step {
        case 2:
            check("menu is open",t.menuOpen)
            if let v=item("mode",1) {shot(v,"menu")}
        case 3:
            if CommandLine.arguments.contains("control"),let v=item("mode",2) {
                let normal=NSMenuItem(title:v.item.title,action:v.item.action,keyEquivalent:"");normal.target=v.item.target;normal.identifier=v.item.identifier;normal.representedObject=2
                let w=v.window!,at=v.convert(NSPoint(x:v.bounds.midX,y:v.bounds.midY),to:nil),k=t.menu.index(of:v.item)
                t.menu.removeItem(at:k);t.menu.insertItem(normal,at:k)
                for type in [NSEvent.EventType.mouseMoved,.leftMouseDown,.leftMouseUp] {if let e=NSEvent.mouseEvent(with:type,location:at,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) {NSApp.postEvent(e,atStart:false)}}
            } else {item("mode",2).map(click)}
        case 4:
            check("still open after choosing Always On",t.menuOpen)
            check("Always On ticked, On Battery Only not",item("mode",2)?.item.state == .on && item("mode",1)?.item.state == .off && prefs.integer(forKey:"mode")==2)
            item("manage",-1).map(click)
        case 5:
            check("still open after Slow Background Apps",t.menuOpen && item("manage",-1)?.item.state == .off)
            item("manage",-1).map(click)
        case 6:
            check("ticked again on a second click",t.menuOpen && item("manage",-1)?.item.state == .on)
            for type in [NSEvent.EventType.keyDown,.keyUp] {if let e=NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:item("mode",2)?.window?.windowNumber ?? 0,context:nil,characters:"\u{F701}",charactersIgnoringModifiers:"\u{F701}",isARepeat:false,keyCode:125) {NSApp.postEvent(e,atStart:false)}}
        case 7:
            let lit=t.menu.items.compactMap{$0.view as? StayRow}.filter{!$0.glow.isHidden}.map{$0.item.title}
            check("arrow key lights exactly the row macOS highlights ("+lit.joined(separator:",")+")",lit.count==1 && lit.first==t.menu.highlightedItem?.title)
            if let v=item("mode",2) {shot(v,"menu-after")}
            // macOS reports a Low Power Mode change on a background thread. Drawing the menu from there crashed 1.5.1.
            t.header?.title="stale"
            DispatchQueue.global().async{t.update()}
        case 9:
            check("a change reported on a background thread updates the open menu",t.menuOpen && t.header?.title==t.headerTitle)
            t.menu.cancelTrackingWithoutAnimation();timer.invalidate()
        default:break
        }
    }
    RunLoop.main.add(timer,forMode:.common)
    let watcher=DispatchSource.makeTimerSource(queue:.global());watcher.schedule(deadline:.now()+5);watcher.setEventHandler{print("FAIL timed out");exit(1)};watcher.resume()
    NotificationCenter.default.addObserver(forName:NSWindow.didUpdateNotification,object:nil,queue:nil){_ in hide()}
    let s=NSScreen.main!.visibleFrame
    t.menu.popUp(positioning:nil,at:NSPoint(x:s.minX+4,y:s.maxY-4),in:nil)
    // Submenu rows, checked without opening the submenu: each must be a stay-open row and toggle its app.
    if let apps=t.appsRow?.submenu?.items.compactMap({$0.view as? StayRow}).first(where:{$0.item.identifier?.rawValue=="app"}) {
        t.menuOpen=true;apps.fire();let on=apps.item.state == .on,title=t.appsRow?.title ?? "";apps.fire()
        check("Full Power app toggles on and off in place ("+title+")",on && apps.item.state == .off)
    } else {check("Full Power Apps has rows",false)}
    if CommandLine.arguments.count>2,let sub=t.appsRow?.submenu {   // the submenu's own rows, drawn off screen
        let rows=sub.items.compactMap{$0.view as? StayRow},h=StayRow.height,box=NSView(frame:NSRect(x:0,y:0,width:260,height:h*CGFloat(rows.count)))
        for (k,v) in rows.enumerated() {v.item.view=nil;v.frame=NSRect(x:0,y:box.bounds.height-h*CGFloat(k+1),width:260,height:h);box.addSubview(v);v.refresh();if k==0 {v.glow.isHidden=false;v.label.textColor = .selectedMenuItemTextColor}}
        box.appearance=NSAppearance(named:.darkAqua);let w=NSWindow(contentRect:box.frame,styleMask:.borderless,backing:.buffered,defer:false);w.contentView=box;box.layoutSubtreeIfNeeded()
        if let b=box.bitmapImageRepForCachingDisplay(in:box.bounds) {box.cacheDisplay(in:box.bounds,to:b);try? b.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:CommandLine.arguments[2]+"/apps.png"))}
    }
    print("row height",StayRow.height,"menu width",t.menu.size.width)
    prefs.removePersistentDomain(forName:"local.wehbe.MotionSaver.menutest")
    exit(failed ? 1:0)
}
try fm.createDirectory(at:folder,withIntermediateDirectories:true)
let lockFD=open(folder.appendingPathComponent("active.lock").path,O_CREAT|O_RDWR,0o600)
if lockFD<0 || flock(lockFD,LOCK_EX|LOCK_NB) != 0 {
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.wehbe.MotionSaver.show"),object:nil,userInfo:nil,deliverImmediately:true)
    exit(0)
}
let app=NSApplication.shared
let delegate=Saver()
app.delegate=delegate
app.run()
