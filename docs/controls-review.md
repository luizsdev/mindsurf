# Native control review

The visual reference is the original Benson HUD in benson-hud.png and the command bar sketch in controls.html. The macOS render in controls.png comes from the actual SwiftUI views through NSHostingView. The test places two states together for inspection. Only the native Mac app is shipped.

| Element | Sketch | Native render | Decision |
| --- | --- | --- | --- |
| Bar | Black with rounded lower corners | Flush top and continuous 20 pt lower corners | Keep Benson's notch geometry. |
| Input | White “Summarize this page” | Same phrase, no clipping at 456 pt | Retain native 14 pt input. |
| Listening | Blue mark | SF Symbols waveform in blue | Use the existing symbol. |
| Live control | Short Live button | Cyan End Live while active | State the action on the button. |
| Microphone | No separate button in sketch | 28 pt microphone between Live and send | Keep mute accessible while Live is active. |
| Idle | Blue dot and Live label | Dot, Live and microphone inside compact black capsule | Retain the clickable microphone affordance. |

Recreate the render with the environment variable MOLLUS_RENDER_CONTROLS set to an absolute PNG output path when running scripts/swiftpm.sh test. This is an offscreen layout check. Physical notch alignment, window focus and click-through behavior still need interactive testing.

## Live motion and setup

![Live badge opening into the listening controls](listening.png)

The badge recedes and fades as the voice orb and stop control unfold from the same top anchor over a 260 ms smooth spring. The process can reverse in place. The initial presentation survives redundant state updates. The overlay keeps a stable height between Live utterances and stays empty while being dismissed. Reduce Motion bypasses the handoff and onboarding slide. The animation contains no audio or capture delay.

The first render showed the waveform over the badge lettering halfway through. The revised badge fades within the first quarter of travel. The strip samples the actual view modifiers at equal progress increments. It does not measure display refresh or the spring’s timing. The local review folder contains 17 individual poses and renders of the five setup steps and four settings sections. Visual tests bypass launch, device and credential refresh hooks.
