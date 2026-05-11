import SwiftUI

// MARK: - Palette (light, warm)

private enum Palette {
    static let bg       = Color(red: 0.96, green: 0.95, blue: 0.93)
    static let surface  = Color.white
    static let nodeFill = Color(red: 0.92, green: 0.91, blue: 0.89)   // warm stone
    static let nodeStroke = Color(red: 0.78, green: 0.76, blue: 0.73)
    static let textPri  = Color(red: 0.15, green: 0.15, blue: 0.14)
    static let textSec  = Color(red: 0.45, green: 0.44, blue: 0.42)
    static let staffAccent = Color(red: 0.40, green: 0.36, blue: 0.56) // subtle purple
}

// MARK: - Idea Map

struct IdeaMapView: View {
    @Bindable var state: GardenState
    @Environment(\.openWindow) private var openWindow

    private var lookup: [String: Idea] {
        Dictionary(uniqueKeysWithValues: state.ideas.map { ($0.id, $0) })
    }

    var body: some View {
        ZStack {
            // ── Background + drag surface ──
            Palette.bg.ignoresSafeArea()
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            state.canvasDragOffset = value.translation
                        }
                        .onEnded { value in
                            state.canvasOffset = CGSize(
                                width: state.canvasOffset.width + value.translation.width,
                                height: state.canvasOffset.height + value.translation.height
                            )
                            state.canvasDragOffset = .zero
                        }
                )

