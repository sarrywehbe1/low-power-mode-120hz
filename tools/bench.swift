// Fixed-time CPU (1 and 10 threads) and GPU load. Prints work done per second and this process's CPU watts.
import Foundation
import Metal
func joules() -> Double { var i = rusage_info_v6(); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }; return Double(i.ri_energy_nj) / 1e9 }
func cpu(_ n: Int, _ secs: Double) -> (Double, Double) {
  let e0 = joules(), t0 = Date(), end = t0.addingTimeInterval(secs), lock = NSLock(), g = DispatchGroup(); var total = 0.0
  for _ in 0..<n { g.enter(); let t = Thread { var x = 1.000001, k = 0.0
    while Date() < end { for _ in 0..<200_000 { x = x * 1.0000001 + 0.0000001; if x > 2 { x -= 1 } }; k += 0.2 }
    lock.lock(); total += x > 0 ? k : 0; lock.unlock(); g.leave() }; t.qualityOfService = .userInteractive; t.start() }
  g.wait(); let s = -t0.timeIntervalSinceNow; return (total / s, (joules() - e0) / s)
}
func gpu(_ secs: Double) -> Double {
  let d = MTLCreateSystemDefaultDevice()!, q = d.makeCommandQueue()!
  let src = "#include <metal_stdlib>\nusing namespace metal; kernel void k(device float *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { float x = i; for (int j = 0; j < 3000; j++) x = fma(x, 1.0001f, 0.5f); o[i] = x; }"
  let p = try! d.makeComputePipelineState(function: d.makeLibrary(source: src, options: nil).makeFunction(name: "k")!), n = 1 << 20, b = d.makeBuffer(length: n * 4)!
  let t0 = Date(); var k = 0.0
  while -t0.timeIntervalSinceNow < secs { let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(p); e.setBuffer(b, offset: 0, index: 0); e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1)); e.endEncoding(); c.commit(); c.waitUntilCompleted(); k += 1 }
  return k / -t0.timeIntervalSinceNow
}
if CommandLine.arguments.contains("quick") { let m = cpu(10, 2); print(String(format: "10 cores %5.0f (%4.1f W)", m.0, m.1)); exit(0) }
let a = cpu(1, 1.5), m = cpu(10, 2.5), g = gpu(1.5)
print(String(format: "1 core %6.0f (%4.1f W) | 10 cores %6.0f (%4.1f W) | GPU %6.1f", a.0, a.1, m.0, m.1, g))
