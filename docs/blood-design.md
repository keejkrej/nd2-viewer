# Blood viewer design

Keep the canvas black and the window neutral. Preserve the channel tint in
the image, swatch and histogram. The three optical sections in the
[app icon](../assets/nd2-viewer.svg) identify the viewer in the header and
welcome screen.

## Color roles

Use the semantic colors in [theme.blood](../viewer/theme.blood) and the
shared [controls](../viewer/controls.blood). The same color can serve two
roles today and change independently later.

| Role | Tokens and defaults | Use |
| --- | --- | --- |
| Window | `HEADER_BG` and `STATUS_BG` #17181A, `TOOLBAR_BG` #202124, `INSPECTOR_BG` #1E1F22 | File actions, view and playback controls, channel settings |
| Depth | `MODAL_BG` #232426, `SURFACE` #303135, `WELL_BG` #17181B, `FIELD_BG` #121315 | Dialogs, raised controls, summaries and recessed fields |
| Type | `INK` #F7F8FA, `MUTED` #B2B4BC, `DIM` #92949D | Labels, supporting details, unavailable controls |
| Edges | `DIVIDER`, `OUTLINE`, `EDGE` #73757D | Fine separators, panel rims and stronger field boundaries |
| Primary action | `PRIMARY` #1969DE, `ON_PRIMARY` #FFFFFF | Open, Export or the next step in a dialog |
| Selection | `SELECTED` #424349, `SELECTED_HOVER` #4C4D55 | Raise the active segment against the recessed group |
| Interaction | `FOCUS` #90BFFF, `ACCENT` #97C1FF, `SWITCH_ON`, `TRACK_FILL` | Editing focus, short status text, enabled switch and slider progress |
| Problems | `WARNING`, `DANGER`, `DESTRUCTIVE` | Pair warnings and invalid fields with an explanation. Reserve red buttons for replacement confirmation |
| Measurements | `CANVAS` #000000, `PLOT_BG` #111214, `PLOT_GATE`, `PLOT_HANDLE`, `ROI_STROKE` | Draw level markers and region outlines over a dark stroke. Back scale labels with `SCALE_ALPHA` black |

## Layout and controls

- The 52 pt file header spans the window. On macOS, reserve the first 80 pt
  for the unified toolbar's window buttons before the 16 pt leading margin.
  Check this spacing in a native window. Headless captures omit AppKit's buttons.
- The 44 pt view toolbar and the optional 52 pt playback strip follow the
  image width. Hiding the 312 pt inspector leaves playback available.
  The bottom status line is 28 pt.
- Use the system font at 12 pt for readouts, 13 pt for controls, 15 pt for
  sections and 18 pt for dialogs. Reserve 24 pt for the welcome title. Use
  semibold headings and tabular digits for changing values.
- Space groups in 4 pt increments from `GAP_XS` to `INSET` (24 pt). Use 26 pt
  compact targets, 30 pt fields and 32 pt actions. Standard control corners
  use a 6 pt radius and floating panels use 12 pt.
- Give buttons a native title and one hit target. Mark overlaid icons as
  decorative. Hover and press change the fill or edge without moving the
  control. Locked choices show the current selection. Disabled actions have
  no keyboard binding or click handler.
- Use the shared `button` helper for Blood’s keyboard focus ring. A pointer
  press changes the fill and keeps the hover border. Text fields keep their
  editing outline and caret when clicked.
- **Space** and **Return** activate the focused button before any window
  shortcut. In coordinate fields the arrows move the caret and Space leaves
  playback unchanged. **⌘⇧I** toggles the inspector on macOS and
  **Ctrl+Shift+I** does so on Windows and Linux.
- **Auto** recalculates levels once. Each **Live** checkbox follows future
  frames. A dash on the group switch means some channels are live. Select
  a histogram to tune it in place. **Escape** restores the original settings.

## Verification

Run `./scripts/build-blood.sh --dev --test`, or
`./scripts/build-blood.ps1 -Dev -Test` on Windows. The
[palette tests](../viewer/palette_tests.blood) check native button names,
switch states, focus and contrast. Maintain at least 4.5∶1 for text and
3∶1 for field edges, focus and control indicators. Check overlay contrast
against white pixels using linear sRGB. The [layout tests](../viewer/theme_tests.blood)
exercise the 920 × 620 minimum window.

Use the [public samples](../tests/blood/README.md) to inspect a time series
with the inspector open and closed. Then view the 33-slice stack in 3D with
the transmitted-light channel hidden.
