<div align="center">
  <img src="docs/icon.png" alt="Mindsurf icon: a cloud with a ring of water" width="150" />
  <h1>Mindsurf</h1>
  <h3>Siri had 15 years. Try this instead.</h3>
  <p>A voice agent that actually uses your Mac. Free, open source, native Swift.</p>
  <p>
    <a href="https://github.com/luizsdev/mindsurf/releases/latest"><img src="https://img.shields.io/github/v/release/luizsdev/mindsurf?style=for-the-badge&label=Download&color=073CF2&labelColor=091849" alt="Download the latest release" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-073CF2?style=for-the-badge&labelColor=091849" alt="macOS 14 or later, Apple Silicon" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-073CF2?style=for-the-badge&labelColor=091849" alt="MIT license" /></a>
  </p>
  <br />
  <img src="docs/demo.webp" alt="Four spoken requests: open Reddit, done in 0.46 seconds, go to the Mac apps subreddit, scroll down, and circle all the subreddit titles" width="820" />
  <p><sub>Real recording. Waits are cut. <a href="https://luizsdev.github.io/mindsurf/">Watch the video</a></sub></p>
</div>

Say "open YouTube" and it is done **0.4 seconds** after you stop talking.\*

It clicks. It types. It scrolls. It closes your tabs. It reads your screen and answers. It even draws, live, with your cursor.

- **Fast.** Simple commands never touch the cloud. No AI model, no round trip, no waiting.
- **No hour meter.** No subscription. Bring your own API key or your ChatGPT plan.
- **Your voice stays home.** Speech is recognized on your Mac by default.
- **Any brain.** Pick the model that does the thinking.
- **Yours.** 100% Swift, no Electron, MIT licensed. Read it, fork it, break it.

| | Mindsurf | OpenAI Skydive |
| --- | --- | --- |
| Price | Free. You pay your AI provider for what you use | From $100 a month (ChatGPT Pro) |
| Time | No limit from us | About 5 hours a week on that plan, and listening counts |
| macOS | 14 or later, Apple Silicon | 26 or later |
| Source code | Open | Closed |

<sub>\* One request on an M4 Pro, from the app's own log. Requests that need a model take longer: about 1.5 seconds to the first action with Claude Haiku. Skydive details as reported on December 21, 2026: [plans and hours](https://vanja.io/chatgpt-skydive/), [weekly limits](https://businessofgtm.com/articles/openai-skydive-weekly-hour-limits). We have not compared how well the two work.</sub>

It is early. It will get things wrong sometimes, so keep an eye on it, and [tell us where it breaks](https://github.com/luizsdev/mindsurf/issues).

## What you can say

- "Open YouTube." "New tab." "Scroll down." "Turn the volume up."
- "Open Notes and make a new note."
- "What is this?" or "Summarize this page."
- "Circle the export button."
- "Open Excalidraw and draw a cat."
- "Close all the other tabs." It asks before closing more than one.
- "Show numbers", then "click 3".
- "Scroll down a page", then "another page".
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

Mindsurf blocks known banking and password-manager destinations when it can check the URL. This doesn't cover every site or every browser redirect. When it detects protected video playback, it suspends screen capture to avoid interrupting the video.

Mindsurf has no server or account of its own.

## Safety

By default Mindsurf asks before actions it recognizes as risky, such as sending, deleting or running commands that change things. While Mindsurf is acting, move the mouse, click, scroll or type to pause. Click Resume or say “continue” or “pode continuar” to resume. Press Esc twice within a second to stop. See [SECURITY.md](SECURITY.md).

## Speed

On one M4 Pro with 24 GB, over 16 real voice requests, the median time from the end of speech to the first action was about 1.5 seconds when the cloud model was needed. Opening a new tab or YouTube took about 0.5 seconds without it. This is a small sample. Your Mac, network and model will change it.

## Build from source

You need Swift 6.2 or later and the macOS 26 SDK or later.

```zsh
./scripts/fast_test.sh --all
MINDSURF_OUTPUT_DIR="$PWD/build/mine" MINDSURF_SIGN_IDENTITY=- ./scripts/build_app.sh
open build/mine/Mindsurf.app
```

`-` signs the app without a certificate, so macOS may ask for permissions again after each build. `./scripts/make_signing_cert.sh` creates one that avoids this.

## Licence and credits

Named controls draw on [Skyfall](https://github.com/PycKamil/skyfall). Input takeover and double Escape draw on [openSkydive](https://github.com/ThinkFlowLab/openSkydive).

Mindsurf is released under the [MIT licence](LICENSE). It is based on [Benson](https://github.com/kenveroworks/benson) and adapts parts of [Freefall](https://github.com/walidboulanouar/freefall) and [OpenSky](https://github.com/saadkamal/opensky). It uses [FluidAudio](https://github.com/FluidInference/FluidAudio), [WindowDelta](https://github.com/luizsdev/WindowDelta), and Earlybird. Full notices are in [Notices](Notices) and [Resources/LICENSES](Resources/LICENSES).
