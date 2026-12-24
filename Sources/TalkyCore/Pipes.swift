import Foundation

/// A named prompt that transforms text. Called TextPipe because Foundation already has `Pipe`.
public struct TextPipe: Codable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var prompt: String

    public init(id: String = UUID().uuidString, name: String, prompt: String) {
        self.id = id
        self.name = name
        self.prompt = prompt
    }
}

public struct PipesFile: Codable, Equatable {
    /// Pipe applied to dictation unless another one is picked in the pill. nil means raw transcript.
    public var defaultPipe: String?
    public var pipes: [TextPipe]
    /// Where Raw sits among the pipes: 0 puts it first. nil puts it last, also after pipes added later.
    public var rawIndex: Int?

    public init(defaultPipe: String?, pipes: [TextPipe], rawIndex: Int? = nil) {
        self.defaultPipe = defaultPipe
        self.pipes = pipes
        self.rawIndex = rawIndex
    }
}

/// One place on the pill: a pipe, or Raw, which pastes the transcript with no pipe.
public struct PipeSlot: Identifiable, Equatable {
    /// nil is Raw.
    public var pipe: TextPipe?
    /// The number key: 1 to 9 by place. Raw past the ninth place gets 0.
    public var key: Int

    public var id: String { pipe?.id ?? Self.rawId }
    public var name: String { pipe?.name ?? "Raw" }
    public var isRaw: Bool { pipe == nil }

    /// Not a UUID, and not an id that Talky gives a pipe.
    static let rawId = "talky.raw"
}

public enum PipeOrder {
    /// The pipes and Raw (nil) in the order the user set.
    public static func all(_ pipes: [TextPipe], rawIndex: Int?) -> [TextPipe?] {
        var all: [TextPipe?] = pipes
        all.insert(nil, at: min(max(rawIndex ?? pipes.count, 0), pipes.count))
        return all
    }

    /// What the pill shows: the first nine places, with keys 1 to 9. Raw is always there.
    /// When it is past the ninth place it comes last, with key 0. The key 0 also selects Raw anywhere.
    public static func slots(_ pipes: [TextPipe], rawIndex: Int?) -> [PipeSlot] {
        var slots = all(pipes, rawIndex: rawIndex).prefix(9).enumerated().map { PipeSlot(pipe: $1, key: $0 + 1) }
        if !slots.contains(where: \.isRaw) { slots.append(PipeSlot(pipe: nil, key: 0)) }
        return slots
    }
}

public enum DefaultPipes {
    public static let cleanPrompt = """
    Clean up this dictated text.
    - Remove filler words (um, uh, er, like, you know, I mean, sort of) and false starts or repeated words.
    - When the speaker corrects themselves ("at 3, no, at 4"), keep only the correction.
    - Fix punctuation and obvious transcription mistakes.
    - Keep the speaker's own words, meaning and tone. Don't rephrase, summarize or add anything.
    - Casing: use normal sentence case for full sentences. For a short fragment of a few words, keep it lowercase with no trailing period, the way people type in chat.
    """

    public static let all: [TextPipe] = [
        TextPipe(id: "clean", name: "Clean", prompt: cleanPrompt),
        TextPipe(id: "formal", name: "Formal", prompt: """
        Rewrite the text as clear, professional prose suitable for a work email or document. \
        Fix grammar and remove filler. Keep roughly the same length and every fact the speaker gave. \
        Don't add a greeting or sign-off unless the text already has one.
        """),
        TextPipe(id: "agent", name: "Agent instruction", prompt: """
        Rewrite the text as a structured instruction for an AI assistant, in the user's voice.
        Use short labeled sections, including only those with content: Goal, Context, Requirements, What went wrong (only if the user reports a mistake), Expected output.
        Use plain, neutral wording. Remove filler, venting, profanity and insults, but keep every detail.
        If the request is simple, write one or two clean sentences instead of sections.
        Reply with only the rewritten instruction, and never answer the request or comment on it.
        """),
    ]

