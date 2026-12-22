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

## Live latency, build 43

Goal: reduce time from speech end to a safe first action and bound wasted visual retries on macOS.
Keep confirmations, app exclusions, incomplete speech protection and sequential mutation checks.
Do not race paid providers, send additional screen data or force quit a running app.

1. Bound local speculation and bypass unsuitable requests. Check routing and cancellation.
2. Detect stalled actions early, reduce duplicate frames and batch safe native shortcuts.
   Check progress, retry and screenshot policies.
3. Shorten stable Live shortcuts and overlap read-only preparation. Check speech regressions.
4. Record stage costs without content. Check decoding and run the Swift suite and offline benchmark.
5. Package and verify the signed update. Install with backup only if the installed app is closed.

Success requires passing local checks. Validate end-to-end p50/p95 separately with real use.

Budget choices from the observed session
- Use a 400 ms local text timeout to retain a 340 ms hit. Use 800 ms for vision.
  With no configured fallback keep the original timeouts. Cool down repeated misses separately.
- Count unsuccessful attempts (2/4/6) instead of limiting successful steps. Keep the global cap.
- Only shorten confirmed Live pauses or exact reversible controls. Preserve the existing pause floors.
- Per-turn timing arrays are capped at 64 values per operation. They may overlap.

## Build 44 — observable actions
For Live users, distinguish a post from creating one and a navigation link from a logo.
1. Preview a silent, noninteractive target pulse with Reduce Motion support.
2. Test roles, ordinals, steering, repeated failures and stable browser tab identity.
3. Integrate local selection, confirmation, postcondition checks and bounded diagnostics.
4. Check Swift tests, rendered motion frames and signed app. Do not touch real browser tabs during tests.

Blue 44 pt target ring contracts for 120 ms and fades by 320 ms. Amber on rejection.
Avoid duplicate Keychain prompts without changing trust or accessing real user keys in tests.

## 45 and Kinglet lab
For voice navigation on macOS, normalize the real AX roles, resolve text to its verified parent,
interpret location and color cues without guessing among ties, verify URLs and end superseded work.
Run Swift regressions and install signed 45 with a backup only while closed. Keep the experimental
app separate. Compare local candidate proposals on identical inputs without driving the live desktop.

## 46
Keep verified link actions local, validate native identity immediately before dispatch and
recheck the destination. Never replay ambiguous sends. Separate intent, send and arrival
timings. Suppress automatic credential prompts without changing Keychain trust.
Check Swift regressions, signed install with rollback copy and Firefox Live navigation.

## 47
Stop equivalent failures before a third attempt, including streamed batches. Keep bulk tab
requests local with explicit confirmation. Prefer verified links, preserve spoken repairs,
guard social actions, and measure outcomes separately from sends. Detect faces on device.
Test offline only. Install signed 47 with a backup when closed. Live testing belongs to Luiz.

## 48
From the 47 session: "open the first post" pressed X's compose link, "Do it." after a code mismatch
went to the local model, and a stop said "no progress" after the post had opened. Reject compose
controls when the user asks to open a post, and count only a single-post page as arrival. Keep
replies that need the conversation off local models. Count a changed page address as progress and
reread it before saying "no progress". Close tabs to the right through the exact native menu with
explicit confirmation, otherwise the main model. Log the user's verdict on the last click and the
matched intent, without words. Confirmations and non-Live thresholds unchanged. Offline tests only.
