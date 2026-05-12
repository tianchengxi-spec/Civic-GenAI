import SwiftUI

struct DetailPanel: View {
    @Bindable var state: GardenState

    private var theme: IdeaTheme { state.selectedTheme ?? .loneliness }

    private var ideasForTheme: [Idea] {
        state.ideasForTheme(theme)
    }

    var body: some View {
        VStack(spacing: 0) {
            // ── Header ──
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    // Theme color band
                    RoundedRectangle(cornerRadius: 2)
                        .fill(theme.color)
                        .frame(width: 4, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.label)
                            .font(.title3.bold())
                        HStack(spacing: 8) {
                            Text("\(ideasForTheme.count) voices")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            let publicCount = ideasForTheme.filter { $0.source == .public }.count
                            let staffCount  = ideasForTheme.filter { $0.source == .staff }.count
                            if staffCount > 0 {
                                HStack(spacing: 3) {
                                    Image(systemName: "person.fill").font(.system(size: 8))
                                    Text("\(publicCount)")
                                        .font(.caption)
                                }
                                .foregroundStyle(.secondary)
                                HStack(spacing: 3) {
                                    Image(systemName: "building.columns.fill").font(.system(size: 8))
                                    Text("\(staffCount)")
                                        .font(.caption)
                                }
                                .foregroundStyle(Color(red: 0.40, green: 0.36, blue: 0.56))
                            }
                        }
                    }
                    Spacer()
                    // Connection count
                    let connCount = state.connections.filter { $0.theme == theme }.count
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(connCount)")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.color)
                        Text("connections")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            // ── Tabs ──
            HStack(spacing: 0) {
                ForEach(DetailTab.allCases) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            state.activeTab = tab
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(tab.label)
                                .font(.subheadline.weight(state.activeTab == tab ? .semibold : .regular))
                                .foregroundStyle(state.activeTab == tab ? theme.color : .secondary)
                            Rectangle()
                                .fill(state.activeTab == tab ? theme.color : Color.clear)
                                .frame(height: 2)
                        }
                        .padding(.horizontal, 16)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 16)

            Divider()

            // ── Content ──
            ScrollView {
                switch state.activeTab {
                case .books:   BooksTab(state: state, theme: theme)
                case .control: ControlTab(state: state, theme: theme)
                }
            }
        }
        .background(.white)
        .animation(.easeInOut(duration: 0.3), value: state.selectedTheme)
    }
}

// MARK: - Tab Enum

enum DetailTab: String, CaseIterable, Identifiable {
    case books   = "Books"
    case control = "Control"
    var id: String { rawValue }
    var label: String { rawValue }
}

// MARK: - Books Tab

private struct BooksTab: View {
    @Bindable var state: GardenState
    let theme: IdeaTheme
    private var themedBooks: [Book] { state.books.filter { $0.theme == theme } }
    private var fetchState: GardenState.FetchState {
        state.bookFetchState[theme] ?? .idle
    }

