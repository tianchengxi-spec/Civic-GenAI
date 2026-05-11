import Foundation
import SwiftUI

// MARK: - Open Library API Service
//
// Docs: https://openlibrary.org/developers/api
// We use the Search endpoint with `subject:` filters to get books that
// match each community-discovered theme.

enum OpenLibraryError: Error {
    case invalidURL
    case requestFailed(Int)
    case decodingFailed
}

struct OpenLibraryService {

    /// Search query subjects per theme — multiple subjects are OR-combined
    /// so each theme returns a diverse but on-topic shelf.
    static func subjects(for theme: IdeaTheme) -> [String] {
        switch theme {
        case .loneliness:
            return ["loneliness", "social isolation", "community life", "belonging"]
        case .sustainability:
            return ["sustainability", "climate change", "ecology", "environmental protection"]
        case .digitalAccess:
            return ["digital divide", "computer literacy", "internet", "technology and society"]
        case .youthEducation:
            return ["education", "children's literature", "youth", "literacy"]
        case .cultureIdentity:
            return ["cultural identity", "multiculturalism", "immigration", "ethnic identity"]
        }
    }

    /// Fetch a book shelf for a theme from Open Library.
    static func fetchBooks(for theme: IdeaTheme, limit: Int = 12) async throws -> [Book] {
        // Build a search query that ORs the theme's subjects.
        // Open Library accepts: subject:"foo" OR subject:"bar"
        let subjectClauses = subjects(for: theme).map { subj -> String in
            // Quote multi-word subjects
            let trimmed = subj.trimmingCharacters(in: .whitespaces)
            return "subject:\"\(trimmed)\""
        }
        let query = subjectClauses.joined(separator: " OR ")

        var components = URLComponents(string: "https://openlibrary.org/search.json")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "fields", value: "key,title,author_name,cover_i,first_publish_year,language"),
            // Prefer books with covers
            URLQueryItem(name: "has_fulltext", value: "false")
        ]

        guard let url = components.url else { throw OpenLibraryError.invalidURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("VoiceGarden/1.0 (DOK Library Delft prototype)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OpenLibraryError.requestFailed((response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)

        // Filter to docs with a cover and at least one author, then convert to Book.
        let books: [Book] = decoded.docs.compactMap { doc -> Book? in
            guard let title = doc.title,
                  let coverID = doc.cover_i else { return nil }
            let author = doc.author_name?.first ?? "Unknown"
            return Book(
                title: title,
                author: author,
                coverColor: theme.color.opacity(0.6),  // fallback if image fails
                theme: theme,
                annotation: "",
                coverID: coverID,
                olKey: doc.key,
                firstPublishYear: doc.first_publish_year
            )
        }

        // De-dupe by title+author
        var seen = Set<String>()
        let unique = books.filter { b in
            let key = "\(b.title.lowercased())|\(b.author.lowercased())"
            if seen.contains(key) { return false }
            seen.insert(key); return true
        }

        return Array(unique.prefix(limit))
    }
}

// MARK: - Decoding

private struct SearchResponse: Decodable {
    let docs: [Doc]
}

private struct Doc: Decodable {
    let key: String?
    let title: String?
    let author_name: [String]?
    let cover_i: Int?
    let first_publish_year: Int?
    let language: [String]?
}
