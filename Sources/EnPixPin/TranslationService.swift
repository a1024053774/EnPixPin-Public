import AppKit
import SwiftUI
import Translation
import NaturalLanguage

struct TranslationOutcome {
    let translated: String
    let error: String?
}

@MainActor
enum TranslationService {
    nonisolated static let supportedTargets: [(id: String, label: String)] = [
        ("zh-Hans", "Chinese (Simplified)"),
        ("zh-Hant", "Chinese (Traditional)"),
        ("en", "English"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("fr", "French"),
        ("de", "German"),
        ("es", "Spanish"),
    ]

    static func storedTarget() -> Locale.Language {
        if let stored = UserDefaults.standard.string(forKey: "translate.targetLanguage"), !stored.isEmpty {
            return Locale.Language(identifier: stored)
        }
        let system = Locale.preferredLanguages.first ?? "en"
        return Locale.Language(identifier: system.components(separatedBy: "-").first ?? "en")
    }

    static func setStoredTarget(_ identifier: String) {
        UserDefaults.standard.set(identifier, forKey: "translate.targetLanguage")
    }

    nonisolated static func availability(source: Locale.Language, target: Locale.Language) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: source, to: target)
    }

    /// Translate offline with installed packs. Returns error description when packs are missing.
    nonisolated static func translateOffline(_ text: String, source: Locale.Language, target: Locale.Language) async -> TranslationOutcome {
        guard #available(macOS 26, *) else {
            return TranslationOutcome(translated: "", error: "offline translation requires macOS 26")
        }
        do {
            let session = TranslationSession(installedSource: source, target: target)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var output: [String] = []
            for line in lines where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let response = try await session.translate(line)
                output.append(response.targetText)
            }
            return TranslationOutcome(translated: output.joined(separator: "\n"), error: nil)
        } catch {
            return TranslationOutcome(translated: "", error: String(describing: error))
        }
    }

    /// Detect the dominant language of the text heuristically for source/target choice.
    nonisolated static func guessSourceLanguage(of text: String) -> Locale.Language {
        if let language = NLLanguageRecognizer.dominantLanguage(for: text),
           supportedTargets.contains(where: { $0.id == language.rawValue }) {
            return Locale.Language(identifier: language.rawValue)
        }
        var hanCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) { hanCount += 1 }
            else if (65...90).contains(scalar.value) || (97...122).contains(scalar.value) { latinCount += 1 }
        }
        return hanCount > latinCount ? Locale.Language(identifier: "zh-Hans") : Locale.Language(identifier: "en")
    }

    /// Choose target: system language unless the text is already in it (then English, or Chinese when system is English and text is English... fallback opposite).
    nonisolated static func defaultTarget(for source: Locale.Language) -> Locale.Language {
        let stored = UserDefaults.standard.string(forKey: "translate.targetLanguage")
        if let stored, !stored.isEmpty {
            let lang = Locale.Language(identifier: stored)
            if lang.languageCode?.identifier != source.languageCode?.identifier { return lang }
        }
        let systemId = (Locale.preferredLanguages.first ?? "en").components(separatedBy: "-").first ?? "en"
        if systemId != source.languageCode?.identifier, supportedTargets.contains(where: { $0.id.hasPrefix(systemId) }) {
            return Locale.Language(identifier: systemId)
        }
        return source.languageCode?.identifier == "en" ? Locale.Language(identifier: "zh-Hans") : Locale.Language(identifier: "en")
    }
}

/// Host the system download request in the result panel so its sheet is on the same screen.
@MainActor
final class DownloadTriggerState: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?
    var finished: ((Bool) -> Void)?

    func attach(to panel: NSView) {
        let host = NSHostingView(rootView: DownloadTriggerView(state: self))
        host.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        panel.addSubview(host)
    }
}

private struct DownloadTriggerView: View {
    @ObservedObject var state: DownloadTriggerState

    var body: some View {
        Color.clear.translationTask(state.configuration) { @Sendable [state] session in
            let installed: Bool
            do {
                try await session.prepareTranslation()
                installed = true
            } catch {
                installed = false
            }
            await MainActor.run {
                if !Task.isCancelled { state.finished?(installed) }
            }
        }
    }
}