            // ── Pannable graph content ──
            let offset = state.totalCanvasOffset
            ZStack {
                // ── Connection lines (no hit testing — purely visual) ──
                ForEach(state.connections) { conn in
                    if let a = lookup[conn.from], let b = lookup[conn.to] {
                        ConnectionLine(
                            from: a.position, to: b.position,
                            theme: conn.theme,
                            selectedTheme: state.selectedTheme,
                            isPartOfSelected: isConnSelected(conn),
                            isHoverHighlighted: isConnHovered(conn)
                        )
                    }
                }
                .allowsHitTesting(false)

                // ── Nodes ──
                ForEach(state.ideas) { idea in
                    let ideaThemes = state.themes(for: idea)
                    let touched = touchesSelected(idea, themes: ideaThemes)
                    let dimmed = state.selectedTheme != nil && !touched
                    let selected = state.selectedIdea?.id == idea.id
                    let hovered = state.hoveredIdea?.id == idea.id
                    let hoverConnected = isConnectedToHovered(idea)

                    IdeaNode(
                        idea: idea,
                        ideaThemes: ideaThemes,
                        isSelected: selected,
                        isDimmed: dimmed,
                        isTouched: touched,
                        isHovered: hovered,
                        isHoverConnected: hoverConnected,
                        activeTheme: state.selectedTheme
                    )
                    .frame(width: 70, height: 70)
                    .contentShape(Circle().scale(1.3))
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            if state.selectedIdea?.id == idea.id {
                                state.selectedIdea = nil
                                state.themeChooserIdea = nil
                            } else if ideaThemes.count > 1 {
                                state.selectedIdea = idea
                                state.themeChooserIdea = idea
                            } else {
                                state.selectedIdea = idea
                                state.themeChooserIdea = nil
                                state.selectedTheme = ideaThemes.first
                            }
                        }
                    }
                    .onHover { h in
                        withAnimation(.easeOut(duration: 0.12)) {
                            state.hoveredIdea = h ? idea : nil
                        }
                    }
                    .position(idea.position)
                    .zIndex(selected ? 10 : hovered ? 5 : 1)
                }

                // ── Hover tooltip (frosted glass) ──
                if let hovered = state.hoveredIdea, state.themeChooserIdea == nil {
                    let hovThemes = state.themes(for: hovered)
                    VoiceTooltip(idea: hovered, ideaThemes: hovThemes, activeTheme: state.selectedTheme)
                        .position(x: tooltipX(for: hovered), y: hovered.position.y - 60)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .zIndex(20)
                }

                // ── Theme chooser (click on multi-theme node) ──
                if let chooserIdea = state.themeChooserIdea {
                    let chooserThemes = state.themes(for: chooserIdea)
                    ThemeChooser(idea: chooserIdea, ideaThemes: chooserThemes) { chosenTheme in
                        withAnimation(.easeInOut(duration: 0.3)) {
                            state.selectedTheme = chosenTheme
                            state.themeChooserIdea = nil
                        }
                    }
                    .position(x: tooltipX(for: chooserIdea), y: chooserIdea.position.y - 60)
                    .zIndex(25)
                }
            }
            .offset(x: offset.width, y: offset.height)

            // ── Bottom bar (fixed, not panned) ──
            VStack {
                Spacer()
                HStack(spacing: 16) {
                    HStack(spacing: 6) {
                        FilterChip(label: "All", color: Palette.textSec,
                                   isActive: state.selectedTheme == nil,
                                   isHoverHighlighted: false) {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                state.selectedTheme = nil
                                state.selectedIdea = nil
                                state.themeChooserIdea = nil
                            }
                        }
                        ForEach(IdeaTheme.allCases) { theme in
                            let hoverHL: Bool = {
                                guard let hov = state.hoveredIdea else { return false }
                                return state.themes(for: hov).contains(theme)
                            }()
                            FilterChip(label: theme.label, color: theme.color,
                                       isActive: state.selectedTheme == theme,
                                       isHoverHighlighted: hoverHL) {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    if state.selectedTheme == theme {
                                        state.selectedTheme = nil
                                        state.selectedIdea = nil
                                    } else {
                                        state.selectedTheme = theme
                                        state.selectedIdea = nil
                                    }
                                    state.themeChooserIdea = nil
                                }
                            }
                        }
                    }

                    Rectangle().fill(Palette.nodeStroke).frame(width: 1, height: 16)

                    HStack(spacing: 14) {
                        HStack(spacing: 4) {
                            Circle().fill(Palette.nodeFill)
                                .frame(width: 8, height: 8)
                                .overlay { Circle().strokeBorder(Palette.nodeStroke, lineWidth: 0.5) }
                            Text("Community").font(.system(size: 9)).foregroundStyle(Palette.textSec)
                        }
                        HStack(spacing: 4) {
                            DiamondShape().fill(Palette.staffAccent.opacity(0.2))
                                .frame(width: 10, height: 10)
                                .overlay { DiamondShape().strokeBorder(Palette.staffAccent, lineWidth: 0.5) }
                            Text("Staff").font(.system(size: 9)).foregroundStyle(Palette.textSec)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Palette.surface.opacity(0.92))
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
                .padding(.bottom, 14)
            }

            // ── Top bar (fixed, not panned) ──
            VStack {
                HStack {
                    StatsBar(state: state)
                    Spacer()
                    Button {
                        openWindow(id: "submit-voice")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus.bubble.fill")
                                .font(.system(size: 11))
                            Text("Submit interest")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Palette.staffAccent)
                        .clipShape(Capsule())
                        .shadow(color: Palette.staffAccent.opacity(0.3), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .help("Submit a reading interest (⇧⌘N)")
                }
                Spacer()
            }
            .padding(14)
        }
        .clipped()
        .frame(minWidth: 500, minHeight: 400)
    }

    private func touchesSelected(_ idea: Idea, themes: Set<IdeaTheme>) -> Bool {
        guard let sel = state.selectedTheme else { return true }
        return themes.contains(sel)
    }

    private func isConnSelected(_ conn: Connection) -> Bool {
        guard let sel = state.selectedTheme else { return false }
        return conn.theme == sel
    }

    private func isConnHovered(_ conn: Connection) -> Bool {
        guard let hov = state.hoveredIdea else { return false }
        return conn.from == hov.id || conn.to == hov.id
    }

    private func isConnectedToHovered(_ idea: Idea) -> Bool {
        guard let hov = state.hoveredIdea, hov.id != idea.id else { return false }
        return state.connections.contains {
            ($0.from == hov.id && $0.to == idea.id) ||
            ($0.to == hov.id && $0.from == idea.id)
        }
    }

    private func tooltipX(for idea: Idea) -> CGFloat {
        return min(max(idea.position.x, 130), 680)
    }
}

// MARK: - Stats Bar

private struct StatsBar: View {
    let state: GardenState

    var body: some View {
        HStack(spacing: 14) {
            if let theme = state.selectedTheme {
                let conns = state.connections.filter { $0.theme == theme }.count
                let ids = Set(state.connections.filter { $0.theme == theme }.flatMap { [$0.from, $0.to] })
                StatPill(value: "\(conns)", label: "connections", color: theme.color)
                StatPill(value: "\(ids.count)", label: "voices", color: theme.color)
            } else {
                StatPill(value: "\(state.ideas.count)", label: "voices", color: Palette.textSec)
                StatPill(value: "\(state.connections.count)", label: "connections", color: Palette.textSec)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: state.selectedTheme)
    }
}

private struct StatPill: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Palette.textSec)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.surface.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.04), radius: 4, y: 1)
    }
}

// MARK: - Connection Line

private struct ConnectionLine: View {
    let from: CGPoint
    let to: CGPoint
    let theme: IdeaTheme
    let selectedTheme: IdeaTheme?
    let isPartOfSelected: Bool
    let isHoverHighlighted: Bool

