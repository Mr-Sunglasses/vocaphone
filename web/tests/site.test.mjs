import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const siteRoot = fileURLToPath(new URL("..", import.meta.url));
const html = readFileSync(join(siteRoot, "index.html"), "utf8");
const iphoneHtml = readFileSync(join(siteRoot, "iphone/index.html"), "utf8");
const deviceSetupHtml = readFileSync(join(siteRoot, "iphone/device-setup/index.html"), "utf8");
const privacyHtml = readFileSync(join(siteRoot, "privacy/index.html"), "utf8");
const androidHtml = readFileSync(join(siteRoot, "android/index.html"), "utf8");
const sitemap = readFileSync(join(siteRoot, "sitemap.xml"), "utf8");
const css = readFileSync(join(siteRoot, "styles.css"), "utf8");
const script = readFileSync(join(siteRoot, "script.js"), "utf8");

function heroActions(source) {
  const match = source.match(/<div class="hero-actions">[\s\S]*?<\/div>/);
  assert.ok(match, "hero actions missing");
  return match[0];
}

function pngDimensions(buffer) {
  assert.equal(buffer.toString("ascii", 1, 4), "PNG", "asset must be a PNG");
  return {
    width: buffer.readUInt32BE(16),
    height: buffer.readUInt32BE(20),
  };
}

function androidInstallBlock(source) {
  const match = source.match(
    /<article class="install-card install-pane reveal" id="install-android"[\s\S]*?<h3>Android<\/h3>[\s\S]*?<\/article>/,
  );
  assert.ok(match, "Android install card missing");
  return match[0];
}

// Visible words in <main>, counted the way the other Voca sites count them:
// every text node, decorative or not, with inline SVG markup dropped.
function mainWordCount(source) {
  const body = source
    .slice(source.indexOf("<main"), source.indexOf("</main>"))
    .replace(/<svg[\s\S]*?<\/svg>/g, " ")
    .replace(/<[^>]+>/g, " ");
  return body.split(/\s+/).filter(Boolean).length;
}

const PLAY_LISTING =
  "https://play.google.com/store/apps/details?id=com.vocahq.vocaphone";
const ANDROID_TAG =
  "https://github.com/VocaHQ/vocaphone/releases/tag/android/v0.2.9";

function htmlBlock(source, pattern, label) {
  const match = source.match(pattern);
  assert.ok(match, `${label} missing`);
  return match[0];
}

function hrefsContaining(source, needle) {
  return [...source.matchAll(/href="([^"]+)"/g)]
    .map((match) => match[1])
    .filter((href) => href.includes(needle));
}

test("page has one clear title and a landmark structure", () => {
  assert.match(html, /<title>VocaPhone: voice typing that stays yours<\/title>/);
  assert.equal((html.match(/<h1\b/g) || []).length, 1);
  assert.match(html, /<main id="main-content">/);
  assert.match(html, /<nav[^>]+aria-label="Main navigation"/);
});

test("ties the app to the author's Person node and the VocaHQ organization", () => {
  const personId = "https://jatinkrmalik.com/about/#person";
  // Exact array membership; `.includes` on a URL string trips CodeQL's substring-sanitization check.
  const lists = (urls, url) => urls.some((entry) => entry === url);
  const blocks = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map(
    (match) => JSON.parse(match[1]),
  );
  const app = blocks.find((block) => block["@type"] === "MobileApplication");
  assert.ok(app, "MobileApplication JSON-LD missing");
  for (const role of ["author", "creator"]) {
    assert.equal(app[role]?.["@id"], personId, `app ${role}`);
  }
  assert.ok(lists(app.author.sameAs, "https://www.wikidata.org/wiki/Q142178778"), "app author sameAs");
  assert.equal(app.publisher?.["@id"], "https://vocahq.com/#organization");
  assert.equal(app.publisher?.name, "VocaHQ");
});

test("in-page links have matching section ids", () => {
  const anchors = [...html.matchAll(/href="#([\w-]+)"/g)].map((match) => match[1]);
  for (const anchor of anchors) {
    assert.match(html, new RegExp(`id="${anchor}"`), `Missing #${anchor}`);
  }
});

