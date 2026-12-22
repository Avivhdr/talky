import Combine
import Foundation

/// Asks Anthropic whether it accepts a key. A models request is enough: it fails on a bad key and costs nothing.
public enum KeyCheck {
    public enum Verdict: Equatable {
        case works
        /// Anthropic answered and refused the key. The text says why.
        case rejected(String)
        /// Talky couldn't get an answer, so the key may still be good. The text says why.
        case unreachable(String)
    }

    /// Turns an HTTP status and body into a verdict with a sentence the user can read.
    /// `server` names who answered: Anthropic, or "The proxy" when a proxy address is set.
    public static func interpret(status: Int, body: Data, server: String = "Anthropic") -> Verdict {
        switch status {
        case 200:
            return .works
        case 401:
            return .rejected("\(server) didn't accept this key. Check that you copied all of it.")
        case 408, 429, 500...:
            return .unreachable("\(server) answered HTTP \(status)")
        default:
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            let message = ((json?["error"] as? [String: Any])?["message"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let message, !message.isEmpty { return .rejected("\(server) didn't accept this key: \(message)") }
            return .rejected("\(server) didn't accept this key (HTTP \(status)).")
        }
    }

    /// `proxyAddress` is the address from Settings. Empty means Anthropic.
    public static func verify(_ key: String, proxyAddress: String = "") async -> Verdict {
        guard let url = AnthropicClient.endpoint("/v1/models?limit=1", base: AnthropicClient.base(proxyAddress)) else {
            return .rejected("The proxy address isn't valid. Fix it in Settings.")
        }
        let server = proxyAddress.trimmingCharacters(in: .whitespaces).isEmpty ? "Anthropic" : "The proxy"
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return interpret(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data, server: server)
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }
}

/// The Anthropic key in the Settings and onboarding fields, and what Anthropic said about it.
/// Talky saves a key in the Keychain only after Anthropic accepts it, or when Talky can't reach Anthropic
/// to check it. An empty field removes the key. The proxy address is saved in config.json.
@MainActor
final class AnthropicKeyEntry: ObservableObject {
    static let shared = AnthropicKeyEntry()

    enum Status: Equatable {
        case empty, untested, testing, works
        case rejected(String)
        case unreachable(String)
        /// The key works, but the Keychain didn't take it. The text says why.
        case notSaved(String)
    }

    @Published var draft: String {
        didSet { if draft != oldValue { edited() } }
    }
    @Published private(set) var status: Status
    /// The proxy address field. Empty means Anthropic itself.
    @Published var addressDraft: String
    /// Why the typed address wasn't saved, or nil.
    @Published private(set) var addressProblem: String?
    /// Every model the server lists for the saved key and address. nil until Talky gets the list.
    @Published private(set) var models: [String]?
    private var modelsID = 0
    private var testID = 0
    private var onWorks: (() -> Void)?
    private weak var config: ConfigStore?
    private var configWatch: AnyCancellable?

    init() {
        let saved = AnthropicClient.apiKey ?? ""
        draft = saved
        status = saved.isEmpty ? .empty : .untested
        addressDraft = ""
    }

    /// Connects the proxy field to config.json. The app calls this once at launch, before any window opens.
    func attach(_ config: ConfigStore) {
        self.config = config
        addressDraft = config.config.llm.proxyAddress
        var last = config.config.llm.proxyAddress
        // A hand edit to config.json shows in the field, unless the user is typing another address.
        configWatch = config.$config.map(\.llm.proxyAddress).removeDuplicates().sink { [weak self] saved in
            guard let self else { return }
            if addressDraft.trimmingCharacters(in: .whitespacesAndNewlines) == last { addressDraft = saved }
            last = saved
        }
    }

    private var savedAddress: String { config?.config.llm.proxyAddress ?? "" }

    /// A proxy address is saved, so key tests and pipes go to it.
    var usesProxy: Bool { !savedAddress.isEmpty }

    /// The address field holds something other than the saved address.
    var addressEdited: Bool { addressDraft.trimmingCharacters(in: .whitespacesAndNewlines) != savedAddress }

    private enum AddressSave { case invalid, unchanged, saved }

    /// Writes the typed proxy address to config.json when it is valid and new.
    private func saveAddress() -> AddressSave {
        let address = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, AnthropicClient.endpoint("/v1/messages", base: address) == nil {
            addressProblem = "Use the full address, starting with https://"
            return .invalid
        }
        addressProblem = nil
        guard address != savedAddress, let config else { return .unchanged }
        config.config.llm.proxyAddress = address
        return .saved
    }

    /// Saves the typed proxy address and tests the key against it.
    /// Runs on the Save button, on Return and when the field loses focus.
    func commitAddress() {
        guard saveAddress() == .saved else { return }
        // A verdict and a model list from the old address no longer count.
        modelsID += 1
        models = nil
        guard !key.isEmpty else { return }
        testID += 1
        status = .untested
        test()
    }

    var key: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canTest: Bool { !key.isEmpty && status != .testing }

    private func edited() {
        testID += 1 // An answer about the old text no longer counts.
        onWorks = nil
        if key.isEmpty {
            status = .empty
            save("")
            modelsID += 1
            models = nil
        } else {
            status = .untested
        }
    }

    /// For a key nobody has tested yet: the saved key when a field appears, a typed key when the field loses focus.
    func testIfNeeded() {
        if status == .untested { test() }
    }

    /// Asks Anthropic about the key. `then` runs if Anthropic accepts it.
    /// During a test, a second call only adds its `then` to the test that runs.
    func test(then next: (() -> Void)? = nil) {
        guard !key.isEmpty else { return }
        // Clicking Test Key doesn't take focus from the address field, so save a typed address first.
        // Otherwise the test goes to the old address.
        switch saveAddress() {
        case .invalid: return
        case .saved:
            testID += 1 // A test of the old address no longer counts.
            status = .untested
            modelsID += 1 // Nor does the old server's model list.
            models = nil
        case .unchanged: break
        }
        if status == .testing {
            if let next { onWorks = next }
            return
        }
        let key = key
        let proxyAddress = savedAddress
        testID += 1
        let id = testID
        onWorks = next
        status = .testing
        Task {
            let verdict = await KeyCheck.verify(key, proxyAddress: proxyAddress)
            guard id == testID else { return }
            let next = onWorks
            onWorks = nil
            switch verdict {
            case .works:
                if let problem = save(key) { status = .notSaved(problem); return }
                status = .works
                loadModels()
                next?()
            case .rejected(let message):
                status = .rejected(message)
            case .unreachable(let reason):
                if let problem = save(key) { status = .notSaved(problem); return }
                status = .unreachable(reason)
            }
        }
    }

    /// Asks the server which models the saved key can use, for the Model menu.
    /// On a failure the list stays as it was, so a slow network doesn't empty the menu.
    func loadModels() {
        guard let key = AnthropicClient.apiKey, !key.isEmpty else { return }
        let address = savedAddress
        modelsID += 1
        let id = modelsID
        Task {
            let list = await ModelList.fetch(key: key, proxyAddress: address)
            guard id == modelsID, let list else { return }
            models = list
        }
    }

    /// Saves the key in the Keychain, or deletes it for an empty key. Returns why that failed, or nil.
    @discardableResult
    private func save(_ key: String) -> String? {
        guard key != (AnthropicClient.apiKey ?? "") else { return nil }
        let result = APIKey.set(key)
        guard result == errSecSuccess else { return APIKey.describe(result) }
        NotificationCenter.default.post(name: .talkyKeysChanged, object: nil)
        return nil
    }
}
