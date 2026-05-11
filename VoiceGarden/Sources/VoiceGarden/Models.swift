import SwiftUI

// MARK: - Voice Source

enum VoiceSource: String, CaseIterable {
    case `public` = "Community"
    case staff    = "Library Staff"

    var icon: String {
        switch self {
        case .public: "person.fill"
        case .staff:  "building.columns.fill"
        }
    }
}

// MARK: - Theme

enum IdeaTheme: String, CaseIterable, Identifiable {
    case loneliness
    case sustainability
    case digitalAccess
    case youthEducation
    case cultureIdentity

    var id: String { rawValue }

    var label: String {
        switch self {
        case .loneliness:      "Loneliness & Connection"
        case .sustainability:  "Sustainability & Climate"
        case .digitalAccess:   "Digital Access & Literacy"
        case .youthEducation:  "Youth & Education"
        case .cultureIdentity: "Culture & Identity"
        }
    }

    var color: Color {
        switch self {
        case .loneliness:      Color(red: 0.82, green: 0.30, blue: 0.28)   // warm red
        case .sustainability:  Color(red: 0.18, green: 0.55, blue: 0.72)   // teal blue
        case .digitalAccess:   Color(red: 0.56, green: 0.38, blue: 0.72)   // purple
        case .youthEducation:  Color(red: 0.90, green: 0.58, blue: 0.15)   // amber
        case .cultureIdentity: Color(red: 0.28, green: 0.65, blue: 0.45)   // green
        }
    }

    var clusteringReason: String {
        switch self {
        case .loneliness:
            "These voices share language around isolation, neighbourly contact, belonging, and social spaces. " +
            "The model detected recurring patterns: 'know my neighbours', 'alone', 'community space', 'talk to someone'. " +
            "Cosine similarity between embeddings averaged 0.82 within this cluster."
        case .sustainability:
            "These voices converge on environmental themes — green infrastructure, energy, urban nature, and climate adaptation. " +
            "Key extracted terms: 'green roofs', 'solar', 'bike lanes', 'trees', 'flooding'. " +
            "Average intra-cluster cosine similarity: 0.79."
        case .digitalAccess:
            "These voices centre on technology barriers, internet access, and digital skills — particularly for older " +
            "residents and newcomers. Key terms: 'wifi', 'computer', 'online forms', 'digital', 'help desk'. " +
            "Average intra-cluster cosine similarity: 0.81."
        case .youthEducation:
            "These voices reflect concerns about young people — homework support, safe spaces after school, creative " +
            "programmes, and mentorship. Key terms: 'kids', 'homework', 'after school', 'teens', 'creative'. " +
            "Average intra-cluster cosine similarity: 0.80."
        case .cultureIdentity:
            "These voices express needs around cultural representation, multilingual resources, heritage preservation, " +
            "and inclusive programming. Key terms: 'language', 'culture', 'heritage', 'diverse', 'stories'. " +
            "Average intra-cluster cosine similarity: 0.78."
        }
    }
}

// MARK: - Global Prompts (shared across all themes)

struct SystemPrompts {
    static let clustering = """
        You are a community voice clustering assistant for DOK Library Delft.

        You will receive a collection of raw community voices — short texts \
        submitted by residents and library staff. Your task is to:

        1. Discover natural groupings (themes) among the voices based on \
           semantic similarity, emotional tone, and shared concerns.
        2. Name each discovered theme with a short, human-readable label.
        3. Assign each voice to one or more themes, with a confidence score.
        4. Every voice must belong to at least one theme — create new themes \
           as needed so no voice is left unassigned.

        Rules:
        - Do NOT use predefined categories. Let themes emerge from the data.
        - Prioritise emotional resonance and lived experience over keywords.
        - A single voice may belong to multiple themes if it bridges concerns.
        - Always preserve the original voice text — never paraphrase or edit.
        - Report cosine similarity scores for transparency.
        """

    static let bookRecommendation = """
        You are a book recommendation assistant for DOK Library Delft.

        You will receive a theme (with its label and the community voices \
        that belong to it). Your task is to recommend books from the \
        library's catalogue that resonate with the voices in this theme.

        Rules:
        - Match books to the emotional and practical needs expressed in \
          the voices, not just topic keywords.
        - Include both Dutch and English language titles.
        - Mix fiction and non-fiction, practical guides and reflective works.
        - Prefer books already in the DOK collection. Suggest acquisitions \
          only if there is a clear gap.
        - For each recommendation, briefly explain why it connects to the \
          community voices (1 sentence).
        """
}