    private var isActive: Bool { selectedTheme == nil || isPartOfSelected }
    private var isFocused: Bool { isPartOfSelected && selectedTheme != nil }

    private var lineOpacity: Double {
        if isHoverHighlighted { return 0.75 }
        if isFocused { return 0.65 }
        if isActive { return 0.18 }
        return 0.04
    }

    private var lineWidth: CGFloat {
        if isHoverHighlighted { return 2.5 }
        if isFocused { return 2.0 }
        return 1.0
    }

    var body: some View {
        ZStack {
            if isFocused || isHoverHighlighted {
                Path { p in p.move(to: from); p.addLine(to: to) }
                    .stroke(theme.color.opacity(isHoverHighlighted ? 0.25 : 0.18), lineWidth: 7)
                    .blur(radius: 4)
            }
            Path { p in p.move(to: from); p.addLine(to: to) }
                .stroke(theme.color.opacity(lineOpacity), lineWidth: lineWidth)
        }
        .animation(.easeInOut(duration: 0.2), value: isHoverHighlighted)
        .animation(.easeInOut(duration: 0.35), value: selectedTheme)
    }
}

// MARK: - Idea Node

private struct IdeaNode: View {
    let idea: Idea
    let ideaThemes: Set<IdeaTheme>
    let isSelected: Bool
    let isDimmed: Bool
    let isTouched: Bool
    let isHovered: Bool
    let isHoverConnected: Bool
    let activeTheme: IdeaTheme?

    private var nodeSize: CGFloat {
        let base: CGFloat = idea.source == .staff ? 26 : 20
        let best = idea.similarityScores.values.max() ?? 0.5
        return base + CGFloat(best) * 10
    }

    private var ringColor: Color {
        if isHovered, let first = ideaThemes.first {
            return first.color
        }
        if let theme = activeTheme, isTouched {
            return theme.color
        }
        if isHoverConnected {
            return Palette.textPri.opacity(0.5)
        }
        return idea.source == .staff ? Palette.staffAccent : Palette.nodeStroke
    }

    private var fillColor: Color {
        if isDimmed { return Palette.nodeFill.opacity(0.4) }
        if isHovered { return Palette.nodeFill }
        if let theme = activeTheme, isTouched {
            return theme.color.opacity(0.12)
        }
        return idea.source == .staff ? Palette.staffAccent.opacity(0.08) : Palette.nodeFill
    }

    private var ringWidth: CGFloat {
        if isSelected { return 2.5 }
        if isHovered { return 2.0 }
        if isHoverConnected { return 1.5 }
        if isTouched && activeTheme != nil { return 1.2 }
        return 0.8
    }

    var body: some View {
        ZStack {
            if isHovered {
                ForEach(Array(ideaThemes).sorted(by: { $0.rawValue < $1.rawValue })) { t in
                    Circle()
                        .fill(t.color.opacity(0.12))
                        .frame(width: nodeSize * 2.2, height: nodeSize * 2.2)
                        .blur(radius: 8)
                }
            } else if isTouched, let theme = activeTheme {
                Group {
                    if idea.source == .staff {
                        DiamondShape()
                            .fill(theme.color.opacity(0.10))
                            .frame(width: nodeSize * 2, height: nodeSize * 2)
                    } else {
                        Circle()
                            .fill(theme.color.opacity(0.10))
                            .frame(width: nodeSize * 2, height: nodeSize * 2)
                    }
                }
                .blur(radius: 6)
            }

            if idea.source == .staff {
                DiamondShape()
                    .fill(fillColor)
                    .frame(width: nodeSize, height: nodeSize)
                    .overlay {
                        DiamondShape().strokeBorder(ringColor, lineWidth: ringWidth)
                    }
                    .overlay {
                        Image(systemName: "building.columns.fill")
                            .font(.system(size: nodeSize * 0.28))
                            .foregroundStyle(isDimmed ? Palette.textSec.opacity(0.3) : Palette.staffAccent.opacity(0.6))
                    }
            } else {
                Circle()
                    .fill(fillColor)
                    .frame(width: nodeSize, height: nodeSize)
                    .overlay {
                        Circle().strokeBorder(ringColor, lineWidth: ringWidth)
                    }
            }

            if (ideaThemes.count > 1 || isHovered) && !isDimmed {
                HStack(spacing: 3) {
                    ForEach(Array(ideaThemes).sorted(by: { $0.rawValue < $1.rawValue })) { t in
                        Circle()
                            .fill(t.color)
                            .frame(width: isHovered ? 7 : 5, height: isHovered ? 7 : 5)
                            .shadow(color: isHovered ? t.color.opacity(0.4) : .clear, radius: 3)
                    }
                }
                .offset(y: nodeSize / 2 + 7)
            }
        }
        .shadow(color: isSelected ? ringColor.opacity(0.3) :
                    isHovered ? Palette.textPri.opacity(0.12) : .black.opacity(0.05),
                radius: isSelected ? 8 : isHovered ? 6 : 2, y: 1)
        .scaleEffect(isHovered ? 1.25 : isHoverConnected ? 1.08 : 1.0)
        .opacity(isDimmed ? 0.35 : 1.0)
        .animation(.easeInOut(duration: 0.15), value: isHovered)
        .animation(.easeInOut(duration: 0.15), value: isHoverConnected)
        .animation(.easeInOut(duration: 0.3), value: isDimmed)
        .animation(.easeInOut(duration: 0.3), value: isSelected)
        .animation(.easeInOut(duration: 0.3), value: activeTheme)
    }
}

