# How close the Android keyboard is to Gboard

People say the vocaphone keyboard does not feel like the phone's own: it sits
too high and touches feel different. This note records what was measured
against Gboard, what was changed to match it, and what is still different and
why.

Measured on an API 36 emulator (1080 x 2400, 420 dpi, so 411 dp wide), both
keyboards in the same search field. Nothing here has been checked on a
physical phone yet.

## Touch

This is where the keyboard was furthest from Gboard.

**Touches between keys typed nothing.** Each key took touches only where it
was drawn. The 5 dp between rows, the space beside `a` and `l`, the 4 dp under
the bar and the 6 dp under the bottom row were dead: a finger that came down
there did nothing at all. On Gboard every one of those types the nearest key.
Tapping eight such places on the emulator typed one character before and all
eight now.

Keys are now laid out as cells that tile the key area (`KeyCell` in
`KeyboardTouch.kt`). A cell takes the touch; the key is drawn inside it, where
it was. The first and last key of a row own the space beside them, and the
first and last row own the strip above and below the key area.

**A tap on the edge of a key could turn into a swipe.** A swipe began the
moment the finger crossed into the next letter, even after a few pixels. The
letter just typed was taken back and a swiped word put in its place: on the
emulator, a tap that rolled 24 px off the edge of `g` typed "gmbh". A swipe now
needs 0.35 of a key width of travel first, the floor AOSP's keyboard uses, and
the same tap types `g`. A swipe that matches no word used to leave nothing; it
now puts its first letter back.

**A pressed key got paler.** The pressed colour was the key at 72% alpha, which
on the light keyboard is lighter than a key at rest. It now steps toward the
label's colour: darker in the light theme, lighter in the dark one.

## Layout

Cells also put every letter on one column grid. Before, a row's keys were sized
from what was left after that row's gaps, so `z` to `m` were wider than `q` to
`p` and sat off the columns above. Shift and delete are now a key and a half
wide, which puts `z` under `s`, as Gboard has it.

## Height and spacing

| | Gboard | vocaphone before | vocaphone now |
| --- | --- | --- | --- |
| Whole keyboard, default settings, fresh install | 339 dp | 375 dp | 331 dp |
| Number row | off | on | off (new installs) |
| Bar above the keys | 44 dp | 52 dp | 44 dp |
| Key height, row pitch | 47 dp, 59 dp | 48 dp, 53 dp | 47 dp, 59 dp |
| Gap between keys in a row | 5.3 dp | 4 dp | 5 dp |
| Letter size | 27 sp | 22 sp | 27 sp |

- The number row was on by default and made the keyboard a row taller than
  Gboard and the iPhone, which have none. It is now off for new installs. An
  install from before keeps it: the first time 0.2.11 opens its settings, an
  install that already had settings and never chose gets the row written down
  as on (`NumberRowDefault`, runs once).
- Rows are 12 dp apart, as on Gboard. The gap still types the nearest key
  (cells), so it costs no touch area.
- The bar's controls are 40 dp discs in a 44 dp bar (they were 48 in 52).

## Colours

The light keyboard was grey keys on a white panel, the reverse of Gboard and
the iPhone. It is now white keys on a tinted panel, with shift, delete, `?123`
and the punctuation beside the space bar tinted, as Gboard draws them
(`withKeyboardSurfaces` in `Theme.kt`; works the same on a wallpaper scheme).
Tiles, the emoji panel and the Writing check card are raised off the panel the
same way. Shift that is on is the lightest key, as on the iPhone; a tinted fill
was too close to the keys around it. The dark keyboard already had light keys
on a dark panel; only its function keys took the tint.

The key balloon now stays about 70 ms after the finger lifts, as Gboard's does,
and has a hairline edge so a white balloon over white keys keeps its shape.

## Left as it is

| | Why |
| --- | --- |
| Haptic and click are posted to the next frame | Deliberate: they stay off the frame that sends the letter (see `android/AGENTS.md`) |
| Gboard's toolbar row (stickers, GIF, settings) | Our bar holds the strip, the menu and Dictate; the menu carries the rest |

## Checking it again

`KeyboardTouchTest` pins the cells: a row's cells leave no gap, letters share
one grid, the rows are as tall together as they were. `SwipeLayoutTest` pins
the travel a swipe needs, `NumberRowDefaultTest` the upgrade rule and
`ThemePaletteTest` the keyboard's surfaces.

On an emulator or phone, tap between two rows, beside `a`, and under the space
bar: each should type. Tap the right edge of `g` and let the finger roll onto
`h`: it should type `g`.

A physical phone is still needed to judge the feel at typing speed, and that
frame timing on a 120 Hz panel is unchanged (`just keyboard-benchmark`).
