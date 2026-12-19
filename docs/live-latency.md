# Live latency

Baseline 6703555 processes a stream of 16 kHz PCM samples and partial transcripts.
WakeAndSTTManager decides when to commit, refines the text, checks speaker and
addressee, then hands the command to JarvisOrchestrator for local or model routing.
Several callbacks can run during a pause. Only a committed command or an existing
explicit live action can execute on the desktop.

Measure with ./scripts/bench_live.sh after a release build. The test uses the system
voice, bundled Earlybird, and cached Parakeet English v2 if installed. It neither
reads the desktop nor executes the phrases. The policy times are silence targets
for the reference phrases, separate from measured recognition compute time.
The minimum check is ./scripts/swiftpm.sh test. Preserve non-Live thresholds,
PTT release, voice checks, confirmation gates, CLI flags and persisted settings.

Baseline on this Mac using Samantha and 24 phrases

* Median Live target 460 ms, p95 2,200 ms.
* Warm Parakeet v2 median 38 ms, p95 39 ms. Using 180 ms versus 520 ms of trailing
  audio produced the same normalized words in 24/24 cases. This tests agreement
  between two passes, not accuracy against human speech.

## Session warmup

Move the signed-in Codex process launch to explicit Live activation, as in Freefall.
Skip memory and window queries for the English model that ignores vocabulary.
Avoid repeating model load and RAM accounting on every utterance.
