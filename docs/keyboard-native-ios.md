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
| Landscape keys (iOS 26) | 27.3 pt tall, 8 pt apart, 6 pt columns, x 79–795 | 30 pt, 6 pt apart, 5 pt columns, x 81–793 | Apple's, to within 0.7 pt |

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
- The glass buttons in the strip are 38 pt (32 before): 2 pt of the strip above
  them, so they clear whatever sits on top, and 2 pt into the 6 pt gap below.
  In landscape they are 40 pt. Each answers over a cell 46 pt wide (48 in
  landscape) and the strip's full height; the gap under the strip still belongs
  to the keys. While a dictation is open, cancel and finish are 44 pt. Nothing
  in the row gives way but the words in its middle.
- iOS 27 has a double-tap helper of its own on the keyboard's window. It claims
  touches in the top 14 pt or so and leaves only UIKit's controls alone, so the
  top third of our buttons did nothing. `KeyboardStack.keepSystemTapsOut`
  switches it off while UIKit picks the recognizers for a touch on the strip,
  and on again straight after.
- A 320 pt keyboard (Display Zoom on a small iPhone) keeps every button too:
  the circles stay 38 pt and the cells narrow to 44.
- Whatever a button of the strip or a panel does, a letter still held on the
  keys is typed first (`StripAction`). As the action runs, not as the finger
  lands: the letter would change the strip under the finger.
- Paste is Apple's own control, so iOS asks nothing. It draws a blank box if
  its label is too large for its height (17 pt text needs 40 pt), so
  `PasteControlHost.labelSize` picks the size, and it is given opaque colours
  that match the glass around it.
- A keyboard process iOS has just started gets no clipboard, even with Full
  Access, until an app next brings the keyboard up (iOS 27.3). Paste stays lit
  then, and a tap says to hold the text field instead.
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
  left-aligned capsules in a scrolling row. More than three, or a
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
  can only run on the main thread and takes 10–35 ms. It is not asked about a
  word the dictionary knows, or for completions the word list already has. Its
  first use loads the system's dictionaries, 136 and 323 ms in two runs, so it
  waits for three seconds without a key.
