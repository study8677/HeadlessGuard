import Foundation

public struct ProcessSnapshotParser: Sendable {
    public init() {}

    public func parse(_ output: String) -> [SystemProcess] {
        output.split(whereSeparator: \.isNewline).compactMap { parseLine(String($0)) }
    }

    public func parseLine(_ line: String) -> SystemProcess? {
        let fields = line.split(maxSplits: 8, whereSeparator: \.isWhitespace)
        guard fields.count == 9,
              let userID = UInt32(fields[0]),
              let pid = Int32(fields[1]), pid >= 0,
              let parentPID = Int32(fields[2]), parentPID >= 0,
              let processGroupID = Int32(fields[3]), processGroupID >= 0,
              let cpu = Double(fields[5]), cpu.isFinite, cpu >= 0,
              let rssKB = UInt64(fields[6]), rssKB <= UInt64.max / 1_024,
              let elapsed = Self.elapsedSeconds(String(fields[7])) else {
            return nil
        }

        let command = fields[8].drop(while: \.isWhitespace)
        guard !command.isEmpty else { return nil }
        return SystemProcess(
            userID: userID, pid: pid, parentPID: parentPID, processGroupID: processGroupID,
            state: String(fields[4]), cpuPercent: cpu, residentBytes: rssKB * 1_024,
            elapsedSeconds: elapsed, commandLine: String(command)
        )
    }

    public static func parseElapsed(_ value: String) -> Int {
        elapsedSeconds(value) ?? 0
    }

    private static func elapsedSeconds(_ value: String) -> Int? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let clock = parts.last else { return nil }
        let fields = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count), parts.count == 1 || fields.count == 3 else { return nil }

        func number(_ field: Substring) -> Int? {
            guard field.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(field)
        }

        var total = 0
        if parts.count == 2 {
            guard let days = number(parts[0]) else { return nil }
            total = days
        }
        for (index, field) in fields.enumerated() {
            let radix = parts.count == 2 && index == 0 ? 24 : 60
            guard let n = number(field), (index == 0 && parts.count == 1) || n < radix,
                  total <= (Int.max - n) / radix else { return nil }
            total = total * radix + n
        }
        return total
    }

    // A partial tree cannot establish whether all of its members are eligible.
    func completeSnapshot(_ output: String) throws -> [SystemProcess] {
        let lines = output.split(whereSeparator: \.isNewline)
        let rows = lines.compactMap { parseLine(String($0)) }
        guard !rows.isEmpty, rows.count == lines.count, Set(rows.map(\.pid)).count == rows.count else {
            throw HeadlessGuardError.processListingFailed("incomplete or ambiguous ps output")
        }
        return rows
    }
}

public struct ProcessScanner: Sendable {
    public init() {}

    public func snapshot() throws -> [SystemProcess] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axww", "-o", "uid=,pid=,ppid=,pgid=,state=,%cpu=,rss=,etime=,command="]
        process.environment = ["LC_ALL": "C"]

        let output = Pipe()
        process.standardOutput = output
        // Never wait on two bounded pipes in sequence or expose raw diagnostics.
        process.standardError = FileHandle.nullDevice
        defer { try? output.fileHandleForReading.close() }
        do {
            try process.run()
        } catch {
            throw HeadlessGuardError.processListingFailed(error.localizedDescription)
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw HeadlessGuardError.processListingFailed("ps exited with \(process.terminationStatus)")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw HeadlessGuardError.processListingFailed("invalid UTF-8 output")
        }
        return try ProcessSnapshotParser().completeSnapshot(text)
    }
}
