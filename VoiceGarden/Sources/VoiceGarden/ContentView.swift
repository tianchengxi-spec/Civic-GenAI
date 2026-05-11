import SwiftUI

@Observable
final class GardenState {
    var selectedTheme: IdeaTheme?
    var selectedIdea: Idea?
    var hoveredIdea: Idea?
    var themeChooserIdea: Idea?   // non-nil when showing multi-theme picker
    var activeTab: DetailTab = .books

    // Mutable data (community can curate)
    var ideas: [Idea] = MockData.ideas
    var connections: [Connection] = MockData.connections
    var books: [Book] = MockData.books

    // Open Library fetch state (per theme)
    enum FetchState: Equatable { case idle, loading, loaded, failed(String) }
    var bookFetchState: [IdeaTheme: FetchState] = [:]
    var fetchedThemes: Set<IdeaTheme> = []

    // Fine-tuning training data from community edits
    var trainingEdits: [TrainingEdit] = []

    // Pipeline controls (global — same for all themes)
    var clusteringPrompt: String = SystemPrompts.clustering
    var clusteringThreshold: Double = 0.45
    var clusteringTemperature: Double = 0.2
    var bookPrompt: String = SystemPrompts.bookRecommendation
    var bookTemperature: Double = 0.4
    var pendingFineTune: Bool = false
    var selectedBook: Book?

    // ── Garden Metaphor Mode ──
    /// Toggles the botanical garden visualization.
    var isGardenMode: Bool = false
    /// Planter Expertise (1..10) — controls clustering granularity.
    /// Low (Amateur) → few broad clusters · High (Professional) → many micro-clusters.
    /// Drives `clusteringThreshold` when in garden mode.
    var planterExpertise: Double = 5.0 {
        didSet {
            // Map 1..10 → 0.20..0.85 (more expertise = stricter threshold = smaller clusters)
            let normalized = (planterExpertise - 1.0) / 9.0
            clusteringThreshold = 0.20 + normalized * 0.65
        }
    }
    /// Gardener Climate (0..1) — controls flower variation (LLM temperature).
    /// Cold → uniform flowers · Warm → mutated, serendipitous flowers.
    var gardenerClimate: Double = 0.2 {
        didSet { clusteringTemperature = gardenerClimate }
    }
    /// When true, the Garden canvas shows the flat "All Reading Interests"
    /// expanded view; when false, it shows the 3D axonometric garden.
    var isGardenExpanded: Bool = false
    /// Hovered item in the garden view (idea, cluster, or book).
    var gardenHover: GardenHoverItem?

    enum GardenHoverItem: Equatable {
        case idea(String)         // idea id
        case cluster(Int)         // virtual cluster id
        case book(UUID)
    }

    // SmolLM (real on-device LLM) state
    var slmAvailableModels: [SmolLM.ModelInfo] = SmolLM.defaultModels()
    var slmSelectedModelID: String?
    var slmState: SmolLM.LoadState = .unloaded
    var slmIsClustering: Bool = false
    var slmIsTagging: Bool = false
    /// Increments when a clustering parameter changes — used to debounce recluster.
    var slmReclusterTrigger: Int = 0

    // Canvas pan
    var canvasOffset: CGSize = .zero
    var canvasDragOffset: CGSize = .zero   // live drag delta
    var totalCanvasOffset: CGSize {
        CGSize(width: canvasOffset.width + canvasDragOffset.width,
               height: canvasOffset.height + canvasDragOffset.height)
    }

    // MARK: - Helpers

    /// Themes for an idea (derived from connections)
    func themes(for idea: Idea) -> Set<IdeaTheme> {
        Set(connections.filter { $0.from == idea.id || $0.to == idea.id }.map(\.theme))
    }

    /// All ideas that participate in a given theme
    func ideasForTheme(_ theme: IdeaTheme) -> [Idea] {
        let ids = Set(connections.filter { $0.theme == theme }.flatMap { [$0.from, $0.to] })
        return ideas.filter { ids.contains($0.id) }
    }

    /// Remove an idea from a theme (delete its connections for that theme)
    func removeIdea(_ ideaID: String, from theme: IdeaTheme) {
        connections.removeAll { ($0.from == ideaID || $0.to == ideaID) && $0.theme == theme }
        trainingEdits.append(TrainingEdit(kind: .voiceRemoved, ideaID: ideaID, theme: theme,
                                          detail: "Removed from \(theme.label)"))
        pendingFineTune = true
    }

