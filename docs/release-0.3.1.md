# Mindsurf 0.3.1 (Builds 78–106)

## Highlights

- **Faster visual verification with [WindowDelta 0.2.1](https://github.com/luizsdev/WindowDelta)** (default on; roll back with `MINDSURF_WINDOW_DELTA=0`):
  - Reuses existing ScreenCaptureKit `CVPixelBuffer` frames via direct window cropping (no extra continuous capture stream).
  - Measured on M4 Pro (release `-O`, Swift SIMD backend): `1920×1080` dropped from `~8.1 ms` to `~0.29 ms` (pair) / `~0.34 ms` (temporal); `3024×1964` dropped from `~23.3 ms` to `~0.72 ms` (pair) / `~0.92 ms` (temporal).
  - Preserves macOS 14 compatibility, Hardened Runtime, and Library Validation (self-signed local dev builds fall back cleanly to Swift SIMD; Team ID-signed releases automatically activate Blood acceleration).
  - Preserves `WindowPixels` as a reversible fallback and AX-first semantic verification.
- **Canonical line-streaming planner** (default on; roll back with `MINDSURF_PLANNER_FORMAT=json`):
  - Replaces verbose JSON tool-schema framing with compact streaming action lines (`click @e12`, `type "..."`, `annotate {...}`, `stroke [[x,y],...]`), omitting `tools`/`tool_choice` while keeping prompt caching (`cache_control` / `prompt_cache_key`) intact.
  - Keeps `.jsonTool` automatically for Codex, `.deep` tier, and `inkling` models.
  - Calibrated live benchmark across 72 cases (`claude-haiku-5-5`, `qwen-3.8-27b`, `gemini-3.5-flash-lite`): **72/72 (100%)** in line mode vs **46/72** in JSON `execute_batch`, cutting Haiku median total latency from `1341 ms` to `658 ms` (~2.04× faster).
  - Canonicalizes assistant `Ran:`/`Replied:`/`Progress:` memos on the wire, disables low-effort thinking on Anthropic line mode (with automatic 400 fallback), supports multi-line `annotate` arrays and batched `stroke` polylines, and blocks mid-task `sleep_listening` from ending Live.
- **Audio & speech improvements**:
  - Zero-download pure Swift + `vDSP` partitioned-block Kalman echo canceller (`KalmanEchoCanceller`) wired into `SpeechEnhancerController` when CoreML VQE is unavailable (~25.7 dB ERLE, ~84 µs/block debug).
  - Multilingual locale resolution in `ModernSpeechEngine`.
  - Local-only `PersonalVocabulary` feeding browser-history terms and `personal-words.txt` into Parakeet Ultra custom vocabulary.
- **AX-first grounding & safety guards**:
  - `AXNeighborhood` ancestor resolver (unnamed SVG icons inherit button/link identity and vote safety).
  - `AXFirstResolver` tries unambiguous live AX matches before invoking Holo 3.1 0.8B.
  - Parallel `target_exists` guard in `JevClient` and `GeminiDecisionClient`, plus fixed `data:image/jpeg;base64,` URI handling in `JevClient`.
  - `open_app` falls back to known web targets when a native app is not installed, waits briefly for visible browser tabs/SPAs to render, and scans `/System/Library/CoreServices` so Finder is discoverable.
- **60 fps Core Animation motion polish**:
  - Replaced drifting dots in `SurfMark` with orbital kinetic comets (single in `thinking`, opposing dual-comet surge + `SurfMarkPulse` impulse in `acting`).
  - Upgraded `PointerStage` with double-concentric click ripples, animated lock-on target frames, fast-glide wake, recoil shake on refusal, emerald confirmation shimmer, directional scroll chevrons, privacy-safe Porcelain keycaps (`"•••"` for typed text), and top-center `launchSweep`.
  - Added subtle `ActiveAccentDot` pulse and asymmetric spring transition in `StatusPillController`.
- **Fast local testing & benchmark tooling**:
  - Incremental `./scripts/fast_test.sh` (runs both `MindsurfTests` and `JarvisTests` on standalone CLT via `Tests/CLTXCTestShim`).
  - `AgentTestRunner` CLI flags (`--agent-test-command`, `--agent-test-audio`, `--agent-test-script`, `--agent-test-windowdelta-check`) and local HTML/JSON fixtures under `Tests/Fixtures/`.
  - Live planner benchmark script (`./scripts/run_planner_bench.sh` / `scripts/bench_planner.py`).

## Fixed

- Marks on the screen no longer disappear when Mindsurf tries a click that gets refused.
- If you switch apps while Mindsurf is thinking, it no longer draws its marks over the wrong app.
- When the marks are there but a later step fails, it says so instead of saying that nothing worked.
- Prevented false stuck-recovery boosts on small local visual changes (e.g. Calculator display digits) when `checkPointer`/WindowDelta already confirmed progress.
- Stopped the system resume prompt (`Continue the previous task...`) from being treated as an unanswered question.

## Known follow-ups

- Migrate app lookup from static `applicationRoots` to LaunchServices (validated against trusted system roots).
- Expand automated end-to-end desktop regression coverage beyond `--dry-run`.
- Multi-monitor screenshot/window targeting improvements.
