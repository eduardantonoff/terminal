import Foundation
import Darwin

struct SystemStats {
    private var previous: host_cpu_load_info_data_t?
    private(set) var cpu: Double?
    private(set) var ram: Double?
    private(set) var diskFree: Double?

    // Share one tick delta across windows. Keep volume queries off the UI thread.
    private static let queue = DispatchQueue(label: "phoshor.local-meters", qos: .utility)
    private static var shared = SystemStats()
    private static var sampledAt = -Double.infinity
    private var diskSampledAt = -Double.infinity

    static func request(_ completion: @escaping (SystemStats) -> Void) {
        queue.async {
            let now = ProcessInfo.processInfo.systemUptime
            if now - sampledAt >= 0.8 {
                shared.sample(at: now)
                sampledAt = now
            }
            let result = shared
            DispatchQueue.main.async { completion(result) }
        }
    }

    private mutating func sample(at now: Double) {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: load) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        cpu = nil
        if result == KERN_SUCCESS {
            if let old = previous?.cpu_ticks {
                let ticks = load.cpu_ticks
                let busy = Double(ticks.0 &- old.0) + Double(ticks.1 &- old.1) + Double(ticks.3 &- old.3)
                let total = busy + Double(ticks.2 &- old.2)
                if total > 0 { cpu = busy / total }
            }
            previous = load
        }

        var vm = vm_statistics64_data_t()
        count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        ram = nil
        if status == KERN_SUCCESS {
            let apps = max(0, Double(vm.internal_page_count) - Double(vm.purgeable_count))
            let used = apps + Double(vm.wire_count) + Double(vm.compressor_page_count)
            ram = min(1, used * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory))
        }

        guard now - diskSampledAt >= 5 else { return }
        diskSampledAt = now
        let volume = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(
            forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        if let free = volume?.volumeAvailableCapacity, let total = volume?.volumeTotalCapacity, total > 0 {
            diskFree = min(1, max(0, Double(free) / Double(total)))
        } else {
            diskFree = nil
        }
    }
}
