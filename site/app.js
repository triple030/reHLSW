(function () {
  "use strict";

  var HERO_SHOT = {
    img: "assets/shots/hero-browse.png",
    w: 1300,
    h: 828,
    shortTitle: "Servers",
    title: "Server Browser",
    desc: "Counter-Strike 2 community servers with player lists, filters, and country flags. Country lookups run offline."
  };

  var FEATURE_SLIDES = [
    {
      id: "find",
      left: {
        video: "assets/shots/demo-find-join.mp4",
        poster: "assets/shots/demo-find-join-poster.webp",
        w: 1220,
        h: 744,
        shortTitle: "Find & Join",
        title: "Find and Join",
        desc: "Filter by map, player count, or ping. Check the player list before you join."
      },
      right: {
        img: "assets/shots/feat-fake-filter.png",
        w: 1220,
        h: 744,
        shortTitle: "Fake Servers",
        title: "Fake Server Filter",
        desc: "Hide servers with fake player counts and redirects. Review hidden entries and see why each one was flagged."
      }
    },
    {
      id: "admin-lan",
      left: {
        video: "assets/shots/demo-rcon.mp4",
        poster: "assets/shots/demo-rcon-poster.webp",
        w: 1140,
        h: 680,
        shortTitle: "RCON",
        title: "RCON Console",
        desc: "Change the map, manage players, and follow the server log without starting the game."
      },
      right: {
        img: "assets/shots/feat-lan-20.png",
        w: 1300,
        h: 824,
        fit: "inset",
        shortTitle: "LAN Scanner",
        title: "LAN Scanner",
        desc: "Scan your local network or VPN for game servers."
      }
    },
    {
      id: "install",
      left: {
        video: "assets/shots/demo-install.mp4",
        poster: "assets/shots/demo-install-poster.webp",
        w: 1180,
        h: 744,
        shortTitle: "Client Installer",
        title: "Open-Source Client Installer",
        desc: "Download and install supported clients. reHLSW checks each download and can copy required files from your existing game installation."
      },
      right: {
        img: "assets/shots/feat-web-lite.png",
        w: 1440,
        h: 900,
        shortTitle: "Web Lite",
        title: "Web Lite",
        desc: "Browse Steam and community server lists in your browser at lite.rehlsw.workers.dev. No installation or Steam API key required.",
        descParts: [
          "Browse Steam and community server lists in your browser at ",
          { text: "lite.rehlsw.workers.dev", href: "https://lite.rehlsw.workers.dev", external: true },
          ". No installation or Steam API key required."
        ]
      }
    },
    {
      id: "settings",
      left: {
        img: "assets/shots/feat-settings.png",
        w: 1320,
        h: 638,
        fit: "contain",
        shortTitle: "Settings",
        title: "Settings",
        desc: "Change the skin and font, configure master servers, or adjust the Steam feed.",
        descParts: [
          "Change the skin and font, configure master servers, or adjust the ",
          { text: "Steam feed", href: "#steam-feed" },
          "."
        ]
      },
      right: {
        video: "assets/shots/feat-languages.mp4",
        poster: "assets/shots/feat-languages-poster.webp",
        w: 1400,
        h: 780,
        fit: "contain",
        shortTitle: "Languages",
        title: "29 Languages",
        desc: "Switch between 29 interface languages without restarting reHLSW."
      }
    }
  ];

  var SKIN_SHOTS = [
    {
      img: "assets/shots/skin-modern-split.png",
      w: 1672,
      h: 852,
      shortTitle: "reHLSW",
      title: "reHLSW",
      desc: "The default reHLSW interface in bright and dark colors."
    },
    {
      img: "assets/shots/skin-retro-split.png",
      w: 1672,
      h: 852,
      shortTitle: "reHLSW Retro",
      title: "reHLSW Retro",
      desc: "The classic single-window HLSW layout with reHLSW colors and controls."
    },
    {
      img: "assets/shots/skin-2003.png",
      w: 1587,
      h: 808,
      shortTitle: "2003",
      title: "2003",
      desc: "For everyone who never really left 1.6."
    },
    {
      video: "assets/shots/skin-color-slider.mp4",
      poster: "assets/shots/skin-color-slider-poster.webp",
      w: 1662,
      h: 628,
      shortTitle: "Theme Editor",
      title: "Theme Editor",
      desc: "Adjust colors, borders, and transparency as you go. Save your theme as .yml or import a Valve TrackerScheme.res file."
    }
  ];

  /* Unified shot list for the full keyboard + click gallery (13 total) */
  var ALL_SHOTS = [HERO_SHOT];
  for (var sIdx = 0; sIdx < FEATURE_SLIDES.length; sIdx++) {
    ALL_SHOTS.push(FEATURE_SLIDES[sIdx].left);
    ALL_SHOTS.push(FEATURE_SLIDES[sIdx].right);
  }
  var SKIN_START_INDEX = ALL_SHOTS.length;
  for (var skIdx = 0; skIdx < SKIN_SHOTS.length; skIdx++) {
    ALL_SHOTS.push(SKIN_SHOTS[skIdx]);
  }

  /* Keep gallery counts and skin start index synced dynamically */
  var countNodes = document.querySelectorAll("[data-gallery-count]");
  for (var cIdx = 0; cIdx < countNodes.length; cIdx++) {
    countNodes[cIdx].textContent = String(ALL_SHOTS.length);
  }
  var skinOpenBtns = document.querySelectorAll('[data-open-gallery="skins"]');
  for (var sbIdx = 0; sbIdx < skinOpenBtns.length; sbIdx++) {
    skinOpenBtns[sbIdx].setAttribute("data-open-gallery", String(SKIN_START_INDEX));
  }

  /* Offscreen video playback management */
  var observedVideos = [];
  var videoObserver = null;

  function configureVideoElement(video) {
    video.muted = true;
    video.defaultMuted = true;
    video.setAttribute("muted", "");
    video.playsInline = true;
    video.setAttribute("playsinline", "");
    video.loop = true;
    video.disablePictureInPicture = true;
    video.setAttribute("disablepictureinpicture", "");
  }

  function tryPlayVideo(video) {
    if (!video || document.hidden) return;
    configureVideoElement(video);
    if (video.readyState < 2 && !video._canPlayRetryBound) {
      video._canPlayRetryBound = true;
      video.addEventListener("canplay", function () {
        video._canPlayRetryBound = false;
        if (document.hidden) return;
        if (video === lightboxVideo) {
          if (!lightbox || lightbox.hidden || lightboxVideo.hidden) return;
        } else if (video.getAttribute("data-in-view") === "0") {
          return;
        }
        var retry = video.play();
        if (retry && typeof retry.catch === "function") {
          retry.catch(function () {});
        }
      }, { once: true });
    }
    var p = video.play();
    if (p && typeof p.catch === "function") {
      p.catch(function () {});
    }
  }

  function syncObservedVideo(video) {
    if (!video) return;
    var inView = video.getAttribute("data-in-view") === "1";
    if (document.hidden || !inView) {
      video.pause();
    } else {
      tryPlayVideo(video);
    }
  }

  function syncAllInlineVideos() {
    for (var i = 0; i < observedVideos.length; i++) {
      syncObservedVideo(observedVideos[i]);
    }
  }

  if ("IntersectionObserver" in window) {
    videoObserver = new IntersectionObserver(function (entries) {
      for (var i = 0; i < entries.length; i++) {
        var entry = entries[i];
        var v = entry.target;
        v.setAttribute("data-in-view", entry.isIntersecting ? "1" : "0");
        syncObservedVideo(v);
      }
    }, { rootMargin: "120px 0px", threshold: 0.01 });
  }

  function observeVideo(video) {
    if (!video) return;
    configureVideoElement(video);
    if (observedVideos.indexOf(video) === -1) {
      observedVideos.push(video);
    }
    if (videoObserver) {
      videoObserver.observe(video);
    } else {
      video.setAttribute("data-in-view", "1");
      syncObservedVideo(video);
    }
  }

  function unobserveVideo(video) {
    if (!video) return;
    if (videoObserver) {
      videoObserver.unobserve(video);
    }
    var idx = observedVideos.indexOf(video);
    if (idx !== -1) {
      observedVideos.splice(idx, 1);
    }
    video.pause();
  }

  function getMediaSrc(el) {
    if (!el) return "";
    if (el.tagName === "VIDEO") {
      var source = el.querySelector("source");
      if (source && source.getAttribute("src")) return source.getAttribute("src");
      if (el.getAttribute("src")) return el.getAttribute("src");
      return el.getAttribute("poster") || "";
    }
    return el.getAttribute("src") || "";
  }

  function findShotIndex(src) {
    if (!src) return 0;
    var clean = src.replace(/\?.*$/, "");
    for (var i = 0; i < ALL_SHOTS.length; i++) {
      var s = ALL_SHOTS[i];
      if (s.video && (s.video === clean || clean.indexOf(s.video) !== -1)) {
        return i;
      }
      if (s.poster && (s.poster === clean || clean.indexOf(s.poster) !== -1)) {
        return i;
      }
      if (s.img && (s.img === clean || clean.indexOf(s.img) !== -1)) {
        return i;
      }
    }
    return 0;
  }

  function renderDesc(el, shot) {
    if (!el) return;
    while (el.firstChild) {
      el.removeChild(el.firstChild);
    }
    if (!shot.descParts) {
      el.textContent = shot.desc || "";
      return;
    }
    for (var i = 0; i < shot.descParts.length; i++) {
      var part = shot.descParts[i];
      if (typeof part === "string") {
        el.appendChild(document.createTextNode(part));
      } else if (part && part.href) {
        var a = document.createElement("a");
        a.href = part.href;
        a.textContent = part.text || part.href;
        if (part.external) {
          a.target = "_blank";
          a.rel = "noopener noreferrer";
        }
        el.appendChild(a);
      }
    }
  }

  function createShotVideo(shot, id) {
    var video = document.createElement("video");
    if (id) video.id = id;
    video.autoplay = true;
    video.setAttribute("autoplay", "");
    configureVideoElement(video);
    video.preload = "metadata";
    if (shot.poster) video.poster = shot.poster;
    video.width = shot.w;
    video.height = shot.h;
    video.setAttribute("aria-label", shot.title);
    video.setAttribute("data-zoom-title", shot.title);
    video.classList.toggle("is-contain", shot.fit === "contain");
    video.classList.toggle("is-inset", shot.fit === "inset");
    var source = document.createElement("source");
    source.src = shot.video;
    source.type = "video/mp4";
    video.appendChild(source);
    return video;
  }

  function createShotImg(shot, id) {
    var img = document.createElement("img");
    if (id) img.id = id;
    img.loading = "lazy";
    img.width = shot.w;
    img.height = shot.h;
    img.alt = shot.title;
    img.setAttribute("data-zoom-title", shot.title);
    img.classList.toggle("is-contain", shot.fit === "contain");
    img.classList.toggle("is-inset", shot.fit === "inset");
    img.src = shot.img;
    return img;
  }

  function fillShot(frameEl, mediaId, titleEl, descEl, shot) {
    if (frameEl) {
      var existing = frameEl.querySelector("video, img");
      if (shot.video) {
        if (existing && existing.tagName === "VIDEO" && getMediaSrc(existing) === shot.video) {
          existing.classList.toggle("is-contain", shot.fit === "contain");
          existing.classList.toggle("is-inset", shot.fit === "inset");
          existing.width = shot.w;
          existing.height = shot.h;
          existing.setAttribute("aria-label", shot.title);
          existing.setAttribute("data-zoom-title", shot.title);
          if (shot.poster) existing.poster = shot.poster;
          observeVideo(existing);
        } else {
          if (existing && existing.tagName === "VIDEO") {
            unobserveVideo(existing);
          }
          var nextVideo = createShotVideo(shot, mediaId);
          if (existing) {
            frameEl.replaceChild(nextVideo, existing);
          } else {
            frameEl.appendChild(nextVideo);
          }
          observeVideo(nextVideo);
          tryPlayVideo(nextVideo);
        }
      } else {
        if (existing && existing.tagName === "IMG") {
          existing.classList.toggle("is-contain", shot.fit === "contain");
          existing.classList.toggle("is-inset", shot.fit === "inset");
          existing.width = shot.w;
          existing.height = shot.h;
          existing.alt = shot.title;
          existing.setAttribute("data-zoom-title", shot.title);
          existing.src = shot.img;
        } else {
          if (existing && existing.tagName === "VIDEO") {
            unobserveVideo(existing);
          }
          var nextImg = createShotImg(shot, mediaId);
          if (existing) {
            frameEl.replaceChild(nextImg, existing);
          } else {
            frameEl.appendChild(nextImg);
          }
        }
      }
      if (frameEl.hasAttribute("data-zoomable")) {
        frameEl.setAttribute("aria-label", "View " + shot.title + " screenshot");
      }
    }
    if (titleEl) titleEl.textContent = shot.title;
    renderDesc(descEl, shot);
  }

  /* Observe all initial inline page videos */
  var initialVideos = document.querySelectorAll("main video");
  for (var iv = 0; iv < initialVideos.length; iv++) {
    observeVideo(initialVideos[iv]);
  }

  /* Balanced 2-up inline gallery */
  function wireGallery(prefix, slides) {
    var idx = 0;
    var leftFrame = document.getElementById(prefix + "LeftFrame");
    var leftTitle = document.getElementById(prefix + "LeftTitle");
    var leftDesc = document.getElementById(prefix + "LeftDesc");
    var rightFrame = document.getElementById(prefix + "RightFrame");
    var rightTitle = document.getElementById(prefix + "RightTitle");
    var rightDesc = document.getElementById(prefix + "RightDesc");
    var countEl = document.getElementById(prefix + "Count");
    var prevBtn = document.getElementById(prefix + "Prev");
    var nextBtn = document.getElementById(prefix + "Next");
    var panelEl = document.getElementById(prefix + "Pair");
    var tabs = document.querySelectorAll("[data-" + prefix + "-tab]");

    function render(nextIdx, focusActiveTab) {
      idx = ((nextIdx % slides.length) + slides.length) % slides.length;
      var s = slides[idx];

      fillShot(leftFrame, prefix + "LeftMedia", leftTitle, leftDesc, s.left);
      fillShot(rightFrame, prefix + "RightMedia", rightTitle, rightDesc, s.right);

      if (countEl) countEl.textContent = (idx + 1) + " / " + slides.length;

      for (var i = 0; i < tabs.length; i++) {
        var match = tabs[i].getAttribute("data-" + prefix + "-tab") === s.id;
        tabs[i].classList.toggle("is-active", match);
        if (tabs[i].getAttribute("role") === "tab") {
          tabs[i].setAttribute("aria-selected", match ? "true" : "false");
          tabs[i].setAttribute("tabindex", match ? "0" : "-1");
          if (match && panelEl && tabs[i].id) {
            panelEl.setAttribute("aria-labelledby", tabs[i].id);
          }
          if (match && focusActiveTab) {
            tabs[i].focus();
          }
        }
      }
    }

    if (prevBtn) prevBtn.addEventListener("click", function () { render(idx - 1, false); });
    if (nextBtn) nextBtn.addEventListener("click", function () { render(idx + 1, false); });

    for (var i = 0; i < tabs.length; i++) {
      tabs[i].addEventListener("click", function () {
        var targetId = this.getAttribute("data-" + prefix + "-tab");
        for (var k = 0; k < slides.length; k++) {
          if (slides[k].id === targetId) {
            render(k, false);
            break;
          }
        }
      });
      tabs[i].addEventListener("keydown", function (ev) {
        if (ev.key === "ArrowDown" || ev.key === "ArrowRight") {
          ev.preventDefault();
          ev.stopPropagation();
          render(idx + 1, true);
        } else if (ev.key === "ArrowUp" || ev.key === "ArrowLeft") {
          ev.preventDefault();
          ev.stopPropagation();
          render(idx - 1, true);
        } else if (ev.key === "Home") {
          ev.preventDefault();
          ev.stopPropagation();
          render(0, true);
        } else if (ev.key === "End") {
          ev.preventDefault();
          ev.stopPropagation();
          render(slides.length - 1, true);
        }
      });
    }

    render(0, false);
    return {
      next: function () { render(idx + 1, false); },
      prev: function () { render(idx - 1, false); }
    };
  }

  var featGallery = wireGallery("feat", FEATURE_SLIDES);

  /* Full-screen keyboard + click screenshot gallery */
  var lightbox = document.getElementById("lightbox");
  var lightboxImg = document.getElementById("lightboxImg");
  var lightboxVideo = document.getElementById("lightboxVideo");
  var lightboxTitle = document.getElementById("lightboxTitle");
  var lightboxCount = document.getElementById("lightboxCount");
  var lightboxDesc = document.getElementById("lightboxDesc");
  var lightboxThumbs = document.getElementById("lightboxThumbs");
  var lightboxClose = document.getElementById("lightboxClose");
  var lightboxPrev = document.getElementById("lightboxPrev");
  var lightboxNext = document.getElementById("lightboxNext");
  var lightboxPrevTop = document.getElementById("lightboxPrevTop");
  var lightboxNextTop = document.getElementById("lightboxNextTop");
  var lastFocused = null;
  var prevBodyOverflow = "";
  var lbIndex = 0;
  var thumbBtns = [];
  var FOCUSABLE_SELECTOR =
    'a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])';

  function getLightboxFocusables() {
    if (!lightbox) return [];
    var all = lightbox.querySelectorAll(FOCUSABLE_SELECTOR);
    var visible = [];
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (!el.hidden && el.getClientRects().length > 0 && window.getComputedStyle(el).visibility !== "hidden") {
        visible.push(el);
      }
    }
    return visible;
  }

  function clearLightboxVideo() {
    if (!lightboxVideo) return;
    lightboxVideo.pause();
    lightboxVideo.removeAttribute("src");
    lightboxVideo.removeAttribute("poster");
    lightboxVideo.load();
    lightboxVideo.hidden = true;
  }

  if (lightboxCount) {
    lightboxCount.textContent = "1 / " + ALL_SHOTS.length;
  }

  if (lightboxThumbs) {
    for (var t = 0; t < ALL_SHOTS.length; t++) {
      (function (shotIndex) {
        var shot = ALL_SHOTS[shotIndex];
        var btn = document.createElement("button");
        btn.type = "button";
        btn.className = "lightbox-thumb";
        btn.setAttribute("aria-label", shot.title);
        var im = document.createElement("img");
        im.src = shot.poster || shot.img;
        im.alt = "";
        im.loading = "lazy";
        var sp = document.createElement("span");
        sp.textContent = shot.shortTitle || shot.title;
        btn.appendChild(im);
        btn.appendChild(sp);
        btn.addEventListener("click", function () {
          showLightboxSlide(shotIndex);
        });
        lightboxThumbs.appendChild(btn);
        thumbBtns.push(btn);
      })(t);
    }
  }

  function showLightboxSlide(index) {
    lbIndex = ((index % ALL_SHOTS.length) + ALL_SHOTS.length) % ALL_SHOTS.length;
    var shot = ALL_SHOTS[lbIndex];
    if (shot.video && lightboxVideo) {
      if (lightboxImg) {
        lightboxImg.hidden = true;
        lightboxImg.removeAttribute("src");
      }
      configureVideoElement(lightboxVideo);
      lightboxVideo.hidden = false;
      lightboxVideo.poster = shot.poster || "";
      lightboxVideo.setAttribute("aria-label", shot.title);
      lightboxVideo.src = shot.video;
      lightboxVideo.load();
      if (document.hidden) {
        lightboxVideo.pause();
      } else {
        tryPlayVideo(lightboxVideo);
      }
    } else {
      clearLightboxVideo();
      if (lightboxImg) {
        lightboxImg.hidden = false;
        lightboxImg.removeAttribute("src");
        lightboxImg.alt = shot.title;
        lightboxImg.src = shot.img;
      }
    }
    if (lightboxTitle) lightboxTitle.textContent = shot.title;
    renderDesc(lightboxDesc, shot);
    if (lightboxCount) lightboxCount.textContent = (lbIndex + 1) + " / " + ALL_SHOTS.length;
    for (var i = 0; i < thumbBtns.length; i++) {
      var active = i === lbIndex;
      thumbBtns[i].classList.toggle("is-active", active);
      if (active && thumbBtns[i].scrollIntoView) {
        thumbBtns[i].scrollIntoView({ behavior: "smooth", block: "nearest", inline: "center" });
      }
    }
  }

  function openLightboxAt(index) {
    if (!lightbox || (!lightboxImg && !lightboxVideo)) return;
    if (lightbox.hidden) {
      lastFocused = document.activeElement;
      prevBodyOverflow = document.body.style.overflow;
      document.body.style.overflow = "hidden";
      lightbox.hidden = false;
    }
    showLightboxSlide(index);
    if (lightboxClose) lightboxClose.focus();
  }

  function closeLightbox() {
    if (!lightbox || lightbox.hidden) return;
    lightbox.hidden = true;
    document.body.style.overflow = prevBodyOverflow;
    prevBodyOverflow = "";
    clearLightboxVideo();
    if (lightboxImg) {
      lightboxImg.removeAttribute("src");
      lightboxImg.hidden = false;
    }
    if (lastFocused && typeof lastFocused.focus === "function") {
      lastFocused.focus();
    }
    lastFocused = null;
  }

  function syncLightboxVideoState() {
    if (!lightbox || lightbox.hidden || !lightboxVideo || lightboxVideo.hidden) return;
    if (document.hidden) {
      lightboxVideo.pause();
    } else {
      tryPlayVideo(lightboxVideo);
    }
  }

  document.addEventListener("visibilitychange", function () {
    syncAllInlineVideos();
    syncLightboxVideoState();
  });

  function openZoomable(el) {
    var media = (el.tagName === "IMG" || el.tagName === "VIDEO") ? el : el.querySelector("video, img");
    if (!media) return;
    openLightboxAt(findShotIndex(getMediaSrc(media)));
  }

  var zoomables = document.querySelectorAll("[data-zoomable]");
  for (var z = 0; z < zoomables.length; z++) {
    zoomables[z].addEventListener("click", function () {
      openZoomable(this);
    });
    zoomables[z].addEventListener("keydown", function (ev) {
      if (ev.key === "Enter" || ev.key === " " || ev.key === "Spacebar") {
        ev.preventDefault();
        openZoomable(this);
      }
    });
  }

  var openBtns = document.querySelectorAll("[data-open-gallery]");
  for (var b = 0; b < openBtns.length; b++) {
    openBtns[b].addEventListener("click", function () {
      var raw = this.getAttribute("data-open-gallery") || "0";
      var startAt = raw === "skins" ? SKIN_START_INDEX : parseInt(raw, 10);
      openLightboxAt(isNaN(startAt) ? 0 : startAt);
    });
  }

  if (lightboxDesc) {
    lightboxDesc.addEventListener("click", function (ev) {
      if (ev.target && ev.target.tagName === "A") {
        var href = ev.target.getAttribute("href") || "";
        if (href.charAt(0) === "#") {
          closeLightbox();
        }
      }
    });
  }
  if (lightboxPrev) lightboxPrev.addEventListener("click", function () { showLightboxSlide(lbIndex - 1); });
  if (lightboxNext) lightboxNext.addEventListener("click", function () { showLightboxSlide(lbIndex + 1); });
  if (lightboxPrevTop) lightboxPrevTop.addEventListener("click", function () { showLightboxSlide(lbIndex - 1); });
  if (lightboxNextTop) lightboxNextTop.addEventListener("click", function () { showLightboxSlide(lbIndex + 1); });
  if (lightboxClose) lightboxClose.addEventListener("click", closeLightbox);
  if (lightbox) {
    lightbox.addEventListener("click", function (ev) {
      if (ev.target === lightbox) closeLightbox();
    });
  }

  document.addEventListener("keydown", function (ev) {
    if (lightbox && !lightbox.hidden) {
      if (ev.key === "Tab") {
        var focusables = getLightboxFocusables();
        if (!focusables.length) {
          ev.preventDefault();
          return;
        }
        var first = focusables[0];
        var last = focusables[focusables.length - 1];
        if (ev.shiftKey) {
          if (document.activeElement === first || !lightbox.contains(document.activeElement)) {
            ev.preventDefault();
            last.focus();
          }
        } else {
          if (document.activeElement === last || !lightbox.contains(document.activeElement)) {
            ev.preventDefault();
            first.focus();
          }
        }
        return;
      }
      if (ev.key === "Escape") {
        ev.preventDefault();
        closeLightbox();
      } else if (ev.key === "ArrowRight") {
        ev.preventDefault();
        showLightboxSlide(lbIndex + 1);
      } else if (ev.key === "ArrowLeft") {
        ev.preventDefault();
        showLightboxSlide(lbIndex - 1);
      }
      return;
    }

    var tag = ev.target && ev.target.tagName ? ev.target.tagName.toLowerCase() : "";
    if (tag === "input" || tag === "textarea" || tag === "select") return;

    if (ev.key === "ArrowRight" || ev.key === "ArrowLeft") {
      var featEl = document.getElementById("features");
      var featRect = featEl ? featEl.getBoundingClientRect() : null;
      var vh = window.innerHeight || 800;
      var inFeat = featRect && featRect.top < vh * 0.65 && featRect.bottom > vh * 0.25;
      if (inFeat) {
        ev.preventDefault();
        if (ev.key === "ArrowRight") featGallery.next(); else featGallery.prev();
      }
    }
  });

  /* Games catalog filter */
  var searchInput = document.getElementById("gameSearch");
  var familyBtns = document.querySelectorAll("[data-family-filter]");
  var gameRows = document.querySelectorAll("#gamesTableBody tr[data-game-row]");
  var emptyRow = document.getElementById("gamesEmptyRow");
  var countEl = document.getElementById("gamesMatchCount");
  var activeFamily = "all";

  function filterGames() {
    if (!gameRows.length) return;
    var q = searchInput ? searchInput.value.trim().toLowerCase() : "";
    var shown = 0;

    for (var i = 0; i < gameRows.length; i++) {
      var row = gameRows[i];
      var fam = row.getAttribute("data-group") || "other";
      var hay = row.getAttribute("data-search") || "";

      var matchFam = activeFamily === "all" || fam === activeFamily;
      var matchText = !q || hay.indexOf(q) !== -1;

      var visible = matchFam && matchText;
      row.hidden = !visible;
      if (visible) shown++;
    }

    if (emptyRow) emptyRow.hidden = shown > 0;
    if (countEl) {
      countEl.textContent = shown + " / " + gameRows.length;
    }
  }

  if (searchInput) {
    searchInput.addEventListener("input", filterGames);
  }
  for (var f = 0; f < familyBtns.length; f++) {
    familyBtns[f].addEventListener("click", function () {
      activeFamily = this.getAttribute("data-family-filter") || "all";
      for (var k = 0; k < familyBtns.length; k++) {
        familyBtns[k].classList.toggle("is-active", familyBtns[k] === this);
      }
      filterGames();
    });
  }

  /* Active section highlight */
  var sections = document.querySelectorAll("section[data-nav-section]");
  var navLinks = document.querySelectorAll("[data-nav-target]");
  var navBar = document.querySelector(".nav-bar");
  var lastActiveId = "";

  function updateActiveNav() {
    if (!sections.length || !navLinks.length) return;
    var y = window.scrollY + 130;
    var current = sections[0].id;
    for (var i = 0; i < sections.length; i++) {
      if (sections[i].offsetTop <= y) {
        current = sections[i].id;
      }
    }
    var activeLink = null;
    for (var j = 0; j < navLinks.length; j++) {
      var match = navLinks[j].getAttribute("data-nav-target") === current;
      navLinks[j].classList.toggle("is-active", match);
      if (match) activeLink = navLinks[j];
    }
    if (current !== lastActiveId) {
      lastActiveId = current;
      if (navBar && activeLink && navBar.scrollWidth > navBar.clientWidth) {
        var targetLeft = Math.max(0, activeLink.offsetLeft - (navBar.clientWidth - activeLink.offsetWidth) / 2);
        navBar.scrollTo({ left: targetLeft, behavior: "smooth" });
      }
    }
  }

  window.addEventListener("scroll", updateActiveNav, { passive: true });
  updateActiveNav();
})();