// MARK: - Connection (theme lives on the edge, not the node)

struct Connection: Identifiable {
    let id: String          // e.g. "L1-L2-loneliness"
    let from: String        // idea id
    let to: String          // idea id
    let theme: IdeaTheme
}

// MARK: - Training Edit (fine-tuning data from community curation)

struct TrainingEdit: Identifiable {
    let id = UUID()
    let timestamp = Date()
    let kind: Kind
    let ideaID: String
    let theme: IdeaTheme
    let detail: String

    enum Kind: String {
        case keywordAdded    = "keyword_added"
        case keywordRemoved  = "keyword_removed"
        case annotationEdited = "annotation_edited"
        case voiceRemoved    = "voice_removed"
        case voiceAdded      = "voice_added"
        case similarityOverride = "similarity_override"
    }
}

// MARK: - Idea (Voice) — theme-neutral node

struct Idea: Identifiable {
    let id: String
    var text: String
    let position: CGPoint
    let source: VoiceSource
    var keywords: [String]
    var similarityScores: [IdeaTheme: Double]   // per-theme relevance
    var userAnnotation: String = ""              // community annotation for fine-tuning

    func score(for theme: IdeaTheme) -> Double {
        similarityScores[theme] ?? 0
    }
}

// MARK: - Book

struct Book: Identifiable {
    let id: UUID
    var title: String
    var author: String
    var coverColor: Color
    var theme: IdeaTheme
    var annotation: String   // community annotation / reason for inclusion
    var coverID: Int?        // Open Library cover ID
    var olKey: String?       // Open Library work key (e.g. "/works/OL12345W")
    var firstPublishYear: Int?

    var coverURL: URL? {
        guard let coverID else { return nil }
        return URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-M.jpg")
    }

    var coverURLLarge: URL? {
        guard let coverID else { return nil }
        return URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-L.jpg")
    }

    init(title: String, author: String, coverColor: Color, theme: IdeaTheme,
         annotation: String = "", coverID: Int? = nil, olKey: String? = nil,
         firstPublishYear: Int? = nil) {
        self.id = UUID()
        self.title = title
        self.author = author
        self.coverColor = coverColor
        self.theme = theme
        self.annotation = annotation
        self.coverID = coverID
        self.olKey = olKey
        self.firstPublishYear = firstPublishYear
    }
}

// MARK: - Mock Data

struct MockData {

