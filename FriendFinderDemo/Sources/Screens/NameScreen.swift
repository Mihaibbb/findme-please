import SwiftUI

struct NameScreen: View {
    let model: AppModel
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Strings.nameTitle).font(.largeTitle.bold())
            Text(Strings.nameExplanation).foregroundStyle(.secondary)
            TextField(Strings.namePlaceholder, text: $name)
                .textFieldStyle(.roundedBorder)
                .textContentType(.givenName)
                .submitLabel(.continue)
                .onSubmit(submit)
            Button(Strings.nameContinue, action: submit)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(trimmed.isEmpty)
            Spacer()
        }
        .padding()
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        model.setName(trimmed)
    }
}

#Preview {
    NameScreen(model: AppModel(finder: DemoFriendFinder()))
}
