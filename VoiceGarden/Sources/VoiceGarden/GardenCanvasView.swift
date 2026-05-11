import SwiftUI

// MARK: - Garden Canvas View
//
// 2.5D axonometric (top-down) view of the AI sensemaking pipeline:
//
//   Upper plane  →  Blooms (book recommendations)
//   Middle plane →  Theme clusters
//   Lower plane  →  Roots / Nutrients (community ideas)
//
// All three layers are parallel ground planes stacked vertically. Each item
// (idea / cluster / book) is positioned in (x, y) on its plane and projected
// to screen space via a parallel axonometric projection (no perspective).
//
// Interactions:
//   • Hover any item → tooltip with the item's text/details
//   • Click a cluster bud → opens the right-hand DetailPanel for that theme
//   • Click an idea/book → selects it (mirrors network-view behaviour)
//   • Bottom chip bar lists all clusters; clicking one filters by that theme

struct GardenCanvasView: View {
    @Bindable var state: GardenState

    // MARK: - Cluster generation

    struct VirtualCluster: Identifiable, Equatable {
        let id: Int
        let label: String
        let primaryTheme: IdeaTheme
        let color: Color
        let ideas: [Idea]
        let books: [Book]
        static func == (l: VirtualCluster, r: VirtualCluster) -> Bool { l.id == r.id }
    }

    private var clusters: [VirtualCluster] {
        let n = max(2, min(10, Int(round(state.planterExpertise))))
        let realThemes = IdeaTheme.allCases  // 5

        var ideasByTheme: [IdeaTheme: [Idea]] = [:]
        for theme in realThemes { ideasByTheme[theme] = state.ideasForTheme(theme) }
        let booksByTheme: [IdeaTheme: [Book]] = Dictionary(grouping: state.books, by: \.theme)

        if n <= realThemes.count {
            // Merge themes (Amateur planter → broad clusters)
            let bucketSize = Int(ceil(Double(realThemes.count) / Double(n)))
            var result: [VirtualCluster] = []
            for i in 0..<n {
                let start = i * bucketSize
                let end = min(realThemes.count, start + bucketSize)
                guard start < end else { continue }
                let merged = Array(realThemes[start..<end])
                let ideas = merged.flatMap { ideasByTheme[$0] ?? [] }
                let books = merged.flatMap { booksByTheme[$0] ?? [] }
                let primary = merged.first ?? .loneliness
                let label = merged.count == 1
                    ? merged[0].label
                    : merged.map { shortLabel($0) }.joined(separator: " · ")
                result.append(VirtualCluster(
                    id: i, label: label,
                    primaryTheme: primary, color: primary.color,
                    ideas: ideas, books: books))
            }
            return result
        } else {
            // Split themes (Professional planter → micro-clusters)
            let extraSplits = n - realThemes.count
            var result: [VirtualCluster] = []
            var idx = 0
            for (i, theme) in realThemes.enumerated() {
                let ideas = ideasByTheme[theme] ?? []
                let books = booksByTheme[theme] ?? []
                let splitCount = i < extraSplits ? 2 : 1
                for s in 0..<splitCount {
                    let chunkIdeas = ideas.enumerated()
                        .filter { $0.offset % splitCount == s }.map(\.element)
                    let chunkBooks = books.enumerated()
                        .filter { $0.offset % splitCount == s }.map(\.element)
                    let label = splitCount > 1
                        ? "\(shortLabel(theme)) #\(s + 1)"
                        : theme.label
                    result.append(VirtualCluster(
                        id: idx, label: label,
                        primaryTheme: theme, color: theme.color,
                        ideas: chunkIdeas, books: chunkBooks))
                    idx += 1
                }
            }
            return result
        }
    }

    private func shortLabel(_ theme: IdeaTheme) -> String {
        switch theme {
        case .loneliness:      return "Loneliness"
        case .sustainability:  return "Climate"
        case .digitalAccess:   return "Digital"
        case .youthEducation:  return "Youth"
        case .cultureIdentity: return "Culture"
        }
    }

    // MARK: - Body

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // ── Two views in a stack with a 2D ↔ 3D rotation transition ──
            ZStack {
                // 3D axonometric garden
                threeDGarden
                    .opacity(state.isGardenExpanded ? 0 : 1)
                    .scaleEffect(state.isGardenExpanded ? 0.96 : 1.0)
                    .allowsHitTesting(!state.isGardenExpanded)

                // Flat expanded "All Reading Interests" view
                // When inactive, it folds DOWN by ~78° around its bottom edge,
                // so it appears to lie flat where the roots layer sits.
                GardenExpandedView(state: state)
                    .rotation3DEffect(
                        .degrees(state.isGardenExpanded ? 0 : 78),
                        axis: (1, 0, 0),
                        anchor: .bottom,
                        perspective: 0.45
                    )
                    .opacity(state.isGardenExpanded ? 1 : 0)
                    .allowsHitTesting(state.isGardenExpanded)
            }
            .animation(.easeInOut(duration: 0.62), value: state.isGardenExpanded)

