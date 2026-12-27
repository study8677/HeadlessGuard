import Darwin
import Foundation
import Testing
@testable import HeadlessGuardKit

@Suite("Cleanup boundaries")
struct CleanupTests {
    private let detector = ProcessDetector()
    private let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    private let flags = "--headless=new --remote-debugging-pipe --user-data-dir=/tmp/playwright_chromiumdev_profile-abc"
    private let root: Int32 = 2_000_000_000

    private func row(_ offset: Int32, parent: Int32 = 1, age: Int = 7200,
                     uid: UInt32 = getuid(), command: String? = nil) -> SystemProcess {
        SystemProcess(userID: uid, pid: root + offset, parentPID: parent, processGroupID: root,
                      state: "S", cpuPercent: 0, residentBytes: 1024, elapsedSeconds: age,
                      commandLine: command ?? "\(chrome) \(flags)")
    }

    private var launcher: SystemProcess { row(0, command: "/bin/node /example/cliDaemon.js private-label") }
    private var browser: SystemProcess { row(1, parent: root) }

    @Test func requiresIndependentEvidence() {
        for args in ["--headless --remote-debugging-pipe", "--headless --user-data-dir=/tmp/playwright_chromiumdev_profile-a",
                     "--remote-debugging-pipe --user-data-dir=/tmp/playwright_chromiumdev_profile-a",
                     "\(flags) --user-data-dir=/Users/example", "\(flags) --remote-debugging-port=9222",
                     flags.replacingOccurrences(of: "--headless=new", with: "--headless=false")] {
            let candidate = row(1, parent: root, command: "\(chrome) \(args)")
            #expect(!detector.hasStrongAutomationFingerprint(candidate))
            #expect(!detector.detect(in: [launcher, candidate]).contains(where: \.isSafeToClean))
        }
        #expect(!detector.isBrowserRoot(row(0, command: "/bin/sh -c \(chrome) \(flags)")))
    }

    @Test func mixedTreesStayReviewOnly() throws {
        for other in [row(2, parent: root, command: chrome),
                      row(2, parent: root, command: "/bin/node unrelated.js"),
                      row(2, parent: root, uid: getuid() &+ 1),
                      row(2, parent: root + 1, command: "/bin/unknown")] {
            let incident = try #require(detector.detect(in: [launcher, browser, other]).first)
            #expect(!incident.isSafeToClean)
        }
        #expect(detector.detect(in: [browser, browser]).isEmpty)
        let cycle = row(0, parent: root + 1, command: launcher.commandLine)
        #expect(!detector.detect(in: [cycle, browser]).contains(where: \.isSafeToClean))
    }

    @Test func ageAppliesToEveryBrowserAndLauncher() throws {
        let valid = try #require(detector.detect(in: [launcher, browser]).first)
        #expect(valid.isStaleOrphan(minimumMinutes: 120))
        #expect(!valid.isStaleOrphan(minimumMinutes: Int.max))
        #expect(!valid.isStaleOrphan(minimumMinutes: 14))
        let mixed = try #require(detector.detect(in: [launcher, browser, row(2, parent: root, age: 7199)]).first)
        #expect(!mixed.isStaleOrphan(minimumMinutes: 120))
        #expect(!ProcessCleaner.matchesPreview(valid, mixed))
        #expect(valid.source == "Playwright")
        #expect(!valid.reasons.contains { $0.detail.contains("private-label") })
    }

    @Test func reportRedactsAllCopiesOfProcessArguments() throws {
        let incident = try #require(detector.detect(in: [launcher, browser]).first)
        let report = try JSONEncoder().encode(incident.redactedForReport)
        let json = String(decoding: report, as: UTF8.self)
        #expect(!json.contains("private-label"))
        #expect(!json.contains("playwright_chromiumdev_profile"))
        let decoded = try JSONDecoder().decode(BrowserIncident.self, from: report)
        #expect(decoded.rootProcess.commandLine == "[redacted]")
        #expect(decoded.browserProcesses.allSatisfy { $0.commandLine == "[redacted]" })
        #expect(decoded.processes.allSatisfy { $0.commandLine == "[redacted]" })
        #expect(!ProcessCleaner.matchesPreview(decoded, incident))
    }

