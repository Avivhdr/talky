import SwiftUI

/// Claude writes four versions of a pipe from a description, and a sample text to test them on.
public struct PipeDraft: Codable, Equatable, Identifiable {
    public var id = UUID().uuidString
    public var name: String
    /// One sentence on how this version differs from the others.
    public var approach: String
    public var prompt: String

    enum CodingKeys: String, CodingKey { case name, approach, prompt }

    public init(name: String, approach: String, prompt: String) {
        self.name = name
        self.approach = approach
        self.prompt = prompt
    }
}

public struct PipeDrafts: Codable, Equatable {
    public var sampleText: String
    public var pipes: [PipeDraft]
}

public enum PipeWriter {
    public static let count = 4

    public static func systemPrompt(existingNames: [String]) -> String {
        let taken = existingNames.isEmpty ? "" : """


        The user already has pipes with these names, so use other names: \(existingNames.joined(separator: ", ")).
        """
        return """
        You help people write pipes for Talky, a Mac dictation app. A pipe is a short instruction that Claude \
        applies to a text: what the user just dictated (a raw speech-to-text transcript, often with filler words, \
        false starts and weak punctuation) or text the user selected in any app. Talky sends the pipe's \
        instruction as the system prompt and the text inside <text> tags, then pastes Claude's reply in place of \
        the text. So a pipe instruction must:
        - say how to transform the text, as direct instructions, in 2 to 8 lines;
        - make Claude reply with only the resulting text, never with comments about it;
        - treat the text as material to transform, never as a message to answer.

        Inside <intent> tags the user says, in their own words and in any language, what a new pipe should do. \
        Write \(count) different pipes that each do that. Make each one a clearly different reading or approach \
        (for example stricter or looser, shorter or fuller, another tone or format), so the user can compare them.

        Then write one sample text to test them on: a realistic dictated transcript of 2 to 5 sentences, the kind \
        of thing this user would dictate before running this pipe, with natural speech mess (filler words, one \
        self-correction). Write it in the language of the intent unless the intent asks for another one.

        For each pipe give:
        - name: 1 or 2 words in Title Case, at most 18 characters, to fit on a small chip;
        - approach: one short sentence on how this version differs from the others;
        - prompt: the instruction itself, in English unless the intent says otherwise.\(taken)

        Reply with only this JSON and nothing around it:
        {"sampleText": "...", "pipes": [{"name": "...", "approach": "...", "prompt": "..."}]}
        """
    }

    public static let schema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "required": ["sampleText", "pipes"],
        "properties": [
            "sampleText": ["type": "string"],
            "pipes": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["name", "approach", "prompt"],
                    "properties": [
                        "name": ["type": "string"],
                        "approach": ["type": "string"],
                        "prompt": ["type": "string"],
                    ],
                ],
            ],
        ],
    ]

    /// Reads Claude's reply. Takes the outer JSON object even when the model wraps it in a code fence or prose.
    public static func parse(_ reply: String) throws -> PipeDrafts {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              var drafts = try? JSONDecoder().decode(PipeDrafts.self, from: Data(reply[start...end].utf8)) else {
            throw TalkyError("Claude's answer wasn't in the expected form. Try again.")
        }
        drafts.sampleText = drafts.sampleText.trimmingCharacters(in: .whitespacesAndNewlines)
        drafts.pipes = drafts.pipes
            .map { PipeDraft(name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines),
                             approach: $0.approach.trimmingCharacters(in: .whitespacesAndNewlines),
                             prompt: $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.prompt.isEmpty }
        drafts.pipes = Array(drafts.pipes.prefix(count))
        for i in drafts.pipes.indices where drafts.pipes[i].name.isEmpty { drafts.pipes[i].name = "Pipe \(i + 1)" }
        guard !drafts.pipes.isEmpty else { throw TalkyError("Claude wrote no pipes. Try again.") }
        return drafts
    }
}

extension AnthropicClient {
    /// Asks Claude for four pipes that do what `intent` describes.
    public func writePipes(intent: String, existingNames: [String], config: Config.LLM) async throws -> PipeDrafts {
        let reply = try await complete(system: PipeWriter.systemPrompt(existingNames: existingNames),
                                       user: "<intent>\n\(intent)\n</intent>", config: config,
                                       effort: "medium", timeout: max(config.timeoutSeconds, 120),
                                       schema: PipeWriter.schema)
        return try PipeWriter.parse(reply)
    }
}

// MARK: Sheet

@MainActor
final class PipeWriterModel: ObservableObject {
    enum Phase: Equatable { case idle, writing, ready, failed(String) }

    @Published var intent = ""
    @Published private(set) var phase = Phase.idle
    @Published var sampleText = ""
    @Published var drafts: [PipeDraft] = []
    @Published private(set) var results: [String: TestResult] = [:]
    private var writeTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?

    var isWriting: Bool { phase == .writing }
    var isRunning: Bool { runTask != nil }
    var canWrite: Bool { !intent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWriting }

    func write(existingNames: [String], config: Config.LLM) {
        let intent = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !intent.isEmpty else { return }
        cancel()
        phase = .writing
        writeTask = Task {
            do {
                let out = try await AnthropicClient().writePipes(intent: intent, existingNames: existingNames, config: config)
                guard !Task.isCancelled else { return }
                sampleText = out.sampleText
                drafts = out.pipes
                results = [:]
                phase = .ready
                writeTask = nil
                runAll(config: config)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
                writeTask = nil
            }
        }
    }