            // ── Top-right toggle ──
            ExpandToggleButton(isExpanded: state.isGardenExpanded) {
                withAnimation(.easeInOut(duration: 0.62)) {
                    state.isGardenExpanded.toggle()
                }
            }
            .padding(14)
        }
        .background(Color(red: 0.94, green: 0.95, blue: 0.93))
        // Eagerly fetch books for ALL themes so the Garden's blooms are
        // populated without requiring the user to click each theme first.
        .task {
            for theme in IdeaTheme.allCases {
                await state.fetchBooksFromOpenLibrary(for: theme)
            }
        }
    }

    /// The original 3D axonometric content, factored out so it can be stacked
    /// with the new expanded view.
    @ViewBuilder
    private var threeDGarden: some View {
        GeometryReader { geo in
            let projection = AxonometricProjection(canvasSize: geo.size)
            let cs = self.clusters

            ZStack {
                skyToSoilGradient(in: geo.size)

                // Three layer planes (drawn back-to-front)
                ForEach(GardenLayer.allCases, id: \.self) { layer in
                    LayerPlane(
                        layer: layer,
                        projection: projection,
                        clusterCount: cs.count
                    )
                }

                // Stems/roots between layers
                ForEach(cs) { cluster in
                    StemsLayer(cluster: cluster, projection: projection,
                               clusterCount: cs.count, hover: state.gardenHover)
                }

                // Items on each layer (back-to-front: lower → middle → upper)
                ForEach(cs) { cluster in
                    LowerNutrients(cluster: cluster, projection: projection,
                                   clusterCount: cs.count, state: state)
                }
                ForEach(cs) { cluster in
                    MiddleClusterBud(cluster: cluster, projection: projection,
                                     clusterCount: cs.count, state: state)
                }
                ForEach(cs) { cluster in
                    UpperBlooms(cluster: cluster, projection: projection,
                                clusterCount: cs.count, state: state)
                }

                // Tooltip overlay
                if let hover = state.gardenHover {
                    GardenTooltip(hover: hover, state: state, clusters: cs,
                                  projection: projection, clusterCount: cs.count)
                }

                // Bottom cluster chip bar
                VStack {
                    Spacer()
                    ClusterChipBar(state: state, clusters: cs)
                        .padding(.bottom, 14)
                }
            }
        }
        .animation(.spring(response: 0.7, dampingFraction: 0.78), value: state.planterExpertise)
        .animation(.easeInOut(duration: 0.5), value: state.gardenerClimate)
    }

    @ViewBuilder
    private func skyToSoilGradient(in size: CGSize) -> some View {
        LinearGradient(
            colors: [
                Color(red: 0.90, green: 0.92, blue: 0.95),  // pale upper
                Color(red: 0.96, green: 0.95, blue: 0.92),
                Color(red: 0.93, green: 0.90, blue: 0.83)   // dusty lower
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

// MARK: - Garden layers

enum GardenLayer: Int, CaseIterable {
    case lower  = 0   // ideas / nutrients
    case middle = 1   // theme clusters
    case upper  = 2   // book blooms

    var label: String {
        switch self {
        case .lower:  return "ROOTS · ideas"
        case .middle: return "THEMES · clusters"
        case .upper:  return "BLOOMS · books"
        }
    }

    var color: Color {
        switch self {
        case .lower:  return Color(red: 0.40, green: 0.30, blue: 0.20)  // earth
        case .middle: return Color(red: 0.40, green: 0.55, blue: 0.30)  // moss
        case .upper:  return Color(red: 0.60, green: 0.40, blue: 0.55)  // bloom
        }
    }
}

// MARK: - Axonometric projection

struct AxonometricProjection {
    let canvasSize: CGSize

    /// How far depth (y) shifts horizontally (creates the iso angle).
    /// 0 = no skew (orthographic top), 0.5 = 30° iso.
    var horizontalShear: CGFloat = 0.55

    /// How much depth (y) compresses vertically. Smaller = more "top-down".
    var depthCompress: CGFloat = 0.32

    // Reserved screen-space margins (in pixels):
    private let bottomReserve: CGFloat = 84   // chip bar + a bit of breathing room
    private let topReserve:    CGFloat = 56   // layer labels + flower halo
    private let sideReserve:   CGFloat = 24

    /// Plane width (along x) on screen — accounts for the depth shear pushing
    /// the back-right corner further right than the front-right corner.
    var planeWidth: CGFloat {
        let usable = canvasSize.width - sideReserve * 2
        return max(140, usable - planeDepth * horizontalShear)
    }

    /// Plane depth (along y) on screen — clamped so it never gets so tall that
    /// it eats into the layer-stack height. Smaller canvases get a smaller plane.
    var planeDepth: CGFloat {
        let aspectScaled = canvasSize.height * 0.30
        return max(110, min(260, aspectScaled))
    }

    /// Vertical separation between adjacent layers.
    /// Adapts to the available canvas height so the upper layer never clips
    /// off the top, and the lower layer never sinks behind the chip bar.
    var layerGap: CGFloat {
        // depthBand is the on-screen vertical extent of one layer plane
        let depthBand = planeDepth * depthCompress
        // Available stacking room for the two gaps between three layers:
        let usable = canvasSize.height - topReserve - bottomReserve - depthBand
        let perGap = usable * 0.5
        return max(60, min(150, perGap))
    }

    /// Vertical screen offset (upward) for this layer's plane.
    func z(for layer: GardenLayer) -> CGFloat {
        CGFloat(layer.rawValue) * layerGap
    }

    /// Centre of the LOWER layer plane on screen.
    /// Anchored just above the chip bar so the front row of nutrients never
    /// falls behind it; the upper layer is then guaranteed to fit above
    /// because layerGap is sized accordingly.
    var origin: CGPoint {
        let depthHalf = planeDepth * depthCompress * 0.5
        let y = canvasSize.height - bottomReserve - depthHalf
        return CGPoint(x: canvasSize.width * 0.5, y: y)
    }

    /// Project a layer-local (lx, ly) on layer `layer` to screen coordinates.
    /// lx, ly are in [0,1] across the plane.
    func project(lx: CGFloat, ly: CGFloat, layer: GardenLayer) -> CGPoint {
        let x = (lx - 0.5) * planeWidth
        let y = (ly - 0.5) * planeDepth
        let sx = origin.x + x + y * horizontalShear
        let sy = origin.y + y * depthCompress - z(for: layer)
        return CGPoint(x: sx, y: sy)
    }

    /// Four corners of a layer plane (back-left, back-right, front-right, front-left)
    func planeCorners(_ layer: GardenLayer) -> [CGPoint] {
        [
            project(lx: 0, ly: 0, layer: layer),
            project(lx: 1, ly: 0, layer: layer),
            project(lx: 1, ly: 1, layer: layer),
            project(lx: 0, ly: 1, layer: layer)
        ]
    }
}

// MARK: - Layer plane (parallelogram)

private struct LayerPlane: View {
    let layer: GardenLayer
    let projection: AxonometricProjection
    let clusterCount: Int

    var body: some View {
        ZStack {
            // Plane fill
            Path { p in
                let c = projection.planeCorners(layer)
                p.move(to: c[0])
                p.addLine(to: c[1])
                p.addLine(to: c[2])
                p.addLine(to: c[3])
                p.closeSubpath()
            }
            .fill(layer.color.opacity(0.06))

            // Plane border
            Path { p in
                let c = projection.planeCorners(layer)
                p.move(to: c[0])
                p.addLine(to: c[1])
                p.addLine(to: c[2])
                p.addLine(to: c[3])
                p.closeSubpath()
            }
            .stroke(layer.color.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            // Cluster column dividers (vertical lines on the plane)
            ForEach(0..<clusterCount, id: \.self) { i in
                let lx = (CGFloat(i) + 0.5) / CGFloat(clusterCount)
                Path { p in
                    p.move(to: projection.project(lx: lx, ly: 0, layer: layer))
                    p.addLine(to: projection.project(lx: lx, ly: 1, layer: layer))
                }
                .stroke(layer.color.opacity(0.06), lineWidth: 0.5)
            }

            // Layer name (back-left corner)
            let backLeft = projection.project(lx: 0.02, ly: 0.05, layer: layer)
            Text(layer.label)
                .font(.system(size: 8, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(layer.color.opacity(0.5))
                .position(backLeft)
        }
    }
}

// MARK: - Item placement helpers

private extension GardenCanvasView.VirtualCluster {
    /// Local x along the plane width for this cluster.
    func clusterLX(of count: Int) -> CGFloat {
        (CGFloat(self.id) + 0.5) / CGFloat(count)
    }
}

private func placeAlongDepth(_ idx: Int, of total: Int) -> CGFloat {
    guard total > 1 else { return 0.5 }
    let t = CGFloat(idx) / CGFloat(total - 1)
    let jitter = sin(Double(idx) * 7.13 + Double(total) * 1.7) * 0.04
    let raw = 0.20 + t * 0.60 + CGFloat(jitter)
    // Clamp to [0.10, 0.92] so jittered items can't escape the layer plane
    return min(0.92, max(0.10, raw))
}

private func ideaXOffset(_ idx: Int, total: Int, slotWidth: CGFloat) -> CGFloat {
    // Inside-cluster horizontal jitter relative to clusterLX, kept small so
    // items don't bleed into the neighbouring cluster column.
    guard total > 0 else { return 0 }
    let jx = sin(Double(idx) * 5.31) * 0.30
    return CGFloat(jx) * slotWidth * 0.35
}

// MARK: - Stems / roots

private struct StemsLayer: View {
    let cluster: GardenCanvasView.VirtualCluster
    let projection: AxonometricProjection
    let clusterCount: Int
    let hover: GardenState.GardenHoverItem?

    private var clusterScreenPos: CGPoint {
        projection.project(lx: cluster.clusterLX(of: clusterCount), ly: 0.5, layer: .middle)
    }

    var body: some View {
        let isHoveredCluster = (hover == .cluster(cluster.id))

        ZStack {
            // Roots (lower → middle)
            ForEach(Array(cluster.ideas.enumerated()), id: \.element.id) { i, idea in
                let lx = cluster.clusterLX(of: clusterCount)
                  + ideaXOffset(i, total: cluster.ideas.count, slotWidth: 1.0/CGFloat(max(1, clusterCount)))
                let ly = placeAlongDepth(i, of: cluster.ideas.count)
                let from = projection.project(lx: lx, ly: ly, layer: .lower)
                let to = clusterScreenPos
                let hovered = isHoveredCluster || (hover == .idea(idea.id))
                Path { p in
                    p.move(to: from)
                    let cp1 = CGPoint(x: from.x, y: from.y - 60)
                    let cp2 = CGPoint(x: to.x, y: to.y + 70)
                    p.addCurve(to: to, control1: cp1, control2: cp2)
                }
                .stroke(
                    cluster.color.opacity(hovered ? 0.65 : 0.28),
                    lineWidth: hovered ? 1.6 : 1.0
                )
            }

            // Stems (middle → upper)
            ForEach(Array(cluster.books.enumerated()), id: \.element.id) { i, book in
                let lx = cluster.clusterLX(of: clusterCount)
                  + ideaXOffset(i, total: cluster.books.count, slotWidth: 1.0/CGFloat(max(1, clusterCount)))
                let ly = placeAlongDepth(i, of: cluster.books.count)
                let to = projection.project(lx: lx, ly: ly, layer: .upper)
                let from = clusterScreenPos
                let hovered = isHoveredCluster || (hover == .book(book.id))
                Path { p in
                    p.move(to: from)
                    let cp1 = CGPoint(x: from.x, y: from.y - 60)
                    let cp2 = CGPoint(x: to.x, y: to.y + 50)
                    p.addCurve(to: to, control1: cp1, control2: cp2)
                }
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.32, green: 0.55, blue: 0.30).opacity(hovered ? 0.7 : 0.4),
                            cluster.color.opacity(hovered ? 0.7 : 0.4)
                        ],
                        startPoint: .bottom, endPoint: .top),
                    lineWidth: hovered ? 2.0 : 1.4)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Lower layer (nutrients / ideas)

private struct LowerNutrients: View {
    let cluster: GardenCanvasView.VirtualCluster
    let projection: AxonometricProjection
    let clusterCount: Int
    @Bindable var state: GardenState

    var body: some View {
        ForEach(Array(cluster.ideas.enumerated()), id: \.element.id) { i, idea in
            let lx = cluster.clusterLX(of: clusterCount)
              + ideaXOffset(i, total: cluster.ideas.count, slotWidth: 1.0/CGFloat(max(1, clusterCount)))
            let ly = placeAlongDepth(i, of: cluster.ideas.count)
            let pos = projection.project(lx: lx, ly: ly, layer: .lower)
            let isHovered = state.gardenHover == .idea(idea.id)

            NutrientNode(
                idea: idea,
                isHovered: isHovered,
                color: cluster.color
            )
            // IMPORTANT: hover/tap must come BEFORE .position(), because
            // .position() expands the frame to fill the parent, which would
            // make every node hover/tap the entire canvas.
            .frame(width: 26, height: 18)
            .contentShape(Ellipse())
            .onHover { h in
                if h {
                    state.gardenHover = .idea(idea.id)
                } else if state.gardenHover == .idea(idea.id) {
                    state.gardenHover = nil
                }
            }
            .onTapGesture {
                state.selectedIdea = idea
                state.selectedTheme = cluster.primaryTheme
            }
            .position(pos)
        }
    }
}

private struct NutrientNode: View {
    let idea: Idea
    let isHovered: Bool
    let color: Color

    var body: some View {
        ZStack {
            // Top-down "pebble" — flattened ellipse
            Ellipse()
                .fill(idea.source == .staff
                      ? Color(red: 0.40, green: 0.30, blue: 0.20).opacity(0.25)
                      : Color(red: 0.32, green: 0.45, blue: 0.25).opacity(0.25))
                .frame(width: isHovered ? 16 : 11, height: isHovered ? 9 : 6)
            Ellipse()
                .fill(idea.source == .staff
                      ? Color(red: 0.40, green: 0.30, blue: 0.20)
                      : Color(red: 0.32, green: 0.50, blue: 0.25))
                .frame(width: isHovered ? 9 : 6, height: isHovered ? 6 : 4)

            if isHovered {
                Ellipse()
                    .strokeBorder(color, lineWidth: 1)
                    .frame(width: 18, height: 11)
            }
        }
        .contentShape(Ellipse().scale(2.2))
        .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
        .scaleEffect(isHovered ? 1.0 : 1.0)
        .animation(.easeInOut(duration: 0.15), value: isHovered)
    }
}

// MARK: - Middle layer (cluster buds / themes)

private struct MiddleClusterBud: View {
    let cluster: GardenCanvasView.VirtualCluster
    let projection: AxonometricProjection
    let clusterCount: Int
    @Bindable var state: GardenState

    var body: some View {
        let pos = projection.project(lx: cluster.clusterLX(of: clusterCount),
                                     ly: 0.5, layer: .middle)
        let isHovered = state.gardenHover == .cluster(cluster.id)
        let isSelected = state.selectedTheme == cluster.primaryTheme

        ClusterBud(color: cluster.color, ideaCount: cluster.ideas.count,
                   isHovered: isHovered, isSelected: isSelected)
            // Hover/tap before .position so each bud has its own hit area
            .frame(width: 70, height: 70)
            .contentShape(Circle())
            .onHover { h in
                if h {
                    state.gardenHover = .cluster(cluster.id)
                } else if state.gardenHover == .cluster(cluster.id) {
                    state.gardenHover = nil
                }
            }
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.3)) {
                    if state.selectedTheme == cluster.primaryTheme {
                        state.selectedTheme = nil
                    } else {
                        state.selectedTheme = cluster.primaryTheme
                    }
                }
            }
            .position(pos)
    }
}

private struct ClusterBud: View {
    let color: Color
    let ideaCount: Int
    let isHovered: Bool
    let isSelected: Bool

    private var radius: CGFloat {
        let base: CGFloat = 16
        return base + min(CGFloat(ideaCount) * 0.5, 10)
    }

    var body: some View {
        ZStack {
            if isSelected || isHovered {
                Circle().fill(color.opacity(0.18))
                    .frame(width: radius * 4, height: radius * 4)
                    .blur(radius: 8)
            } else {
                Circle().fill(color.opacity(0.10))
                    .frame(width: radius * 3, height: radius * 3)
                    .blur(radius: 5)
            }

            // Top-down rosette of overlapping circles
            ForEach(0..<6, id: \.self) { i in
                let angle = Double(i) * 2 * .pi / 6
                Circle()
                    .fill(color.opacity(0.5))
                    .frame(width: radius * 0.9, height: radius * 0.9)
                    .offset(x: cos(angle) * radius * 0.5,
                            y: sin(angle) * radius * 0.5)
            }
            // Centre disk
            Circle().fill(color.opacity(0.85))
                .frame(width: radius * 0.85, height: radius * 0.85)
            Circle().fill(.white.opacity(0.35))
                .frame(width: radius * 0.4, height: radius * 0.4)
                .offset(x: -radius * 0.15, y: -radius * 0.15)

            // Selection ring
            if isSelected {
                Circle().strokeBorder(color, lineWidth: 2)
                    .frame(width: radius * 2.6, height: radius * 2.6)
            } else if isHovered {
                Circle().strokeBorder(color.opacity(0.6), lineWidth: 1.5)
                    .frame(width: radius * 2.4, height: radius * 2.4)
            }
        }
        .contentShape(Circle().scale(1.6))
        .scaleEffect(isHovered ? 1.08 : 1.0)
        .shadow(color: color.opacity(isSelected ? 0.4 : 0.15),
                radius: isSelected ? 8 : 3, y: 2)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovered)
        .animation(.easeInOut(duration: 0.25), value: isSelected)
    }
}

// MARK: - Upper layer (blooms / books)

private struct UpperBlooms: View {
    let cluster: GardenCanvasView.VirtualCluster
    let projection: AxonometricProjection
    let clusterCount: Int
    @Bindable var state: GardenState

    var body: some View {
        ForEach(Array(cluster.books.enumerated()), id: \.element.id) { i, book in
            let lx = cluster.clusterLX(of: clusterCount)
              + ideaXOffset(i, total: cluster.books.count, slotWidth: 1.0/CGFloat(max(1, clusterCount)))
            let ly = placeAlongDepth(i, of: cluster.books.count)
            let pos = projection.project(lx: lx, ly: ly, layer: .upper)
            let isHovered = state.gardenHover == .book(book.id)
            let isSelected = state.selectedBook?.id == book.id

            FlowerNode(book: book, baseColor: cluster.color,
                       climate: state.gardenerClimate,
                       isHovered: isHovered, isSelected: isSelected)
            // Hover/tap before .position so each flower has its own hit area
            .frame(width: 36, height: 36)
            .contentShape(Circle())
            .onHover { h in
                if h {
                    state.gardenHover = .book(book.id)
                } else if state.gardenHover == .book(book.id) {
                    state.gardenHover = nil
                }
            }
            .onTapGesture {
                state.selectedBook = book
                state.selectedTheme = cluster.primaryTheme
            }
            .position(pos)
        }
    }
}

private struct FlowerNode: View {
    let book: Book
    let baseColor: Color
    let climate: Double
    let isHovered: Bool
    let isSelected: Bool

    private func rand(_ key: Int) -> Double {
        var hasher = Hasher()
        hasher.combine(book.id)
        hasher.combine(key)
        let raw = UInt64(bitPattern: Int64(hasher.finalize()))
        return Double(raw % 100_000) / 100_000.0
    }

    private var hueShift: Double { (rand(1) - 0.5) * 2 * climate * 100 }
    private var scale: Double { 1.0 + (rand(2) - 0.5) * 2 * climate * 0.45 }
    private var saturationBoost: Double { climate * 0.35 * rand(3) }
    private var petalCount: Int {
        if climate < 0.3 { return 6 }
        let extra = Int(climate * 4 * rand(4))
        return max(4, min(9, 5 + extra - 2))
    }
    private var petalAspect: CGFloat {
        let base: CGFloat = 0.65
        if climate < 0.3 { return base }
        return base + CGFloat((rand(5) - 0.5) * climate * 0.5)
    }

    var body: some View {
        ZStack {
            // Halo
            Circle().fill(baseColor.opacity(isHovered ? 0.32 : 0.18))
                .frame(width: 32, height: 32)
                .blur(radius: 6)

            // Petals
            ForEach(0..<petalCount, id: \.self) { i in
                let angle = Double(i) * 2 * .pi / Double(petalCount)
                Ellipse()
                    .fill(baseColor.opacity(0.85))
                    .frame(width: 9 * petalAspect, height: 16)
                    .offset(x: cos(angle - .pi / 2) * 7,
                            y: sin(angle - .pi / 2) * 7)
                    .rotationEffect(.radians(angle))
            }

            // Pistil
            Circle()
                .fill(LinearGradient(
                    colors: [Color(red: 0.99, green: 0.90, blue: 0.40),
                             Color(red: 0.95, green: 0.75, blue: 0.20)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 7, height: 7)

            if isSelected {
                Circle().strokeBorder(baseColor, lineWidth: 1.5)
                    .frame(width: 28, height: 28)
            }
        }
        .scaleEffect(scale * (isHovered ? 1.18 : 1.0))
        .hueRotation(.degrees(hueShift))
        .saturation(1.0 + saturationBoost)
        .shadow(color: baseColor.opacity(isHovered ? 0.4 : 0.25), radius: isHovered ? 6 : 3, y: 1)
        .contentShape(Circle().scale(1.4))
        .animation(.easeInOut(duration: 0.18), value: isHovered)
    }
}

// MARK: - Hover tooltip

private struct GardenTooltip: View {
    let hover: GardenState.GardenHoverItem
    let state: GardenState
    let clusters: [GardenCanvasView.VirtualCluster]
    let projection: AxonometricProjection
    let clusterCount: Int

    var body: some View {
        if let info = info() {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: info.icon)
                        .font(.system(size: 9))
                    Text(info.kind)
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.2)
                        .textCase(.uppercase)
                }
                .foregroundStyle(info.color)

                Text(info.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 240, alignment: .leading)

                if let subtitle = info.subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 240, alignment: .leading)
                }

                if !info.tags.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(info.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 8))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(info.color.opacity(0.12))
                                .foregroundStyle(info.color)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(10)
            .background(.ultraThinMaterial)
            .background(Color.white.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(info.color.opacity(0.25), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .position(x: clamp(info.position.x, min: 130, max: projection.canvasSize.width - 130),
                      y: max(60, info.position.y - 90))
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private struct TooltipInfo {
        let kind: String
        let icon: String
        let color: Color
        let title: String
        let subtitle: String?
        let tags: [String]
        let position: CGPoint
    }

    private func clamp<T: Comparable>(_ v: T, min lo: T, max hi: T) -> T {
        Swift.min(Swift.max(v, lo), hi)
    }

    private func info() -> TooltipInfo? {
        switch hover {
        case .idea(let id):
            guard let idea = state.ideas.first(where: { $0.id == id }),
                  let cluster = clusters.first(where: { $0.ideas.contains(where: { $0.id == id }) })
            else { return nil }
            // Compute idea screen position
            let i = cluster.ideas.firstIndex { $0.id == id } ?? 0
            let lx = cluster.clusterLX(of: clusterCount)
                + ideaXOffset(i, total: cluster.ideas.count, slotWidth: 1.0/CGFloat(max(1, clusterCount)))
            let ly = placeAlongDepth(i, of: cluster.ideas.count)
            let pos = projection.project(lx: lx, ly: ly, layer: .lower)
            return TooltipInfo(
                kind: "Nutrient · \(idea.source.rawValue)",
                icon: "leaf",
                color: GardenLayer.lower.color,
                title: idea.text,
                subtitle: cluster.label,
                tags: idea.keywords,
                position: pos
            )

        case .cluster(let cid):
            guard let cluster = clusters.first(where: { $0.id == cid }) else { return nil }
            let pos = projection.project(lx: cluster.clusterLX(of: clusterCount),
                                         ly: 0.5, layer: .middle)
            return TooltipInfo(
                kind: "Theme cluster",
                icon: "circle.hexagonpath.fill",
                color: cluster.color,
                title: cluster.label,
                subtitle: "\(cluster.ideas.count) voices · \(cluster.books.count) books · click to open panel",
                tags: [],
                position: pos
            )

        case .book(let bid):
            guard let book = state.books.first(where: { $0.id == bid }),
                  let cluster = clusters.first(where: { $0.books.contains(where: { $0.id == bid }) })
            else { return nil }
            let i = cluster.books.firstIndex { $0.id == bid } ?? 0
            let lx = cluster.clusterLX(of: clusterCount)
                + ideaXOffset(i, total: cluster.books.count, slotWidth: 1.0/CGFloat(max(1, clusterCount)))
            let ly = placeAlongDepth(i, of: cluster.books.count)
            let pos = projection.project(lx: lx, ly: ly, layer: .upper)
            var tags: [String] = []
            if let year = book.firstPublishYear { tags.append("\(year)") }
            if book.olKey != nil { tags.append("Open Library") }
            return TooltipInfo(
                kind: "Bloom · book",
                icon: "book.fill",
                color: GardenLayer.upper.color,
                title: book.title,
                subtitle: book.author,
                tags: tags,
                position: pos
            )
        }
    }
}

// MARK: - Layer labels (top-left)

private struct LayerLabelsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(GardenLayer.allCases.reversed(), id: \.self) { layer in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(layer.color)
                        .frame(width: 3, height: 14)
                    Text(layer.label)
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(layer.color.opacity(0.75))
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
        )
        .padding(.top, 14).padding(.leading, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

// MARK: - Cluster chip bar (bottom)

private struct ClusterChipBar: View {
    @Bindable var state: GardenState
    let clusters: [GardenCanvasView.VirtualCluster]

    var body: some View {
        HStack(spacing: 6) {
            // "All" chip — clears selection
            ClusterChip(
                label: "All",
                count: clusters.reduce(0) { $0 + $1.ideas.count },
                color: Color(red: 0.45, green: 0.44, blue: 0.42),
                isActive: state.selectedTheme == nil,
                isHoverHighlighted: false
            ) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    state.selectedTheme = nil
                    state.selectedIdea = nil
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(clusters) { cluster in
                        let isHovered: Bool = {
                            switch state.gardenHover {
                            case .cluster(let cid): return cid == cluster.id
                            default: return false
                            }
                        }()
                        ClusterChip(
                            label: cluster.label,
                            count: cluster.ideas.count,
                            color: cluster.color,
                            isActive: state.selectedTheme == cluster.primaryTheme,
                            isHoverHighlighted: isHovered
                        ) {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                if state.selectedTheme == cluster.primaryTheme {
                                    state.selectedTheme = nil
                                } else {
                                    state.selectedTheme = cluster.primaryTheme
                                }
                            }
                        }
                        .onHover { h in
                            state.gardenHover = h ? .cluster(cluster.id) : nil
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: 540)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.92))
                .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
        )
    }
}

private struct ClusterChip: View {
    let label: String
    let count: Int
    let color: Color
    let isActive: Bool
    let isHoverHighlighted: Bool
    let action: () -> Void

    private var highlighted: Bool { isActive || isHoverHighlighted }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: highlighted ? .semibold : .medium))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(color.opacity(0.12))
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(highlighted ? color : Color(red: 0.45, green: 0.44, blue: 0.42))
            .background(highlighted ? color.opacity(isActive ? 0.15 : 0.10) : Color.white.opacity(0.7))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(
                highlighted ? color.opacity(isActive ? 0.5 : 0.35) : Color.black.opacity(0.06),
                lineWidth: isHoverHighlighted && !isActive ? 1.5 : 0.5))
            .scaleEffect(isHoverHighlighted && !isActive ? 1.05 : 1.0)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: isHoverHighlighted)
    }
}