    @Test func identityIncludesCommandSuffixOwnerAndAge() {
        let prefix = String(repeating: "a", count: 600)
        let original = row(1, command: prefix)
        #expect(ProcessCleaner.sameProcess(original, row(1, age: 7202, command: prefix), after: 2))
        for changed in [row(1, command: prefix + "b"), row(1, uid: getuid() &+ 1, command: prefix),
                        row(1, age: 7199, command: prefix), row(1, age: 7230, command: prefix)] {
            #expect(!ProcessCleaner.sameProcess(original, changed, after: 1))
        }
    }

    @Test func stalePreviewSendsNothing() async throws {
        let original = try #require(detector.detect(in: [launcher, browser]).first)
        let mock = MockSystem([[launcher, browser, row(2, parent: root)]])
        do {
            _ = try await mock.cleaner.clean(original)
            Issue.record("Expected rejection")
        } catch HeadlessGuardError.staleIncident {
            #expect(mock.events.isEmpty)
        }
    }

    @Test func rejectedTermIsNeverEscalatedOrCounted() async throws {
        let original = try #require(detector.detect(in: [launcher, browser]).first)
        let rows = [launcher, browser]
        let mock = MockSystem([rows, rows, rows], acceptsSignals: false)
        let result = try await mock.cleaner.clean(original, gracePeriod: 0)
        #expect(mock.events == [[root, SIGTERM], [root + 1, SIGTERM]])
        #expect(result.terminatedPIDs.isEmpty)
        #expect(result.forcedPIDs.isEmpty)
        #expect(!result.succeeded)
        #expect(result.estimatedFreedBytes == 0)
    }

    @Test func gracefulExitRequiresNoEscalation() async throws {
        let original = try #require(detector.detect(in: [launcher, browser]).first)
        let unrelated = row(3, command: "/bin/other")
        let mock = MockSystem([[launcher, browser], [unrelated], [unrelated]])
        let result = try await mock.cleaner.clean(original, gracePeriod: 0)
        #expect(mock.events == [[root, SIGTERM], [root + 1, SIGTERM]])
        #expect(result.succeeded)
        #expect(result.estimatedFreedBytes == 2048)
    }

    @Test func escalatesOnlyUnchangedSurvivors() async throws {
        let original = try #require(detector.detect(in: [launcher, browser]).first)
        let changed = row(0, command: "/bin/other")
        let mock = MockSystem([[launcher, browser], [changed, browser], [changed]])
        let result = try await mock.cleaner.clean(original, gracePeriod: 0)
        #expect(mock.events == [[root, SIGTERM], [root + 1, SIGTERM], [root + 1, SIGKILL]])
        #expect(result.forcedPIDs == [root + 1])
        #expect(result.survivingPIDs == [root])
        #expect(result.estimatedFreedBytes == 0)
    }
}

// All mutable test state is accessed under the same lock.
private final class MockSystem: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [[SystemProcess]]
    private var calls: [[Int32]] = []
    var events: [[Int32]] { lock.withLock { calls } }

    private let acceptsSignals: Bool

    init(_ snapshots: [[SystemProcess]], acceptsSignals: Bool = true) {
        self.snapshots = snapshots
        self.acceptsSignals = acceptsSignals
    }

    var cleaner: ProcessCleaner {
        ProcessCleaner(snapshot: {
            try self.lock.withLock {
                guard !self.snapshots.isEmpty else { throw HeadlessGuardError.processListingFailed("unexpected scan") }
                return self.snapshots.removeFirst()
            }
        }, send: { pid, signal in
            self.lock.withLock { self.calls.append([pid, signal]) }
            return self.acceptsSignals
        })
    }
}
