# How close the iOS keyboard is to Apple's

People say the vocaphone keyboard does not feel like the iPhone's own: it sits
too high, touches feel different, and the bar above the keys hides things. This
note records what was measured against Apple's keyboard, what was changed to
match it, and what is still different and why.

Everything here was measured on an iPhone 17 simulator, iOS 26.5, portrait,
with both keyboards driven by the same UI test in the same text field and
compared pixel for pixel, in portrait and landscape. Nothing here has been
checked on a physical phone yet.

## Height

| | Apple | vocaphone before | vocaphone now |
| --- | --- | --- | --- |
| Keyboard frame, with the globe band under it | 335 pt | 369 pt | 344 pt, or 327 pt where iOS adds no band |
| Top of the keyboard to the top of the first key row | 51 pt | 86 pt | 61 pt, or 44 pt |
| Key rows (43 pt keys, 11 pt apart) | same | same | same |
| Landscape frame | 208 pt | 206 pt | 207.3 pt |
| Landscape keys | 27.3 pt tall, 8 pt apart, 6 pt columns, x 79–795 | 30 pt, 6 pt apart, 5 pt columns, x 81–793 | Apple's, to within 0.7 pt |

The keys were already on Apple's rows. All of the extra height was above them:
a 54 pt strip, a 12 pt gap and 3 pt of padding, under a 17 pt band iOS 26 can
add above a third-party keyboard.

That band is not always there. An ordinary text field gets it. A field whose
app attaches its composer to the keyboard with an input accessory view, which
is how chat apps such as Signal hold their message box, gets none, and neither
does a field that takes focus while its app is still launching. The keyboard
cannot tell which it has: its view, window and scene are the same size either
way, the band comes and goes between two fields of one app without a layout
pass, and an extension is sent no keyboard notifications.

- On iOS 26 the strip is 38 pt and the gap under it 6 pt, in both cases. With
  the band the keyboard is 9 pt taller than Apple's; without it, 8 pt shorter.
- It was 30 pt over 5 pt for one release, which is Apple's 335 pt exactly
  with the band. Without the band that left a keyboard 17 pt short, with its
  buttons 1 pt under the app's composer. One number has to stand in both
  cases, so it sits between them.
- Before iOS 26 there is no band and the strip is 44 pt over an 8 pt gap,
  Apple's own numbers then (`KeyboardChrome` in `KeyLayout.swift` is the one
  place these live).
- The glass buttons in the strip are 32 pt, with 4 pt of the strip above them
  so they clear whatever sits on top. Their tap area is 40 pt wide and the
  strip's full height; the gap under the strip still belongs to the keys.
- The strip no longer grows with the "keyboard height" preference. That
  preference sizes keys; the room above them is fixed, as Apple's is.
- Landscape has no band. The strip stays 44 pt there with a 6 pt gap, which is
  Apple's 50 pt to the first row, and the keys are Apple's landscape keys:
  27.3 pt tall, 8 pt apart, 6 pt between columns. The 0.7 pt left over is the
  frame (207.3 against 208).

## Status cards

A failure, a waiting transcript or a changed field shows a card with a line of
text and a button. The card was 72 or 84 pt and replaced the strip, so the
keyboard grew by up to 49 pt and the keys jumped down.

- The keyboard now keeps the strip's height. The card hangs over the first key
  row, covering it completely, and draws opaque with a shadow.
- Touches on the card go to the card; the keys under it do not type. Every
  other row works as usual. (Checked in the simulator: two taps on the card
  over the top row typed nothing, a tap on the second row typed.)
- Two states that used to be cards are now in the strip, because a card over
  the top row would get in the way of typing:
  - **Full Access off** lasts until the user changes a setting. The strip's
    Dictate button becomes a "Full Access" button with a lock, which opens the
    same Settings route the card's button did.
  - **Text inserted** follows every dictation. It is now a notice in the strip
    with its Undo.

## The bar above the keys

- Up to three suggestions now stand in three equal cells with a divider
  between them and the text centred, as Apple's do. Before, they were
  left-aligned capsules in a scrolling row. More than three, or a paste or
  writing-fix chip, still scrolls.
- The strip had a hard tinted band behind it: the container clipped the glass
  buttons' shadow. It no longer clips.
- Tapping a suggestion or a strip button gives the same haptic as a key.

## Suggestions

Measured from a 60 fps recording of the simulator, typing one letter a second:

| | Before | Now |
| --- | --- | --- |
| Words change after a letter | 33–50 ms, then a 120 ms fade | the same frame, no fade |
| Second change when the system checker answers | 300–450 ms later, reordering the row | fills empty cells only |
| A typo's correction ("hsnd") | 350 ms, with an empty row until then | 30–50 ms |
| After a word the next-word table does not know | empty row | "and", "to", "the" (English only) |

- The shipped spelling dictionary (`WritingSpelling`, the one Writing check
  uses) answers each keystroke off the main thread, a few milliseconds later.
  The system's `UITextChecker` is still asked after a 250 ms pause, because it
  can only run on the main thread and takes 50–135 ms.
- A space corrects a typo from the dictionary's answer alone only when the
  guess is one it is sure of and the letters are not the start of a longer
  word. Anything less certain is offered in the row and waits for the checker.
- A word the dictionary knows is never corrected away by the checker. The
  dictionary reads ASCII only; an accented word is the checker's to judge.
- The word list's completions keep their cells; the checker's fill what is
  left. Before, the checker's went in front and moved words under the thumb.
- A contact's name is offered from the third letter, one name at a time.
  Before, names from the address book took all three cells from the first.
- The emoji for a word stays in the last cell after the space that finishes
  it ("pizza " still offers the pizza), and adds to the text rather than
  replacing the word. It follows the emoji switch, not next-word prediction's.
- Nothing in the row cross-fades.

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
| Height before iOS 26 is not measured | No older simulator runtime here; the numbers there are Apple's published ones |
| Landscape frame 0.7 pt short | Three 27.3 pt keys round down; not visible |
| Key popup has no minimum time on screen | An earlier decision made on a phone; not revisited without one |
| Delete repeat, accent hold time (0.45 s) | Apple publishes no numbers for them, and timing cannot be judged in a simulator |
| Key click per key type (delete and space have their own sounds) | `UIDevice.playInputClick` only plays the letter click from an extension |
| The green return key | Brand |

## Checking it again

The measurements came from a scratch app with one text field and a UI test
that adds the keyboard in Settings, switches to it, types, holds a key and
takes screenshots; pixel runs were read off those. `KeyboardGeometryTests`
pins the numbers that came out of it: the room above the keys, the landscape
keys, the card's overhang, the popup's size, the equal suggestion cells.

A physical phone is still needed for the parts a simulator cannot show:
haptics, rollover at real typing speed, the edge delay, how the strip looks
in real apps with and without the iOS 26 band, and whether the card over the
top row reads as the keyboard's own.

To see the keyboard without the band, give the scratch app's field an
`inputAccessoryView`.
