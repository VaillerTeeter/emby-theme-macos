/* =============================================================================
   ves detail hero — paints the item backdrop behind the whole detail page.

   - mounts only on the item page and only from 50em up, where Emby itself
     hides .itemBackdropContainer and shows no artwork
   - issues exactly one request: the same backdrop at a higher resolution; if
     that picture is missing the page is left exactly as Emby rendered it
   - the style class is added after the image has loaded, so there is no empty
     box and no flash while navigating between items
   - degrades silently: no ApiClient, no item id, no backdrop -> untouched
   - kill switch: ?ves=off / localStorage.ves_off = '1'
   ========================================================================== */
(function () {
  'use strict';

  var CLASS = 'ves-detail';
  var HERO_WIDTH = 1920;

  try {
    if (location.search && /[?&]ves=off(?:&|$)/.test(location.search)) {
      return;
    }
    if (window.localStorage && window.localStorage.getItem('ves_off') === '1') {
      return;
    }
  } catch (e) {}

  var state = {
    el: null,
    id: '',
    applied: false,
    token: 0
  };

  var observer = null;
  var debounce = null;

  function log() {
    try {
      var args = ['[ves] detail'].concat([].slice.call(arguments));
      console.log.apply(console, args);
    } catch (e) {}
  }

  function api() {
    return window.ApiClient;
  }

  /* Detail routes look like #/item?id=1234 (older builds use #!/item?id=). */
  function itemId() {
    var m = /[?&]id=([^&]+)/.exec(location.hash || '');
    if (!m) {
      return '';
    }
    try {
      return decodeURIComponent(m[1]);
    } catch (e) {
      return m[1];
    }
  }

  /* Emby only draws its own backdrop below 50em, so only take over above it. */
  function isWide() {
    if (window.matchMedia) {
      try {
        return window.matchMedia('(min-width: 50em)').matches;
      } catch (e) {}
    }
    return (window.innerWidth || 0) >= 800;
  }

  function setHeaderOffset() {
    var hdr = document.querySelector('.skinHeader') || document.querySelector('.header');
    if (hdr && hdr.offsetHeight) {
      document.documentElement.style.setProperty('--vh-header', hdr.offsetHeight + 'px');
    }
  }

  function backdropUrl(id) {
    var a = api();
    if (!a || !a.getUrl) {
      return '';
    }
    return a.getUrl('Items/' + id + '/Images/Backdrop/0', {
      maxWidth: HERO_WIDTH,
      quality: 82
    });
  }

  function revert() {
    if (state.el) {
      state.el.classList.remove(CLASS);
      state.el.style.removeProperty('--vd-bg');
    }
    if (state.applied) {
      log('hero off');
    }
    state.el = null;
    state.id = '';
    state.applied = false;
    state.token++;
  }

  function apply(view, id) {
    var token = ++state.token;
    var url = backdropUrl(id);
    if (!url) {
      return;
    }
    var img = new Image();
    img.onload = function () {
      if (token !== state.token || !view.parentNode) {
        return;
      }
      state.el = view;
      state.id = id;
      state.applied = true;
      setHeaderOffset();
      view.style.setProperty('--vd-bg', 'url("' + url + '")');
      view.classList.add(CLASS);
      log('hero on ' + id);
    };
    img.onerror = function () {
      /* No backdrop for this item: leave Emby's page exactly as it is. */
    };
    img.src = url;
  }

  function sync() {
    if (!document.body) {
      return;
    }
    var view = document.querySelector('.itemView');
    var id = itemId();
    if (!view || !id || !api() || !isWide()) {
      revert();
      return;
    }
    if (state.applied && state.el === view && state.id === id) {
      return;
    }
    revert();
    apply(view, id);
  }

  function queue() {
    if (debounce) {
      return;
    }
    debounce = setTimeout(function () {
      debounce = null;
      sync();
    }, 150);
  }

  function onResize() {
    setHeaderOffset();
    queue();
  }

  function boot() {
    sync();
    if (window.MutationObserver && document.body) {
      observer = new MutationObserver(queue);
      observer.observe(document.body, { childList: true, subtree: true });
    }
    setInterval(queue, 800);
    window.addEventListener('hashchange', queue, false);
    window.addEventListener('resize', onResize, false);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();
