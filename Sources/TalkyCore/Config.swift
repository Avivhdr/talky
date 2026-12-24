import Foundation

public enum Paths {
    public static var configDir: URL {
        if let custom = ProcessInfo.processInfo.environment["TALKY_CONFIG_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/talky")
    }

    public static var configFile: URL { configDir.appendingPathComponent("config.json") }
    public static var pipesFile: URL { configDir.appendingPathComponent("pipes.json") }
    public static var snippetsFile: URL { configDir.appendingPathComponent("snippets.json") }
    public static var snippetsDirectory: URL { configDir.appendingPathComponent("snippets") }
    public static var envFile: URL { configDir.appendingPathComponent(".env") }
    public static var modelsDir: URL { configDir.appendingPathComponent("models") }
    public static var logsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Talky")
    }

    public static func ensure() {
        let fm = FileManager.default
        for dir in [configDir, modelsDir, logsDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}

/// Reads KEY=VALUE pairs from ~/.config/talky/.env. Talky 0.8 and earlier kept the Anthropic key
/// and the proxy address there; LegacyEnvFile moves them out on the first launch after that.
public enum Env {
    public static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)) }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, let last = value.last,
               (first == "\"" && last == "\"") || (first == "'" && last == "'") {
                value = String(value.dropFirst().dropLast())
            } else if let hash = value.range(of: " #") {
                value = value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            if !key.isEmpty { out[key] = value }
        }
        return out
    }

    public static func value(_ key: String) -> String? {
        let v = fileValues()[key] ?? ProcessInfo.processInfo.environment[key]
        guard let v, !v.isEmpty else { return nil }
        return v
    }

    /// Only what the .env file says, for settings the app writes, so clearing one in Settings
    /// isn't undone by a variable in the shell that launched Talky.
    public static func fileValue(_ key: String) -> String? {
        guard let v = fileValues()[key], !v.isEmpty else { return nil }
        return v
    }

    private static func fileValues() -> [String: String] {
        (try? String(contentsOf: Paths.envFile, encoding: .utf8)).map(parse) ?? [:]
    }

    /// Writes or removes one key in the .env file and keeps every other line as it was.
    /// Writes through a symlink. A nil value removes the key's line.
    public static func set(_ key: String, _ value: String?) {
        Paths.ensure()
        let url = Paths.envFile.resolvingSymlinksInPath()
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let entry = "\(key)=\(trimmed)"
        let matches: (String) -> Bool = { line in
            var l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("export ") { l = String(l.dropFirst(7)) }
            return l.hasPrefix(key + "=") || l.hasPrefix(key + " =")
        }
        if value == nil {
            lines.removeAll(where: matches)
        } else if let i = lines.firstIndex(where: matches) {
            lines[i] = entry
        } else if !trimmed.isEmpty {
            lines.append(entry)
        }
        let out = lines.joined(separator: "\n") + "\n"
        FileManager.default.createFile(atPath: url.path, contents: Data(out.utf8),
                                       attributes: [.posixPermissions: 0o600])
    }
}

public struct Config: Codable, Equatable {
    public var enabled = true
    /// Hold to talk, double-tap for hands-free. "" turns it off. See HotkeySpec for the accepted names.
    public var hotkey = "fn"
    /// Tap with text selected to open the transform picker. "" turns it off.
    public var transformHotkey = "right_option"
    /// Tap to start a hands-free recording, tap again to stop. "" turns it off.
    public var handsFreeHotkey = "right_command"
    /// Tap to open Saved dictations in Settings. "" turns it off. It does not record.
    public var savedDictationsHotkey = "right_control"
    /// Tap while recording to select the next chip on the pill, in the order set on the Pipes page, then the first again.
    /// It does nothing at other times. "" turns it off.
    public var nextPipeHotkey = "left_control"
    /// Tap to paste the newest dictation as Whisper heard it, with no pipe. "" turns it off.
    public var pasteLastHotkey = "left_option"
    public var showPipesInPill = true
    public var transcription = Transcription()
    public var llm = LLM()
    public var clipboard = Clipboard()
    public var handsFree = HandsFree()

    public struct Transcription: Codable, Equatable, Sendable {
        /// A whisper.cpp model name (large-v3-turbo-q5_0, small, medium, ...), downloaded into
        /// ~/.config/talky/models, or an absolute path to a ggml model file.
        public var model = "large-v3-turbo-q5_0"
        /// Whisper language code ("en", "he", ...) or "auto".
        public var language = "auto"
        /// Names and jargon passed to Whisper as a prompt to bias spelling.
        public var vocabulary = ""
    }

