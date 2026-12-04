// =============================================================================
// ves home hero — a full width carousel prepended to Emby's home page.
//
// - reads the library list and the newest items through Emby's own ApiClient
// - mounts only when the home page is on screen, and removes itself otherwise
// - degrades silently: no client, no libraries, no backdrops or any API error
//   leaves Emby's page exactly as it was
// - kill switch: ?ves=off / localStorage.ves_off = '1'
// =============================================================================
(function () {
  'use strict';

  var CFG = window.VES_HOME_CONFIG || {};

  try {
    if (location.search && /[?&]ves=off(?:&|$)/.test(location.search)) {
      return;
    }
    if (window.localStorage && window.localStorage.getItem('ves_off') === '1') {
      return;
    }
  } catch (e) {}

  var INTERVAL = typeof CFG.interval === 'number' ? CFG.interval : 5000;
  var PER_LIB = typeof CFG.perLib === 'number' ? CFG.perLib : 10;
  var FETCH_LIMIT = 40;
  var FIELDS =
    'Overview,Genres,ProductionYear,RunTimeTicks,CommunityRating,' +
    'OfficialRating,BackdropImageTags,ImageTags';

  /* Only real titles belong in the hero: no seasons, folders or loose files. */
  var ITEM_TYPES = 'Movie,Series';

  /* Library views that never have usable hero art (boxsets, playlists). */
  var SKIP_VIEWS = { boxsets: 1, playlists: 1 };

  /* Unmatched files carry their on-disk name, e.g. "Some.Movie.2024.mkv". */
  var FILE_EXT = /\.(mkv|mp4|m4v|avi|mov|wmv|flv|webm|rmvb|mpg|mpeg|ts|m2ts|iso|strm|divx|vob)$/i;

  /* Library junk that Emby sometimes reports as a real title. */
  var JUNK_NAME = new RegExp(
    '^(?:第\\s*[0-9一二三四五六七八九十百]+\\s*[季部期]' +
      '|season\\s*\\d*|series\\s*\\d+|s\\d{1,2}(?:e\\d+)?|specials?|extras?|featurettes?' +
      '|幕后花絮|花絮|特典|预告|sample|scans?|ova|oad|sp)$',
    'i',
  );

  /* Anchors are resolved at runtime by findAnchor(); nothing to declare here. */

  var SKELETON =
    '<div class="vh-bd vh-bd-a"></div>' +
    '<div class="vh-bd vh-bd-b"></div>' +
    '<div class="vh-shade"></div>' +
    '<div class="vh-tabs"></div>' +
    '<div class="vh-body">' +
    '<h1 class="vh-title"></h1>' +
    '<div class="vh-meta"></div>' +
    '<div class="vh-overview"></div>' +
    '<div class="vh-actions">' +
    '<button class="vh-btn" type="button">查看详情</button>' +
    '</div>' +
    '</div>' +
    '<div class="vh-nav">' +
    '<button class="vh-arrow vh-prev" type="button" aria-label="\u4e0a\u4e00\u4e2a">\u2039</button>' +
    '<button class="vh-arrow vh-next" type="button" aria-label="\u4e0b\u4e00\u4e2a">\u203a</button>' +
    '</div>' +
    '<div class="vh-dots"></div>';

  var state = {
    uid: '',
    views: [],
    cache: {},
    items: [],
    libIndex: 0,
    itemIndex: 0,
    layer: 0,
    timer: null,
    paused: false,
    mounted: false,
    root: null,
    wrap: null,
    layers: [],
    anchorSel: '',
    lastGood: null,
  };

  var observer = null;
  var debounce = null;
  var warned = false;

  /* ?ves=off kill switch is handled above; nothing else to configure here. */

  function log() {
    try {
      var args = ['[ves] home'].concat([].slice.call(arguments));
      console.log.apply(console, args);
    } catch (e) {}
  }

  function api() {
    return window.ApiClient;
  }

  function qs(sel, root) {
    return (root || document).querySelector(sel);
  }

  // Emby 4.10 renders the home page from /web/home/home.html:
  //   <div class="view ... withTabs">
  //     <div class="tabContent ..." data-index="0"> ... sections ... </div>
  //   </div>
  // Older builds used .homeSectionsContainer, kept as a fallback.
  function findAnchor() {
    var view = null;
    try {
      view = document.querySelector('.view.withTabs');
    } catch (e) {}

    if (view) {
      var tab = view.querySelector('.tabContent[data-index="0"]');
      if (tab) {
        return { el: tab, sel: '.view.withTabs .tabContent[data-index="0"]' };
      }
    }

    var legacy = null;
    try {
      legacy = document.querySelector('.homeSectionsContainer');
    } catch (e) {}
    if (legacy && legacy.parentNode) {
      return { el: legacy, sel: '.homeSectionsContainer' };
    }
    return null;
  }

  function hasBackdrop(item) {
    return !!(item && item.Id && item.BackdropImageTags && item.BackdropImageTags.length > 0);
  }

  function hasPoster(item) {
    return !!(item && item.Id && item.ImageTags && item.ImageTags.Primary);
  }

  function hasArt(item) {
    return hasBackdrop(item) || hasPoster(item);
  }

  function backdropUrl(item, width) {
    var a = api();
    if (!a || !item) {
      return '';
    }
    var w = width || 1920;
    if (hasBackdrop(item)) {
      return a.getUrl('Items/' + item.Id + '/Images/Backdrop/0', {
        maxWidth: w,
        quality: 82,
        tag: item.BackdropImageTags[0],
      });
    }
    if (hasPoster(item)) {
      // Fallback: libraries without backdrop art still get a hero; the shade
      // layer plus background-size: cover hides the portrait framing.
      return a.getUrl('Items/' + item.Id + '/Images/Primary', {
        maxWidth: w,
        quality: 90,
        tag: item.ImageTags.Primary,
      });
    }
    return '';
  }

  function cleanName(item) {
    var n = item && item.Name ? String(item.Name) : '';
    return n.replace(FILE_EXT, '').replace(/\s+/g, ' ').trim();
  }

  function minutes(item) {
    if (!item || !item.RunTimeTicks) {
      return '';
    }
    var m = Math.round(item.RunTimeTicks / 600000000);
    if (!m) {
      return '';
    }
    return m >= 60 ? Math.floor(m / 60) + 'h ' + (m % 60) + 'm' : m + 'm';
  }

  function prefetch(item) {
    if (!hasArt(item)) {
      return;
    }
    try {
      var img = new Image();
      img.src = backdropUrl(item, 1280);
    } catch (e) {}
  }

  function openItem(id) {
    if (!id) {
      return;
    }
    var Emby = window.Emby;
    if (Emby && Emby.Page && typeof Emby.Page.showItem === 'function') {
      try {
        Emby.Page.showItem(id);
        return;
      } catch (e) {}
    }
    var prefix = (location.hash || '').indexOf('#!') === 0 ? '#!' : '#';
    location.hash = prefix + '/item?id=' + id;
  }

  function stopTimer() {
    if (state.timer) {
      clearTimeout(state.timer);
      state.timer = null;
    }
  }

  function schedule() {
    stopTimer();
    if (!state.mounted) {
      return;
    }
    state.timer = setTimeout(function () {
      if (!state.paused && state.items.length > 0) {
        advance(1);
      }
      schedule();
    }, INTERVAL);
  }

  // Step inside the current library; at either end hop into the next one so the
  // hero keeps rotating across every library without a click.
  function advance(step) {
    if (state.items.length === 0) {
      return;
    }
    var n = state.itemIndex + step;
    if (n >= 0 && n < state.items.length) {
      show(n);
      return;
    }
    if (state.views.length < 2) {
      show(n);
      return;
    }
    var dir = step > 0 ? 1 : -1;
    var target = (state.libIndex + dir + state.views.length) % state.views.length;
    selectLib(target, null, dir < 0);
  }

  function setMeta(item) {
    var box = qs('.vh-meta', state.root);
    if (!box) {
      return;
    }
    box.innerHTML = '';
    var parts = [];
    if (item.ProductionYear) {
      parts.push(String(item.ProductionYear));
    }
    if (item.Genres && item.Genres.length > 0) {
      parts.push(item.Genres.slice(0, 2).join(' / '));
    }
    if (item.CommunityRating) {
      parts.push('\u2605 ' + Number(item.CommunityRating).toFixed(1));
    }
    var dur = minutes(item);
    if (dur) {
      parts.push(dur);
    }
    if (item.OfficialRating) {
      parts.push(item.OfficialRating);
    }
    for (var i = 0; i < parts.length; i++) {
      var span = document.createElement('span');
      span.textContent = parts[i];
      box.appendChild(span);
    }
  }

  function markDots() {
    var dots = qs('.vh-dots', state.root);
    if (!dots) {
      return;
    }
    for (var i = 0; i < dots.children.length; i++) {
      dots.children[i].className = 'vh-dot' + (i === state.itemIndex ? ' is-on' : '');
    }
  }

  function show(index) {
    if (state.items.length === 0 || !state.root) {
      return;
    }
    state.itemIndex = (index + state.items.length) % state.items.length;
    var item = state.items[state.itemIndex];

    var next = state.layer === 0 ? 1 : 0;
    var layer = state.layers[next];
    var url = backdropUrl(item, 1920);
    if (layer && url) {
      layer.style.backgroundImage = 'url("' + url + '")';
      if (state.layers[state.layer]) {
        state.layers[state.layer].className = 'vh-bd';
      }
      layer.className = 'vh-bd is-on';
      state.layer = next;
    }

    var title = qs('.vh-title', state.root);
    if (title) {
      title.textContent = cleanName(item);
    }
    setMeta(item);
    var overview = qs('.vh-overview', state.root);
    if (overview) {
      overview.textContent = item.Overview || '';
    }

    markDots();
    prefetchNext();
  }

  // Warm the next frame: the following item, or the first item of the next
  // library once this one is exhausted.
  function prefetchNext() {
    var nxt = state.itemIndex + 1;
    if (nxt < state.items.length) {
      prefetch(state.items[nxt]);
      return;
    }
    if (state.views.length < 2) {
      return;
    }
    var view = state.views[(state.libIndex + 1) % state.views.length];
    var cached = view && state.cache[view.Id];
    if (cached && cached.length > 0) {
      prefetch(cached[0]);
    }
  }

  function renderDots() {
    var dots = qs('.vh-dots', state.root);
    if (!dots) {
      return;
    }
    dots.innerHTML = '';
    if (state.items.length < 2) {
      return;
    }
    for (var i = 0; i < state.items.length; i++) {
      var d = document.createElement('div');
      d.className = 'vh-dot' + (i === state.itemIndex ? ' is-on' : '');
      d.dataset.index = String(i);
      dots.appendChild(d);
    }
  }

  function setItems(items, startIndex) {
    state.items = items || [];
    var start = typeof startIndex === 'number' ? startIndex : 0;
    if (start < 0) {
      start = 0;
    }
    if (start > state.items.length - 1) {
      start = state.items.length > 0 ? state.items.length - 1 : 0;
    }
    state.itemIndex = start;
    if (state.items.length > 0) {
      state.lastGood = { lib: state.libIndex, items: state.items };
    }
    if (!state.root) {
      return;
    }
    renderDots();
    if (state.items.length === 0) {
      if (state.root) {
        state.root.className = 'is-empty';
      }
      var t = qs('.vh-title', state.root);
      if (t) {
        t.textContent = '\u6682\u65e0\u53ef\u7528\u6761\u76ee';
      }
      var m = qs('.vh-meta', state.root);
      if (m) {
        m.innerHTML = '';
      }
      var o = qs('.vh-overview', state.root);
      if (o) {
        o.textContent = '';
      }
      return;
    }
    if (state.root && state.root.className) {
      state.root.className = '';
    }
    show(state.itemIndex);
    schedule();
  }

  function renderTabs() {
    var box = qs('.vh-tabs', state.root);
    if (!box) {
      return;
    }
    box.innerHTML = '';
    for (var i = 0; i < state.views.length; i++) {
      var b = document.createElement('div');
      b.className = 'vh-tab' + (i === state.libIndex ? ' is-on' : '');
      b.dataset.index = String(i);
      b.textContent = state.views[i].Name || '\u5a92\u4f53\u5e93';
      box.appendChild(b);
    }
  }

  function selectLib(i, tries, fromEnd) {
    if (!state.root || state.views.length === 0) {
      return;
    }
    state.libIndex = i;
    renderTabs();
    var view = state.views[i];
    var cached = state.cache[view.Id];
    if (cached) {
      setItems(cached, fromEnd ? cached.length - 1 : 0);
      return;
    }
    var a = api();
    if (!a) {
      return;
    }
    var url = a.getUrl('Users/' + state.uid + '/Items', {
      ParentId: view.Id,
      Recursive: true,
      SortBy: 'DateCreated',
      SortOrder: 'Descending',
      Limit: FETCH_LIMIT,
      Fields: FIELDS,
      IncludeItemTypes: ITEM_TYPES,
      ImageTypeLimit: 2,
      EnableImageTypes: 'Backdrop,Primary',
    });
    a.getJSON(url)
      .then(function (res) {
        var items = (res && res.Items) || [];
        var withBd = [];
        var withArt = [];
        for (var k = 0; k < items.length; k++) {
          var it = items[k];
          if (!it || JUNK_NAME.test(cleanName(it))) {
            continue;
          }
          if (hasBackdrop(it) && withBd.length < PER_LIB) {
            withBd.push(it);
          }
          if (hasArt(it) && withArt.length < PER_LIB) {
            withArt.push(it);
          }
        }
        var out = withBd.length > 0 ? withBd : withArt;
        if (out.length === 0) {
          /* Empty library: skip to the next one that has something to show. */
          var tried = tries || {};
          tried[i] = true;
          for (var n = 1; n <= state.views.length; n++) {
            var cand = (i + n) % state.views.length;
            if (!tried[cand]) {
              selectLib(cand, tried, fromEnd);
              return;
            }
          }
          /* Every library is empty: fall back to the last one that had items. */
          if (state.lastGood && state.lastGood.lib !== i) {
            selectLib(state.lastGood.lib, null, fromEnd);
            return;
          }
          setItems([]);
          return;
        }
        state.cache[view.Id] = out;
        setItems(out, fromEnd ? out.length - 1 : 0);
      })
      .catch(function (e) {
        log('items failed', e && e.message);
        setItems([]);
      });
  }

  // Emby 4.10 returns the id synchronously (a string); older builds returned a
  // promise. Accept both so the chain never dies on .then is not a function.
  function currentUserId(a) {
    try {
      var id = a.getCurrentUserId();
      return id && typeof id.then === 'function' ? id : Promise.resolve(id);
    } catch (e) {
      return Promise.reject(e);
    }
  }

  function load() {
    var a = api();
    if (!a || !a.getCurrentUserId || !a.getJSON) {
      log('ApiClient not ready, staying hidden');
      unmount();
      return;
    }
    if (state.views.length > 0) {
      renderTabs();
      selectLib(0);
      return;
    }
    currentUserId(a)
      .then(function (uid) {
        if (!uid) {
          throw new Error('no current user');
        }
        state.uid = uid;
        return a.getJSON(a.getUrl('Users/' + uid + '/Views'));
      })
      .then(function (res) {
        var views = (res && res.Items) || [];
        var keep = [];
        for (var i = 0; i < views.length; i++) {
          var v = views[i];
          if (!v || !v.Id) {
            continue;
          }
          if (v.CollectionType && SKIP_VIEWS[v.CollectionType]) {
            continue;
          }
          keep.push(v);
        }
        state.views = keep;
        if (state.views.length === 0) {
          log('no libraries');
          unmount();
          return;
        }
        renderTabs();
        selectLib(0);
      })
      .catch(function (e) {
        log('load failed', e && e.message);
        unmount();
      });
  }

  function onRootClick(ev) {
    var node = ev.target;
    var hitControl = false;
    while (node && node !== state.root) {
      var cls = node.className;
      if (typeof cls === 'string' && /(^|\s)vh-(tab|arrow|dot)(\s|$)/.test(cls)) {
        hitControl = true;
        break;
      }
      node = node.parentNode;
    }
    if (!hitControl && state.items.length > 0) {
      openItem(state.items[state.itemIndex].Id);
    }
  }

  function onRootOver(ev) {
    var cls = ev.target && ev.target.className;
    if (typeof cls === 'string' && /(^|\s)vh-(tab|arrow|dot)(\s|$)/.test(cls)) {
      return;
    }
    state.paused = true;
  }

  function onRootOut() {
    state.paused = false;
  }

  function onControlClick(ev) {
    var node = ev.target;
    var cls = node && node.className;
    if (typeof cls !== 'string') {
      return;
    }
    var idx = Number.parseInt(node.dataset.index, 10);
    if (/(^|\s)vh-tab(\s|$)/.test(cls)) {
      selectLib(idx || 0);
    } else if (/(^|\s)vh-dot(\s|$)/.test(cls)) {
      show(idx || 0);
      schedule();
    } else if (/(^|\s)vh-prev(\s|$)/.test(cls)) {
      advance(-1);
      schedule();
    } else if (/(^|\s)vh-next(\s|$)/.test(cls)) {
      advance(1);
      schedule();
    }
  }

  function onKey(ev) {
    if (!state.mounted || state.items.length === 0) {
      return;
    }
    if (ev.key === 'ArrowLeft') {
      advance(-1);
      schedule();
    } else if (ev.key === 'ArrowRight') {
      advance(1);
      schedule();
    }
  }

  function applyHeaderOffset() {
    if (!state.root) {
      return;
    }
    var hdr = document.querySelector('.skinHeader') || document.querySelector('.header');
    if (hdr && hdr.offsetHeight) {
      state.root.style.setProperty('--vh-header', hdr.offsetHeight + 'px');
    }
  }

  function onResize() {
    applyHeaderOffset();
  }

  function mount(anchor) {
    if (state.mounted) {
      return;
    }
    var root = document.createElement('section');
    root.id = 'ves-home';
    root.innerHTML = SKELETON;

    // A plain block wrapper keeps the hero full width even when Emby's tab
    // content happens to be a row flex container.
    var wrap = document.createElement('div');
    wrap.className = 'vh-wrap';
    wrap.appendChild(root);
    anchor.el.insertBefore(wrap, anchor.el.firstChild);

    state.wrap = wrap;
    state.root = root;
    state.mounted = true;
    state.anchorSel = anchor.sel;
    state.layers = [qs('.vh-bd-a', root), qs('.vh-bd-b', root)];

    // Emby draws its header over the content: reserve its height so the hero
    // fills exactly one screen and never covers the header buttons.
    applyHeaderOffset();
    window.addEventListener('resize', onResize, false);

    root.addEventListener('click', onControlClick, false);
    root.addEventListener('click', onRootClick, false);
    root.addEventListener('mouseover', onRootOver, false);
    root.addEventListener('mouseout', onRootOut, false);
    document.addEventListener('keydown', onKey, false);

    log('mounted into ' + anchor.sel);
    load();
  }

  function unmount() {
    stopTimer();
    if (state.mounted && state.wrap && state.wrap.parentNode) {
      state.wrap.parentNode.removeChild(state.wrap);
    } else if (state.mounted && state.root && state.root.parentNode) {
      state.root.parentNode.removeChild(state.root);
    }
    if (state.mounted) {
      document.removeEventListener('keydown', onKey, false);
      window.removeEventListener('resize', onResize, false);
      log('unmounted');
    }
    state.wrap = null;
    state.root = null;
    state.mounted = false;
    state.items = [];
    state.libIndex = 0;
    state.itemIndex = 0;
    state.layers = [];
  }

  function check() {
    if (!document.body) {
      return;
    }
    if (!window.ApiClient) {
      return;
    }
    var anchor = findAnchor();
    if (!anchor) {
      if (state.mounted) {
        unmount();
      } else if (!warned) {
        warned = true;
        log('anchor not found - home hero disabled');
      }
      return;
    }
    if (state.mounted && state.wrap && state.wrap.parentNode) {
      return;
    }
    if (state.mounted) {
      unmount();
    }
    mount(anchor);
  }

  function queueCheck() {
    if (debounce) {
      return;
    }
    debounce = setTimeout(function () {
      debounce = null;
      check();
    }, 150);
  }

  function boot() {
    check();
    if (window.MutationObserver && document.body) {
      observer = new MutationObserver(queueCheck);
      observer.observe(document.body, { childList: true, subtree: true });
    }
    setInterval(queueCheck, 800);
  }

  window.VES = window.VES || {};
  window.VES.home = {
    refresh: function () {
      state.cache = {};
      if (state.mounted) {
        unmount();
        check();
      }
    },
    unmount: unmount,
  };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();
