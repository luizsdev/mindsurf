# Native controls in 0.1.5

![App icon](icon.png)

The same native mint cloud and angled cursor is used in the Mac icon, Home, the command bar, setup and the status pill. The app targets macOS. The screenshots here were rendered directly with NSHostingView.

![Live](live.png)
![Listening](listening.png)
![Working](working.png)

| Area | Earlier design | Native check and change |
| --- | --- | --- |
| Menu | Dense permissions strip and multiple toggles | Home groups access, account and examples below the command field. |
| Contrast | Fixed background could conflict with the system foreground | Use windowBackgroundColor and adaptive green accents. |
| Live | 68 × 26 pt indicator | Approximately 108 × 34 pt with microphone and cloud. |
| Listening | Separate orb appeared above the label | One capsule expands to 44 pt high. The cloud lifts with the microphone level. |
| Working | Blue orb | Mint cloud tilts gradually. The Stop control stays to the right. |
| Reduced motion | Moving signal | The label and controls change immediately without cloud motion. |
| App icon | Inherited artwork | Native cloud on a deep green rounded tile at all ten macOS icon sizes. |

Generate the native snapshots and icon set from the project directory.

    MOLLUS_RENDER_UI="$PWD/build/motion" MOLLUS_RENDER_CONTROLS="$PWD/build/motion-controls.png" ./scripts/swiftpm.sh test
    iconutil -c icns build/motion/Mollus.iconset -o Resources/AppIcon.icns

The screenshots verify layout. Physical-key capture, panel placement on a real notch and transition smoothness require interactive use.

The first cursor filled most of the cloud. Shrinking it by 16% leaves the upper lobe clear and preserves the white pointer at 32 pixels. A tapered stroke follows the upward diagonal. The icon on disk is static. In the working pill the mark rolls up to seven degrees while the pointer lifts. The offline preview samples one full motion cycle at 20 frames per second without audio. It illustrates the poses independently of screen refresh and live microphone levels.