    var body: some View {
        GeometryReader { geo in
            let positions = scatteredPositions(
                count: themedBooks.count,
                in: CGSize(width: geo.size.width - 24, height: max(geo.size.height - 24, CGFloat(ceil(Double(themedBooks.count) / 3.0)) * 130))
            )
            ZStack {
                ForEach(Array(themedBooks.enumerated()), id: \.element.id) { idx, book in
                    if idx < positions.count {
                        FloatingBookCover(
                            book: book,
                            index: idx,
                            isSelected: state.selectedBook?.id == book.id,
                            onTap: {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    if state.selectedBook?.id == book.id {
                                        state.selectedBook = nil
                                    } else {
                                        state.selectedBook = book
                                    }
                                }
                            }
                        )
                        .position(positions[idx])
                    }
                }
            }
            .frame(width: geo.size.width, height: max(geo.size.height, CGFloat(ceil(Double(themedBooks.count) / 3.0)) * 130))

            // Loading / error / source overlay
            VStack {
                HStack {
                    BookFetchStatusBadge(state: fetchState, theme: theme,
                                         onReload: {
                        Task { await state.fetchBooksFromOpenLibrary(for: theme, force: true) }
                    })
                    Spacer()
                }
                .padding(12)
                Spacer()
            }

            // Book detail overlay at bottom
            if let selected = state.selectedBook, themedBooks.contains(where: { $0.id == selected.id }) {
                VStack {
                    Spacer()
                    BookDetailCard(book: selected, theme: theme) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            state.selectedBook = nil
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(minHeight: 500)
        .task(id: theme) {
            await state.fetchBooksFromOpenLibrary(for: theme)
        }
        .onChange(of: theme) { _, _ in
            state.selectedBook = nil
        }
    }

    /// Deterministic scattered positions on a 3-column jittered grid — no overlap
    private func scatteredPositions(count: Int, in size: CGSize) -> [CGPoint] {
        guard count > 0 else { return [] }
        let cols = 3
        let rows = Int(ceil(Double(count) / Double(cols)))
        let cellW = size.width / CGFloat(cols)
        let cellH = min(size.height / CGFloat(rows), 120)
        var pts: [CGPoint] = []

        for i in 0..<count {
            let col = i % cols
            let row = i / cols
            // Seeded pseudo-random jitter (small — keeps books inside their cell)
            let jx = CGFloat(((i * 137 + 53) % 100)) / 100.0 * (cellW * 0.2) - (cellW * 0.1)
            let jy = CGFloat(((i * 89 + 31) % 100)) / 100.0 * (cellH * 0.2) - (cellH * 0.1)
            let x = 12 + cellW * (CGFloat(col) + 0.5) + jx
            let y = 12 + cellH * (CGFloat(row) + 0.5) + jy
            pts.append(CGPoint(x: x, y: y))
        }
        return pts
    }
}

/// Book detail card shown when a scattered book is clicked
private struct BookDetailCard: View {
    let book: Book
    let theme: IdeaTheme
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                ZStack {
                    if let url = book.coverURL {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().aspectRatio(contentMode: .fill)
                            default:
                                Rectangle().fill(book.coverColor)
                            }
                        }
                    } else {
                        Rectangle().fill(book.coverColor)
                    }
                }
                .frame(width: 36, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.1), radius: 3, y: 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                    HStack(spacing: 4) {
                        Text(book.author)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        if let year = book.firstPublishYear {
                            Text("· \(year)")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if book.olKey != nil {
                        HStack(spacing: 3) {
                            Image(systemName: "link")
                                .font(.system(size: 8))
                            Text("Open Library")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            if !book.annotation.isEmpty {
                Text(book.annotation)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial)
        .background(Color.white.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(theme.color.opacity(0.2), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// A single book cover that gently floats with a continuous animation
private struct FloatingBookCover: View {
    let book: Book
    let index: Int
    let isSelected: Bool
    let onTap: () -> Void

    @State private var floating = false

    // Per-book animation parameters (deterministic from index)
    private var dx: CGFloat { CGFloat(((index * 47 + 13) % 7)) - 3.0 }
    private var dy: CGFloat { CGFloat(((index * 71 + 29) % 6)) - 3.0 }
    private var duration: Double { 3.5 + Double((index * 31) % 20) / 10.0 }
    private var rotAngle: Double { Double(((index * 53 + 7) % 5)) - 2.0 }

    var body: some View {
        BookCoverSmall(book: book, isSelected: isSelected)
            .offset(x: floating ? dx : -dx, y: floating ? dy : -dy)
            .rotationEffect(.degrees(floating ? rotAngle : -rotAngle))
            .onTapGesture(perform: onTap)
            .onAppear {
                withAnimation(
                    .easeInOut(duration: duration)
                    .repeatForever(autoreverses: true)
                ) {
                    floating = true
                }
            }
    }
}

/// Compact book cover for the scattered view — uses real Open Library cover if available
private struct BookCoverSmall: View {
    let book: Book
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let url = book.coverURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .empty:
                            placeholder
                                .overlay(ProgressView().scaleEffect(0.5).tint(.white))
                        case .success(let image):
                            image.resizable()
                                .aspectRatio(contentMode: .fill)
                        case .failure:
                            placeholder
                        @unknown default:
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(width: 60, height: 82)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: isSelected ? book.coverColor.opacity(0.4) : .black.opacity(0.08),
                    radius: isSelected ? 6 : 3, y: 2)

            Text(book.author)
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 70)
        .scaleEffect(isSelected ? 1.12 : 1.0)
        .animation(.easeInOut(duration: 0.2), value: isSelected)
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(book.coverColor)
            .overlay(alignment: .bottomLeading) {
                Text(book.title)
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(5)
            }
    }
}

private struct BookCover: View {
    let book: Book
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let url = book.coverURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                        default:
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.1), radius: 3, y: 2)
            Text(book.title)
                .font(.caption2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }

    private var placeholder: some View {
        Rectangle()
            .fill(book.coverColor)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.system(size: 10, weight: .bold))
                    Text(book.author).font(.system(size: 8))
                }
                .foregroundStyle(.white)
                .padding(8)
            }
    }
}

