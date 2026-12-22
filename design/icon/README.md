# App icon

The app icon is an upright spiral notebook that is also the cat: ears on the top edge, the face on the cover, three claw marks and a bookmark, on a yellow tile (`#F0D08F`). The master, the standard and the export tool for all the family's app icons live in BubbleBufferDesign, `iconography/app-icons/`. Everything here and in `app/` is generated there with `python rollout.py scratch <this repo>`; don't edit these files by hand.

| Path | What it is |
|---|---|
| `notes-icon.svg` | The icon on the 108-unit Android canvas. The visible square is the central 72 units. |
| `notes-icon-icons/` | PNG sizes, the Windows ICO, and the Android mipmaps and adaptive layers (foreground, background, monochrome). |
| `glyph/` | The cat alone on a transparent background, as SVG and PNG. The README wordmark uses it. |
| `kits/`, `options/`, `scale-options/` | Studies for the icon used until December 2026. |

## Files in the app

- `app/assets/icons/app_icon_64.png`, shown inside the app.
- `app/windows/runner/resources/app_icon.ico`, also used by the installer.
- `app/android/app/src/main/res/mipmap-*/`: legacy, round and adaptive icons.
- `crates/hub/assets/icon-512.png`, the hub's favicon and page mark.