    /// Add an idea to a theme (create a connection to the nearest existing idea in that theme)
    func addIdea(_ ideaID: String, to theme: IdeaTheme) {
        // Find an existing node in the theme to connect to
        let themeIDs = Set(connections.filter { $0.theme == theme }.flatMap { [$0.from, $0.to] })
        let target = themeIDs.first ?? ideaID
        if target != ideaID {
            let newConn = Connection(id: "\(ideaID)-\(target)-\(theme.rawValue)",
                                     from: ideaID, to: target, theme: theme)
            connections.append(newConn)
        }
        trainingEdits.append(TrainingEdit(kind: .voiceAdded, ideaID: ideaID, theme: theme,
                                          detail: "Added to \(theme.label)"))
        pendingFineTune = true
    }

    /// Binding for a mutable idea by ID
    func ideaBinding(for id: String) -> Binding<Idea> {
        Binding(
            get: { self.ideas.first { $0.id == id } ?? Idea(id: "", text: "", position: .zero, source: .public, keywords: [], similarityScores: [:]) },
            set: { newValue in
                if let idx = self.ideas.firstIndex(where: { $0.id == id }) {
                    self.ideas[idx] = newValue
                }
            }
        )
    }

    /// Total training data count
    var trainingDataCount: Int {
        trainingEdits.count + books.filter { !$0.annotation.isEmpty }.count
    }

    // MARK: - Real on-device SLM (llama.cpp / GGUF)

    /// Begin loading the selected SLM. Pass nil to use the first available.
    @MainActor
    func loadSLM(_ id: String? = nil) async {
        guard let info = slmAvailableModels.first(where: { $0.id == (id ?? slmSelectedModelID) })
                ?? slmAvailableModels.first else {
            slmState = .failed("No GGUF models found in /models")
            return
        }
        slmSelectedModelID = info.id
        slmState = .loading(0)

        // Stream state changes from the actor
        Task.detached { @Sendable in
            for await s in SmolLM.shared.stateStream() {
                await MainActor.run { self.slmState = s }
            }
        }
        await SmolLM.shared.load(info)
    }

    /// Use the SLM to generate tags for one idea.
    @MainActor
    func regenerateTags(for ideaID: String) async {
        guard slmState == .ready else { return }
        guard let idx = ideas.firstIndex(where: { $0.id == ideaID }) else { return }
        let text = ideas[idx].text

        slmIsTagging = true
        let temp = Float(clusteringTemperature)
        let tags = await SmolLM.shared.generateTags(for: text, temperature: temp)
        slmIsTagging = false

        if let tags, !tags.isEmpty {
            ideas[idx].keywords = tags
            trainingEdits.append(TrainingEdit(
                kind: .keywordAdded, ideaID: ideaID, theme: .loneliness,
                detail: "SLM regenerated tags: \(tags.joined(separator: ", "))"))
            pendingFineTune = true
        }
    }

    /// Use the SLM to generate tags for all ideas missing them
    /// (or all ideas if `all` is true). Runs sequentially.
    @MainActor
    func regenerateAllTags(all: Bool = false) async {
        guard slmState == .ready else { return }
        slmIsTagging = true
        defer { slmIsTagging = false }

        let temp = Float(clusteringTemperature)
        for i in 0..<ideas.count {
            if !all && !ideas[i].keywords.isEmpty { continue }
            if let tags = await SmolLM.shared.generateTags(for: ideas[i].text, temperature: temp),
               !tags.isEmpty {
                ideas[i].keywords = tags
            }
        }
    }

