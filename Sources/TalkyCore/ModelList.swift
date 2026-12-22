import Foundation

/// The Claude models a key can use, and the choices the Model menu shows.
/// Talky asks the server with GET /v1/models. A proxy can serve fewer models than Anthropic, so the menu
/// shows only what the server lists. When Talky can't get a list, the menu shows `fallback`.
public enum ModelList {
    /// A model family and version, read from a model ID. Dated and undated IDs of one model are equal.
    public struct Version: Hashable, Comparable {
        public let tier: Int // 0 haiku, 1 sonnet, 2 opus: fastest to slowest.
        public let major: Int
        public let minor: Int

        public static func < (a: Version, b: Version) -> Bool {
            (a.tier, a.major, a.minor) < (b.tier, b.major, b.minor)
        }
    }

    static let tiers = ["haiku", "sonnet", "opus"]

    /// The menu when Talky can't get a list from the server.
    public static let fallback = ["claude-haiku-5-5", "claude-haiku-4-5-20251001", "claude-sonnet-5-5",
                                  "claude-opus-5-5"]

    /// The menu shows at most this many versions of each family, newest first.
    static let perTier = 2

    private static let pattern = try! NSRegularExpression(
        pattern: "^claude-(haiku|sonnet|opus)-(\\d+)(?:-(\\d{1,2}))?(?:-\\d{8})?$")

    /// nil for an ID that isn't a Haiku, Sonnet or Opus model in the current naming.
    public static func version(_ id: String) -> Version? {
        let range = NSRange(id.startIndex..., in: id)
        guard let match = pattern.firstMatch(in: id, range: range),
              let tierRange = Range(match.range(at: 1), in: id),
              let tier = tiers.firstIndex(of: String(id[tierRange])),
              let majorRange = Range(match.range(at: 2), in: id),
              let major = Int(id[majorRange]) else { return nil }
        let minor = Range(match.range(at: 3), in: id).flatMap { Int(id[$0]) } ?? 0
        return Version(tier: tier, major: major, minor: minor)
    }

    /// "claude-sonnet-5-5" becomes "Sonnet 5.5". Other IDs stay as they are.
    public static func label(_ id: String) -> String {
        guard let v = version(id) else { return id }
        let name = tiers[v.tier].prefix(1).uppercased() + tiers[v.tier].dropFirst()
        return v.minor == 0 ? "\(name) \(v.major)" : "\(name) \(v.major).\(v.minor)"
    }

    /// The Model menu: (ID, label) pairs from fastest to slowest.
    /// `available` is the server's list, or nil when Talky doesn't have one.
    /// When the saved model is the same version as a choice, the choice uses the saved ID, so a dated ID
    /// in config.json doesn't show twice.
    public static func choices(available: [String]?, saved: String) -> [(String, String)] {
        var ids = fallback
        if let available {
            let newest = Dictionary(grouping: Set(available.compactMap(version)), by: \.tier)
                .flatMap { $0.value.sorted(by: >).prefix(perTier) }
                .sorted { $0.tier != $1.tier ? $0.tier < $1.tier : $0 > $1 }
            if !newest.isEmpty {
                // Pick one ID for each version: the saved one, else the undated one, else any.
                ids = newest.map { v in
                    if version(saved) == v { return saved }
                    let same = available.filter { version($0) == v }
                    return same.min { $0.count < $1.count } ?? same[0]
                }
            }
        }
        ids = ids.map { version($0) != nil && version($0) == version(saved) ? saved : $0 }
        var result = ids.map { ($0, label($0)) }
        if result.count > 1 {
            result[0].1 += " (fastest)"
            result[result.count - 1].1 += " (slowest)"
        }
        return result
    }

    /// False only when the server listed its models and `model` isn't one of them.
    public static func isAvailable(_ model: String, in available: [String]?) -> Bool {
        guard let available else { return true }
        if let v = version(model) { return available.contains { version($0) == v } }
        return available.contains(model)
    }

    /// Haiku 4.5, Sonnet 4.5 and older models reject the `effort` setting. Haiku 5.5 and the other 5.x models
    /// take it, and Haiku 5.5 thinks harder without it.
    public static func acceptsEffort(_ model: String) -> Bool {
        guard let v = version(model) else { return !model.hasPrefix("claude-3") }
        if v.major >= 5 { return true }
        guard v.major == 4 else { return false }
        switch tiers[v.tier] {
        case "opus": return v.minor >= 5
        case "sonnet": return v.minor >= 6
        default: return false
        }
    }

    /// The model IDs in a /v1/models answer, or nil when the body isn't one.
    public static func parse(_ data: Data) -> (ids: [String], next: String?)? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return nil }
        let ids = items.compactMap { $0["id"] as? String }
        let more = json["has_more"] as? Bool ?? false
        return (ids, more ? json["last_id"] as? String : nil)
    }

    /// Every model the server lists for this key, or nil when Talky couldn't get the list.
    public static func fetch(key: String, proxyAddress: String) async -> [String]? {
        var ids: [String] = []
        var after: String?
        for _ in 0..<5 {
            var path = "/v1/models?limit=1000"
            if let after, let escaped = after.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                path += "&after_id=\(escaped)"
            }
            guard let url = AnthropicClient.endpoint(path, base: AnthropicClient.base(proxyAddress)) else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let page = parse(data) else { return nil }
            ids += page.ids
            guard let next = page.next else { return ids }
            after = next
        }
        return ids
    }
}
