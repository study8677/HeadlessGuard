import Darwin
import Foundation

public struct ProcessCleaner: Sendable {
    private let snapshot: @Sendable () throws -> [SystemProcess]
    private let send: @Sendable (Int32, Int32) -> Bool
    private let detector: ProcessDetector

    public init(scanner: ProcessScanner = ProcessScanner(), detector: ProcessDetector = ProcessDetector()) {
        self.snapshot = { try scanner.snapshot() }
        self.send = { Darwin.kill($0, $1) == 0 }
        self.detector = detector
    }

    // Test seam: both operations must be supplied together.
    init(snapshot: @escaping @Sendable () throws -> [SystemProcess],
         send: @escaping @Sendable (Int32, Int32) -> Bool) {
        self.snapshot = snapshot
        self.send = send
        self.detector = ProcessDetector()
    }

    public func clean(
        _ requestedIncident: BrowserIncident,
        gracePeriod: TimeInterval = 1.5
    ) async throws -> CleanupResult {
        guard requestedIncident.isSafeToClean, getuid() == geteuid(), geteuid() != 0,
              gracePeriod.isFinite, (0...60).contains(gracePeriod) else {
            throw HeadlessGuardError.unsafeIncident("requires an eligible session, regular user and valid grace period")
        }

        try Task.checkCancellation()
        let fresh = try snapshot()
        guard let incident = detector.detect(in: fresh).first(where: {
            $0.id == requestedIncident.id && $0.isSafeToClean
        }), Self.matchesPreview(requestedIncident, incident) else {
            throw HeadlessGuardError.staleIncident
        }

        let targets = Set(incident.processes.map(\.pid))
        guard targets.isDisjoint(with: protectedPIDs(in: fresh)) else {
            throw HeadlessGuardError.unsafeIncident("the cleanup tree intersects Headless Guard itself")
        }

        let browsers = Set(incident.browserProcesses.map(\.pid))
        func rank(_ pid: Int32) -> Int {
            if pid == incident.rootProcess.pid { return 0 }
            return browsers.contains(pid) ? 1 : 2
        }
        let ordered = incident.processes.sorted {
            (rank($0.pid), $0.pid) < (rank($1.pid), $1.pid)
        }

        var termSent: [Int32] = []
        for process in ordered {
            try Task.checkCancellation()
            if send(process.pid, SIGTERM) { termSent.append(process.pid) }
        }

        try await Task.sleep(nanoseconds: UInt64(max(0.2, gracePeriod) * 1_000_000_000))
        let afterTerm = try snapshot()
        let protected = protectedPIDs(in: afterTerm)
        let current = Dictionary(grouping: afterTerm, by: \.pid)
        let elapsed = Date().timeIntervalSince(incident.observedAt ?? .distantPast)
        var forced: [Int32] = []
        for original in ordered where termSent.contains(original.pid) {
            try Task.checkCancellation()
            guard !protected.contains(original.pid),
                  let rows = current[original.pid], rows.count == 1,
                  let survivor = rows.first,
                  survivor.parentPID == original.parentPID || survivor.parentPID == 1,
                  Self.sameProcess(original, survivor, after: elapsed) else { continue }
            if send(original.pid, SIGKILL) { forced.append(original.pid) }
        }

        if !forced.isEmpty {
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        // A PID that is still present but no longer verifiable is unresolved.
        let final = try snapshot()
        let survivors = targets.intersection(final.map(\.pid)).sorted()
        return CleanupResult(
            incidentID: incident.id,
            terminatedPIDs: termSent.sorted(),
            forcedPIDs: forced.sorted(),
            survivingPIDs: survivors,
            estimatedFreedBytes: survivors.isEmpty && !termSent.isEmpty ? incident.residentBytes : 0
        )
    }

    static func matchesPreview(_ preview: BrowserIncident, _ fresh: BrowserIncident) -> Bool {
        guard let start = preview.observedAt, let end = fresh.observedAt,
              preview.id == fresh.id, preview.processes.count == fresh.processes.count else { return false }
        // Detector output is PID-sorted. Any change in membership invalidates consent.
        return zip(preview.processes, fresh.processes).allSatisfy { old, new in
            old.parentPID == new.parentPID && sameProcess(old, new, after: end.timeIntervalSince(start))
        }
    }

    static func sameProcess(_ old: SystemProcess, _ new: SystemProcess, after interval: TimeInterval) -> Bool {
        guard old.pid > 1, new.pid == old.pid, new.userID == old.userID,
              new.processGroupID == old.processGroupID, new.commandLine.utf8.elementsEqual(old.commandLine.utf8),
              old.elapsedSeconds >= 0, new.elapsedSeconds >= old.elapsedSeconds, interval >= 0 else { return false }
        // ps etime has whole-second resolution. This is not a kernel start token.
        return abs(Double(new.elapsedSeconds - old.elapsedSeconds) - interval) <= 2
    }

    private func protectedPIDs(in processes: [SystemProcess]) -> Set<Int32> {
        let rows = Dictionary(grouping: processes, by: \.pid)
        var result: Set<Int32> = [0, 1, getpid()]
        var current = getppid()
        while result.insert(current).inserted {
            guard let parent = rows[current]?.first else { break }
            current = parent.parentPID
        }
        return result
    }
}