// MARK: - Expanded View — all reading interests as text cards

private struct GardenExpandedView: View {
    @Bindable var state: GardenState
    @Environment(\.openWindow) private var openWindow

    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 14)]

    var body: some View {
        ZStack {
            // Paper / soil-toned background
            LinearGradient(
                colors: [
                    Color(red: 0.97, green: 0.96, blue: 0.92),
                    Color(red: 0.93, green: 0.89, blue: 0.80)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        // Add card — entry point
                        AddInterestCard {
                            openWindow(id: "submit-voice")
                        }

                        // All ideas, sorted: most-recently-submitted first
                        ForEach(orderedIdeas) { idea in
                            InterestCard(idea: idea, themes: state.themes(for: idea))
                                .rotationEffect(.degrees(jitterAngle(for: idea.id)))
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    /// Recent submissions (newest in front) followed by the seeded ideas.
    private var orderedIdeas: [Idea] {
        let recentIDs = Set(state.recentSubmissions.map(\.id))
        let recent = state.recentSubmissions
        let rest = state.ideas.filter { !recentIDs.contains($0.id) }
        return recent + rest
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("All Reading Interests")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                Text("\(state.ideas.count) interests · submitted by community and library staff")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                openWindow(id: "submit-voice")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 13))
                    Text("Add").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(Color(red: 0.40, green: 0.30, blue: 0.20)))
                .shadow(color: Color.black.opacity(0.15), radius: 4, y: 1)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }

    private func jitterAngle(for id: String) -> Double {
        let h = abs(id.hashValue) % 100
        return Double(h - 50) / 50.0 * 1.6   // ±1.6°
    }
}

// MARK: - Interest text card

private struct InterestCard: View {
    let idea: Idea
    let themes: Set<IdeaTheme>

    private var sourceColor: Color {
        idea.source == .staff
            ? Color(red: 0.40, green: 0.36, blue: 0.56)
            : Color(red: 0.32, green: 0.55, blue: 0.45)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Source badge + id
            HStack(spacing: 5) {
                Image(systemName: idea.source.icon)
                    .font(.system(size: 9))
                Text(idea.source.rawValue)
                    .font(.system(size: 9, weight: .semibold))
                Spacer()
                Text(idea.id)
                    .font(.system(size: 8, weight: .regular, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(sourceColor)

            // Text body
            Text(idea.text)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            // Keywords
            if !idea.keywords.isEmpty {
                FlowChips {
                    ForEach(idea.keywords.prefix(5), id: \.self) { kw in
                        Text(kw)
                            .font(.system(size: 8.5))
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.secondary.opacity(0.10))
                            .clipShape(Capsule())
                    }
                }
            }

            // Theme memberships
            if !themes.isEmpty {
                FlowChips {
                    ForEach(Array(themes).sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { t in
                        HStack(spacing: 3) {
                            Circle().fill(t.color).frame(width: 4, height: 4)
                            Text(t.label).font(.system(size: 8, weight: .medium))
                        }
                        .foregroundStyle(t.color)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(t.color.opacity(0.10))
                        .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.08), radius: 5, y: 2)
    }
}

// MARK: - Add card

private struct AddInterestCard: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Color(red: 0.40, green: 0.30, blue: 0.20))
                Text("Add a reading interest")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.40, green: 0.30, blue: 0.20))
                Text("Opens the submission window")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 24).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 140)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(red: 0.40, green: 0.30, blue: 0.20).opacity(isHovered ? 0.08 : 0.05))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        Color(red: 0.40, green: 0.30, blue: 0.20).opacity(0.30),
                        style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                    )
            }
            .scaleEffect(isHovered ? 1.02 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.18), value: isHovered)
    }
}

