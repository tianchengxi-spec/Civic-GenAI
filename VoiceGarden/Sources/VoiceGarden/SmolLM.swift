import Foundation
import LlamaSwift

// MARK: - SmolLM
//
// A real on-device small language model running via llama.cpp (Metal-accelerated
// on Apple Silicon). Loads a GGUF model file from disk.
//
// Used for:
//   • Tag generation: extract concise keywords from a community voice
//   • Theme scoring: rate how well a voice fits each existing theme
//   • Reclustering: bulk reassign voices to themes when threshold/temp changes
//
// The model is loaded lazily on first request and stays resident until the
// app terminates. Inference runs on a serial dispatch queue to avoid races
// against the single context.

actor SmolLM {

    enum LoadState: Equatable {
        case unloaded
        case loading(Double)   // 0–1 progress (we just emit indeterminate via 0)
        case ready
        case failed(String)
    }

    static let shared = SmolLM()

    // MARK: Available models

    struct ModelInfo: Identifiable, Hashable {
        let id: String
        let label: String
        let path: String
        let chatTemplate: ChatTemplate
    }

    enum ChatTemplate: Hashable {
        case chatML        // <|im_start|>role\n...\n<|im_end|>
        case llamaInstruct // [INST] ... [/INST]
    }

    /// Resolve the project-local models folder.
    /// Looks for ../models relative to the working directory or near the executable.
    static func defaultModels() -> [ModelInfo] {
        let candidates = [
            // SwiftPM working directory (when run via `swift run`)
            FileManager.default.currentDirectoryPath + "/../models",
            // Adjacent to the project folder
            "/Users/tianchengxi/Documents/Project ExP/Civic GenAI Prototype/models"
        ]
        var folder: String?
        for c in candidates where FileManager.default.fileExists(atPath: c) {
            folder = c; break
        }
        guard let folder else { return [] }

        var infos: [ModelInfo] = []
        let smol = "\(folder)/smollm3-3b-q8_0.gguf"
        if FileManager.default.fileExists(atPath: smol) {
            infos.append(.init(id: "smollm3", label: "SmolLM3 3B (Q8)",
                               path: smol, chatTemplate: .chatML))
        }
        let euro = "\(folder)/leesplank-eurollm-1.7b.gguf"
        if FileManager.default.fileExists(atPath: euro) {
            infos.append(.init(id: "eurollm", label: "EuroLLM 1.7B (Dutch)",
                               path: euro, chatTemplate: .chatML))
        }
        return infos
    }

    // MARK: State

    private(set) var state: LoadState = .unloaded
    private(set) var currentModel: ModelInfo?

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var template: ChatTemplate = .chatML

    // Continuation queue for state listeners
    private var stateContinuations: [UUID: AsyncStream<LoadState>.Continuation] = [:]

    init() {
        llama_backend_init()
    }

    deinit {
        if let ctx { llama_free(ctx) }
        if let model { llama_model_free(model) }
        llama_backend_free()
    }

    // MARK: State streaming

    nonisolated func stateStream() -> AsyncStream<LoadState> {
        AsyncStream { continuation in
            let id = UUID()
            Task { await self.registerContinuation(id, continuation: continuation) }
            continuation.onTermination = { _ in
                Task { await self.removeContinuation(id) }
            }
        }
    }

    private func registerContinuation(_ id: UUID, continuation: AsyncStream<LoadState>.Continuation) {
        stateContinuations[id] = continuation
        continuation.yield(state)
    }

    private func removeContinuation(_ id: UUID) {
        stateContinuations.removeValue(forKey: id)
    }

    private func setState(_ newState: LoadState) {
        state = newState
        for c in stateContinuations.values { c.yield(newState) }
    }

    // MARK: Loading

    /// Load (or reload) a GGUF model. Safe to call repeatedly.
    func load(_ info: ModelInfo, contextSize: UInt32 = 4096) async {
        // If already loaded with same model, no-op.
        if state == .ready, currentModel?.id == info.id { return }

        // Tear down existing
        if let ctx { llama_free(ctx); self.ctx = nil }
        if let model { llama_model_free(model); self.model = nil }

        setState(.loading(0))
        currentModel = info
        template = info.chatTemplate

        var modelParams = llama_model_default_params()
        // Use Metal — set GPU layers to a high number (model decides max).
        modelParams.n_gpu_layers = 999

        let path = info.path
        let loadedModel: OpaquePointer? = path.withCString { cstr in
            return llama_model_load_from_file(cstr, modelParams)
        }
        guard let loadedModel else {
            setState(.failed("Failed to load model from \(path)"))
            return
        }
        self.model = loadedModel

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = contextSize
        ctxParams.n_batch = 512

        guard let newCtx = llama_init_from_model(loadedModel, ctxParams) else {
            llama_model_free(loadedModel)
            self.model = nil
            setState(.failed("Failed to create context"))
            return
        }
        self.ctx = newCtx
        setState(.ready)
    }

    func unload() {
        if let ctx { llama_free(ctx); self.ctx = nil }
        if let model { llama_model_free(model); self.model = nil }
        currentModel = nil
        setState(.unloaded)
    }

    // MARK: Chat formatting

    private func formatChat(system: String, user: String) -> String {
        switch template {
        case .chatML:
            return """
                <|im_start|>system
                \(system)<|im_end|>
                <|im_start|>user
                \(user)<|im_end|>
                <|im_start|>assistant

                """
        case .llamaInstruct:
            return "<s>[INST] \(system)\n\n\(user) [/INST]"
        }
    }

    private func stopTokens() -> [String] {
        switch template {
        case .chatML:        return ["<|im_end|>", "<|endoftext|>"]
        case .llamaInstruct: return ["</s>", "[INST]"]
        }
    }

    // MARK: Inference

    /// Generate a completion. Runs synchronously inside the actor.
    /// `temperature` 0 = greedy. Otherwise top-p sampling with the given temp.
    func generate(
        system: String,
        user: String,
        temperature: Float = 0.2,
        maxTokens: Int = 256,
        seed: UInt32 = 0xDEFAEC75
    ) -> String? {
        guard state == .ready,
              let model, let ctx,
              let vocabPtr = llama_model_get_vocab(model) else { return nil }

        let prompt = formatChat(system: system, user: user)

        // Tokenize
        let utf8Count = prompt.utf8.count
        let maxTokens0 = max(utf8Count + 8, 64)
        var tokenBuffer = [llama_token](repeating: 0, count: maxTokens0)
        let nTokens = prompt.withCString { cstr -> Int32 in
            llama_tokenize(vocabPtr, cstr, Int32(utf8Count),
                           &tokenBuffer, Int32(maxTokens0),
                           true, true)  // add_special, parse_special
        }
        guard nTokens > 0 else { return nil }
        let promptTokens = Array(tokenBuffer.prefix(Int(nTokens)))

        // Reset KV cache for fresh inference
        llama_memory_clear(llama_get_memory(ctx), true)

        // Prepare batch with prompt
        var batch = llama_batch_init(Int32(promptTokens.count), 0, 1)
        defer { llama_batch_free(batch) }

        batch.n_tokens = Int32(promptTokens.count)
        for i in 0..<promptTokens.count {
            batch.token[i] = promptTokens[i]
            batch.pos[i] = Int32(i)
            batch.n_seq_id[i] = 1
            if let seqIDs = batch.seq_id, let seqID = seqIDs[i] { seqID[0] = 0 }
            batch.logits[i] = 0
        }
        // Compute logits only for the last prompt token
        if batch.n_tokens > 0 {
            batch.logits[Int(batch.n_tokens) - 1] = 1
        }

        if llama_decode(ctx, batch) != 0 { return nil }

        // Build sampler
        var samplerParams = llama_sampler_chain_default_params()
        samplerParams.no_perf = true
        guard let sampler = llama_sampler_chain_init(samplerParams) else { return nil }
        defer { llama_sampler_free(sampler) }

        if temperature <= 0.001 {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.95, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(seed))
        }

        let eos = llama_vocab_eos(vocabPtr)
        let eot = llama_vocab_eot(vocabPtr)
        var output = ""
        var generated = 0
        var pos: Int32 = Int32(promptTokens.count)
        let stops = stopTokens()

        // Sample-and-decode loop
        while generated < maxTokens {
            let nextToken = llama_sampler_sample(sampler, ctx, -1)
            llama_sampler_accept(sampler, nextToken)
            if nextToken == eos || nextToken == eot { break }

            // Decode token to UTF-8 piece
            var piece = [CChar](repeating: 0, count: 256)
            let written = llama_token_to_piece(vocabPtr, nextToken, &piece, 256, 0, true)
            if written > 0 {
                let str = String(bytes: piece.prefix(Int(written)).map { UInt8(bitPattern: $0) }, encoding: .utf8) ?? ""
                output += str
                if stops.contains(where: { output.contains($0) }) {
                    if let stop = stops.first(where: { output.contains($0) }),
                       let r = output.range(of: stop) {
                        output = String(output[..<r.lowerBound])
                    }
                    break
                }
            }

            // Feed back the sampled token for next position
            var nextBatch = llama_batch_init(1, 0, 1)
            nextBatch.n_tokens = 1
            nextBatch.token[0] = nextToken
            nextBatch.pos[0] = pos
            nextBatch.n_seq_id[0] = 1
            if let seqIDs = nextBatch.seq_id, let seqID = seqIDs[0] { seqID[0] = 0 }
            nextBatch.logits[0] = 1
            let dec = llama_decode(ctx, nextBatch)
            llama_batch_free(nextBatch)
            if dec != 0 { break }

            pos += 1
            generated += 1
        }

        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: High-level operations

    /// Generate 3-4 keyword tags for a community voice.
    /// Returns lowercase, deduplicated keywords.
    func generateTags(for text: String, temperature: Float = 0.2) -> [String]? {
        let system = """
            You extract 3-4 concise keyword tags (1-2 words each) describing a community voice.
            Output ONLY a JSON array of lowercase strings, nothing else. No explanation.
            Example: ["community kitchen", "loneliness", "neighbours"]
            """
        let user = "Voice: \"\(text)\"\nTags:"
        guard let raw = generate(system: system, user: user,
                                 temperature: temperature, maxTokens: 80) else { return nil }
        return parseStringArray(raw)
    }

    /// Score a voice against a list of theme labels. Returns scores in [0,1].
    func scoreThemes(voice: String,
                     themes: [(label: String, examples: [String])],
                     temperature: Float = 0.2) -> [String: Double]? {
        let themeBlock = themes.map { theme -> String in
            let exs = theme.examples.prefix(3).map { "    • \($0)" }.joined(separator: "\n")
            return "- \(theme.label):\n\(exs)"
        }.joined(separator: "\n")

        let system = """
            You score how well a community voice fits each of the given themes.
            Output ONLY a JSON object mapping theme labels to scores in [0,1].
            No explanation. No surrounding text.
            Example: {"Loneliness & Connection": 0.82, "Sustainability & Climate": 0.05}
            """
        let user = """
            Themes (with example voices):
            \(themeBlock)

            Voice: "\(voice)"

            JSON scores:
            """
        guard let raw = generate(system: system, user: user,
                                 temperature: temperature, maxTokens: 200) else { return nil }
        return parseStringDoubleMap(raw)
    }

    // MARK: JSON parsing helpers (loose — model output may be noisy)

    private func parseStringArray(_ raw: String) -> [String] {
        // Find first [...] block
        guard let start = raw.firstIndex(of: "["),
              let end = raw[start...].firstIndex(of: "]") else { return [] }
        let json = String(raw[start...end])
        guard let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String]
        else { return [] }
        var seen = Set<String>()
        return arr.compactMap { tag -> String? in
            let t = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !t.isEmpty, !seen.contains(t) else { return nil }
            seen.insert(t)
            return t
        }
    }

    private func parseStringDoubleMap(_ raw: String) -> [String: Double] {
        // Find first {...} block (greedy to last })
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}") else { return [:] }
        let json = String(raw[start...end])
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        var result: [String: Double] = [:]
        for (k, v) in dict {
            if let d = v as? Double { result[k] = d }
            else if let i = v as? Int { result[k] = Double(i) }
            else if let s = v as? String, let d = Double(s) { result[k] = d }
        }
        return result
    }
}
