import Foundation

public enum SpokenTextFormatter {
    private static let punctuationToStrip = CharacterSet(
        charactersIn: ".,!?;:\"'()[]{}…—–-_/\\@#$%^&*+=|~`।॥•·"
    )

    private static let englishFillers: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "well", "okay", "ok", "sure", "yes", "no",
        "yeah", "yep", "nope", "right", "hmm", "hm", "um", "uh", "oh", "ah", "i", "you", "we",
        "is", "are", "was", "were", "be", "been", "it", "this", "that", "just", "like", "actually",
        "basically", "literally", "please", "thanks", "thank", "sorry", "hey", "hi", "hello"
    ]

    /// Keeps only speakable letters, numbers, and spaces. Strips emojis, symbols, URLs, and markdown.
    public static func plainText(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "```[^`]*```", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "`[^`]+`", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\[[^\]]*\]\([^)]*\)"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\bwww\.\S+"#, with: " ", options: .regularExpression)

        var cleaned = ""
        cleaned.reserveCapacity(result.utf16.count)
        var needsSpace = false

        for character in result {
            if character.isWhitespace {
                needsSpace = !cleaned.isEmpty
                continue
            }
            if character.isEmojiLike {
                needsSpace = !cleaned.isEmpty
                continue
            }
            guard character.isSpeakableScalar else { continue }

            if needsSpace, cleaned.last != " " {
                cleaned.append(" ")
            }
            needsSpace = false
            cleaned.append(character)
        }

        return cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strips punctuation and markdown so TTS does not read symbols aloud.
    public static func forTTS(_ text: String) -> String {
        let plain = plainText(text)
        var cleaned = ""
        cleaned.reserveCapacity(plain.utf16.count)
        for character in plain {
            if character.unicodeScalars.allSatisfy({ punctuationToStrip.contains($0) }) {
                if !cleaned.isEmpty, cleaned.last != " " {
                    cleaned.append(" ")
                }
                continue
            }
            cleaned.append(character)
        }

        return cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes common English filler words from Hindi responses.
    public static func sanitizeHindiResponse(_ text: String) -> String {
        let normalized = plainText(text)
        let words = normalized.split(whereSeparator: \.isWhitespace)
        let filtered = words.filter { word in
            let token = String(word).trimmingCharacters(in: punctuationToStrip.union(.whitespacesAndNewlines))
            guard !token.isEmpty else { return false }
            if containsDevanagari(token) { return true }
            if token.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," || $0 == "-" }) {
                return true
            }
            return !englishFillers.contains(token.lowercased())
        }
        return filtered.joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func prepareForSpeech(_ text: String, hindiMode: Bool) -> String {
        let source = hindiMode ? sanitizeHindiResponse(text) : plainText(text)
        return forTTS(source)
    }

    public static func forDisplay(_ text: String, hindiMode: Bool) -> String {
        hindiMode ? sanitizeHindiResponse(text) : plainText(text)
    }

    private static func containsDevanagari(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
    }
}

private extension Character {
    var isEmojiLike: Bool {
        unicodeScalars.contains { scalar in
            scalar.properties.isEmoji && (scalar.value > 0x238C || scalar.properties.isEmojiPresentation)
        }
    }

    var isSpeakableScalar: Bool {
        unicodeScalars.allSatisfy { scalar in
            if scalar.properties.isEmoji { return false }
            if CharacterSet.decimalDigits.contains(scalar) { return true }
            if (0x0900...0x097F).contains(scalar.value) { return true }
            if CharacterSet.letters.contains(scalar) { return true }
            return false
        }
    }
}