    /// Recluster all voices using the SLM. For each voice, ask the model to
    /// score it against every theme; voices with score ≥ `clusteringThreshold`
    /// get connected. Honours `clusteringTemperature`.
    @MainActor
    func reclusterWithSLM() async {
        guard slmState == .ready else {
            // Fall back to NLEmbedding-based recluster
            await reclusterAll()
            return
        }
        slmIsClustering = true
        defer { slmIsClustering = false }

        // Build a (theme → example voices) reference using current membership.
        // If a theme has no current voices, fall back to its label as the only hint.
        let themeRefs: [(label: String, themeKey: IdeaTheme, examples: [String])] =
            IdeaTheme.allCases.map { theme in
                let exs = ideasForTheme(theme).prefix(4).map { $0.text }
                return (label: theme.label, themeKey: theme, examples: Array(exs))
            }
        let labelToTheme = Dictionary(uniqueKeysWithValues: themeRefs.map { ($0.label, $0.themeKey) })

        let temp = Float(clusteringTemperature)
        let threshold = clusteringThreshold

        var newConnections: [Connection] = []
        var connID = 0

        // Score each idea
        for i in 0..<ideas.count {
            let scoreMap = await SmolLM.shared.scoreThemes(
                voice: ideas[i].text,
                themes: themeRefs.map { (label: $0.label, examples: $0.examples) },
                temperature: temp
            ) ?? [:]

            // Convert label-keyed map to theme-keyed scores
            var scores: [IdeaTheme: Double] = [:]
            for (label, score) in scoreMap {
                if let theme = labelToTheme[label] { scores[theme] = score }
                else {
                    // Fuzzy match — find the theme whose label contains/contained-by
                    if let theme = labelToTheme.first(where: {
                        $0.key.lowercased().contains(label.lowercased()) ||
                        label.lowercased().contains($0.key.lowercased())
                    })?.value {
                        scores[theme] = score
                    }
                }
            }
            ideas[i].similarityScores = scores
        }

        // Build connections per theme — same shape as embedding-based recluster
        for theme in IdeaTheme.allCases {
            let members = ideas.filter { ($0.similarityScores[theme] ?? 0) >= threshold }
            guard members.count >= 2 else { continue }
            let anchor = members.max { ($0.similarityScores[theme] ?? 0) < ($1.similarityScores[theme] ?? 0) }!
            for m in members where m.id != anchor.id {
                connID += 1
                newConnections.append(Connection(
                    id: "slm-\(theme.rawValue)-\(connID)",
                    from: anchor.id, to: m.id, theme: theme))
            }
        }

        connections = newConnections
        trainingEdits.append(TrainingEdit(
            kind: .similarityOverride, ideaID: "*", theme: IdeaTheme.allCases.first!,
            detail: "SLM recluster · threshold=\(String(format: "%.2f", threshold)) · temp=\(String(format: "%.2f", temp))"))
        pendingFineTune = true
    }

    /// Score a single voice against existing themes using the SLM.
    /// Returns scores per theme keyed by IdeaTheme.
    @MainActor
    func scoreWithSLM(voiceText: String) async -> [IdeaTheme: Double] {
        guard slmState == .ready else { return [:] }
        let themeRefs: [(label: String, themeKey: IdeaTheme, examples: [String])] =
            IdeaTheme.allCases.map { theme in
                let exs = ideasForTheme(theme).prefix(4).map { $0.text }
                return (label: theme.label, themeKey: theme, examples: Array(exs))
            }
        let labelToTheme = Dictionary(uniqueKeysWithValues: themeRefs.map { ($0.label, $0.themeKey) })

        let raw = await SmolLM.shared.scoreThemes(
            voice: voiceText,
            themes: themeRefs.map { (label: $0.label, examples: $0.examples) },
            temperature: Float(clusteringTemperature)
        ) ?? [:]

        var scores: [IdeaTheme: Double] = [:]
        for (label, score) in raw {
            if let theme = labelToTheme[label] { scores[theme] = score }
            else if let theme = labelToTheme.first(where: {
                $0.key.lowercased().contains(label.lowercased()) ||
                label.lowercased().contains($0.key.lowercased())
            })?.value {
                scores[theme] = score
            }
        }
        return scores
    }

    /// Bump the recluster trigger — used by parameter sliders to schedule
    /// a debounced re-clustering pass.
    @MainActor
    func scheduleRecluster() {
        slmReclusterTrigger &+= 1
    }

    // MARK: - Local LM clustering (NLEmbedding fallback)

    /// Recent submissions (newest first) — shown in the submission window.
    var recentSubmissions: [Idea] = []

    /// Compute the centroid embedding for each theme based on its current voices.
    func computeThemeCentroids() -> [IdeaTheme: [Double]] {
        let lm = LocalLM.shared
        var result: [IdeaTheme: [Double]] = [:]
        for theme in IdeaTheme.allCases {
            let voices = ideasForTheme(theme)
            let vectors = voices.compactMap { lm.embed($0.text) }
            if let c = lm.centroid(vectors) { result[theme] = c }
        }
        return result
    }

    /// Submit a new community voice. Runs the local LM to:
    ///   1. embed the text
    ///   2. score against each theme's centroid
    ///   3. extract keywords (NLTagger nouns)
    ///   4. create the idea + connections to matched themes
    /// Returns the created idea and the matched themes (ordered by score).
    @MainActor
    @discardableResult
    func submitIdea(text: String, source: VoiceSource) async -> (Idea, [IdeaTheme])? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Prefer the SLM if loaded, fall back to NLEmbedding otherwise.
        let scores: [IdeaTheme: Double]
        let keywords: [String]
        if slmState == .ready {
            slmIsClustering = true
            let slmScores = await scoreWithSLM(voiceText: trimmed)
            let slmTags = await SmolLM.shared.generateTags(
                for: trimmed, temperature: Float(clusteringTemperature)) ?? []
            slmIsClustering = false
            // If SLM returned anything, use it; else fall back
            if !slmScores.isEmpty {
                scores = slmScores
            } else {
                let centroids = computeThemeCentroids()
                scores = LocalLM.shared.scoreAgainstThemes(text: trimmed, themeCentroids: centroids)
            }
            keywords = slmTags.isEmpty
                ? LocalLM.shared.extractKeywords(from: trimmed, max: 4)
                : slmTags
        } else {
            let lm = LocalLM.shared
            let centroids = computeThemeCentroids()
            scores = lm.scoreAgainstThemes(text: trimmed, themeCentroids: centroids)
            keywords = lm.extractKeywords(from: trimmed, max: 4)
        }

