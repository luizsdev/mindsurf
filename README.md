<div align="center">
  <img src="docs/hero-banner.png" alt="Mindsurf — Open-source macOS voice & desktop agent" width="760" />

  <br /><br />

  <p>
    <img src="https://img.shields.io/badge/release-v0.2.0-2563eb?style=flat-square" alt="Release v0.2.0" />
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20Apple%20Silicon-2563eb?style=flat-square" alt="Platform macOS 14+ Apple Silicon" />
    <img src="https://img.shields.io/badge/Swift-6.2-f05138?style=flat-square" alt="Swift 6.2" />
    <img src="https://img.shields.io/badge/local%20routing-~100%20ms-16a34a?style=flat-square" alt="Local routing ~100 ms" />
    <img src="https://img.shields.io/badge/models-Local%20%2B%20Cloud%20AI-2563eb?style=flat-square" alt="Local + Cloud AI" />
    <img src="https://img.shields.io/badge/license-MIT-4b5563?style=flat-square" alt="License MIT" />
  </p>

  <h3><strong>Open-source macOS alternative to OpenAI Skydive. Possibly the fastest one out there.</strong></h3>
  <p>
    ~100 ms local routing, on-device speech recognition, pre-click verification, and numbered overlays.<br />
    Built for both fast local models and cloud AI (Claude, OpenAI, Gemini, OpenRouter, or your ChatGPT plan).
  </p>
</div>

---

## Why Unified Memory Changes the Game

One finding stood out while benchmarking Mindsurf on an **Apple M4 Pro (24 GB unified memory)**: **once your Mac has enough RAM to keep a small quantized vision-language model resident alongside your apps, desktop voice control feels completely different.**

Speech recognition is no longer the bottleneck (`Parakeet v2` warms at **37–39 ms**). The real lag in desktop agents is the **2.5–4.0 s cloud round-trip** on every simple command. Pairing Mindsurf's native local fast paths with a lightweight **Qwen3-VL-4B** (`Q4_K_M` + `mmproj-F16`, **~3.34 GB on disk**) running on local Metal `llama-server` cuts everyday routing down to **~107 ms** — and handles simple visual clicks, circles, and lookups locally before ever touching the cloud.

| Path | Measured Latency (M4 Pro, 24 GB) | What It Handles |
| --- | ---: | --- |
| **Local deterministic commands** | **~0.4 s** end-to-end | Open/quit apps, tab switching, folders, scrolling, volume, numbered controls |
| **Local router (`Qwen3-VL-4B`, text)** | **107 ms** p50 (`166 ms` max) | Natural EN/PT commands, self-corrections (*"Open Word, no, Excel"*), window tiling, quick math |
| **Local vision (`Qwen3-VL-4B` + `mmproj`)** | **1.03 s** first encode / **300 ms** follow-up | Simple visual `click`, `circle`, and on-screen checks (1024 px masked screenshot) |
| **Cloud models** (`Haiku 5.5`, `Gemini`, `GPT-6 Luna`, `Codex`) | **2.5–4.0 s** first token | Multi-step workflows, browsing/research, dense reading, ambiguous tasks |

**Memory guide:**
- **8–16 GB Macs:** Skip the local VLM and run **cloud-first** — cloud performance with `Haiku 5.5`, `Gemini`, `GPT-6 Luna`, or your `ChatGPT` plan (via Codex) is genuinely great, and Mindsurf's zero-LLM local shortcuts still feel instant.
- **24 GB Macs (tested sweet spot):** Keep **`Qwen3-VL-4B` (~3.3 GB)** resident comfortably alongside Chrome and your editor for sub-150 ms routing and fast local vision, escalating only hard tasks to the cloud.
- **36–128 GB Macs (Billionaire?!) :** Room for larger local MoE models (e.g. `Qwen3-30B-A3B`) to push local accuracy even closer to cloud frontier models.

> Cloud models remain first-class in Mindsurf. The local router only handles confident, low-risk commands — negations, risky actions, and complex multi-step work always escalate cleanly to your chosen cloud model.

---

## Features

- **Native macOS Voice Pipeline:** Bundled **Earlybird** recognizer with optional **Parakeet v2** refinement on-device, smart incomplete-sentence pause protection (*"close all tabs except…"* waits, complete questions commit fast), persistent Live listening, and push-to-talk.
- **Pre-Click Verification (`clickProof`):** Re-checks the exact Accessibility element, owning window, PID, frontmost app, role, title, and frame right before every click — refusing stale targets and telling the model to re-inspect if something moved.
- **Numbered Control Overlays:** Say `"show numbers"` / `"mostrar números"` to place up to 48 non-overlapping badges on screen, then `"click 3"` (still verified through `SafetyGate` and `clickProof`).
- **Pre-Typing Focus Guard & Toggle Feedback:** Blocks typing if Secure Input is active, the frontmost app is protected, or the active window drifted unexpectedly mid-batch. `AXPress` reports updated toggle/tab/menu states.
- **Zero-LLM Everyday Shortcuts (EN & PT):** Instant local handling for tabs (`tab 1–9`, `first/last tab`), safe folders (`Downloads`, `Desktop`, `Documents`, `Applications`), `address bar`, `find on page`, `bold`/`italic`/`underline`, volume, media, scrolling follow-ups, closing apps, and `"close all tabs except this one"`.
- **Native Window Arrangement:** `"window left"`, `"window right"`, maximize, and minimize via macOS Accessibility (also triggered naturally via the local router, e.g. *"Coloca essa janela na esquerda"* in **70 ms**).
- **Persistent Vision OCR & Privacy Shield:** Reuses warm `VNSequenceRequestHandler` lanes (`fast` and `accurate`) to mask secrets, keys, cards, and password fields locally before screenshots leave the Mac.
- **Conversational Bypass:** Skips screenshot capture and OCR on pure general questions and verbal follow-ups, cutting both latency and image tokens.
- **Clean, Clutter-Free Settings:** Stripped down to essentials (**Home**, **Model**, **Settings**) plus 4 focused **Advanced** groups, **API key auto-detection** by prefix (`sk-ant-`, `sk-or-`, `AIza`/`AQ.`, `sk-proj-`), and **macOS shortcut conflict detection** (`com.apple.symbolichotkeys`).
- **Opt-In Gemini Live Visual Updates:** Off by default under **Voice + actions**. Shares only the active focused window (with Privacy Shield enforced), re-verifies window identity after capture, and deduplicates repeated frames.

