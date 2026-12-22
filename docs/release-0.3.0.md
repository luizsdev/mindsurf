# Mindsurf 0.3.0

Live is better at hearing you, clicks are more dependable, and the app has a new look.

## New

- **New look.** The status pill is gone. A small cloud with a ring of water turning around it floats on screen instead. The ring trembles with your voice and glows while Mindsurf works.
- **Better hearing in Live.** If you download Parakeet Ultra, Live uses it and recognizes the names of your apps and common sites more often.
- **Pauses are fine.** If you stop briefly and carry on, Live joins the two parts, as long as nothing was done yet.
- **Drawing.** Ask for a picture in Excalidraw or tldraw and Mindsurf draws it with the pen.
- **Tabs in your own words.** "Close the ones on the right" or "close the YouTube one". It asks before closing more than one.
- **Clearer pointer.** It is larger, moves in view and shows what it clicked.

## Fixed

- Live no longer gives up after a click that worked.
- Fewer clicks refused in web apps such as WhatsApp Web.
- Marks drawn on the screen fade by themselves unless you ask to keep them.
- "Clean the screen" clears Mindsurf's marks. It no longer touches your drawing.

## Removed

- The local Qwen3-VL router and its settings. Common commands still run without a model. Everything else uses the model you choose. If you downloaded the Qwen files, you can delete `~/Library/Application Support/Mindsurf/Swooplet`.
- The Undo button after actions. Saying "undo that" still works.

## Known gaps

- Long drawings can keep going until you say "stop".
- Privacy Shield can miss sensitive content. Close anything you would not want sent to your model provider.

## Installing

Needs an Apple Silicon Mac with macOS 14 or later. Drag **Mindsurf** into **Applications** and open it. The app is not notarized by Apple, so macOS will block it the first time. Go to **System Settings > Privacy & Security**, scroll to **Security** and click **Open Anyway** within about an hour of trying.

**Updating from 0.2.0:** quit Mindsurf before replacing it. This version is signed differently, so macOS will probably ask for its permissions again and may ask once to let it use your saved API keys. If a permission looks on but does not work, use **Reset Mindsurf's Entry** in the app.
