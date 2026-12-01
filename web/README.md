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

The Android product images in `assets/screenshots/` are 576×1280 captures
from a physical device running the current Android app. The website frames
them with CSS and does not load media from GitHub at runtime.

The Open Graph card is `assets/og-image.png` (1200×630), drawn from
`assets/og/src/og-default.html` in the same paper language as VocaMac and
VocaHQ: warm paper, one green accent, editorial type, and iPhone plus Android
mocks with SVG keyboards. Serve the site and open `/assets/og/src/og-default.html`
to proof the source at native size before re-rasterizing the PNG.

## Product screenshots and walkthrough

The hero and explorer explicitly label both Android and iPhone images as real
app screenshots. The iPhone originals are August 2026 beta captures; the page
states that screens may vary by version. PNG source pixels remain unchanged.
The screenshot explorer works without JavaScript by displaying every figure.
With JavaScript it exposes platform and screen selectors plus an accessible
native image dialog (Escape closes it and restores focus).

| Asset | Original capture | Content |
| --- | --- | --- |
| `iphone-keyboard.png` | `IMG_9359.PNG` | Keyboard listening in Notes |
| `iphone-dictate.png` | `IMG_9358.PNG` | App with a finished sample transcript |
| `iphone-models.png` | `IMG_9360.PNG` | On-device transcription settings |
| `iphone-handoff.png` | `IMG_9410.PNG` | App recording and return instructions |
| `iphone-inserted.png` | `IMG_9362.PNG` | Notes with inserted sample text |

## Device frames and motion

The captures are unmodified, so the CSS supplies the hardware around them.
`.product-screen` (and the install panes' `.phone-frame`) draws the rail as
layered flat inset rings — the stylesheet has no gradients and a test enforces
that — and takes its silhouette from a `device-ios` or `device-android` class:
iOS is rounder, with a volume rocker on the left and a side button on the
right; Android is squarer and stacks power over volume on the right. Radii are
percentages so one rule covers the hero, the explorer, and the install panes.
An iOS capture already contains the Dynamic Island, because the system draws
around the cutout; an Android capture does not contain its punch-hole, so the
frame draws one (`.device-hole`). Frame heights follow the image, so a capture
is never letterboxed or cropped. Any new screenshot needs the matching
`device-*` class.

## Visual-first home page

The home page says less and shows more: it stays under 600 words of main
content (`npm run check` counts them the way the other Voca sites do), with
four FAQs. Longer reference material lives on `/iphone/` and `/android/`.

Motion follows the same rules as the rest of the Voca family:

- Every loop (the hero walkthrough, the Tap / Speak / Done cards, the privacy
  route, the repository tree, the word ribbon, the device float) runs only
  under `.is-playing`, which `script.js` adds while that block is on screen
  and the tab is visible. A check fails any `infinite` animation that is not
  scoped to `.is-playing`.
- A visible **Pause motion** button freezes all of it, the video included.
- The markup and base CSS are the final frame. With JavaScript off, or with
  `prefers-reduced-motion: reduce`, nothing loops, the button stays hidden,
  and both the privacy routes and both install panes show.
- Animated illustrations are `aria-hidden` or a single `role="img"` with an
  `aria-label`.

Scroll reveals, the reading-progress rail, the nav scrollspy, the pointer
tilt on the hero devices and the explorer cross-fade are decorative too and
are switched off by the `prefers-reduced-motion` block. Every explorer figure
shows with JavaScript off, and the enlarge chip only hides behind hover where
hovering exists.

`assets/demo/iphone-walkthrough.mp4` is a **screenshot walkthrough**, not a live
screen recording or a latency benchmark. It is 15 seconds, H.264/yuv420p,
1280×720, silent, and encoded with fast start. It loops, muted, inside the
hero iPhone frame: CSS scales the slide so only its iPhone capture shows
(`.walkthrough-loop`; the crop numbers assume the capture box in
`assets/demo/src/walkthrough.html`, so update both together). It has no
`autoplay` attribute and `preload="none"`; `script.js` starts it only on
screen with motion allowed and pauses it off screen, in a hidden tab, or on
Pause motion. Until it plays, and under reduced motion, the frame shows
`iphone-inserted.png`, the walkthrough's last step. A local poster, English
WebVTT captions, and an HTML text alternative accompany it. No microphone audio
or personal chat recording is included. The screenshots use demonstration text
already present in the selected captures.

To rebuild: serve the site, open `assets/demo/src/walkthrough.html?step=1`
(and `step=2`, `step=3`) at exactly 1280×720 with device scale factor 1, then
capture PNGs named `slide-0.png` through `slide-2.png` in a temporary directory.
Encode with FFmpeg (replace the input path with that directory):

```sh
ffmpeg -framerate 1/5 -i /tmp/vocaphone-frames/slide-%d.png -t 15 -r 24 \
  -c:v libx264 -preset slow -crf 21 -pix_fmt yuv420p \
  -movflags +faststart -an assets/demo/iphone-walkthrough.mp4
cp /tmp/vocaphone-frames/slide-0.png assets/demo/iphone-walkthrough-poster.png
```

Update the captions and HTML text alternative if the sequence changes. Recheck
all six platform/screen combinations, image dialog focus and dismissal, video
playback and Pause motion, both switches, and mobile navigation. Verify the
homepage, iPhone guide, device setup, Android sideload, and privacy routes at
desktop and narrow mobile widths before delivery.
