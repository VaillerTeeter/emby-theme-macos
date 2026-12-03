/* =============================================================================
   ves loading screen — vanilla JS, no dependencies, no network requests.

   Stays on screen until Emby has rendered real content AND its own loading
   spinners are gone. There is no time based auto-hide: the overlay leaves only
   when the app is actually usable, or when the user clicks it.

   Kill switch: open the page with ?ves=off, or set localStorage.ves_off = '1'.
   ========================================================================== */
(function () {
  'use strict';

  var CFG = window.VES_LOADING_CONFIG || {};

  try {
    if (location.search && /[?&]ves=off(?:&|$)/.test(location.search)) {
      return;
    }
    if (window.localStorage && window.localStorage.getItem('ves_off') === '1') {
      return;
    }
  } catch (e) {}

  var MIN_MS = typeof CFG.minMs === 'number' ? CFG.minMs : 800;
  var HINT_MS = typeof CFG.hintMs === 'number' ? CFG.hintMs : 20000;
  var CALM_TICKS = 2;

  /* Emby finished rendering something usable. */
  var CONTENT_NODES = [
    'input[name="username"]',
    'input[type="password"]',
    '.loginPage',
    '#loginPage',
    '.detailPageWrapperContainer',
    '.dashboardSection',
    '.settingsContainer'
  ];

  var CONTENT_LISTS = [
    '.cardBox',
    '.cardScalable',
    '.itemsContainer .listItem',
    '.listItem'
  ];

  /* Emby draws these while it is still fetching data. */
  var SPINNERS = [
    '.docspinner',
    '.spinnerContainer',
    '.spinner',
    '.progressring',
    '.mdl-spinner'
  ];

  var MARKUP =
    '<div class="ves-mark">' +
    '<svg viewBox="0 0 100 100" aria-hidden="true">' +
    '<rect x="6" y="6" width="88" height="88" rx="24" fill="#12161c" ' +
    'stroke="rgba(255,255,255,.08)"/>' +
    '<path d="M40 32 L70 50 L40 68 Z" fill="#52b54b"/>' +
    '</svg>' +
    '</div>' +
    '<div class="ves-word">Emby</div>' +
    '<div class="ves-sub">正在载入</div>' +
    '<div class="ves-bar"><i></i></div>' +
    '<div class="ves-hint">点击任意位置关闭</div>';

  var root = null;
  var startedAt = 0;
  var finished = false;
  var pollTimer = null;
  var hintTimer = null;
  var calmTicks = 0;

  function now() {
    return Date.now ? Date.now() : new Date().getTime();
  }

  function isVisible(el) {
    if (!el) {
      return false;
    }
    try {
      var r = el.getBoundingClientRect();
      return !!(r && r.width > 0 && r.height > 0);
    } catch (e) {
      return true;
    }
  }

  function anyVisible(selectors) {
    for (var i = 0; i < selectors.length; i++) {
      try {
        if (isVisible(document.querySelector(selectors[i]))) {
          return true;
        }
      } catch (e) {}
    }
    return false;
  }

  function anyListed(selectors) {
    for (var i = 0; i < selectors.length; i++) {
      try {
        if (document.querySelectorAll(selectors[i]).length > 0) {
          return true;
        }
      } catch (e) {}
    }
    return false;
  }

  function contentReady() {
    return anyVisible(CONTENT_NODES) || anyListed(CONTENT_LISTS);
  }

  function spinnerBusy() {
    return anyVisible(SPINNERS);
  }

  function stopTimers() {
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
    if (hintTimer) {
      clearTimeout(hintTimer);
      hintTimer = null;
    }
  }

  function remove() {
    if (root && root.parentNode) {
      root.parentNode.removeChild(root);
    }
    root = null;
    document.documentElement.className =
      document.documentElement.className.replace(/\s*\bves-loading\b/g, '');
  }

  function hide() {
    if (finished) {
      return;
    }
    finished = true;
    stopTimers();

    var wait = MIN_MS - (now() - startedAt);
    if (wait < 0) {
      wait = 0;
    }
    setTimeout(function () {
      if (!root) {
        return;
      }
      root.className += ' ves-out';
      setTimeout(remove, 420);
    }, wait);
  }

  function tick() {
    // Content must be there and Emby's own spinners must be gone for a moment,
    // otherwise we would uncover its boot animation.
    if (contentReady() && !spinnerBusy()) {
      calmTicks++;
      if (calmTicks >= CALM_TICKS) {
        hide();
      }
    } else {
      calmTicks = 0;
    }
  }

  function start() {
    if (!document.body) {
      return;
    }
    startedAt = now();

    root = document.createElement('div');
    root.id = 'ves-loading';
    root.setAttribute('role', 'status');
    root.setAttribute('aria-live', 'polite');
    root.innerHTML = MARKUP;

    if (root.addEventListener) {
      root.addEventListener('click', hide, false);
    } else if (root.attachEvent) {
      root.attachEvent('onclick', hide);
    }

    document.body.appendChild(root);
    document.documentElement.className += ' ves-loading';

    pollTimer = setInterval(tick, 100);

    hintTimer = setTimeout(function () {
      if (!finished && root) {
        root.className += ' ves-slow';
      }
    }, HINT_MS);
  }

  window.VES = window.VES || {};
  window.VES.loading = { hide: hide };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
})();
