import AVFoundation
import Foundation
import Speech

enum DictationEvent: Sendable {
    case preparingLanguage, listening, finishing
    case preview(String), finished(String), failed(String)
}

@MainActor
protocol CommentDictating: AnyObject {
    func start(_ update: @escaping @MainActor @Sendable (DictationEvent) -> Void)
    func stop()
    func cancel()
}

/// A provisional result replaces the last guess for this phrase. Apple supplies
/// the separators between phrases, so keep them until the whole string is ready.
struct CommentTranscript {
    private(set) var finalized = ""

    mutating func receive(_ phrase: String, isFinal: Bool) -> String {
        let text = finalized + phrase
        if isFinal { finalized = text }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@available(macOS 26, *)
protocol DictationInput: Sendable {
    func requestAccess() async -> Bool
    func open(format: AVAudioFormat) async throws -> AsyncThrowingStream<AnalyzerInput, Error>
    func stop()
}

/// Configuration, capture callbacks and shutdown are serialized on one queue.
@available(macOS 26, *)
final class CommentMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, DictationInput, @unchecked Sendable {
    private let queue = DispatchQueue(label: "SnipGoat.comment.microphone")
    private let session = AVCaptureSession()
    private let audio = AsyncThrowingStream<AnalyzerInput, Error>.makeStream(bufferingPolicy: .bufferingOldest(512))
    private var stopped = false

    func requestAccess() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func open(format: AVAudioFormat) async throws -> AsyncThrowingStream<AnalyzerInput, Error> {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard !stopped, let device = AVCaptureDevice.default(for: .audio) else { throw Failure() }
                    let input = try AVCaptureDeviceInput(device: device)
                    let output = AVCaptureAudioDataOutput()
                    output.audioSettings = format.settings
                    output.setSampleBufferDelegate(self, queue: queue)
                    guard session.canAddInput(input) else { throw Failure() }
                    session.addInput(input)
                    guard session.canAddOutput(output) else { throw Failure() }
                    session.addOutput(output)
                    session.startRunning()
                    guard session.isRunning else { throw Failure() }
                    continuation.resume(returning: audio.stream)
                } catch {
                    continuation.resume(throwing: Failure())
                }
            }
        }
    }

    struct Failure: Error {}

    // The capture session can recycle each sample as soon as the delegate
    // returns. Give the analyzer its own copy in the format it requested.
    static func input(from sample: CMSampleBuffer) throws -> AnalyzerInput {
        guard let description = sample.formatDescription,
              description.mediaSubType.rawValue == kAudioFormatLinearPCM,
              let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description),
                                            frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { throw Failure() }
        buffer.frameLength = buffer.frameCapacity
        try sample.copyPCMData(fromRange: 0..<sample.numSamples, into: buffer.mutableAudioBufferList)
        return AnalyzerInput(buffer: buffer)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !stopped, sample.numSamples > 0 else { return }
        guard let input = try? Self.input(from: sample), case .enqueued = audio.continuation.yield(input) else {
            audio.continuation.finish(throwing: Failure())
            stop()
            return
        }
    }

    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            session.stopRunning()
            audio.continuation.finish()
        }
    }
}

@available(macOS 26, *)
@MainActor
final class CommentDictation: CommentDictating {
    static var isAvailable: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil && SpeechTranscriber.isAvailable
    }

    private let microphone: any DictationInput
    private let canRecord: () -> Bool
    private var task: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var update: (@MainActor @Sendable (DictationEvent) -> Void)?

    init(microphone: any DictationInput = CommentMicrophone(), canRecord: @escaping () -> Bool) {
        self.microphone = microphone
        self.canRecord = canRecord
    }

    func start(_ update: @escaping @MainActor @Sendable (DictationEvent) -> Void) {
        self.update = update
        task = Task { [weak self, microphone] in
            defer { microphone.stop() }
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
                self?.complete(.failed("Apple transcription is unavailable for this language."))
                return
            }
            guard !Task.isCancelled else { return }
            guard await microphone.requestAccess() else {
                self?.complete(.failed("Allow \(AppIdentity.name) in System Settings → Privacy & Security → Microphone."))
                return
            }
            guard !Task.isCancelled else { return }
            let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            do {
                if !(await SpeechTranscriber.installedLocales).contains(locale),
                   let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    try Task.checkCancellation()
                    update(.preparingLanguage)
                    try await request.downloadAndInstall()
                }
            } catch {
                self?.complete(.failed("Couldn’t load Apple’s speech files. Check your connection and try again."))
                return
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                self?.complete(.failed("Apple transcription is unavailable on this Mac."))
                return
            }
            guard !Task.isCancelled else { return }
            // Permission or language setup may finish after a window switch.
            guard self?.canRecord() == true else {
                self?.complete(.failed("Click the microphone to try again."))
                return
            }
            do {
                let samples = try await microphone.open(format: format)
                guard !Task.isCancelled else { return }
                guard self?.canRecord() == true else {
                    self?.complete(.failed("Dictation stopped."))
                    return
                }
                update(.listening)
                self?.deadline = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    if !Task.isCancelled { self?.stop() }
                }
                let text = try await Self.transcribe(samples, with: transcriber, update: update)
                self?.complete(.finished(text))
            } catch is CommentMicrophone.Failure {
                self?.complete(.failed("Check your microphone and try again."))
            } catch {
                self?.complete(.failed("Apple transcription stopped. Try again."))
            }
        }
    }

    private static func transcribe(_ samples: AsyncThrowingStream<AnalyzerInput, Error>, with transcriber: SpeechTranscriber,
                                   update: @escaping @MainActor @Sendable (DictationEvent) -> Void) async throws -> String {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            async let result = readResults(transcriber, update: update)
            do {
                guard let end = try await analyzer.analyzeSequence(samples) else {
                    await analyzer.cancelAndFinishNow()
                    return ""
                }
                try await analyzer.finalizeAndFinish(through: end)
                return try await result
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func readResults(_ transcriber: SpeechTranscriber,
                                    update: @escaping @MainActor @Sendable (DictationEvent) -> Void) async throws -> String {
        var transcript = CommentTranscript()
        for try await result in transcriber.results {
            try Task.checkCancellation()
            update(.preview(transcript.receive(String(result.text.characters), isFinal: result.isFinal)))
        }
        return transcript.finalized
    }

    func stop() {
        microphone.stop()
        update?(.finishing)
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            self?.task?.cancel()
            self?.complete(.failed("Dictation timed out. Try again."))
        }
    }

    func cancel() {
        update = nil
        task?.cancel()
        deadline?.cancel()
        microphone.stop()
    }

    private func complete(_ event: DictationEvent) {
        deadline?.cancel()
        let callback = update
        update = nil
        callback?(event)
    }
}
