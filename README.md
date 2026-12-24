# Talky

Talky is a menu bar dictation app for macOS. Hold a key, talk, let go, and the text appears wherever your cursor is.

It works in two layers:

- **Dictation.** Speech turns into text on your Mac with Whisper (whisper.cpp ships inside the app). It's free, works offline, and your audio never leaves the Mac.
- **Pipes**, optional. Add an Anthropic API key and Claude also rewrites what you said before Talky types it: strips the "um"s, makes it formal, turns it into an instruction for an AI agent.

No accounts and no telemetry. Talky is free and open source, under the [MIT License](LICENSE). The source is at <https://github.com/Avivhdr/talky>.

## What it does

| Action | What happens |
| --- | --- |
| Hold `fn` | Records while held. On release it transcribes, runs the default pipe, and pastes. |
| Tap right `⌘` | Hands-free recording. Tap right `⌘` again (or click the stop button on the pill) to finish. Stops by itself after 5 minutes. Set this key, or turn it off, in Settings. |
| Double-tap `fn` | Hands-free recording too. Tap `fn` once more to finish. |
| `1`-`9` while recording | Picks which pipe to run on this dictation, or Raw, which pastes the transcript with no pipe. The numbers follow the order on the Pipes page in Settings, and Raw has a place in that order too. `0` always picks Raw. You can also click the chips next to the pill. |
| Tap left `⌃` while recording | Selects the next chip on the pill, in the order of the chips, then the first one again. You do not have to find a number key. Change this key, or turn it off, in Settings. |
| Tap left `⌥` | Pastes your last dictation again as Raw: what you said, with no pipe. Use it after the wrong pipe ran. Change this key, or turn it off, in Settings. |
| Tap right `⌃` | Opens Saved dictations in Settings. Change this key, or turn it off, in Settings. |
| Select text, tap right `⌥` | Opens the transform picker. Press a number, use `↑` `↓` and Return, or click a pipe to rewrite the selection in place. |
| Select text, tap right `⌥`, then hold `fn` | Dictate your own instruction ("make this friendlier", "translate to Spanish") and it gets applied to the selection. Or pick "Speak an instruction" in the picker: it records hands-free until you tap `fn`, press Return or click stop. Esc cancels. |
| `Esc` | Drops a recording, kills a transcription or LLM call already running, or closes the picker. Talky only watches Esc, so it still reaches the app you're typing in. |

The pill at the bottom of the screen you are typing on shows that the mic is live, which mode you're in (Listening, Hands-free, Instruction), the input level and elapsed time.

Every dictation is kept in Settings, under Saved dictations. Tap right `⌃`, or choose Saved Dictations in the menu bar menu, to open that page. You can change the key in Settings, under General. Each row has the recording, the words, and, when a pipe ran, what the pipe wrote. Copy the text from there if the cursor was not in a text field. For the newest dictation there is a shorter way: choose Copy Last Dictation as Raw in the menu bar menu, or tap left `⌥` to paste it. Both give what you said, before any pipe.

Talky pastes through the clipboard. Settings, General, Copy to clipboard decides what stays there afterwards. Always (the default) leaves the result on the clipboard. Only if not pasted puts back what you had copied when the app took the paste, and leaves the result when nothing did, so you can paste it by hand. Talky knows because the app reads the text from the clipboard only when it pastes, so this works in every app. Talky keeps the latest 200. The sound and the text stay on your Mac.

## Install

Download `Talky-latest.dmg` from the website, open it and drag Talky into Applications. Talky checks for updates every six hours and installs them through Sparkle. You can also check from the menu bar.

On first launch a short setup window walks through:

1. **The speech model.** Talky downloads Whisper large-v3 turbo (574 MB) once, into `~/.config/talky/models`. You can go on while it downloads.
2. **Two permissions**, Microphone and Accessibility.
3. **Pipes**, optional. An example shows what each pipe does to one sentence, and that pipes also rewrite text you select. Paste an Anthropic API key and press Test Key, or skip it and Talky types exactly what you said. Without a key the pill shows no pipes and the transform hotkey asks for one.
4. **Try dictation.** Hold `fn` and dictate into a box in the setup window.
5. **Try a pipe on your text**, with a key only. A box starts with a draft message, already selected. Tap right `⌥`, pick a pipe, and Claude rewrites the draft in place.

When you finish, Settings opens on Pipes, where you can write your own. Or click Describe a pipe, say in your own words what it should do, and Claude writes four versions and a sample text. Talky runs each version on the sample, side by side, and you keep the one you like. The key can be added or changed later in Settings. Talky saves it in the macOS Keychain after Anthropic accepts it, reads it once at launch and keeps it in memory. Only Talky can read it there without asking you.

