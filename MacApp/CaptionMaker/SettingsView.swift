import SwiftUI

/// Add, change and remove the models used for indexes.
struct SettingsView: View {
    @EnvironmentObject private var store: ModelStore
    @State private var selected: String?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.models) { model in
                        Text(model.name).tag(model.id)
                    }
                }
                Divider()
                HStack {
                    Button { add() } label: { Image(systemName: "plus") }
                        .help("Add a model")
                    Button { remove() } label: { Image(systemName: "minus") }
                        .help("Remove this model")
                        .disabled(selected == nil)
                    Spacer()
                    Button("Restore Built-in") { store.restoreBuiltIn() }
                }
                .padding(8)
            }
            .frame(width: 250)
            Divider()
            if let i = store.models.firstIndex(where: { $0.id == selected }) {
                ModelEditor(model: $store.models[i])
                    .id(store.models[i].id)
            } else {
                Text("Choose a model to change it, or add your own.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 720, height: 440)
    }

    private func add() {
        let new = ModelChoice(name: "New model", kind: .openAI, url: "http://localhost:11434/v1", partSize: 12_000)
        store.models.append(new)
        selected = new.id
    }

    private func remove() {
        guard let id = selected else { return }
        selected = nil
        KeyStore.set("", for: id)
        store.models.removeAll { $0.id == id }
    }
}

private struct ModelEditor: View {
    @Binding var model: ModelChoice
    @State private var key = ""
    @State private var keyMessage = ""

    var body: some View {
        Form {
            TextField("Name", text: $model.name)
            Picker("Runs with", selection: $model.kind) {
                ForEach(ModelChoice.Kind.allCases) { kind in Text(kind.label).tag(kind) }
            }
            if model.kind != .command {
                TextField("Model", text: $model.model)
            }
            switch model.kind {
            case .claudePlan:
                TextField("Command", text: $model.command, prompt: Text("Find it for me"))
                note("Uses the Claude plan you're signed in to in Claude Code, and counts toward that plan's limits. "
                     + "It won't start if Claude Code is set to bill an API key.")
            case .command:
                TextField("Model", text: $model.model)
                TextField("Command", text: $model.command, prompt: Text("ollama run {model}"))
                note("The command gets the instructions and text on standard input, and should print the answer. "
                     + "{model} and {system} are filled in. Any costs or permissions are up to that tool.")
            case .claudeAPI, .openAI:
                TextField("Address", text: $model.url,
                          prompt: Text(model.kind == .claudeAPI ? "https://api.anthropic.com/v1" : "http://localhost:1234/v1"))
                SecureField("API key", text: $key, prompt: Text("None"))
                    .onSubmit(saveKey)
                HStack {
                    Button("Save Key", action: saveKey)
                    Text(keyMessage).foregroundStyle(.secondary)
                }
                note(model.kind == .claudeAPI
                     ? "Billed to your Claude Console account, separately from your Claude plan."
                     : "Works with LM Studio, Ollama and most hosted services. Local servers usually need no key. "
                       + "Leave Model empty to use whichever one the server lists first.")
            }
            Picker("Text sent at a time", selection: $model.partSize) {
                Text("Small, for local models").tag(12_000)
                Text("Medium").tag(30_000)
                Text("Large").tag(60_000)
                Text("Very large").tag(150_000)
            }
        }
        .formStyle(.grouped)
        .onAppear { key = KeyStore.key(for: model.id) ?? "" }
    }

    private func saveKey() {
        key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        keyMessage = KeyStore.set(key, for: model.id)
            ? (key.isEmpty ? "Key removed" : "Saved in your Keychain")
            : "The Keychain refused to save it"
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