// MARK: - Expanded/3D toggle button

private struct ExpandToggleButton: View {
    let isExpanded: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "cube.transparent" : "rectangle.grid.2x2")
                    .font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Text(isExpanded ? "3D Garden" : "All Interests")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(
                Capsule().fill(LinearGradient(
                    colors: [
                        Color(red: 0.40, green: 0.30, blue: 0.20),
                        Color(red: 0.58, green: 0.42, blue: 0.26)
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: Color.black.opacity(0.18), radius: isHovered ? 8 : 4, y: 2)
            .scaleEffect(isHovered ? 1.04 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isExpanded
              ? "Switch to the 3D axonometric garden"
              : "Show every reading interest as a flat text card")
        .animation(.easeInOut(duration: 0.18), value: isHovered)
    }
}

// MARK: - FlowChips — auto-wrapping horizontal stack of chip-shaped views

private struct FlowChips<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        FlowChipsLayout {
            content
        }
    }
}

private struct FlowChipsLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(proposal: proposal, subviews: subviews)
        for (i, offset) in r.offsets.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + offset.x, y: bounds.minY + offset.y),
                              proposal: .unspecified)
        }
    }
    private func arrange(proposal: ProposedViewSize, subviews: Subviews)
        -> (offsets: [CGPoint], size: CGSize) {
        let maxW = proposal.width ?? .infinity
        var offsets: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for sv in subviews {
            let sz = sv.sizeThatFits(.unspecified)
            if x + sz.width > maxW && x > 0 {
                x = 0; y += rowH + spacing; rowH = 0
            }
            offsets.append(CGPoint(x: x, y: y))
            rowH = max(rowH, sz.height)
            x += sz.width + spacing
            maxX = max(maxX, x)
        }
        return (offsets, CGSize(width: maxX, height: y + rowH))
    }
}
