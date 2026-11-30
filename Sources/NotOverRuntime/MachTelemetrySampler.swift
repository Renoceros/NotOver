import Darwin
import Foundation
import NotOverModels

public struct MachTelemetrySampler: Sendable {
    private let numer: UInt64
    private let denom: UInt64

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.numer = UInt64(max(1, info.numer))
        self.denom = UInt64(max(1, info.denom))
    }

    public func sample(
        pid: pid_t,
        startedAt: ContinuousClock.Instant,
        previousPeakMb: Double
    ) -> ProcessTelemetrySnapshot? {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard status == 0 else {
            return nil
        }

        let footprintMb = Double(usage.ri_phys_footprint) / 1_048_576.0
        let peakMb = max(previousPeakMb, footprintMb)

        let userNs = (usage.ri_user_time &* numer) / denom
        let sysNs = (usage.ri_system_time &* numer) / denom

        let elapsed = startedAt.duration(to: ContinuousClock.now)
        let elapsedSeconds = Double(elapsed.components.seconds)
            + (Double(elapsed.components.attoseconds) / 1e18)

        return ProcessTelemetrySnapshot(
            pid: pid,
            elapsedSeconds: elapsedSeconds,
            physicalFootprintMb: footprintMb,
            peakPhysicalFootprintMb: peakMb,
            userCpuSeconds: Double(userNs) / 1_000_000_000.0,
            systemCpuSeconds: Double(sysNs) / 1_000_000_000.0
        )
    }
}