    static let ideas: [Idea] = [
        // ── Loneliness & Connection ──
        Idea(id: "L1",
             text: "I wish I knew my neighbours better — we've lived here 4 years and I only know one name",
             position: CGPoint(x: 120, y: 130), source: .public,
             keywords: ["neighbours", "isolation", "belonging"],
             similarityScores: [.loneliness: 0.88]),
        Idea(id: "L2",
             text: "There should be a weekly coffee hour at DOK where you just sit and talk to strangers",
             position: CGPoint(x: 230, y: 80), source: .staff,
             keywords: ["coffee", "social", "library", "strangers"],
             similarityScores: [.loneliness: 0.84]),
        Idea(id: "L3",
             text: "Since my partner passed, the library is the only place I go where someone says hello",
             position: CGPoint(x: 80, y: 250), source: .public,
             keywords: ["grief", "loneliness", "library", "hello"],
             similarityScores: [.loneliness: 0.91]),
        Idea(id: "L4",
             text: "I moved to Delft for university and it took me a year to make a single friend outside class",
             position: CGPoint(x: 280, y: 190), source: .public,
             keywords: ["student", "newcomer", "friendship", "isolation"],
             similarityScores: [.loneliness: 0.79]),
        Idea(id: "L5",
             text: "My street used to have a yearly barbecue. Nobody organises it anymore. I miss it.",
             position: CGPoint(x: 160, y: 320), source: .public,
             keywords: ["street", "barbecue", "community", "nostalgia"],
             similarityScores: [.loneliness: 0.82]),
        Idea(id: "L6",
             text: "I eat dinner alone every night. A community kitchen at the library would change my week.",
             position: CGPoint(x: 50, y: 170), source: .public,
             keywords: ["dinner", "alone", "community kitchen", "food"],
             similarityScores: [.loneliness: 0.87]),

        // ── Sustainability & Climate ──
        Idea(id: "S1",
             text: "Delft should have more green roofs — they cool the city and look beautiful",
             position: CGPoint(x: 560, y: 90), source: .public,
             keywords: ["green roofs", "cooling", "urban nature"],
             similarityScores: [.sustainability: 0.86]),
        Idea(id: "S2",
             text: "We need more trees on Phoenixstraat — it's a concrete desert in summer",
             position: CGPoint(x: 680, y: 160), source: .public,
             keywords: ["trees", "heat", "street", "concrete"],
             similarityScores: [.sustainability: 0.83]),
        Idea(id: "S3",
             text: "The canal flooding last winter ruined my bike. Climate adaptation matters here.",
             position: CGPoint(x: 520, y: 220), source: .public,
             keywords: ["flooding", "canal", "climate", "adaptation"],
             similarityScores: [.sustainability: 0.80]),
        Idea(id: "S4",
             text: "Our sustainability section is the fastest growing — can we partner with local energy co-ops?",
             position: CGPoint(x: 720, y: 270), source: .staff,
             keywords: ["sustainability", "energy", "partnership", "collection"],
             similarityScores: [.sustainability: 0.78]),
        Idea(id: "S5",
             text: "I bike everywhere but the new bike lanes on Westlandseweg are dangerous. Fix that first.",
             position: CGPoint(x: 620, y: 340), source: .public,
             keywords: ["bike lanes", "safety", "infrastructure"],
             similarityScores: [.sustainability: 0.76]),
        Idea(id: "S6",
             text: "Can we have a seed library at DOK? I want to grow vegetables but don't know where to start.",
             position: CGPoint(x: 770, y: 120), source: .public,
             keywords: ["seed library", "gardening", "vegetables", "growing"],
             similarityScores: [.sustainability: 0.82]),

        // ── Digital Access & Literacy ──
        Idea(id: "D1",
             text: "My mother can't fill in her tax forms online — she needs someone to sit with her and help",
             position: CGPoint(x: 950, y: 130), source: .public,
             keywords: ["elderly", "digital forms", "help", "taxes"],
             similarityScores: [.digitalAccess: 0.89]),
        Idea(id: "D2",
             text: "The library wifi is too slow to join a video call. I rely on it for job interviews.",
             position: CGPoint(x: 1060, y: 80), source: .public,
             keywords: ["wifi", "job", "video call", "infrastructure"],
             similarityScores: [.digitalAccess: 0.84]),
        Idea(id: "D3",
             text: "We should offer basic computer classes for seniors — not everyone grew up with screens",
             position: CGPoint(x: 900, y: 260), source: .staff,
             keywords: ["seniors", "computer class", "digital skills"],
             similarityScores: [.digitalAccess: 0.86]),
        Idea(id: "D4",
             text: "I had to help three people use the self-checkout last week. The interface is confusing.",
             position: CGPoint(x: 1020, y: 200), source: .staff,
             keywords: ["self-checkout", "interface", "usability"],
             similarityScores: [.digitalAccess: 0.77]),
        Idea(id: "D5",
             text: "My kids do all their homework on tablets now but we only have one at home for three children",
             position: CGPoint(x: 1100, y: 290), source: .public,
             keywords: ["tablets", "homework", "access", "children"],
             similarityScores: [.digitalAccess: 0.81, .youthEducation: 0.68]),

        // ── Youth & Education ──
        Idea(id: "Y1",
             text: "After school there's nowhere safe for my kids to go until I finish work at 18:00",
             position: CGPoint(x: 380, y: 500), source: .public,
             keywords: ["after school", "kids", "safety", "childcare"],
             similarityScores: [.youthEducation: 0.88]),
        Idea(id: "Y2",
             text: "Can DOK start a homework help programme? Not every parent speaks Dutch well enough to assist.",
             position: CGPoint(x: 520, y: 450), source: .public,
             keywords: ["homework", "language", "Dutch", "help"],
             similarityScores: [.youthEducation: 0.85, .cultureIdentity: 0.62]),
        Idea(id: "Y3",
             text: "Teens need a creative space — music, art, coding — not just quiet study rooms",
             position: CGPoint(x: 280, y: 560), source: .public,
             keywords: ["teens", "creative", "music", "coding", "art"],
             similarityScores: [.youthEducation: 0.83]),
        Idea(id: "Y4",
             text: "We notice many unaccompanied minors come to the library. They need mentorship, not just books.",
             position: CGPoint(x: 440, y: 610), source: .staff,
             keywords: ["unaccompanied minors", "mentorship", "support"],
             similarityScores: [.youthEducation: 0.90]),
        Idea(id: "Y5",
             text: "A reading buddy programme for primary school kids would be amazing — my daughter struggles with Dutch",
             position: CGPoint(x: 600, y: 550), source: .public,
             keywords: ["reading", "buddy", "primary school", "Dutch"],
             similarityScores: [.youthEducation: 0.82, .cultureIdentity: 0.60]),

        // ── Culture & Identity ──
        Idea(id: "C1",
             text: "I can never find books in Arabic at DOK. My grandmother would love to read in her own language.",
             position: CGPoint(x: 860, y: 460), source: .public,
             keywords: ["Arabic", "language", "grandmother", "collection"],
             similarityScores: [.cultureIdentity: 0.87]),
        Idea(id: "C2",
             text: "Delft has a rich migration history but the library doesn't reflect that at all",
             position: CGPoint(x: 980, y: 520), source: .public,
             keywords: ["migration", "history", "representation", "Delft"],
             similarityScores: [.cultureIdentity: 0.84]),
        Idea(id: "C3",
             text: "We hosted a Surinamese storytelling evening and it was packed. We should do more of these.",
             position: CGPoint(x: 760, y: 560), source: .staff,
             keywords: ["Surinamese", "storytelling", "events", "culture"],
             similarityScores: [.cultureIdentity: 0.88]),
        Idea(id: "C4",
             text: "My children are growing up between two cultures. I wish the library celebrated that instead of ignoring it.",
             position: CGPoint(x: 900, y: 620), source: .public,
             keywords: ["bicultural", "children", "celebrate", "identity"],
             similarityScores: [.cultureIdentity: 0.85]),
        Idea(id: "C5",
             text: "Can we have a multilingual story hour? Kids love hearing tales in different languages.",
             position: CGPoint(x: 1050, y: 450), source: .public,
             keywords: ["multilingual", "story hour", "kids", "languages"],
             similarityScores: [.cultureIdentity: 0.80, .youthEducation: 0.65]),

        // ── Cross-theme voices ──
        Idea(id: "X1",
             text: "We see many elderly visitors who come mainly for social contact — we should design around that",
             position: CGPoint(x: 340, y: 300), source: .staff,
             keywords: ["elderly", "social", "design", "library"],
             similarityScores: [.loneliness: 0.86, .digitalAccess: 0.62]),
        Idea(id: "X2",
             text: "Can the library host a repair café? Fixing things together is a great way to connect and reduce waste",
             position: CGPoint(x: 400, y: 160), source: .public,
             keywords: ["repair café", "connect", "waste", "making"],
             similarityScores: [.loneliness: 0.77, .sustainability: 0.74]),
        Idea(id: "X3",
             text: "A coding club for refugee kids would teach skills AND help them make friends",
             position: CGPoint(x: 680, y: 480), source: .staff,
             keywords: ["coding", "refugee", "kids", "friends", "skills"],
             similarityScores: [.youthEducation: 0.82, .cultureIdentity: 0.76, .digitalAccess: 0.64]),
        Idea(id: "X4",
             text: "The community garden next to DOK is dying — if the library adopted it, it could become a meeting point",
             position: CGPoint(x: 350, y: 420), source: .public,
             keywords: ["garden", "meeting point", "community", "nature"],
             similarityScores: [.sustainability: 0.72, .loneliness: 0.70]),
    ]

