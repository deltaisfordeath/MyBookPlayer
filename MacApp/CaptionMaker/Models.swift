import Combine
import Foundation
import Security

/// A language model that can make indexes. API keys are kept in the Keychain, not here.
struct ModelChoice: Identifiable, Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case claudePlan = "claude-cli"
        case command = "cli"
        case claudeAPI = "anthropic"
        case openAI = "openai"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .claudePlan: return "Claude plan (Claude Code)"
            case .command: return "Other command"
            case .claudeAPI: return "Claude API"
            case .openAI: return "OpenAI-style API or local server"
            }
        }

        var usesKey: Bool { self == .claudeAPI || self == .openAI }
    }

    var id = UUID().uuidString
    var name: String
    var kind: Kind
    var model = ""
    var command = ""
    var url = ""
    var partSize = 60_000       // letters of text sent at a time

    static let builtIn = [
        ModelChoice(id: "plan-haiku", name: "Claude Haiku 5.5 (plan)", kind: .claudePlan, model: "claude-haiku-5-5"),
        ModelChoice(id: "plan-sonnet", name: "Claude Sonnet 5.6 (plan)", kind: .claudePlan, model: "claude-sonnet-5-6"),
        ModelChoice(id: "plan-opus", name: "Claude Opus 5.6 (plan)", kind: .claudePlan, model: "claude-opus-5-6"),
        ModelChoice(id: "api-haiku", name: "Claude Haiku 5.5 (API)", kind: .claudeAPI, model: "claude-haiku-5-5"),
        ModelChoice(id: "api-sonnet", name: "Claude Sonnet 5.6 (API)", kind: .claudeAPI, model: "claude-sonnet-5-6"),
        ModelChoice(id: "lm-studio", name: "LM Studio (this Mac)", kind: .openAI,
                    url: "http://localhost:1234/v1", partSize: 12_000),
    ]
}

/// The list of models, saved between launches.
final class ModelStore: ObservableObject {
    @Published var models: [ModelChoice] { didSet { save() } }

    private let defaults: UserDefaults
    private static let key = "models"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: ModelStore.key),
           let saved = try? JSONDecoder().decode([ModelChoice].self, from: data) {
            models = saved
        } else {
            models = ModelChoice.builtIn
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(models) { defaults.set(data, forKey: ModelStore.key) }
    }

    /// Puts back any built-in models that were deleted, without touching the others.
    func restoreBuiltIn() {
        models += ModelChoice.builtIn.filter { builtIn in !models.contains { $0.id == builtIn.id } }
    }
}

extension ModelChoice {
    /// What the script reads on standard input.
    func scriptInput(key: String?) -> Data {
        var fields: [String: Any] = ["id": id, "name": name, "kind": kind.rawValue, "model": model,
                                     "part_chars": partSize]
        if !command.isEmpty { fields["command"] = command }
        if !url.isEmpty { fields["url"] = url }
        if kind.usesKey, let key, !key.isEmpty { fields["key"] = key }
        return (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
    }
}

/// API keys, one per model, in the login Keychain.
enum KeyStore {
    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "MyBookPlayer Captions",
         kSecAttrAccount as String: id]
    }

    static func key(for id: String) -> String? {
        var query = self.query(id)
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key, or removes it if it's empty. Returns false if the Keychain refused.
    @discardableResult
    static func set(_ key: String, for id: String) -> Bool {
        SecItemDelete(query(id) as CFDictionary)
        if key.isEmpty { return true }
        var item = query(id)
        item[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
