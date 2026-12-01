// VocaPhone website behaviour. Everything here is an enhancement: the markup
// and base CSS are the final frame, so without JavaScript (or with reduced
// motion) every panel shows, every video shows its last frame as a poster,
// and nothing loops.
(() => {
  const root = document.documentElement;
  root.classList.add("js");

  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  let motionPaused = false;

  const motionAllowed = () =>
    !reduceMotion.matches && !motionPaused && document.visibilityState === "visible";

  // ---- current year -------------------------------------------------------
  for (const node of document.querySelectorAll("[data-current-year]")) {
    node.textContent = String(new Date().getFullYear());
  }

  // ---- mobile navigation --------------------------------------------------
  const menuToggle = document.querySelector("[data-menu-toggle]");
  const navigation = document.querySelector("[data-navigation]");

  function closeNavigation({ returnFocus = false } = {}) {
    if (!menuToggle || !navigation) return;
    navigation.classList.remove("is-open");
    menuToggle.setAttribute("aria-expanded", "false");
    if (returnFocus) menuToggle.focus();
  }

  if (menuToggle && navigation) {
    menuToggle.addEventListener("click", () => {
      const open = !navigation.classList.contains("is-open");
      navigation.classList.toggle("is-open", open);
      menuToggle.setAttribute("aria-expanded", String(open));
      if (open) navigation.querySelector("a")?.focus();
    });
    for (const link of navigation.querySelectorAll("a")) {
      link.addEventListener("click", () => closeNavigation());
    }
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && navigation.classList.contains("is-open")) {
        closeNavigation({ returnFocus: true });
      }
    });
    document.addEventListener("click", (event) => {
      if (
        navigation.classList.contains("is-open") &&
        !navigation.contains(event.target) &&
        !menuToggle.contains(event.target)
      ) {
        closeNavigation();
      }
    });
  }

  // ---- scroll reveal (decorative) -----------------------------------------
  const revealNodes = [...document.querySelectorAll(".reveal")];
  if (!reduceMotion.matches && "IntersectionObserver" in window) {
    const revealObserver = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          entry.target.classList.add("is-visible");
          revealObserver.unobserve(entry.target);
        }
      },
      { rootMargin: "0px 0px -8% 0px", threshold: 0.12 },
    );
    for (const node of revealNodes) revealObserver.observe(node);
  }
  // Never leave content hidden: if the observer is missing or slow, show it.
  window.setTimeout(() => {
    for (const node of revealNodes) node.classList.add("is-visible");
  }, reduceMotion.matches || !("IntersectionObserver" in window) ? 0 : 1500);

  // ---- motion: loops and videos run only on screen ------------------------
  const animated = [...document.querySelectorAll("[data-animate]")];
  const loops = [...document.querySelectorAll("video[data-loop]")];
  const inView = new Map();
  const toggle = document.querySelector("[data-motion-toggle]");
  const toggleLabel = document.querySelector("[data-motion-label]");

  function updateMotion() {
    const allowed = motionAllowed();
    root.classList.toggle("motion-paused", motionPaused);
    for (const node of animated) {
      node.classList.toggle("is-playing", allowed && inView.get(node) === true);
    }
    for (const video of loops) {
      if (!motionAllowed() || !inView.get(video)) {
        video.pause();
      } else {
        const playing = video.play();
        if (playing) playing.catch(() => {});
      }
    }
  }

  // Motion is watched from the first moment it is allowed: on load, or later
  // when the visitor turns reduced motion off, so the loops and the Pause
  // motion button come back without a reload.
  let motionObserver = null;
  function allowMotion() {
    if (!("IntersectionObserver" in window)) return;
    if (!motionObserver) {
      motionObserver = new IntersectionObserver(
        (entries) => {
          for (const entry of entries) inView.set(entry.target, entry.isIntersecting);
          updateMotion();
        },
        { threshold: 0.25 },
      );
      for (const node of [...animated, ...loops]) motionObserver.observe(node);
    }
    if (toggle) toggle.hidden = false;
    updateMotion();
  }

  if (!reduceMotion.matches) allowMotion();

  if (toggle) {
    toggle.addEventListener("click", () => {
      motionPaused = !motionPaused;
      toggle.setAttribute("aria-pressed", String(motionPaused));
      if (toggleLabel) toggleLabel.textContent = motionPaused ? "Play motion" : "Pause motion";
      updateMotion();
    });
  }

  document.addEventListener("visibilitychange", updateMotion);
  reduceMotion.addEventListener?.("change", () => {
    if (reduceMotion.matches) {
      for (const video of loops) video.pause();
      for (const node of animated) node.classList.remove("is-playing");
      if (toggle) toggle.hidden = true;
    } else {
      allowMotion();
    }
  });

  // ---- hero: follow the capture with the bubble and the fixes --------------
  // The phases only exist while the video plays. Until then (and with reduced
  // motion) the stage shows its final state: every word, every fix.
  const stage = document.querySelector("[data-stage]");
  const heroVideo = document.querySelector("[data-hero-video]");
  const words = stage?.querySelector("[data-words]");

  if (stage && heroVideo && words && !reduceMotion.matches) {
    const cues = (heroVideo.dataset.cues || "1,9,11").split(",").map(Number);
    const [listenAt, thinkAt, doneAt] = cues;
    const spans = words.textContent
      .trim()
      .split(/\s+/)
      .map((word) => {
        const span = document.createElement("span");
        span.textContent = word;
        return span;
      });
    words.replaceChildren(...spans.flatMap((span, index) => (index ? [" ", span] : [span])));

    let frame = 0;
    const follow = () => {
      const t = heroVideo.currentTime;
      const phase = t < listenAt ? "idle" : t < thinkAt ? "listen" : t < doneAt ? "think" : "done";
      if (stage.dataset.phase !== phase) stage.dataset.phase = phase;
      const said = phase === "idle" ? 0 : phase === "listen"
        ? Math.ceil(((t - listenAt) / (thinkAt - listenAt)) * spans.length)
        : spans.length;
      spans.forEach((span, index) => span.classList.toggle("is-said", index < said));
      if (!heroVideo.paused) frame = window.requestAnimationFrame(follow);
    };

    heroVideo.addEventListener("play", () => {
      window.cancelAnimationFrame(frame);
      frame = window.requestAnimationFrame(follow);
    });
    // Paused (off screen, hidden tab, Pause motion): back to the final state.
    heroVideo.addEventListener("pause", () => {
      window.cancelAnimationFrame(frame);
      delete stage.dataset.phase;
    });
  }
})();
