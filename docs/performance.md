# Timing and verification

Run from the Mindsurf checkout. The first two commands work without microphone access. The audio pass uses the system voice to synthesize WAV files, runs Earlybird locally and removes its temporary files. No API key is needed.

```zsh
app=build/0.1.5-7/Mindsurf.app/Contents/MacOS/Mindsurf
"$app" --voice-regression --live
"$app" --voice-regression --live --audio --earlybird Resources/Earlybird --min-audio-recall 1 --max-audio-false-wakes 0
python3 scripts/bench_wake.py ../benson
python3 scripts/bench_wake.py .
python3 scripts/latency.py
```

The last command summarizes the existing stage-timings.jsonl file by input source. Times are cumulative since speech ended or Return was pressed. Live and push-to-talk are reported separately. Old open rows may include Live. A missing stage is omitted instead of counted as zero. For a useful comparison, use the same microphone, provider, speech mode and command mix. Separate local actions from requests requiring model output.

## Local results

The wake matcher and wake corpus below are legacy regression checks. The application no longer listens for names. See [Live latency](live-latency.md) for the current speech benchmarks.

| Check | Result | Interpretation |
| --- | --- | --- |
| Matcher microbenchmark | 50.54 µs in Benson and 12.29 µs in Mindsurf | Median of seven optimized runs after warm-up, 3,000 partials per run, same 12 phrases and wake word. About 4.1× for the matcher alone. |
| Selected Live endpoints | 210 ms Earlybird, 250 ms Apple | Silence targets for selected complete phrases such as “next tab” and “zoom in”. The usual instant thresholds are 300 ms and 340 ms. Other timing guards still apply. |
| Synthetic wake test | 18/18 addressed, 0/19 false wakes | Samantha voice in 0.1.1 and 0.1.3. Words settled within 640 ms at p95. Recognition took 0.23× the audio duration. Some transcriptions varied, including the name itself. |
| Transcript replay | 100% wake recall and 10/10 side conversations dropped | Complete phrases had no early cuts. The instant-command median remained 300 ms across the mixed corpus. |
| Natural and extended pauses | 1 early cut and 2 instant splits in 8 mid-sentence examples, 5 cuts and 1 split in 6 long content pauses | The replay classified every remainder as recoverable. Pausing mid-thought can still dispatch an action early. |

No real microphone, provider response or end-to-end task speed is inferred from these offline checks.

## Changes

* The wake matcher reuses normalized tokens and phonetic codes, rejects impossible lengths before scoring split words and uses three edit-distance rows.
* Freefall's quiet-tail idea is applied to the existing input tap. A local two- or three-word refinement can start at a 200 ms pause. Additional sound above the secondary threshold invalidates reuse, even if text has stayed unchanged. Short speculative passes cannot submit a model request or dispatch a command.
* Exact browser navigation, find and reload commands use local shortcuts with foreground and privacy checks. Simple local requests skip speculative desktop reads. Completed scrolling and dictation skip unnecessary audio or context work.
* The Live session keeps the existing local recognition path and skips repeated idle timer allocations. End Live, sleep, lock, input failure and mute clear the persistent session. Destructive operations still use Benson's confirmation flow.

## Provider checks

One approved cold request through the local ChatGPT sign-in returned READY with no actions in 4.014 s. It used a synthetic prompt with no screenshot, audio or user files. This is a single integration result, not a latency distribution. The transport keeps a serial app-server process warm, starts a fresh ephemeral thread per plan and interrupts after receiving the proposed batch. The provider is excluded from speculative drafts.

To verify local CLI sign-in, isolation and thread setup without starting a model turn, use `MINDSURF_CHECK_CODEX=1 ./scripts/swiftpm.sh test`. To include the visual checks, set `MINDSURF_RENDER_UI="$PWD/build/review"` and `MINDSURF_RENDER_CONTROLS="$PWD/docs/controls.png"` on the same command. Without these variables the opt-in checks return immediately.
