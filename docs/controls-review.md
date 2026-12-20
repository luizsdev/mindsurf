# Native controls in 0.1.5 build 7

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

    MINDSURF_RENDER_UI="$PWD/build/jade" MINDSURF_RENDER_CONTROLS="$PWD/build/jade-controls.png" ./scripts/swiftpm.sh test
    iconutil -c icns build/jade/Mindsurf.iconset -o Resources/AppIcon.icns

The screenshots verify layout. Physical-key capture, panel placement on a real notch and transition smoothness require interactive use.

The earlier outlined cursor dominated the cloud. Build 7 combines the pointer and its tail into one translucent green highlight with no border. At 32 pixels, the silhouette reads as a cloud. The Finder icon stays still. In the working pill the cloud tilts up to seven degrees and the highlight glides slightly upward. The silent preview samples a single motion cycle at 20 frames per second independently of display refresh and microphone levels.
