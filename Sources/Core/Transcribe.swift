import Speech
import AVFoundation

enum Transcribe {
    /// Apple SpeechAnalyzer operates on the file's audio. No microphone or dictation servers.
    static func words(url: URL, movie: Movie, localeID: String, progress: @escaping ProgressHandler) async throws -> [Word] {
        guard movie.audio else { return [] }
        let locale = Locale(identifier: localeID)
        let available = await SpeechTranscriber.installedLocales
        guard SpeechTranscriber.isAvailable,
              let match = available.first(where: { $0.identifier.replacingOccurrences(of: "_", with: "-").lowercased() == localeID.lowercased().replacingOccurrences(of: "_", with: "-") }) else {
            throw Problem("未安装 \(locale.localizedString(forIdentifier: localeID) ?? localeID) 离线语音资源，已改用画面字幕。也可以在视频旁放一份同名 SRT 或 VTT。")
        }
        let asset = AVURLAsset(url: url)
        let module = SpeechTranscriber(locale: match, transcriptionOptions: [], reportingOptions: [],
                                        attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        let analyzer = SpeechAnalyzer(modules: [module])
        let collector = Task { () throws -> [Word] in
            var words = [Word]()
            for try await part in module.results {
                try Task.checkCancellation()
                for run in part.text.runs {
                    let range = run.audioTimeRange ?? part.range
                    let s = String(part.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !s.isEmpty, range.start.seconds.isFinite, range.end.seconds.isFinite else { continue }
                    words.append(Word(start: range.start.seconds.millis, end: range.end.seconds.millis,
                                      text: s, confidence: Double(run.transcriptionConfidence ?? 0.8).millis))
                }
                progress(min(1, part.range.end.seconds / movie.duration), "听写原声 · \(part.range.end.seconds.clock)")
            }
            return words
        }
        return try await withTaskCancellationHandler {
            do {
                let last: CMTime?
                if #available(macOS 27.0, *) {
                    let stream = try await AssetInputSequenceProvider.provider(from: asset, compatibleWith: [module])
                    last = try await analyzer.analyzeSequence(stream.analyzerInputs)
                } else {
                    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
                    defer { try? FileManager.default.removeItem(at: temp) }
                    guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                        throw Problem("无法从视频提取音轨。")
                    }
                    try await export.export(to: temp, as: .m4a)
                    last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: temp))
                }
                if let last { try await analyzer.finalizeAndFinish(through: last) }
                else { await analyzer.cancelAndFinishNow() }
                return try await collector.value
            } catch {
                collector.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            collector.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
