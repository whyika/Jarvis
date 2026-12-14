import Foundation
import AVFoundation
import Combine

/// Озвучка ответов Джарвиса системным синтезатором речи.
@MainActor
final class SpeechOutput: NSObject, ObservableObject {
    @Published private(set) var isSpeaking = false
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        let clean = Self.speakable(text)
        guard !clean.isEmpty else { return }
        stop()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice(language: Self.language(for: clean))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synthesizer.speak(utterance)
        isSpeaking = true
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isSpeaking = false
    }

    /// Убираем markdown и код, ограничиваем длину — длинные ответы читать вслух бессмысленно.
    nonisolated static func speakable(_ text: String, limit: Int = 600) -> String {
        var s = text
        // Блоки кода целиком
        while let start = s.range(of: "```"), let end = s.range(of: "```", range: start.upperBound..<s.endIndex) {
            s.replaceSubrange(start.lowerBound..<end.upperBound, with: " (код на экране) ")
        }
        for token in ["**", "__", "`", "#", ">", "|", "* ", "- "] {
            s = s.replacingOccurrences(of: token, with: token.hasSuffix(" ") ? " " : "")
        }
        s = s.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]+\\)", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > limit {
            let cut = s.prefix(limit)
            if let dot = cut.lastIndex(where: { ".!?".contains($0) }) {
                s = String(cut[...dot])
            } else {
                s = String(cut) + "…"
            }
        }
        return s
    }

    nonisolated static func language(for text: String) -> String {
        let cyrillic = text.unicodeScalars.filter { (0x0400...0x04FF).contains($0.value) }.count
        let latin = text.unicodeScalars.filter { $0.isASCII && $0.properties.isAlphabetic }.count
        if cyrillic >= latin { return text.contains("ї") || text.contains("є") || text.contains("і") ? "uk-UA" : "ru-RU" }
        return "en-US"
    }
}

extension SpeechOutput: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
