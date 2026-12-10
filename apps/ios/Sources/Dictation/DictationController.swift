import AVFoundation
import Observation
import UIKit

/// Voice input for one composer: records a clip, transcribes the whole clip
/// on the device once it is confirmed, and adds the words to the draft.
/// idle -> preparing -> recording -> transcribing -> idle, or error.
@MainActor
@Observable
final class DictationController {
    enum ErrorAction: Equatable {
        case retry
        case settings
    }

    enum Phase: Equatable {
        case idle
        case preparing
        case recording
        case transcribing
        case error(String, ErrorAction?)
    }

    private(set) var phase: Phase = .idle
    /// Newest last; read only by the waveform, so a tick redraws only it.
    private(set) var levels = DictationRules.silence
    private(set) var elapsedSeconds = 0

    var isAvailable: Bool { DictationTranscribers.isAvailable }

    /// The dictation row replaces the composer's row.
    var isActive: Bool {
        switch phase {
        case .preparing, .recording, .transcribing: return true
        case .idle, .error: return false
        }
    }

    /// Send waits for the words.
    var blocksSubmission: Bool { isActive }

    var errorMessage: String? {
        if case .error(let message, _) = phase { return message }
        return nil
    }

    var errorAction: ErrorAction? {
        if case .error(_, let action) = phase { return action }
        return nil
    }

    @ObservationIgnored private var operation = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var metering: Task<Void, Never>?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var recorderDelegate: RecorderDelegate?
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var transcriber: DictationTranscriber?
    @ObservationIgnored private var locale: Locale?
    @ObservationIgnored private var captured: DictationDraftSnapshot?
    @ObservationIgnored private var draftRevision = 0
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var heldIdleTimer: Bool?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var readDraft: () -> String = { "" }
    @ObservationIgnored private var writeDraft: (String) -> Void = { _ in }

    /// The composer calls this on every edit to the draft.
    func draftChanged() {
        draftRevision += 1
    }

    func start(read: @escaping () -> String, write: @escaping (String) -> Void) {
        switch phase {
        case .idle, .error: break
        default: return
        }
        readDraft = read
        writeDraft = write
        operation += 1
        let token = operation
        phase = .preparing
        levels = DictationRules.silence
        elapsedSeconds = 0
        work = Task { await prepareAndRecord(token) }
    }

    func retry() {
        start(read: readDraft, write: writeDraft)
    }

    /// The check: stop recording and transcribe what was said.
    func confirm() {
        guard phase == .recording else { return }
        finish(alreadyStopped: false)
    }

    /// The cross, or leaving the conversation: nothing reaches the draft.
    func cancel() {
        operation += 1
        work?.cancel()
        work = nil
        tearDown()
        phase = .idle
    }

    func dismissError() {
        if case .error = phase { phase = .idle }
    }

    /// The app moved to the background, or a call took the microphone.
    func interrupt(_ message: String) {
        guard phase == .preparing || phase == .recording else { return }
        cancel()
        phase = .error(message, .retry)
    }

    private func isCurrent(_ token: Int) -> Bool {
        token == operation && !Task.isCancelled
    }

    private func fail(_ message: String, _ action: ErrorAction?, token: Int) {
        guard token == operation else { return }
        tearDown()
        phase = .error(message, action)
    }

    private func prepareAndRecord(_ token: Int) async {
        guard await microphoneGranted() else {
            fail("Coach needs microphone access to dictate. Turn it on in Settings.", .settings, token: token)
            return
        }
        guard isCurrent(token) else { return }

        var prepared: (DictationTranscriber, Locale)?
        var lastError: Error?
        for candidate in DictationTranscribers.preferred() {
            do {
                prepared = (candidate, try await candidate.prepare())
                break
            } catch {
                lastError = error
                if error as? DictationTranscriptionError == .speechDenied { break }
            }
            guard isCurrent(token) else { return }
        }
        guard isCurrent(token) else { return }
        guard let (transcriber, locale) = prepared else {
            switch lastError as? DictationTranscriptionError {
            case .speechDenied:
                fail("Coach needs speech recognition to dictate. Turn it on in Settings.", .settings, token: token)
            case .unsupportedLocale:
                fail("Dictation isn’t available in this language.", nil, token: token)
            default:
                fail("Dictation couldn’t get ready. Try again.", .retry, token: token)
            }
            return
        }
        self.transcriber = transcriber
        self.locale = locale

        do {
            try beginRecording()
        } catch {
            fail("Couldn’t start recording.", .retry, token: token)
            return
        }
        guard isCurrent(token) else {
            tearDown()
            return
        }
        captured = DictationDraftSnapshot(text: readDraft(), revision: draftRevision)
        phase = .recording
        startMetering()
    }