- The row's words are native labels that take new text (`CandidateCells`). As a
  SwiftUI row each letter rebuilt the buttons. Measured while typing on an
  iPhone 14 Pro, iOS 27.3, Release build, about 190 keys in each run:

  | Main thread, per touch | Before | After |
  | --- | --- | --- |
  | Whole turn, median | 18.6 ms | 10.1 ms |
  | Turns over 16 ms | 86 of 124 | 5 of 139 |

  Both include the cost of the test's own accessibility session.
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
- Two emoji share that cell when two fit ("sad": 😢 😭). The rules are in
  [Emoji suggestions](architecture.md#emoji-suggestions).
- Nothing in the row cross-fades.

What the row chooses (`SuggestionRanker`):

- One order for everything the list, the next-word table and the user's own
  words have to offer: how common the word is, whether it often follows the
  word before, and how much this person uses it. "see yo" is "you", "new yo" is
  "York". Words that still fit keep their order from one key to the next.
- A slip in the beginning still leads to the word: "tomprr" offers "tomorrow".
  Neighbouring keys, doubled, missing, extra and swapped letters are looked for
  from the third letter, priced by where the finger landed in its key. A word
  that starts with exactly what was typed comes first unless the other is far
  likelier.
- Learned words are ranked with the rest. Three of them used to take the whole
  row from their first letter on. Text replacements and custom words wait for
  the second letter: "o" had "On my way!" on every iPhone.
- Words are written as people write them: "I", "don't", "Monday", and with the
  capital they were started with. Picking "hello" for "Hel" used to lose it.
- The word before counts while a word is being typed. The engine used to take
  the half-typed word itself for the word before, so it never did. A table of
  two-word contexts (`en-trigrams.txt`) and lines for the start of a sentence
  (`<s>`) and for any word (`<*>`) are used when the data has them.
- At the start of a message or sentence the row offers the data's `<s>` line, or
  "I", "The" and "We" without one, and after a comma "I", "and" and "but". It was
  empty there. One-time-code and password chips still come first in an empty
  field.
- The words offered next are in the case the keys show: lowercase once Shift is
  turned off, capitals under Caps Lock.
- The word list and the next-word table are flat arrays, not dictionaries of
  strings, and are read off the main thread.

`SuggestionQualityTests` types 80 made-up messages through the engine and counts
how often the word is in the row's three places. The system checker is silenced,
so only the keyboard's own data is measured. Run
`just ios test VocaPhoneTests/SuggestionQualityTests` before and after a change
to the ranking or the data, and read its `SUGGESTIONS` lines.

Before is the old ranking on the same word files.

| Word in the row | Before | After |
| --- | --- | --- |
| At the start of a sentence | 0% | 30.0% |
| Next word | 29.3% | 41.5% |
| After 1 / 2 / 3 letters | 38.7 / 64.5 / 90.1% | 56.4 / 69.5 / 90.4% |
| Completion, spelled as it should be written | 51.7% | 69.3% |
| Slip in the beginning, at once | 0% | 97.9% |
| Whole-word typo, at once (all of them a moment later, before and after) | 0% | 100% |
| Keys saved by tapping | 49.4% | 55.0% |

## Keys

- Light keys were opaque white. Apple's are white at about 80%, so the panel's
  colour comes through; ours now match (measured over black, white and magenta
  backgrounds).
- The popup above a pressed key was narrower and shorter than Apple's. It now
  overhangs the key by 12.3 pt a side and rises 66 pt above the key's top edge
  where there is room, which are Apple's numbers; it has no shadow on iOS 26,
  and its dark fill is Apple's.
- Columns are Apple's: 6 pt between keys, the first 6.67 pt from the edge. On
  the number and symbol planes the third row keeps Shift's and Delete's width
  for its outer keys, with five wide keys between them. That row is the same for
  every alphabet, as Apple's is: in Russian, Shift is one column wide on the
  letters and `#+=` still 45 pt on the numbers.
- Letters follow Bold Text as Apple's do: regular, one step up to medium with
  the setting on. UIKit alone would make them semibold. `UIFontMetrics.scaledFont`
  is not used: it rounds sizes to whole points and, on iOS 27, bolds a font that
  was already right. Digits and punctuation are medium.
- iOS 27 differs from iOS 26 and is looked up apart (`AppleKeyboard`): where a
  character sits on its key, a light key that lets less of the panel through
  (90%, not 80%), and landscape keys 31.67 pt tall instead of 27.33. Measured
  on an iPhone 14 Pro with 27.3 and in the simulator with 26.5.

## Touch

- **Rollover.** Typing fast puts the next finger down before the last one is
  up. Apple types the first key at that moment; we waited for the lift, so two
  quick letters could come out in the wrong order or one could be lost if the
  first finger slid. A held letter, digit, symbol or space is now typed when
  another finger lands.
- **Leaning towards the expected letter.** A finger that lands just over the
  line between two letters now types the one the word is asking for, as on
  Apple's keyboard: "r", "i", then the edge of "h" next to "g" is "rig". It is
  worked out from how common the words are that go on from what is typed and
  from the words before (`TypingWordList.nextLetterOdds`,
  `KeyHitMap.likelihood`). The old version moved the line by 3 pt at most.
  - The middle of a key, about three fifths of it each way, always types what
    it shows. Only letters are weighed: space, Shift, Delete and the digits
    stay where they are drawn.
  - The first letter after a delete is taken as pressed, so a wrong guess is
    not repeated. So is everything in fields for links, addresses, usernames
    and passwords, and on layouts the word list does not serve.
  - With two fingers down at once the new key used to be chosen before the
    held one had been typed, so the guess was one letter behind.
  - `TouchLeaningTests` types the held-out sentences of `tools/suggestions`
    with simulated misses. Apple's own reaches about as far: of six words tried
    on both, five gave way at the same point, to within 3 pt.
- **Taps that land low.** The same points were tapped on both keyboards (iPhone
  14 Pro, iOS 27.3). Side by side the lines between letters are where Apple's
  are. Between rows Apple's line is 4.5 pt under the middle of the gutter, 1 pt
  above the next row's keys, because fingers land lower than they aim; ours ran
  through the middle. It is Apple's now (`KeyHitMap.lowTouch`).
- **Fingers that roll.** A thumb slides a little as it presses. Apple keeps the
  letter it landed on for 16 pt of that and gives it up at 18, wherever on the
  key it landed. Ours measured from the key's edge, so a thumb that landed 12 pt
  off the middle lost its letter after 11 pt. It now has to travel 17 pt as well
  (`KeyHitMap.roll`).
- **Haptic on touch-down.** The tap came when the key was released. It now
  comes when the finger lands, with the click, as on Apple's keyboard.
- **Keys at the screen edge.** iOS holds back touches near the left and right
  edges for its own gestures, which makes `q`, `a`, `p` and `l` feel late. The
  keyboard now turns that delay off for its window.
- **The outer 3 pt.** iOS gives nobody a touch on a clear pixel, and the
  keyboard's own view, which is all there is in the last 3 pt at each side, was
  clear. A thumb there typed nothing. It is painted a thousandth now.
- **The space-bar cursor** goes as far as Apple's. Characters moved, on an iPhone
  14 Pro with iOS 27.3:

  | Drag | Apple | Before | Now |
  | --- | --- | --- | --- |
  | 60 pt at 40 pt/s | 6 | 3 | 7 |
  | 90 pt at 100 pt/s | 11 | 6 | 11 |
  | 90 pt at 250 pt/s | 14 | 8 | 13 |
  | 120 pt at 600 pt/s | 31 | 29 | 34 |
  | 120 pt at 1,200 pt/s | 37 | 33 | 35 |
- **A swipe that matches no word** used to type nothing. It now types the key
  the finger started on.

## Text rules

- **iOS 27 is silent about our own typing.** `textDidChange` is not called for
  the keyboard's own edits there (iPhone 14 Pro, 27.3), and Shift, Undo and
  Writing check were settled in it: after "so. " the next letter stayed
  lowercase. Every edit goes through `insertIntoDocument` and
  `deleteFromDocument`, and nothing else may. After an event that edited, Shift
  is settled at once, from the text already read for the key; the rest waits for
  a 200 ms pause, a second at most (`TextChangeFollowUp`), and is done without
  the call. It used to wait 30 ms, which put a dozen questions to the app
  between two quick letters, where the next finger waits for them. The field is noted before its first edit, or that edit
  would look like a new field and lose its Undo and its double space.
- **The automatic space.** A tapped suggestion or a swiped word leaves a space
  behind it. Closing punctuation typed next takes that space back ("hello.",
  not "hello ."), but only while the text on both sides of the cursor is as the
  keyboard left it and nothing is selected. A closing quote needs an open one of
  the same kind on the line; where a language may write them the other way round
  („, ‚, »…«) the space stays. So it does after a snippet longer than the text
  the app shows the keyboard.
  French keeps the space before `; : ! ? »`. A second space straight after
  gives ". ", as after a typed space.
- **Selected text.** Whatever is typed, swiped or picked replaces the selection
  and leaves the letters before it: picking "hello" after "hel" adds "lo". The
  word before it is not corrected, nothing is learned, and nothing else counts
  characters back from the cursor while text is selected.
- **Swipe after a typed word** starts a new word: "I" and a swiped "am" are
  "I am". Nothing is added inside a word, after an opening bracket, a hyphen, a
  slash, `@` or `#`, or in address, link and username fields.
- **Autocorrect also fires before** `)`, a closing quote and `/`, after a word of
  two letters or more that follows a space, or one bracket or quote that does.
  Before `)`, that bracket has to be open on the same line. Everything else may
  be code and is left alone: `f(x, teh)`, `[(teh)`, paths, "(i)" and "w/", but
  also “(teh)”.
- **Address, link and username fields** (`.emailAddress`, `.URL` and the same
  content types) never change what was typed by themselves, the user's own
  shortcuts, smart punctuation and ". " for two spaces included. Suggestions are
  still offered. Web search is corrected as before.
- **The bottom row** has the keys Apple's has, in the same order and widths:

  | Field | After `123` and the globe |
  | --- | --- |
  | Text, search, and all of a web page's other text fields | space, Return |
  | `.emailAddress` | space, `@`, `.`, Return |
  | `.URL` | `.`, `/`, `.com`, Return, with no spacebar |
  | `.webSearch` (Safari's address bar), iOS 26 | space, `.`, a narrower Go |
  | `.webSearch`, iOS 27 | space, Go |
  | `.twitter` | space, `@`, `#`, Return (Apple drops Return) |

  Every one of them but `.asciiCapable` also has the smiley key after `123`, a
  letter and a quarter wide, as Apple's does when the globe is under the
  keyboard. It is left out where Space would fall under two and a half letters.

  Measured in Safari and in native fields on iOS 26.5. On iOS 27.3 email and
  URL fields were measured; Safari's row there is as seen on an iPhone, not
  measured. The 123 page is always the plain row and has `.` and `/`. Holding
  `.` or `.com` offers other domains. An iPad's address fields keep `/` and `.`.
- **Latin letters where they are needed.** `.asciiCapable`, `.emailAddress` and
  `.URL` fields open on the saved layout if it is Latin, else on the first
  Latin one turned on, else on English. The saved choice does not change.
- **The decimal pad** types the region's decimal separator.

## Emoji

iOS gives a third-party keyboard no way to open Apple's emoji keyboard, so the
smiley key opens a page of our own with Apple's measurements. Taken on an
iPhone 14 Pro (393 pt, iOS 27.3) and an iPhone 17 simulator (402 pt, iOS 26.5):

| | iOS 27 | iOS 26 |
| --- | --- | --- |
| Taller than the letters | 52 pt | the same is used |
| Search field | 40 pt pill, 9 pt from the sides, 94 pt above the keys' top | same |
| Rows, and columns apart | 4, 52 × 52 pt | 5, 38.5 × 46 pt |
| Emoji | 38 pt | 32 pt |
| Category headings | none | 12 pt capitals |
| Tabs | ABC, 9 categories, Delete; a 30 pt circle behind the chosen one | same |

- Ours is 58 pt taller than the letters, not 52: an app whose composer hangs on
  the keyboard gets no band from iOS, and the field would touch the edge.
- Smileys and people are one category, as on Apple's. What is used most comes
  first, once there is something in it.
- Searching puts the letters back under one row of results, with a blue tick
  for Return and no smiley key. Before anything is typed the row shows what is
  used most. Whole words come first, then an emoji's own name, then its other
  words, so the order is not always Apple's.
- Apple's stickers and Genmoji are not offered. iOS has no way to ask for them.

## Accents and held keys

- The accent row puts the key's own character over the key and opens to the
  side with room, so near the right edge it runs right to left. It follows the
  finger only after 8 pt of movement.
- Nothing can be drawn above the keyboard's top edge, so over the top row the
  accent row is as tall as the room there. Its cells narrow from 40 pt to 30 pt
  before the row uses both sides of the key; nine options fit on a 375 pt phone,
  in one-handed mode too, where the row may cover the empty strip.
- The accent under the finger is marked in grey, as Apple's is, not in green.
- The row's letters are 21 pt where the keys' are 24.5 pt, as Apple's are.
- On iOS 27 a held key is Apple's grey: 229 in light and 105 in dark.
- Accents work in landscape. Only the magnified preview is off there.
- Shift held down types capitals until it is let go. 123 held down stays on
  numbers while symbols are typed, and returns to letters when it is let go. A
  letter pressed under Shift is a capital whichever finger lifts first; 123 let
  go before anything was typed was a tap, and stays on numbers.
- Digits and symbols roll over like letters. The apostrophe does not, because
  it sends the keyboard back to letters.

## VoiceOver

- Shift has a custom action that turns caps lock on and off.
- When space is about to change a word, that is read out once typing has paused
  for 0.6 s. No other suggestion change is announced.

## Memory

- iOS keeps one keyboard process for many fields and gives it about 77 MB
  (iPhone 14 Pro). Two views outlive a closed keyboard's controller, SwiftUI's
  hosting view and the root view UIKit holds, so a closing keyboard empties
  both. Whole, they cost 1.5 to 2.6 MB each time one opened.
- Below 25 MB free the system spell checker is let go. Autocorrect goes on with
  the dictionaries the keyboard already has loaded, and the checker comes back
  after five seconds with 35 MB free or thirty with 28 MB.
- `KeyboardSurfaceMemoryTests` opens and closes 20 keyboards and allows 0.5 MB
  each.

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
