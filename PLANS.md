# Current direction

Explicit Live and push-to-talk only, with typed input. Use the native mint cloud and the compact green controls in docs/controls-review.md. Measure speech changes with scripts/bench_live.sh.

## Original plan through 0.1.3


Build on Benson 9d8bb4e. Port Freefall 67d3757 ideas into native Swift. Keep the two checkouts untouched. Use the existing compact HUD and pointer, SF Symbols, white labels on black, blue waveform accents and 28 pt controls. See docs/controls.html.

1. Build the baseline. Isolate app identity, local data, wake phrase, release packaging and licensing. Check Swift tests and the shared voice corpus.
2. Add explicit Live sessions. Keep Benson's normal timeout outside Live. Keep stop, sleep, mute, lock, safety checks and user takeover distinct. Test lifecycle and inspect the native controls.
3. Adapt Freefall's early transcription invalidation and instant command handling. Measure local speech routing with identical workloads. Preserve prompt and confirmation boundaries.
4. Run available tests, voice replay and a signed release build. Document the measured results, limitations and usage.
5. Port Freefall’s Codex account provider. Verify the local handshake separately from model inference. Keep account use opt-in.
6. Group settings by task, simplify setup and animate the Live handoff. Check the SwiftUI frames and reduce motion behavior.

Assumptions based on the request and both repos

* Apple Silicon macOS. Live means continuous local listening with screen context and mid-task steering. No always-on raw cloud A/V stream by default.
* Retain Benson's provider choices and per-task screenshot policy. No Python daemon or extra model download required for the core loop.

## Local verification

The native render and comparison are in docs/controls.png and docs/controls-review.md. Reproducible checks and limits are in docs/performance.md. An initial test copy stays at build/Mindsurf.app. Subsequent builds use separate output directories so testers can keep using an earlier copy. The standalone CLT test path runs Swift Testing. Full XCTest coverage requires Xcode.
