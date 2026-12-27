# Safety model

Headless Guard observes by default. A score estimates how much a session resembles automation. It cannot establish that a job has finished. Check the root PID and the work it owns before stopping any session.

## Eligibility

The classifier considers browser executables, headless flags, profile conventions, debugging transports, launcher ancestry and process age. Scores below 60 are omitted. Scores from 60 to 79 are likely. A score of 80 or more is confirmed, but a confirmed session can still be marked **review only**. For scripts, use `isSafeToClean` to distinguish the two.

Cleanup requires all of the following.

- Every browser root has one explicit headless flag (`--headless`, `--headless=new` or `-headless`), one recognized Playwright, Puppeteer or Rod `--user-data-dir` path and one transport (`--remote-debugging-pipe` or `--remote-debugging-port=0`).
- The tree contains only same-user processes with PIDs above 1. A launcher must match a recognized dedicated command. Browsers must be the root or direct children of the root. Only recognized direct renderer, GPU and utility helpers are allowed beneath browsers.
- Cleanup runs as a regular user. Headless Guard and its ancestors must be outside the target set.

Unknown helpers, intermediary launchers, ambiguous paths or changing membership can leave real automation in review mode or require a new preview. There is no broad process-name kill or profile deletion.

## Consent and signals

1. The dashboard freezes its target list when opening the confirmation dialog. CLI rescue previews the sessions from that invocation. A separate dry run cannot authorize a later invocation.
2. Before each cleanup the cleaner scans again. The incident must still qualify and all members must match the preview by PID, parent, user, process group, full command and elapsed-time progression.
3. The cleaner sends `SIGTERM` to the root, then browsers, then helpers. It waits 1.5 seconds by default.
4. It checks another snapshot before sending `SIGKILL`. Only targets that accepted `SIGTERM`, still match and have the original parent or PID 1 can be escalated. Protected PIDs are recalculated.
5. The final result reports any target PID still present as unresolved. A changed identity can therefore produce a warning. Memory estimates use RSS and may count shared memory more than once.
6. The dashboard refreshes. CLI rescue also checks for new eligible sessions after two seconds.

The system process table changes concurrently. The text from `ps` loses argument boundaries. A profile name is a convention, and process age has whole-second resolution. The two-second tolerance and repeated checks reduce uncertainty, but neither PID reuse nor a change between observation and signal delivery can be ruled out. The application and separate CLI invocations do not share a lock.

## Automatic cleanup

The opt-in policy requires a root adopted by PID 1. The root and every browser must meet the chosen age threshold, which defaults to 120 minutes. The CLI minimum is 15 minutes. A long-running background job can satisfy these checks while still doing useful work. Leave automation disabled on machines where this would cause data loss.

## False positives

Disable automatic cleanup and preserve redacted evidence. Report unintended termination or sensitive data exposure [privately](../SECURITY.md#report-a-vulnerability). Use the public false-positive form only for nonsensitive classification mistakes.