---

## Controls

| Control | Action |
| --- | --- |
| **Right Option** (hold) | Push-to-talk — speak and release to submit |
| **Start Live** / **End Live** | Persistent hands-free listening without a wake word |
| **Option + Space** | Open command bar to type, steer an active job, or toggle Live |
| **Option + Escape** or **Esc × 2** | Emergency stop — cancels active work and clears overlays |
| **“Stop” / “Stop listening”** | Interrupt work and end voice input |

[Settings preview](docs/settings.png) · [Controls & icon notes](docs/controls-review.md) · [Design system](docs/design-system.md)

---

## Supported Providers

Choose one provider in **Model** (keys are stored in the macOS Keychain under `app.mindsurf.mac.byok`):

- **Anthropic** (`Claude Haiku 5.5` default)
- **OpenAI** (`GPT-6 Luna` API key)
- **ChatGPT Plan** (via local `codex` CLI app server)
- **Gemini** (`Gemini Helium` + optional opt-in **Gemini Live** voice/actions)
- **OpenRouter** (searchable model picker)
- **Local Fast Router** (`Qwen3-VL-4B-Instruct` or `Qwen3-4B-Instruct-2507` on bundled Metal `llama-server`)

To enable the local router, place the GGUF weights in `~/Library/Application Support/Mindsurf/Swooplet/` (`Qwen3-VL-4B-Instruct-Q4_K_M.gguf` + `mmproj-F16.gguf`) and toggle **`Local Fast Router (Qwen3-VL 4B)`** on the **Model** tab.

---

## Build & Install

### Download (DMG)

Download `Mindsurf-0.2.0-arm64.dmg` from the [latest release](https://github.com/luizsdev/mindsurf/releases/latest) and drag **Mindsurf** into **Applications**.

> The prebuilt app is ad-hoc signed (not notarized). On first launch, macOS may block it. If so, run `xattr -cr /Applications/Mindsurf.app` or allow it under **System Settings → Privacy & Security → Open Anyway**.

### Build from Source

Requires **Apple Silicon**, **macOS 14+**, **Swift 6.2+**, and **macOS SDK 26+**. No Python runtime is required.

```zsh
# Run Swift Testing checks
./scripts/swiftpm.sh test

# Build a release app bundle in a fresh directory
MINDSURF_OUTPUT_DIR="$PWD/build/0.2.0" MINDSURF_SIGN_IDENTITY=- ./scripts/build_app.sh

# Measure Live endpointing & Parakeet latency
./scripts/bench_live.sh

# Optional: install to ~/Applications/Mindsurf.app preserving your local signing identity
./scripts/install_local.sh build/0.2.0/Mindsurf.app
```

> Local builds keep your permissions stable when signed with the same certificate. Using full Xcode runs the inherited XCTest suite alongside the Swift Testing checks.

---

## Privacy & Security

- Microphone, Accessibility, and Screen Recording require explicit macOS approval.
- The local speech loop never streams continuous desktop video or mic audio to remote models.
- **Privacy Shield** masks detected secrets locally and skips blocked apps.
- Every action — local, Gemini Live, or cloud — flows through the same `SafetyGate`, confirmation prompts, and `clickProof` checks.

---

## Credits & License

Mindsurf is **MIT licensed** ([LICENSE](LICENSE)).

Built on and inspired by great open-source work (see [Notices/Origins.txt](Notices/Origins.txt)):
- [Benson](LICENSE) (MIT) — native app foundation, speech pipeline, and desktop tools
- [Freefall](Notices/Freefall-MIT.txt) (MIT) — early transcription guard, browser command grammar, and Codex transport
- [OpenSky](Notices/OpenSky-MIT.txt) (MIT) — targeting verification, speech endpointing, OCR workers, live frames, local commands, conversational bypass, numbered controls, key auto-detection, and hotkey conflict checks
- [Nosedive](https://github.com/stepupgaming/nosedive) (MIT) — 1-line local action DSL, self-correction rules, fuzzy control matching, and window arrangement concept
- [FluidAudio](Package.resolved) — on-device ASR & VAD · Optional local weights: `Qwen3-VL-4B-Instruct` & `Qwen3-4B-Instruct-2507` (Apache 2.0)
