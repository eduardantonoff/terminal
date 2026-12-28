import Foundation
import Darwin

struct CPUHistory {
    static let duration: TimeInterval = 60
    static let maxInterval: TimeInterval = 3
    private(set) var samples: [(time: TimeInterval, usage: Double)] = []
    private var asOf: TimeInterval = 0
    var current: Double? {
        guard let last = samples.last, asOf - last.time <= Self.maxInterval else { return nil }
        return last.usage
    }
    private var previous: (time: TimeInterval, load: host_cpu_load_info_data_t)?

    mutating func expire(at time: TimeInterval) {
        samples.removeAll { time - $0.time > Self.duration }
        if let previous, time - previous.time > Self.maxInterval { self.previous = nil }
        asOf = time
    }

    mutating func record(_ load: host_cpu_load_info_data_t?, at time: TimeInterval) {
        expire(at: time)
        // A missed read leaves the last valid counters available for a short delta.
        guard let load else { return }
        defer { previous = (time, load) }
        guard let old = previous?.load.cpu_ticks else { return }
        let ticks = load.cpu_ticks
        let busy = Double(ticks.0 &- old.0) + Double(ticks.1 &- old.1) + Double(ticks.3 &- old.3)
        let total = busy + Double(ticks.2 &- old.2)
        guard total > 0 else { return }
        samples.append((time, busy / total))
    }
}

// A single, lazy sampler keeps the trace independent of window visibility and volume queries.
private final class CPUSampler {
    static let shared = CPUSampler()
    private let queue = DispatchQueue(label: "lumen.cpu-history", qos: .utility)
    private let timer: DispatchSourceTimer
    private var history = CPUHistory()

    private init() {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
    }

    func snapshot() -> CPUHistory {
        queue.sync {
            history.expire(at: meterTime())
            return history
        }
    }

    private func sample() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: load) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        history.record(result == KERN_SUCCESS ? load : nil, at: meterTime())
    }
}

// Monotonic elapsed time on macOS includes sleep and ignores wall-clock corrections.
private func meterTime() -> TimeInterval {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
}

struct SystemStats {
    private(set) var history = CPUHistory()
    var cpu: Double? { history.current }
    private(set) var ramUsedBytes: UInt64?
    private(set) var diskFreeBytes: Int?

    private static let queue = DispatchQueue(label: "lumen.local-meters", qos: .utility)
    private static var shared = SystemStats()
    private var sampledAt = -Double.infinity
    private var diskSampledAt = -Double.infinity

    static func request(_ completion: @escaping (SystemStats) -> Void) {
        queue.async {
            let sampler = CPUSampler.shared
            let now = meterTime()
            if now - shared.sampledAt >= 0.8 { shared.sampleResources(at: now) }
            var result = shared
            result.history = sampler.snapshot()
            DispatchQueue.main.async { [result] in completion(result) }
        }
    }

    private mutating func sampleResources(at now: Double) {
        sampledAt = now
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        ramUsedBytes = nil
        if status == KERN_SUCCESS {
            let apps = vm.internal_page_count - min(vm.internal_page_count, vm.purgeable_count)
            let pages = UInt64(apps) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
            ramUsedBytes = min(pages * UInt64(vm_kernel_page_size), ProcessInfo.processInfo.physicalMemory)
        }

        guard now - diskSampledAt >= 5 else { return }
        diskSampledAt = now
        diskFreeBytes = try? FileManager.default.homeDirectoryForCurrentUser
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
    }
}
