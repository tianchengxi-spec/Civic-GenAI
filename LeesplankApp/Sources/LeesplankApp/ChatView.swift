import SwiftUI
import LLM

struct ChatView: View {
    @ObservedObject var state: AppState
    @Binding var language: AppLanguage
    let l: L
    @State private var input = ""
    @FocusState private var inputFocused: Bool

    private var isSimplifier: Bool { state.activeModel?.isSimplifier ?? true }

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 8) {
                Image(systemName: state.activeModel?.icon ?? "text.badge.checkmark")
                    .foregroundStyle(Color.accentColor)
                Text(state.activeModel?.rawValue ?? "Leesplank")
                    .font(.headline)
                Spacer()
                LanguageToggle(language: $language)
                Button(l.changeModel, systemImage: "arrow.left.circle") {
                    state.backToSetup()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(state.isGenerating)
                if state.isGenerating {
                    Button(l.stop, systemImage: "stop.circle") {
                        state.stopGenerating()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button(l.clearChat, systemImage: "trash") {
                    state.clearHistory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(state.messages.isEmpty && !state.isGenerating)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            // Messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if state.messages.isEmpty && !state.isGenerating {
                            WelcomeMessage(model: state.activeModel, l: l)
                                .padding(.top, 40)
                        }

                        ForEach(state.messages) { message in
                            MessageRow(message: message, isSimplifier: isSimplifier, l: l)
                        }

                        if state.isGenerating, let bot = state.bot {
                            LiveResponseRow(bot: bot, isSimplifier: isSimplifier, l: l)
                                .id("live")
                        }
                    }
                    .padding(.vertical, 12)
                }
                .onChange(of: state.messages.count) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(state.messages.last?.id, anchor: .bottom)
                    }
                }
                .onChange(of: state.isGenerating) {
                    if state.isGenerating {
                        withAnimation { proxy.scrollTo("live", anchor: .bottom) }
                    }
                }
            }

            Divider()

            // Input bar
            HStack(spacing: 10) {
                TextField(l.inputPlaceholder, text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .onSubmit { sendMessage() }

                Button(action: sendMessage) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.3))
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .onAppear { inputFocused = true }
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !state.isGenerating
    }

    private func sendMessage() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !state.isGenerating else { return }
        input = ""
        Task { await state.send(text) }
    }
}

// MARK: - Welcome

private struct WelcomeMessage: View {
    let model: ModelChoice?
    let l: L

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: model?.icon ?? "text.badge.checkmark")
                .font(.system(size: 36))
                .foregroundStyle(Color.accentColor.opacity(0.6))
            Text(model?.rawValue ?? "Ready")
                .font(.title3.bold())
                .foregroundStyle(.secondary)
            Text(l.welcomeText(model))
                .font(.callout)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

// MARK: - Message Row

private struct MessageRow: View {
    let message: ChatMessage
    var isSimplifier: Bool
    let l: L

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon
                .frame(width: 28, height: 28)
                .background(iconBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(roleLabel)
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Text(message.content)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 40)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var icon: some View {
        switch message.role {
        case .user:
            Image(systemName: "person.fill")
                .font(.caption)
                .foregroundStyle(.white)
        case .assistant:
            Image(systemName: "sparkles")
                .font(.caption)
                .foregroundStyle(.white)
        }
    }

    private var iconBackground: Color {
        switch message.role {
        case .user: .blue
        case .assistant: .green
        }
    }

    private var roleLabel: String {
        switch message.role {
        case .user:     l.userLabel(isSimplifier: isSimplifier)
        case .assistant: l.assistantLabel(isSimplifier: isSimplifier, modelName: "SmolLM3")
        }
    }
}

// MARK: - Live Streaming Response

private struct LiveResponseRow: View {
    @ObservedObject var bot: LLM
    var isSimplifier: Bool
    let l: L

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.caption)
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(.green)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(l.assistantLabel(isSimplifier: isSimplifier, modelName: "SmolLM3"))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                if bot.output.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 2)
                } else {
                    Text(bot.output)
                        .textSelection(.enabled)
                }
            }

            Spacer(minLength: 40)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}