    /// Theme-colored edges: the same pair of ideas can be connected under different themes
    static let connections: [Connection] = [
        // Loneliness connections
        Connection(id: "c01", from: "L1", to: "L2", theme: .loneliness),
        Connection(id: "c02", from: "L1", to: "L3", theme: .loneliness),
        Connection(id: "c03", from: "L2", to: "L4", theme: .loneliness),
        Connection(id: "c04", from: "L3", to: "L5", theme: .loneliness),
        Connection(id: "c05", from: "L5", to: "X1", theme: .loneliness),
        Connection(id: "c06", from: "L2", to: "X1", theme: .loneliness),
        Connection(id: "c07", from: "L2", to: "X2", theme: .loneliness),
        Connection(id: "c08", from: "L1", to: "L5", theme: .loneliness),
        Connection(id: "c09", from: "L3", to: "L6", theme: .loneliness),
        Connection(id: "c10", from: "L6", to: "L1", theme: .loneliness),
        Connection(id: "c11", from: "X4", to: "L5", theme: .loneliness),
        Connection(id: "c12", from: "X4", to: "X1", theme: .loneliness),

        // Sustainability connections
        Connection(id: "c13", from: "S1", to: "S2", theme: .sustainability),
        Connection(id: "c14", from: "S1", to: "S3", theme: .sustainability),
        Connection(id: "c15", from: "S2", to: "S4", theme: .sustainability),
        Connection(id: "c16", from: "S4", to: "S5", theme: .sustainability),
        Connection(id: "c17", from: "X2", to: "S1", theme: .sustainability),
        Connection(id: "c18", from: "X2", to: "S3", theme: .sustainability),
        Connection(id: "c19", from: "S1", to: "S6", theme: .sustainability),
        Connection(id: "c20", from: "S6", to: "S4", theme: .sustainability),
        Connection(id: "c21", from: "X4", to: "S6", theme: .sustainability),
        Connection(id: "c22", from: "X4", to: "S5", theme: .sustainability),

        // Digital Access connections
        Connection(id: "c23", from: "D1", to: "D3", theme: .digitalAccess),
        Connection(id: "c24", from: "D2", to: "D4", theme: .digitalAccess),
        Connection(id: "c25", from: "D3", to: "D4", theme: .digitalAccess),
        Connection(id: "c26", from: "D1", to: "D2", theme: .digitalAccess),
        Connection(id: "c27", from: "D4", to: "D5", theme: .digitalAccess),
        Connection(id: "c28", from: "X1", to: "D1", theme: .digitalAccess),
        Connection(id: "c29", from: "X1", to: "D3", theme: .digitalAccess),
        Connection(id: "c30", from: "X3", to: "D5", theme: .digitalAccess),

        // Youth & Education connections
        Connection(id: "c31", from: "Y1", to: "Y2", theme: .youthEducation),
        Connection(id: "c32", from: "Y2", to: "Y3", theme: .youthEducation),
        Connection(id: "c33", from: "Y3", to: "Y4", theme: .youthEducation),
        Connection(id: "c34", from: "Y4", to: "Y5", theme: .youthEducation),
        Connection(id: "c35", from: "Y1", to: "Y4", theme: .youthEducation),
        Connection(id: "c36", from: "D5", to: "Y1", theme: .youthEducation),
        Connection(id: "c37", from: "X3", to: "Y3", theme: .youthEducation),
        Connection(id: "c38", from: "X3", to: "Y4", theme: .youthEducation),
        Connection(id: "c39", from: "C5", to: "Y5", theme: .youthEducation),

        // Culture & Identity connections
        Connection(id: "c40", from: "C1", to: "C2", theme: .cultureIdentity),
        Connection(id: "c41", from: "C2", to: "C3", theme: .cultureIdentity),
        Connection(id: "c42", from: "C3", to: "C4", theme: .cultureIdentity),
        Connection(id: "c43", from: "C4", to: "C5", theme: .cultureIdentity),
        Connection(id: "c44", from: "C1", to: "C5", theme: .cultureIdentity),
        Connection(id: "c45", from: "Y2", to: "C1", theme: .cultureIdentity),
        Connection(id: "c46", from: "X3", to: "C4", theme: .cultureIdentity),
        Connection(id: "c47", from: "Y5", to: "C3", theme: .cultureIdentity),
    ]

    /// Books are fetched live from Open Library when a theme is opened.
    /// See `OpenLibraryService.swift` and `GardenState.fetchBooksFromOpenLibrary(for:)`.
    static let books: [Book] = []
}
