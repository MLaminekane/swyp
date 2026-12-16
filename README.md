# Swyp

[Français](README.fr.md)

[![Tests](https://github.com/MLaminekane/swyp/actions/workflows/tests.yml/badge.svg)](https://github.com/MLaminekane/swyp/actions/workflows/tests.yml)

iPhone and iPad keyboard in Swift 6 and SwiftUI (iOS 17+), in English, French and Spanish.

<p align="center">
  <img src="docs/typing.png" width="24%" alt="Typing with suggestions">
  <img src="docs/ai.png" width="24%" alt="AI actions">
  <img src="docs/editor.png" width="24%" alt="Code editor">
  <img src="docs/theme.png" width="24%" alt="Iris theme in dark mode">
</p>

- AZERTY, QWERTY or QWERTZ typing, swipe, suggestions and autocorrection, with no server
- Emoji, GIFs, snippets, clipboard history, trackpad on the space bar
- AI actions on text and code: Apple Intelligence, or Claude, OpenAI and DeepSeek with your own key
- Built-in code editor, themes, one-handed mode

## How it works

- **Swipe.** Each word has an ideal path through the centers of its keys. The finger's path is resampled to 32 points and compared with it, letters are aligned in order by dynamic programming, and the result is weighted by how likely the word is in context.
- **Prediction.** Word, bigram and trigram counts come from Tatoeba sentences and live in a read-only, memory-mapped SQLite file, because iOS gives a keyboard very little memory.
- **Touch.** A single UIKit multi-touch surface covers the SwiftUI keys. Each key responds over its whole cell, so there are no dead zones between keys.
- **AI.** Apple Intelligence and the external services share one streaming interface. Nothing is sent until you tap an action.

## Install on your iPhone

You need a Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Sign in with your Apple ID in Xcode › Settings › Apple Accounts. A free account is enough.
2. Connect the iPhone and turn on Settings › Privacy & Security › Developer Mode.
3. Run `./build.sh`.
4. On the iPhone, turn on **Swyp** and **Allow Full Access** in Settings › Swyp › Keyboards.
5. In a text field, hold 🌐 and choose **Swyp**.

With a free account, the app expires after 7 days (run `./build.sh` again), iCloud sync is disabled, and you have to trust the certificate in Settings › General › VPN & Device Management.

On first run, `build.sh` creates `Config/Local.xcconfig` with your team and a unique identifier. This file stays on your Mac.

## Develop

```bash
./build.sh check     # compile without signing
./build.sh test      # unit tests
./build.sh sim       # run the app in the simulator
./build.sh project   # generate Swyp.xcodeproj for Xcode
```

The Xcode project is generated: edit `project.yml`, not the `.xcodeproj`.

Strings are written in French in the code and translated into English and Spanish in `SharedKit/Localization/Localizable.xcstrings`. The app and keyboard follow the iPhone's language, unless another one is chosen in Layout › Menu Language.

| Folder | Contents |
|---|---|
| `KeyboardExtension/` | The keyboard |
| `KeyboardApp/` | The settings app |
| `SharedKit/` | The shared engine: layouts, prediction, swipe, AI, storage |
| `Tools/` | Scripts that generate the language models and emoji data |

## Data

Swyp has no server. Learned words, snippets and the clipboard stay on the device, unless you turn on iCloud sync, which leaves the clipboard out. API keys are stored in the Keychain. An external AI service only receives text when you run an action, and GIF search goes through KLIPY.

## License

Code under the [MIT](LICENSE) license. The language and emoji data have their own licenses: see [NOTICE.md](NOTICE.md).
