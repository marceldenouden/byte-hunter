/* Byte Hunter dashboard. Plain JS, no build step; charts by the bundled ECharts. */
(function () {
  'use strict';

  // the API lives next to the UI: /<prefix>/byte-hunter/ -> /<prefix>/api/byte-hunter
  const API = location.pathname.replace(/\/byte-hunter(\/.*)?$/, '') + '/api/byte-hunter';

  // fixed colour per category, so a category keeps its colour whatever is filtered.
  // System, Byte Hunter and custom categories are overhead or context: neutral grey.
  const CATEGORY_SLOTS = {
    Application: 1, Unattributed: 2, Interoperability: 3, HealthShare: 4,
    Code: 5, Analytics: 6, Logs: 7, Temporary: 8
  };

  // Hide checkboxes: state key and API parameter, checkbox id, label
  const HIDE_FILTERS = [['hideInterop', 'hide-interop', 'Interop'], ['hideHealthShare', 'hide-healthshare', 'HealthShare']];

  const state = {
    snapshots: [],
    snapshotId: null,
    namespace: null,
    tab: 'overview',
    includeSystem: false,
    hideInterop: false,
    hideHealthShare: false,
    charts: {},
    polling: null,
    // ids (strings) ticked on the Snapshots tab
    selected: new Set(),
    deleting: false
  };

  const $ = (id) => document.getElementById(id);

  // ---------------------------------------------------------------- helpers

  function css(name) {
    return getComputedStyle(document.body).getPropertyValue(name).trim();
  }

  function categoryColor(category) {
    const slot = CATEGORY_SLOTS[category];
    return slot ? css('--series-' + slot) : css('--neutral');
  }

  /** MB value to a compact human size */
  function size(mb) {
    if (mb === '' || mb === null || mb === undefined) return '';
    const value = Number(mb);
    const abs = Math.abs(value);
    if (abs >= 1024 * 1024) return (value / 1024 / 1024).toFixed(2) + ' TB';
    if (abs >= 1024) return (value / 1024).toFixed(abs >= 10240 ? 1 : 2) + ' GB';
    if (abs >= 1) return value.toFixed(abs >= 100 ? 0 : 1) + ' MB';
    if (abs === 0) return '0';
    return Math.round(value * 1024) + ' KB';
  }

  function signedSize(mb) {
    const value = Number(mb);
    if (value === 0) return '0';
    return (value > 0 ? '+' : '\u2212') + size(Math.abs(value));
  }

  function escapeHtml(text) {
    return String(text ?? '').replace(/[&<>"']/g, (c) => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    }[c]));
  }

  function el(tag, attrs, children) {
    const node = document.createElement(tag);
    Object.entries(attrs || {}).forEach(([key, value]) => {
      if (key === 'text') node.textContent = value;
      else if (key === 'className') node.className = value;
      else node.setAttribute(key, value);
    });
    (children || []).forEach((child) => node.append(child));
    return node;
  }

  // ---------------------------------------------------------------- API

  class HttpError extends Error {
    constructor(status, message) { super(message); this.status = status; }
  }

  async function api(path, options = {}) {
    const response = await fetch(API + path, {
      credentials: 'same-origin',
      ...options,
      headers: { Accept: 'application/json', ...(options.headers || {}) }
    });
    let body = null;
    const text = await response.text();
    if (text) {
      try { body = JSON.parse(text); } catch (e) { body = null; }
    }
    if (response.status === 401) {
      showLogin();
      throw new HttpError(401, 'Not logged in');
    }
    if (!response.ok) {
      throw new HttpError(response.status, (body && (body.error || (body.errors && body.errors[0] && body.errors[0].error))) || response.statusText);
    }
    return body;
  }

  function showError(error) {
    if (error && error.status === 401) return;
    $('message').textContent = error ? error.message : '';
    $('message').hidden = !error;
  }

  // ---------------------------------------------------------------- login

  /**
   * Byte Killer is armed in this browser tab only: a login, a new tab or Log out start as read-only Byte Hunter,
   * also while deleting is switched on for the instance (CleanupEnabled). Terminal and API follow the setting.
   */
  const KILLER_ARMED = 'byte-killer-armed';

  function showLogin() {
    $('app').hidden = true;
    $('logout').hidden = true;
    $('login').hidden = false;
  }

  $('login-form').addEventListener('submit', async (event) => {
    event.preventDefault();
    const form = event.target;
    $('login-error').hidden = true;
    try {
      // one Basic authenticated call creates the session, the cookie does the rest
      const credentials = btoa(unescape(encodeURIComponent(form.user.value + ':' + form.password.value)));
      const response = await fetch(API + '/status', {
        credentials: 'same-origin',
        headers: { Authorization: 'Basic ' + credentials, Accept: 'application/json' }
      });
      form.password.value = '';
      if (response.status === 401) throw new Error('User name or password is not correct');
      if (response.status === 403) throw new Error('This user does not have the %Admin_Manage privilege');
      if (!response.ok) throw new Error(response.statusText);
      $('login').hidden = true;
      // every login starts as read-only Byte Hunter
      sessionStorage.removeItem(KILLER_ARMED);
      start();
    } catch (error) {
      $('login-error').textContent = error.message;
      $('login-error').hidden = false;
    }
  });

  $('logout').addEventListener('click', async () => {
    try { await api('/logout', { method: 'POST' }); } catch (e) { /* session already gone */ }
    sessionStorage.removeItem(KILLER_ARMED);
    showLogin();
  });

  // ---------------------------------------------------------------- about and help

  /** One panel at a time; help opens at the section of the current tab */
  function showPanel(name, open) {
    for (const other of ['about', 'help']) {
      const show = open && other === name;
      $(other).hidden = !show;
      $(other + '-toggle').setAttribute('aria-expanded', String(show));
    }
    if (open && name === 'help') showHelp(state.tab);
  }

  function showHelp(section) {
    const known = document.querySelector('#help section[data-help="' + section + '"]') ? section : 'start';
    document.querySelectorAll('#help section').forEach((s) => { s.hidden = s.dataset.help !== known; });
    document.querySelectorAll('#help .help-nav button').forEach((b) => b.setAttribute('aria-current', String(b.dataset.help === known)));
  }

  $('about-toggle').addEventListener('click', () => showPanel('about', $('about').hidden));
  $('help-toggle').addEventListener('click', () => showPanel('help', $('help').hidden));
  document.querySelectorAll('#help .help-nav button').forEach((b) => b.addEventListener('click', () => showHelp(b.dataset.help)));
  document.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return;
    for (const name of ['about', 'help']) {
      if (!$(name).hidden) {
        showPanel(name, false);
        $(name + '-toggle').focus();
      }
    }
  });
  document.addEventListener('click', (e) => {
    for (const name of ['about', 'help']) {
      if (!$(name).hidden && !$(name).contains(e.target) && !$(name + '-toggle').contains(e.target)) showPanel(name, false);
    }
  });

  // ---------------------------------------------------------------- theme

  $('theme').addEventListener('click', () => {
    const dark = document.documentElement.dataset.theme
      ? document.documentElement.dataset.theme === 'dark'
      : matchMedia('(prefers-color-scheme: dark)').matches;
    document.documentElement.dataset.theme = dark ? 'light' : 'dark';
    localStorage.setItem('byte-hunter-theme', document.documentElement.dataset.theme);
    renderCurrent();
  });
  const savedTheme = localStorage.getItem('byte-hunter-theme');
  if (savedTheme) document.documentElement.dataset.theme = savedTheme;
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', renderCurrent);

  // ---------------------------------------------------------------- charts

  function chart(id) {
    if (!state.charts[id]) {
      state.charts[id] = echarts.init($(id), null, { renderer: 'canvas' });
    }
    return state.charts[id];
  }

  window.addEventListener('resize', () => Object.values(state.charts).forEach((c) => c.resize()));

  /** Replace the option of a chart and mark its card as drawn */
  function draw(id, option) {
    chart(id).setOption(option, true);
    drawn($(id));
  }

  // ---------------------------------------------------------------- loading

  /** A card that is not drawn after this many ms shows "Loading..." until it is */
  const SLOW_MS = 2000;
  /** Time to draw one treemap global, measured on every draw: predicts whether the next one is slow */
  let treemapMsPerLeaf = 0.05;
  const renders = {};

  /**
   * Start a render of the cards in <root> (a tab, or one card). Their cards are pending until drawn;
   * the ones still pending after SLOW_MS show a loading overlay. A newer render in the same scope
   * makes this one stale: check current(render) after every await and stop when it is not.
   */
  function beginRender(scope, root) {
    const previous = renders[scope];
    if (previous) {
      clearTimeout(previous.timer);
      previous.cards.forEach((card) => card.classList.remove('pending', 'loading'));
    }
    const cards = root.classList.contains('card') ? [root] : Array.from(root.querySelectorAll('.card'));
    const render = { scope, cards, started: Date.now() };
    renders[scope] = render;
    cards.forEach((card) => card.classList.add('pending'));
    render.timer = setTimeout(() => {
      if (current(render)) render.cards.filter((c) => c.classList.contains('pending')).forEach((c) => c.classList.add('loading'));
    }, SLOW_MS);
    return render;
  }

  const current = (render) => renders[render.scope] === render;

  function endRender(render) {
    if (!current(render)) return;
    clearTimeout(render.timer);
    render.cards.forEach((card) => card.classList.remove('pending', 'loading'));
  }

  function drawn(node) {
    const card = node.closest('.card');
    if (card) card.classList.remove('pending', 'loading');
  }

  /**
   * Show the loading overlay on a card right away and let the browser paint it, before work that
   * blocks the page (drawing a big treemap): a timer cannot fire while the page is busy.
   */
  async function loadingNow(id) {
    const card = $(id).closest('.card');
    if (card) card.classList.add('loading');
    await new Promise((resolve) => requestAnimationFrame(() => setTimeout(resolve, 0)));
  }

  function baseOption() {
    return {
      animation: false,
      textStyle: { fontFamily: 'system-ui, -apple-system, Segoe UI, sans-serif', color: css('--text-secondary') },
      tooltip: {
        backgroundColor: css('--surface-1'),
        borderColor: css('--border'),
        textStyle: { color: css('--text-primary') },
        extraCssText: 'box-shadow: 0 2px 8px rgba(0,0,0,0.15); border-radius: 8px;'
      }
    };
  }

  /**
   * Value axis for sizes in MB. ECharts picks round steps in MB, which show as odd KB/GB
   * values (0.3 MB = 307 KB), so pick a round step in the unit the labels use instead.
   * signed: labels get a + or - sign (growth).
   */
  function sizeAxis(values, signed) {
    const numbers = values.map(Number).filter((v) => Number.isFinite(v));
    const maxAbs = Math.max(0, ...numbers.map(Math.abs));
    const units = [[1024 * 1024, 'TB'], [1024, 'GB'], [1, 'MB'], [1 / 1024, 'KB']];
    const [unit, label] = units.find(([div]) => maxAbs >= div) || units[units.length - 1];
    const axis = {
      type: 'value',
      splitLine: { lineStyle: { color: css('--grid'), width: 1, type: 'solid' } },
      axisLine: { show: false },
      axisLabel: { color: css('--text-muted'), formatter: (v) => (signed ? signedSize(v) : size(v)) }
    };
    if (maxAbs === 0) return axis;

    // about four steps of 1, 2, 2.5 or 5 x 10^n in the display unit
    const rough = maxAbs / unit / 4;
    const power = Math.pow(10, Math.floor(Math.log10(rough)));
    const step = [1, 2, 2.5, 5, 10].find((f) => f * power >= rough) * power;
    const interval = step * unit;
    // as many decimals as the step has: 2.5 -> 1, 0.25 -> 2, 50 -> 0
    const decimals = (String(Number(step.toPrecision(2))).split('.')[1] || '').length;
    const format = (v) => {
      const text = (Math.abs(v) / unit).toFixed(decimals) + ' ' + label;
      if (v === 0) return '0';
      return signed ? (v > 0 ? '+' : '\u2212') + text : text;
    };
    return {
      ...axis,
      interval,
      min: Math.min(0, Math.floor(Math.min(...numbers) / interval) * interval),
      max: Math.max(0, Math.ceil(Math.max(...numbers) / interval) * interval),
      axisLabel: { ...axis.axisLabel, formatter: format }
    };
  }

  function categoryAxis(names) {
    return {
      type: 'category',
      data: names,
      inverse: true,
      axisTick: { show: false },
      axisLine: { lineStyle: { color: css('--axis') } },
      axisLabel: { color: css('--text-secondary') }
    };
  }

  function tooltipRow(color, label, value) {
    return '<div style="display:flex;gap:8px;align-items:center;justify-content:space-between">'
      + '<span><span style="display:inline-block;width:12px;height:2px;background:' + color + ';vertical-align:middle;margin-right:6px"></span>'
      + escapeHtml(label) + '</span><strong>' + escapeHtml(value) + '</strong></div>';
  }

  function chartHeight(id, rows, min) {
    // bars are at most 24px, the rest of each band is air; keep the axis band inside the box
    $(id).style.height = Math.max(min || 160, rows * 34 + 60) + 'px';
    if (state.charts[id]) state.charts[id].resize();
  }

  // ---------------------------------------------------------------- tables

  /**
   * columns: [{label, value(row), num?, render?(row) -> Node|string, sort?(row), head?() -> Node}]
   * Sortable tables sort on header click. onRowClick(row) makes rows selectable by click and Enter.
   * pageSize: show that many rows, with buttons below the table for more. Sorting sorts all rows.
   * rowClass(row): a class for the row, such as "deleted".
   */
  function table(id, columns, rows, onRowClick, pageSize, rowClass) {
    const node = $(id);
    node.view = { columns, rows, onRowClick, pageSize, rowClass, limit: pageSize || Infinity, sort: null };
    drawTable(node);
  }

  function drawTable(node) {
    const view = node.view;
    const { columns, onRowClick } = view;
    let rows = view.rows;
    if (view.sort) {
      const key = columns[view.sort.index].sort || columns[view.sort.index].value;
      rows = rows.slice().sort((a, b) => {
        const x = key(a), y = key(b);
        const order = (typeof x === 'number' && typeof y === 'number') ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true });
        return view.sort.ascending ? order : -order;
      });
    }
    node.replaceChildren();
    const head = el('tr');
    columns.forEach((column, index) => {
      const th = el('th', { className: column.num ? 'num' : '' });
      th.append(column.head ? column.head() : column.label);
      if (node.classList.contains('sortable')) {
        if (view.sort && view.sort.index === index) th.setAttribute('aria-sort', view.sort.ascending ? 'ascending' : 'descending');
        th.addEventListener('click', () => {
          view.sort = { index, ascending: th.getAttribute('aria-sort') !== 'ascending' };
          drawTable(node);
        });
      }
      head.append(th);
    });
    node.append(el('thead', {}, [head]));
    const body = el('tbody');
    rows.slice(0, view.limit).forEach((row) => {
      const tr = el('tr', { className: (view.rowClass && view.rowClass(row)) || '' });
      if (onRowClick) {
        tr.tabIndex = 0;
        const select = () => {
          node.querySelectorAll('tbody tr').forEach((r) => r.removeAttribute('aria-selected'));
          tr.setAttribute('aria-selected', 'true');
          onRowClick(row);
        };
        tr.addEventListener('click', select);
        tr.addEventListener('keydown', (e) => { if (e.key === 'Enter') select(); });
      }
      columns.forEach((column) => {
        const td = el('td', { className: column.num ? 'num' : '' });
        const content = column.render ? column.render(row) : column.value(row);
        td.append(content instanceof Node ? content : document.createTextNode(content ?? ''));
        tr.append(td);
      });
      body.append(tr);
    });
    if (!rows.length) {
      body.append(el('tr', {}, [el('td', { text: 'No data', colspan: columns.length, className: 'muted' })]));
    }
    node.append(body);
    drawMore(node, rows.length);
    drawn(node);
  }

  /** "Showing 20 of 312" with buttons for more rows, below a paged table */
  function drawMore(node, total) {
    const view = node.view;
    if (!node.more) {
      node.more = el('div', { className: 'table-more' });
      (node.closest('.table-wrap') || node).after(node.more);
    }
    node.more.replaceChildren();
    if (!view.pageSize || total <= view.pageSize) return;
    const button = (text, limit) => {
      const b = el('button', { type: 'button', className: 'ghost', text });
      b.addEventListener('click', () => { view.limit = limit; drawTable(node); });
      return b;
    };
    if (total > view.limit) {
      node.more.append(el('span', { className: 'muted', text: 'Showing ' + count(view.limit) + ' of ' + count(total) }),
        button('Show ' + Math.min(view.pageSize, total - view.limit) + ' more', view.limit + view.pageSize),
        button('Show all', Infinity));
    } else {
      node.more.append(el('span', { className: 'muted', text: 'Showing all ' + count(total) }), button('Show fewer', view.pageSize));
    }
  }

  function categoryCell(category) {
    const span = el('span');
    span.append(el('span', { className: 'swatch', style: 'background:' + categoryColor(category) }), category);
    return span;
  }

  const SHARED_STREAM = 'shared stream storage';

  /** ^CacheStream: the default location of standalone global streams, used by many classes */
  function sharedStreamCell() {
    return el('span', { className: 'muted', text: SHARED_STREAM,
      title: 'Default location of standalone global streams, used by many classes, so no single class owns it' });
  }

  function globalClass(g) {
    if (g.sharedStream) return SHARED_STREAM;
    return g.className + (g.classCount > 1 ? '  (+' + (g.classCount - 1) + ' subclasses)' : '');
  }

  function withTags(text, tags) {
    const span = el('span', { text });
    tags.filter(Boolean).forEach((tag) => span.append(el('span', { className: 'tag', text: tag })));
    return span;
  }

  // ---------------------------------------------------------------- snapshots & scanning

  async function loadSnapshots(selectId) {
    state.snapshots = await api('/snapshots');
    const completed = state.snapshots.filter((s) => s.status === 'completed');
    const select = $('snapshot');
    select.replaceChildren(...completed.map((s) => el('option', {
      value: s.id, text: '#' + s.id + '  ' + s.startTime + '  (' + s.mode + ')'
    })));
    if (selectId && completed.some((s) => String(s.id) === String(selectId))) state.snapshotId = String(selectId);
    else if (!completed.some((s) => String(s.id) === String(state.snapshotId))) state.snapshotId = completed.length ? String(completed[0].id) : null;
    select.value = state.snapshotId || '';

    // newest first, like the API; Growth defaults to the two latest snapshots
    state.completed = completed;
    for (const [fromId, toId] of SNAPSHOT_PAIRS) {
      for (const id of [fromId, toId]) {
        $(id).replaceChildren(...completed.map((s) => el('option', { value: s.id, text: '#' + s.id + '  ' + s.startTime })));
      }
      if (completed.length) {
        $(toId).value = completed[0].id;
        $(fromId).value = completed[Math.min(1, completed.length - 1)].id;
      }
      constrainPair(fromId, toId);
    }

    const running = state.snapshots.find((s) => s.status === 'running' || s.status === 'queued');
    if (running) watchScan(running.id);
    showScanStatus(state.snapshots[0]);
  }

  /**
   * Scan failures get their own line: #message is cleared on every redraw, so a failure shown
   * there disappeared straight away. This one stays until the latest snapshot is no longer failed.
   */
  function showScanStatus(latest) {
    const failed = latest && latest.status === 'failed';
    $('scan-message').hidden = !failed;
    if (!failed) return;
    $('scan-message').textContent = 'Last scan (#' + latest.id + ', ' + latest.startTime + ') failed'
      + (latest.progressText ? ' at "' + latest.progressText + '"' : '')
      + ': ' + (latest.message || 'no error message recorded');
  }

  $('scan').addEventListener('click', async () => {
    showError(null);
    $('scan-message').hidden = true;
    try {
      const snapshot = await api('/snapshots', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ mode: $('mode').value })
      });
      watchScan(snapshot.id);
    } catch (error) {
      showError(error);
    }
  });

  function watchScan(id) {
    if (state.polling) return;
    $('scan').disabled = true;
    $('progress').hidden = false;
    const tick = async () => {
      try {
        const snapshot = await api('/snapshots/' + id);
        $('progress-fill').style.width = snapshot.progress + '%';
        $('progress-text').textContent = snapshot.progress + '%  ' + snapshot.progressText;
        if (snapshot.status === 'running' || snapshot.status === 'queued') {
          state.polling = setTimeout(tick, 1500);
          return;
        }
        state.polling = null;
        $('scan').disabled = false;
        $('progress').hidden = true;
        // loadSnapshots shows the failure, if any, through showScanStatus
        await loadSnapshots(snapshot.status === 'completed' ? snapshot.id : null);
        renderCurrent();
      } catch (error) {
        state.polling = null;
        $('scan').disabled = false;
        showError(error);
      }
    };
    tick();
  }

  // ---------------------------------------------------------------- tabs & filters

  document.querySelectorAll('.tabs button').forEach((button) => {
    button.addEventListener('click', () => {
      state.tab = button.dataset.tab;
      document.querySelectorAll('.tabs button').forEach((b) => b.setAttribute('aria-selected', String(b === button)));
      document.querySelectorAll('.tab').forEach((tab) => { tab.hidden = tab.id !== 'tab-' + state.tab; });
      renderCurrent();
    });
  });

  $('snapshot').addEventListener('change', (e) => { state.snapshotId = e.target.value; renderCurrent(); });
  $('include-system').addEventListener('change', (e) => { state.includeSystem = e.target.checked; renderCurrent(); });
  HIDE_FILTERS.forEach(([key, id]) => {
    $(id).addEventListener('change', (e) => { state[key] = e.target.checked; renderCurrent(); });
  });
  $('include-system-namespaces').addEventListener('change', (e) => {
    state.includeSystemNamespaces = e.target.checked;
    fillNamespaceSelectors();
    renderCurrent();
  });
  // every change goes through renderCurrent: same loading state, stale answers ignored
  $('namespace').addEventListener('change', (e) => { state.namespace = e.target.value; renderCurrent(); });
  $('class-namespace').addEventListener('change', (e) => { state.namespace = e.target.value; renderCurrent(); });
  // From/To snapshot selectors of the Growth and Classes tabs
  const SNAPSHOT_PAIRS = [['compare-from', 'compare-to'], ['class-from', 'class-to']];
  for (const [fromId, toId] of SNAPSHOT_PAIRS) {
    for (const id of [fromId, toId]) {
      $(id).addEventListener('change', () => { constrainPair(fromId, toId); renderCurrent(); });
    }
  }

  /** Position of a snapshot in state.completed, 0 = newest */
  function snapshotIndex(id) {
    return state.completed.findIndex((s) => String(s.id) === String(id));
  }

  /**
   * From must be older than To. From only offers snapshots older than To; when To moves to
   * or before From, From moves to the snapshot just before To. The oldest snapshot cannot be To.
   */
  function constrainPair(fromId, toId) {
    const from = $(fromId), to = $(toId);
    const last = state.completed.length - 1;
    if (last < 1) return;
    if (snapshotIndex(to.value) >= last) to.value = state.completed[last - 1].id;
    const toIndex = snapshotIndex(to.value);
    if (snapshotIndex(from.value) <= toIndex) from.value = state.completed[toIndex + 1].id;
    Array.from(to.options).forEach((option) => { option.disabled = snapshotIndex(option.value) >= last; });
    Array.from(from.options).forEach((option) => { option.disabled = snapshotIndex(option.value) <= toIndex; });
  }

  /** Time between two IRIS timestamps: "3.5 hours" under a day, "5.1 days" from a day on */
  function duration(fromTime, toTime) {
    const hours = (Date.parse(toTime.replace(' ', 'T')) - Date.parse(fromTime.replace(' ', 'T'))) / 3600000;
    if (hours >= 24) return (hours / 24).toFixed(1) + ' days';
    if (hours < 0.05) return 'less than 0.1 hours';
    return hours.toFixed(1) + ' hours';
  }

  async function renderCurrent() {
    if ($('app').hidden) return;
    showError(null);
    const tab = $('tab-' + state.tab);
    // the Snapshots tab also lists failed scans and the orphan scan needs no snapshot
    const none = !state.snapshotId && state.tab !== 'snapshots' && state.tab !== 'orphans';
    $('no-snapshot').hidden = !none;
    tab.classList.toggle('nothing-to-show', none);
    if (none) {
      $('tiles').replaceChildren();
      return;
    }
    // keep the previous render at reduced opacity while reloading, no flash
    document.querySelectorAll('.tab').forEach((t) => { t.style.opacity = ''; });
    tab.style.opacity = 0.6;
    updateFilterNotes();
    const render = beginRender('tab', tab);
    try {
      if (state.tab === 'snapshots') {
        await renderSnapshots(render);
        return;
      }
      if (state.tab === 'orphans') {
        await renderOrphans(render);
        return;
      }
      await loadNamespaces();
      if (!current(render)) return;
      if (state.tab === 'overview') await renderOverview(render);
      else if (state.tab === 'namespace') await renderNamespace(render);
      else if (state.tab === 'classes') await renderClasses(render);
      else await renderGrowth(render);
    } catch (error) {
      if (current(render)) showError(error);
    } finally {
      if (current(render)) {
        tab.style.opacity = '';
        endRender(render);
      }
    }
  }

  /** Query string with the filters plus extra parameters; withSystem = false leaves out "Show system databases" */
  function filterQuery(extra, withSystem = true) {
    const params = new URLSearchParams(extra || {});
    if (withSystem && state.includeSystem) params.set('includeSystem', '1');
    HIDE_FILTERS.forEach(([key]) => { if (state[key]) params.set(key, '1'); });
    const text = params.toString();
    return text ? '?' + text : '';
  }

  /** Labels of the ticked Hide checkboxes */
  const hiddenNames = () => HIDE_FILTERS.filter(([key]) => state[key]).map(([, , label]) => label);

  /** Label every filtered view, so a filtered total is never taken for the real disk usage */
  function updateFilterNotes() {
    const hidden = hiddenNames();
    const text = hidden.length ? 'excluding ' + hidden.join(' and ') : '';
    document.querySelectorAll('.filter-note').forEach((node) => { node.textContent = text; node.hidden = !text; });
    document.querySelectorAll('.physical-note').forEach((node) => { node.hidden = !text; });
  }

  /**
   * Load the namespaces of the snapshot, again whenever a filter changes. "System namespaces" are
   * the ones whose own globals database is a system database, independent of the filters.
   */
  async function loadNamespaces() {
    const key = state.snapshotId + filterQuery();
    if (state.namespacesFor === key) return;
    const base = '/snapshots/' + state.snapshotId + '/namespaces';
    // all: everything; withoutSystem: system databases hidden, Hide filters applied; current: as the views show it
    const requests = [api(base + '?includeSystem=1'), api(base + filterQuery({}, false))];
    if (state.includeSystem) requests.push(api(base + filterQuery()));
    const [all, withoutSystem, filtered = withoutSystem] = await Promise.all(requests);
    // withoutSystem is ordered by size: the first one with data is the default selection
    const withData = withoutSystem.filter((n) => n.globalCount > 0).map((n) => n.namespace);
    state.namespaceNames = all.map((n) => n.namespace).sort((a, b) => a.localeCompare(b));
    // system namespace: its own globals database is a system database (%SYS, HSLIB, HSSYS, ...)
    state.systemNamespaces = new Set(all.filter((n) => n.systemNamespace).map((n) => n.namespace));
    state.allNamespaces = new Map(all.map((n) => [n.namespace, n]));
    state.namespaceRows = filtered;
    state.shownNamespaces = new Map(filtered.map((n) => [n.namespace, n]));
    // default: the largest non-system namespace with its own data
    state.defaultNamespace = withData.find((ns) => !state.systemNamespaces.has(ns))
      || state.namespaceNames.find((ns) => !state.systemNamespaces.has(ns)) || state.namespaceNames[0] || null;
    state.namespacesFor = key;
    fillNamespaceSelectors();
  }

  /**
   * Fill the namespace selectors of the Namespace and Classes tabs. Called after loading and on
   * every change of "Show system namespaces", so the list always matches the checkbox.
   */
  function fillNamespaceSelectors() {
    if (!state.namespaceNames) return;
    let names = state.includeSystemNamespaces ? state.namespaceNames : state.namespaceNames.filter((ns) => !state.systemNamespaces.has(ns));
    // an instance with only system namespaces still needs something to pick
    if (!names.length) names = state.namespaceNames;
    // keep the selection when it is still listed, else the largest namespace with its own data
    if (!names.includes(state.namespace)) {
      state.namespace = names.includes(state.defaultNamespace) ? state.defaultNamespace : names[0] || null;
    }
    for (const id of ['namespace', 'class-namespace']) {
      $(id).replaceChildren(...names.map((ns) => el('option', { value: ns, text: ns })));
      $(id).value = state.namespace || '';
    }
  }

  /**
   * Hint above the namespace views. When the filters leave nothing of the namespace (its data is all
   * in system databases while those are hidden, or all in hidden categories) it replaces the empty
   * charts and tables, and this returns true. Otherwise it says how much the Hide filters leave out.
   */
  function namespaceHint(id) {
    const shown = state.shownNamespaces.get(state.namespace), all = state.allNamespaces.get(state.namespace);
    const names = hiddenNames();
    const untick = 'Untick "Hide ' + names.join('" or "Hide ') + '" to see it.';
    let text = '', empty = false;
    if (shown && all && !(shown.globalCount > 0) && all.globalCount > 0) {
      empty = true;
      text = shown.hiddenGlobalCount > 0
        ? state.namespace + ' only has ' + names.join(' and ') + ' data' + (state.includeSystem ? '' : ' outside system databases') + '. ' + untick
        : state.namespace + ' only has data in system databases. Tick "Show system databases" to see it.';
    } else if (shown && shown.hiddenMB > 0) {
      // new databases always hold empty code globals, so "only hidden data" rarely means nothing is left
      const share = Math.round(100 * shown.hiddenMB / (Number(shown.allocatedMB) + Number(shown.hiddenMB)));
      text = size(shown.hiddenMB) + ' of ' + state.namespace + ' (' + share + '%) is ' + names.join(' and ') + ' data and hidden. ' + untick;
    }
    $(id).hidden = !text;
    $(id).textContent = text;
    $(id).closest('.tab').classList.toggle('nothing-to-show', empty);
    return empty;
  }

  // ---------------------------------------------------------------- overview

  async function renderOverview(render) {
    const id = state.snapshotId;
    const [snapshot, databases] = await Promise.all([api('/snapshots/' + id), api('/snapshots/' + id + '/databases')]);
    if (!current(render)) return;
    // with the current filters, loaded by loadNamespaces
    const namespaces = state.namespaceRows;
    $('instance').textContent = snapshot.host + ' / ' + snapshot.instance;
    $('instance').title = snapshot.version;

    const shown = databases.filter((d) => state.includeSystem || !d.isSystem);
    const sum = (rows, key) => rows.reduce((total, row) => total + (Number(row[key]) || 0), 0);
    const tiles = [
      ['On disk', size(sum(shown, 'sizeMB')), 'database files' + (state.includeSystem ? '' : ', system hidden')],
      ['Allocated to globals', size(sum(shown, 'allocatedMB')), shown.reduce((n, d) => n + (Number(d.globalCount) || 0), 0).toLocaleString() + ' globals'],
      ['Free inside files', size(sum(shown, 'freeMB')), 'reclaimable by compact and truncate'],
      ['Databases', String(shown.length), snapshot.namespaceCount + ' namespaces']
    ];
    // stream folders: file streams take disk space outside the database files (snapshots since 0.12)
    if (shown.some((d) => d.streamFiles !== '' && d.streamFiles !== undefined)) {
      tiles.splice(1, 0, ['Stream files', size(sum(shown, 'streamMB')),
        sum(shown, 'streamFiles').toLocaleString() + ' files in stream folders, outside the database files']);
    }
    $('tiles').replaceChildren(...tiles.map(([label, value, sub]) => el('div', { className: 'tile' }, [
      el('div', { className: 'label', text: label }),
      el('div', { className: 'value', text: value }),
      el('div', { className: 'sub', text: sub })
    ])));

    // stacked horizontal bars: allocated + free + overhead = file size
    const names = shown.map((d) => d.name);
    const surface = css('--surface-1');
    const segment = (name, color, values, last) => ({
      name, type: 'bar', stack: 'size', data: values, barMaxWidth: 24,
      itemStyle: { color, borderColor: surface, borderWidth: 1, borderRadius: last ? [0, 4, 4, 0] : 0 },
      emphasis: { focus: 'series' }
    });
    const allocated = shown.map((d) => Number(d.allocatedMB) || 0);
    const free = shown.map((d) => Number(d.freeMB) || 0);
    const other = shown.map((d, i) => Math.max(0, (Number(d.sizeMB) || 0) - allocated[i] - free[i]));
    chartHeight('chart-databases', names.length);
    draw('chart-databases', {
      ...baseOption(),
      legend: { top: 0, left: 0, textStyle: { color: css('--text-secondary') }, itemWidth: 10, itemHeight: 10 },
      grid: { left: 8, right: 24, top: 32, bottom: 8, containLabel: true },
      xAxis: sizeAxis(shown.map((d, i) => allocated[i] + free[i] + other[i])),
      yAxis: categoryAxis(names),
      tooltip: {
        ...baseOption().tooltip, trigger: 'axis', axisPointer: { type: 'shadow' },
        formatter: (params) => {
          const d = shown[params[0].dataIndex];
          return '<strong>' + escapeHtml(d.name) + '</strong> &middot; ' + escapeHtml(size(d.sizeMB)) + ' file'
            + params.map((p) => tooltipRow(p.color, p.seriesName, size(p.value))).join('');
        }
      },
      series: [
        segment('Allocated to globals', css('--series-1'), allocated),
        segment('Free', css('--series-2'), free),
        segment('Overhead', css('--neutral'), other, true)
      ]
    });

    table('table-databases', [
      { label: 'Database', value: (d) => d.name, render: (d) => withTags(d.name, [d.isSystem && 'system', d.isRemote && 'remote', d.readOnly && 'read-only']) },
      { label: 'File', value: (d) => size(d.sizeMB), num: true },
      { label: 'Allocated', value: (d) => size(d.allocatedMB), num: true },
      { label: 'Used', value: (d) => size(d.usedMB), num: true },
      { label: 'Free', value: (d) => size(d.freeMB), num: true },
      { label: 'Max', value: (d) => (Number(d.maxSizeMB) ? size(d.maxSizeMB) : 'unlimited'), num: true },
      { label: 'Globals', value: (d) => (d.globalCount === '' ? '' : Number(d.globalCount).toLocaleString()), num: true },
      { label: 'Stream files', value: (d) => (d.streamFiles === '' || d.streamFiles === undefined ? '' : size(d.streamMB)), sort: (d) => Number(d.streamMB) || 0, num: true,
        render: (d) => (d.streamFiles === '' || d.streamFiles === undefined ? ''
          : el('span', { text: size(d.streamMB), title: Number(d.streamFiles).toLocaleString() + ' files in ' + d.streamFolder })) },
      { label: 'Namespaces', value: (d) => d.namespaces.join(', ') },
      { label: 'Directory', value: (d) => d.directory, render: (d) => d.error ? el('span', { className: 'warn', text: d.directory + '  ' + d.error }) : d.directory }
    ], shown);

    // one series: one colour, title names it, no legend box
    chartHeight('chart-namespaces', namespaces.length);
    draw('chart-namespaces', {
      ...baseOption(),
      grid: { left: 8, right: 64, top: 8, bottom: 8, containLabel: true },
      xAxis: sizeAxis(namespaces.map((n) => n.allocatedMB)),
      yAxis: categoryAxis(namespaces.map((n) => n.namespace)),
      tooltip: {
        ...baseOption().tooltip, trigger: 'item',
        formatter: (p) => {
          const n = namespaces[p.dataIndex];
          return '<strong>' + escapeHtml(size(n.allocatedMB)) + '</strong> ' + escapeHtml(n.namespace)
            + '<br>' + escapeHtml(n.globalCount.toLocaleString()) + ' globals in ' + escapeHtml(n.databaseCount) + ' databases'
            + (n.hiddenMB > 0 ? '<br>' + escapeHtml(size(n.hiddenMB)) + ' hidden by the filters' : '');
        }
      },
      series: [{
        type: 'bar', barMaxWidth: 24, data: namespaces.map((n) => n.allocatedMB),
        itemStyle: { color: css('--series-1'), borderRadius: [0, 4, 4, 0] },
        label: { show: true, position: 'right', color: css('--text-secondary'), formatter: (p) => size(p.value) }
      }]
    });
    chart('chart-namespaces').off('click');
    chart('chart-namespaces').on('click', (p) => {
      state.namespace = namespaces[p.dataIndex].namespace;
      // a system namespace is only in the selectors with "Show system namespaces" ticked
      if (state.systemNamespaces.has(state.namespace) && !state.includeSystemNamespaces) {
        state.includeSystemNamespaces = $('include-system-namespaces').checked = true;
      }
      fillNamespaceSelectors();
      document.querySelector('.tabs button[data-tab="namespace"]').click();
    });

    table('table-namespaces', [
      { label: 'Namespace', value: (n) => n.namespace },
      { label: 'Allocated', value: (n) => size(n.allocatedMB), num: true },
      { label: 'Databases', value: (n) => n.databaseCount, num: true },
      { label: 'Globals', value: (n) => n.globalCount.toLocaleString(), num: true }
    ], namespaces);
  }

  // ---------------------------------------------------------------- namespace

  async function renderNamespace(render) {
    if (!state.namespace) return;
    $('namespace').value = state.namespace;
    if (namespaceHint('namespace-hint')) return;
    const base = '/snapshots/' + state.snapshotId + '/namespaces/' + encodeURIComponent(state.namespace);
    const [detail, tree] = await Promise.all([
      api(base + filterQuery({ top: 0 })),
      api(base + '/tree' + filterQuery())
    ]);
    if (!current(render)) return;

    // treemap: database > category > global, coloured by category
    const surface = css('--surface-1');
    const categoriesSeen = new Set();
    const data = tree.children.map((db) => ({
      name: db.name,
      itemStyle: { color: css('--neutral') },
      children: db.children.map((category) => {
        categoriesSeen.add(category.name);
        const color = categoryColor(category.name);
        return {
          name: category.name,
          itemStyle: { color },
          children: category.children.map((g) => ({ ...g, category: category.name, database: db.name, itemStyle: { color } }))
        };
      })
    }));
    const legend = $('legend-categories');
    legend.replaceChildren(...[...categoriesSeen].sort().map((category) => {
      const span = el('span');
      span.append(el('i', { style: 'background:' + categoryColor(category) }), category);
      return span;
    }));

    // drawing blocks the page, so a timer cannot show the overlay meanwhile: when the render would
    // pass SLOW_MS, show it before drawing starts
    const leaves = tree.children.reduce((n, db) => n + db.children.reduce((m, category) => m + category.children.length, 0), 0);
    if (Date.now() - render.started + leaves * treemapMsPerLeaf > SLOW_MS) {
      await loadingNow('chart-tree');
      if (!current(render)) return;
    }
    const drawStart = performance.now();
    const ink = css('--text-primary');
    draw('chart-tree', {
      ...baseOption(),
      tooltip: {
        ...baseOption().tooltip,
        formatter: (info) => {
          const path = info.treePathInfo.slice(1).map((p) => p.name).join(' \u203a ');
          const node = info.data || {};
          return '<strong>' + escapeHtml(size(info.value)) + '</strong> ' + escapeHtml(path)
            + (node.sharedStream ? '<br>' + SHARED_STREAM : node.className ? '<br>class ' + escapeHtml(node.className) : '');
        }
      },
      series: [{
        type: 'treemap',
        name: state.namespace,
        data,
        roam: false,
        nodeClick: 'zoomToNode',
        leafDepth: null,
        top: 8, left: 0, right: 0, bottom: 32,
        breadcrumb: {
          bottom: 0, left: 0,
          itemStyle: { color: css('--grid'), borderColor: css('--grid'), textStyle: { color: ink } },
          emphasis: { itemStyle: { color: css('--axis') } }
        },
        label: { show: true, formatter: '{b}', color: '#fff', fontSize: 11, overflow: 'truncate' },
        // the header band of a parent node is painted in its borderColor
        upperLabel: { show: true, height: 22, color: ink },
        levels: [
          // virtual root holding the databases
          { itemStyle: { borderColor: surface, borderWidth: 0, gapWidth: 4 }, upperLabel: { show: false } },
          // database: neutral band with the database name
          { itemStyle: { borderColor: css('--grid'), borderWidth: 2, gapWidth: 2 }, upperLabel: { show: true, color: ink } },
          // category: band in a deeper step of the category colour
          { itemStyle: { borderWidth: 2, gapWidth: 1, borderColorSaturation: 0.6 }, upperLabel: { show: true, color: '#fff' } },
          // global
          { itemStyle: { borderWidth: 1, gapWidth: 1, borderColorSaturation: 0.4 } }
        ]
      }]
    });

    // only big trees give a usable measurement
    if (leaves >= 500) treemapMsPerLeaf = (performance.now() - drawStart) / leaves;

    // categories: one bar per category, same fixed colours as the treemap
    const categories = detail.categories;
    chartHeight('chart-categories', categories.length);
    draw('chart-categories', {
      ...baseOption(),
      grid: { left: 8, right: 64, top: 8, bottom: 8, containLabel: true },
      xAxis: sizeAxis(categories.map((c) => c.allocatedMB)),
      yAxis: categoryAxis(categories.map((c) => c.category)),
      tooltip: {
        ...baseOption().tooltip, trigger: 'item',
        formatter: (p) => {
          const c = categories[p.dataIndex];
          return '<strong>' + escapeHtml(size(c.allocatedMB)) + '</strong> ' + escapeHtml(c.category) + '<br>' + escapeHtml(c.globalCount) + ' globals';
        }
      },
      series: [{
        type: 'bar', barMaxWidth: 24,
        data: categories.map((c) => ({ value: c.allocatedMB, itemStyle: { color: categoryColor(c.category), borderRadius: [0, 4, 4, 0] } })),
        label: { show: true, position: 'right', color: css('--text-secondary'), formatter: (p) => size(p.value) }
      }]
    });

    table('table-categories', [
      { label: 'Category', value: (c) => c.category, render: (c) => categoryCell(c.category) },
      { label: 'Allocated', value: (c) => size(c.allocatedMB), num: true },
      { label: 'Globals', value: (c) => c.globalCount, num: true }
    ], categories);

    table('table-ns-databases', [
      { label: 'Database', value: (d) => d.name, render: (d) => withTags(d.name, [d.isSystem && 'system', d.sharedWith > 0 && 'shared +' + d.sharedWith]) },
      { label: 'Roles', value: (d) => d.roles },
      { label: 'Seen here', value: (d) => size(d.allocatedMB), num: true },
      { label: 'File', value: (d) => size(d.sizeMB), num: true },
      { label: 'Free', value: (d) => size(d.freeMB), num: true }
    ], detail.databases);

    table('table-globals', [
      { label: 'Global', value: (g) => '^' + g.global, render: (g) => withTags('^' + g.global, [g.subscriptMapped && 'subscript mapped']) },
      { label: 'Database', value: (g) => g.database },
      { label: 'Allocated', value: (g) => size(g.allocatedMB), sort: (g) => g.allocatedMB, num: true },
      { label: 'Used', value: (g) => size(g.usedMB), sort: (g) => Number(g.usedMB) || 0, num: true },
      { label: 'Category', value: (g) => g.category, render: (g) => categoryCell(g.category) },
      { label: 'Class', value: globalClass, render: (g) => (g.sharedStream ? sharedStreamCell() : globalClass(g)) }
    ], detail.globals, null, 20);

    showDSTime(tree);
    showStreams(tree);

    table('table-classes', [
      { label: 'Class', value: (c) => c.className },
      { label: 'Allocated', value: (c) => size(c.allocatedMB), sort: (c) => c.allocatedMB, num: true },
      { label: 'Globals', value: (c) => c.globalCount, num: true },
      { label: 'Category', value: (c) => c.category, render: (c) => categoryCell(c.category) }
    ], detail.classes, null, 20);
  }

  // ---------------------------------------------------------------- ^OBJ.DSTIME

  /** The pending BI changes card, when the namespace sees ^OBJ.DSTIME in this snapshot */
  /** Size of a global as the tree shows it: all databases, after the filters */
  function treeGlobal(tree, name) {
    let mb = 0, found = false;
    tree.children.forEach((db) => db.children.forEach((category) => category.children.forEach((g) => {
      if (g.name === name) { found = true; mb += Number(g.value) || 0; }
    })));
    return { found, mb };
  }

  function showDSTime(tree) {
    const { found, mb } = treeGlobal(tree, '^OBJ.DSTIME');
    // another namespace: its count no longer applies (the count is live, so a new snapshot keeps it)
    if (state.dstimeFor !== state.namespace) {
      $('table-dstime').hidden = true;
      $('dstime-note').hidden = true;
      $('dstime-info').textContent = '';
      state.dstimeFor = state.namespace;
    }
    state.dstimeMB = mb;
    $('dstime-card').hidden = !found;
    if (found) $('dstime-info').textContent = $('table-dstime').hidden ? size(mb) + ' in this snapshot' : $('dstime-info').textContent;
  }

  /** like size(), but a share too small to show in KB is not "0 KB" */
  const estimate = (mb) => (mb > 0 && mb < 0.5 / 1024 ? '< 1 KB' : size(mb));

  $('dstime-count').addEventListener('click', async () => {
    const namespace = state.namespace;
    $('dstime-count').disabled = true;
    $('dstime-info').textContent = 'Counting\u2026';
    try {
      const result = await api('/namespaces/' + encodeURIComponent(namespace) + '/dstime');
      if (namespace !== state.namespace) return;
      $('dstime-info').textContent = count(result.total) + (result.complete ? '' : ' or more') + ' pending changes in '
        + (result.databases.length ? result.databases.join(', ') : 'a database on another server')
        + (result.sharedWith.length ? ', also seen by ' + result.sharedWith.join(', ') : '')
        + (result.complete ? '' : ' (counting stopped early)');
      // nothing pending while the snapshot shows space: explain instead of an empty table
      const nothing = result.complete && result.total === 0;
      $('dstime-note').hidden = !(nothing && state.dstimeMB > 0);
      // an emptied global keeps no blocks, so the snapshot's size is from changes processed since
      const snapshot = state.snapshots.find((x) => String(x.id) === String(state.snapshotId));
      $('dstime-note').textContent = 'Nothing pending now. When snapshot #' + state.snapshotId + ' was taken'
        + (snapshot ? ' (' + snapshot.startTime + ')' : '') + ', ^OBJ.DSTIME took ' + size(state.dstimeMB)
        + ': the changes recorded then have been processed since, and their blocks went back to the free space of the database.'
        + ' Take a new scan to see the current size.'
        + (result.databases.length > 1 ? ' ^OBJ.DSTIME is split over ' + result.databases.join(' and ')
          + ' by a subscript mapping: the snapshot counts all of it, also the parts that only other namespaces see.' : '');
      $('table-dstime').hidden = nothing;
      const cubes = (c) => c.cubes.map((cube) => cube.namespace + ': ' + cube.cube).join(', ');
      table('table-dstime', [
        { label: 'Class', value: (c) => c.className, render: (c) => withTags(c.className, [!c.classExists && 'class does not exist']) },
        { label: 'Database', value: (c) => c.database },
        { label: 'Pending', value: (c) => count(c.pending), sort: (c) => c.pending, num: true },
        { label: 'Inserts', value: (c) => count(c.inserts), sort: (c) => c.inserts, num: true },
        { label: 'Updates', value: (c) => count(c.updates), sort: (c) => c.updates, num: true },
        { label: 'Deletes', value: (c) => count(c.deletes), sort: (c) => c.deletes, num: true },
        // the snapshot's size split by share of the entries: an estimate
        { label: 'Size (estimate)', value: (c) => estimate(c.share * state.dstimeMB), sort: (c) => c.share, num: true },
        { label: 'Cubes', value: (c) => cubes(c), render: (c) => (c.cubes.length ? cubes(c) : el('span', { className: 'warn', text: 'no cube' })) }
      ], result.classes);
    } catch (error) {
      if (namespace === state.namespace) $('dstime-info').textContent = error.message;
    } finally {
      $('dstime-count').disabled = false;
    }
  });

  // ---------------------------------------------------------------- ^CacheStream

  /** The shared stream storage card, when the namespace sees ^CacheStream in this snapshot */
  function showStreams(tree) {
    const { found, mb } = treeGlobal(tree, '^CacheStream');
    // the count is live and per namespace, like the ^OBJ.DSTIME count
    if (state.streamsFor !== state.namespace) {
      $('streams-tables').hidden = true;
      $('streams-info').textContent = '';
      state.streamsFor = state.namespace;
    }
    $('streams-card').hidden = !found;
    if (found && $('streams-tables').hidden) $('streams-info').textContent = size(mb) + ' in this snapshot';
  }

  $('streams-count').addEventListener('click', async () => {
    const namespace = state.namespace;
    $('streams-count').disabled = true;
    $('streams-info').textContent = 'Counting\u2026';
    try {
      const result = await api('/namespaces/' + encodeURIComponent(namespace) + '/streams');
      if (namespace !== state.namespace) return;
      $('streams-info').textContent = count(result.streams) + (result.complete ? '' : ' or more') + ' streams, '
        + size(result.sizeMB) + ' before compression, in ' + (result.database || 'a database on another server')
        + (result.sharedWith.length ? ', also seen by ' + result.sharedWith.join(', ') : '')
        + (result.unknownSize ? ', ' + count(result.unknownSize) + ' of them of unknown size' : '')
        + (result.complete ? '' : ' (counting stopped early)');
      $('streams-tables').hidden = false;
      table('table-streams-largest', [
        { label: 'Stream ID', value: (s) => s.id },
        { label: 'Size', value: (s) => size(s.sizeMB), num: true },
        { label: 'Chunks', value: (s) => count(s.chunks), num: true }
      ], result.largest);
      const why = (c) => (c.kind === 'reference' ? '%Stream.Object property' : 'stream location of the class');
      const columns = [
        { label: 'Class', value: (c) => c.className, render: (c) => withTags(c.className, [c.subclasses && '+' + c.subclasses + ' subclasses']) },
        { label: 'Property', value: (c) => c.property },
        { label: 'Why', value: why }
      ];
      if (result.sharedWith.length) columns.push({ label: 'Namespaces', value: (c) => c.namespaces.join(', ') });
      table('table-streams-classes', columns, result.classes);
    } catch (error) {
      if (namespace === state.namespace) $('streams-info').textContent = error.message;
    } finally {
      $('streams-count').disabled = false;
    }
  });

  // ---------------------------------------------------------------- classes

  /** Inline SVG sparkline: muted line, the latest point in the accent colour */
  function sparkline(values) {
    const points = values.map((v, i) => [i, v]).filter(([, v]) => v !== null && v !== '');
    if (points.length < 2) return el('span', { className: 'muted', text: '\u2014' });
    const width = 96, height = 24, pad = 3;
    const max = Math.max(...points.map(([, v]) => v)), min = Math.min(...points.map(([, v]) => v));
    const x = (i) => pad + (i / (values.length - 1)) * (width - 2 * pad);
    const y = (v) => height - pad - (max === min ? 0.5 : (v - min) / (max - min)) * (height - 2 * pad);
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('width', width);
    svg.setAttribute('height', height);
    svg.setAttribute('class', 'spark');
    svg.setAttribute('role', 'img');
    svg.setAttribute('aria-label', 'from ' + size(points[0][1]) + ' to ' + size(points[points.length - 1][1]));
    const line = document.createElementNS(ns, 'polyline');
    line.setAttribute('points', points.map(([i, v]) => x(i).toFixed(1) + ',' + y(v).toFixed(1)).join(' '));
    line.setAttribute('fill', 'none');
    line.setAttribute('stroke', css('--text-muted'));
    line.setAttribute('stroke-width', '1.5');
    line.setAttribute('stroke-linejoin', 'round');
    line.setAttribute('stroke-linecap', 'round');
    const [lastI, lastV] = points[points.length - 1];
    const dot = document.createElementNS(ns, 'circle');
    dot.setAttribute('cx', x(lastI));
    dot.setAttribute('cy', y(lastV));
    dot.setAttribute('r', 2.5);
    dot.setAttribute('fill', css('--accent'));
    svg.append(line, dot);
    return svg;
  }

  function count(value) {
    return value === '' || value === null || value === undefined ? '' : Number(value).toLocaleString();
  }

  function signedCount(value) {
    if (value === '' || value === null || value === undefined) return '';
    return (value > 0 ? '+' : value < 0 ? '\u2212' : '') + Math.abs(value).toLocaleString();
  }

  async function renderClasses(render) {
    if (!state.namespace) return;
    $('class-namespace').value = state.namespace;
    if (namespaceHint('class-hint')) return;
    // with a single snapshot there is no pair: show its sizes without growth
    const from = $('class-from').value, to = $('class-to').value;
    const single = !from || from === to;
    const result = await api('/snapshots/' + encodeURIComponent(to || state.snapshotId) + '/namespaces/' + encodeURIComponent(state.namespace)
      + '/classes' + filterQuery(single ? { days: 0, top: 100 } : { from, top: 100 }));
    if (!current(render)) return;

    const points = result.snapshots.length;
    $('class-period-info').textContent = single
      ? 'Take a second snapshot to see growth. Schedule the daily task to build history.'
      : duration(result.from.startTime, result.to.startTime) + ' between the snapshots'
        + (points > 2 ? ', trend over ' + points + ' snapshots' : '');

    table('table-class-growth', [
      { label: 'Class', value: (c) => c.className, render: (c) => withSwatch(c) },
      { label: 'Size', value: (c) => size(c.sizeMB), sort: (c) => c.sizeMB, num: true },
      { label: 'Size change', value: (c) => signedSize(c.deltaMB), sort: (c) => c.deltaMB, num: true },
      { label: 'MB / day', value: (c) => (c.mbPerDay === '' ? '' : signedSize(c.mbPerDay)), sort: (c) => Number(c.mbPerDay) || 0, num: true },
      { label: 'Objects', value: (c) => count(c.objects), sort: (c) => Number(c.objects) || 0, num: true,
        render: (c) => withTags(count(c.objects), [c.countMethod === 'ids' && 'IDs issued']) },
      { label: 'Object change', value: (c) => signedCount(c.deltaObjects), sort: (c) => Number(c.deltaObjects) || 0, num: true },
      { label: 'Bytes / object', value: (c) => count(c.bytesPerObject), sort: (c) => Number(c.bytesPerObject) || 0, num: true },
      { label: 'Size trend', value: () => '', sort: (c) => c.deltaMB, render: (c) => sparkline(c.trend) }
    ], result.classes, (c) => renderClassDetail(c.className), 20);

    // keep the detail of the selected class when it is still listed
    const selected = result.classes.find((c) => c.className === state.className) || result.classes[0];
    if (selected) {
      // the selected class can be past the current page, with no row to mark
      const row = $('table-class-growth').querySelectorAll('tbody tr')[result.classes.indexOf(selected)];
      if (row) row.setAttribute('aria-selected', 'true');
      await renderClassDetail(selected.className);
    } else {
      $('class-detail').hidden = true;
    }
  }

  /** class name with its category swatch (the category is in the tooltip and the detail) */
  function withSwatch(c) {
    const span = el('span');
    span.append(el('span', { className: 'swatch', style: 'background:' + categoryColor(c.category), title: c.category }), c.className);
    return span;
  }

  /** Detail of one class: its own render scope, so clicking through classes ignores older answers */
  async function renderClassDetail(className) {
    state.className = className;
    const render = beginRender('class-detail', $('class-detail'));
    try {
      await drawClassDetail(className, render);
    } finally {
      endRender(render);
    }
  }

  async function drawClassDetail(className, render) {
    const result = await api('/namespaces/' + encodeURIComponent(state.namespace) + '/classes/history?class=' + encodeURIComponent(className));
    if (!current(render)) return;
    const history = result.history;
    const idsOnly = history.length && history[history.length - 1].countMethod === 'ids';
    $('class-detail').hidden = false;
    $('class-detail-title').textContent = className + '  \u00b7  ' + state.namespace;
    $('class-detail-note').textContent = result.category + ' \u00b7 ' + history.length + ' snapshots'
      + (idsOnly ? ' \u00b7 objects are IDs issued by the ID counter, deleted objects are still counted' : '');
    $('class-objects-label').textContent = idsOnly ? 'IDs issued' : 'Objects';

    const times = history.map((h) => h.startTime.replace(' ', 'T'));
    const charts = [
      ['chart-class-size', 'Size', history.map((h) => h.allocatedMB), (v) => size(v)],
      ['chart-class-objects', idsOnly ? 'IDs issued' : 'Objects', history.map((h) => (h.objects === '' ? null : Number(h.objects))), (v) => count(v)],
      ['chart-class-bpo', 'Bytes per object', history.map((h) => (h.bytesPerObject === '' ? null : Number(h.bytesPerObject))), (v) => count(Math.round(v)) + ' B']
    ];
    const accent = css('--series-1');
    charts.forEach(([id, name, values, format], index) => {
      draw(id, {
        ...baseOption(),
        // fixed margins so the three charts share the exact same x positions
        grid: { left: 80, right: 72, top: 10, bottom: index === charts.length - 1 ? 24 : 8, containLabel: false },
        xAxis: {
          type: 'time',
          axisLine: { lineStyle: { color: css('--axis') } },
          axisLabel: { show: index === charts.length - 1, color: css('--text-muted') },
          splitLine: { show: false }
        },
        // size: round steps from zero (the area is anchored to the baseline); counts: ECharts' own steps
        yAxis: index === 0 ? sizeAxis(values) : {
          type: 'value', scale: true, splitNumber: 3,
          axisLabel: { color: css('--text-muted'), formatter: format },
          splitLine: { lineStyle: { color: css('--grid'), width: 1, type: 'solid' } }
        },
        tooltip: {
          ...baseOption().tooltip, trigger: 'axis',
          axisPointer: { type: 'line', lineStyle: { color: css('--axis'), width: 1 } },
          formatter: (params) => {
            const p = params[0];
            return escapeHtml(history[p.dataIndex].startTime) + tooltipRow(accent, name, p.value[1] === null ? 'n/a' : format(p.value[1]));
          }
        },
        series: [{
          type: 'line', name, data: times.map((t, i) => [t, values[i]]),
          lineStyle: { width: 2, color: accent, cap: 'round', join: 'round' },
          itemStyle: { color: accent, borderColor: css('--surface-1'), borderWidth: 2 },
          symbol: 'circle', symbolSize: 8, showSymbol: history.length <= 30,
          areaStyle: index === 0 ? { color: accent, opacity: 0.1 } : undefined,
          connectNulls: true,
          endLabel: { show: true, color: css('--text-secondary'), formatter: (p) => (p.value[1] === null ? '' : format(p.value[1])) }
        }]
      });
      chart(id).group = 'class-history';
    });
    echarts.connect('class-history');

    table('table-class-history', [
      { label: 'Snapshot', value: (h) => '#' + h.snapshotId },
      { label: 'Time', value: (h) => h.startTime },
      { label: 'Globals', value: (h) => h.globalCount, num: true },
      { label: 'Size', value: (h) => size(h.allocatedMB), num: true },
      { label: idsOnly ? 'IDs issued' : 'Objects', value: (h) => count(h.objects), num: true },
      { label: 'Bytes / object', value: (h) => count(h.bytesPerObject), num: true }
    ], history.slice().reverse());
  }

  // ---------------------------------------------------------------- growth

  async function renderGrowth(render) {
    const from = $('compare-from').value, to = $('compare-to').value;
    if (!from || !to || from === to) {
      $('compare-period-info').textContent = state.completed && state.completed.length < 2 ? 'Take a second snapshot to compare.' : '';
      chart('chart-growth').clear();
      table('table-growth-globals', [{ label: 'Pick two different snapshots to compare', value: () => '' }], []);
      table('table-growth-databases', [{ label: '', value: () => '' }], []);
      return;
    }
    const result = await api('/compare' + filterQuery({ from, to, top: 30 }, false));
    if (!current(render)) return;
    $('compare-period-info').textContent = duration(result.from.startTime, result.to.startTime) + ' between the snapshots';
    const globals = result.globals;
    const up = css('--diverging-up'), down = css('--diverging-down');

    chartHeight('chart-growth', globals.length, 200);
    draw('chart-growth', {
      ...baseOption(),
      grid: { left: 8, right: 72, top: 8, bottom: 8, containLabel: true },
      xAxis: sizeAxis(globals.map((g) => g.deltaMB), true),
      yAxis: categoryAxis(globals.map((g) => '^' + g.global + '  ' + g.database)),
      tooltip: {
        ...baseOption().tooltip, trigger: 'item',
        formatter: (p) => {
          const g = globals[p.dataIndex];
          return '<strong>' + escapeHtml(signedSize(g.deltaMB)) + '</strong> ^' + escapeHtml(g.global) + ' in ' + escapeHtml(g.database)
            + '<br>' + escapeHtml(size(g.fromMB)) + ' \u2192 ' + escapeHtml(size(g.toMB));
        }
      },
      series: [{
        type: 'bar', barMaxWidth: 24,
        data: globals.map((g) => ({
          value: g.deltaMB,
          itemStyle: { color: g.deltaMB > 0 ? up : down, borderRadius: g.deltaMB > 0 ? [0, 4, 4, 0] : [4, 0, 0, 4] }
        })),
        // for shrinkage 'right' is next to the zero line, clear of the axis labels
        label: { show: true, position: 'right', color: css('--text-secondary'), formatter: (p) => signedSize(p.value) }
      }]
    });

    table('table-growth-globals', [
      { label: 'Global', value: (g) => '^' + g.global, render: (g) => withTags('^' + g.global, [g.added && 'new', g.removed && 'gone']) },
      { label: 'Database', value: (g) => g.database },
      { label: 'From', value: (g) => size(g.fromMB), num: true },
      { label: 'To', value: (g) => size(g.toMB), num: true },
      { label: 'Change', value: (g) => signedSize(g.deltaMB), num: true }
    ], globals);

    table('table-growth-databases', [
      { label: 'Database', value: (d) => d.name, render: (d) => withTags(d.name, [d.added && 'new', d.removed && 'gone']) },
      { label: 'File', value: (d) => size(d.toSizeMB), num: true },
      { label: 'File change', value: (d) => signedSize(d.deltaSizeMB), num: true },
      { label: 'Allocated', value: (d) => size(d.toAllocatedMB), num: true },
      { label: 'Allocated change', value: (d) => signedSize(d.deltaAllocatedMB), num: true }
    ], result.databases);
  }

  // ---------------------------------------------------------------- orphans tab

  const MIN_AGES = { 7: 'a week', 31: 'a month', 180: 'half a year', 365: 'a year' };
  const ORPHAN_KINDS = {
    'body-without-header': ['Body without header', 'Message bodies no message header points to. Purging messages without their bodies leaves these behind.'],
    'header-without-body': ['Header without body', 'Message headers whose body no longer exists. Little space, but the message viewer cannot show them.'],
    'process-without-session': ['Process without session', 'Business process instances whose session has no message headers left.'],
    'deleted-class': ['Deleted class', 'Globals a class that no longer exists stored its data in. Deleting a class keeps its data unless its extent is deleted too.'],
    'old-storage': ['Old storage', 'Globals an existing class no longer stores its data in, left behind by a storage change.'],
    'unreferenced-stream': ['Stream without owner', 'Global streams no object refers to.'],
    'orphan-body-stream': ['Stream of orphan body', 'Global streams only orphaned message bodies refer to. They are not part of the bodies\' own size.'],
    'unreferenced-file': ['Stream file without owner', 'Stream files no object refers to. They take disk space outside the database files.'],
    'orphan-body-file': ['Stream file of orphan body', 'Stream files only orphaned message bodies refer to. They are not part of the bodies\' own size.'],
    'missing-file': ['Missing stream file', 'Objects refer to stream files that do not exist: reading those streams fails.'],
    'dstime-deleted-class': ['BI changes of deleted class', 'Pending IRIS BI changes in ^OBJ.DSTIME of a class that no longer exists: nothing will process them.'],
    'dstime-no-cube': ['BI changes without cube', 'Pending IRIS BI changes in ^OBJ.DSTIME of a class no cube is based on: they wait for a cube that does not exist.'],
    'dicom-data-without-document': ['DICOM data without document', 'Data in ^EnsDICOM.Data that no DICOM document, nor any other stored object, refers to: documents built in memory and never saved leave it behind.']
  };
  // the analyzers, as the Analyzer filter of the Orphans tab names them
  const ANALYZER_COUNT = $('orphan-analyzer').options.length - 1;
  function analyzerLabel(name) {
    const option = [...$('orphan-analyzer').options].find((o) => o.value === name);
    return option ? option.textContent : name;
  }
  /** what the candidates of an analyzer are: object IDs, whole globals, or stream IDs */
  const CANDIDATES = { 'deleted-classes': 'Globals', 'global-streams': 'Stream IDs', 'file-streams': 'Files', dstime: 'Global nodes', 'dicom-data': 'Keys' };
  const candidateLabel = (finding) => CANDIDATES[finding.analyzer] || 'IDs';
  /** ordinal: high > medium > low, darkest first in light mode */
  const CONFIDENCES = ['high', 'medium', 'low'];
  const kindLabel = (kind) => (ORPHAN_KINDS[kind] ? ORPHAN_KINDS[kind][0] : kind);
  const bytesToMB = (bytes) => (bytes === '' || bytes === null || bytes === undefined ? '' : Number(bytes) / 1048576);

  function confidenceCell(confidence) {
    const span = el('span');
    span.append(el('span', { className: 'swatch', style: 'background:' + css('--confidence-' + confidence) }), confidence);
    return span;
  }

  async function renderOrphans(render) {
    const scans = await api('/orphans/scans');
    if (!current(render)) return;
    // namespaces to run for: those of the snapshot, when there is one
    if (state.snapshotId) {
      await loadNamespaces();
      if (!current(render)) return;
    }
    const nsSelect = $('orphan-namespace'), chosenNs = nsSelect.value;
    nsSelect.replaceChildren(el('option', { value: '', text: 'All' }),
      ...(state.namespaceNames || []).filter((ns) => !state.systemNamespaces.has(ns)).map((ns) => el('option', { value: ns, text: ns })));
    nsSelect.value = chosenNs;

    const running = scans.find((s) => s.status === 'running' || s.status === 'queued');
    if (running) watchOrphanScan(running.id);
    const picker = $('orphan-scan');
    picker.replaceChildren(...scans.map((s) => el('option', {
      value: s.id,
      text: '#' + s.id + '  ' + s.startTime + '  older than ' + (MIN_AGES[s.minAgeDays] || s.minAgeDays + ' days')
        + (s.namespaces.length ? '  ' + s.namespaces.join(', ') : '')
        + (s.analyzers.length < ANALYZER_COUNT ? '  ' + s.analyzers.map(analyzerLabel).join(', ') : '') + (s.status === 'completed' ? '' : '  (' + s.status + ')')
    })));
    if (!scans.some((s) => String(s.id) === String(state.orphanScanId))) {
      const completed = scans.find((s) => s.status === 'completed');
      state.orphanScanId = completed ? String(completed.id) : scans.length ? String(scans[0].id) : null;
    }
    picker.value = state.orphanScanId || '';
    picker.disabled = !scans.length;
    $('orphan-delete').disabled = !scans.length;

    const tab = $('tab-orphans');
    if (!state.orphanScanId) {
      $('orphan-hint').textContent = 'No orphan scan yet. Run one: it only reads, and takes seconds to minutes.';
      $('orphan-hint').hidden = false;
      $('orphan-tiles').replaceChildren();
      tab.classList.add('nothing-to-show');
      return;
    }
    const scan = await api('/orphans/scans/' + state.orphanScanId);
    if (!current(render)) return;
    const done = scan.status === 'completed';
    tab.classList.toggle('nothing-to-show', !done);
    // a completed scan's message says what it could not look at
    $('orphan-hint').hidden = done && !scan.message;
    $('orphan-hint').textContent = done ? scan.message
      : scan.status === 'failed' ? 'This scan failed: ' + (scan.message || 'no error recorded')
      : scan.status === 'cancelled' ? 'This scan was cancelled.' : 'This scan is still running.';
    if (!done) {
      $('orphan-tiles').replaceChildren();
      return;
    }

    const age = MIN_AGES[scan.minAgeDays] || scan.minAgeDays + ' days';
    const share = scan.bytes ? Math.round(100 * scan.highConfidenceBytes / scan.bytes) : 0;
    // deleted space stays in the findings until the next scan: count it apart
    const removed = scan.findings.filter((f) => deletedBytes(f) > 0);
    const deleted = removed.reduce((total, f) => total + deletedBytes(f), 0);
    const tiles = [
      ['Orphans', count(scan.orphans), 'older than ' + age + ', before ' + scan.cutoff],
      ['Reclaimable', size(bytesToMB(Math.max(0, (Number(scan.bytes) || 0) - deleted))), 'in ' + count(scan.findingCount) + ' findings'],
      ['High confidence', size(bytesToMB(scan.highConfidenceBytes)), share + '% of the space'],
      ['Unproven', count(scan.unproven), 'too young to tell, not counted']
    ];
    if (removed.length) tiles.splice(2, 0, ['Deleted', size(bytesToMB(deleted)), 'in ' + count(removed.length) + ' findings, until the next scan']);
    $('orphan-tiles').replaceChildren(...tiles.map(([label, value, sub]) => el('div', { className: 'tile' }, [
      el('div', { className: 'label', text: label }),
      el('div', { className: 'value', text: value }),
      el('div', { className: 'sub', text: sub })
    ])));

    drawOrphanChart(scan.findings.map((f) => ({ ...f, bytes: Math.max(0, (Number(f.bytes) || 0) - deletedBytes(f)) })));

    const findings = scan.findings;
    state.orphanFindings = findings;
    const shown = shownFindings(findings);
    table('table-orphans', [
      { label: 'Namespace', value: (f) => f.namespace },
      { label: 'Kind', value: (f) => kindLabel(f.kind), render: (f) => withTags(kindLabel(f.kind), [deletionTag(f)]) },
      { label: 'Class or global', value: (f) => f.target },
      { label: 'Orphans', value: (f) => count(f.orphans), sort: (f) => f.orphans, num: true },
      { label: 'Unproven', value: (f) => count(f.unproven), sort: (f) => f.unproven, num: true },
      { label: 'Size', value: (f) => size(bytesToMB(f.bytes)), sort: (f) => Number(f.bytes) || 0, num: true,
        render: (f) => (f.bytes === '' ? el('span', { className: 'muted', text: 'unknown', title: 'No class statistics in the latest snapshot to estimate it' })
          : withTags(size(bytesToMB(f.bytes)), [!f.sizeExact && 'estimate'])) },
      { label: 'Confidence', value: (f) => f.confidence, sort: (f) => CONFIDENCES.indexOf(f.confidence), render: (f) => confidenceCell(f.confidence) }
    ], shown, (f) => showOrphanFinding(f), 20, (f) => (isDeleted(f) ? 'deleted' : ''));

    // keep the detail of the selected finding when it is still listed
    const selected = shown.find((f) => String(f.id) === String(state.orphanFindingId));
    if (selected) showOrphanFinding(selected);
    else $('orphan-detail').hidden = true;
  }

  /** A finding counts as deleted when it is tagged deleted or partly deleted, also by another finding's deletion */
  const wasDeleted = (f) => ['deleted', 'partly deleted'].includes(deletionTag(f));

  /** The findings the Show choice keeps; its options say how many each has */
  function shownFindings(findings) {
    const deleted = findings.filter(wasDeleted).length;
    const options = $('orphan-show').options;
    options[0].textContent = 'All findings (' + count(findings.length) + ')';
    options[1].textContent = 'Not deleted (' + count(findings.length - deleted) + ')';
    options[2].textContent = 'Deleted (' + count(deleted) + ')';
    const show = $('orphan-show').value;
    return show === 'deleted' ? findings.filter(wasDeleted) : show === 'open' ? findings.filter((f) => !wasDeleted(f)) : findings;
  }

  $('orphan-show').addEventListener('change', () => renderCurrent());

  /** Space per namespace, stacked by confidence (ordinal one-hue ramp, legend + total at the bar end) */
  function drawOrphanChart(findings) {
    const byNs = new Map();
    findings.forEach((f) => {
      const row = byNs.get(f.namespace) || { namespace: f.namespace, total: 0, high: 0, medium: 0, low: 0 };
      const mb = Number(bytesToMB(f.bytes)) || 0;
      row[f.confidence] += mb;
      row.total += mb;
      byNs.set(f.namespace, row);
    });
    const rows = Array.from(byNs.values()).filter((r) => r.total > 0).sort((a, b) => b.total - a.total);
    const surface = css('--surface-1');
    const last = (row) => CONFIDENCES.slice().reverse().find((c) => row[c] > 0);
    // only the levels present get a legend entry; each keeps its own colour
    const series = CONFIDENCES.filter((c) => rows.some((r) => r[c] > 0)).map((c) => ({
      name: c + ' confidence', type: 'bar', stack: 'space', barMaxWidth: 24,
      itemStyle: { color: css('--confidence-' + c), borderColor: surface, borderWidth: 2 },
      emphasis: { focus: 'series' },
      data: rows.map((r) => ({
        value: r[c],
        // the visible end of each bar: rounded, with the namespace total next to it
        itemStyle: last(r) === c ? { borderRadius: [0, 4, 4, 0] } : undefined,
        label: last(r) === c ? { show: true, position: 'right', color: css('--text-secondary'), formatter: () => size(r.total) } : undefined
      }))
    }));
    chartHeight('chart-orphans', rows.length, 120);
    draw('chart-orphans', {
      ...baseOption(),
      legend: { top: 0, left: 0, textStyle: { color: css('--text-secondary') }, itemWidth: 10, itemHeight: 10 },
      grid: { left: 8, right: 72, top: 32, bottom: 8, containLabel: true },
      xAxis: sizeAxis(rows.map((r) => r.total)),
      yAxis: categoryAxis(rows.map((r) => r.namespace)),
      tooltip: {
        ...baseOption().tooltip, trigger: 'axis', axisPointer: { type: 'shadow' },
        formatter: (params) => {
          const r = rows[params[0].dataIndex];
          return '<strong>' + escapeHtml(r.namespace) + '</strong> &middot; ' + escapeHtml(size(r.total))
            + params.filter((p) => p.value > 0).map((p) => tooltipRow(p.color, p.seriesName, size(p.value))).join('');
        }
      },
      series
    });
    if (!rows.length) chart('chart-orphans').clear();
  }

  // ---------------------------------------------------------------- Byte Killer: deleting orphans

  /**
   * Byte Killer (deleting, armed in this tab): its own name, icon and red accents; else read-only Byte Hunter.
   * Both ways, since a login after a logout or an expired session does not reload the page.
   */
  function showMode(killer) {
    const name = killer ? 'Byte Killer' : 'Byte Hunter', icon = killer ? 'byte-killer-icon.png' : 'byte-hunter-icon.png';
    document.body.classList.toggle('killer', killer);
    document.title = name;
    document.querySelector('.brand strong').textContent = name;
    document.querySelector('.brand-icon').src = icon;
    document.querySelector('.brand-icon').alt = 'About ' + name;
    document.querySelector('link[rel="icon"]').href = icon;
    $('about-title').firstChild.textContent = name + ' ';
  }

  /** A deletion that removed something (not a check), also when it was cancelled or failed half way */
  // a restored deletion put everything back: it no longer counts
  const realDeletion = (f) => (f.deletion && !f.deletion.checkOnly && f.deletion.status !== 'restored' ? f.deletion : null);
  // and what other deletions removed of it: from another scan's finding, or with the bodies that held its streams
  const elsewhere = (f) => f.deletedElsewhere || null;
  const deletedBytes = (f) => (realDeletion(f) ? Number(realDeletion(f).bytes) || 0 : 0) + (elsewhere(f) ? Number(elsewhere(f).bytes) || 0 : 0);
  const allElsewhere = (f) => !!(elsewhere(f) && elsewhere(f).deleted >= f.orphans);
  const isDeleted = (f) => !!(realDeletion(f) && realDeletion(f).status === 'completed') || allElsewhere(f);
  function deletionTag(f) {
    if (!realDeletion(f) && elsewhere(f)) return allElsewhere(f) ? 'deleted' : 'partly deleted';
    const d = realDeletion(f);
    if (!d) return '';
    if (d.status === 'completed') return 'deleted';
    if (d.status === 'running' || d.status === 'queued') return 'deleting';
    return d.deleted ? 'partly deleted' : '';
  }

  /** What a deletion counts: whole globals, nodes, objects, streams or files */
  const DELETED = { 'deleted-classes': ['global', 'globals'], dstime: ['global node', 'global nodes'], interop: ['object', 'objects'],
    'global-streams': ['stream', 'streams'], 'file-streams': ['file', 'files'], 'dicom-data': ['key', 'keys'] };
  function things(n, analyzer) {
    const noun = DELETED[analyzer] || ['orphan', 'orphans'];
    return count(n) + ' ' + noun[Number(n) === 1 ? 0 : 1];
  }

  function describeDeletion(d) {
    const by = (d.endTime || d.startTime) + ' by ' + d.user;
    const skipped = d.skipped ? ', ' + things(d.skipped, d.analyzer) + ' skipped: they no longer passed the check' : '';
    if (d.status === 'running' || d.status === 'queued') return (d.checkOnly ? 'Checking' : 'Deleting') + ' since ' + d.startTime + ' (' + d.progress + '%).';
    if (d.status === 'failed') return 'Deleting failed, ' + by + ': ' + d.message + (d.deleted ? ' ' + things(d.deleted, d.analyzer) + ' were deleted before.' : '');
    if (d.status === 'cancelled') return 'Deleting was cancelled, ' + by + ', after ' + things(d.deleted, d.analyzer) + ' (' + size(bytesToMB(d.bytes)) + ').';
    if (d.status === 'restored') return 'Deletion #' + d.id + ' (' + by + ', ' + things(d.deleted, d.analyzer) + ') was restored '
      + d.restored + ' by ' + d.restoredBy + ': everything is back.';
    if (d.checkOnly) return 'Checked ' + by + ': ' + things(d.deleted, d.analyzer) + ' would be deleted (' + size(bytesToMB(d.bytes)) + ')' + skipped + '.';
    const exports = !d.export || !d.exportFolder ? ''
      : d.exportsRemoved ? ' Its exports were deleted ' + d.exportsRemoved + ' by ' + d.exportsRemovedBy + ': it can no longer be put back.'
      : ' Exports: ' + size(bytesToMB(d.exportBytes)) + ' in ' + d.exportFolder + '; to put it back: write ##class(isc.bytehunter.API).RestoreDeletion(' + d.id + ')';
    return 'Deletion #' + d.id + ', ' + by + ': ' + things(d.deleted, d.analyzer) + ' deleted (' + size(bytesToMB(d.bytes)) + ')' + skipped + '.' + exports;
  }

  /** The finding's latest deletion or check, and the delete button, in its detail */
  /** What other deletions removed of a finding */
  function describeElsewhere(f) {
    const e = elsewhere(f);
    if (!e) return '';
    const which = e.deletions.map((id) => '#' + id).join(', ');
    const what = count(e.deleted) + ' of ' + count(f.orphans) + ' (' + size(bytesToMB(e.bytes)) + ')';
    return e.how === 'bodies'
      ? 'Gone with the message bodies deleted in ' + f.namespace + ' (deletion ' + which + '): ' + what + '.'
      : 'Deleted by deletion ' + which + ', started from another orphan scan: ' + what + '.';
  }

  function showDeletion(finding) {
    const d = finding.deletion;
    const text = [d ? describeDeletion(d) : '', describeElsewhere(finding)].filter((t) => t).join(' ');
    $('orphan-detail-deletion').hidden = !text;
    $('orphan-detail-deletion').textContent = text;
    const reasons = (d && d.skippedKeys) || [];
    $('orphan-detail-skipped').hidden = !reasons.length;
    $('orphan-detail-skipped').replaceChildren(...reasons.map((r) => el('li', { text: r.key + ': ' + r.reason })));
    $('orphan-delete-row').hidden = !state.killer;
    const allowed = state.canDelete && finding.deletable;
    $('orphan-delete-open').hidden = !allowed;
    $('orphan-delete-why').textContent = allowed ? '' : !state.canDelete ? 'Deleting needs the ByteHunter_Cleanup privilege.' : finding.notDeletable;
    // the exports of the latest deletion, while they are there
    $('orphan-exports-delete').hidden = !(state.canDelete && d && d.export && !d.checkOnly && !d.exportsRemoved
      && d.status !== 'running' && d.status !== 'queued');
    if (d && (d.status === 'running' || d.status === 'queued')) watchDeletion(d.id, false);
  }

  /** What else deleting an orphan of a kind removes */
  const GOES_WITH = {
    'body-without-header': 'Each body\'s streams and search table entries, as the interoperability purge deletes them',
    'process-without-session': 'Each process\'s BPL context and threads'
  };

  function openDeleteDialog(finding) {
    state.deleteFinding = finding;
    const kind = ORPHAN_KINDS[finding.kind];
    const rows = [
      ['What', kind ? kind[0] : finding.kind], [candidateLabel(finding) === 'IDs' ? 'Class' : 'Class or global', finding.target],
      ['Namespace', finding.namespace], ['Database', finding.database || ''],
      ['Orphans', count(finding.orphans) + ' (' + count(finding.unproven) + ' unproven ones stay)'],
      ['Size', size(bytesToMB(finding.bytes)) + (finding.sizeExact ? '' : ', an estimate')],
      ['Confidence', finding.confidence], ['Age', finding.ageProof]
    ];
    if (GOES_WITH[finding.kind]) rows.splice(5, 0, ['Goes with it', GOES_WITH[finding.kind]]);
    $('delete-summary').replaceChildren(...rows.flatMap(([label, value]) => [el('dt', { text: label }), el('dd', { text: value })]));
    $('delete-confirm').value = '';
    $('delete-export').checked = true;
    $('delete-export-where').hidden = false;
    $('delete-export-edit').hidden = true;
    showExportInfo(finding);
    for (const id of ['delete-progress', 'delete-result', 'delete-error']) $(id).hidden = true;
    setDeleteBusy(false);
    $('delete-dialog').showModal();
    $('delete-confirm').focus();
  }

  /** Where the exports go, the room there, and whether this finding fits (its size and the reserve) */
  async function showExportInfo(finding) {
    $('delete-export-info').textContent = 'Export folder: \u2026';
    try {
      const info = await api('/cleanup/exports');
      state.exportInfo = info;
      const free = info.freeMB === '' ? '' : size(info.freeMB) + ' free there';
      const need = bytesToMB(finding.bytes) + info.minFreeMB;
      const tight = info.freeMB !== '' && info.freeMB < need;
      $('delete-export-info').textContent = 'To ' + info.folder + (free ? ', ' + free : '') + '; exports so far ' + size(info.exportsMB)
        + '. A deletion keeps ' + size(info.minFreeMB) + ' free (CleanupExportMinFreeMB)'
        + (tight ? ': not enough room for this finding, at least ' + size(need) + ' needed.' : '.');
      $('delete-export-info').classList.toggle('error', tight);
    } catch (error) {
      $('delete-export-info').textContent = 'Export folder: ' + error.message;
    }
  }

  $('delete-export').addEventListener('change', () => {
    $('delete-export-where').hidden = !$('delete-export').checked;
    $('delete-export-edit').hidden = true;
  });
  $('delete-export-change').addEventListener('click', () => {
    $('delete-export-folder').value = state.exportInfo ? state.exportInfo.setting : '';
    $('delete-export-where').hidden = true;
    $('delete-export-edit').hidden = false;
    $('delete-export-folder').focus();
  });
  $('delete-export-cancel-edit').addEventListener('click', () => {
    $('delete-export-edit').hidden = true;
    $('delete-export-where').hidden = false;
  });
  $('delete-export-save').addEventListener('click', async () => {
    $('delete-error').hidden = true;
    try {
      await api('/cleanup/exports', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ folder: $('delete-export-folder').value.trim() })
      });
      $('delete-export-edit').hidden = true;
      $('delete-export-where').hidden = false;
      showExportInfo(state.deleteFinding);
    } catch (error) {
      $('delete-error').textContent = error.message;
      $('delete-error').hidden = false;
    }
  });

  $('orphan-exports-delete').addEventListener('click', async () => {
    const finding = state.orphanFindings && state.orphanFindings.find((f) => String(f.id) === String(state.orphanFindingId));
    const d = finding && finding.deletion;
    if (!d) return;
    if (!confirm('Delete the exports of deletion #' + d.id + ' (' + size(bytesToMB(d.exportBytes)) + ')? It can no longer be put back after that.')) return;
    try {
      await api('/orphans/deletions/' + encodeURIComponent(d.id) + '/exports', { method: 'DELETE' });
      await renderCurrent();
    } catch (error) {
      showError(error);
    }
  });

  function setDeleteBusy(busy) {
    $('delete-check').disabled = busy;
    $('delete-export').disabled = busy;
    $('delete-confirm').disabled = busy;
    $('delete-run').disabled = busy || $('delete-confirm').value.trim() !== 'yes';
  }

  async function startDeletion(checkOnly) {
    const finding = state.deleteFinding;
    $('delete-error').hidden = true;
    $('delete-result').hidden = true;
    const body = { checkOnly, export: $('delete-export').checked };
    if (!checkOnly) body.confirm = $('delete-confirm').value.trim();
    try {
      setDeleteBusy(true);
      const d = await api('/orphans/findings/' + encodeURIComponent(finding.id) + '/delete', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body)
      });
      watchDeletion(d.id, true);
    } catch (error) {
      setDeleteBusy(false);
      $('delete-error').textContent = error.message;
      $('delete-error').hidden = false;
    }
  }

  /** Poll a deletion until it ends; <inDialog>: show its progress and result in the dialog */
  async function watchDeletion(id, inDialog) {
    if (state.deletionWatching === id) return;
    state.deletionWatching = id;
    if (inDialog) $('delete-progress').hidden = false;
    try {
      for (;;) {
        const d = await api('/orphans/deletions/' + encodeURIComponent(id));
        if (inDialog) {
          $('delete-progress-fill').style.width = d.progress + '%';
          $('delete-progress-text').textContent = d.progressText || d.status;
        }
        if (d.status !== 'running' && d.status !== 'queued') {
          if (inDialog) {
            $('delete-progress').hidden = true;
            $('delete-result').textContent = describeDeletion(d);
            $('delete-result').hidden = false;
            setDeleteBusy(false);
            // after deleting, the finding cannot be deleted again
            if (!d.checkOnly && d.status === 'completed') $('delete-run').disabled = $('delete-check').disabled = true;
          }
          break;
        }
        await new Promise((r) => setTimeout(r, 1000));
      }
    } catch (error) {
      if (inDialog) {
        $('delete-error').textContent = error.message;
        $('delete-error').hidden = false;
      }
    } finally {
      state.deletionWatching = null;
    }
    // the findings show the deletion now
    if (state.tab === 'orphans') renderCurrent();
  }

  /**
   * Switch Byte Killer on (after the danger zone): deleting on for the instance, and armed in this tab. Off: deleting
   * off for the instance. The page reloads in the new mode.
   */
  async function switchKiller(on, confirm) {
    await api('/cleanup', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(on ? { enabled: true, confirm } : { enabled: false })
    });
    if (on) sessionStorage.setItem(KILLER_ARMED, '1'); else sessionStorage.removeItem(KILLER_ARMED);
    location.reload();
  }

  $('killer-toggle').addEventListener('click', async () => {
    if (state.killer) {
      try { await switchKiller(false); } catch (error) { showError(error); }
      return;
    }
    $('killer-confirm').value = '';
    $('killer-on').disabled = true;
    $('killer-error').hidden = true;
    $('killer-dialog').showModal();
    $('killer-confirm').focus();
  });
  $('killer-confirm').addEventListener('input', () => { $('killer-on').disabled = $('killer-confirm').value.trim() !== 'yes'; });
  $('killer-cancel').addEventListener('click', () => $('killer-dialog').close());
  $('killer-on').addEventListener('click', async () => {
    try {
      $('killer-on').disabled = true;
      await switchKiller(true, $('killer-confirm').value.trim());
    } catch (error) {
      $('killer-error').textContent = error.message;
      $('killer-error').hidden = false;
    }
  });

  $('orphan-delete-open').addEventListener('click', () => {
    const finding = state.orphanFindings && state.orphanFindings.find((f) => String(f.id) === String(state.orphanFindingId));
    if (finding) openDeleteDialog(finding);
  });
  $('delete-confirm').addEventListener('input', () => setDeleteBusy(false));
  $('delete-check').addEventListener('click', () => startDeletion(true));
  $('delete-run').addEventListener('click', () => startDeletion(false));
  $('delete-close').addEventListener('click', () => $('delete-dialog').close());
  $('delete-cancel').addEventListener('click', async () => {
    if (!state.deletionWatching) return;
    try {
      await api('/orphans/deletions/' + encodeURIComponent(state.deletionWatching) + '/cancel', { method: 'POST' });
    } catch (error) {
      $('delete-error').textContent = error.message;
      $('delete-error').hidden = false;
    }
  });

  async function showOrphanFinding(finding) {
    state.orphanFindingId = String(finding.id);
    const kind = ORPHAN_KINDS[finding.kind];
    $('orphan-detail-title').textContent = finding.target + ' in ' + finding.namespace;
    // a folder outside the databases (a LOCATION parameter) has no database
    $('orphan-detail-kind').textContent = (kind ? kind[0] + ': ' + kind[1] : finding.kind) + (finding.database ? ' Database ' + finding.database + ',' : '')
      + ' ' + count(finding.orphans) + ' orphans, ' + count(finding.unproven) + ' unproven, confidence ' + finding.confidence + '.';
    $('orphan-detail-age').textContent = finding.ageProof;
    $('orphan-detail-notes').textContent = finding.notes;
    $('orphan-detail-csv').href = API + '/orphans/findings/' + encodeURIComponent(finding.id) + '/candidates?format=csv';
    $('orphan-detail-csv').hidden = !finding.orphans;
    $('orphan-detail-csv').textContent = 'Download all ' + candidateLabel(finding).toLowerCase() + ' (CSV)';
    $('orphan-detail-ids-label').textContent = candidateLabel(finding);
    showDeletion(finding);
    $('orphan-detail').hidden = false;
    $('orphan-detail-ids').textContent = finding.orphans ? 'Loading\u2026' : 'None proven old enough.';
    if (!finding.orphans) return;
    try {
      const ids = await api('/orphans/findings/' + encodeURIComponent(finding.id) + '/candidates?max=50');
      if (state.orphanFindingId !== String(finding.id)) return;
      $('orphan-detail-ids').textContent = (finding.orphans > ids.length ? 'First ' + ids.length + ': ' : '') + ids.join(', ');
    } catch (error) {
      $('orphan-detail-ids').textContent = error.message;
    }
  }

  $('orphan-scan').addEventListener('change', (e) => {
    state.orphanScanId = e.target.value;
    state.orphanFindingId = null;
    renderCurrent();
  });

  $('orphan-run').addEventListener('click', async () => {
    $('orphan-message').hidden = true;
    const options = { minAgeDays: Number($('orphan-age').value) };
    if ($('orphan-namespace').value) options.namespaces = [$('orphan-namespace').value];
    if ($('orphan-analyzer').value) options.analyzers = [$('orphan-analyzer').value];
    try {
      const scan = await api('/orphans/scans', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(options)
      });
      watchOrphanScan(scan.id);
    } catch (error) {
      if (error.status === 401) return;
      $('orphan-message').textContent = error.message;
      $('orphan-message').hidden = false;
    }
  });

  $('orphan-cancel').addEventListener('click', async () => {
    if (!state.orphanWatching) return;
    $('orphan-cancel').disabled = true;
    try {
      await api('/orphans/scans/' + state.orphanWatching + '/cancel', { method: 'POST' });
    } catch (error) {
      $('orphan-message').textContent = error.message;
      $('orphan-message').hidden = false;
    }
  });

  $('orphan-delete').addEventListener('click', async () => {
    const id = state.orphanScanId;
    if (!id || !confirm('Delete orphan scan #' + id + '? Its findings and ID lists go with it.')) return;
    try {
      await api('/orphans/scans/' + id, { method: 'DELETE' });
      state.orphanScanId = null;
      state.orphanFindingId = null;
      await renderCurrent();
    } catch (error) {
      $('orphan-message').textContent = error.message;
      $('orphan-message').hidden = false;
    }
  });

  /** Progress of a running orphan scan; when it ends, show it */
  function watchOrphanScan(id) {
    if (state.orphanWatching) return;
    state.orphanWatching = String(id);
    $('orphan-run').disabled = true;
    $('orphan-cancel').disabled = false;
    $('orphan-progress').hidden = false;
    const stop = () => {
      state.orphanWatching = null;
      $('orphan-run').disabled = false;
      $('orphan-progress').hidden = true;
    };
    const tick = async () => {
      try {
        const scan = await api('/orphans/scans/' + id);
        $('orphan-progress-fill').style.width = scan.progress + '%';
        $('orphan-progress-text').textContent = scan.progress + '%  ' + scan.progressText;
        if (scan.status === 'running' || scan.status === 'queued') {
          setTimeout(tick, 1500);
          return;
        }
        stop();
        state.orphanScanId = String(scan.id);
        state.orphanFindingId = null;
        if (state.tab === 'orphans') renderCurrent();
      } catch (error) {
        stop();
        if (error.status !== 401) {
          $('orphan-message').textContent = error.message;
          $('orphan-message').hidden = false;
        }
      }
    };
    tick();
  }

  // ---------------------------------------------------------------- snapshots tab

  /** The API refuses to delete a scan that is still running, a queued one is about to run */
  const deletable = (s) => s.status !== 'running' && s.status !== 'queued';

  /** Scan time between two IRIS timestamps: seconds, minutes or hours */
  function elapsed(fromTime, toTime) {
    if (!fromTime || !toTime) return '';
    const seconds = (Date.parse(toTime.replace(' ', 'T')) - Date.parse(fromTime.replace(' ', 'T'))) / 1000;
    if (seconds < 90) return Math.round(seconds) + ' s';
    if (seconds < 5400) return Math.round(seconds / 60) + ' min';
    return (seconds / 3600).toFixed(1) + ' h';
  }

  async function renderSnapshots(render) {
    // the snapshots' own size; the list still shows without it
    let sizes = null;
    try {
      sizes = await api('/snapshots/sizes');
    } catch (error) {
      if (error.status === 401) throw error;
    }
    if (!current(render)) return;
    const own = new Map((sizes ? sizes.snapshots : []).map((s) => [String(s.id), s.sizeMB]));
    $('snapshot-storage').hidden = !sizes;
    if (sizes) {
      $('snapshot-storage').textContent = 'All snapshots together take ' + size(sizes.totalMB) + ' in '
        + (sizes.databases.join(' and ') || 'byte-hunter\'s database') + '. Snapshot size is the share of one snapshot, an estimate.';
    }

    const ids = new Set(state.snapshots.filter(deletable).map((s) => String(s.id)));
    // a ticked snapshot that is gone or now running is no longer selected
    state.selected.forEach((id) => { if (!ids.has(id)) state.selected.delete(id); });
    $('snapshot-info').textContent = '';

    const selectAll = () => {
      const box = el('input', { type: 'checkbox', id: 'snapshot-select-all', title: 'Select all', 'aria-label': 'Select all snapshots' });
      syncSelectAll(box);
      box.addEventListener('change', () => {
        state.selected = box.checked ? new Set(ids) : new Set();
        drawTable($('table-snapshots'));
        updateSnapshotActions();
      });
      return box;
    };
    const rowBox = (s) => {
      const id = String(s.id);
      const box = el('input', { type: 'checkbox', 'aria-label': 'Select snapshot #' + id });
      box.checked = state.selected.has(id);
      box.disabled = !ids.has(id);
      box.addEventListener('change', () => {
        if (box.checked) state.selected.add(id); else state.selected.delete(id);
        updateSnapshotActions();
      });
      return box;
    };

    table('table-snapshots', [
      { label: '', head: selectAll, value: () => '', render: rowBox },
      { label: 'Snapshot', value: (s) => '#' + s.id, render: (s) => withTags('#' + s.id, [String(s.id) === String(state.snapshotId) && 'shown']) },
      { label: 'Started', value: (s) => s.startTime },
      { label: 'Took', value: (s) => elapsed(s.startTime, s.endTime), num: true },
      { label: 'Status', value: (s) => s.status, render: (s) => el('span', { text: s.status, className: s.status === 'failed' ? 'warn' : '', title: s.message || '' }) },
      { label: 'Mode', value: (s) => s.mode },
      { label: 'Snapshot size', head: header('Snapshot size', 'Space this snapshot takes in byte-hunter\'s tables (an estimate)'),
        value: (s) => (own.has(String(s.id)) ? '\u2248 ' + size(own.get(String(s.id))) : ''), num: true },
      // what the instance looked like at scan time, not what the snapshot takes
      { label: 'Databases', head: header('Databases', 'Databases on the instance when the scan ran'), value: (s) => count(s.databaseCount), num: true },
      { label: 'Namespaces', head: header('Namespaces', 'Namespaces on the instance when the scan ran'), value: (s) => count(s.namespaceCount), num: true },
      { label: 'Instance allocated', head: header('Instance allocated', 'Space allocated to globals in all databases when the scan ran'),
        value: (s) => size(s.totalAllocatedMB), num: true },
      { label: 'Instance file size', head: header('Instance file size', 'Size of all database files when the scan ran'),
        value: (s) => size(s.totalFileMB), num: true }
    ], state.snapshots, null, 20);
    updateSnapshotActions();
  }

  /** Column header with an explanation on hover */
  const header = (text, title) => () => el('span', { text, title });

  function ticked() {
    const ids = state.snapshots.filter(deletable).map((s) => String(s.id));
    return { total: ids.length, ticked: ids.filter((id) => state.selected.has(id)).length };
  }

  /** Every table redraw (sorting, paging) makes a new header box, so it sets its own state */
  function syncSelectAll(box) {
    const { total, ticked: n } = ticked();
    box.checked = n > 0 && n === total;
    box.indeterminate = n > 0 && n < total;
    box.disabled = !total || state.deleting;
  }

  function updateSnapshotActions() {
    const box = $('snapshot-select-all');
    if (box) syncSelectAll(box);
    const n = ticked().ticked;
    const button = $('snapshot-delete');
    button.disabled = !n || state.deleting;
    button.textContent = n ? 'Delete ' + count(n) + ' snapshot' + (n === 1 ? '' : 's') : 'Delete selected';
  }

  $('snapshot-delete').addEventListener('click', async () => {
    const ids = state.snapshots.filter((s) => deletable(s) && state.selected.has(String(s.id))).map((s) => String(s.id));
    if (!ids.length) return;
    const question = ids.length === 1 ? 'Delete snapshot #' + ids[0] + '?' : 'Delete ' + ids.length + ' snapshots?';
    if (!confirm(question + ' This cannot be undone.')) return;
    showError(null);
    state.deleting = true;
    updateSnapshotActions();
    const failed = [];
    let deleted = 0;
    for (const [index, id] of ids.entries()) {
      $('snapshot-info').textContent = 'Deleting ' + (index + 1) + ' of ' + ids.length + '\u2026';
      try {
        await api('/snapshots/' + id, { method: 'DELETE' });
        deleted++;
      } catch (error) {
        if (error.status === 401) break;
        // 404: already gone, which is what we wanted
        if (error.status !== 404) failed.push('#' + id + ' (' + error.message + ')');
      }
    }
    state.deleting = false;
    try {
      // also moves the snapshot selectors off deleted snapshots
      await loadSnapshots();
      await renderCurrent();
    } catch (error) {
      showError(error);
    }
    $('snapshot-info').textContent = deleted ? 'Deleted ' + count(deleted) + ' snapshot' + (deleted === 1 ? '' : 's') + '.' : '';
    if (failed.length) showError(new Error('Could not delete ' + failed.join(', ')));
  });

  // ---------------------------------------------------------------- start

  async function start() {
    try {
      const status = await api('/status');
      $('user').textContent = status.user;
      $('about-version').textContent = status.version || '';
      state.cleanupEnabled = !!status.cleanupEnabled;
      // Byte Killer only when deleting is on and this tab armed it, after the danger zone
      if (!state.cleanupEnabled) sessionStorage.removeItem(KILLER_ARMED);
      state.killer = state.cleanupEnabled && sessionStorage.getItem(KILLER_ARMED) === '1';
      state.canDelete = !!status.canDelete && state.killer;
      showMode(state.killer);
      // switching Byte Killer on or off: only with the ByteHunter_Cleanup privilege
      $('killer-toggle').hidden = !status.cleanupRight;
      $('killer-toggle').textContent = state.killer ? 'Back to Byte Hunter' : 'Byte Killer\u2026';
      $('killer-toggle').title = state.killer ? 'Switch deleting off again: read-only Byte Hunter'
        : state.cleanupEnabled ? 'Deleting is switched on for this instance: open Byte Killer in this tab' : 'Switch deleting orphans on';
      // plain IRIS has no HealthShare data: the filter would do nothing
      $('hide-healthshare-filter').hidden = !status.healthcare;
      if (!status.healthcare) {
        state.hideHealthShare = false;
        $('hide-healthshare').checked = false;
        // nor DICOM: the dicom-data analyzer would find nothing (removed, as Safari ignores hidden options)
        const dicom = document.querySelector('#orphan-analyzer option[value="dicom-data"]');
        if (dicom) dicom.remove();
      }
      $('logout').hidden = false;
      $('app').hidden = false;
      await loadSnapshots();
      await renderCurrent();
    } catch (error) {
      showError(error);
    }
  }

  start();
})();