test("document ids are unique", () => {
  const ids = [...html.matchAll(/\sid="([\w-]+)"/g)].map((match) => match[1]);
  assert.equal(new Set(ids).size, ids.length);
});

test("on-device transcription is the primary product promise", () => {
  assert.match(html, /private speech-to-text, running on your phone/i);
  assert.match(html, /no gateway is required/i);
  assert.match(html, /audio stays on this phone/i);
  assert.match(html, /gateway optional/i);
});

test("VocaGateway is presented as an explicit optional path", () => {
  assert.match(html, /two paths/i);
  assert.doesNotMatch(html, /two local paths/i);
  assert.match(html, /Mac, Linux machine, or home server/i);
  assert.match(html, /trusted LAN, an encrypted private\s+network, or HTTPS/i);
  assert.match(html, /href="https:\/\/vocagateway\.vocahq\.com"/);
  assert.match(html, /href="https:\/\/github\.com\/VocaHQ\/vocagateway"/);
  assert.match(
    html,
    /self-host\s+<a href="https:\/\/vocagateway\.vocahq\.com">VocaGateway<\/a>/,
  );
  assert.match(html, /<a href="https:\/\/vocagateway\.vocahq\.com">VocaGateway<\/a>/);
  assert.doesNotMatch(
    html,
    /<a href="https:\/\/github\.com\/VocaHQ\/vocagateway">VocaGateway<\/a>/,
  );
  assert.doesNotMatch(html, /no gateway\. no catch/i);
  assert.doesNotMatch(html, />no gateway needed</i);
});

test("language availability stays tied to the selected model", () => {
  assert.match(html, /54 language choices/i);
  assert.match(html, /support depends on model/i);
  assert.match(html, /filtered to what your selected model can\s+actually transcribe/i);
});

test("all local image assets exist", () => {
  const localImages = [...html.matchAll(/(?:src|href)="(assets\/[^"]+)"/g)].map(
    (match) => match[1],
  );
  for (const asset of localImages) {
    assert.ok(existsSync(join(siteRoot, asset)), `Missing ${asset}`);
  }
});

test("production metadata is complete", () => {
  assert.match(html, /rel="canonical" href="https:\/\/vocaphone\.vocahq\.com\/"/);
  assert.match(html, /property="og:url" content="https:\/\/vocaphone\.vocahq\.com\/"/);
  for (const tag of [
    /property="og:type" content="website"/,
    /property="og:locale" content="en_US"/,
    /property="og:site_name" content="VocaPhone"/,
    /property="og:image" content="https:\/\/vocaphone\.vocahq\.com\/assets\/og-image\.png"/,
    /property="og:image:secure_url"\s+content="https:\/\/vocaphone\.vocahq\.com\/assets\/og-image\.png"/,
    /property="og:image:type" content="image\/png"/,
    /property="og:image:width" content="1200"/,
    /property="og:image:height" content="630"/,
    /property="og:image:alt"\s+content="VocaPhone on Android and iPhone. Voice typing that stays yours, on-device first with an optional gateway"/,
    /name="twitter:card" content="summary_large_image"/,
    /name="twitter:title" content="VocaPhone: voice typing that stays yours"/,
    /name="twitter:image" content="https:\/\/vocaphone\.vocahq\.com\/assets\/og-image\.png"/,
    /name="twitter:image:alt"\s+content="VocaPhone on Android and iPhone. Voice typing that stays yours, on-device first with an optional gateway"/,
  ]) {
    assert.match(html, tag);
  }

  for (const tag of [
    /property="og:site_name" content="VocaPhone"/,
    /property="og:locale" content="en_US"/,
    /property="og:image" content="https:\/\/vocaphone\.vocahq\.com\/assets\/og-image\.png"/,
    /property="og:image:secure_url"\s+content="https:\/\/vocaphone\.vocahq\.com\/assets\/og-image\.png"/,
    /property="og:image:type" content="image\/png"/,
    /property="og:image:width" content="1200"/,
    /property="og:image:height" content="630"/,
    /name="description"\s+content="Join the public TestFlight, or build from source, then install the keyboard and run speech-to-text on your iPhone\."/,
    /property="og:image:alt"\s+content="VocaPhone on Android and iPhone, on-device first with an optional self-hosted gateway"/,
    /property="og:description"\s+content="Join the public TestFlight, or build from source, then install the keyboard and run speech-to-text on your iPhone\."/,
    /name="twitter:title" content="Install VocaPhone on iPhone"/,
    /name="twitter:description"\s+content="Join the public TestFlight, or build from source, then install the keyboard and run speech-to-text on your iPhone\."/,
    /name="twitter:image" content="https:\/\/vocaphone\.vocahq\.com\/assets\/og-image\.png"/,
    /name="twitter:image:alt"\s+content="VocaPhone on Android and iPhone, on-device first with an optional self-hosted gateway"/,
  ]) {
    assert.match(iphoneHtml, tag);
  }

  for (const asset of [
    "assets/og-image.png",
    "assets/social-card.png",
    "assets/og/src/og-default.html",
    "assets/og/src/preview.html",
    "assets/apple-touch-icon.png",
    "favicon.ico",
    "robots.txt",
    "sitemap.xml",
    "site.webmanifest",
  ]) {
    assert.ok(existsSync(join(siteRoot, asset)), `Missing ${asset}`);
  }

  const ogImage = readFileSync(join(siteRoot, "assets/og-image.png"));
  const socialCard = readFileSync(join(siteRoot, "assets/social-card.png"));
  assert.deepEqual(pngDimensions(ogImage), { width: 1200, height: 630 });
  assert.deepEqual(pngDimensions(socialCard), { width: 1200, height: 630 });
});