// MARK: - Book Fetch Status Badge

private struct BookFetchStatusBadge: View {
    let state: GardenState.FetchState
    let theme: IdeaTheme
    let onReload: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            switch state {
            case .idle:
                EmptyView()
            case .loading:
                ProgressView().controlSize(.small)
                Text("Fetching from Open Library…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            case .loaded:
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.color)
                Text("Open Library")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Button(action: onReload) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Re-fetch books from Open Library")
            case .failed(let msg):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text("Couldn't load — \(msg.prefix(40))")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button(action: onReload) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            if case .idle = state {
                EmptyView()
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
        }
    }
}

// MARK: - Control Tab (Pipeline View)

private let pipelineGrey = Color(red: 0.55, green: 0.55, blue: 0.52)
private let pipelineFT   = Color(red: 0.65, green: 0.45, blue: 0.20)

private struct ControlTab: View {
    @Bindable var state: GardenState
    let theme: IdeaTheme

    @State private var isReclustering = false
    @State private var isRecalculating = false
    @State private var isRerecommending = false

    private var voiceCount: Int { state.ideas.count }
    private var totalBooks: Int { state.books.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // Explainer
            Text("The pipeline below shows how reading interests become themed book collections. Adjust the Planter and Gardener to steer the model.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)

            // ── Stage 1: Voice Input ──
            PipelineStage(
                number: 1,
                title: "Voice Input",
                subtitle: "\(voiceCount) voices collected from community & staff",
                color: pipelineGrey,
                icon: "waveform"
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 16) {
                        MiniStat(value: "\(voiceCount)", label: "total", color: .secondary)
                        MiniStat(
                            value: "\(state.ideas.filter { $0.source == .public }.count)",
                            label: "community", color: .secondary)
                        MiniStat(
                            value: "\(state.ideas.filter { $0.source == .staff }.count)",
                            label: "staff",
                            color: Color(red: 0.40, green: 0.36, blue: 0.56))
                    }
                    Text("Raw voices enter the pipeline without any pre-assigned theme. The model must discover structure from scratch.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }

            PipelineArrow()

            // Stage 2 — The Planter (clustering granularity)
            PipelineStage(
                number: 2,
                title: "The Planter",
                subtitle: "Clustering granularity",
                color: plantBrown,
                icon: "person.fill.badge.plus"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    SLMControlRow(state: state)

                    Text("The Planter decides how finely to divide reading interests into themes. A professional planter creates many specific micro-themes; an amateur sees the same garden as a few broad zones.")
                        .font(.caption).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    PlanterSlider(value: $state.planterExpertise)
                        .onChange(of: state.planterExpertise) { _, _ in state.scheduleRecluster() }

                    HStack(spacing: 8) {
                        PipelineAction(label: state.slmState == .ready ? "Re-plant (SLM)" : "Re-plant",
                                       icon: "arrow.clockwise",
                                       color: plantBrown,
                                       isLoading: isReclustering || state.slmIsClustering) {
                            Task {
                                isReclustering = true
                                await state.reclusterWithSLM()
                                isReclustering = false
                            }
                        }
                        PipelineAction(label: state.slmIsTagging ? "Tagging…" : "Re-tag with SLM",
                                       icon: "tag",
                                       color: plantBrown,
                                       isLoading: state.slmIsTagging) {
                            Task { await state.regenerateAllTags(all: true) }
                        }
                        .disabled(state.slmState != .ready)
                    }
                }
                .task(id: state.slmReclusterTrigger) {
                    if state.slmReclusterTrigger == 0 { return }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if Task.isCancelled { return }
                    await state.reclusterWithSLM()
                }
            }

            PipelineArrow()

            // Stage 3 — The Gardener (climate / book variation)
            PipelineStage(
                number: 3,
                title: "The Gardener",
                subtitle: "Climate & flower variation",
                color: warmPink,
                icon: "thermometer.sun.fill"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The Gardener controls the warmth of the model. A cold climate keeps blooms uniform and on-topic; a tropical climate causes serendipitous mutations — surprising, cross-disciplinary book picks.")
                        .font(.caption).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    GardenerSlider(value: $state.gardenerClimate)
                        .onChange(of: state.gardenerClimate) { _, _ in
                            // Climate also drives book recommendation temperature
                            state.bookTemperature = state.gardenerClimate
                            state.scheduleRecluster()
                        }

                    HStack(spacing: 8) {
                        PipelineAction(label: "Re-bloom", icon: "leaf.arrow.triangle.circlepath",
                                       color: warmPink, isLoading: isRerecommending) {
                            Task {
                                isRerecommending = true
                                for theme in IdeaTheme.allCases {
                                    await state.fetchBooksFromOpenLibrary(for: theme, force: true)
                                }
                                isRerecommending = false
                            }
                        }
                    }
                }
            }

            PipelineArrow(dashed: true)

            // ── Stage 4: Fine-tuning Feedback ──
            PipelineStage(
                number: 4,
                title: "Fine-tuning Feedback",
                subtitle: "Community edits become training data",
                color: pipelineFT,
                icon: "arrow.uturn.backward"
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) {
                        MiniStat(value: "\(state.trainingDataCount)", label: "training signals", color: pipelineFT)
                        MiniStat(value: "\(state.trainingEdits.count)", label: "edits", color: pipelineFT)
                        MiniStat(value: "\(totalBooks)", label: "books", color: pipelineFT)
                    }

                    HStack(spacing: 8) {
                        Circle()
                            .fill(state.pendingFineTune ? Color.orange : Color.green)
                            .frame(width: 7, height: 7)
                        Text(state.pendingFineTune
                             ? "Fine-tune queued — \(state.trainingEdits.count) edits pending"
                             : "Model up to date")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if !state.pendingFineTune {
                            Button {
                                withAnimation { state.pendingFineTune = true }
                            } label: {
                                Text("Queue fine-tune")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(pipelineFT.opacity(0.1))
                                    .foregroundStyle(pipelineFT)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Recent edits log
                    if !state.trainingEdits.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("RECENT EDITS")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.tertiary)
                            ForEach(state.trainingEdits.suffix(5).reversed()) { edit in
                                HStack(spacing: 6) {
                                    Image(systemName: editIcon(edit.kind))
                                        .font(.system(size: 8))
                                        .foregroundStyle(pipelineFT)
                                    Text(edit.detail)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(edit.kind.rawValue.replacingOccurrences(of: "_", with: " "))
                                        .font(.system(size: 7))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(8)
                        .background(pipelineFT.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }

                    Text("Every keyword edit, annotation, voice addition/removal, and similarity override becomes training data. Fine-tuning makes the model better at discovering themes and matching books over time.")
                        .font(.caption).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
    }

    private func editIcon(_ kind: TrainingEdit.Kind) -> String {
        switch kind {
        case .keywordAdded:      "plus.circle"
        case .keywordRemoved:    "minus.circle"
        case .annotationEdited:  "pencil"
        case .voiceRemoved:      "trash"
        case .voiceAdded:        "plus.square"
        case .similarityOverride: "slider.horizontal.3"
        }
    }
}

// MARK: - Garden Metaphor Sliders

private let plantBrown = Color(red: 0.55, green: 0.40, blue: 0.25)
private let warmPink   = Color(red: 0.92, green: 0.58, blue: 0.45)
private let coolBlue   = Color(red: 0.36, green: 0.58, blue: 0.78)

/// Planter expertise slider — controls clustering granularity through the
/// metaphor of a gardener's skill level. Animates with a spring.
private struct PlanterSlider: View {
    @Binding var value: Double  // 1.0 ... 10.0

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "person.fill.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(plantBrown)
                Text("Planter")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(planterLabel)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(plantBrown)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(plantBrown.opacity(0.12))
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                Text("Amateur")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.tertiary)
                Slider(value: Binding(
                    get: { value },
                    set: { newValue in
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
                            value = newValue
                        }
                    }
                ), in: 1.0...10.0)
                .tint(plantBrown)
                Text("Professional")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.tertiary)
            }

