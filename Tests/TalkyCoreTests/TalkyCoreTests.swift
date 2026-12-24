import AppKit
import AVFoundation
import XCTest
@testable import TalkyCore

final class HotkeyTests: XCTestCase {
    func testModifierNames() {
        XCTAssertEqual(HotkeySpec.parse("fn"), .modifier(keyCode: 63, mask: CGEventFlags.maskSecondaryFn.rawValue))
        XCTAssertEqual(HotkeySpec.parse("Right_Option"), .modifier(keyCode: 61, mask: 0x40))
    }

    func testChords() {
        XCTAssertEqual(HotkeySpec.parse("ctrl+opt+space"), .chord(keyCode: 49, modifiers: [.maskControl, .maskAlternate]))
        XCTAssertEqual(HotkeySpec.parse("cmd + shift + d"), .chord(keyCode: 2, modifiers: [.maskCommand, .maskShift]))
        XCTAssertEqual(HotkeySpec.parse("f13"), .chord(keyCode: 105, modifiers: []))
        XCTAssertNil(HotkeySpec.parse("hyper+q"))
        XCTAssertNil(HotkeySpec.parse("ctrl+nope"))
        XCTAssertNil(HotkeySpec.parse(""), "an empty hotkey is off")
    }

    func testLabels() {
        XCTAssertEqual(HotkeySpec.label("fn"), "fn")
        XCTAssertEqual(HotkeySpec.label("ctrl+opt+space"), "⌃⌥Space")
        XCTAssertEqual(HotkeySpec.label(""), "")
        XCTAssertEqual(HotkeySpec.holdLabel("fn"), "Hold fn")
        XCTAssertEqual(HotkeySpec.holdLabel(""), "No shortcut")
        XCTAssertEqual(HotkeySpec.keycaps("right_option"), ["right ⌥"])
        XCTAssertEqual(HotkeySpec.keycaps("cmd + shift + d"), ["⌘", "⇧", "D"])
    }
}

