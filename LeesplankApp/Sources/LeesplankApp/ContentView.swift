import SwiftUI
import LLM

struct ChatMessage: Identifiable {
    let id = UUID()
    let role: Role
    let content: String

    enum Role { case user, assistant }
}

enum ModelChoice: String, CaseIterable, Identifiable {
    case leesplank = "Leesplank EuroLLM-1.7B"
    case smollm3   = "SmolLM3-3B"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .leesplank: "text.badge.checkmark"
        case .smollm3:   "brain"
        }
    }

    var isSimplifier: Bool { self == .leesplank }
}

@MainActor
final class AppState: ObservableObject {
    @Published var bot: LLM?
    @Published var phase: Phase = .idle
    @Published var messages: [ChatMessage] = []
    @Published var isGenerating = false
    @Published var activeModel: ModelChoice?

    enum Phase: Equatable {
        case idle, loading, ready, error(String)
    }

    private static let leesplankPrompt = """
        Je bent een AI-assistent die Nederlandse teksten vereenvoudigt naar een \
        helder, toegankelijk niveau voor iedereen, vergelijkbaar met de heldere taal \
        die het Jeugdjournaal gebruikt. Behoud de betekenis en belangrijke informatie, \
        maar gebruik eenvoudigere woorden en kortere zinnen. Schrijf niet kinderlijk, \
        maar wel toegankelijk.
        """

    private static let smolLM3Prompt = "You are a helpful, harmless, and honest AI assistant."

    private static let modelsDir = NSString(
        string: "~/Documents/Project ExP/Civic GenAI Prototype/models"
    ).expandingTildeInPath

    private static let leesplankPath = modelsDir + "/leesplank-eurollm-1.7b.gguf"
    private static let smolLM3Path   = modelsDir + "/smollm3-3b-q8_0.gguf"

    func loadModel(_ choice: ModelChoice, l: L) {
        phase = .loading
        activeModel = choice

        let path: String
        let prompt: String
        switch choice {
        case .leesplank:
            path = Self.leesplankPath
            prompt = Self.leesplankPrompt
        case .smollm3:
            path = Self.smolLM3Path
            prompt = Self.smolLM3Prompt
        }

        guard FileManager.default.fileExists(atPath: path) else {
            phase = .error("\(l.modelNotFound): \(path)")
            return
        }
        let url = URL(fileURLWithPath: path)
        guard let bot = LLM(from: url, template: .chatML(prompt)) else {
            phase = .error(l.couldNotInit(choice.rawValue))
            return
        }
        self.bot = bot
        phase = .ready
    }

    func loadLocalModel(url: URL, l: L) {
        phase = .loading
        activeModel = nil
        guard let bot = LLM(from: url, template: .chatML(Self.leesplankPrompt)) else {
            phase = .error(l.couldNotLoad(url.lastPathComponent))
            return
        }
        self.bot = bot
        phase = .ready
    }

    func send(_ text: String) async {
        guard let bot, !isGenerating else { return }
        messages.append(ChatMessage(role: .user, content: text))
        isGenerating = true

        let prompt = activeModel?.isSimplifier == true ? "Vereenvoudig: \(text)" : text
        await bot.respond(to: prompt)

        var result = bot.output
        if result.hasPrefix("assistant") {
            result = String(result.dropFirst("assistant".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        messages.append(ChatMessage(role: .assistant, content: result))
        isGenerating = false
    }

    func stopGenerating() { bot?.stop() }

    func clearHistory() {
        messages.removeAll()
        bot?.reset()
    }

    func backToSetup() {
        bot = nil
        phase = .idle
        messages.removeAll()
        activeModel = nil
    }
}

// MARK: - Content View

struct ContentView: View {
    @StateObject private var state = AppState()
    @AppStorage("appLanguage") private var language: AppLanguage = .en

    private var l: L { L(lang: language) }

    var body: some View {
        Group {
            switch state.phase {
            case .idle, .loading, .error:
                SetupView(state: state, language: $language, l: l)
            case .ready:
                ChatView(state: state, language: $language, l: l)
            }
        }
        .frame(minWidth: 500, minHeight: 400)
    }
}

// MARK: - Language Toggle

struct LanguageToggle: View {
    @Binding var language: AppLanguage

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                language = language.other
            }
        } label: {
            Text(language.flag)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .frame(width: 28, height: 20)
                .background(Color.secondary.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(language == .en ? "Switch to Dutch" : "Wissel naar Engels")
    }
}

// MARK: - Setup View

struct SetupView: View {
    @ObservedObject var state: AppState
    @Binding var language: AppLanguage
    let l: L
    @State private var showFilePicker = false

    var body: some View {
        VStack(spacing: 24) {
            // Language toggle top-right
            HStack {
                Spacer()
                LanguageToggle(language: $language)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            Spacer()

            // Header
            VStack(spacing: 8) {
                Image(systemName: "text.badge.checkmark")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.accentColor)
                Text("Leesplank")
                    .font(.largeTitle.bold())
                Text(l.subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            if state.phase == .loading {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.large)
                    Text(l.loadingModel(state.activeModel?.rawValue ?? "Model"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 12) {
                    if case .error(let msg) = state.phase {
                        Label(msg, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .font(.callout)
                            .padding(.bottom, 4)
                    }

                    ForEach(ModelChoice.allCases) { model in
                        Button {
                            state.loadModel(model, l: l)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: model.icon)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.rawValue)
                                        .fontWeight(.medium)
                                    Text(l.modelDescription(model))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .frame(maxWidth: 360)
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    Divider().frame(maxWidth: 360)

                    Button {
                        showFilePicker = true
                    } label: {
                        Label(l.openOtherFile, systemImage: "folder")
                            .frame(maxWidth: 360)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .controlSize(.regular)
                }
            }

            Text(l.tagline)
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 40)
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                state.loadLocalModel(url: url, l: l)
            }
        }
    }
}
