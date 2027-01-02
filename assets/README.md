# HoldMic menu bar and HUD icons

The menu bar and HUD share the same artwork. Choose a symbol, style and appearance to browse the 216 transparent SVGs.

| Style | Microphone | Waveform |
| --- | --- | --- |
| Corner Dot | [Light](menubar/microphone/corner-dot/light/) · [Dark](menubar/microphone/corner-dot/dark/) | [Light](menubar/waveform/corner-dot/light/) · [Dark](menubar/waveform/corner-dot/dark/) |
| Side Dot | [Light](menubar/microphone/side-dot/light/) · [Dark](menubar/microphone/side-dot/dark/) | [Light](menubar/waveform/side-dot/light/) · [Dark](menubar/waveform/side-dot/dark/) |
| Rounded | [Light](menubar/microphone/rounded/light/) · [Dark](menubar/microphone/rounded/dark/) | [Light](menubar/waveform/rounded/light/) · [Dark](menubar/waveform/rounded/dark/) |
| Underline | [Light](menubar/microphone/underline/light/) · [Dark](menubar/microphone/underline/dark/) | [Light](menubar/waveform/underline/light/) · [Dark](menubar/waveform/underline/dark/) |
| Badge | [Light](menubar/microphone/badge/light/) · [Dark](menubar/microphone/badge/dark/) | [Light](menubar/waveform/badge/light/) · [Dark](menubar/waveform/badge/dark/) |
| Outline | [Light](menubar/microphone/outline/light/) · [Dark](menubar/microphone/outline/dark/) | [Light](menubar/waveform/outline/light/) · [Dark](menubar/waveform/outline/dark/) |

Each folder includes `live`, `muted`, `standby`, `blocked`, `error`, `no-mic`, `idle`, and `disabled`. Muted and Standby share the same artwork. Side Dot and Rounded use a 26 × 20 viewBox. The other styles use a 20 × 20 viewBox.

For a steady **Unmuted** indicator, use `live`. For [Blink](../Sources/HoldMicMac/MenuBarMotion.swift), alternate `live` for 580 ms and `live-blink-off` for 420 ms. Rounded and Badge switch from a transparent cutout in a red fill to a red mark on a transparent background. The other styles dim the red accent.

HoldMic draws the icons at runtime with [StatusImage.swift](../Sources/HoldMicMac/StatusImage.swift). The exports omit the HUD background so you can place them on any surface.

## System symbols

HoldMic loads these SF Symbols by name from macOS.

| Location | Symbol names |
| --- | --- |
| Menu commands | `arrow.clockwise`, `keyboard`, `play.circle`, `lock.open`, `mic.slash`, `mic`, `lock`, `pause.circle`, `gearshape`, `rectangle.portrait.and.arrow.right` |
| Device rows | `mic.fill`, `mic.slash`, `exclamationmark.triangle`, `waveform`, `mic`, `exclamationmark.circle` |
| Settings tabs | `slider.horizontal.3`, `mic`, `display`, `gearshape` |
| Settings controls | `keyboard`, `checkmark.circle.fill`, `checkmark.shield`, `chevron.right`, `mic.slash`, `arrow.counterclockwise`, `play.fill`, `menubar.rectangle`, `circle.inset.filled`, `circle.fill` |
| Menu bar preview | `apple.logo`, `wifi`, `magnifyingglass` |
