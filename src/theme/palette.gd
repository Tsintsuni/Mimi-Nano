class_name MimiPalette
extends RefCounted

## Provisional Picotron-inspired 16-color palette for the Mimi UI.
## TODO(plan): verify against Picotron reference art before the M2 theme locks.
## Every color used by the UI must come from here - no hardcoded colors in scenes.

const INK := Color("#12141c")
const DEEP := Color("#1e2333")
const SLATE := Color("#343b52")
const STEEL := Color("#5a6580")
const MIST := Color("#9aa5bd")
const PAPER := Color("#e8ecf4")
const WHITE := Color("#ffffff")
const ACCENT := Color("#ff8a2b")
const ROSE := Color("#d94f70")
const ORANGE := Color("#ffc46b")
const GOLD := Color("#ffd75e")
const LIME := Color("#a8e05f")
const GREEN := Color("#4fa64f")
const TEAL := Color("#3fd0c9")
const SKY := Color("#5aa9ff")
const VIOLET := Color("#a06cff")

const ALL: Array[Color] = [
	INK, DEEP, SLATE, STEEL, MIST, PAPER, WHITE, ACCENT,
	ROSE, ORANGE, GOLD, LIME, GREEN, TEAL, SKY, VIOLET,
]

const RAINBOW_SATURATION := 0.58
const RAINBOW_VALUE := 1.0


## Smooth selection hue for the selected-card border; `phase` wraps at 1.0.
static func rainbow(phase: float) -> Color:
	return Color.from_hsv(fposmod(phase, 1.0), RAINBOW_SATURATION, RAINBOW_VALUE)