final class HotkeyCaptureTests: XCTestCase {
    // Key codes and the flag bits NSEvent sends with them.
    let rightOption: Int64 = 61, leftControl: Int64 = 59, leftOption: Int64 = 58, fn: Int64 = 63
    let rightOptionDown = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)
    let controlOptionDown = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01 | CGEventFlags.maskAlternate.rawValue | 0x20)

    func testLoneModifierTap() {
        var c = HotkeyCapture()
        XCTAssertNil(c.flagsChanged(keyCode: rightOption, flags: rightOptionDown))
        XCTAssertEqual(c.heldKeycaps, ["right ⌥"])
        XCTAssertEqual(c.flagsChanged(keyCode: rightOption, flags: []), .captured("right_option"))

        var f = HotkeyCapture()
        XCTAssertNil(f.flagsChanged(keyCode: fn, flags: .maskSecondaryFn))
        XCTAssertEqual(f.flagsChanged(keyCode: fn, flags: []), .captured("fn"))
    }

    func testChord() {
        var c = HotkeyCapture()
        _ = c.flagsChanged(keyCode: leftControl, flags: CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01))
        _ = c.flagsChanged(keyCode: leftOption, flags: controlOptionDown)
        XCTAssertEqual(c.heldKeycaps, ["⌃", "⌥"])
        guard case .captured(let name)? = c.keyDown(keyCode: 49, flags: controlOptionDown) else { return XCTFail("⌃⌥Space is a hotkey") }
        XCTAssertEqual(name, "ctrl+opt+space")
        XCTAssertEqual(HotkeySpec.parse(name), .chord(keyCode: 49, modifiers: [.maskControl, .maskAlternate]))
        // Letting go of the modifiers after the chord records nothing more.
        XCTAssertNil(c.flagsChanged(keyCode: leftOption, flags: CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01)))
        XCTAssertNil(c.flagsChanged(keyCode: leftControl, flags: []))
    }

    func testTwoModifiersAloneRecordNothing() {
        var c = HotkeyCapture()
        _ = c.flagsChanged(keyCode: leftControl, flags: CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01))
        _ = c.flagsChanged(keyCode: leftOption, flags: controlOptionDown)
        XCTAssertNil(c.flagsChanged(keyCode: leftOption, flags: CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01)))
        XCTAssertNil(c.flagsChanged(keyCode: leftControl, flags: []))
    }

    func testKeysThatWouldStopTyping() {
        var c = HotkeyCapture()
        if case .rejected? = c.keyDown(keyCode: 0, flags: []) {} else { XCTFail("a plain A stops A from typing") }
        if case .rejected? = c.keyDown(keyCode: 0, flags: .maskShift) {} else { XCTFail("⇧A stops capital A from typing") }
        if case .rejected? = c.keyDown(keyCode: 123, flags: .maskControl) {} else { XCTFail("HotkeySpec has no name for ←") }
        XCTAssertEqual(c.keyDown(keyCode: 105, flags: []), .captured("f13"))
        XCTAssertEqual(c.keyDown(keyCode: 2, flags: [.maskCommand, .maskShift]), .captured("shift+cmd+d"))
        XCTAssertEqual(c.keyDown(keyCode: 36, flags: .maskControl), .captured("ctrl+return"))
    }

    func testEveryKeyNameParses() {
        for (code, name) in HotkeyCapture.keyNames {
            XCTAssertEqual(HotkeySpec.parse("ctrl+\(name)"), .chord(keyCode: code, modifiers: .maskControl), name)
        }
        for (code, name) in HotkeyCapture.modifierNames {
            guard case .modifier(let k, _)? = HotkeySpec.parse(name) else { return XCTFail(name) }
            XCTAssertEqual(k, code)
        }
    }

    func testTapHotkeyModifier() {
        var t = TapHotkey(spec: HotkeySpec.parse("right_command"))
        let down = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10)
        XCTAssertEqual(t.flagsChanged(code: 54, flags: down), false)
        XCTAssertEqual(t.flagsChanged(code: 54, flags: []), true, "a clean tap fires")

        XCTAssertEqual(t.flagsChanged(code: 54, flags: down), false)
        XCTAssertFalse(t.keyDown(code: 8, flags: down, isRepeat: false), "⌘C is not the hotkey")
        XCTAssertEqual(t.flagsChanged(code: 54, flags: []), false, "⌘C does not fire it")

        XCTAssertNil(t.flagsChanged(code: 61, flags: .maskAlternate), "another modifier is not the hotkey")
    }

    func testTapHotkeyChordFiresOnRelease() {
        var t = TapHotkey(spec: HotkeySpec.parse("ctrl+opt+h"))
        let mods: CGEventFlags = [.maskControl, .maskAlternate]
        XCTAssertTrue(t.keyDown(code: 4, flags: mods, isRepeat: false))
        XCTAssertTrue(t.keyDown(code: 4, flags: mods, isRepeat: true))
        XCTAssertEqual(t.keyUp(code: 4), true)
        XCTAssertNil(t.keyUp(code: 4), "one press fires once")
        XCTAssertNil(t.keyUp(code: 5))
        XCTAssertFalse(t.keyDown(code: 4, flags: .maskControl, isRepeat: false), "⌃H alone is not the chord")
    }

    func testTapHotkeyPassesThePlainKeyUp() {
        var t = TapHotkey(spec: HotkeySpec.parse("ctrl+z"))
        XCTAssertFalse(t.keyDown(code: 6, flags: [], isRepeat: false))
        XCTAssertNil(t.keyUp(code: 6), "a plain Z's key-up reaches the app")
    }

    func testNextPipeTapIsNotSpoiledByTheHandsFreeChord() {
        // Hands-free on ⌃Z and next pipe on left ⌃: pressing ⌃Z must not also select the next pipe.
        var t = TapHotkey(spec: HotkeySpec.parse("left_control"))
        let ctrl = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01)
        XCTAssertEqual(t.flagsChanged(code: 59, flags: ctrl), false)
        XCTAssertFalse(t.keyDown(code: 6, flags: ctrl, isRepeat: false))
        XCTAssertEqual(t.flagsChanged(code: 59, flags: []), false, "⌃Z does not fire it")

        XCTAssertEqual(t.flagsChanged(code: 59, flags: ctrl), false)
        XCTAssertEqual(t.flagsChanged(code: 59, flags: []), true, "a clean tap of left ⌃ fires")

        XCTAssertNil(t.flagsChanged(code: 62, flags: .maskControl), "right ⌃ is not the hotkey")
    }

    func testSameKeyUnderTwoNames() {
        XCTAssertTrue(HotkeyField.same("fn", "globe"))
        XCTAssertTrue(HotkeyField.same("cmd+shift+d", "shift+cmd+d"))
        XCTAssertFalse(HotkeyField.same("right_option", "left_option"))
    }
}

final class ConfigTests: XCTestCase {
    func testPartialConfigKeepsDefaults() throws {
        let json = #"{"hotkey": "right_command", "transcription": {"language": "he"}}"#
        let c = try Config.decode(merging: Data(json.utf8))
        XCTAssertEqual(c.hotkey, "right_command")
        XCTAssertEqual(c.transcription.language, "he")
        XCTAssertEqual(c.transcription.model, "large-v3-turbo-q5_0")
        XCTAssertEqual(c.handsFree.maxSeconds, 300)
        XCTAssertEqual(c.clipboard.copyResult, .always)
    }

