# Mindsurf design system

Clear system glass, bright azure and the logo's cloud. A light touch of Frutiger Aero comes from the cloud itself, not from effects around it. Everything lives in `Sources/Jarvis/UI/MindsurfTheme.swift`.

## Rules

- The system draws the glass. On macOS 26 and later it is Liquid Glass, before that the closest material. Never paint a bevel, inner shadow or glow to imitate it.
- No outlined boxes. Home has none. Settings groups are faint fills.
- The panel and its controls have no painted shadows. Floating chrome keeps one soft shadow.
- The cloud is the voice display. It rises with the microphone level.
- Blue means the main action or the selected option. Everything else is clear glass.
- Blue controls use `AzureFace`, because the system turns tinted glass gray when its window is not in front.
- Green, amber and red mean status.
- The command bar stays solid black so it blends into the notch.
- Motion stops when Reduce Motion is on.

## Colors

| Token | Light | Dark |
| --- | --- | --- |
| `card` | white 50% | white 8% |
| `well` | `#0B3A6B` 7% | white 10% |
| `textSecondary` | `#43536A` | `#DCE8F5` |
| `accent` | `#0F62C4` | `#9CCFFF` |
| `azure` | `#1B74DE` | same |
| `success` | `#157553` | `#5FD9AC` |
| `warning` | `#8F5305` | `#F2BD62` |
| `danger` | `#B93232` | `#FFA5A2` |

## Shape and type

Controls are capsules, groups use an 18 pt radius. Text is SF Pro: 22 pt title on Home, 13 pt body, 12 pt captions.

## Motion

`MindsurfMotion` holds the shared springs, so everything moves with the same weight.

- The cloud's three puffs have different weights, so a voice moves through them like liquid. At rest it breathes slowly, and while working a ripple and a light run through it.
- Selected tabs and options slide, stretching on the way. Changing words blur into each other.
- Pages slide in from the side they belong to. Setup items arrive one after another.
- Confirmations appear without motion. With Reduce Motion on, the cloud stays still and pages change at once.
- `LivingCloud` draws each part once and only moves it afterwards. It stops when the panel is closed or the cloud has settled. Redrawing it on every frame used a full processor core.

## Checking it

Offscreen drawing leaves glass blank, so the opt-in render test opens each screen in a real window over a test backdrop and photographs only its own windows:

```bash
MINDSURF_RENDER_UI="$PWD/build/review" ./scripts/swiftpm.sh test
```

This saves frames of each animation, plus `cost.txt` with the processor use:

```bash
MINDSURF_RENDER_MOTION="$PWD/build/motion" ./scripts/swiftpm.sh test --filter testFilmMotion
```

## Logo

`MindsurfCloud` is a native drawing of `Resources/Brand/logo-artwork.jpg`, brighter and glassier than the artwork. The app icon is cut from the artwork itself:

```bash
swift scripts/make_icon.swift Resources/Brand/logo-artwork.jpg build/icon/Mindsurf.iconset
iconutil -c icns build/icon/Mindsurf.iconset -o Resources/AppIcon.icns
```

`MenuBarGlyph` is a breaking wave for the menu bar, because the cloud does not read in one color at that size. It is a template image, so macOS tints it black or white. The wave is outlined while the microphone is off and filled while Mindsurf is listening or working. Confirmations, errors, watchers and microphone problems keep their own symbols.
