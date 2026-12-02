# How close the iOS keyboard is to Apple's

People say the vocaphone keyboard does not feel like the iPhone's own: it sits
too high, touches feel different, and the bar above the keys hides things. This
note records what was measured against Apple's keyboard, what was changed to
match it, and what is still different and why.

Everything here was measured on an iPhone 17 simulator, iOS 26.5, portrait,
with both keyboards driven by the same UI test in the same text field and
compared pixel for pixel. Nothing here has been checked on a physical phone
yet.

## Height

| | Apple | vocaphone before | vocaphone now |
| --- | --- | --- | --- |
| Keyboard frame, with the globe band under it | 335 pt | 369 pt | 344 pt |
| Top of the keyboard to the top of the first key row | 50.7 pt | 86 pt | 61 pt |
| Key rows (43 pt keys, 11 pt apart) | same | same | same |

The keys were already on Apple's rows. All of the extra height was above them:
a 54 pt strip, a 12 pt gap and 3 pt of padding, under a 17 pt band iOS 26 adds
above every third-party keyboard.

- The strip is now 38 pt on iOS 26 and 44 pt before it, and the gap under it 6
  or 8 pt (`KeyboardChrome` in `KeyLayout.swift` is the one place these live).
- The strip no longer grows with the "keyboard height" preference. That
  preference sizes keys; the room above them is fixed, as Apple's is.
- The remaining 9 pt is the system's 17 pt band. An extension cannot draw in
  it, and cannot tell whether it is there: its window is only its own size.
  The 44 pt we now use (38 + 6) is the budget that is right in both cases: 9 pt
  taller than Apple with the band, 8 pt shorter without.

## The bar above the keys

- Up to three suggestions now stand in three equal cells with a divider
  between them and the text centred, as Apple's do. Before, they were
  left-aligned capsules in a scrolling row. More than three, or a paste or
  writing-fix chip, still scrolls.
- The strip had a hard tinted band behind it: the container clipped the glass
  buttons' shadow. It no longer clips.
- Tapping a suggestion or a strip button gives the same haptic as a key.

## Keys

- Light keys were opaque white. Apple's are white at about 80%, so the panel's
  colour comes through; ours now match (measured over black, white and magenta
  backgrounds).
- The popup above a pressed key was narrower and shorter than Apple's. It now
  overhangs the key by 12.3 pt a side and rises 66 pt above the key's top edge
  where there is room, which are Apple's numbers; it has no shadow on iOS 26,
  and its dark fill is Apple's.

## Touch

- **Rollover.** Typing fast puts the next finger down before the last one is
  up. Apple types the first key at that moment; we waited for the lift, so two
  quick letters could come out in the wrong order or one could be lost if the
  first finger slid. A held letter or space is now typed when another finger
  lands.
- **Haptic on touch-down.** The tap came when the key was released. It now
  comes when the finger lands, with the click, as on Apple's keyboard.
- **Keys at the screen edge.** iOS holds back touches near the left and right
  edges for its own gestures, which makes `q`, `a`, `p` and `l` feel late. The
  keyboard now turns that delay off for its window.
- **A swipe that matches no word** used to type nothing. It now types the key
  the finger started on.

## Left as it is

| | Why |
| --- | --- |
| Exact height parity | Needs a 35 pt zone above the keys. That only fits plain glyph buttons, not the glass Dictate button, or Dictate moved into the key row. A product decision |
| Status cards (72 and 84 pt) replace the strip and grow the keyboard | They carry text the strip cannot. Now that the strip is shorter the jump is larger; overlaying the card on the top key row instead is the follow-up worth trying |
| The "Full Access is off" card (84 pt) | Same |
| Landscape | Apple's landscape keys are 27.3 pt tall, 8 pt apart, with 79 pt side margins. Ours only got the shorter strip here |
| Key popup has no minimum time on screen | An earlier decision made on a phone; not revisited without one |
| Delete repeat, accent hold time (0.45 s) | Apple publishes no numbers for them, and timing cannot be judged in a simulator |
| Key click per key type (delete and space have their own sounds) | `UIDevice.playInputClick` only plays the letter click from an extension |
| The green return key | Brand |

## Checking it again

The measurements came from a scratch app with one text field and a UI test
that adds the keyboard in Settings, switches to it, types, holds a key and
takes screenshots; pixel runs were read off those. `KeyboardGeometryTests`
pins the numbers that came out of it: the room above the keys, the popup's
size, the equal suggestion cells.

A physical phone is still needed for the parts a simulator cannot show:
haptics, rollover at real typing speed, the edge delay, and how the 44 pt zone
looks under a real iOS 26 band.
