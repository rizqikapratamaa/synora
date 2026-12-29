import SwiftUI

/// Names a model and where it runs, and opens the model selector. Chat, Voice and Compare share it.
struct ModelPickerButton: View {
    let container: AppContainer
    let model: ModelDescriptor?
    var label = "Model"
    var arrowEdge: Edge = .top
    let onChoose: (ModelDescriptor) -> Void

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            if let model {
                SynoraChoiceLabel(model.displayName, isLocal: model.executionLocation == .local)
            } else {
                SynoraChoiceLabel("Choose model")
            }
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .help("Choose a model")
        .accessibilityLabel("\(label): \(model.map { "\($0.displayName), \($0.executionLocation.displayName)" } ?? "none")")
        .popover(isPresented: $isPresented, arrowEdge: arrowEdge) {
            ModelSelectorPopover(
                viewModel: container.chatViewModel,
                selectedID: model?.id,
                localOnlyMode: container.localOnlyMode,
                isPresented: $isPresented,
                onChoose: onChoose
            ) {
                container.selectedDestination = .models
            }
        }
    }
}
