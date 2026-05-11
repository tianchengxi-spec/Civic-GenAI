import SwiftUI

// MARK: - Idea Submission Window
//
// Independent window for community members to submit reading interests.
// Each submission runs through the local language model:
//   • text is embedded
//   • similarity is computed against each theme's centroid
//   • keywords are extracted
//   • a node + connections are added to the graph

struct IdeaSubmissionView: View {
    @Environment(GardenState.self) private var state
    @Environment(\.openWindow) private var openWindow

    @State private var text: String = ""
    @State private var source: VoiceSource = .public
    @State private var isSubmitting = false
    @State private var lastResult: SubmissionResult?

    struct SubmissionResult: Equatable {
        let idea: Idea
        let themes: [IdeaTheme]
        let scores: [IdeaTheme: Double]

        static func == (lhs: SubmissionResult, rhs: SubmissionResult) -> Bool {
            lhs.idea.id == rhs.idea.id
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {

            // Header
            VStack(alignment: .leading, spacing: 4) {
                Text("Submit a Reading Interest")
                    .font(.title2.bold())
                Text("Share what you'd like to read about. The local language model will embed your interest, find related themes, and add it to the garden.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Source toggle — two options with combined icon + text
            SourceToggle(source: $source)

            // Text editor
            VStack(alignment: .leading, spacing: 4) {
                Text("YOUR READING INTEREST")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .textCase(.uppercase)
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("e.g. I'd like to read about urban farming and how to grow vegetables in a small apartment…")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 110)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.96))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
                }
            }

            // LM availability warning
            if !LocalLM.shared.isAvailable {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Sentence-embedding model is unavailable on this system. Submissions will still work but won't be auto-clustered.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(Color.orange.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            // Submit row
            HStack(spacing: 10) {
                if isSubmitting {
                    ProgressView().controlSize(.small)
                    Text("Embedding & clustering…").font(.caption).foregroundStyle(.secondary)
                } else if state.slmState == .ready,
                          let m = state.slmAvailableModels.first(where: { $0.id == state.slmSelectedModelID }) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles").font(.caption)
                        Text("SLM · \(m.label)")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color(red: 0.32, green: 0.42, blue: 0.68))
                } else if LocalLM.shared.isAvailable {
                    HStack(spacing: 4) {
                        Image(systemName: "cpu").font(.caption)
                        Text("Fallback · NLEmbedding · \(LocalLM.shared.dimension)-dim")
                            .font(.caption)
                    }
                    .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Submit") {
                    Task { await submit() }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
                .buttonStyle(.borderedProminent)
            }

            Divider()

            // Result of last submission
            if let result = lastResult {
                LastResultCard(result: result, state: state)
            } else {
                Text("Cmd+Return to submit. Your reading interest will appear in the main window with connections to themes the model considers similar.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Recent submissions
            if !state.recentSubmissions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("RECENT INTERESTS")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(state.recentSubmissions.prefix(10)) { idea in
                                RecentVoiceRow(idea: idea, themes: state.themes(for: idea))
                            }
                        }
                    }
                    .frame(maxHeight: 180)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 480, minHeight: 540)
        .background(Color(red: 0.96, green: 0.95, blue: 0.93))
    }

    @MainActor
    private func submit() async {
        let toSubmit = text
        isSubmitting = true
        defer { isSubmitting = false }

        if let (idea, themes) = await state.submitIdea(text: toSubmit, source: source) {
            lastResult = SubmissionResult(idea: idea, themes: themes, scores: idea.similarityScores)
            text = ""
        }
    }
}

// MARK: - Last Result Card

private struct LastResultCard: View {
    let result: IdeaSubmissionView.SubmissionResult
    let state: GardenState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("Reading interest added · \(result.idea.id)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text(result.idea.text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if !result.idea.keywords.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "tag")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    ForEach(result.idea.keywords, id: \.self) { kw in
                        Text(kw)
                            .font(.system(size: 9))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
            }

            // Theme scores
            VStack(alignment: .leading, spacing: 3) {
                Text("THEME SIMILARITY (cosine)")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                ForEach(IdeaTheme.allCases) { theme in
                    let score = result.scores[theme] ?? 0
                    let isMatched = result.themes.contains(theme)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(theme.color)
                            .frame(width: 3, height: 12)
                        Text(theme.label)
                            .font(.system(size: 10, weight: isMatched ? .semibold : .regular))
                            .foregroundStyle(isMatched ? theme.color : .secondary)
                        // Bar
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.secondary.opacity(0.1))
                                Capsule().fill(theme.color.opacity(isMatched ? 0.7 : 0.3))
                                    .frame(width: max(2, geo.size.width * CGFloat(max(0, min(1, score)))))
                            }
                        }
                        .frame(height: 5)
                        Text(String(format: "%.2f", score))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .frame(width: 32, alignment: .trailing)
                        if isMatched {
                            Image(systemName: "link")
                                .font(.system(size: 8))
                                .foregroundStyle(theme.color)
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.white.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.green.opacity(0.2), lineWidth: 1)
        }
    }
}

// MARK: - Source Toggle (Community / Library Staff)

/// Two-segment toggle that merges icon + label into each segment.
/// Replaces the system segmented Picker, which on macOS sometimes drops the
/// icon and renders text-only segments.
private struct SourceToggle: View {
    @Binding var source: VoiceSource

    private let staffAccent = Color(red: 0.40, green: 0.36, blue: 0.56)
    private let publicAccent = Color(red: 0.32, green: 0.55, blue: 0.45)

    var body: some View {
        HStack(spacing: 4) {
            ForEach(VoiceSource.allCases, id: \.self) { src in
                segment(for: src)
            }
        }
        .padding(3)
        .background(Color.secondary.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .animation(.easeInOut(duration: 0.18), value: source)
    }

    private func segment(for src: VoiceSource) -> some View {
        let isActive = source == src
        let accent = src == .staff ? staffAccent : publicAccent
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { source = src }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: src.icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(src.rawValue)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
            }
            .foregroundStyle(isActive ? .white : .secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isActive ? accent : Color.clear)
                    .shadow(color: isActive ? accent.opacity(0.25) : .clear,
                            radius: isActive ? 4 : 0, y: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Recent Voice Row

private struct RecentVoiceRow: View {
    let idea: Idea
    let themes: Set<IdeaTheme>

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: idea.source.icon)
                .font(.system(size: 9))
                .foregroundStyle(idea.source == .staff
                                 ? Color(red: 0.40, green: 0.36, blue: 0.56)
                                 : .secondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(idea.text)
                    .font(.system(size: 10))
                    .lineLimit(2)
                HStack(spacing: 3) {
                    ForEach(Array(themes).sorted(by: { $0.rawValue < $1.rawValue })) { t in
                        HStack(spacing: 2) {
                            Circle().fill(t.color).frame(width: 4, height: 4)
                            Text(t.label).font(.system(size: 8))
                        }
                        .foregroundStyle(t.color)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(t.color.opacity(0.08))
                        .clipShape(Capsule())
                    }
                }
            }
            Spacer()
        }
        .padding(6)
        .background(Color.white.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}