            Text("High expertise = highly specific, fragmented themes. Low expertise = broad, generalized themes.")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(plantBrown.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(plantBrown.opacity(0.15), lineWidth: 0.5))
        )
    }

    private var planterLabel: String {
        switch value {
        case ..<3:     return "Amateur"
        case ..<5:     return "Hobbyist"
        case ..<7:     return "Skilled"
        case ..<9:     return "Expert"
        default:       return "Professional"
        }
    }
}

/// Gardener climate slider — controls LLM temperature via the metaphor of
/// climate. Cold → uniform flowers, Warm → mutated flowers.
private struct GardenerSlider: View {
    @Binding var value: Double  // 0.0 ... 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: climateIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(climateColor)
                Text("Gardener")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(climateLabel)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(climateColor)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(climateColor.opacity(0.12))
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                Image(systemName: "snowflake")
                    .font(.system(size: 9))
                    .foregroundStyle(coolBlue.opacity(0.7))
                Slider(value: Binding(
                    get: { value },
                    set: { newValue in
                        withAnimation(.easeInOut(duration: 0.45)) {
                            value = newValue
                        }
                    }
                ), in: 0.0...1.0)
                .tint(climateColor)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(warmPink.opacity(0.85))
            }

            Text("Cold = strict adherence to theme. Warm = unexpected, diverse mutations.")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(climateColor.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(climateColor.opacity(0.15), lineWidth: 0.5))
        )
    }

    private var climateColor: Color {
        // Interpolate between cool blue and warm pink
        let t = value
        return Color(
            red:   coolBlue.resolve().red   * (1 - t) + warmPink.resolve().red   * t,
            green: coolBlue.resolve().green * (1 - t) + warmPink.resolve().green * t,
            blue:  coolBlue.resolve().blue  * (1 - t) + warmPink.resolve().blue  * t
        )
    }

    private var climateIcon: String {
        switch value {
        case ..<0.25:  return "snowflake"
        case ..<0.55:  return "cloud.sun.fill"
        case ..<0.80:  return "sun.max.fill"
        default:       return "flame.fill"
        }
    }

    private var climateLabel: String {
        switch value {
        case ..<0.20:  return "Frosty"
        case ..<0.45:  return "Cool"
        case ..<0.65:  return "Mild"
        case ..<0.85:  return "Warm"
        default:       return "Tropical"
        }
    }
}