        // Determine matching themes: any with score ≥ threshold, sorted desc.
        // Always connect to the best theme (so no isolated voices).
        let sorted = scores.sorted { $0.value > $1.value }
        let topMatched = sorted.filter { $0.value >= clusteringThreshold }
        let chosenThemes: [IdeaTheme]
        if !topMatched.isEmpty {
            chosenThemes = topMatched.map(\.key)
        } else if let best = sorted.first {
            chosenThemes = [best.key]
        } else {
            chosenThemes = []
        }

        // Position: average of matched-theme voices + jitter
        let position = suggestPosition(for: chosenThemes)

        // Generate ID
        let id = "U\(Int(Date().timeIntervalSince1970 * 1000))"

        let newIdea = Idea(
            id: id,
            text: trimmed,
            position: position,
            source: source,
            keywords: keywords,
            similarityScores: scores
        )
        ideas.append(newIdea)
        recentSubmissions.insert(newIdea, at: 0)

        // Create connections to nearest existing voice in each chosen theme
        for theme in chosenThemes {
            guard let target = nearestVoice(in: theme, to: newIdea) else { continue }
            let conn = Connection(
                id: "u-\(id)-\(target.id)-\(theme.rawValue)",
                from: id, to: target.id, theme: theme)
            connections.append(conn)
        }

        // Log as training data
        if let primary = chosenThemes.first {
            trainingEdits.append(TrainingEdit(
                kind: .voiceAdded, ideaID: id, theme: primary,
                detail: "Submitted: \(trimmed.prefix(50))…"))
            pendingFineTune = true
        }

