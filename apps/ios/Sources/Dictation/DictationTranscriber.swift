import AVFoundation
import Foundation
import Speech

enum DictationTranscriptionError: Error, Equatable {
    case unavailable
    case unsupportedLocale
    case speechDenied
    case failed
}

/// Turns a finished recording into text, on the device. Prepared once per
/// dictation: preparing may download the language's model.
protocol DictationTranscriber: AnyObject {
    func prepare() async throws -> Locale
    func transcribe(_ file: URL, locale: Locale) async throws -> String
}

enum DictationTranscribers {
    /// Whether this device can transcribe its language at all. Read before
    /// the mic is drawn, so it is cheap: no model is loaded or downloaded.
    static let isAvailable: Bool = {
        if #available(iOS 26, *), SpeechTranscriber.isAvailable { return true }
        return SFSpeechRecognizer(locale: .current) != nil
    }()

    /// SpeechAnalyzer where the OS has it, else SFSpeechRecognizer.
    static func preferred() -> [DictationTranscriber] {
        var candidates: [DictationTranscriber] = []
        if #available(iOS 26, *), SpeechTranscriber.isAvailable {
            candidates.append(AnalyzerTranscriber())
        }
        if SFSpeechRecognizer(locale: .current) != nil {
            candidates.append(RecognizerTranscriber())
        }
        return candidates
    }
}

@available(iOS 26, *)
final class AnalyzerTranscriber: DictationTranscriber {
    private func module(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, preset: .transcription)
    }

    func prepare() async throws -> Locale {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
            throw DictationTranscriptionError.unsupportedLocale
        }
        let transcriber = module(locale)
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed:
            return locale
        case .supported, .downloading:
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            return locale
        case .unsupported:
            throw DictationTranscriptionError.unsupportedLocale
        @unknown default:
            throw DictationTranscriptionError.unavailable
        }
    }

    func transcribe(_ file: URL, locale: Locale) async throws -> String {
        let audio = try AVAudioFile(forReading: file)
        let transcriber = module(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task { () throws -> [String] in
            var parts: [String] = []
            for try await result in transcriber.results where result.isFinal {
                parts.append(String(result.text.characters))
            }
            return parts
        }
        do {
            if let end = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collector.value
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}

final class RecognizerTranscriber: DictationTranscriber {
    private var recognizer: SFSpeechRecognizer?

    func prepare() async throws -> Locale {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard status == .authorized else { throw DictationTranscriptionError.speechDenied }
        guard let recognizer = SFSpeechRecognizer(locale: .current) else {
            throw DictationTranscriptionError.unsupportedLocale
        }
        guard recognizer.isAvailable else { throw DictationTranscriptionError.unavailable }
        self.recognizer = recognizer
        return recognizer.locale
    }

    func transcribe(_ file: URL, locale: Locale) async throws -> String {
        guard let recognizer else { throw DictationTranscriptionError.unavailable }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        let handle = RecognitionHandle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                handle.task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        if handle.claim() { continuation.resume(returning: result.bestTranscription.formattedString) }
                    } else if error != nil {
                        if handle.claim() { continuation.resume(throwing: DictationTranscriptionError.failed) }
                    }
                }
            }
        } onCancel: {
            handle.task?.cancel()
        }
    }
}

/// A continuation resumes once; the recognizer can report an error after
/// its final result.
private final class RecognitionHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    var task: SFSpeechRecognitionTask?

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
