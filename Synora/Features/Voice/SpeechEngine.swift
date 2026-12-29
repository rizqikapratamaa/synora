import SwiftUI

/// The three ways Synora can turn speech into text. Voice and Transcribe share the choice.
enum SpeechEngine: CaseIterable, Identifiable {
    case apple, whisper, openAI

    var id: ProviderID { providerID }

    var providerID: ProviderID {
        switch self {
        case .apple: .appleSpeech
        case .whisper: .whisperCpp
        case .openAI: .openAI
        }
    }

    var title: String {
        switch self {
        case .apple: "Apple Speech"
        case .whisper: "Whisper"
        case .openAI: "OpenAI Audio"
        }
    }

    var isLocal: Bool { self != .openAI }

    init(providerID: ProviderID) {
        self = Self.allCases.first { $0.providerID == providerID } ?? .apple
    }

    /// The model to use after switching to this engine. Each engine only understands its own model names.
    func modelID(current: String, installedWhisperModels: [String]) -> String {
        switch self {
        case .apple: "apple-on-device"
        case .openAI: "whisper-1"
        case .whisper: installedWhisperModels.contains(current) ? current : installedWhisperModels.first ?? current
        }
    }
}

extension AppContainer {
    var speechEngine: SpeechEngine {
        get { SpeechEngine(providerID: selectedSpeechProviderID) }
        set {
            selectedSpeechProviderID = newValue.providerID
            selectedSpeechModelID = newValue.modelID(current: selectedSpeechModelID, installedWhisperModels: installedSpeechArtifacts.map(\.id))
        }
    }

    var speechIsBlocked: Bool { localOnlyMode && !speechEngine.isLocal }
}

struct SpeechEnginePicker: View {
    @Bindable var container: AppContainer

    var body: some View {
        Picker("Speech recognition", selection: $container.speechEngine) {
            ForEach(SpeechEngine.allCases) { engine in
                // A blocked choice stays listed, so the picker never looks empty.
                if engine.isLocal || !container.localOnlyMode || container.speechEngine == engine {
                    Text(engine.isLocal ? "\(engine.title), on this Mac" : container.localOnlyMode ? "\(engine.title), blocked" : "\(engine.title), cloud").tag(engine)
                }
            }
        }
    }
}

struct SpeechLanguagePicker: View {
    @Bindable var container: AppContainer

    var body: some View {
        Picker("Language", selection: $container.selectedSpeechLanguage) {
            ForEach(SpeechLanguageOption.common) { Text($0.displayName).tag($0.code) }
        }
    }
}

/// Says what is missing before the chosen engine can work. Shows nothing while all is well.
struct SpeechEngineNotice: View {
    let container: AppContainer
    @State private var isAvailable = true

    var body: some View {
        Group {
            if container.speechIsBlocked {
                SynoraNotice("Local-Only Mode blocks OpenAI Audio. Choose an engine that runs on this Mac.", symbol: "lock.shield.fill", tone: .critical)
            } else if !isAvailable, container.speechEngine == .whisper {
                SynoraNotice("Whisper needs whisper-cpp and a downloaded model.", symbol: "exclamationmark.triangle", tone: .warning) {
                    Button("Open Models") { container.selectedDestination = .models }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                }
            } else if !isAvailable, container.speechEngine == .openAI {
                SynoraNotice("OpenAI Audio needs an API key.", symbol: "key", tone: .warning) {
                    Button("Open Providers") { container.selectedDestination = .providers }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                }
            }
        }
        .task(id: container.speechEngine) {
            // Apple Speech asks for permission when it is first used, so there is nothing to check here.
            isAvailable = container.speechEngine == .apple ? true : await container.activeSpeechRecognitionProvider().isAvailable()
        }
    }
}