Most people don't need this, so leave it empty: you need only an Anthropic API key. A proxy is a server that some companies run, so that requests to Claude go through their own system. You can't set one up in Talky. If your company gives you a proxy for the Claude API with its own key, enter its address in Settings under Claude, Proxy address, and click Save (Return and Test Key save it too). Talky then tests the key and sends every pipe to that address instead of `https://api.anthropic.com`, and saves the address as `llm.proxyAddress` in `config.json`. Pick a model the proxy serves. Leave the field empty to use Anthropic.

### Build from source

Requirements: macOS 14 or later, Xcode command line tools (`xcode-select --install`). The app icon needs Xcode 26 or later; without it, `build-app.sh` builds Talky with no icon.

```bash
# Build, copy to /Applications, launch
scripts/install.sh
```

SwiftPM downloads the prebuilt whisper.cpp framework on the first build, and `build-app.sh` copies it into the app. `build-app.sh` also compiles the app icon, `Resources/AppIcon.icon`, with `actool`. It is an Icon Composer document: open it in Icon Composer (it comes with Xcode) to change it.

Add the Anthropic key in Settings after the first launch. To just build without installing: `scripts/build-app.sh` produces `build/Talky.app`. Source builds have no auto-updates unless you set `TALKY_FEED_URL`.

### Uninstall

Settings, then Uninstall Talky. It turns off launch at login, resets Talky's entries in the Privacy & Security lists, deletes its logs and caches, moves the app to the Trash and quits. A checkbox, on by default, also deletes `~/.config/talky` with your settings, pipes, saved dictations and keys.

If the app won't open, `scripts/uninstall.sh` does the same from the terminal (`--keep-settings` keeps `~/.config/talky`).

## Permissions

The setup window asks for these one at a time. If you skip one, Settings lists whatever is still missing, with an Allow button that jumps to the right pane in System Settings.