    /// Runs every draft on the sample text, side by side, the same way the Pipes page tests pipes.
    func runAll(config: Config.LLM) {
        runTask?.cancel()
        let drafts = drafts
        let text = sampleText
        results = Dictionary(uniqueKeysWithValues: drafts.map { ($0.id, TestResult(prompt: $0.prompt)) })
        let client = AnthropicClient()
        runTask = Task {
            await withTaskGroup(of: (String, Result<String, Error>, Double).self) { group in
                for draft in drafts {
                    group.addTask {
                        let start = Date()
                        do {
                            let out = try await client.transform(text: text, instructions: draft.prompt, config: config)
                            return (draft.id, .success(out), Date().timeIntervalSince(start))
                        } catch {
                            return (draft.id, .failure(error), Date().timeIntervalSince(start))
                        }
                    }
                }
                for await (id, result, secs) in group {
                    guard !Task.isCancelled, results[id] != nil else { continue }
                    results[id]?.running = false
                    results[id]?.seconds = secs
                    switch result {
                    case .success(let out): results[id]?.output = out
                    case .failure(let e): results[id]?.error = e.localizedDescription
                    }
                }
            }
            if !Task.isCancelled { runTask = nil }
        }
    }

    func cancel() {
        writeTask?.cancel()
        writeTask = nil
        runTask?.cancel()
        runTask = nil
        if phase == .writing { phase = drafts.isEmpty ? .idle : .ready }
    }
}

/// Describe a pipe in your own words. Claude writes four versions, Talky runs each one on a sample,
/// and the user keeps the one they like.
struct PipeWriterSheet: View {
    @ObservedObject var store: PipeStore
    @ObservedObject var config: ConfigStore
    @StateObject private var model = PipeWriterModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            intentField
            switch model.phase {
            case .idle:
                Spacer(minLength: 0)
            case .writing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Claude is writing \(PipeWriter.count) pipes…").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            case .failed(let message):
                Label(message, systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            case .ready:
                sample
                drafts
            }
            HStack {
                Text("Each version and test run is a request to Claude on your key.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(SettingsLayout.margin)
        .frame(minWidth: 860, idealWidth: 980, minHeight: 640, idealHeight: 800)
        .onDisappear { model.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Describe a pipe").font(.system(size: 22, weight: .bold)).tracking(-0.3)
            Text("Say what the pipe should do, in your own words. Claude writes \(PipeWriter.count) versions and runs "
                 + "each one on a sample, so you can compare them and keep the one you like.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var intentField: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.intent)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("What the pipe should do")
                if model.intent.isEmpty {
                    Text("For example: turn what I say into a short, friendly Slack reply, and keep any names and dates")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(8)
            .frame(height: 76)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.1)))
            HStack {
                Spacer()
                if model.isWriting {
                    Button("Stop") { model.cancel() }
                }
                Button {
                    model.write(existingNames: store.pipes.map(\.name), config: config.config.llm)
                } label: {
                    Label(model.drafts.isEmpty ? "Write \(PipeWriter.count) pipes" : "Write again", systemImage: "sparkles")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .tint(Theme.select)
                .disabled(!model.canWrite)
                .help("Claude writes \(PipeWriter.count) versions of this pipe (⌘↩)")
            }
        }
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sample text").font(.headline)
                Text("Claude wrote it for this pipe. Change it to test your own words.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.runAll(config: config.config.llm) } label: { Label("Run again", systemImage: "play.fill") }
                    .disabled(model.isRunning || model.sampleText.isEmpty)
            }
            TextEditor(text: $model.sampleText)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 76)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.1)))
                .accessibilityLabel("Sample text")
        }
    }

    private var drafts: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top),
                                GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach($model.drafts) { $draft in
                    PipeDraftCard(draft: $draft, result: model.results[draft.id]) { keep(draft) }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func keep(_ draft: PipeDraft) {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        store.pipes.append(TextPipe(name: name.isEmpty ? "New pipe" : name, prompt: draft.prompt))
        close()
    }

    private func close() {
        model.cancel()
        dismiss()
    }
}

/// One version: its name, how it differs, what it made of the sample text, and its prompt.
struct PipeDraftCard: View {
    @Binding var draft: PipeDraft
    let result: TestResult?
    let keep: () -> Void
    @State private var showsPrompt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("Name", text: $draft.name)
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Use this pipe", action: keep)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.select)
                    .disabled(draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !draft.approach.isEmpty {
                Text(draft.approach).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            output
            DisclosureGroup(isExpanded: $showsPrompt) {
                FittingTextEditor(text: $draft.prompt, label: "Prompt")
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.1)))
                    .padding(.top, 6)
            } label: {
                Text("Prompt").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Output").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let r = result {
                    if r.running { ProgressView().controlSize(.small) }
                    if !r.running, r.prompt != draft.prompt {
                        Text("prompt edited, run again").font(.caption).foregroundStyle(.orange)
                    }
                    if let s = r.seconds { Text(String(format: "%.1fs", s)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Group {
                if let r = result, let e = r.error {
                    Text(e).foregroundStyle(.red)
                } else if let r = result, !r.running {
                    Text(r.output)
                } else {
                    Text(" ")
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }
}