test("Open Graph card follows the Voca paper language", () => {
  const ogSource = readFileSync(join(siteRoot, "assets/og/src/og-default.html"), "utf8");
  assert.match(ogSource, /--paper:\s*#f4f1e8/);
  assert.match(ogSource, /--ink:\s*#14231c/);
  assert.match(ogSource, /--brand:\s*#0f6b57/);
  assert.match(ogSource, /class="device iphone"/);
  assert.match(ogSource, /class="device android"/);
  assert.match(ogSource, /class="island"/);
  assert.match(ogSource, /iMessage/);
  assert.match(ogSource, /WhatsApp/);
  assert.match(ogSource, /class="hole"/);
  assert.match(ogSource, /class="thread"/);
  assert.match(ogSource, /still on for 7\?/);
  assert.match(ogSource, /running 5 late/);
  assert.match(ogSource, /want the usual\?/);
  assert.match(ogSource, /the usual\. thanks/);
  assert.match(ogSource, /class="kb-ios"/);
  assert.match(ogSource, /class="kb-android"/);
  assert.match(ogSource, /class="plat"/);
  assert.match(ogSource, /gateway optional/);
  assert.doesNotMatch(ogSource, /android-keyboard\.jpg/);
  assert.doesNotMatch(ogSource, /class="badge"/);
  assert.doesNotMatch(ogSource, /class="m3-nav"/);
  assert.doesNotMatch(ogSource, /iPhone source/i);
  const bannedFunction = ["linear-" + "gradient", "radial-" + "gradient", "conic-" + "gradient"];
  for (const token of bannedFunction) {
    assert.ok(!ogSource.includes(token), `Unexpected ${token} in OG source`);
  }
});

test("real Android product screenshots are present", () => {
  for (const screenshot of [
    "assets/screenshots/android-dictate.jpg",
    "assets/screenshots/android-keyboard.jpg",
    "assets/screenshots/android-models.jpg",
  ]) {
    assert.match(html, new RegExp(screenshot.replaceAll("/", "\\/")));
    assert.ok(existsSync(join(siteRoot, screenshot)), `Missing ${screenshot}`);
  }
  assert.match(html, /real app, real phone/i);
  assert.match(html, /real iPhone and Android screenshots/i);
});

test("availability and install paths are honest", () => {
  assert.match(html, /Android 13 or newer/);
  assert.match(html, /iOS 17 or newer/);
  // iOS is on a public TestFlight track, so the old "no TestFlight build"
  // line went with it. What still has to be true is that the link is real and
  // that the App Store, which VocaPhone is not on, is not implied.
  assert.match(html, /href="https:\/\/testflight\.apple\.com\/join\/wd85wQ3W"/);
  assert.match(html, /There is\s+no App Store release yet/);
  assert.match(html, /href="\/iphone\/"/);
  // The APK, its checksum and the Local Flow note moved to the Android page;
  // the home page links there instead of repeating them.
  assert.match(html, /href="\/android\/"/);
  assert.match(androidHtml, /io\.github\.mrsunglasses\.localflow/);
  assert.match(androidHtml, /SHA256SUMS\.txt/);
  assert.doesNotMatch(html, /href="\/download\/android"/);
  assert.doesNotMatch(html, /releases\/latest/);
  assert.doesNotMatch(html, /href="https:\/\/github\.com\/VocaHQ\/vocaphone\/releases"/);
  assert.doesNotMatch(html, /free forever/i);
  assert.doesNotMatch(html, /available on (the )?App Store/i);
  assert.doesNotMatch(html, /available on F-Droid/i);

  // Every public Play href has to be the listing, not merely "a Play URL
  // exists somewhere." A typo in the hero, install block, FAQ, or footer used
  // to be invisible.
  const playHrefs = hrefsContaining(html, "play.google.com");
  assert.equal(playHrefs.length, 4, `expected 4 Play links, saw ${playHrefs.join(", ")}`);
  for (const href of playHrefs) {
    assert.equal(href, PLAY_LISTING);
  }
  const tagHrefs = hrefsContaining(html, "/releases/tag/android/");
  assert.equal(tagHrefs.length, 1, `expected 1 pinned APK link, saw ${tagHrefs.join(", ")}`);
  for (const href of tagHrefs) {
    assert.equal(href, ANDROID_TAG);
  }

  // Both ways to install are offered before the fold, not just the Android
  // one. The hero is where most visitors decide, so an iPhone owner reaching
  // "see how it works" without ever being shown TestFlight is the bug.
  const hero = heroActions(html);
  assert.match(
    hero,
    /href="https:\/\/testflight\.apple\.com\/join\/wd85wQ3W"/,
    "hero is missing the TestFlight link",
  );
  // The Apple mark is filled, not stroked like the Android one beside it, and
  // .button svg sets stroke by default, so it needs the class to render solid.
  assert.match(hero, /<svg class="mark-solid"/);
  assert.match(hero, /<use href="#mark-android"/);
  assert.match(hero, /<use href="#mark-apple"/);
  assert.ok(hero.includes(PLAY_LISTING), "hero is missing the Google Play link");
  assert.ok(!hero.includes(ANDROID_TAG), "hero should send Android visitors to Play, not the GitHub APK");

  const faq = htmlBlock(html, /<section class="faq-section[\s\S]*?<\/section>/, "FAQ");
  assert.ok(faq.includes(PLAY_LISTING), "FAQ is missing the Google Play link");

  // The home install block leads with Play and hands sideloading to /android/.
  const androidCard = androidInstallBlock(html);
  assert.match(androidCard, /<b>Requires<\/b><span>Android 13 or newer<\/span>/);
  assert.match(androidCard, /<b>Latest<\/b><span>v0\.2\.9<\/span>/);
  assert.ok(androidCard.includes(PLAY_LISTING), "install block is missing the Google Play link");
  assert.ok(!androidCard.includes(ANDROID_TAG), "install block should send Android visitors to Play, not the GitHub APK");
  assert.ok(
    androidCard.indexOf(PLAY_LISTING) < androidCard.indexOf('href="/android/"'),
    "Play Store must lead the Android install block",
  );

  // The sideload page keeps the order the install card used to enforce.
  assert.match(androidHtml, /sideload v0\.2\.9/);
  assert.match(androidHtml, /Android 13 or newer/);
  assert.doesNotMatch(androidHtml, /releases\/latest/);
  for (const href of hrefsContaining(androidHtml, "play.google.com")) {
    assert.equal(href, PLAY_LISTING);
  }
  for (const href of hrefsContaining(androidHtml, "/releases/tag/android/")) {
    assert.equal(href, ANDROID_TAG);
  }
  const playHrefAt = androidHtml.indexOf(PLAY_LISTING);
  const tagHrefAt = androidHtml.indexOf(ANDROID_TAG);
  const checksumAt = androidHtml.indexOf("SHA256SUMS.txt</code>");
  const uninstallAt = androidHtml.indexOf("io.github.mrsunglasses.localflow</code>");
  assert.ok(playHrefAt !== -1, "Play Store URL missing from the Android page");
  assert.ok(tagHrefAt !== -1, "pinned release URL missing from the Android page");
  assert.ok(checksumAt !== -1, "checksum note missing from the Android page");
  assert.ok(uninstallAt !== -1, "uninstall note missing from the Android page");
  assert.ok(playHrefAt < tagHrefAt, "Play Store must lead the Android page");
  assert.ok(tagHrefAt < checksumAt, "pinned release URL must precede the checksum note");
  assert.ok(checksumAt < uninstallAt, "sideload checksum note must precede the Local Flow uninstall line");

  const footer = htmlBlock(html, /<footer class="site-footer">[\s\S]*?<\/footer>/, "footer");
  assert.ok(footer.includes(PLAY_LISTING), "footer is missing the Google Play link");
  assert.ok(footer.includes(ANDROID_TAG), "footer is missing the pinned release link");

  assert.match(iphoneHtml, /The gateway is optional/);
  assert.match(iphoneHtml, /No gateway address or token\s+is needed for this mode/);
  assert.match(iphoneHtml, /iOS does not permit[\s\S]*keyboard extensions to access the microphone/);
  assert.match(iphoneHtml, /href="\/iphone\/device-setup\/"/);
  assert.match(
    iphoneHtml,
    /href="https:\/\/github\.com\/VocaHQ\/vocaphone#build-and-test"/,
  );
  assert.match(iphoneHtml, /iPhone · public TestFlight/);
  assert.doesNotMatch(iphoneHtml, /iPhone · build from source/);
  assert.match(iphoneHtml, /href="https:\/\/testflight\.apple\.com\/join\/wd85wQ3W"/);
  assert.match(iphoneHtml, /There is no App Store release yet/);
  // The guide is the path that always works, so it must keep saying why it is
  // still here now that a one-tap install exists next to it.
  assert.match(iphoneHtml, /expires after\s+90 days/);

  assert.ok(existsSync(join(siteRoot, "iphone/device-setup/index.html")));
  assert.match(deviceSetupHtml, /href="https:\/\/testflight\.apple\.com\/join\/wd85wQ3W"/);
  assert.match(deviceSetupHtml, /iOS 17 or newer/);
  assert.match(deviceSetupHtml, /keyboard extensions cannot use the microphone/);
  assert.match(deviceSetupHtml, /companion app\s+records/i);
  assert.match(deviceSetupHtml, /model still runs on the iPhone/);
  assert.match(deviceSetupHtml, /gateway is never required/);
  assert.doesNotMatch(deviceSetupHtml, /available on (the )?App Store/i);
});

test("every platform mark points at a symbol that exists", () => {
  // A <use> naming an id that is not there renders nothing at all and reports
  // no error, so a typo would be invisible until someone looked at the page.
  const defined = [...html.matchAll(/<symbol id="([^"]+)"/g)].map(m => m[1]);
  assert.ok(defined.includes("mark-android"), "android symbol missing");
  assert.ok(defined.includes("mark-apple"), "apple symbol missing");

  const used = [...html.matchAll(/<use href="#([^"]+)"/g)].map(m => m[1]);
  assert.ok(used.length >= 8, `expected the marks to be used, saw ${used.length}`);
  for (const id of new Set(used)) {
    assert.ok(defined.includes(id), `<use href="#${id}"> has no matching symbol`);
  }

  // The sprite must not be display:none, which stops <use> resolving in some
  // engines; it is taken out of the flow by size instead.
  assert.match(html, /<svg class="mark-sprite"/);
  assert.doesNotMatch(css, /\.mark-sprite\s*\{[^}]*display:\s*none/);
});

test("decorative Notes mockup stays out of the heading outline", () => {
  const notesMock = html.match(
    /<div class="note-page">[\s\S]*?<\/div>\s*<\/div>\s*<div class="speech-chip">/,
  );
  assert.ok(notesMock, "Notes mockup missing");
  assert.match(notesMock[0], /<p class="note-title">Tomorrow<\/p>/);
  assert.doesNotMatch(notesMock[0], /<h[1-6]\b/);
});

test("decorative product frames do not expose focusable controls", () => {
  const hiddenFrames = [...html.matchAll(/<div class="phone-frame[^>]*aria-hidden="true">([\s\S]*?)<\/div>\s*<p\b/g)];
  assert.ok(hiddenFrames.length >= 2);
  for (const frame of hiddenFrames) {
    assert.doesNotMatch(frame[1], /<(?:button|a|input|select|textarea)\b/);
  }
});

test("display headings clear the fixed menu bar", () => {
  assert.match(css, /--menu-bar-height:\s*58px;/);
  assert.match(
    css,
    /html\s*\{[\s\S]*?scroll-padding-top:\s*calc\(var\(--menu-bar-height\) \+ 18px\);/,
  );
  assert.match(
    css,
    /\.section-heading h2,[\s\S]*?\.privacy-copy h2,[\s\S]*?\.guide-hero h1,[\s\S]*?\{[\s\S]*?padding-top:\s*calc\(var\(--menu-bar-height\) \+ 18px\);[\s\S]*?scroll-margin-top:\s*calc\(var\(--menu-bar-height\) \+ 18px\);/,
  );
});

test("website source remains hosting-provider agnostic", () => {
  for (const artifact of ["netlify.toml", "deno.lock", "netlify"]) {
    assert.ok(!existsSync(join(siteRoot, artifact)), `Unexpected hosting artifact: ${artifact}`);
  }
});

test("mobile navigation can be dismissed with the keyboard", () => {
  assert.match(script, /event\.key === "Escape"/);
  assert.match(script, /closeNavigation\(\{ returnFocus: true \}\)/);
});

test("the iPhone gateway callout uses a dark-surface button", () => {
  assert.match(
    css,
    /\.guide-callout \.button-secondary\s*\{[\s\S]*?background:\s*#17392d;/,
  );
});

test("iPhone and privacy Gateway CTAs point at the product site", () => {
  for (const page of [iphoneHtml, privacyHtml]) {
    assert.match(page, /href="https:\/\/vocagateway\.vocahq\.com"/);
    assert.match(page, /href="https:\/\/github\.com\/VocaHQ\/vocagateway"/);
    assert.match(
      page,
      /href="https:\/\/vocagateway\.vocahq\.com"[\s\S]*?explore VocaGateway/,
    );
    assert.match(
      page,
      /href="https:\/\/github\.com\/VocaHQ\/vocagateway"[\s\S]*?view on GitHub/,
    );
  }
});

test("visual treatment stays flat", () => {
  const bannedFunction = ["linear-" + "gradient", "radial-" + "gradient", "conic-" + "gradient"];
  for (const token of bannedFunction) {
    assert.ok(!css.includes(token), `Unexpected ${token}`);
  }
});

test("motion has a reduced-motion fallback", () => {
  assert.match(css, /prefers-reduced-motion:\s*reduce/);
  assert.match(script, /setTimeout\([\s\S]*revealNodes[\s\S]*is-visible/);
});

test("hosted privacy page covers the Play listing facts", () => {
  assert.ok(existsSync(join(siteRoot, "privacy/index.html")));
  assert.equal((privacyHtml.match(/<h1\b/g) || []).length, 1);
  assert.match(
    privacyHtml,
    /rel="canonical" href="https:\/\/vocaphone\.vocahq\.com\/privacy\/"/,
  );
  assert.match(html, /href="\/privacy\/"/);
  assert.doesNotMatch(html, /docs\/privacy\.md/);
  assert.match(sitemap, /<loc>https:\/\/vocaphone\.vocahq\.com\/privacy\/<\/loc>/);

  assert.match(privacyHtml, /no Voca account/i);
  assert.match(privacyHtml, /no analytics SDK/i);
  assert.match(privacyHtml, /on-device is the default/i);
  assert.match(
    privacyHtml,
    /Audio leaves the phone only if you deliberately set a gateway you\s+control/,
  );
  assert.match(privacyHtml, /off until you turn it on|off by default/i);
  assert.match(privacyHtml, /opt in|optional usage reporting/i);
  assert.match(privacyHtml, /telemetry\.vocahq\.com/);
  assert.match(privacyHtml, /self-hosted/);
  assert.match(privacyHtml, /Never sent:[\s\S]*transcripts[\s\S]*audio/i);
  assert.match(privacyHtml, /F-Droid[\s\S]{0,80}compil/i);
  assert.match(privacyHtml, /AGPL-3\.0/);
  assert.match(privacyHtml, /hello@vocahq\.com/);
});

test("iPhone screenshot assets preserve full capture dimensions", () => {
  for (const name of ["keyboard", "dictate", "models", "handoff", "inserted"]) {
    const bytes = readFileSync(join(siteRoot, `assets/screenshots/iphone-${name}.png`));
    assert.deepEqual(pngDimensions(bytes), { width: 1179, height: 2556 });
  }
  assert.match(html, /real iPhone and Android screenshots/i);
  assert.match(html, /iPhone beta captures · August 2026/);
});

test("walkthrough loops in the hero frame only when motion is allowed", () => {
  const video = html.match(/<video\b[\s\S]*?<\/video>/)?.[0];
  assert.ok(video);
  // Silent, inline, and nothing fetched until script decides to play it. No
  // autoplay attribute: script.js starts it on screen, never under reduced
  // motion, and pauses it off screen, in a hidden tab, or on Pause motion.
  assert.match(video, /muted loop playsinline preload="none"/);
  assert.match(video, /poster="assets\/demo\/iphone-walkthrough-poster\.png"/);
  assert.match(video, /aria-label="[^"]+"/);
  assert.match(video, /aria-describedby="walkthrough-description"/);
  assert.doesNotMatch(video, /autoplay/);
  assert.match(video, /kind="captions"/);
  assert.match(html, /not live transcription speed/);
  assert.match(html, /<details class="walkthrough-description" id="walkthrough-description">/);
  const hero = htmlBlock(html, /<section class="hero[\s\S]*?<\/section>/, "hero");
  assert.ok(hero.includes(video), "the walkthrough should play inside the hero iPhone frame");
  // The still under the video is the walkthrough's last step, so a visitor
  // who never sees it play still sees where it ends.
  assert.match(hero, /src="assets\/screenshots\/iphone-inserted\.png"/);
  assert.match(script, /walkthrough\.play\(\)/);
  assert.match(script, /walkthrough\.pause\(\)/);
  assert.match(script, /if \(!motionAllowed\(\) \|\| !walkthroughInView\)/);
  for (const asset of ["iphone-walkthrough.mp4", "iphone-walkthrough-poster.png", "iphone-walkthrough.vtt"]) {
    assert.ok(existsSync(join(siteRoot, "assets/demo", asset)));
  }
  const movie = readFileSync(join(siteRoot, "assets/demo/iphone-walkthrough.mp4"));
  assert.equal(movie.toString("ascii", 4, 8), "ftyp");
  assert.ok(movie.length < 1024 * 1024, "15-second walkthrough should stay below 1 MiB");
  assert.match(readFileSync(join(siteRoot, "assets/demo/iphone-walkthrough.vtt"), "utf8"), /^WEBVTT/);
});

test("iPhone guide leads with TestFlight and keeps source builds secondary", () => {
  assert.ok(iphoneHtml.indexOf('id="iphone-quick-start"') < iphoneHtml.indexOf('id="steps-title"'));
  assert.match(iphoneHtml, /No Mac or gateway is needed for the TestFlight route/);
  assert.match(iphoneHtml, /Prefer to build from source/);
});

test("public pages resolve local links and media", () => {
  for (const [route, content] of [["/", html], ["/iphone/", iphoneHtml], ["/iphone/device-setup/", deviceSetupHtml], ["/privacy/", privacyHtml], ["/android/", androidHtml]]) {
    for (const [, value] of content.matchAll(/(?:src|href|poster)="([^"]+)"/g)) {
      const url = new URL(value, `https://vocaphone.vocahq.com${route}`);
      if (url.origin !== "https://vocaphone.vocahq.com") continue;
      const pathname = decodeURIComponent(url.pathname);
      const localPath = join(siteRoot, pathname, pathname.endsWith("/") ? "index.html" : "");
      assert.ok(existsSync(localPath), `${route} references missing ${value}`);
      if (url.hash && localPath.endsWith(".html")) {
        const target = readFileSync(localPath, "utf8");
        assert.ok(target.includes(`id="${url.hash.slice(1)}"`), `${route} references missing anchor ${value}`);
      }
    }
  }
});

test("home page says less: under 600 words of main content", () => {
  const words = mainWordCount(html);
  assert.ok(words < 600, `main content has ${words} words`);
  // Four questions, not seven; the rest lives on the guides.
  assert.equal((html.match(/<details\b/g) || []).length - 1, 4, "expected four FAQs plus the walkthrough text");
});

test("motion is labelled, pausable, and runs only on screen", () => {
  const toggle = html.match(/<button class="motion-toggle"[^>]*>[\s\S]*?<\/button>/)?.[0];
  assert.ok(toggle, "Pause motion button missing");
  assert.match(toggle, /type="button"/);
  assert.match(toggle, /aria-pressed="false"/);
  // Hidden until script runs, so no-JS and reduced-motion visitors never see
  // a button that does nothing.
  assert.match(toggle, /\shidden>/);
  assert.match(toggle, /Pause motion/);
  assert.match(script, /"Play motion" : "Pause motion"/);
  assert.match(script, /IntersectionObserver/);
  assert.match(script, /visibilitychange/);
  assert.match(script, /if \(!reduceMotion\.matches && "IntersectionObserver" in window\)/);
  assert.match(css, /\.motion-paused \*,[\s\S]*?animation-play-state:\s*paused !important/);

  // Every looping animation hangs off .is-playing, which script.js adds only
  // while the block is on screen. Base styles are therefore the final frame.
  for (const [, selector, body] of css.matchAll(/([^{}]+)\{([^{}]*animation:[^;{}]*infinite[^{}]*)\}/g)) {
    assert.match(selector, /is-playing/, `infinite animation outside .is-playing: ${selector.trim()}`);
    assert.ok(body.length > 0);
  }

  // Each animated illustration is either hidden from assistive tech or
  // described as one image.
  for (const [tag] of html.matchAll(/<div class="(?:step-art|route-diagram)[^"]*"[^>]*>/g)) {
    assert.ok(
      /aria-hidden="true"/.test(tag) || (/role="img"/.test(tag) && /aria-label="[^"]+"/.test(tag)),
      `animated visual needs aria-hidden or role="img" with a label: ${tag}`,
    );
    assert.match(tag, /data-animate/);
  }
});

test("privacy switch and install toggle work without JavaScript", () => {
  // Both switches start hidden and every panel starts visible, so a visitor
  // without JavaScript reads both routes and both phones.
  assert.match(html, /<div class="route-switch" role="group" aria-label="[^"]+" hidden>/);
  assert.match(html, /<div class="install-switch" role="group" aria-label="[^"]+" hidden>/);
  for (const panel of ["route-phone", "route-gateway", "install-iphone", "install-android"]) {
    const tag = html.match(new RegExp(`<[^>]+id="${panel}"[^>]*>`))?.[0];
    assert.ok(tag, `${panel} missing`);
    assert.doesNotMatch(tag, /\shidden\b/);
  }
  assert.match(html, /data-route="phone" aria-pressed="true"/);
  assert.match(html, /data-route="gateway" aria-pressed="false"/);
  assert.match(html, /On this phone:[^"]*Audio stays on this phone/);
});

test("the Android sideload page is a real, listed route", () => {
  assert.equal((androidHtml.match(/<h1\b/g) || []).length, 1);
  assert.match(androidHtml, /<title>Install VocaPhone on Android<\/title>/);
  assert.match(androidHtml, /rel="canonical" href="https:\/\/vocaphone\.vocahq\.com\/android\/"/);
  assert.match(sitemap, /<loc>https:\/\/vocaphone\.vocahq\.com\/android\/<\/loc>/);
  assert.doesNotMatch(androidHtml, /available on F-Droid/i);
});