| Permission | Where | Why |
| --- | --- | --- |
| Accessibility | Privacy & Security, Accessibility | Required for the global hotkey (an active event tap, so Input Monitoring isn't needed), for pasting with a simulated Cmd-V, and for reading the selected text. |
| Microphone | Privacy & Security, Microphone | Recording. |

After granting Accessibility you don't need to relaunch. Talky retries every two seconds and the menu bar icon changes from a crossed-out mic to a waveform once the hotkey is live.

Two system settings get in the way of the `fn` key:

- System Settings, Keyboard, "Press 🌐 key to": set it to **Do Nothing**. Otherwise every tap also opens the emoji picker or switches input source.
- System Settings, Keyboard, Dictation: turn off Apple's dictation shortcut if it's bound to `fn`.

### Rebuilds and lost permissions

macOS ties permission grants to the code signature. An ad hoc signature changes on every build, so after a rebuild Talky stays on in the lists but doesn't work. Remove it with the minus button and add it again.

`build-app.sh` signs with a `Talky Dev` or `Apple Development` certificate from your Keychain if it finds one, and grants then survive rebuilds. Without one it signs ad hoc. To make a certificate:

1. Open Keychain Access, then Keychain Access menu, Certificate Assistant, Create a Certificate.
2. Name it `Talky Dev`, identity type Self Signed Root, certificate type Code Signing.
3. Build with `scripts/install.sh`.

To sign with a different identity, set `TALKY_SIGN_IDENTITY`.

## Configuration

Everything except the Anthropic API key lives in `~/.config/talky/`. The key is in the macOS Keychain, under "Talky: Anthropic API key". Talky 0.8 and earlier kept the key and the proxy address in `~/.config/talky/.env`. The first launch of a newer version moves them out, and deletes the file when nothing else is in it. If the file is a symlink, Talky copies from it and leaves it as it is.

```
config.json     settings, including hotkeys (created with defaults on first launch)
pipes.json      your pipes, which one is the default, and where Raw sits in the order
snippets.json   the text of each dictation (newest 200)
snippets/       the recordings, as wav files
models/         the Whisper speech model (Talky downloads it)
```

Talky watches the folder, so saving `config.json`, `pipes.json` or `snippets.json` in an editor applies immediately. If a file has a JSON error, Talky keeps the last good copy and shows the error in the menu. Missing keys in `config.json` fall back to defaults, so a file with only `{"hotkey": "right_command"}` is valid.

```jsonc
{
  "enabled": true,
  "hotkey": "fn",                     // hold to talk, double-tap for hands-free. "" turns it off
  "transformHotkey": "right_option",  // tap with text selected. "" turns it off
  "handsFreeHotkey": "right_command", // tap to start hands-free, tap again to stop. "" turns it off
  "savedDictationsHotkey": "right_control", // tap to open Saved dictations. "" turns it off
  "nextPipeHotkey": "left_control",   // tap while recording to select the next pipe. "" turns it off
  "pasteLastHotkey": "left_option",   // tap to paste the last dictation as Raw, with no pipe. "" turns it off
  "showPipesInPill": true,
  "transcription": {
    "model": "large-v3-turbo-q5_0",   // any whisper.cpp model name, or /abs/path/model.bin
    "language": "auto",               // or "en", "he", "de", ...
    "vocabulary": ""                  // names and jargon to bias spelling, e.g. "Collibra, Kubernetes"
  },
  "llm": {
    "enabled": true,                  // false: always paste the raw transcript
    "model": "claude-haiku-4-5-20251001",
    "effort": "low",
    "timeoutSeconds": 30,
    "proxyAddress": ""                // a company proxy of the Claude API. "" means Anthropic
  },
  "clipboard": {
    "copyResult": "always",           // "always": the result stays on the clipboard. "whenNotPasted": put back
                                      // what you had when an app took the paste, keep the result otherwise
    "restoreDelayMs": 500
  },
  "handsFree": {
    "maxSeconds": 300,                // a forgotten session stops and transcribes after this
    "doubleTapWindowMs": 400
  }
}
```

### Hotkey names

The easiest way to change a hotkey is in Settings, General. Click the Dictate, Hands-free, Next pipe, Paste last as Raw, Saved dictations or Transform selected text field and press the new keys: tap one modifier key by itself (`fn`, right `⌥`), or press a key with `⌃`, `⌥` or `⌘` (`⌃⌥Space`). Esc cancels. The menu beside each field has suggestions, and None. Talky refuses a plain key or a `⇧`-only chord, because that key would stop typing in every app, and it refuses a key that another hotkey already uses. Click X on a field, or choose None, to turn that shortcut off. You can set one again later. An empty string in `config.json` does the same.

In `config.json`, a hotkey is either a single modifier or a chord.

- Single modifiers: `fn`, `right_option`, `left_option`, `right_command`, `left_command`, `right_control`, `left_control`, `right_shift`, `left_shift`. The left and right versions are told apart.
- Chords: modifiers `cmd`, `ctrl`, `opt`, `shift` joined with `+` and a key: `ctrl+opt+space`, `cmd+shift+d`, `f13`. Talky swallows chord hotkeys so they don't type anything.

The transform and hands-free hotkeys fire on a clean tap only. Holding right `⌥` to type `ø` or `™` won't open the picker, and right `⌘` still works for shortcuts like `⌘C`. A chord fires when its key comes up.

### Speech model

Talky runs whisper.cpp inside the app, on the GPU through Metal. The model loads once and stays in memory, so a dictation costs only the inference time.

The default is `large-v3-turbo-q5_0`, Whisper large-v3 turbo quantized to 574 MB. To use another model, set `transcription.model` to its whisper.cpp name (`small`, `medium`, `small.en`, ...). Talky shows it as missing in Settings and downloads it from the whisper.cpp model repository on Hugging Face. An absolute path to a ggml file also works and is never downloaded.

### LLM model

Pipes run on `claude-haiku-4-5-20251001`, chosen in Settings, then Claude. Every dictation waits on this call: Haiku takes about 0.7 s for a sentence, Opus 5.5 about 3 s. Sonnet and Opus give better rewrites for the Formal and Bullets pipes, but cleanup doesn't need them.

The Model menu shows only the Claude models that your key can use. Talky asks Anthropic, or your proxy, for its list (`GET /v1/models`) when Settings opens and after a key test passes, and shows the two newest versions of Haiku, Sonnet and Opus from it. Without a list, the menu shows Haiku 5.5, Haiku 4.5, Sonnet 5.5 and Opus 5.5. When the saved model is not in the list, Settings shows an orange warning: every pipe would fail, and Talky would paste what you said.

## Pipes

A pipe is a named prompt that transforms text. Talky ships with three:

- **Clean**, the default for dictation. Removes filler words and false starts, fixes punctuation, keeps your wording. Full sentences get sentence case, and short chat-style fragments stay lowercase without a trailing period.
- **Formal.** Work-email prose.
- **Agent instruction.** Turns what you said into a clear instruction for an AI assistant, with short sections (Goal, Context, Requirements, Expected output) when the request needs them.

Settings, then Pipes is the one place to edit and test them. Each pipe is a card: its name and prompt on the left, and on the right its output for the test text at the top of the screen. Press Run all pipes (⌘↩) and every pipe runs at once, with its latency shown on the card. Change a prompt and the card flags the old output as stale until you run again. The same screen adds, deletes, reorders (order sets the number key) and picks the default. Raw is in the list too, in its place in the order. It has nothing to edit, but you can move it, for example to the top so that it is `1`, and you can make it the default, which turns cleanup off unless you pick a pipe in the pill. With no pipes, Raw is the only row. `pipes.json` keeps its place as `rawIndex` (absent means last).

Every pipe runs inside a fixed wrapper prompt that tells Claude to return only the transformed text and to treat the input as material, not as instructions. Dictating "can you write me a poem" pastes that sentence, cleaned up, instead of a poem.

## Troubleshooting

- **Nothing happens when I hold fn.** Check the menu bar icon. A crossed-out mic means Accessibility is missing or Talky is turned off. Also check the 🌐 key setting above.
- **"Talky needs its speech model first".** The model isn't downloaded yet. Download it in Settings, General, Speech model, or from the menu bar.
- **"Talky needs microphone access".** You answered Don't Allow when macOS asked. Turn Talky on in System Settings, Privacy & Security, Microphone. Settings, General has a button that opens it.
- **The Anthropic key test fails.** "Anthropic didn't accept this key" means the key is wrong or revoked, and Talky doesn't save it. Copy it again from the Anthropic Console. If Talky can't reach Anthropic, it saves the key anyway, and you can test it again later.
- **Hotkey dead in password fields.** Expected. macOS secure input blocks all event taps while a password field has focus.
- **"Didn't catch any speech".** The recording was under 0.3 s or nearly silent. Check the input device in System Settings, Sound.
- **Text doesn't paste in one app.** A few apps ignore synthetic Cmd-V. With Copy to clipboard set to Always (the default), the text is still on the clipboard, so paste it by hand. With Only if not pasted, copy it from Saved dictations.
- **Transform picker says "Select some text first".** Talky reads the selection through Accessibility and falls back to a synthetic Cmd-C for apps that don't expose it. Some apps support neither.
- **Hotkey stopped working after a rebuild.** See "Rebuilds and lost permissions".

## Development

```bash
swift build          # debug build
swift test           # unit tests: hotkey parsing and recording, config merging, the key store and the move from .env, transcript cleanup
scripts/build-app.sh # release .app bundle
```

The `Makefile` wraps these: `make run`, `make build`, `make test`, `make install` and `make dry-run`.

The app needs to run from a bundle (`build/Talky.app`) because the microphone prompt requires the usage string in Info.plist. Set `TALKY_CONFIG_DIR=/tmp/talky-test` to point it at a scratch config folder.

Layout:

```
Sources/TalkyCore/
  Controller.swift     state machine: hold, double-tap, hands-free, Esc, picker
  Hotkeys.swift        hotkey parsing and the CGEventTap
  Audio.swift          mic capture at 16 kHz mono
  Transcription.swift  whisper.cpp in-process, speech model download
  LLM.swift            Claude Messages API
  ModelList.swift      the models a key can use, and the Model menu
  TextIO.swift         paste, clipboard snapshot/restore, selected text, permissions
  Pill.swift           floating pill, pipe chips, transform picker
  Settings.swift       settings window: General, and Pipes (edit and test together)
  PipeWriter.swift     Describe a pipe: Claude writes four versions to compare
  HotkeyField.swift    the Settings field that records a new hotkey
  Onboarding.swift     first-run window: speech model, permissions, pipes, a try
  Distribution.swift   Sparkle updater, uninstall
  AppDelegate.swift    menu bar, wiring, config file watcher
Resources/
  AppIcon.icon         the app icon (Icon Composer): the field, and the mark's three bars in glass
```

## Releasing

Cut a release from a clean `main`. Bump `CFBundleShortVersionString` in `Resources/Info.plist`, leave that change uncommitted, and run `scripts/release.sh`. The checklist in `.claude/skills/release/SKILL.md` is the same work.

`scripts/release.sh` runs the tests, bumps the build number, builds a universal app signed with your Developer ID, notarizes it, and writes three files into `web/`: the Sparkle update zip, `appcast.xml` and `Talky-latest.dmg`. Then it commits both version numbers, pushes, waits until the site serves the new appcast, checks that the served zip has the length the appcast names, and creates a GitHub release.

`scripts/release.sh --dry-run` does the build, signing and notarization into `dist/web-preview/` and stops there. It commits and publishes nothing, and puts the build number back.

`web/` is the website. The Vercel project `usetalky` serves it at https://usetalky.vercel.app, with root directory `web/`. `scripts/release.sh` uses that address as `TALKY_SITE`. A push to `main` updates the site. The setup steps (certificate, notary profile, Sparkle key) are at the top of the script. Keep this address and the Sparkle key. Every installed copy reads its feed URL and public key from its own Info.plist, so a change to either one stops updates for those copies. The GitHub release is an archive. Installed copies check the website.

## Contributing

Open an issue or a pull request. `swift test` runs the tests. `scripts/build-app.sh` builds the app. Do not put an API key in an issue.

## License

Talky is released under the MIT License. See [LICENSE](LICENSE).

The speech engine is [whisper.cpp](https://github.com/ggml-org/whisper.cpp), under the MIT License. Updates use [Sparkle](https://github.com/sparkle-project/Sparkle), under the MIT License. Those projects keep their own copyrights.