    public struct LLM: Codable, Equatable {
        public var enabled = true
        /// Haiku is the default because cleanup runs on every dictation: about 0.7s against 3s for Opus.
        public var model = "claude-haiku-4-5-20251001"
        /// low | medium | high. Ignored for models that don't take an effort setting.
        public var effort = "low"
        public var timeoutSeconds = 30.0
        /// A company proxy that speaks the Claude API. Empty means Anthropic itself.
        public var proxyAddress = ""
    }

    public struct Clipboard: Codable, Equatable {
        /// When the result stays on the clipboard after Talky pastes it.
        public var copyResult = CopyResult.always
        /// How long to wait after Cmd-V before putting back what was on the clipboard.
        public var restoreDelayMs = 500.0

        public enum CopyResult: String, Codable, Sendable {
            /// The result stays on the clipboard after every paste.
            case always
            /// Talky puts back what was on the clipboard when an app read the pasted text.
            /// When nothing read it, the result stays, so it can be pasted by hand.
            case whenNotPasted
        }
    }

    public struct HandsFree: Codable, Equatable {
        public var maxSeconds = 300.0
        public var doubleTapWindowMs = 400.0
    }

    public init() {}

    /// Decodes a config file, filling every missing key with its default.
    public static func decode(merging data: Data) throws -> Config {
        let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Config())) as? [String: Any] ?? [:]
        guard let user = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Talky", code: 1, userInfo: [NSLocalizedDescriptionKey: "config.json must be a JSON object"])
        }
        var config = try JSONDecoder().decode(Config.self, from: JSONSerialization.data(withJSONObject: deepMerge(defaults, user)))
        // Files from before copyResult had restorePrevious. true never kept the result; the closest choice keeps it only when not pasted.
        if let clipboard = user["clipboard"] as? [String: Any], clipboard["copyResult"] == nil,
           clipboard["restorePrevious"] as? Bool == true {
            config.clipboard.copyResult = .whenNotPasted
        }
        // A file from before a tap hotkey may already use that hotkey's default. Leave the new key off then.
        for (name, key) in Self.tapHotkeys where user[name] == nil {
            let others = Self.allHotkeys.filter { $0 != key }.map { config[keyPath: $0] }
            if Self.clashes(config[keyPath: key], with: others) { config[keyPath: key] = "" }
        }
        return config
    }

    /// The tap hotkeys that came after the first version, in the order they came, by their name in config.json.
    private static let tapHotkeys: [(String, WritableKeyPath<Config, String>)] = [
        ("handsFreeHotkey", \.handsFreeHotkey), ("savedDictationsHotkey", \.savedDictationsHotkey),
        ("nextPipeHotkey", \.nextPipeHotkey), ("pasteLastHotkey", \.pasteLastHotkey),
    ]
    private static let allHotkeys: [WritableKeyPath<Config, String>] =
        [\.hotkey, \.transformHotkey] + tapHotkeys.map(\.1)

    /// True when `key` is a real hotkey and one of `others` is the same key.
    private static func clashes(_ key: String, with others: [String]) -> Bool {
        guard let spec = HotkeySpec.parse(key) else { return false }
        return others.contains { HotkeySpec.parse($0) == spec }
    }

    static func deepMerge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var out = base
        for (k, v) in over {
            if let b = out[k] as? [String: Any], let o = v as? [String: Any] {
                out[k] = deepMerge(b, o)
            } else {
                out[k] = v
            }
        }
        return out
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self)
    }
}

@MainActor
public final class ConfigStore: ObservableObject {
    @Published public var config: Config {
        didSet { if config != oldValue && !loading { save() } }
    }
    @Published public private(set) var loadError: String?
    private var loading = false

    public init() {
        config = Config()
        load()
    }

    public func load() {
        loading = true
        defer { loading = false }
        guard let data = try? Data(contentsOf: Paths.configFile) else {
            loadError = nil
            save()
            return
        }
        do {
            let c = try Config.decode(merging: data)
            if c != config { config = c }
            loadError = nil
            // Rewrite the file when it differs from what Talky would write: this drops settings that
            // older versions wrote and adds new settings with their defaults.
            if let canonical = try? c.encoded(), canonical != data { save() }
        } catch {
            // Keep the last good config so a typo in the file doesn't kill the hotkey.
            loadError = "config.json: \(error.localizedDescription)"
        }
    }

    public func save() {
        Paths.ensure()
        do {
            try config.encoded().write(to: Paths.configFile, options: .atomic)
        } catch {
            loadError = "Could not write config.json: \(error.localizedDescription)"
        }
    }
}

/// Watches the config directory so hand edits to config.json, pipes.json and snippets.json apply live.
/// Editors save by renaming, so watching the directory is more reliable than the file.
public final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    public init(url: URL, onChange: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            self?.pending?.cancel()
            let item = DispatchWorkItem(block: onChange)
            self?.pending = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    deinit { source?.cancel() }
}
