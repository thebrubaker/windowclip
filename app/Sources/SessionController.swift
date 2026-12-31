// SessionController — the flow itself.
//
//   idle ──⌥⌘R──▶ picking ──pick──▶ countdown 3·2·1 ──▶ recording ──stop──▶ saved ──▶ idle
//                    │                    │                  │
//                   esc                  esc               esc / ⌥⌘R / Stop
//                    ▼                    ▼                  ▼
//                   idle              idle (nothing        finalize, then saved
//                                      written)
//
// Esc is hijacked only for the span of the arrows above that have a pill on
// screen — registered when the countdown starts, unregistered when the session
// ends, in every exit path including failure.

import AppKit
import Foundation

/// Reveal in Finder rather than open: the point of a recording is usually to drag
/// it somewhere, and Finder-with-the-file-selected is that landing.
///
/// Top-level (not a method) so the debug path exercises the SHIPPING call rather
/// than a copy of it.
@MainActor
func revealInFinder(_ url: URL) {
    guard FileManager.default.fileExists(atPath: url.path) else {
        note("reveal: \(url.path) is gone")
        NSSound.beep()
        return
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
    note("revealed \(url.lastPathComponent) in Finder")
}

/// Who asked for this recording. Drives the pill's treatment: an agent-initiated
/// session has to be obviously distinguishable from one the user started, because
/// "I can see it happening" is the whole basis for ever letting an agent start one.
enum SessionSource: Equatable {
    case human
    case agent(label: String)

    var isAgent: Bool { self != .human }
    var label: String? {
        if case let .agent(label) = self { return label }
        return nil
    }
}

/// Everything a caller may choose about one take. Assigned whole at every
/// countdown, so nothing one session asked for can reach the next.
struct SessionRequest {
    var source: SessionSource = .human
    var output: URL?
    var background: Background?
    /// Started by ⌘⇧;: no countdown, and the after-stop step runs once it's saved.
    var quick: Bool = false
    /// The quick take's after-stop command, read from the settings when it started.
    var afterStopCommand: String?
    /// A screen take's longer side in pixels; nil is the display's own size.
    var maxSide: Int?
    /// Write the cursor and clicks beside the video (`<stem>.events.jsonl`). Quick takes only.
    var events: Bool = false
    /// Paste the after-stop text into the app in front. Quick takes only.
    var paste: Bool = false
    /// Nil: the recorder's own encoding. Quick takes only.
    var encoding: TakeEncoding?

    static let human = SessionRequest()
}

/// Where a take's output and background come from. The one resolver: the take
/// itself and every report of what the next take will do go through it.
struct TakePlan {
    enum Origin: String { case request, `default`, saved, quick }

    var output: URL
    var outputFrom: Origin
    /// Nil for a screen take, or when there is no background at all.
    var background: Background?
    var backgroundFrom: Origin?

    @MainActor static func resolve(request: SessionRequest, isDisplay: Bool) -> TakePlan {
        let output = request.output ?? Recorder.defaultOutputURL()
        let outputFrom: Origin = request.output == nil ? .default : request.quick ? .quick : .request
        guard !isDisplay else { return TakePlan(output: output, outputFrom: outputFrom) }
        let background = request.background ?? Backgrounds.shared.current
        let from: Origin = request.background != nil ? .request : (background?.isDefault ?? true) ? .default : .saved
        return TakePlan(output: output, outputFrom: outputFrom, background: background, backgroundFrom: from)
    }

    var payload: [String: Any] {
        var p: [String: Any] = ["output": output.path, "outputFrom": outputFrom.rawValue]
        if let backgroundFrom {
            p["background"] = background?.id ?? "<mesh gradient>"
            p["backgroundFrom"] = backgroundFrom.rawValue
        } else {
            p["background"] = "none"
        }
        return p
    }
}

/// Where a quick take's voice comes from, when remote voice is configured.
enum QuickVoice: Equatable {
    case remote(source: String, from: String)
    case local(reason: String)

    var streamSource: String? {
        if case let .remote(source, _) = self { return source }
        return nil
    }

    var logField: String {
        switch self {
        case let .remote(_, from): return " voice=remote (from: \(from))"
        case let .local(reason): return " voice=local (\(reason))"
        }
    }
}

/// Remote voice for quick takes. Nil on the session: no receiver, and every take is today's.
@MainActor protocol QuickVoiceRoute: AnyObject {
    /// Before the recorder spawns.
    func beginQuickTake(_ take: Int) -> QuickVoice
    /// Once that recorder has exited, or the take never started.
    func endQuickTake(_ take: Int)
}

/// What a control-surface caller learns about the session it asked for.
struct SessionResult {
    var ok: Bool
    var state: String
    var output: URL?
    var duration: TimeInterval = 0
    var cancelled: Bool = false
    var error: String?
}

@MainActor
final class SessionController {
    enum Phase {
        case idle
        case picking
        case countdown
        case recording
        case saved
    }

    private(set) var phase: Phase = .idle {
        didSet {
            guard phase != oldValue else { return }
            Log.write("session", "take \(takeNumber): \(describe(oldValue)) → \(describe(phase))")
            publishState()
            onPhaseChange?(phase)
        }
    }

    /// Observation hook. Used by the end-to-end debug harness to drive the REAL
    /// state machine rather than a parallel test-only copy of it.
    var onPhaseChange: ((Phase) -> Void)?

    /// Asked before choosing starts. False when this app may not record the screen, and
    /// whoever answers shows the way to fix it.
    var canRecordScreen: () -> Bool = { true }

    /// Given each window a person picks. Moves nothing until the app installs it.
    var bringForward: (CapturableWindow) -> Void = { _ in }
    /// The take whose window couldn't be brought forward.
    private var takeLeftBehind: Int?

    private let picker = PickerController()
    private let pill: PillController
    private let recorder = Recorder()

    private var target: CaptureTarget?
    private var countdownRemaining = 0
    private var timer: Timer?
    private var savedDismissWork: DispatchWorkItem?
    /// Where the warming recorder was told to write. Chosen at countdown time,
    /// because the recorder now spawns then.
    private var preparedOutput: URL?
    /// The countdown finished before the recorder could arm; the take starts the
    /// moment it does.
    private var waitingForArm = false
    private var armTimeoutWork: DispatchWorkItem?

    private var request = SessionRequest.human
    var source: SessionSource { request.source }
    private var activeBackground: Background?
    private var takeNumber = 0

    /// Control-surface callers block on these. A `start` isn't answered until the
    /// countdown has actually elapsed, so the caller learns "recording" or
    /// "cancelled" — never an optimistic "started" the user then vetoed.
    private var startWaiter: ((SessionResult) -> Void)?
    private var stopWaiter: ((SessionResult) -> Void)?

    private let fullScreenClaimsEscape = false

    /// Mockup's 3·2·1.
    private let countdownSeconds = 3
    /// How long to hold after the countdown for capture to come up, before
    /// calling the session failed rather than leaving a pill up forever.
    private let armTimeout: TimeInterval = 15
    /// How long the "Saved" flash stays before fading.
    private let savedLinger: TimeInterval = 4

    /// Clipboard and sounds. Inert until the app installs `SessionEffects.live`.
    var effects = SessionEffects()
    /// Read at every ⌘⇧;, so a changed file applies to the next quick take.
    var quickSettings: () -> QuickRecordSettings = { QuickRecordSettings.load() }
    var quickDisplay: () -> CapturableDisplay? = { DisplayEnumerator.underPointer() }
    let afterStop = AfterStopRunner()
    var voiceRoute: QuickVoiceRoute?
    private var voiceTake: Int?
    /// Which mic the next take records. The app installs `mics.json`'s choice; the
    /// default is the system's input, so a probe or a Mac with no list is unchanged.
    var micChoice: () -> MicChoice = { .systemDefault }
    /// How long a refused quick take's "No mic" pill stays before it fades.
    private let noMicLinger: TimeInterval = 2.5
    /// The take whose after-stop step is still running; its pill must not fade.
    private var finishingTake: Int?
    /// The quick take whose Esc this session holds, while it records and while
    /// its after-stop step runs. Two presses within `doubleEscapeWindow` cancel it.
    private var quickEscapeTake: Int?
    private var escapePressedAt: Date?
    private var escapeDisarm: DispatchWorkItem?
    private let doubleEscapeWindow: TimeInterval = 1.5
    /// A quick take cancelled by a double Esc: it is saved as usual, then moved
    /// to the Trash, with no after-stop output, clipboard or recents entry.
    private var cancelledTake: Int?

    init(pill: PillController) {
        self.pill = pill
        self.pill.onStop = { [weak self] in self?.stop(reason: "pill") }
        self.pill.onReveal = { [weak self] url in self?.reveal(url) }
        self.pill.onHoverChanged = { [weak self] hovering in self?.savedHoverChanged(hovering) }
        self.pill.onLetGo = { [weak self] wasTaken in self?.savedLetGo(wasTaken) }
        picker.onPick = { [weak self] target in
            guard let self else { return }
            if case let .window(window) = target { bringForward(window) }
            beginCountdown(for: target, request: .human, from: picker.exit)
        }
        picker.onCancel = { [weak self] in self?.phase = .idle }
    }

    /// A picked window that is still behind others, which may record as a still.
    func stayedBehind(_ window: CapturableWindow) {
        guard phase == .countdown || phase == .recording, target == .window(window) else { return }
        takeLeftBehind = takeNumber
    }

    /// macOS's own prompt, once ever.
    private func askForAccessibility(_ tag: String, because trouble: String) {
        let ask = !effects.askedToPaste()
        Log.write(tag, "\(trouble): \(AppIdentity.current.name) doesn't have Accessibility"
            + " (System Settings › Privacy & Security › Accessibility)" + (ask ? "; asking macOS, this once" : ""))
        guard ask else { return }
        effects.markAskedToPaste()
        effects.askToPaste()
    }

    // MARK: - Entry points

    /// ⌥⌘R, or a click on the menu bar icon, which says where it is. One key for the
    /// whole flow: summon, or stop what's running.
    func toggle(icon: CGRect? = nil) {
        switch phase {
        case .idle:
            showPicker(icon: icon)
        case .picking:
            picker.close(cancelled: true)
            phase = .idle
        case .countdown:
            cancelCountdown(reason: "hotkey")
        case .recording:
            stop(reason: "hotkey")
        case .saved:
            // Don't make the user wait out the confirmation to start the next take.
            dismissSaved()
            showPicker(icon: icon)
        }
    }

    /// ⌘⇧;. Records the screen under the pointer at once, or stops what's running.
    /// Never reachable from the prod socket: a take with no countdown has no veto.
    func quickToggle() {
        switch phase {
        case .idle:
            startQuick()
        case .saved:
            dismissSaved()
            startQuick()
        case .picking:
            picker.close(cancelled: true)
            phase = .idle
            startQuick()
        case .countdown:
            cancelCountdown(reason: "quick hotkey")
        case .recording:
            stop(reason: "quick hotkey")
        }
    }

    /// Whether `quickToggle` would end a take rather than start one.
    var quickEndsTake: Bool { phase == .countdown || phase == .recording }

    private func startQuick() {
        guard let display = quickDisplay() else {
            note("quick record: no display to record")
            effects.play(.failed)
            return
        }
        let settings = quickSettings()
        let request = SessionRequest(source: .human, output: settings.outputURL(), quick: true,
                                     afterStopCommand: settings.command, maxSide: settings.maxSide, events: settings.events,
                                     paste: settings.paste, encoding: settings.encoding)
        beginCountdown(for: .display(display), request: request)
    }

    /// What choosing a target in the open picker does.
    func pick(_ target: CaptureTarget) -> Bool {
        guard phase == .picking else { return false }
        picker.close(cancelled: false)
        picker.onPick(target)
        return true
    }

    /// Esc, while a pill is up.
    func escape(via reason: String = "esc") {
        if let take = quickEscapeTake { return quickEscape(take: take, via: reason) }
        switch phase {
        case .countdown: cancelCountdown(reason: reason)
        case .recording: stop(reason: reason)
        default: break
        }
    }

    /// Enter the flow at the moment a window has been chosen — same path the
    /// picker takes, minus the picking. Used by the hotkey picker, the debug
    /// harness, and the control surface alike, so an agent-started session runs
    /// exactly the machinery a human-started one does.
    ///
    /// `completion` fires once the outcome is real: recording underway, or the
    /// user cancelled during the countdown.
    func start(
        target: CaptureTarget,
        source: SessionSource = .human,
        output: URL? = nil,
        background: Background? = nil,
        completion: ((SessionResult) -> Void)? = nil
    ) {
        guard phase == .idle else {
            // Never queue, never preempt — a live session belongs to whoever has
            // the pill, and silently taking it over would be exactly the sort of
            // thing the user must never have to worry about.
            completion?(SessionResult(
                ok: false, state: describe(phase),
                error: "busy"
            ))
            return
        }
        self.startWaiter = completion
        beginCountdown(for: target, request: SessionRequest(source: source, output: output, background: background))
    }

    /// Stop from outside (control surface / debug harness).
    func requestStop(completion: ((SessionResult) -> Void)? = nil) {
        guard phase == .countdown || phase == .recording else {
            completion?(SessionResult(ok: false, state: describe(phase), error: "not_recording"))
            return
        }
        if phase == .countdown {
            // Stopping during the countdown is a cancel: nothing has been written.
            stopWaiter = completion
            cancelCountdown(reason: "control stop")
            return
        }
        stopWaiter = completion
        stop(reason: "control stop")
    }

    /// Abort and leave nothing behind.
    func requestCancel(completion: ((SessionResult) -> Void)? = nil) {
        guard phase != .idle else {
            completion?(SessionResult(ok: false, state: "idle", error: "not_recording"))
            return
        }
        stopWaiter = completion
        Log.write("session", "take \(takeNumber): cancel requested (control cancel)")
        if phase == .recording {
            endSession()
        } else {
            cancelCountdown(reason: "control cancel")
        }
    }

    var outputURL: URL? { recorder.outputURL }

    /// Snapshot for the control surface's `status` command.
    func statusPayload() -> [String: Any] {
        var payload: [String: Any] = [
            "ok": true,
            "state": describe(phase),
            "source": source.isAgent ? "agent" : "human",
        ]
        if let label = source.label { payload["label"] = label }
        switch target {
        case let .window(window)?:
            payload["windowId"] = Int(window.id); payload["app"] = window.app
        case let .display(display)?:
            payload["displayId"] = Int(display.id); payload["display"] = display.name
        case nil:
            break
        }
        if let output = recorder.outputURL { payload["output"] = output.path }
        let live = phase == .countdown || phase == .recording
        let recordsBackground = !(live && target?.isDisplay == true)
        if recordsBackground, let background = (live ? activeBackground : nil) ?? Backgrounds.shared.current {
            payload["background"] = background.id
        }
        if phase == .recording { payload["elapsed"] = recorder.elapsed }
        return payload
    }

    func describe(_ phase: Phase) -> String {
        switch phase {
        case .idle: return "idle"
        case .picking: return "picking"
        case .countdown: return "countdown"
        case .recording: return "recording"
        case .saved: return "saved"
        }
    }

    // MARK: - Waiters

    private func resolveStart(_ result: SessionResult) {
        let waiter = startWaiter
        startWaiter = nil
        waiter?(result)
    }

    private func resolveStop(_ result: SessionResult) {
        let waiter = stopWaiter
        stopWaiter = nil
        waiter?(result)
    }

    // MARK: - Picking

    private func showPicker(icon: CGRect?) {
        guard canRecordScreen() else { return note("no Screen Recording permission: nothing to choose from") }
        phase = .picking
        picker.show(icon: icon)
    }

    // MARK: - Countdown

    private func beginCountdown(for target: CaptureTarget, request: SessionRequest, from exit: PickerExit? = nil) {
        self.request = request
        takeNumber += 1
        self.target = target
        phase = .countdown
        countdownRemaining = countdownSeconds

        // Esc becomes ours for exactly as long as the pill is up — for agent
        // sessions just as much as human ones. The countdown IS the user's veto
        // window, so it has to run identically no matter who asked.
        // A quick take holds Esc too (Joel, 2026-12-03), though it records a
        // display: a double press throws a false start away.
        let claimsEscape = !target.isDisplay || fullScreenClaimsEscape || request.quick
        releaseQuickEscape()
        cancelledTake = nil
        if claimsEscape {
            HotkeyManager.shared.register(.escape) { [weak self] in self?.escape() }
            if request.quick { quickEscapeTake = takeNumber }
        }

        pill.source = source
        pill.showsEscapeHint = claimsEscape && !request.quick
        let mic = request.quick ? PillMic() : nil
        pill.mic = mic
        recorder.onMic = { [weak mic] event in mic?.apply(event) }
        if request.quick {
            // No countdown: the take starts the moment capture arms (~0.5 s).
            pill.show(.starting)
            prepareRecorder(for: target)
            if phase == .countdown { beginRecording() }
            return
        }
        pill.show(.countdown(remaining: countdownRemaining, appName: target.label), from: exit)
        startTimer(interval: 1) { [weak self] in self?.tickCountdown() }

        // The countdown is dead time we were paying twice: the user waited it
        // out, and then the recording separately lost however long start-up
        // took. Warming here spends it once.
        prepareRecorder(for: target)
    }

    /// Spawn the recorder now and let it warm. It captures but discards frames
    /// until `go()`, so nothing of the countdown lands in the file.
    private func prepareRecorder(for target: CaptureTarget) {
        let plan = TakePlan.resolve(request: request, isDisplay: target.isDisplay)
        activePlan = plan
        let output = plan.output
        preparedOutput = output
        recorder.onArmed = { [weak self] in self?.recorderArmed() }
        recorder.onExit = { [weak self] status in self?.recorderExited(status: status) }
        let voice = request.quick ? voiceRoute?.beginQuickTake(takeNumber) : nil
        if voice != nil { voiceTake = takeNumber }
        // Another Mac's voice replaces the mic, so the list doesn't apply to it.
        let mic = voice?.streamSource != nil ? MicChoice.systemDefault : micChoice()
        if case let .none(reason, wanted) = mic {
            if request.quick { return refuseQuickTake(reason: reason, wanted: wanted) }
            let warning = PillMic()
            warning.showsLabel = false
            warning.status = .none(reason: reason)
            pill.mic = warning
        } else if case let .device(_, _, label) = mic {
            pill.mic?.label = label
        }
        do {
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let background = plan.background
            activeBackground = background
            let backgroundOrigin = plan.backgroundFrom?.rawValue ?? "none"
            let targetDescription: String
            switch target {
            case let .window(window): targetDescription = "window=\(window.id) app=\(window.app)"
            case let .display(display): targetDescription = "display=\(display.id) name=\(display.name)"
            }
            Log.write("take", "take \(takeNumber): source=\(request.source.isAgent ? "agent(\(request.source.label ?? ""))" : "human")"
                + " \(targetDescription)"
                + " output=\(output.path) (from: \(plan.outputFrom.rawValue))"
                + (target.isDisplay ? " background=none (screen take)" : " background=\(background?.id ?? "<mesh gradient>") (from: \(backgroundOrigin))")
                + (request.maxSide.map { " maxSide=\($0)" } ?? "")
                + (request.events ? " events=\(eventsSidecarURL(for: output).lastPathComponent)" : "")
                + (request.encoding.map { " codec=\($0.codec.rawValue) keyframe=\($0.keyframeSeconds)s" } ?? "")
                + mic.logField
                + (voice?.logField ?? ""))
            publishState()
            try recorder.prepare(target: target, output: output, background: background?.url, maxSide: request.maxSide,
                                 events: request.events, encoding: request.encoding, audioSource: voice?.streamSource, mic: mic)
        } catch {
            note("failed to start recorder: \(error.localizedDescription)")
            NSSound.beep()
            resolveStart(SessionResult(ok: false, state: "idle", error: "recorder_failed"))
            endSession()
        }
    }

    /// None of the listed mics is connected: a quick take is only its voice, so it
    /// records nothing. A beep and a short "No mic" pill say so before he speaks.
    private func refuseQuickTake(reason: String, wanted: [String]) {
        let take = takeNumber
        Log.write("take", "take \(take): quick take refused, no mic (\(reason))")
        effects.play(.failed)
        endSession()
        pill.show(.noMic(wanted: wanted))
        DispatchQueue.main.asyncAfter(deadline: .now() + noMicLinger) { [weak self] in
            guard let self, self.takeNumber == take else { return }
            self.pill.fadeOut()
        }
    }

    private func tickCountdown() {
        countdownRemaining -= 1
        if countdownRemaining > 0 {
            pill.update(.countdown(remaining: countdownRemaining, appName: target?.label ?? ""))
        } else {
            stopTimer()
            beginRecording()
        }
    }

    private func cancelCountdown(reason: String) {
        Log.write("session", "take \(takeNumber): countdown cancelled (\(reason))")
        stopTimer()
        endSession()
    }

    // MARK: - Recording

    private func beginRecording() {
        guard preparedOutput != nil else { return endSession() }
        guard recorder.isRunning else {
            note("recorder died during the countdown")
            NSSound.beep()
            resolveStart(SessionResult(ok: false, state: "idle", error: "recorder_failed"))
            return endSession()
        }

        guard recorder.isArmed else {
            // Warm-up outran the countdown — a cold audio stack has been seen to
            // take 2.25s on its own. Waiting is the honest move: starting a
            // clock the capture can't yet honour is the whole defect.
            waitingForArm = true
            note(request.quick ? "quick record: waiting for capture to arm" : "countdown done — waiting for capture to arm")
            let work = DispatchWorkItem { [weak self] in self?.armTimedOut() }
            armTimeoutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + armTimeout, execute: work)
            return
        }
        startTake()
    }

    /// Capture went live after the countdown had already finished.
    private func recorderArmed() {
        guard waitingForArm else { return }
        startTake()
    }

    private func armTimedOut() {
        guard waitingForArm else { return }
        note("capture never armed within \(Int(armTimeout))s — giving up")
        NSSound.beep()
        resolveStart(SessionResult(ok: false, state: "idle", error: "recorder_failed"))
        endSession()
    }

    /// t=0 for the recording. Everything before this is warm-up.
    private func startTake() {
        waitingForArm = false
        armTimeoutWork?.cancel()
        armTimeoutWork = nil
        guard let output = preparedOutput else { return endSession() }

        recorder.go()
        phase = .recording
        pill.update(.recording(elapsed: 0))
        startTimer(interval: 0.5) { [weak self] in self?.tickElapsed() }
        // The caller has been holding since `start` — the countdown survived and
        // capture is live, so the clock it starts now is one we can honour.
        resolveStart(SessionResult(ok: true, state: "recording", output: output))
    }

    private func tickElapsed() {
        guard phase == .recording else { return }
        pill.update(.recording(elapsed: recorder.elapsed))
    }

    private func stop(reason: String) {
        guard phase == .recording else { return }
        Log.write("session", "take \(takeNumber): stop requested (\(reason)) at \(String(format: "%.2f", recorder.elapsed))s")
        stopTimer()
        // Hold the recording pill until the recorder has actually finalized —
        // flashing "Saved" before the file is written would be a lie.
        recorder.stop()
    }

    private func recorderExited(status: Int32) {
        endVoice()
        // Dying while it was still warming is a failed session, not a save —
        // there is no take to report.
        guard phase == .recording else {
            note("recorder \(Recorder.describeExit(status)) before the take began")
            NSSound.beep()
            return endSession()
        }
        stopTimer()
        let output = recorder.outputURL
        let elapsed = recorder.elapsed

        guard status == 0, let output, FileManager.default.fileExists(atPath: output.path) else {
            note("recorder \(Recorder.describeExit(status)) without a usable file")
            NSSound.beep()
            return endSession()
        }

        let take = takeNumber
        if cancelledTake == take {
            endSession()
            return trashCancelled(take: take, output: output)
        }
        // Read before clearRequest(): the request is this take's, and gone after.
        let quick = request.quick
        let afterStopCommand = request.afterStopCommand
        let paste = request.paste
        if quick { finishingTake = take }
        phase = .saved
        // Save-time is the only place history is written: every session — hotkey,
        // CLI, agent — arrives here with a file that exists on disk, and a session
        // that never got here never made one. Quick takes stay out: they are sent
        // as they are saved, and retention deletes their videos days later.
        if !quick { RecentRecordings.shared.record(output) }
        if quick && afterStopCommand != nil {
            escapePressedAt = nil
        } else {
            releaseQuickEscape()
            HotkeyManager.shared.unregister(.escape)
        }
        clearRequest()

        // Ask the artifact how long it is. Reporting our own elapsed time is
        // what let a 1.8s recording announce itself as 5.2s.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let measured = await Recorder.measuredDuration(of: output)
            if measured == nil {
                note("could not read a duration from \(output.lastPathComponent) — reporting elapsed")
            }
            let duration = measured ?? elapsed
            let bytes = (try? FileManager.default.attributesOfItem(atPath: output.path))?[.size] as? Int
            Log.write("take", "take \(take): saved \(output.path) duration=\(String(format: "%.2f", duration))s"
                + "\(measured == nil ? " (elapsed, not measured)" : "") size=\(bytes.map(String.init) ?? "?") bytes")
            self.resolveStop(SessionResult(ok: true, state: "saved", output: output, duration: duration))
            guard quick else {
                // Another may have started meanwhile, and this one's dismissal would end it.
                guard self.takeNumber == take, self.phase == .saved else { return }
                self.pill.update(.saved(url: output, duration: duration))
                self.scheduleSavedDismiss()
                if self.takeLeftBehind == take, !self.effects.canPaste() {
                    self.askForAccessibility("session", because: "take \(take): its window stayed behind others")
                }
                return
            }
            self.finishQuick(take: take, output: output, duration: duration, command: afterStopCommand, paste: paste)
        }
    }

    /// The after-stop step of a saved quick take: one clipboard write, a beep
    /// only when the command failed, then ⌘V when the take wants it and may and the
    /// command didn't deliver the text itself. A new take may start meanwhile; then
    /// only the clipboard and the beep happen.
    private func finishQuick(take: Int, output: URL, duration: TimeInterval, command: String?, paste: Bool) {
        if command != nil, ownsPill(take) {
            pill.update(.finishing(url: output, duration: duration, status: "Transcribing…", done: false))
        }
        afterStop.run(command: command, video: output, duration: duration) { [weak self] outcome in
            guard let self else { return }
            if self.quickEscapeTake == take { self.releaseQuickEscape() }
            if self.finishingTake == take { self.finishingTake = nil }
            if self.cancelledTake == take {
                self.cancelledTake = nil
                if let elsewhere = outcome.deliveredTo {
                    Log.write("quick", "take \(take): cancelled after the after-stop command delivered it to \(elsewhere)")
                }
                if self.ownsPill(take) {
                    self.pill.hide()
                    self.phase = .idle
                }
                return self.trashCancelled(take: take, output: output)
            }
            self.keepTranscript(take: take, output: output, command: command, outcome: outcome)
            self.effects.copy(outcome.text)
            if !outcome.ok { self.effects.play(.failed) }
            Log.write("quick", "take \(take): clipboard ← \(outcome.ok ? "ok" : "fallback"): \(outcome.detail)")
            let copied = outcome.deliveredTo.map(Self.deliveredStatus) ?? (outcome.ok ? "Copied" : "Copied path only")
            switch pasteDecision(wanted: paste, refusal: self.effects.pasteRefusal, outcomeOK: outcome.ok,
                                 newerTake: self.takeNumber != take, selfFrontmost: self.effects.frontmostIsSelf(),
                                 access: self.effects.canPaste(), deliveredTo: outcome.deliveredTo,
                                 remoteScreenInFront: HotkeyStepAside.isRemoteScreen(self.effects.frontmostBundleId())) {
            case .paste:
                return self.effects.paste { [weak self] target in
                    guard let self else { return }
                    Log.write("quick", target.map { "take \(take): pasted: ⌘V posted to \($0)" }
                        ?? "take \(take): not pasted: the keystroke could not be made")
                    self.showQuickDone(take: take, output: output, duration: duration, status: target == nil ? copied : "Pasted")
                }
            case .needsAccess:
                self.askForAccessibility("quick", because: "take \(take): not pasted")
            case let .skip(reason):
                Log.write("quick", "take \(take): not pasted: \(reason)")
            }
            self.showQuickDone(take: take, output: output, duration: duration, status: copied)
        }
    }

    /// What the command printed goes beside the take as `<stem>.txt`, and the take joins the
    /// retention ledger. A take with no transcript never joins it, so its video is never deleted.
    private func keepTranscript(take: Int, output: URL, command: String?, outcome: AfterStopRunner.Outcome) {
        guard command != nil else { return }
        guard outcome.ok else {
            return Log.write("quick", "take \(take): no transcript kept (\(outcome.detail)); its video stays")
        }
        do {
            let transcript = try writeTranscript(outcome.text, for: output)
            let events = eventsSidecarURL(for: output)
            Log.write("quick", "take \(take): transcript → \(transcript.path)")
            effects.keep(KeptTake(video: output, transcript: transcript,
                                  events: FileManager.default.fileExists(atPath: events.path) ? events : nil, savedAt: Date()))
        } catch {
            Log.write("quick", "take \(take): could not write its transcript, so its video stays: \(error.localizedDescription)")
        }
    }

    /// The pill is narrow: a label longer than a short name is left out, never cut.
    static func deliveredStatus(_ label: String) -> String {
        label.count <= 12 ? "Sent to \(label)" : "Sent"
    }

    private func showQuickDone(take: Int, output: URL, duration: TimeInterval, status: String) {
        guard ownsPill(take) else { return }
        pill.update(.finishing(url: output, duration: duration, status: status, done: true))
        scheduleSavedDismiss()
    }

    private func ownsPill(_ take: Int) -> Bool { phase == .saved && takeNumber == take }

    // MARK: - Quick-take cancel (double Esc)

    private func quickEscape(take: Int, via reason: String) {
        let now = Date()
        if let first = escapePressedAt, now.timeIntervalSince(first) <= doubleEscapeWindow {
            escapeDisarm?.cancel()
            escapeDisarm = nil
            escapePressedAt = nil
            pill.escapeArmed = false
            return cancelQuick(take: take, via: reason)
        }
        escapePressedAt = now
        pill.escapeArmed = true
        Log.write("session", "take \(take): \(reason) once; again within \(doubleEscapeWindow) s cancels")
        escapeDisarm?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.escapePressedAt == now else { return }
            self.escapePressedAt = nil
            self.pill.escapeArmed = false
        }
        escapeDisarm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + doubleEscapeWindow, execute: work)
    }

    private func cancelQuick(take: Int, via reason: String) {
        switch phase {
        case .countdown where takeNumber == take:
            cancelCountdown(reason: "\(reason) twice, before capture")
        case .recording where takeNumber == take:
            cancelledTake = take
            Log.write("session", "take \(take): cancel requested (\(reason) twice); saving, then moving it to the Trash")
            stop(reason: "\(reason) twice")
        case .saved where finishingTake == take:
            cancelledTake = take
            Log.write("session", "take \(take): cancel requested (\(reason) twice) during the after-stop step")
            afterStop.cancel()
        default:
            releaseQuickEscape()
        }
    }

    /// The take is saved by the recorder's own contract (partial, then rename),
    /// so cancelling moves the finished file to the Trash rather than deleting it.
    private func trashCancelled(take: Int, output: URL) {
        let sidecar = eventsSidecarURL(for: output)
        if FileManager.default.fileExists(atPath: sidecar.path) {
            do {
                _ = try effects.trash(sidecar)
            } catch {
                Log.write("take", "take \(take): could not move \(sidecar.path) to the Trash, left in place: " + error.localizedDescription)
            }
        }
        do {
            let trashed = try effects.trash(output)
            Log.write("take", "take \(take): cancelled; moved \(output.path) to the Trash"
                + (trashed.map { " (\($0.path))" } ?? ""))
        } catch {
            Log.write("take", "take \(take): cancelled; could not move \(output.path) to the Trash, left in place: "
                + error.localizedDescription)
        }
    }

    private func releaseQuickEscape() {
        escapeDisarm?.cancel()
        escapeDisarm = nil
        escapePressedAt = nil
        if pill.escapeArmed { pill.escapeArmed = false }
        guard quickEscapeTake != nil else { return }
        quickEscapeTake = nil
        HotkeyManager.shared.unregister(.escape)
    }

    private func scheduleSavedDismiss() {
        savedDismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pill.isHeldUp ? scheduleSavedDismiss() : dismissSaved()
        }
        savedDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + savedLinger, execute: work)
    }

    /// The saved pill carries a click target, so it must not fade out from under
    /// a user who is reaching for it. Pointer on the pill = the clock stops; when
    /// the pointer leaves, the full linger starts over. Too late once the fade has begun.
    private func savedHoverChanged(_ hovering: Bool) {
        guard phase == .saved else { return }
        if hovering {
            savedDismissWork?.cancel()
            savedDismissWork = nil
        } else if finishingTake != takeNumber {
            scheduleSavedDismiss()
        }
    }

    /// Once something has taken the recording there is nothing to stay for.
    private func savedLetGo(_ wasTaken: Bool) {
        guard phase == .saved else { return }
        wasTaken ? dismissSaved() : scheduleSavedDismiss()
    }

    private func reveal(_ url: URL) { revealInFinder(url) }

    private func dismissSaved() {
        savedDismissWork?.cancel()
        savedDismissWork = nil
        pill.fadeOut { [weak self] in
            guard let self, phase == .saved || phase == .idle else { return }
            phase = .idle
        }
        phase = .idle
    }

    // MARK: - Teardown

    /// Every exit path funnels here, so Esc can never stay hijacked past the pill
    /// — and no control-surface caller is left hanging on a session that ended.
    private func endSession() {
        stopTimer()
        waitingForArm = false
        armTimeoutWork?.cancel()
        armTimeoutWork = nil
        recorder.cancel()
        endVoice()
        releaseQuickEscape()
        HotkeyManager.shared.unregister(.escape)
        pill.hide()
        clearRequest()
        phase = .idle
        // Whoever asked for this session learns the user ended it. This is how a
        // caller finds out its recording was overridden rather than completed.
        resolveStart(SessionResult(ok: false, state: "idle", cancelled: true, error: "cancelled"))
        resolveStop(SessionResult(ok: true, state: "idle", cancelled: true))
    }

    private func endVoice() {
        guard let take = voiceTake else { return }
        voiceTake = nil
        voiceRoute?.endQuickTake(take)
    }

    private func clearRequest() {
        request = .human
        target = nil
        preparedOutput = nil
        activeBackground = nil
        activePlan = nil
        publishState()
    }

    // MARK: - State file

    /// Where `state.json` goes; nil publishes nothing.
    var stateFile: StateFile? {
        didSet { publishState() }
    }

    private var activePlan: TakePlan?

    func stateSnapshot() -> [String: Any] {
        var snapshot: [String: Any] = ["phase": describe(phase), "take": takeNumber]
        if let activePlan {
            var request = activePlan.payload
            request["source"] = source.isAgent ? "agent" : "human"
            if let label = source.label { request["label"] = label }
            switch target {
            case let .window(window)?: request["windowId"] = Int(window.id); request["app"] = window.app
            case let .display(display)?: request["displayId"] = Int(display.id)
            case nil: break
            }
            if self.request.quick { request["quick"] = true }
            if let maxSide = self.request.maxSide { request["maxSide"] = maxSide }
            if self.request.events { request["events"] = true }
            if let encoding = self.request.encoding {
                request["codec"] = encoding.codec.rawValue
                request["keyframeSeconds"] = encoding.keyframeSeconds
            }
            snapshot["request"] = request
        }
        snapshot["next"] = TakePlan.resolve(request: .human, isDisplay: false).payload
        snapshot["quickRecord"] = quickSettings().payload
        if let finishingTake { snapshot["afterStopRunning"] = finishingTake }
        return snapshot
    }

    private func publishState() {
        stateFile?.publish(stateSnapshot())
    }

    /// Another background was chosen, so the next take in `state.json` has changed too.
    func backgroundsChanged() { publishState() }

    /// Called on app termination (quit, logout, restart): a take in progress is
    /// finalized and saved, never discarded.
    func shutdown() {
        stopTimer()
        HotkeyManager.shared.unregister(.escape)
        guard recorder.isRunning else { return }
        let take = takeNumber
        let output = recorder.outputURL
        let quick = request.quick
        note("take \(take): app quitting during \(phase), finalizing")
        let status = recorder.finishBeforeExit(timeout: 10)
        guard let status else {
            return note("take \(take): recorder still finishing after 10 s; it saves on its own once the app is gone")
        }
        if status == 0, let output, FileManager.default.fileExists(atPath: output.path) {
            if !quick { RecentRecordings.shared.record(output) }
            Log.write("take", "take \(take): saved \(output.path) on quit")
        } else {
            note("take \(take): recorder \(Recorder.describeExit(status)) on quit")
        }
    }

    // MARK: - Timer

    private func startTimer(interval: TimeInterval, _ tick: @escaping () -> Void) {
        stopTimer()
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
        // .common so the countdown keeps ticking while a menu or resize loop is up.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
