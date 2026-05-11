import SwiftUI

enum AppLanguage: String, CaseIterable {
    case en, nl

    var flag: String {
        switch self {
        case .en: "EN"
        case .nl: "NL"
        }
    }

    var other: AppLanguage {
        self == .en ? .nl : .en
    }
}

/// All user-facing strings, keyed by language.
struct L {
    let lang: AppLanguage

    // MARK: - Setup screen

    var subtitle: String {
        lang == .nl ? "Tekstvereenvoudiger" : "Text Simplifier"
    }
    var loading: String {
        lang == .nl ? "laden..." : "loading..."
    }
    func loadingModel(_ name: String) -> String {
        "\(name) \(loading)"
    }
    var openOtherFile: String {
        lang == .nl ? "Open ander .gguf bestand" : "Open other .gguf file"
    }
    var tagline: String {
        lang == .nl
            ? "Vereenvoudigt Nederlandse teksten naar B1-leesniveau"
            : "Simplifies Dutch texts to B1 reading level"
    }

    // MARK: - Model descriptions

    func modelDescription(_ model: ModelChoice) -> String {
        switch (model, lang) {
        case (.leesplank, .nl): "Tekstvereenvoudiging (Nederlands, B1-niveau)"
        case (.leesplank, .en): "Text simplification (Dutch, B1 level)"
        case (.smollm3, .nl):   "Algemeen taalmodel (meertalig, 3B parameters)"
        case (.smollm3, .en):   "General language model (multilingual, 3B params)"
        }
    }

    // MARK: - Chat toolbar

    var changeModel: String {
        lang == .nl ? "Model wijzigen" : "Change model"
    }
    var stop: String { "Stop" }
    var clearChat: String {
        lang == .nl ? "Wis gesprek" : "Clear chat"
    }

    // MARK: - Input

    var inputPlaceholder: String {
        lang == .nl
            ? "Plak hier een Nederlandse tekst om te vereenvoudigen..."
            : "Paste Dutch text here to simplify..."
    }

    // MARK: - Message labels

    func userLabel(isSimplifier: Bool) -> String {
        if isSimplifier {
            return lang == .nl ? "Origineel" : "Original"
        }
        return lang == .nl ? "Jij" : "You"
    }

    func assistantLabel(isSimplifier: Bool, modelName: String) -> String {
        if isSimplifier {
            return lang == .nl ? "Vereenvoudigd" : "Simplified"
        }
        return modelName
    }

    // MARK: - Welcome

    func welcomeText(_ model: ModelChoice?) -> String {
        switch (model, lang) {
        case (.leesplank, .nl):
            "Plak een Nederlandse tekst hieronder.\nHet Leesplank model vereenvoudigt deze naar B1-leesniveau."
        case (.leesplank, .en):
            "Paste a Dutch text below.\nThe Leesplank model will simplify it to B1 reading level."
        case (.smollm3, .nl):
            "Stel een vraag of geef een opdracht.\nSmolLM3 is een algemeen taalmodel."
        case (.smollm3, .en):
            "Ask a question or give an instruction.\nSmolLM3 is a general-purpose language model."
        case (nil, .nl):
            "Typ een bericht om te beginnen."
        case (nil, .en):
            "Type a message to get started."
        }
    }

    // MARK: - Errors

    var modelNotFound: String {
        lang == .nl ? "Model niet gevonden" : "Model not found"
    }
    func couldNotInit(_ name: String) -> String {
        lang == .nl
            ? "Kon \(name) niet initialiseren."
            : "Could not initialize \(name)."
    }
    func couldNotLoad(_ name: String) -> String {
        lang == .nl
            ? "Kon het model niet laden: \(name)"
            : "Could not load model: \(name)"
    }
}
