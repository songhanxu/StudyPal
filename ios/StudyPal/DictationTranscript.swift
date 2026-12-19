import Foundation

/// Speech can revise an in-progress phrase or start a new one after a pause.
struct DictationTranscript {
    struct Update: Sendable {
        let text: String
        var startTime: TimeInterval?
        var endTime: TimeInterval?
        var hasMetadata = false
    }

    private var previousPhrases: [String] = []
    private var current: Update?

    var text: String {
        (previousPhrases + [current?.text].compactMap { $0 }).joined(separator: " ")
    }

    mutating func receive(_ incoming: Update) {
        let words = Self.comparisonText(incoming.text)
        guard !words.isEmpty else { return }
        guard let current else {
            self.current = incoming
            return
        }

        let currentWords = Self.comparisonText(current.text)
        let startsNewPhrase = incoming.startTime.map { start in
            current.endTime.map { start >= $0 + 0.15 } ?? false
        } ?? false

        if startsNewPhrase {
            previousPhrases.append(current.text)
            self.current = incoming
            return
        }

        // Some callbacks return the full transcript again after a phrase-only update.
        if !previousPhrases.isEmpty, words.hasPrefix(Self.comparisonText(text)) {
            previousPhrases.removeAll()
            self.current = incoming
            return
        }

        if words.hasPrefix(currentWords) {
            // Keep the last available timing and boundary hint on equivalent text.
            var revision = incoming
            if words == currentWords {
                revision.startTime = revision.startTime ?? current.startTime
                revision.endTime = revision.endTime ?? current.endTime
                revision.hasMetadata = revision.hasMetadata || current.hasMetadata
            }
            self.current = revision
            return
        }

        // A short final result can repeat only the end of the preceding preview.
        if currentWords.hasPrefix(words) || currentWords.hasSuffix(words) {
            return
        }

        let commonPrefix = zip(currentWords, words).prefix(while: { $0 == $1 }).count
        let shorterCount = min(currentWords.count, words.count)
        let looksLikeRevision = commonPrefix >= 2 && commonPrefix * 2 >= shorterCount
        if !current.hasMetadata && looksLikeRevision {
            self.current = incoming
        } else {
            previousPhrases.append(current.text)
            self.current = incoming
        }
    }

    private static func comparisonText(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
