# VocaPhone website

The public VocaPhone website is a dependency-free static site.

```sh
cd web
npm run check
npm run dev
```

Then open `http://127.0.0.1:4173/`. The iPhone setup guide is available at
`http://127.0.0.1:4173/iphone/`, the Android sideload page at
`http://127.0.0.1:4173/android/`, and the consumer privacy page at
`http://127.0.0.1:4173/privacy/`.

The site uses only local brand assets and system fonts. Public Android install
and download CTAs point at the Google Play listing
(`https://play.google.com/store/apps/details?id=com.vocahq.vocaphone`). The
Android sideload page (`/android/`, also the footer's "releases" link) pins a
GitHub release tag as the sideload path, where the release includes the APK
and its verification files. The home page shows the same version in its
install block and links to `/android/` rather than repeating the APK steps. New
Android tags are `android/v*`; **move that pin when you cut the next Android
release people should sideload** (see [releasing.md](../docs/releasing.md)).
`npm run check` asserts both the Play URL and the tag those pages link to, so a
stale pin fails there rather than on the live site.

They deliberately do not use `/releases/latest`, which the check forbids.
GitHub resolves it to the newest release that is not a prerelease, so while
this project ships prereleases between releases it can land on the releases
index rather than on a page carrying an APK.

## Deployment

GitHub Actions deploys `web/` to Pages on every push to `main` that touches
this directory (see `.github/workflows/pages.yml`). Set Pages source to
**GitHub Actions**, then add the custom domain in repo Settings → Pages.

- Site directory: `web`
- Check command: `npm run check`
- Publish directory: `web`, minus the files that exist for developers rather
  than visitors
- Canonical URL expected by metadata: `https://vocaphone.vocahq.com/`

`.github/actions/stage-site` drops `README.md`, `package.json`, `tests/` and
`.htmlvalidate.json` before the upload; the first three used to be reachable on
the live site. It removes named exceptions rather than listing what to publish,
so a new asset ships by default: a stray file on the site is a better failure
than a 404 on a page someone is reading. `CNAME`, `robots.txt` and `sitemap.xml`
stay — Pages needs the first for the custom domain and crawlers want the others,
so "nothing links to it" does not decide this.

`/`, `/iphone/`, `/iphone/device-setup/`, `/android/`, and `/privacy/` must
resolve as HTML routes.

Every product image and clip lives in `assets/media/` (see below). The site
does not load media from GitHub or any other host at runtime.

The Open Graph card is `assets/og-image.png` (1200×630), drawn from
`assets/og/src/og-default.html` in the same paper language as VocaMac and
VocaHQ: warm paper, one green accent, editorial type, and iPhone plus Android
mocks with SVG keyboards. Serve the site and open `/assets/og/src/og-default.html`
to proof the source at native size before re-rasterizing the PNG.

## The home page

The page is demo-led: it shows the app doing the thing and keeps the prose
short. In order:

1. **Hero**: the wordmark, "talk. it types.", Google Play and TestFlight
   buttons, and a stage with a real Android capture between a "you say"
   bubble (the words spoken into the capture) and the fixes the app made.
2. **Say it, see it** (`#see-it`): spoken punctuation, spoken corrections,
   punctuation repair, Writing check and personal settings, each a pair of
   chat bubbles (what was said or typed, what VocaPhone wrote) beside a real
   clip or capture. The punctuation examples are cases from
   `assets/dictation/` (the fixtures both ports test against), not invented.
3. **Privacy** (`#privacy`): on this phone vs. your own VocaGateway, with
   the real Settings switch.
4. **Models** (`#models`), **both phones** (`#phones`), **install**
   (`#install`), four FAQs, the Voca family strip, and a wordmark footer.

`npm run check` keeps the prose under 600 words (chat bubbles, the
punctuation test cases and the hero's list of fixes are demo text, and the
whole page stays under 720), with four FAQs. Longer reference material lives
on `/iphone/` and `/android/`.

Light and dark both follow the system (`prefers-color-scheme`); every colour
is a token on `:root`, redefined in one dark block. The surfaces stay flat:
no gradients, which a check enforces.

## Media

All media are real captures of the current app (`main` at a022ed05), made on
an iPhone 17 Pro simulator (iOS 26.5, 1206×2622) and a Pixel 8 emulator
(Android 16, 1080×2400) with the on-device Parakeet Unified 0.6B English
model. Speech was synthesized with macOS `say` and fed to the app's capture
path through a temporary, uncommitted debug hook; every transcript is what
the model and the app produced from that audio. Nothing was typed in its
place. The original captures and their manifests are kept outside the repo.

| File | Source capture | Shows |
| --- | --- | --- |
| `hero-android-dictation.mp4` | `android-keyboard-dictation-flow.mp4` | Keyboard in Messages: listen, transcribe, insert "Hey Sam, running 10 minutes late. Can we push the call to 3:30? Thanks!" About 6 s of the emulator's transcribing spinner was cut, which the page says |
| `say-punctuation-iphone.mp4` | `ios-clip-spoken-punctuation.mp4` | "hi sam comma are you free question mark" → "Hi Sam, are you free?" (real time) |
| `say-correction-android.mp4` | `android-keyboard-spoken-correction.mp4` | "let's meet tuesday, no, wednesday" → "Let's meet Wednesday." (real time) |
| `writing-check-android.mp4` | `android-keyboard-writing-check-accept.mp4` | Keyboard Writing check: accept "they're", accept "tomorrow", "Looking good!" |
| `dictation-settings-iphone.webp` | `ios-settings-dictation-output.png` | Dictation settings: style, clean up, spoken punctuation, numbers |
| `custom-words-android.webp` | `android-settings-custom-words.png` | Personal dictionary: Ines, Parakeet, VocaPhone |
| `source-switch-android.webp` | `android-settings-home.png` | Settings: This phone / Gateway |
| `models-iphone.webp`, `models-android.webp` | `ios-model-picker-all.png`, `android-models.png` | Model pickers |
| `intro-iphone.webp`, `intro-android.webp` | `ios-onboarding-intro.png`, `android-onboarding-pitch.png` | "Dictate into any app" (also the `/iphone/` and `/android/` heroes) |

Each clip has a `-poster.webp` (its last frame) and an English `.vtt`
captions track. Keyboard clips are cropped to the lower part of the screen
(conversation, field and keyboard), so the empty Messages header, the To:
field and the status-bar clock stay out of frame; the frames on the page are
labelled "real capture" with their platform and app. Full-screen captures sit
in a CSS phone frame, which draws the Dynamic Island or punch-hole camera that
a simulator or emulator screenshot does not contain.

The home page weighs about 0.85 MB in total (0.73 MB of media, videos included), and the
clips are only fetched when they are about to play (`preload="none"`).

### Re-shooting

1. Capture new stills and clips at native resolution (iOS simulator:
   `xcrun simctl io booted recordVideo`; Android emulator: `adb shell
   screenrecord`, then re-encode to constant 30 fps). Keep demo text only:
   no real contacts, addresses, gateway URLs or tokens.
2. Rebuild `assets/media/` with FFmpeg and `cwebp`. The crops below assume
   1206×2622 (iOS) and 1080×2400 (Android) sources:

   ```sh
   # clips: crop to the keyboard area, scale, H.264, fast start, no audio
   ffmpeg -i in.mp4 -vf "crop=1080:1620:0:780,scale=640:-2:flags=lanczos,fps=30,format=yuv420p" \
     -c:v libx264 -preset slow -crf 24 -movflags +faststart -an out.mp4      # Android
   ffmpeg -i in.mp4 -vf "crop=1206:1362:0:1260,scale=640:-2:flags=lanczos,fps=30,format=yuv420p" \
     -c:v libx264 -preset slow -crf 24 -movflags +faststart -an out.mp4      # iPhone
   # poster: the clip's last frame
   ffmpeg -sseof -0.2 -i in.mp4 -vf "<same crop>,scale=640:-2" -frames:v 1 -update 1 poster.png
   cwebp -q 80 -m 6 poster.png -o out-poster.webp
   # stills: 2x their display width at most
   magick in.png -resize 600x still.png && cwebp -q 82 -m 6 still.png -o still.webp
   ```

3. Update each clip's `.vtt` captions, its screen-reader description in the
   figure caption, and, for the hero, `data-cues` on the video (start of
   listening, start of transcribing, insertion, in seconds) and the
   `#hero-demo-text` alternative.

## Motion

Motion follows the same rules as the rest of the Voca family:

- Every loop (the hero waveform, the footer caret) runs only under
  `.is-playing`, which `script.js` adds while that element is on screen and
  the tab is visible. A check fails any `infinite` animation that is not
  scoped to `.is-playing`.
- Clips have no `autoplay` attribute. `script.js` plays a clip only while it
  is on screen, the tab is visible, motion is allowed and not paused.
- A **Pause motion** button in the menu bar freezes all of it, videos
  included.
- The markup and base CSS are the final frame. With JavaScript off, or with
  `prefers-reduced-motion: reduce`, nothing plays, the button stays hidden,
  every clip shows its last frame, and the hero shows every word and every
  fix. While the hero clip plays, its bubble and fixes follow it (`data-phase`
  on the stage); paused, they return to the final state.
- Animated illustrations are `aria-hidden` or a single `role="img"` with an
  `aria-label`.

Scroll reveals are decorative too: they only hide content once script has
marked the page, a timer shows everything regardless, and the
`prefers-reduced-motion` block switches them off.

Verify the homepage, iPhone guide, device setup, Android sideload, and privacy
routes at 1440, 1024, 768 and 390 px, in light and dark, with reduced motion
on and off, before delivery.