    func testCopyResultFromOlderFile() throws {
        let restored = try Config.decode(merging: Data(#"{"clipboard": {"restorePrevious": true}}"#.utf8))
        XCTAssertEqual(restored.clipboard.copyResult, .whenNotPasted)
        let kept = try Config.decode(merging: Data(#"{"clipboard": {"restorePrevious": false}}"#.utf8))
        XCTAssertEqual(kept.clipboard.copyResult, .always)
        // The new key wins over the old one.
        let both = try Config.decode(merging: Data(#"{"clipboard": {"restorePrevious": true, "copyResult": "always"}}"#.utf8))
        XCTAssertEqual(both.clipboard.copyResult, .always)
    }

    func testHandsFreeHotkeyDefault() throws {
        XCTAssertEqual(try Config.decode(merging: Data("{}".utf8)).handsFreeHotkey, "right_command")
        // An older file that already uses right ⌘ for another hotkey gets no hands-free hotkey.
        let clash = try Config.decode(merging: Data(#"{"transformHotkey": "right_command"}"#.utf8))
        XCTAssertEqual(clash.handsFreeHotkey, "")
        // A choice the user made stays.
        let off = try Config.decode(merging: Data(#"{"handsFreeHotkey": ""}"#.utf8))
        XCTAssertEqual(off.handsFreeHotkey, "")
    }

    func testSavedDictationsHotkeyDefault() throws {
        XCTAssertEqual(try Config.decode(merging: Data("{}".utf8)).savedDictationsHotkey, "right_control")
        // An older file that already uses right ⌃ for another hotkey gets no saved-dictations hotkey.
        let clash = try Config.decode(merging: Data(#"{"handsFreeHotkey": "right_control"}"#.utf8))
        XCTAssertEqual(clash.savedDictationsHotkey, "")
        XCTAssertEqual(clash.handsFreeHotkey, "right_control")
        let dictate = try Config.decode(merging: Data(#"{"hotkey": "right_control"}"#.utf8))
        XCTAssertEqual(dictate.savedDictationsHotkey, "")
        XCTAssertEqual(dictate.handsFreeHotkey, "right_command")
        // A choice the user made stays, including None and a key that matches another hotkey.
        let off = try Config.decode(merging: Data(#"{"savedDictationsHotkey": ""}"#.utf8))
        XCTAssertEqual(off.savedDictationsHotkey, "")
        let kept = try Config.decode(merging: Data(#"{"handsFreeHotkey":"right_control","savedDictationsHotkey":"right_control"}"#.utf8))
        XCTAssertEqual(kept.savedDictationsHotkey, "right_control")
        // The saved-dictations key can take the hands-free default when the hands-free key is absent.
        let taken = try Config.decode(merging: Data(#"{"savedDictationsHotkey": "right_command"}"#.utf8))
        XCTAssertEqual(taken.savedDictationsHotkey, "right_command")
        XCTAssertEqual(taken.handsFreeHotkey, "")
    }

    func testNextPipeHotkeyDefault() throws {
        XCTAssertEqual(try Config.decode(merging: Data("{}".utf8)).nextPipeHotkey, "left_control")
        // An older file that already uses left ⌃ for another hotkey gets no next-pipe hotkey.
        let clash = try Config.decode(merging: Data(#"{"handsFreeHotkey": "left_control"}"#.utf8))
        XCTAssertEqual(clash.nextPipeHotkey, "")
        XCTAssertEqual(clash.handsFreeHotkey, "left_control")
        // A chord that uses ⌃ is a different key.
        let chord = try Config.decode(merging: Data(#"{"handsFreeHotkey": "ctrl+z"}"#.utf8))
        XCTAssertEqual(chord.nextPipeHotkey, "left_control")
        // A choice the user made stays.
        let off = try Config.decode(merging: Data(#"{"nextPipeHotkey": ""}"#.utf8))
        XCTAssertEqual(off.nextPipeHotkey, "")
    }

    func testPasteLastHotkeyDefault() throws {
        XCTAssertEqual(try Config.decode(merging: Data("{}".utf8)).pasteLastHotkey, "left_option")
        // An older file that already uses left ⌥ for another hotkey gets no paste-last hotkey.
        let clash = try Config.decode(merging: Data(#"{"transformHotkey": "left_option"}"#.utf8))
        XCTAssertEqual(clash.pasteLastHotkey, "")
        XCTAssertEqual(clash.transformHotkey, "left_option")
        // A choice the user made stays.
        let off = try Config.decode(merging: Data(#"{"pasteLastHotkey": ""}"#.utf8))
        XCTAssertEqual(off.pasteLastHotkey, "")
        let chord = try Config.decode(merging: Data(#"{"pasteLastHotkey": "ctrl+opt+v"}"#.utf8))
        XCTAssertEqual(chord.pasteLastHotkey, "ctrl+opt+v")
    }

    func testKeyCheckVerdicts() {
        XCTAssertEqual(KeyCheck.interpret(status: 200, body: Data()), .works)
        if case .rejected = KeyCheck.interpret(status: 401, body: Data()) {} else { XCTFail("401 rejects the key") }
        let forbidden = Data(#"{"type":"error","error":{"type":"permission_error","message":"Key disabled"}}"#.utf8)
        XCTAssertEqual(KeyCheck.interpret(status: 403, body: forbidden), .rejected("Anthropic didn't accept this key: Key disabled"))
        XCTAssertEqual(KeyCheck.interpret(status: 403, body: forbidden, server: "The proxy"),
                       .rejected("The proxy didn't accept this key: Key disabled"))
        // Busy or down: the key may be good, so Talky keeps it.
        for status in [429, 500, 529] {
            if case .unreachable = KeyCheck.interpret(status: status, body: Data()) {} else { XCTFail("\(status) is not a verdict on the key") }
        }
    }

    func testModelFileLocation() {
        XCTAssertEqual(SpeechModel.url(for: "small").lastPathComponent, "ggml-small.bin")
        XCTAssertEqual(SpeechModel.url(for: "/tmp/m.bin").path, "/tmp/m.bin")
    }

    func testRoundTrip() throws {
        var c = Config()
        c.clipboard.copyResult = .whenNotPasted
        XCTAssertEqual(try Config.decode(merging: c.encoded()), c)
    }

    func testEnvParsing() {
        let env = Env.parse("""
        # comment
        export ANTHROPIC_API_KEY="sk-ant-123"
        PLAIN=abc # trailing comment
        SINGLE='sk-x'
        EMPTY=
        """)
        XCTAssertEqual(env["ANTHROPIC_API_KEY"], "sk-ant-123")
        XCTAssertEqual(env["PLAIN"], "abc")
        XCTAssertEqual(env["SINGLE"], "sk-x")
        XCTAssertEqual(env["EMPTY"], "")
    }
}

final class PasteWatchTests: XCTestCase {
    func testReadIsNoticed() {
        let pb = NSPasteboard(name: NSPasteboard.Name("talky.test.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let watch = PasteWatch(text: "hello")
        watch.write(to: pb)
        XCTAssertFalse(watch.wasRead)
        XCTAssertTrue(pb.types?.contains(TextIO.transientType) ?? false)
        XCTAssertEqual(pb.string(forType: .string), "hello")
        XCTAssertTrue(watch.wasRead)
    }

    func testLookingAtTypesIsNotARead() {
        let pb = NSPasteboard(name: NSPasteboard.Name("talky.test.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let watch = PasteWatch(text: "hello")
        watch.write(to: pb)
        XCTAssertTrue(pb.types?.contains(.string) ?? false)
        XCTAssertFalse(watch.wasRead)
    }
}

final class TextTests: XCTestCase {
    func testTranscriptCleanup() {
        XCTAssertEqual(TranscriptionService.cleanTranscript(" [BLANK_AUDIO] "), "")
        XCTAssertEqual(TranscriptionService.cleanTranscript("Hello (music) there\n world"), "Hello there world")
        XCTAssertEqual(TranscriptionService.cleanTranscript("keep (this) aside"), "keep (this) aside")
    }

    func testLLMOutputCleanup() {
        XCTAssertEqual(AnthropicClient.clean("<text>\nhi there\n</text>"), "hi there")
    }
}

final class EnvWriteTests: XCTestCase {
    func testSetKeepsOtherLinesAndRemovesKeys() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("TALKY_CONFIG_DIR", dir.path, 1)
        defer { unsetenv("TALKY_CONFIG_DIR"); try? FileManager.default.removeItem(at: dir) }

        try "# keys\nexport FIRST_KEY=old\nOTHER=1\n".write(to: Paths.envFile, atomically: true, encoding: .utf8)
        Env.set("FIRST_KEY", " new ")
        Env.set("ANTHROPIC_API_KEY", "sk-ant")
        XCTAssertEqual(try String(contentsOf: Paths.envFile, encoding: .utf8),
                       "# keys\nFIRST_KEY=new\nOTHER=1\nANTHROPIC_API_KEY=sk-ant\n")

        Env.set("ANTHROPIC_API_KEY", "")
        XCTAssertNil(Env.value("ANTHROPIC_API_KEY"))
        XCTAssertEqual(Env.value("FIRST_KEY"), "new")
    }

    func testEnvSetWithNilRemovesTheLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("TALKY_CONFIG_DIR", dir.path, 1)
        defer { unsetenv("TALKY_CONFIG_DIR"); try? FileManager.default.removeItem(at: dir) }

        try "A=1\nexport B=2\nC=3\n".write(to: Paths.envFile, atomically: true, encoding: .utf8)
        Env.set("B", nil)
        XCTAssertEqual(try String(contentsOf: Paths.envFile, encoding: .utf8), "A=1\nC=3\n")
    }
}

/// Every test here uses a temporary config folder, a memory key store and its own UserDefaults,
/// so none of them touches the real Keychain or settings.
@MainActor
final class KeyStorageTests: XCTestCase {
    var dir: URL!
    var defaults: UserDefaults!
    var suite: String!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("TALKY_CONFIG_DIR", dir.path, 1)
        APIKey.storage = MemoryKeyStorage()
        suite = "talky-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        unsetenv("TALKY_CONFIG_DIR")
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suite)
        APIKey.storage = MemoryKeyStorage()
    }

    func testKeyIsReadOnceAndKeptInMemory() {
        let storage = MemoryKeyStorage("sk-ant-one")
        APIKey.storage = storage
        XCTAssertEqual(APIKey.current, "sk-ant-one")
        storage.value = "changed behind Talky's back"
        XCTAssertEqual(APIKey.current, "sk-ant-one", "the copy in memory answers")
        APIKey.set("  sk-ant-two ")
        XCTAssertEqual(storage.value, "sk-ant-two")
        XCTAssertEqual(APIKey.current, "sk-ant-two")
        APIKey.set("")
        XCTAssertNil(storage.value, "an empty key deletes it")
        XCTAssertNil(APIKey.current)
    }

    func testMoveFromEnvFile() throws {
        try "# mine\nANTHROPIC_API_KEY=sk-ant-old\nANTHROPIC_BASE_URL=https://proxy.example.dev\nOTHER=1\n"
            .write(to: Paths.envFile, atomically: true, encoding: .utf8)
        let config = ConfigStore()
        LegacyEnvFile.migrate(config: config, defaults: defaults)

        XCTAssertEqual(APIKey.current, "sk-ant-old")
        XCTAssertEqual(config.config.llm.proxyAddress, "https://proxy.example.dev")
        XCTAssertEqual(try String(contentsOf: Paths.envFile, encoding: .utf8), "# mine\nOTHER=1\n", "other lines stay")

        // A key the user clears later doesn't come back from an old file.
        APIKey.set(nil)
        try "ANTHROPIC_API_KEY=sk-ant-again\n".write(to: Paths.envFile, atomically: true, encoding: .utf8)
        LegacyEnvFile.migrate(config: config, defaults: defaults)
        XCTAssertNil(APIKey.current)
    }

    func testMoveDeletesAFileWithNothingElse() throws {
        try "ANTHROPIC_API_KEY=sk-ant-old\n".write(to: Paths.envFile, atomically: true, encoding: .utf8)
        LegacyEnvFile.migrate(config: ConfigStore(), defaults: defaults)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Paths.envFile.path))
    }

    func testMoveNeverWritesThroughALink() throws {
        let target = dir.appendingPathComponent("repo.env")
        let text = "ANTHROPIC_API_KEY=sk-ant-repo\n"
        try text.write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: Paths.envFile, withDestinationURL: target)
        LegacyEnvFile.migrate(config: ConfigStore(), defaults: defaults)
        XCTAssertEqual(APIKey.current, "sk-ant-repo")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), text, "a linked file stays as it was")
    }

    func testProxyAddressIsSavedOnlyWhenValid() {
        let config = ConfigStore()
        let entry = AnthropicKeyEntry()
        entry.attach(config)

        entry.addressDraft = "llm-proxy.example.dev"
        entry.commitAddress()
        XCTAssertNotNil(entry.addressProblem)
        XCTAssertFalse(entry.usesProxy, "a bad address is not saved")

        entry.addressDraft = " https://llm-proxy.example.dev "
        entry.commitAddress()
        XCTAssertNil(entry.addressProblem)
        XCTAssertEqual(config.config.llm.proxyAddress, "https://llm-proxy.example.dev")
        XCTAssertEqual(AnthropicClient.endpoint("/v1/messages", base: AnthropicClient.base(config.config.llm.proxyAddress))?
            .absoluteString, "https://llm-proxy.example.dev/v1/messages")

        entry.addressDraft = ""
        entry.commitAddress()
        XCTAssertFalse(entry.usesProxy, "an empty field goes back to Anthropic")
        XCTAssertEqual(AnthropicClient.endpoint("/v1/messages", base: AnthropicClient.base(""))?.absoluteString,
                       "https://api.anthropic.com/v1/messages")
    }
}

final class EndpointTests: XCTestCase {
    func testEndpointUnderBase() {
        XCTAssertEqual(AnthropicClient.endpoint("/v1/messages", base: AnthropicClient.defaultBaseURL)?.absoluteString,
                       "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(AnthropicClient.endpoint("/v1/models?limit=1", base: " https://proxy.example.dev// ")?.absoluteString,
                       "https://proxy.example.dev/v1/models?limit=1")
        XCTAssertNil(AnthropicClient.endpoint("/v1/messages", base: "llm-proxy.example.dev"), "a base needs a scheme")
        XCTAssertNil(AnthropicClient.endpoint("/v1/messages", base: "ftp://proxy.example.dev"))
    }
}

final class FittingTextHeightTests: XCTestCase {
    let font = NSFont.systemFont(ofSize: 13)
    let width: CGFloat = 460

    func height(_ text: String, width: CGFloat = 460) -> CGFloat {
        FittingTextHeight.height(text: text, width: width, font: font, inset: FittingTextHeight.inset)
    }

    func testEmptyFieldIsOneLine() {
        let empty = height("")
        let one = height("Rewrite this text.")
        XCTAssertEqual(empty, one, accuracy: 0.5)
        XCTAssertGreaterThan(empty, FittingTextHeight.inset * 2)
    }

    func testEachNewLineAddsOneLine() {
        let one = height("Hello")
        let two = height("Hello\nHello")
        let three = height("Hello\nHello\nHello")
        let step = two - one
        XCTAssertGreaterThan(step, 8)
        XCTAssertEqual(three - two, step, accuracy: 1)
    }

    func testNarrowWidthIsTallerThanWideWidth() {
        let paragraph = String(repeating: "word ", count: 40)
        let narrow = height(paragraph, width: 180)
        let wide = height(paragraph, width: 900)
        XCTAssertGreaterThan(narrow, wide)
    }
}

@MainActor
final class SnippetStoreTests: XCTestCase {
    func testLastTranscriptIsTheNewestDictationBeforeItsPipe() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SnippetStore(fileURL: dir.appendingPathComponent("snippets.json"),
                                 audioDirectory: dir.appendingPathComponent("snippets"))
        XCTAssertNil(store.lastTranscript)
        store.record(kind: .dictation, original: "first one", pipeName: "Clean", piped: "First one.")
        store.record(kind: .dictation, original: "um send the numbers", pipeName: "Agent instruction", piped: "Goal: send the numbers.")
        XCTAssertEqual(store.lastTranscript, "um send the numbers")
        // A spoken instruction is not a dictation.
        store.record(kind: .instruction, original: "make this shorter", pipeName: nil, piped: "Short.")
        XCTAssertEqual(store.lastTranscript, "um send the numbers")
    }

    func testBlankTranscriptIsNotStored() {
        XCTAssertNil(SnippetStore.make(kind: .dictation, original: " \n ", pipeName: "Clean", piped: "Hi"))
    }

    func testPipeNameStaysWhenThePipeDidNotFinish() {
        let snippet = SnippetStore.make(kind: .dictation, original: " um hi ", pipeName: " Formal ", piped: " \n")
        XCTAssertEqual(snippet?.original, "um hi")
        XCTAssertEqual(snippet?.pipeName, "Formal")
        XCTAssertNil(snippet?.piped)
    }

    func testPipeResultIsKeptBesideTheOriginal() {
        let snippet = SnippetStore.make(kind: .dictation, original: "um hi", pipeName: "Clean", piped: " Hi. ")
        XCTAssertEqual(snippet?.original, "um hi")
        XCTAssertEqual(snippet?.pipeName, "Clean")
        XCTAssertEqual(snippet?.piped, "Hi.")
    }

    func testInstructionKeepsWhatYouSaidAndWhatTalkyTyped() {
        let snippet = SnippetStore.make(kind: .instruction, original: "make this shorter", pipeName: nil, piped: "Send the numbers.")
        XCTAssertEqual(snippet?.kind, .instruction)
        XCTAssertEqual(snippet?.piped, "Send the numbers.")
        XCTAssertNil(snippet?.pipeName)
    }

    func testNewestStaysAndOldestDrops() {
        let first = SnippetStore.make(kind: .dictation, original: "a", pipeName: nil, piped: nil)!
        let second = SnippetStore.make(kind: .dictation, original: "b", pipeName: nil, piped: nil)!
        let third = SnippetStore.make(kind: .dictation, original: "c", pipeName: nil, piped: nil)!
        var list = SnippetStore.kept([], adding: first, limit: 2).snippets
        list = SnippetStore.kept(list, adding: second, limit: 2).snippets
        let last = SnippetStore.kept(list, adding: third, limit: 2)
        XCTAssertEqual(last.snippets.map(\.original), ["c", "b"])
        XCTAssertEqual(last.removed, [first.id])
    }

    func testRecordWritesTextAndAudioAndDropsABadFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let audio = root.appendingPathComponent("snippets")
        let store = SnippetStore(fileURL: root.appendingPathComponent("snippets.json"), audioDirectory: audio)
        defer { try? FileManager.default.removeItem(at: root) }

        store.record(kind: .dictation, original: "um hello", pipeName: "Clean", piped: "Hello.", samples: [0, 0.5, -0.5, 1])
        let id = try XCTUnwrap(store.snippets.first?.id)
        await store.waitForAudioWrites()

        let again = SnippetStore(fileURL: root.appendingPathComponent("snippets.json"), audioDirectory: audio)
        XCTAssertEqual(again.snippets, store.snippets)
        XCTAssertEqual(again.snippets.first?.pipeName, "Clean")
        XCTAssertEqual(again.snippets.first?.piped, "Hello.")
        XCTAssertEqual(again.snippets.first?.duration ?? -1, 4.0 / 16_000, accuracy: 0.0001)
        XCTAssertTrue(again.hasAudio(id))

        let file = try AVAudioFile(forReading: again.audioURL(for: id))
        XCTAssertEqual(file.fileFormat.sampleRate, 16_000)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(file.length, 4)

        try "{".write(to: root.appendingPathComponent("snippets.json"), atomically: true, encoding: .utf8)
        store.load()
        XCTAssertNotNil(store.loadError)
        XCTAssertEqual(store.snippets.map(\.original), ["um hello"])

        let junk = audio.appendingPathComponent("not-json.wav")
        try Data([0]).write(to: junk)
        store.delete(id: id)
        XCTAssertTrue(store.snippets.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.audioURL(for: id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: junk.path))
    }
}

@MainActor
final class PillScreenTests: XCTestCase {
    // A 1440x900 main display, with a 1920x1080 display to its right whose bottom edge lines up.
    let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]

    func testWindowOnEachScreen() {
        XCTAssertEqual(PillController.screenIndex(containing: CGRect(x: 100, y: 100, width: 800, height: 600), in: screens), 0)
        // Accessibility y runs down from the top of the main display, so the right display starts at y = -180.
        XCTAssertEqual(PillController.screenIndex(containing: CGRect(x: 1600, y: -100, width: 800, height: 600), in: screens), 1)
    }

    func testWindowAcrossTwoScreensPicksTheLargerPart() {
        XCTAssertEqual(PillController.screenIndex(containing: CGRect(x: 1300, y: 100, width: 800, height: 600), in: screens), 1)
        XCTAssertEqual(PillController.screenIndex(containing: CGRect(x: 800, y: 100, width: 800, height: 600), in: screens), 0)
    }

    func testWindowOffEveryScreen() {
        XCTAssertNil(PillController.screenIndex(containing: CGRect(x: -2000, y: 100, width: 800, height: 600), in: screens))
        XCTAssertNil(PillController.screenIndex(containing: .zero, in: []))
    }
}

final class PipeWriterTests: XCTestCase {
    func testParsesPlainJSON() throws {
        let reply = """
        {"sampleText": " um so tell dana the demo moved ", "pipes": [
          {"name": "Slack", "approach": "Short and friendly.", "prompt": "Rewrite as a Slack reply."},
          {"name": "", "approach": "", "prompt": "Rewrite as a formal note."}
        ]}
        """
        let drafts = try PipeWriter.parse(reply)
        XCTAssertEqual(drafts.sampleText, "um so tell dana the demo moved")
        XCTAssertEqual(drafts.pipes.map(\.name), ["Slack", "Pipe 2"], "an empty name gets a placeholder")
        XCTAssertNotEqual(drafts.pipes[0].id, drafts.pipes[1].id)
    }

    func testFindsJSONInsideAFence() throws {
        let reply = "Here you go:\n```json\n{\"sampleText\": \"hi\", \"pipes\": [{\"name\": \"A\", \"approach\": \"x\", \"prompt\": \"p\"}]}\n```"
        XCTAssertEqual(try PipeWriter.parse(reply).pipes.count, 1)
    }

    func testKeepsAtMostFourAndDropsEmptyPrompts() throws {
        let pipe = #"{"name": "A", "approach": "x", "prompt": "p"}"#
        let empty = #"{"name": "B", "approach": "x", "prompt": "  "}"#
        let reply = #"{"sampleText": "t", "pipes": ["# + [empty, pipe, pipe, pipe, pipe, pipe].joined(separator: ",") + "]}"
        let drafts = try PipeWriter.parse(reply)
        XCTAssertEqual(drafts.pipes.count, PipeWriter.count)
        XCTAssertFalse(drafts.pipes.contains { $0.name == "B" })
    }

    func testRejectsAnswersWithoutPipes() {
        XCTAssertThrowsError(try PipeWriter.parse("Sorry, I can't help with that."))
        XCTAssertThrowsError(try PipeWriter.parse(#"{"sampleText": "t", "pipes": []}"#))
    }
}

final class ModelListTests: XCTestCase {
    /// What the proxy on this Mac listed: no Haiku 4.5, and models from other companies.
    let proxy = ["claude-opus-5-5", "claude-sonnet-5-6", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-5",
                 "claude-sonnet-5", "gpt-6.2-sol", "gpt-6.1-terra"]

    func testVersionsAndLabels() {
        XCTAssertEqual(ModelList.label("claude-haiku-4-5-20251001"), "Haiku 4.5")
        XCTAssertEqual(ModelList.label("claude-opus-5"), "Opus 5")
        XCTAssertEqual(ModelList.label("gpt-6.2-sol"), "gpt-6.2-sol")
        XCTAssertEqual(ModelList.version("claude-haiku-4-5"), ModelList.version("claude-haiku-4-5-20251001"))
        XCTAssertNil(ModelList.version("claude-fable-5-2"))
    }

    func testMenuShowsOnlyWhatTheServerLists() {
        let menu = ModelList.choices(available: proxy, saved: "claude-sonnet-5-5")
        XCTAssertEqual(menu.map(\.0), ["claude-haiku-5-5", "claude-sonnet-5-6", "claude-sonnet-5-5",
                                       "claude-opus-5-5", "claude-opus-5"])
        XCTAssertEqual(menu.first?.1, "Haiku 5.5 (fastest)")
        XCTAssertEqual(menu.last?.1, "Opus 5 (slowest)")
    }

    func testMenuWithoutAListUsesTheFixedOne() {
        XCTAssertEqual(ModelList.choices(available: nil, saved: "x").map(\.0), ModelList.fallback)
        XCTAssertEqual(ModelList.choices(available: ["gpt-6.2-sol"], saved: "x").map(\.0), ModelList.fallback)
    }

    func testSavedDatedIDIsNotShownTwice() {
        let menu = ModelList.choices(available: ["claude-haiku-4-5", "claude-haiku-4-5-20251001"],
                                     saved: "claude-haiku-4-5-20251001")
        XCTAssertEqual(menu.map(\.0), ["claude-haiku-4-5-20251001"])
    }

    func testAvailability() {
        XCTAssertFalse(ModelList.isAvailable("claude-haiku-4-5-20251001", in: proxy))
        XCTAssertTrue(ModelList.isAvailable("claude-haiku-4-5-20251001", in: ["claude-haiku-4-5"]))
        XCTAssertTrue(ModelList.isAvailable("claude-haiku-4-5-20251001", in: nil))
        XCTAssertTrue(ModelList.isAvailable("gpt-6.2-sol", in: proxy))
    }

    func testEffortOnlyForModelsThatTakeIt() {
        XCTAssertTrue(ModelList.acceptsEffort("claude-haiku-5-5"))
        XCTAssertTrue(ModelList.acceptsEffort("claude-sonnet-5-5"))
        XCTAssertTrue(ModelList.acceptsEffort("claude-opus-4-5"))
        XCTAssertFalse(ModelList.acceptsEffort("claude-haiku-4-5-20251001"))
        XCTAssertFalse(ModelList.acceptsEffort("claude-sonnet-4-5"))
    }

    func testParseModelsPage() throws {
        let body = #"{"data":[{"id":"claude-haiku-5-5"},{"id":"claude-opus-5-5"}],"has_more":true,"last_id":"claude-opus-5-5"}"#
        let page = try XCTUnwrap(ModelList.parse(Data(body.utf8)))
        XCTAssertEqual(page.ids, ["claude-haiku-5-5", "claude-opus-5-5"])
        XCTAssertEqual(page.next, "claude-opus-5-5")
        XCTAssertNil(ModelList.parse(Data("{}".utf8)))
    }
}

final class PipeOrderTests: XCTestCase {
    let pipes = DefaultPipes.all

    func testRawComesLastByDefault() {
        let slots = PipeOrder.slots(pipes, rawIndex: nil)
        XCTAssertEqual(slots.map(\.name), ["Clean", "Formal", "Agent instruction", "Raw"])
        XCTAssertEqual(slots.map(\.key), [1, 2, 3, 4])
    }

    func testRawCanComeFirst() {
        let slots = PipeOrder.slots(pipes, rawIndex: 0)
        XCTAssertEqual(slots.map(\.name), ["Raw", "Clean", "Formal", "Agent instruction"])
        XCTAssertEqual(slots.map(\.key), [1, 2, 3, 4])
        XCTAssertTrue(slots[0].isRaw)
    }

    func testAnIndexPastTheEndPutsRawLast() {
        XCTAssertEqual(PipeOrder.slots(pipes, rawIndex: 40).last?.name, "Raw")
        XCTAssertEqual(PipeOrder.slots(pipes, rawIndex: -3).first?.name, "Raw")
    }

    func testWithNoPipesRawIsAlone() {
        let slots = PipeOrder.slots([], rawIndex: nil)
        XCTAssertEqual(slots.map(\.name), ["Raw"])
        XCTAssertEqual(slots.map(\.key), [1])
    }

    func testRawPastTheNinthPlaceStaysOnThePillWithKeyZero() {
        let many = (1...12).map { TextPipe(id: "p\($0)", name: "P\($0)", prompt: "x") }
        let slots = PipeOrder.slots(many, rawIndex: nil)
        XCTAssertEqual(slots.count, 10)
        XCTAssertEqual(slots.prefix(9).map(\.key), Array(1...9))
        XCTAssertEqual(slots.last?.name, "Raw")
        XCTAssertEqual(slots.last?.key, 0)
    }

    func testRawInTheLastPlaceIsStoredAsNil() {
        XCTAssertNil(PipeStore.normalized(3, count: 3))
        XCTAssertNil(PipeStore.normalized(nil, count: 3))
        XCTAssertEqual(PipeStore.normalized(2, count: 3), 2)
        XCTAssertEqual(PipeStore.normalized(-1, count: 3), 0)
    }

    func testOldFilesWithoutRawIndexStillDecode() throws {
        let data = Data(#"{"defaultPipe": "clean", "pipes": [{"id": "clean", "name": "Clean", "prompt": "x"}]}"#.utf8)
        let file = try JSONDecoder().decode(PipesFile.self, from: data)
        XCTAssertNil(file.rawIndex)
    }

    @MainActor
    func testMovingRawAndPipes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        setenv("TALKY_CONFIG_DIR", dir.path, 1)
        defer { unsetenv("TALKY_CONFIG_DIR"); try? FileManager.default.removeItem(at: dir) }
        let store = PipeStore()
        XCTAssertNil(store.rawIndex)
        func names() -> [String] { store.slots.map(\.name) }

        store.move(id: nil, by: -1)
        XCTAssertEqual(names(), ["Clean", "Formal", "Raw", "Agent instruction"])
        store.move(id: nil, by: -2)
        XCTAssertEqual(names(), ["Raw", "Clean", "Formal", "Agent instruction"])
        store.move(id: nil, by: -1)
        XCTAssertEqual(names(), ["Raw", "Clean", "Formal", "Agent instruction"], "Raw can't go above the first place")
        // A pipe moved past Raw changes places with it.
        store.move(id: "clean", by: -1)
        XCTAssertEqual(names(), ["Clean", "Raw", "Formal", "Agent instruction"])
        store.move(id: "formal", by: 1)
        XCTAssertEqual(names(), ["Clean", "Raw", "Agent instruction", "Formal"])

        // A new pipe goes last, after Raw when Raw has a place.
        store.add()
        XCTAssertEqual(names(), ["Clean", "Raw", "Agent instruction", "Formal", "New pipe"])
        // A pipe deleted above Raw keeps Raw in its place among the others.
        store.delete(id: "clean")
        XCTAssertEqual(names(), ["Raw", "Agent instruction", "Formal", "New pipe"])

        // The order is saved, and comes back on load.
        let again = PipeStore()
        XCTAssertEqual(again.slots.map(\.name), ["Raw", "Agent instruction", "Formal", "New pipe"])
        XCTAssertEqual(again.rawIndex, 0)

        // Raw moved back to the end is stored as last.
        store.move(id: nil, by: 3)
        XCTAssertNil(store.rawIndex)
        XCTAssertEqual(names().last, "Raw")
    }
}

final class DefaultPipesTests: XCTestCase {
    func testShippedPipes() {
        XCTAssertEqual(DefaultPipes.all.map(\.name), ["Clean", "Formal", "Agent instruction"])
        XCTAssertEqual(DefaultPipes.file.defaultPipe, "clean")
        let agent = DefaultPipes.all[2].prompt
        XCTAssertTrue(agent.hasPrefix("Rewrite the text as a structured instruction for an AI assistant"))
        XCTAssertEqual(agent.split(separator: "\n").count, 5, "one instruction per line, as in Settings")
        XCTAssertFalse(agent.hasSuffix("\n"))
    }
}
