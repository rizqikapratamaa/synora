import SwiftUI

extension View {
    /// Asks before a local chat goes to a cloud model. Every screen that can change the chat's
    /// model needs this, or the request waits for an answer nobody can give.
    func cloudTransferConsent(_ viewModel: ChatViewModel) -> some View {
        alert(
            "Authorize Local-to-Cloud Transfer",
            isPresented: Binding(
                get: { viewModel.pendingCloudTransfer != nil },
                set: { if !$0 { viewModel.cancelPendingCloudTransfer() } }
            ),
            presenting: viewModel.pendingCloudTransfer
        ) { _ in
            Button("Cancel", role: .cancel) {
                viewModel.cancelPendingCloudTransfer()
            }
            Button("Authorize & Send to Cloud") {
                viewModel.confirmPendingCloudTransfer()
            }
        } message: { pending in
            Text("\(pending.explanation)\n\nTarget model: \(pending.targetModel.displayName) (\(pending.targetModel.providerName)).")
        }
    }

    /// Asks before dictation is uploaded, once per chat.
    func cloudDictationConsent(_ viewModel: ChatViewModel) -> some View {
        alert(
            "Authorize Cloud Audio Upload?",
            isPresented: Binding(
                get: { viewModel.pendingCloudDictation != nil },
                set: { if !$0 { viewModel.pendingCloudDictation = nil } }
            ),
            presenting: viewModel.pendingCloudDictation
        ) { providerID in
            Button("Cancel", role: .cancel) {}
            Button("Authorize & Dictate") {
                Task { await viewModel.confirmCloudDictation(providerID) }
            }
        } message: { _ in
            Text("Your dictation will be uploaded to OpenAI to turn it into text, which may incur API charges. This applies to this chat until you quit Synora.")
        }
    }
}
