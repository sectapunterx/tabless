# Tabless brand assets

The current files are in [tabless/](tabless/). Use **Tabless** in all
interfaces. The optional English tagline is *Just makes your day easier.*

## Choose an asset

| Surface | File or component |
| --- | --- |
| App UI | [BrandLogo.qml](../../qml/BrandLogo.qml) draws the mark, wordmark or lockup. Pick the light, dark or monochrome variant for the surface. |
| README and web | [Wordmark on dark](tabless/tabless-wordmark-on-dark.svg), [wordmark on light](tabless/tabless-wordmark-on-light.svg) and [favicon](tabless/favicon.svg) |
| App launcher | [SVG](tabless/tabless-icon.svg), [light SVG](tabless/tabless-icon-light.svg) and [PNG sizes](tabless/png/) |
| Windows | [Resource file](tabless/tabless-icon.rc) and [ICO](tabless/tabless.ico) |
| macOS | [ICNS](tabless/tabless.icns) and [tray template](tabless/tabless-tray-template.svg) |
| Tray | [Dark](tabless/tabless-tray-dark.svg) and [light](tabless/tabless-tray-light.svg) |

The crossbar of the T echoes the underline below “Tab” in the wordmark.
Keep the proportions in [geometry.json](tabless/geometry.json).
[Brand.qml](../../qml/Brand.qml) holds the app identity. Use
[Theme.qml](../../qml/Theme.qml) for interface colors and
[ThemePresets.js](../../qml/ThemePresets.js) for the built-in palettes.
Changing the user's theme should leave exported brand assets intact.

## Rebuild the wordmark and launcher artwork

The checked-in assets are ready for a normal build. To regenerate artwork,
use the [bundled Golos Text Medium](../../resources/fonts/GolosText-Medium.ttf)
and its [font license](../../resources/fonts/GolosText-OFL.txt). In an isolated
Python environment, run these commands from the repository root.

```sh
python -m pip install fonttools uharfbuzz Pillow
python design/brand-export/tabless/build_logo.py
```

The script writes wordmark SVGs, icon SVGs, a favicon, PNGs, an ICO and
geometry to a separate `tabless/logo/` directory inside this folder.
Review the result against the checked-in assets before replacing any files.
The ICNS, tray artwork and Windows resource file are maintained separately.
Check the mark at tray size as well as on both README backgrounds.
