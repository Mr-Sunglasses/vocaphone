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

## Height

| | Gboard | vocaphone |
| --- | --- | --- |
| Whole keyboard, default settings | 337 dp | 375 dp |
| Same, number row off on both | 337 dp | 322 dp |
| Same, number row on on both | 396 dp | 375 dp |
| Bar above the keys | 44 dp | 52 dp |
| Key height, distance between rows | 46 dp, 59 dp | 48 dp, 53 dp |

Like for like the keyboard is shorter than Gboard. It looks taller because the
number row is on by default here and off by default on Gboard. Nothing about
height was changed in this pass; see below.

## Left as it is

| | Why |
| --- | --- |
| Number row on by default | Turning it off is what makes the keyboard Gboard's height. It changes what existing users see unless upgraders are migrated, and `numberRow` is part of the settings file both apps export. A product decision |
| Grey keys on a white keyboard | Gboard (and iOS) draw light keys on a tinted background, with function keys a shade darker. Ours is the reverse in the light theme, and it is the most visible difference left. The same colour roles are used by every panel of the keyboard, so it is a palette change, not a key change |
| Bar is 52 dp, Gboard's 44 dp | The bar holds the 48 dp Dictate button |
| Haptic and click are posted to the next frame | Deliberate: they stay off the frame that sends the letter (see `android/AGENTS.md`) |
| Key popup has a fixed size and no linger | Gboard keeps it about 70 ms after the lift. Not worth changing without a phone to judge it on |

## Checking it again

`KeyboardTouchTest` pins the cells: a row's cells leave no gap, letters share
one grid, the rows are as tall together as they were. `SwipeLayoutTest` pins
the travel a swipe needs.

On an emulator or phone, tap between two rows, beside `a`, and under the space
bar: each should type. Tap the right edge of `g` and let the finger roll onto
`h`: it should type `g`.

A physical phone is still needed to judge the feel at typing speed, and that
frame timing on a 120 Hz panel is unchanged (`just keyboard-benchmark`).
