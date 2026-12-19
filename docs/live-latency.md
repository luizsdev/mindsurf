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

## Local decode

Start a local-only refinement after 2,880 quiet samples at 16 kHz in Live. Silero
and the normal endpoint still determine when commands can commit. Reuse the
result across late text-only changes while the PCM, session, model and wake mode
remain compatible. The normal draft gate stays separate from the acoustic trigger.

The timing file now distinguishes live follow-ups from timed open sessions.
The optional earlyDecode field records availability of a valid early pass at
commit. Run python3 scripts/latency.py to see the STT wait and post-dispatch
waits separately. The old open rows may include either mode.
