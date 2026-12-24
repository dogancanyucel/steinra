import Darwin

/// How much of a program's memory macOS has taken out of its hands: compressed in memory, or in swap on the disk (T293). macOS does not say which of the two a page is in.
public enum SwapProbe {
    /// By pid, of his own processes; one that has ended or that macOS does not tell of is left out. The task's name port is enough for it, so no password and no permission: 354
    /// processes in 1 ms, the numbers `top` prints as CMPRS (2026-12-24).
    public static func squeezed(_ pids: [Int32]) -> [Int32: UInt64] {
        var out: [Int32: UInt64] = [:]
        for pid in pids {
            var task = mach_port_name_t(MACH_PORT_NULL)
            guard task_name_for_pid(mach_task_self_, pid, &task) == KERN_SUCCESS else { continue }
            var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let answer = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count) }
            }
            mach_port_deallocate(mach_task_self_, task)
            if answer == KERN_SUCCESS { out[pid] = info.compressed }
        }
        return out
    }
}
