# Native controls in 0.1.5 build 15

![App icon](icon.png)

The blue cloud and orbit from the logo appear in the Mac icon, Home, the command bar, setup and the status pill. Colors and controls are described in the [design system](design-system.md). The app targets macOS. The status pill screenshots are captures of real windows.

![Live](live.png)
![Listening](listening.png)
![Working](working.png)

| Area | Earlier design | Native check and change |
| --- | --- | --- |
| Menu | Dense permissions strip and multiple toggles | Home groups access, account and examples below the command field. |
| Contrast | Fixed background could conflict with the system foreground | System glass with an azure wash and its own caption color. |
| Live | 68 × 26 pt indicator | Approximately 108 × 34 pt with microphone and cloud. |
| Listening | Separate orb appeared above the label | One capsule expands to 44 pt high. The cloud lifts with the microphone level. |
| Working | Blue orb | Blue cloud tilts gradually. The Stop control stays to the right. |
| Reduced motion | Moving signal | The label and controls change immediately without cloud motion. |
| App icon | Inherited artwork | Logo artwork on its navy tile at all ten macOS icon sizes. |

Generate the native snapshots from the project directory. The icon command is in the design system.

    MINDSURF_RENDER_UI="$PWD/build/review" MINDSURF_RENDER_CONTROLS="$PWD/build/review-controls.png" ./scripts/swiftpm.sh test

The screenshots verify layout. Physical-key capture, panel placement on a real notch and transition smoothness require interactive use.

The Finder icon stays still. In the working pill the cloud tilts up to seven degrees.