        return (newIdea, chosenThemes)
    }

    /// Re-run clustering across ALL ideas using local LM embeddings.
    /// Recomputes similarity scores and rebuilds connections from scratch.
    @MainActor
    func reclusterAll() async {
        let lm = LocalLM.shared

        // First pass: compute centroids from CURRENT membership
        let centroids = computeThemeCentroids()
        guard !centroids.isEmpty else { return }

        // Score every idea against every theme centroid
        for i in 0..<ideas.count {
            guard let qv = lm.embed(ideas[i].text) else { continue }
            var scores: [IdeaTheme: Double] = [:]
            for (theme, c) in centroids {
                scores[theme] = lm.cosineSimilarity(qv, c)
            }
            ideas[i].similarityScores = scores
        }

        // Rebuild connections: per theme, connect every voice with score >= threshold
        // to the highest-scoring "anchor" voice.
        var newConns: [Connection] = []
        var connID = 0
        for theme in IdeaTheme.allCases {
            let members = ideas.filter { ($0.similarityScores[theme] ?? 0) >= clusteringThreshold }
            guard members.count >= 2 else {
                // Ensure no orphaned voice — if exactly 1 member, that's its only theme assignment
                // and there's no edge possible. Skip.
                continue
            }
            let anchor = members.max { ($0.similarityScores[theme] ?? 0) < ($1.similarityScores[theme] ?? 0) }!
            for m in members where m.id != anchor.id {
                connID += 1
                newConns.append(Connection(
                    id: "rc-\(theme.rawValue)-\(connID)",
                    from: anchor.id, to: m.id, theme: theme))
            }
        }
        connections = newConns
    }

    /// Recalculate similarity scores for voices in a single theme.
    @MainActor
    func recalculateSimilarity(for theme: IdeaTheme) async {
        let lm = LocalLM.shared
        let voices = ideasForTheme(theme)
        let vectors = voices.compactMap { lm.embed($0.text) }
        guard let centroid = lm.centroid(vectors) else { return }

        for i in 0..<ideas.count {
            guard let qv = lm.embed(ideas[i].text) else { continue }
            let sim = lm.cosineSimilarity(qv, centroid)
            var scores = ideas[i].similarityScores
            scores[theme] = sim
            ideas[i].similarityScores = scores
        }

        trainingEdits.append(TrainingEdit(
            kind: .similarityOverride, ideaID: "*", theme: theme,
            detail: "Recalculated similarity for \(theme.label)"))
    }

    private func suggestPosition(for themes: [IdeaTheme]) -> CGPoint {
        let candidates = themes.flatMap { ideasForTheme($0) }
        if candidates.isEmpty {
            return CGPoint(x: CGFloat.random(in: 200...800),
                           y: CGFloat.random(in: 200...500))
        }
        let avgX = candidates.map(\.position.x).reduce(0, +) / CGFloat(candidates.count)
        let avgY = candidates.map(\.position.y).reduce(0, +) / CGFloat(candidates.count)
        return CGPoint(x: avgX + CGFloat.random(in: -90...90),
                       y: avgY + CGFloat.random(in: -90...90))
    }

    private func nearestVoice(in theme: IdeaTheme, to idea: Idea) -> Idea? {
        let voices = ideasForTheme(theme)
        guard !voices.isEmpty else { return nil }
        let lm = LocalLM.shared
        guard let qv = lm.embed(idea.text) else { return voices.first }
        var best: (Idea, Double)? = nil
        for v in voices {
            guard let vv = lm.embed(v.text) else { continue }
            let s = lm.cosineSimilarity(qv, vv)
            if best == nil || s > best!.1 { best = (v, s) }
        }
        return best?.0 ?? voices.first
    }

    // MARK: - Open Library

    /// Fetch real books for a theme from Open Library, then re-rank them
    /// by semantic similarity to the theme's voices using the local LM.
    /// User-edited books (with non-empty annotations) are preserved.
    @MainActor
    func fetchBooksFromOpenLibrary(for theme: IdeaTheme, force: Bool = false) async {
        if !force, fetchedThemes.contains(theme) { return }
        if bookFetchState[theme] == .loading { return }

        bookFetchState[theme] = .loading
        do {
            // Fetch a wider pool so we have something meaningful to rank.
            let fetched = try await OpenLibraryService.fetchBooks(for: theme, limit: 30)

            // Build theme context for ranking: theme label + top keywords from voices
            let voices = ideasForTheme(theme)
            let voiceKeywords = voices.flatMap { $0.keywords }.prefix(20).joined(separator: " ")
            let voiceText = voices.prefix(5).map(\.text).joined(separator: " ")
            let context = "\(theme.label). \(voiceKeywords). \(voiceText)"

            // Re-rank by embedding similarity, keep top 12
            let ranked = LocalLM.shared.rankBooks(fetched, byThemeContext: context)
            let top = Array(ranked.prefix(12))

            // Preserve any user-curated books for this theme (those with annotations)
            let curated = books.filter { $0.theme == theme && !$0.annotation.isEmpty }
            books.removeAll { $0.theme == theme }
            books.append(contentsOf: curated)
            books.append(contentsOf: top)

            fetchedThemes.insert(theme)
            bookFetchState[theme] = .loaded
        } catch {
            bookFetchState[theme] = .failed(error.localizedDescription)
        }
    }
}

struct ContentView: View {
    @Environment(GardenState.self) private var state

    var body: some View {
        @Bindable var state = state
        HStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                // Canvas — switch between network and garden
                Group {
                    if state.isGardenMode {
                        GardenCanvasView(state: state)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else {
                        IdeaMapView(state: state)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                // Floating mode toggle (bottom-left)
                ModeToggleButton(isGarden: state.isGardenMode) {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
                        state.isGardenMode.toggle()
                    }
                }
                .padding(20)
            }
            .frame(minWidth: 450)

            if state.selectedTheme != nil {
                DetailPanel(state: state)
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.35), value: state.selectedTheme)
        .frame(minWidth: 800, minHeight: 520)
    }
}

// MARK: - Mode toggle button

private struct ModeToggleButton: View {
    let isGarden: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isGarden ? "leaf.fill" : "network")
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Text(isGarden ? "Garden" : "Network")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(isGarden
                          ? LinearGradient(
                              colors: [Color(red: 0.40, green: 0.62, blue: 0.32),
                                       Color(red: 0.55, green: 0.72, blue: 0.38)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(
                              colors: [Color(red: 0.32, green: 0.42, blue: 0.68),
                                       Color(red: 0.45, green: 0.55, blue: 0.78)],
                              startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: (isGarden ? Color.green : Color.blue).opacity(0.25),
                    radius: isHovered ? 10 : 6, y: 2)
            .scaleEffect(isHovered ? 1.04 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isGarden
              ? "Switch to network view (graph of ideas, themes, books)"
              : "Switch to garden view (botanical metaphor)")
        .animation(.easeInOut(duration: 0.18), value: isHovered)
    }
}
