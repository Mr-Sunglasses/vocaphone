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
    /<article class="install-card reveal" id="install-android"[\s\S]*?<h3>Android<\/h3>[\s\S]*?<\/article>/,
  );
  assert.ok(match, "Android install card missing");
  return match[0];
}

// Visible words in <main>, counted the way the other Voca sites count them:
// every text node, decorative or not, with inline SVG markup dropped.
// `demo: false` also drops the demo text (chat bubbles, the punctuation test
// cases, the hero's list of fixes), leaving the prose.
function mainWordCount(source, { demo = true } = {}) {
  let body = source
    .slice(source.indexOf("<main"), source.indexOf("</main>"))
    .replace(/<svg[\s\S]*?<\/svg>/g, " ")
    // Screen-reader descriptions are not visible copy.
    .replace(/<(span|p) class="sr-only">[\s\S]*?<\/\1>/g, " ");
  if (!demo) {
    body = body
      .replace(/<p class="bubble[\s\S]*?<\/p>/g, " ")
      .replace(/<dl class="fix-list">[\s\S]*?<\/dl>/g, " ")
      .replace(/<ul class="stage-typed"[\s\S]*?<\/ul>/g, " ");
  }
  return body.replace(/<[^>]+>/g, " ").split(/\s+/).filter(Boolean).length;
}

const PLAY_LISTING =
  "https://play.google.com/store/apps/details?id=com.vocahq.vocaphone";
const FDROID_LISTING = "https://f-droid.org/packages/com.vocahq.vocaphone/";
const ANDROID_TAG =
  "https://github.com/VocaHQ/vocaphone/releases/tag/android/v0.2.10";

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

test("product media is real, local, and sized for the page", () => {
  const media = [...html.matchAll(/(?:src|poster)="(assets\/media\/[^"]+)"/g)].map((match) => match[1]);
  assert.ok(media.length >= 14, `expected the new captures, saw ${media.length}`);
  for (const asset of media) {
    assert.ok(existsSync(join(siteRoot, asset)), `Missing ${asset}`);
  }
  // Old screenshot and walkthrough assets are gone, not just unlinked.
  assert.ok(!existsSync(join(siteRoot, "assets/screenshots")), "old screenshots directory still present");
  assert.ok(!existsSync(join(siteRoot, "assets/demo")), "old walkthrough directory still present");
  for (const page of [html, iphoneHtml, androidHtml]) {
    assert.doesNotMatch(page, /assets\/screenshots\//);
  }
  // Every image declares its size, and below-the-fold images load lazily.
  for (const [tag] of html.matchAll(/<img\b[^>]*>/g)) {
    assert.match(tag, /\swidth="\d+"/, `img without width: ${tag}`);
    assert.match(tag, /\sheight="\d+"/, `img without height: ${tag}`);
    if (tag.includes("assets/media/")) assert.match(tag, /loading="lazy"/, `media img not lazy: ${tag}`);
  }
  // Each capture says it is one, and names its platform.
  assert.ok((html.match(/<b>real capture<\/b>/g) || []).length >= 4);
  // Page weight: everything under assets/media, videos included, stays small.
  let bytes = 0;
  for (const asset of new Set(media)) bytes += readFileSync(join(siteRoot, asset)).length;
  for (const [, src] of html.matchAll(/<source src="(assets\/media\/[^"]+)"/g)) {
    bytes += readFileSync(join(siteRoot, src)).length;
  }
  assert.ok(bytes < 3 * 1024 * 1024, `home page media is ${bytes} bytes`);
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
  // F-Droid and sideloading sit one line under the store buttons.
  const heroAlt = htmlBlock(html, /<p class="hero-alt">[\s\S]*?<\/p>/, "hero alternatives");
  assert.ok(heroAlt.includes(FDROID_LISTING), "hero is missing the F-Droid link");
  assert.match(heroAlt, /href="\/android\/"/, "hero is missing the sideload link");
  const heroSection = htmlBlock(html, /<section class="hero[\s\S]*?<\/section>/, "hero");
  assert.ok(
    heroSection.indexOf(PLAY_LISTING) !== -1 && heroSection.indexOf(PLAY_LISTING) < heroSection.indexOf(FDROID_LISTING),
    "Play leads F-Droid in the hero",
  );

  const faq = htmlBlock(html, /<section class="faq-section[\s\S]*?<\/section>/, "FAQ");
  assert.ok(faq.includes(PLAY_LISTING), "FAQ is missing the Google Play link");
  assert.ok(faq.includes(FDROID_LISTING), "FAQ is missing the F-Droid link");

  // The home install block leads with Play and hands sideloading to /android/.
  const androidCard = androidInstallBlock(html);
  assert.match(androidCard, /<b>Requires<\/b><span>Android 13 or newer<\/span>/);
  assert.match(androidCard, /<b>Latest<\/b><span>v0\.2\.10<\/span>/);
  assert.ok(androidCard.includes(PLAY_LISTING), "install block is missing the Google Play link");
  assert.ok(!androidCard.includes(ANDROID_TAG), "install block should send Android visitors to Play, not the GitHub APK");
  assert.ok(
    androidCard.indexOf(PLAY_LISTING) < androidCard.indexOf('href="/android/"'),
    "Play Store must lead the Android install block",
  );
  assert.ok(
    androidCard.indexOf(PLAY_LISTING) < androidCard.indexOf(FDROID_LISTING),
    "F-Droid follows Play in the Android install block",
  );
  for (const source of [html, androidHtml]) {
    for (const href of hrefsContaining(source, "f-droid.org")) {
      assert.equal(href, FDROID_LISTING);
    }
  }

  // The sideload page keeps the order the install card used to enforce.
  assert.match(androidHtml, /sideload v0\.2\.10/);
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
  const fdroidHrefAt = androidHtml.indexOf(FDROID_LISTING);
  assert.ok(playHrefAt < fdroidHrefAt && fdroidHrefAt < tagHrefAt, "the Android page offers Play, then F-Droid, then the APK");
  assert.ok(tagHrefAt < checksumAt, "pinned release URL must precede the checksum note");
  assert.ok(checksumAt < uninstallAt, "sideload checksum note must precede the Local Flow uninstall line");

  const footer = htmlBlock(html, /<footer class="site-footer">[\s\S]*?<\/footer>/, "footer");
  assert.ok(footer.includes(PLAY_LISTING), "footer is missing the Google Play link");
  assert.ok(footer.includes(ANDROID_TAG), "footer is missing the pinned release link");
  assert.ok(footer.includes(FDROID_LISTING), "footer is missing the F-Droid link");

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

test("turning reduced motion off brings motion and its Pause button back", () => {
  const handler = script.match(/reduceMotion\.addEventListener\?\.\("change",[\s\S]*?\n  \}\);/);
  assert.ok(handler, "reduced-motion change handler");
  assert.match(handler[0], /else\s*\{\s*allowMotion\(\);/);
  assert.match(script, /function allowMotion\(\)[\s\S]*?toggle\.hidden = false/);
});

test("decorative elements expose no focusable controls", () => {
  for (const [, , inner] of html.matchAll(/<(\w+)[^>]*aria-hidden="true"[^>]*>([\s\S]*?)<\/\1>/g)) {
    assert.doesNotMatch(inner, /<(?:button|a|input|select|textarea)\b/);
  }
});

test("display headings clear the fixed menu bar", () => {
  assert.match(css, /--menu-bar-height:\s*58px;/);
  assert.match(
    css,
    /html\s*\{[\s\S]*?scroll-padding-top:\s*calc\(var\(--menu-bar-height\) \+ 18px\);/,
  );
  assert.match(css, /\.guide-hero\s*\{[\s\S]*?padding:\s*calc\(var\(--menu-bar-height\)/);
});

test("light and dark themes are both defined", () => {
  assert.match(css, /color-scheme:\s*light dark/);
  assert.match(css, /@media \(prefers-color-scheme: dark\)\s*\{\s*:root\s*\{/);
  for (const token of ["--paper", "--ink", "--muted", "--brand", "--line"]) {
    const dark = css.slice(css.indexOf("@media (prefers-color-scheme: dark)"));
    assert.match(dark, new RegExp(`${token}:`), `${token} has no dark value`);
  }
  assert.ok(existsSync(join(siteRoot, "assets/paper-dots-dark.svg")));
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

test("demo videos loop only when motion is allowed", () => {
  // Each clip sits in a captioned figure whose caption describes it for
  // screen readers (aria-label is not allowed on <video>).
  const figures = [...html.matchAll(/<figure class="screen-card[^"]*">(?:(?!<\/figure>)[\s\S])*?<video[\s\S]*?<\/figure>/g)];
  for (const [figure] of figures) {
    assert.match(figure, /<figcaption[\s\S]*?<span class="sr-only">[^<]{20,}<\/span>[\s\S]*?<\/figcaption>/);
  }
  const videos = [...html.matchAll(/<video\b[\s\S]*?<\/video>/g)].map((match) => match[0]);
  assert.equal(figures.length, videos.length);
  assert.ok(videos.length >= 4, `expected the demo clips, saw ${videos.length}`);
  for (const video of videos) {
    // Silent, inline, and nothing fetched until script decides to play it. No
    // autoplay attribute: script.js starts it on screen, never under reduced
    // motion, and pauses it off screen, in a hidden tab, or on Pause motion.
    assert.match(video, /muted loop playsinline preload="none"/);
    assert.doesNotMatch(video, /autoplay/);
    assert.match(video, /\sdata-loop\b/);
    assert.doesNotMatch(video, /aria-label=/);
    assert.match(video, /width="\d+" height="\d+"/);
    const poster = video.match(/poster="([^"]+)"/)?.[1];
    assert.ok(poster && existsSync(join(siteRoot, poster)), "every clip needs a local poster");
    const track = video.match(/<track kind="captions" src="([^"]+)"/)?.[1];
    assert.ok(track, "every clip needs a captions track");
    assert.match(readFileSync(join(siteRoot, track), "utf8"), /^WEBVTT/);
    const source = video.match(/<source src="([^"]+)" type="video\/mp4"/)?.[1];
    assert.ok(source, "every clip is an MP4");
    const movie = readFileSync(join(siteRoot, source));
    assert.equal(movie.toString("ascii", 4, 8), "ftyp");
    // +faststart puts the moov atom before the media data.
    assert.ok(movie.indexOf("moov") < movie.indexOf("mdat"), `${source} is not fast-start`);
    assert.ok(movie.length < 1024 * 1024, `${source} should stay below 1 MiB`);
  }
  // The hero clip plays in the hero, with a text alternative a visitor can open.
  const hero = htmlBlock(html, /<section class="hero[\s\S]*?<\/section>/, "hero");
  assert.match(hero, /<video\b[^>]*data-hero-video/);
  assert.match(hero, /aria-describedby="hero-demo-text"/);
  assert.match(hero, /<details class="media-text" id="hero-demo-text">/);
  assert.match(hero, /wait shortened/);
  assert.match(script, /video\.play\(\)/);
  assert.match(script, /video\.pause\(\)/);
  assert.match(script, /if \(!motionAllowed\(\) \|\| !inView\.get\(video\)\)/);
  // The hero bubble follows the clip only while it plays; paused, it shows
  // the final state.
  assert.match(script, /delete stage\.dataset\.phase/);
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

test("home page says less: short prose, demo-led", () => {
  const prose = mainWordCount(html, { demo: false });
  const words = mainWordCount(html);
  assert.ok(prose < 600, `main prose has ${prose} words`);
  // 760 leaves room for the third Android path (F-Droid) beside Play and the APK.
  assert.ok(words < 760, `main content has ${words} words, demo text included`);
  // Four questions, not seven; the rest lives on the guides.
  const faq = htmlBlock(html, /<section class="faq-section[\s\S]*?<\/section>/, "FAQ");
  assert.equal((faq.match(/<details\b/g) || []).length, 4, "expected four FAQs");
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
  const animatedTags = [...html.matchAll(/<[^>]+\sdata-animate\b[^>]*>/g)].map((match) => match[0]);
  assert.ok(animatedTags.length >= 2);
  for (const tag of animatedTags) {
    assert.ok(
      /aria-hidden="true"/.test(tag) || (/role="img"/.test(tag) && /aria-label="[^"]+"/.test(tag)),
      `animated visual needs aria-hidden or role="img" with a label: ${tag}`,
    );
  }
  for (const [tag] of html.matchAll(/<div class="route-diagram"[^>]*>/g)) {
    assert.match(tag, /role="img" aria-label="[^"]+"/);
  }
});

test("every panel shows without JavaScript", () => {
  // No content is hidden in the markup; script only adds motion. The one
  // hidden control is the Pause motion button, which does nothing without it.
  const hiddenTags = [...html.matchAll(/<[^>]+\shidden\b[^>]*>/g)].map((match) => match[0]);
  assert.equal(hiddenTags.length, 1, hiddenTags.join("\n"));
  assert.match(hiddenTags[0], /class="motion-toggle"/);
  for (const panel of ["route-phone", "route-gateway", "install-iphone", "install-android"]) {
    assert.match(html, new RegExp(`id="${panel}"`), `${panel} missing`);
  }
  assert.match(html, /On this phone:[^"]*Audio stays on this phone/);
  // Scroll reveals only hide content once script has marked the page.
  assert.match(css, /\.js \.reveal\s*\{[^}]*opacity:\s*0/);
  assert.doesNotMatch(css, /(?:^|\n)\.reveal\s*\{[^}]*opacity:\s*0/);
  // The hero stage's phases exist only while the clip plays.
  assert.doesNotMatch(html, /data-phase=/);
});

test("the Android sideload page is a real, listed route", () => {
  assert.equal((androidHtml.match(/<h1\b/g) || []).length, 1);
  assert.match(androidHtml, /<title>Install VocaPhone on Android<\/title>/);
  assert.match(androidHtml, /rel="canonical" href="https:\/\/vocaphone\.vocahq\.com\/android\/"/);
  assert.match(sitemap, /<loc>https:\/\/vocaphone\.vocahq\.com\/android\/<\/loc>/);
  assert.doesNotMatch(androidHtml, /available on F-Droid/i);
});
