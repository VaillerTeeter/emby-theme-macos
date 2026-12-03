/* =============================================================================
   ves loading screen — vanilla JS, no dependencies, no network requests.
   Shows a full-page overlay until the Emby shell appears, then fades out.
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

  var MIN_MS = typeof CFG.minMs === 'number' ? CFG.minMs : 420;
  var MAX_MS = typeof CFG.maxMs === 'number' ? CFG.maxMs : 8000;
  var SOFT_MS = typeof CFG.softMs === 'number' ? CFG.softMs : 3000;

  var SHELL = [
    '#reactRoot',
    '.skinHeader',
    '.mainAnimatedPages',
    '.dialogContainer',
    '.headerTabs',
    '.itemsContainer',
    '.loginPage',
    '#loginPage',
    '.pageContainer',
    '[data-role="page"]'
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
    '<div class="ves-bar"><i></i></div>';

  var root = null;
  var startedAt = 0;
  var finished = false;
  var observer = null;
  var pollTimer = null;
  var maxTimer = null;

  function now() {
    return Date.now ? Date.now() : new Date().getTime();
  }

  function shellReady() {
    for (var i = 0; i < SHELL.length; i++) {
      if (document.querySelector(SHELL[i])) {
        return true;
      }
    }
    return false;
  }

  function hasForeignContent() {
    var body = document.body;
    if (!body) {
      return false;
    }
    for (var i = 0; i < body.children.length; i++) {
      if (body.children[i] !== root) {
        return true;
      }
    }
    return false;
  }

  function stopTimers() {
    if (observer) {
      observer.disconnect();
      observer = null;
    }
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
    if (maxTimer) {
      clearTimeout(maxTimer);
      maxTimer = null;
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
    document.body.appendChild(root);
    document.documentElement.className += ' ves-loading';

    if (window.MutationObserver) {
      observer = new MutationObserver(function () {
        if (shellReady()) {
          hide();
        }
      });
      observer.observe(document.body, { childList: true, subtree: true });
    }

    pollTimer = setInterval(function () {
      if (shellReady()) {
        hide();
      }
    }, 120);

    setTimeout(function () {
      if (!finished && now() - startedAt >= SOFT_MS && hasForeignContent()) {
        hide();
      }
    }, SOFT_MS + 50);

    maxTimer = setTimeout(hide, MAX_MS);
  }

  window.VES = window.VES || {};
  window.VES.loading = { hide: hide };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
})();
