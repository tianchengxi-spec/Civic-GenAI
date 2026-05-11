import Foundation
import NaturalLanguage

// MARK: - LocalLM
//
// A small language model running entirely on-device using Apple's
// NaturalLanguage framework. We use:
//
//  • `NLEmbedding.sentenceEmbedding(for: .english)` — a 512-dim sentence
//     embedding model that ships with macOS. No download required.
//  • `NLTagger` (lexical class + lemma) for keyword extraction.
//
// This is used to:
//  1. Embed each community voice into a vector
//  2. Compute cosine similarity to each discovered theme's centroid
//  3. Extract noun-keywords as tags
//  4. Rank Open Library books by semantic similarity to a theme

final class LocalLM: @unchecked Sendable {
    static let shared = LocalLM()

    private let sentenceEmbedding: NLEmbedding?

    // Embedding cache (text → vector)
    private var cache: [String: [Double]] = [:]
    private let cacheLock = NSLock()

    private init() {
        self.sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
    }

    var isAvailable: Bool { sentenceEmbedding != nil }

    var dimension: Int { sentenceEmbedding?.dimension ?? 0 }

    // MARK: Embedding

    func embed(_ text: String) -> [Double]? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }

        cacheLock.lock()
        if let cached = cache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let emb = sentenceEmbedding,
              let vec = emb.vector(for: text) else { return nil }

        cacheLock.lock()
        cache[key] = vec
        cacheLock.unlock()
        return vec
    }

    func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na  += a[i] * a[i]
            nb  += b[i] * b[i]
        }
        let denom = (na.squareRoot()) * (nb.squareRoot())
        return denom > 0 ? dot / denom : 0
    }

    /// Compute centroid (mean) of a list of vectors.
    func centroid(_ vectors: [[Double]]) -> [Double]? {
        guard let first = vectors.first else { return nil }
        var c = [Double](repeating: 0, count: first.count)
        for v in vectors {
            guard v.count == c.count else { continue }
            for i in 0..<c.count { c[i] += v[i] }
        }
        for i in 0..<c.count { c[i] /= Double(vectors.count) }
        return c
    }

    // MARK: Keyword extraction

    /// Extract up to `max` salient keywords (lemma'd nouns and proper nouns).
    func extractKeywords(from text: String, max: Int = 4) -> [String] {
        let stop: Set<String> = [
            "thing", "things", "people", "person", "year", "years",
            "day", "time", "way", "lot", "kind", "place", "one",
            "anyone", "someone", "everyone", "nothing", "everything",
            "library", "delft", "dok"
        ]

        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        let range = text.startIndex..<text.endIndex

        var keywords: [String] = []
        var seen = Set<String>()

        tagger.enumerateTags(
            in: range,
            unit: .word,
            scheme: .lexicalClass,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, tokenRange in
            guard keywords.count < max else { return false }
            guard let tag, tag == .noun || tag == .otherWord || tag == .placeName || tag == .organizationName else {
                return true
            }
            // Get lemma if available
            let lemmaTag = tagger.tag(at: tokenRange.lowerBound, unit: .word, scheme: .lemma).0
            let raw = String(text[tokenRange]).lowercased()
            let lemma = lemmaTag?.rawValue.lowercased() ?? raw
            let word = lemma.isEmpty ? raw : lemma
            guard word.count >= 3, !stop.contains(word), !seen.contains(word) else {
                return true
            }
            seen.insert(word)
            keywords.append(word)
            return true
        }
        return keywords
    }

    // MARK: Theme scoring

    /// For a piece of text, score it against every supplied theme.
    /// `themeCentroids` maps each theme to its precomputed centroid vector.
    func scoreAgainstThemes(text: String,
                            themeCentroids: [IdeaTheme: [Double]]) -> [IdeaTheme: Double] {
        guard let qv = embed(text) else { return [:] }
        var scores: [IdeaTheme: Double] = [:]
        for (theme, c) in themeCentroids {
            scores[theme] = cosineSimilarity(qv, c)
        }
        return scores
    }

    // MARK: Book ranking

    /// Rank books by semantic similarity to a theme context string.
    func rankBooks(_ books: [Book], byThemeContext context: String) -> [Book] {
        guard let qv = embed(context) else { return books }
        let scored: [(Book, Double)] = books.map { book in
            let bookText = "\(book.title). \(book.author)"
            let bv = embed(bookText)
            let sim = bv.flatMap { Optional(cosineSimilarity(qv, $0)) } ?? 0
            return (book, sim)
        }
        return scored.sorted { $0.1 > $1.1 }.map { $0.0 }
    }
}