    public static var file: PipesFile { PipesFile(defaultPipe: "clean", pipes: all) }
}

@MainActor
public final class PipeStore: ObservableObject {
    @Published public var pipes: [TextPipe] = [] {
        didSet { if pipes != oldValue && !loading { save() } }
    }
    @Published public var defaultPipeId: String? {
        didSet { if defaultPipeId != oldValue && !loading { save() } }
    }
    /// Where Raw sits among the pipes. nil puts it last. See PipesFile.rawIndex.
    @Published public var rawIndex: Int? {
        didSet { if rawIndex != oldValue && !loading { save() } }
    }
    @Published public private(set) var loadError: String?
    private var loading = false

    public init() { load() }

    public var defaultPipe: TextPipe? { pipes.first { $0.id == defaultPipeId } }

    /// The pipes and Raw (nil) in the user's order, as the Pipes page lists them.
    public var ordered: [TextPipe?] { PipeOrder.all(pipes, rawIndex: rawIndex) }

    /// The places on the pill, with their number keys.
    public var slots: [PipeSlot] { PipeOrder.slots(pipes, rawIndex: rawIndex) }

    public func pipe(id: String?) -> TextPipe? {
        guard let id else { return nil }
        return pipes.first { $0.id == id }
    }

    public func load() {
        loading = true
        defer { loading = false }
        guard let data = try? Data(contentsOf: Paths.pipesFile) else {
            let f = DefaultPipes.file
            pipes = f.pipes
            defaultPipeId = f.defaultPipe
            rawIndex = f.rawIndex
            loading = false
            save()
            return
        }
        do {
            let f = try JSONDecoder().decode(PipesFile.self, from: data)
            if f.pipes != pipes { pipes = f.pipes }
            if f.defaultPipe != defaultPipeId { defaultPipeId = f.defaultPipe }
            if f.rawIndex != rawIndex { rawIndex = f.rawIndex }
            loadError = nil
        } catch {
            loadError = "pipes.json: \(error.localizedDescription)"
        }
    }

    public func save() {
        Paths.ensure()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(PipesFile(defaultPipe: defaultPipeId, pipes: pipes, rawIndex: rawIndex)) {
            try? data.write(to: Paths.pipesFile, options: .atomic)
        }
    }

    @discardableResult
    public func add() -> TextPipe {
        let p = TextPipe(name: "New pipe", prompt: "Describe how to transform the text.")
        pipes.append(p)
        return p
    }

    public func delete(id: String) {
        guard let i = pipes.firstIndex(where: { $0.id == id }) else { return }
        // Raw keeps its place among the pipes that stay.
        let raw = rawIndex.map { i < $0 ? $0 - 1 : $0 }
        pipes.remove(at: i)
        rawIndex = Self.normalized(raw, count: pipes.count)
        if defaultPipeId == id { defaultPipeId = pipes.first?.id }
    }

    /// Moves a pipe, or Raw when `id` is nil, one or more places up (negative) or down in the order.
    public func move(id: String?, by offset: Int) {
        var order = ordered.map { $0?.id }
        guard let i = order.firstIndex(of: id) else { return }
        let j = i + offset
        guard order.indices.contains(j) else { return }
        order.insert(order.remove(at: i), at: j)
        let raw = order.firstIndex(of: nil) ?? pipes.count
        let byId = Dictionary(pipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let moved = order.compactMap { $0.flatMap { byId[$0] } }
        // Two pipes with one id (a hand edit) can't be ordered by id. Leave them as they are.
        guard moved.count == pipes.count else { return }
        loading = true
        pipes = moved
        rawIndex = Self.normalized(raw, count: moved.count)
        loading = false
        save()
    }

    /// Raw in the last place is stored as nil, so it stays last when a pipe is added.
    nonisolated static func normalized(_ rawIndex: Int?, count: Int) -> Int? {
        guard let rawIndex, rawIndex < count else { return nil }
        return max(0, rawIndex)
    }
}