    private func microphoneGranted() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        @unknown default: return false
        }
    }

    private func beginRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        sessionActive = true

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-\(UUID().uuidString).m4a")
        file = url
        let recorder = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ])
        recorder.isMeteringEnabled = true
        let delegate = RecorderDelegate { [weak self] successfully in
            Task { @MainActor in self?.recorderFinished(successfully: successfully) }
        }
        recorder.delegate = delegate
        guard recorder.prepareToRecord(), recorder.record(forDuration: DictationRules.recordingLimit) else {
            throw DictationTranscriptionError.failed
        }
        self.recorder = recorder
        recorderDelegate = delegate

        heldIdleTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.interrupt("Dictation stopped when another app took the microphone.") }
        }
    }

    /// The five-minute limit stops the recorder on its own: keep what was said.
    private func recorderFinished(successfully: Bool) {
        guard phase == .recording else { return }
        if successfully {
            finish(alreadyStopped: true)
        } else {
            fail("Recording stopped unexpectedly.", .retry, token: operation)
        }
    }

    private func startMetering() {
        metering?.cancel()
        metering = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: DictationRules.meteringInterval)
            }
        }
    }

    private func sample() {
        guard phase == .recording, let recorder else { return }
        recorder.updateMeters()
        let level = DictationRules.level(decibels: Double(recorder.averagePower(forChannel: 0)))
        if level != 0 || levels.contains(where: { $0 != 0 }) {
            levels = DictationRules.appending(level, to: levels)
        }
        let seconds = min(Int(DictationRules.recordingLimit), max(0, Int(recorder.currentTime)))
        if seconds != elapsedSeconds { elapsedSeconds = seconds }
    }

    private func finish(alreadyStopped: Bool) {
        let token = operation
        phase = .transcribing
        stopMetering()
        if !alreadyStopped { recorder?.stop() }
        recorder = nil
        recorderDelegate = nil
        releaseSession()
        guard let file, let transcriber, let locale, let captured else {
            fail("Couldn’t finish the recording.", .retry, token: token)
            return
        }
        work = Task {
            do {
                let transcript = try await transcriber.transcribe(file, locale: locale)
                guard isCurrent(token) else { return }
                let current = DictationDraftSnapshot(text: readDraft(), revision: draftRevision)
                if case .commit(let text) = DictationRules.commit(transcript: transcript, captured: captured,
                                                                  current: current, locale: locale) {
                    writeDraft(text)
                }
                tearDown()
                phase = .idle
            } catch {
                fail("Couldn’t transcribe that recording.", .retry, token: token)
            }
        }
    }

    private func stopMetering() {
        metering?.cancel()
        metering = nil
        if let heldIdleTimer {
            UIApplication.shared.isIdleTimerDisabled = heldIdleTimer
            self.heldIdleTimer = nil
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
    }

    private func releaseSession() {
        guard sessionActive else { return }
        sessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tearDown() {
        stopMetering()
        if let recorder {
            recorder.delegate = nil
            recorder.stop()
        }
        recorder = nil
        recorderDelegate = nil
        releaseSession()
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        transcriber = nil
        locale = nil
        captured = nil
        levels = DictationRules.silence
    }
}

private final class RecorderDelegate: NSObject, AVAudioRecorderDelegate {
    private let finished: (Bool) -> Void

    init(finished: @escaping (Bool) -> Void) {
        self.finished = finished
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        finished(flag)
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        finished(false)
    }
}