// MARK: - Tooltip

private struct VoiceTooltip: View {
    let idea: Idea
    let ideaThemes: Set<IdeaTheme>
    let activeTheme: IdeaTheme?

    private var sortedThemes: [IdeaTheme] {
        Array(ideaThemes).sorted(by: { $0.rawValue < $1.rawValue })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: idea.source.icon).font(.system(size: 8))
                Text(idea.source.rawValue).font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(idea.source == .staff ? Palette.staffAccent : Palette.textSec)

            Text(idea.text)
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.textPri)
                .fixedSize(horizontal: false, vertical: true)

            if !sortedThemes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sortedThemes) { t in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5).fill(t.color).frame(width: 3, height: 14)
                            Text(t.label).font(.system(size: 9, weight: .medium)).foregroundStyle(t.color)
                            Spacer()
                            let score = idea.score(for: t)
                            if score > 0 {
                                Text(String(format: "%.0f%%", score * 100))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(Palette.textSec)
                            }
                        }
                    }
                }
                .padding(6)
                .background(Palette.bg.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(10)
        .frame(width: 260)
        .background(.ultraThinMaterial.opacity(0.85))
        .background(Palette.surface.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.4), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

// MARK: - Filter Chip

private struct FilterChip: View {
    let label: String
    let color: Color
    let isActive: Bool
    let isHoverHighlighted: Bool
    let action: () -> Void

    private var highlighted: Bool { isActive || isHoverHighlighted }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: highlighted ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(highlighted ? color.opacity(isActive ? 0.15 : 0.10) : Palette.surface.opacity(0.5))
            .foregroundStyle(highlighted ? color : Palette.textSec)
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        highlighted ? color.opacity(isActive ? 0.5 : 0.35) : Color.black.opacity(0.06),
                        lineWidth: isHoverHighlighted && !isActive ? 1.5 : 0.5
                    )
            }
            .scaleEffect(isHoverHighlighted && !isActive ? 1.05 : 1.0)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: isHoverHighlighted)
    }
}

// MARK: - Theme Chooser (for multi-theme nodes)

private struct ThemeChooser: View {
    let idea: Idea
    let ideaThemes: Set<IdeaTheme>
    let onChoose: (IdeaTheme) -> Void

    private var sortedThemes: [IdeaTheme] {
        Array(ideaThemes).sorted(by: { $0.rawValue < $1.rawValue })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: idea.source.icon).font(.system(size: 8))
                Text(idea.source.rawValue).font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(idea.source == .staff ? Palette.staffAccent : Palette.textSec)

            Text(idea.text)
                .font(.system(size: 11))
                .foregroundStyle(Palette.textPri)
                .fixedSize(horizontal: false, vertical: true)

            Text("This voice belongs to multiple themes. Choose one to explore:")
                .font(.system(size: 9))
                .foregroundStyle(Palette.textSec)

            VStack(spacing: 5) {
                ForEach(sortedThemes) { t in
                    Button {
                        onChoose(t)
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2).fill(t.color).frame(width: 4, height: 22)
                            Text(t.label).font(.system(size: 11, weight: .medium)).foregroundStyle(t.color)
                            Spacer()
                            let score = idea.score(for: t)
                            if score > 0 {
                                Text(String(format: "%.0f%%", score * 100))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(Palette.textSec)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(t.color.opacity(0.5))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(t.color.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(t.color.opacity(0.15), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 270)
        .background(.ultraThinMaterial.opacity(0.9))
        .background(Palette.surface.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.5), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}

// MARK: - Diamond Shape

private struct DiamondShape: InsettableShape, @unchecked Sendable {
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> DiamondShape {
        DiamondShape(insetAmount: insetAmount + amount)
    }
}
