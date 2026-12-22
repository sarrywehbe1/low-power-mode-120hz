// Which of my processes burn CPU energy right now, and are they already on efficiency cores? usage: top-energy <seconds>
import AppKit
func usage(_ p: pid_t) -> rusage_info_v6? {
  var r = rusage_info_v6()
  let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V6, $0) } }
  return ok == 0 ? r : nil
}
func path(_ p: pid_t) -> String { var b = [CChar](repeating: 0, count: 4096); return proc_pidpath(p, &b, 4096) > 0 ? String(cString: b) : "?" }
func prio(_ p: pid_t) -> Int32 { var t = proc_taskinfo(); let s = Int32(MemoryLayout<proc_taskinfo>.size); return proc_pidinfo(p, PROC_PIDTASKINFO, 0, &t, s) == s ? t.pti_priority : -1 }
func pids() -> [pid_t] { var b = [pid_t](repeating: 0, count: 8192); let n = proc_listallpids(&b, 32768); return b.prefix(Int(n)).filter { $0 > 0 } }
let secs = Double(CommandLine.arguments.dropFirst().first ?? "15")!
var a = [pid_t: UInt64](); for p in pids() { if let u = usage(p) { a[p] = u.ri_energy_nj } }
Thread.sleep(forTimeInterval: secs)
var rows = [(Double, pid_t)]()
for p in pids() { if let u = usage(p) { let s = a[p] ?? 0; if u.ri_energy_nj > s { rows.append((Double(u.ri_energy_nj - s) / 1e9 / secs, p)) } } }
rows.sort { $0.0 > $1.0 }
print(String(format: "my processes total %.2f W, front: %@", rows.reduce(0) { $0 + $1.0 }, NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"))
for (w, p) in rows.prefix(24) where w > 0.002 {
  let s = path(p); let app = s.components(separatedBy: ".app/").first?.split(separator: "/").last ?? ""
  print(String(format: "%.3fW", w), prio(p) <= 4 ? "E-core" : "      ", p, app, "·", s.split(separator: "/").last ?? "")
}
