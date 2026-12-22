<div align="center">
  <img src="Resources/Brand/Porcelain.png" alt="Blue line engraving of clouds and flowing ribbons" width="760" />
  <h1>Mindsurf</h1>
  <p>Talk to your Mac and it does the work: opens things, clicks, types, scrolls and answers questions about your screen.</p>
</div>

<div align="center">
  <a href="https://github.com/luizsdev/mindsurf/releases/latest/download/mindsurf.mp4"><img src="docs/demo.jpg" alt="Mindsurf drawing a cat in Excalidraw after hearing: Can you draw a cat?" width="760" /></a>
  <p><a href="https://github.com/luizsdev/mindsurf/releases/latest/download/mindsurf.mp4">Watch the 25-second video</a>. The app draws at real speed. The wait while the model thinks is cut.</p>
</div>

Mindsurf is a free, open-source voice assistant for macOS. Speech is recognized on your Mac. Simple commands run right away without an AI model. Everything else goes to a cloud model you choose, with your own API key or your ChatGPT plan.

It is an early project. It can misunderstand you or click the wrong thing, so keep an eye on it.

## What you can say

- "Open YouTube." "New tab." "Scroll down." "Turn the volume up."
- "Open Notes and make a new note."
- "What is this?" or "Summarize this page."
- "Circle the export button."
- "Open Excalidraw and draw a cat."
- "Close all the other tabs." It asks before closing more than one.
- "Show numbers", then "click 3".
- "Undo that." "Stop."

## Controls

| Do this | To |
| --- | --- |
| Click **Start Live** | Talk hands-free until you end Live or say "stop listening" |
| Hold **Right Option** | Talk once, release to send |
| **Option + Space** | Type a command |
| **Option + Esc**, or **Esc** twice | Stop everything |

## Install

You need an Apple Silicon Mac with macOS 14 or later.

1. Download the DMG from the [latest release](https://github.com/luizsdev/mindsurf/releases/latest) and drag **Mindsurf** into **Applications**.
2. Open it. macOS will block it, because the app is signed with a self-made certificate and has not been checked (notarized) by Apple.
3. Go to **System Settings > Privacy & Security**, scroll down to **Security**, click **Open Anyway** and enter your password. The button only appears for about an hour after you try to open the app.
4. Follow the setup. Pick a model and allow the permissions below.

Only do this if you trust this project. You can also [build it yourself](#build-from-source).

**Recommended:** download a Parakeet voice pack (about 630 MB) in Settings for more accurate speech recognition. **Multilingual (Ultra)** also helps Live recognize the names of your apps and common sites.

## Permissions

| Permission | Why |
| --- | --- |
| Microphone | To hear you |
| Accessibility | To click, type and scroll for you, and to read the names of controls |
| Screen Recording | To see the screen when a request needs it |
| Input Monitoring | For the push-to-talk key and double Esc |
| Speech Recognition | Only if you choose Apple Speech |

macOS may also ask before Mindsurf controls another app.

## Models

Choose one in Settings:

- **Anthropic**, the default, with Claude Haiku 5.5
- **OpenAI**
- **Gemini**
- **OpenRouter**
- **ChatGPT**, which uses your plan through the [Codex CLI](https://github.com/openai/codex) installed on your Mac
- Your own OpenAI-compatible server, such as Ollama or LM Studio (experimental)

Providers may charge you for use.

## Privacy

**Stays on your Mac**
- Your voice, with the default speech settings. The bundled Earlybird model writes the words as you speak and Parakeet, if downloaded, corrects them.
- Your API keys, in the macOS Keychain.
- A log in `~/Library/Logs/Mindsurf`. It includes the text of what you said. You can clear it in Settings.

**Goes to the model provider you chose**
- The text of your request and the recent conversation.
- Usually a screenshot, plus the names of apps, windows, tabs and controls on screen.
- Your personal instructions file, if you wrote one.

In Live, a request can be sent during a short pause, before you finish the sentence. Live tries to ignore talk meant for other people, but some of it may be sent too.

**Goes elsewhere only if you turn it on**
- Audio, to OpenAI or Groq if you pick cloud speech recognition, or to Google if you use Gemini Live.
- What you say and what is on screen, to the optional Gemini or Jev helpers if you add a key for them.
- Voice packs are downloaded from Hugging Face when you ask for them.

Privacy Shield is on by default. It hides password managers and other apps you list, and masks keys, card numbers and password fields before a screenshot is sent. It can miss things, so close anything truly sensitive.

Mindsurf has no server or account of its own.

## Safety

By default Mindsurf asks before actions it recognizes as risky, such as sending, deleting or running commands that change things. Moving the mouse while it is clicking gives you back control. See [SECURITY.md](SECURITY.md).

## Speed

On one M4 Pro with 24 GB, over 16 real voice requests, the median time from the end of speech to the first action was about 1.5 seconds when the cloud model was needed. Opening a new tab or YouTube took about 0.5 seconds without it. This is a small sample. Your Mac, network and model will change it.

## Build from source

You need Swift 6.2 or later and the macOS 26 SDK or later.

```zsh
./scripts/swiftpm.sh test
MINDSURF_OUTPUT_DIR="$PWD/build/mine" MINDSURF_SIGN_IDENTITY=- ./scripts/build_app.sh
open build/mine/Mindsurf.app
```

`-` signs the app without a certificate, so macOS may ask for permissions again after each build. `./scripts/make_signing_cert.sh` creates one that avoids this.

## Licence and credits

Mindsurf is released under the [MIT licence](LICENSE). It is based on [Benson](https://github.com/kenveroworks/benson) and adapts parts of [Freefall](https://github.com/walidboulanouar/freefall) and [OpenSky](https://github.com/saadkamal/opensky). It uses [FluidAudio](https://github.com/FluidInference/FluidAudio) and Earlybird. Full notices are in [Notices](Notices) and [Resources/LICENSES](Resources/LICENSES).
