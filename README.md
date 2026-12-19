# Mollus

A native Swift menu-bar assistant for Apple Silicon Macs running macOS 14 or newer. Benson supplies the app, speech pipeline and desktop tools. Mollus adds persistent Live listening, shorter pauses for selected commands and Swift adaptations from Freefall.

![Native command bar and Live indicator](docs/controls.png)

## Try it

Open the app, complete the permission prompts, then press **Option + Space** and select **Live**. Say “open Notes”, wait at least a minute, then say “what time is it?” The blue Live indicator means follow-ups do not need the wake phrase. For browser shortcuts, try “find on this page” in Safari. For a task like summarizing a window, choose Codex, an API provider or a local model.

| Control | Effect |
| --- | --- |
| Live in the command bar or menu | Start hands-free follow-ups without the normal idle timeout. |
| End Live or click the small idle Live indicator | Return to wake-word listening. An already dispatched task can continue. |
| Microphone in the command bar while Live is on | Mute and end Live. Click the crossed-out microphone to enable wake-word listening again. |
| Listening in the menu | Master microphone switch. The setting survives relaunch. |
| Stop button, Option + Escape, double Escape or spoken “stop” | Interrupt work. Live stays available. |
| “Go to sleep” | Cancel work and return to wake-word listening. |
| Option + Space | Type a request or steer an active task. |

A normal “Mollus” or “Hey Mollus” wake opens a timed follow-up window. The default is one minute, shorter under power or thermal constraints. Locking the display or restarting the app ends Live. An input device change can end it too. Speaker playback, optional Voice ID and the side-conversation filter can suppress follow-ups. Use the wake phrase or the keyboard when that happens.

## Use your ChatGPT plan

In the menu bar open **Model → Codex → Use ChatGPT plan**. The same option is under **Connect a model** during setup. If you use a custom endpoint, select **Use Cloud** first to show the provider picker. Mollus checks the Codex CLI on this Mac. If it asks you to sign in, run `codex login` in Terminal and choose ChatGPT. Codex handles the account credentials. Mollus stores a local permission flag.

Choosing Codex uses the CLI's default model and counts against your plan. Requests can send commands, app context and screenshots to OpenAI. Speech recognition is a separate choice under **Voice**. The Codex planner receives one batch proposal per turn through the [Codex app server](https://developers.openai.com/codex/app-server/). Mollus checks and executes actions through its native controls. The app does not send partial transcripts for speculative Codex plans or fall back to another provider when sign-in fails. A multi-step task may require several turns.

**Disconnect** disables the provider in Mollus and leaves the CLI signed in. The CLI must be in a supported location such as /opt/homebrew/bin, /usr/local/bin or ~/.local/bin. The integration was tested with CLI 0.179.0. If isolation checks fail, update Codex and review your MCP configuration.

## What runs where

* The bundled Earlybird recognizer runs locally. The optional Parakeet pack can refine uncertain words. Cloud transcription and optional Gemini voice triage can send audio to their providers.
* Live uses the native speech loop and Benson's local screen buffer. It keeps context available while you speak. It does not stream the whole desktop and microphone continuously to a remote model. Requests can send text, screenshots and app context to your chosen provider. Review Privacy Shield, excluded apps and model settings before working with sensitive material.
* Microphone, Accessibility and Screen Recording require your macOS approval. API keys use the app.mollus.mac.byok Keychain service. Local files live under ~/Library/Application Support/Mollus and ~/Library/Logs/Mollus. The activity log can contain command and reply text.
* Live remains opt-in. A named stop or wake phrase can interrupt spoken feedback when echo cancellation is active. Freefall's remote duplex sessions, Python service and cross-platform clients are outside this native implementation.

## Build and verify

Use Swift 6.2 or newer with macOS SDK 26 or newer. SwiftPM fetches FluidAudio at the revision in Package.resolved. No Python service is required. The optional benchmark scripts use Python 3.

```zsh
./scripts/swiftpm.sh test
MOLLUS_SIGN_IDENTITY=- ./scripts/build_app.sh
open build/0.1.3/Mollus.app
```

The packaging script prints the exact path and uses a fresh subdirectory for repeated builds so it never overwrites a running copy. Quit the previous copy before opening a different one. The local ad-hoc build is not notarized. Changing copies or signatures can require reauthorizing permissions. Use a consistent signing identity for development if you have one. This fork does not check Benson for updates.

Full Xcode runs the inherited XCTest suite and Mollus Swift Testing suite. The standalone Command Line Tools wrapper runs only Swift Testing when XCTest is absent. The wrapper uses SwiftPM's native backend and the installed 26 SDK on this Mac because the CLT 27.3 SDK is missing the SwiftUI State macro plugin. The native backend is deprecated. A future toolchain may require updating the wrapper.

See [performance and testing](docs/performance.md) and [origins](Notices/Origins.txt). Both [Benson](LICENSE) and [Freefall](Notices/Freefall-MIT.txt) are MIT licensed. Their notices are packaged with the other dependency notices. The original app icon is retained from Benson.
