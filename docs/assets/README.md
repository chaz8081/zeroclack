# Brand assets

Everything here follows the app icon, a keycap with a sound wave on it. The icon itself is drawn by [`Tools/icon/make-icon.swift`](../../Tools/icon/make-icon.swift).

| Color | Hex | Used for |
|---|---|---|
| Indigo | `#5B4FC9` | Top of the icon's body |
| Ink | `#2F2873` | Bottom of the icon's body, letters on a light background, text on pale keys |
| Bar | `#4A3FB0` | The sound wave, the dark side of a badge |
| Face | `#F6F5FF` | The key, letters on a dark background |
| Skirt | `#B9B4EE` | The edge below the key |

**Name.** Write "zclack" in lowercase, also at the start of a sentence. The letters in the logo are drawn, not set in a font: one stroke with round ends, like the bars of the sound wave. No font license is involved.

**Badges** are small keys: a face on a darker skirt. They state fixed facts, each linked to its evidence in the README. They are files in this repository, so reading the README contacts no badge service. Don't add one for anything that changes by itself, such as a build result.

To change the logo or a badge, edit the script and run it from the repository's root:

```bash
xcrun swift docs/assets/make-assets.swift docs/assets
```

**Screens** (`screens/`) are drawn by the app's own panel view with sample text (`documentationPanel` in `App/Tests/RenderTests.swift`), on a transparent background. They show the panel once Parakeet has loaded, so without the "Basic accuracy" note. When the panel's design changes, draw them again on a Retina display, with the speech models [already downloaded](../user-guide/install.md#what-the-install-script-does):

```bash
Tools/models/stage-models.sh
Tools/ci/render-screens.sh
cp build/screens/panel-{listening,speaking,pasted}-*.png docs/assets/screens/
```