private extension Color {
    /// Approximate sRGB resolution — falls back to gray if unable.
    func resolve() -> (red: Double, green: Double, blue: Double) {
        let res = self.resolve(in: EnvironmentValues())
        return (Double(res.red), Double(res.green), Double(res.blue))
    }
}

// MARK: - SLM Control Row (model picker + load/unload + status)

private struct SLMControlRow: View {
    @Bindable var state: GardenState
    @State private var loading = false

    var body: some View {
        HStack(spacing: 8) {
            statusBadge

            Spacer()

            // Model picker (only useful if there are multiple)
            if state.slmAvailableModels.count > 1 {
                Picker("", selection: Binding(
                    get: { state.slmSelectedModelID ?? state.slmAvailableModels.first?.id ?? "" },
                    set: { state.slmSelectedModelID = $0 }
                )) {
                    ForEach(state.slmAvailableModels) { m in
                        Text(m.label).tag(m.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 170)
                .controlSize(.small)
            }

            Button {
                Task {
                    loading = true
                    if state.slmState == .ready {
                        await SmolLM.shared.unload()
                    } else {
                        await state.loadSLM()
                    }
                    loading = false
                }
            } label: {
                Text(buttonLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(buttonColor.opacity(0.12))
                    .foregroundStyle(buttonColor)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(state.slmAvailableModels.isEmpty || loading)
        }
        .padding(8)
        .background(Color(red: 0.97, green: 0.97, blue: 0.96))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var buttonLabel: String {
        switch state.slmState {
        case .ready:        return "Unload"
        case .loading:      return "Loading…"
        case .failed:       return "Retry"
        case .unloaded:     return "Load SLM"
        }
    }

    private var buttonColor: Color {
        switch state.slmState {
        case .ready:    return .green
        case .loading:  return .secondary
        case .failed:   return .red
        case .unloaded: return Color(red: 0.32, green: 0.42, blue: 0.68)
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch state.slmState {
        case .ready:
            HStack(spacing: 5) {
                Circle().fill(.green).frame(width: 6, height: 6)
                Text("SLM ready")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                if let m = state.slmAvailableModels.first(where: { $0.id == state.slmSelectedModelID }) {
                    Text("· \(m.label)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        case .loading:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Loading model into Metal…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        case .failed(let msg):
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                Text(msg.prefix(80))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .unloaded:
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                if state.slmAvailableModels.isEmpty {
                    Text("No GGUF models found in /models")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    Text("SLM not loaded · using NLEmbedding fallback")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Pipeline Components

private struct PipelineStage<Content: View>: View {
    let number: Int
    let title: String
    let subtitle: String
    let color: Color
    let icon: String
    @ViewBuilder let content: Content

    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header — tappable to expand/collapse
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    // Stage number badge
                    ZStack {
                        Circle()
                            .fill(color.opacity(0.12))
                            .frame(width: 28, height: 28)
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(color)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("Stage \(number)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(color)
                                .textCase(.uppercase)
                            Text("·")
                                .foregroundStyle(.quaternary)
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            // Expandable content
            if isExpanded {
                VStack(alignment: .leading) {
                    content
                }
                .padding(.leading, 38)
                .padding(.top, 10)
            }
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(color.opacity(0.15), lineWidth: 1)
        }
    }
}

private struct PipelineArrow: View {
    var dashed: Bool = false

    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 0) {
                if dashed {
                    DashedLine()
                        .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .foregroundStyle(Color.secondary.opacity(0.25))
                        .frame(width: 1.5, height: 16)
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.2))
                        .frame(width: 1.5, height: 16)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color.secondary.opacity(0.3))
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

private struct ParameterSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String
    let color: Color
    var help: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
            }
            Slider(value: $value, in: range)
                .tint(color)
            if let help {
                Text(help)
                    .font(.system(size: 9))
                    .foregroundStyle(.quaternary)
            }
        }
    }
}

private struct MiniStat: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }
}

private struct PipelineAction: View {
    let label: String
    let icon: String
    let color: Color
    var isLoading: Bool = false
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView().controlSize(.mini).tint(color)
                } else {
                    Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                }
                Text(label).font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(0.08))
            .foregroundStyle(color)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(color.opacity(0.12), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
}

