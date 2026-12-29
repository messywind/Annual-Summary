const state = {
  config: { year: 2026, title: '我的年度总结', subtitle: '', footer: '' },
  timeline: null,
  journal: { meta: {}, days: {} },
  filter: 'all',
  search: '',
  sortAsc: true,
  expandedSlots: new Set(),
  lightboxList: [],
  lightboxIdx: 0,
  daySaveTimers: {},
  dirtyDays: new Set(),
  dirtyMeta: false,
  metaSaveTimer: null,
  videoPollTimer: null,
  lastDeletedId: null,
  lastDeletedBatchId: null,
  toastTimer: null,
  batchMode: false,
  selectedIds: new Set(),
  isDraggingSelect: false,
  dragAction: 'add',
  dragMoved: false,
  lastSelectedId: null,
  activeDate: null,
  trashCounts: {},
  trashModalDate: null,
  trashModalItems: [],
  trashSelected: new Set(),
  trashPage: 1,
  trashPageSize: 24,
  cropItem: null,
  cropRatio: null,
  cropAngle: 0,
  cropSourceImg: null,
  cropRect: { x: 0, y: 0, w: 100, h: 100 },
  cropDrag: null,
  draggingTile: null,
  mosaicItem: null,
  mosaicTool: 'brush',
  mosaicStyle: 'pixel',
  mosaicSize: 'md',
  mosaicDrawing: false,
  mosaicRectStart: null,
  mosaicHistory: [],
  mosaicOrigImg: null,
  mosaicPixelCanvas: null,
  mosaicBlurCanvas: null,
};

const $ = (id) => document.getElementById(id);

async function init() {
  const [cfgRes, tlRes, jRes, bgmRes, trRes] = await Promise.all([
    fetch('/api/config'),
    fetch('/api/timeline'),
    fetch('/api/journal'),
    fetch('/api/bgm-list'),
    fetch('/api/trash/counts'),
  ]);
  state.config = await cfgRes.json();
  state.timeline = await tlRes.json();
  state.journal = await jRes.json();
  const trData = await trRes.json();
  state.trashCounts = trData.counts || {};
  if (!state.journal.days) state.journal.days = {};
  if (!state.journal.meta) state.journal.meta = {};

  const yr = state.config.year || 2026;
  document.title = `${yr} 年度总结 · 时光手账`;
  const badge = document.querySelector('.brand-badge');
  if (badge) badge.textContent = String(yr);
  const dateInp = $('addDayDate');
  if (dateInp) {
    dateInp.min = `${yr}-01-01`;
    dateInp.max = `${yr}-12-31`;
    dateInp.value = `${yr}-12-31`;
  }

  const bgmData = await bgmRes.json();
  populateBgmSelect(bgmData.items || []);

  $('globalTitle').value = state.journal.meta.title || state.config.title || `我的 ${yr} 年度总结`;
  $('posterSubtitle').value = state.journal.meta.subtitle || state.config.subtitle || '光影为序，记录这一年的每一次出发与相遇';
  $('posterFooter').value = state.journal.meta.footer || state.config.footer || `${yr} · 感谢这一年的每一刻`;

  renderPlacesBar();
  renderMonthPills();
  updateGlobalStats();
  renderTimeline();
  bindEvents();
}

function populateBgmSelect(items) {
  const sel = $('videoBgm');
  sel.innerHTML = '<option value="">无背景音乐（静音）</option>';
  let defaultVal = '';
  for (const it of items) {
    const opt = document.createElement('option');
    opt.value = it.path;
    opt.textContent = it.name;
    sel.appendChild(opt);
    if (!defaultVal) {
      defaultVal = it.path;
    }
  }
  if (defaultVal) sel.value = defaultVal;
}

function getDayJournal(date) {
  if (!state.journal.days[date]) {
    state.journal.days[date] = { title: '', text: '', starred: [], location: '' };
  }
  if (typeof state.journal.days[date].location !== 'string') {
    state.journal.days[date].location = '';
  }
  return state.journal.days[date];
}

const NON_LOCATION_TAGS = new Set([
  '照片', '视频', '人像', '人群', '建筑', '风景', '美食', '夜景', '截屏', '录屏',
  '天空', '文档', '室内', '街景', '植物', '花卉', '出行', '二次元', '大疆视频',
  '水景', '山景', '海边', '甜品', '饮品', '猫咪', '狗狗', '电脑', '屏幕', '手办',
  '玩偶', '餐厅', '公园', '森林', '古建', '桥梁', '演出', '自拍', '车辆', '动物',
  '运动', '户外', '书籍', '文字', '票据', '白板', '水果', '雪景', '日落', '日出',
  '烟花', '艺术', '插画', '自定义', '自定义日期', '春节', '除夕', '跨年夜'
]);

function parseLocationList(str) {
  if (!str) return [];
  return str
    .split(/[、,，;；]+/)
    .map((s) => s.trim())
    .filter(Boolean);
}

function joinLocationList(list) {
  const seen = new Set();
  const out = [];
  for (const item of list) {
    const t = (item || '').trim();
    if (t && !seen.has(t)) {
      seen.add(t);
      out.push(t);
    }
  }
  return out.join('、');
}

function getPhotoLocationsForDay(dayObj, starredIds = []) {
  const all = [...(dayObj.day || []), ...(dayObj.night || [])];
  const starSet = new Set(starredIds || []);
  // Prioritize starred photos if any starred photo has an Apple location; else use all kept photos of the day
  const starredWithLoc = all.filter((it) => starSet.has(it.id) && (it.apple_location || (it.apple_location_options && it.apple_location_options.length)));
  const pool = starredWithLoc.length ? starredWithLoc : all;

  const counts = {};
  const addScore = (loc, w) => {
    if (!loc) return;
    counts[loc] = (counts[loc] || 0) + w;
  };
  for (const it of pool) {
    if (it.apple_location) addScore(it.apple_location, 10);
    for (const opt of (it.apple_location_options || [])) {
      addScore(opt, 3);
    }
  }
  const appleList = Object.entries(counts)
    .sort((a, b) => b[1] - a[1])
    .map((x) => x[0])
    .slice(0, 8);
  if (appleList.length) return appleList;

  // Fallback to city/place tag from filename if no EXIF GPS / Apple revgeo exists
  const tagCounts = {};
  for (const it of all) {
    const tags = it.tags || [];
    if (tags.length >= 2 && !NON_LOCATION_TAGS.has(tags[0])) {
      tagCounts[tags[0]] = (tagCounts[tags[0]] || 0) + 1;
    }
  }
  return Object.entries(tagCounts)
    .sort((a, b) => b[1] - a[1])
    .map((x) => x[0])
    .slice(0, 4);
}

function isStarred(date, itemId) {
  const dj = state.journal.days[date];
  return !!(dj && Array.isArray(dj.starred) && dj.starred.includes(itemId));
}

function toggleStar(date, itemId) {
  const dj = getDayJournal(date);
  const idx = dj.starred.indexOf(itemId);
  if (idx >= 0) dj.starred.splice(idx, 1);
  else dj.starred.push(itemId);
  saveDayNow(date);
  updateGlobalStats();
  // Update button state in DOM without full re-render
  document.querySelectorAll(`.tile-star[data-id="${itemId}"]`).forEach((btn) => {
    btn.classList.toggle('starred', idx < 0);
  });
  return idx < 0;
}

function setDayBadge(date, text, cls) {
  const el = document.querySelector(`.day-save-badge[data-date="${date}"]`);
  if (el) {
    el.textContent = text;
    el.className = `day-save-badge ${cls || ''}`;
  }
}

async function saveDayNow(date) {
  clearTimeout(state.daySaveTimers[date]);
  delete state.daySaveTimers[date];
  state.dirtyDays.delete(date);
  const dj = getDayJournal(date);
  const ind = $('saveIndicator');
  ind.textContent = `正在保存 ${date}…`;
  ind.className = 'save-indicator saving';
  setDayBadge(date, '保存中…', 'saving');
  try {
    const res = await fetch('/api/journal/day', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      keepalive: true,
      body: JSON.stringify({
        date,
        title: dj.title || '',
        text: dj.text || '',
        starred: dj.starred || [],
        location: dj.location || '',
      }),
    });
    const data = await res.json();
    if (data.ok) {
      ind.textContent = `已持久保存 ${data.saved_at}`;
      ind.className = 'save-indicator saved';
      setDayBadge(date, `已保存 ${data.saved_at}`, 'saved');
    } else {
      state.dirtyDays.add(date);
      ind.textContent = '保存失败，请勿关闭页面';
      setDayBadge(date, '保存失败', '');
    }
  } catch (e) {
    state.dirtyDays.add(date);
    ind.textContent = '保存失败，请检查本地服务';
    ind.className = 'save-indicator';
    setDayBadge(date, '网络异常', '');
  }
}

function scheduleDaySave(date) {
  state.dirtyDays.add(date);
  const ind = $('saveIndicator');
  ind.textContent = `待保存 ${date}…`;
  ind.className = 'save-indicator saving';
  setDayBadge(date, '输入中…', 'saving');
  clearTimeout(state.daySaveTimers[date]);
  state.daySaveTimers[date] = setTimeout(() => saveDayNow(date), 350);
}

async function saveMetaNow() {
  clearTimeout(state.metaSaveTimer);
  state.dirtyMeta = false;
  const ind = $('saveIndicator');
  ind.textContent = '正在保存标题…';
  ind.className = 'save-indicator saving';
  try {
    const res = await fetch('/api/journal/meta', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      keepalive: true,
      body: JSON.stringify(state.journal.meta || {}),
    });
    const data = await res.json();
    if (data.ok) {
      ind.textContent = `已持久保存 ${data.saved_at}`;
      ind.className = 'save-indicator saved';
    }
  } catch (e) {
    state.dirtyMeta = true;
    ind.textContent = '保存失败，请检查服务';
    ind.className = 'save-indicator';
  }
}

function scheduleMetaSave() {
  state.dirtyMeta = true;
  clearTimeout(state.metaSaveTimer);
  state.metaSaveTimer = setTimeout(saveMetaNow, 350);
}

function flushAllPendingWithBeacon() {
  if (state.dirtyMeta) {
    const blob = new Blob([JSON.stringify(state.journal.meta || {})], { type: 'application/json' });
    navigator.sendBeacon('/api/journal/meta', blob);
    state.dirtyMeta = false;
  }
  for (const date of Array.from(state.dirtyDays)) {
    const dj = getDayJournal(date);
    const payload = JSON.stringify({
      date,
      title: dj.title || '',
      text: dj.text || '',
      starred: dj.starred || [],
      location: dj.location || '',
    });
    const blob = new Blob([payload], { type: 'application/json' });
    navigator.sendBeacon('/api/journal/day', blob);
    clearTimeout(state.daySaveTimers[date]);
    state.dirtyDays.delete(date);
  }
}

function autoResizeTextarea(ta) {
  if (!ta) return;
  ta.style.height = 'auto';
  ta.style.height = Math.min(520, Math.max(76, ta.scrollHeight)) + 'px';
}

function updateGlobalStats() {
  const st = state.timeline?.stats || {};
  let journaledDays = 0;
  let starredCount = 0;
  for (const d of Object.values(state.journal.days || {})) {
    if ((d.text && d.text.trim()) || (d.title && d.title.trim())) journaledDays++;
    if (Array.isArray(d.starred)) starredCount += d.starred.length;
  }
  $('globalStats').textContent =
    `${st.total_days || 0} 天 · ${st.photos || 0} 张 2026 照片 · 已记录 ${journaledDays} 天 · 已精选 ${starredCount} 张`;
}

function renderPlacesBar() {
  const places = state.timeline?.stats?.places || [];
  const bar = $('placesBar');
  if (!places.length) return;
  let dl = document.getElementById('allPlacesDatalist');
  if (!dl) {
    dl = document.createElement('datalist');
    dl.id = 'allPlacesDatalist';
    document.body.appendChild(dl);
  }
  dl.innerHTML = places.map((p) => `<option value="${escapeAttr(p)}"></option>`).join('');
  bar.style.display = 'flex';
  bar.innerHTML = '<span>📍 2026 足迹与主题：</span>' +
    places.map((p) => `<button class="place-chip" data-q="${p}">${p}</button>`).join('') +
    '<button class="place-chip" data-q="">全部清除</button>';
  bar.querySelectorAll('.place-chip').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.search = btn.dataset.q;
      $('searchInput').value = state.search;
      renderTimeline();
    });
  });
}

function renderMonthPills() {
  const counts = {};
  for (const d of state.timeline?.days || []) {
    counts[d.month] = (counts[d.month] || 0) + 1;
  }
  const wrap = $('monthPills');
  wrap.innerHTML = '';
  for (let m = 1; m <= 12; m++) {
    if (!counts[m]) continue;
    const btn = document.createElement('button');
    btn.className = 'month-pill';
    btn.innerHTML = `${m}月<span class="m-cnt">${counts[m]}</span>`;
    btn.addEventListener('click', () => {
      const el = document.getElementById(`month-${m}`);
      if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
    });
    wrap.appendChild(btn);
  }
}

function getFilteredDays() {
  let days = [...(state.timeline?.days || [])];
  if (!state.sortAsc) days.reverse();
  const q = state.search.trim().toLowerCase();
  return days.filter((d) => {
    const dj = state.journal.days[d.date];
    const hasJournal = !!(dj && ((dj.text && dj.text.trim()) || (dj.title && dj.title.trim())));
    const hasStarred = !!(dj && dj.starred && dj.starred.length > 0);
    if (state.filter === 'journaled' && !hasJournal) return false;
    if (state.filter === 'starred' && !hasStarred) return false;
    if (q) {
      const hay = [
        d.date,
        d.weekday,
        ...(d.top_tags || []),
        ...(d.apple_locations || []),
        dj?.title || '',
        dj?.text || '',
        dj?.location || '',
      ].join(' ').toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  });
}

function thumbUrl(it, size = 480) {
  return `/api/thumb/${it.id}?size=${size}${it.v ? '&v=' + it.v : ''}`;
}

function renderDayMediaGrid(date, items) {
  if (!items.length) return '';
  const isExpanded = state.expandedSlots.has(date);
  const LIMIT = 12;
  const visible = isExpanded ? items : items.slice(0, LIMIT);

  const tilesHtml = visible.map((it) => {
    const starred = isStarred(date, it.id) ? 'starred' : '';
    const isSel = state.batchMode && state.selectedIds.has(it.id);
    const topLeftBtn = state.batchMode
      ? `<span class="tile-check">${isSel ? '✓' : ''}</span>`
      : `<button class="tile-delete" data-date="${date}" data-id="${it.id}" title="删除此照片（可撤销）">🗑️</button>`;
    return `
      <div class="media-tile ${isSel ? 'selected' : ''}" draggable="${state.batchMode ? 'false' : 'true'}" data-date="${date}" data-period="${it.period || 'day'}" data-id="${it.id}">
        <img loading="lazy" decoding="async" src="${thumbUrl(it, 480)}" alt="${it.filename}" draggable="false" />
        ${topLeftBtn}
        <button class="tile-star ${starred}" data-date="${date}" data-id="${it.id}" title="精选加入年度总结">★</button>
        <span class="tile-time">${it.time}</span>
      </div>
    `;
  }).join('');

  const expandHtml = items.length > LIMIT
    ? `<button class="expand-btn" data-slot="${date}">${isExpanded ? '收起' : `展开全部 ${items.length} 张（还有 ${items.length - LIMIT} 张）`}</button>`
    : '';

  return `
    <div class="period-block">
      <div class="media-grid">${tilesHtml}</div>
      ${expandHtml}
    </div>
  `;
}

function renderTimeline() {
  const root = $('timelineRoot');
  const days = getFilteredDays();
  if (!days.length) {
    root.innerHTML = '<div class="empty-state">没有匹配的日期记录，试试切换筛选条件或清空搜索框。</div>';
    return;
  }

  let html = '';
  let lastMonth = null;
  for (const d of days) {
    if (d.month !== lastMonth) {
      lastMonth = d.month;
      html += `<div class="month-divider" id="month-${d.month}">2026 年 ${d.month} 月</div>`;
    }
    const dj = state.journal.days[d.date] || { title: '', text: '', starred: [], location: '' };
    const hasJournal = (dj.text && dj.text.trim()) || (dj.title && dj.title.trim()) || (dj.location && dj.location.trim());
    const photoLocs = getPhotoLocationsForDay(d, dj.starred);
    const curLoc = dj.location || '';
    const curLocSet = new Set(parseLocationList(curLoc));
    const locChipsHtml = photoLocs.length
      ? `<div class="loc-suggestions"><span>照片具体地点（可多选）：</span>${photoLocs.map((loc) => `<button type="button" class="loc-pick-chip ${curLocSet.has(loc) ? 'active' : ''}" data-loc-date="${d.date}" data-loc-val="${escapeAttr(loc)}">📍 ${escapeHtml(loc)}</button>`).join('')}</div>`
      : '';
    const tagsHtml = (d.top_tags || []).map((t) => `<span class="tag-pill">${t}</span>`).join('');
    const placeholderTitle = d.top_tags?.length ? `当日标题（如：${d.top_tags.slice(0, 2).join(' · ')}）` : '当日标题（可选）';
    const placeholderLoc = photoLocs[0] ? `📍 地点（可多选，如：${photoLocs[0]}）` : '📍 地点（支持多个，用、分隔）';

    html += `
      <article class="day-card ${hasJournal ? 'has-journal' : ''}" data-date="${d.date}">
        <div class="day-header">
          <div class="day-date-group">
            <span class="day-date">${d.date}</span>
            <span class="day-weekday">${d.weekday} · 共 ${d.total_count} 项</span>
            ${state.batchMode ? `<button class="select-all-btn" data-select-day="${d.date}">全选当天</button>` : ''}
            <span class="day-add-actions">
              <button type="button" class="day-add-btn btn-add-photo" data-date="${d.date}" title="从本地选择照片添加到这一天">➕ 添加照片</button>
              <button type="button" class="day-add-btn btn-paste-photo" data-date="${d.date}" title="直接粘贴剪贴板里的图片（也支持点击卡片后按 ⌘+V）">📋 粘贴照片</button>
              ${(state.trashCounts[d.date] || 0) > 0 ? `<button type="button" class="day-add-btn day-trash-btn btn-open-trash" data-date="${d.date}" title="查看这一天已删除的照片，可随时放回">🗑️ 已删 (${state.trashCounts[d.date]})</button>` : ''}
            </span>
          </div>
          <div class="day-tags">${tagsHtml}</div>
        </div>
        ${renderDayMediaGrid(d.date, [...d.day, ...d.night])}
        ${d.total_count === 0 ? '<div class="empty-day-hint">这一天还没有照片 — 可以直接点上方「➕ 添加照片」「📋 粘贴照片」或按 ⌘+V 贴入图片，也可以只记录文字总结。</div>' : ''}
        <div class="journal-box">
          <div class="journal-top-row">
            <input class="journal-loc-input" list="allPlacesDatalist" data-date="${d.date}" placeholder="${escapeAttr(placeholderLoc)}" value="${escapeAttr(curLoc)}" />
            <input class="journal-title-input" data-date="${d.date}" placeholder="${placeholderTitle}" value="${escapeAttr(dj.title || '')}" />
          </div>
          ${locChipsHtml}
          <textarea class="journal-textarea" data-date="${d.date}" placeholder="写下 ${d.date} 这一天的记录总结（支持 Markdown 链接 [标题](https://...)，实时写入本地数据库）…">${escapeHtml(dj.text || '')}</textarea>
          <div class="journal-md-preview hidden" data-date="${d.date}">${renderMarkdownHtml(dj.text || '')}</div>
          <div class="journal-links-bar" data-date="${d.date}">${renderLinksBarHtml(dj.text || '')}</div>
          <div class="journal-footer-row">
            <div class="journal-footer-left">
              <button type="button" class="mini-tool-btn btn-insert-link" data-date="${d.date}" title="插入 Markdown 链接 [标题](URL)">🔗 插入链接</button>
              <button type="button" class="mini-tool-btn btn-toggle-md" data-date="${d.date}" title="切换 Markdown 链接预览">👁 预览</button>
              <span class="day-char-count" data-date="${d.date}">${(dj.text || '').length} 字</span>
            </div>
            <div class="journal-footer-right">
              <span class="day-save-badge ${hasJournal ? 'saved' : ''}" data-date="${d.date}">${dj.updated_at ? '已保存 ' + dj.updated_at.slice(11, 16) : (hasJournal ? '已持久保存' : '本地数据库自动保存')}</span>
            </div>
          </div>
        </div>
      </article>
    `;
  }
  root.innerHTML = html;
  root.querySelectorAll('.journal-textarea').forEach((ta) => {
    if (ta.value.length > 60) autoResizeTextarea(ta);
  });
}

function escapeHtml(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}
function escapeAttr(s) {
  return escapeHtml(s).replace(/"/g, '&quot;');
}

function normalizeUrl(raw) {
  const u = (raw || '').trim();
  if (!u) return '';
  if (/^https?:\/\//i.test(u)) return u;
  return 'https://' + u;
}

function extractLinks(text) {
  if (!text) return [];
  const links = [];
  const seen = new Set();
  // 1. Markdown links [label](url)
  const mdRe = /\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)/g;
  let m;
  while ((m = mdRe.exec(text)) !== null) {
    const url = normalizeUrl(m[2]);
    if (!seen.has(url + '|' + m[1])) {
      seen.add(url + '|' + m[1]);
      links.push({ label: m[1].trim() || url, url });
    }
  }
  // 2. Bare URLs not already inside (...)
  const stripped = text.replace(mdRe, '');
  const bareRe = /(https?:\/\/[^\s<>()]+(?:\([^\s<>()]*\))*)/g;
  while ((m = bareRe.exec(stripped)) !== null) {
    const url = m[1].replace(/[.,;!?，。；！？]+$/, '');
    if (!seen.has(url)) {
      seen.add(url);
      let label = url.replace(/^https?:\/\//i, '');
      if (label.length > 32) label = label.slice(0, 30) + '…';
      links.push({ label, url });
    }
  }
  return links;
}

function renderLinksBarHtml(text) {
  const links = extractLinks(text);
  if (!links.length) return '';
  return links
    .map((l) => `<a class="journal-link-chip" href="${escapeAttr(l.url)}" target="_blank" rel="noopener noreferrer" title="${escapeAttr(l.url)}">🔗 ${escapeHtml(l.label)} ↗</a>`)
    .join('');
}

function renderMarkdownHtml(text) {
  if (!text || !text.trim()) return '<span style="color:var(--muted)">（暂无内容）</span>';
  let safe = escapeHtml(text);
  // Markdown links [label](url)
  safe = safe.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)/g, (_, label, url) => {
    const href = escapeAttr(normalizeUrl(url));
    return `<a href="${href}" target="_blank" rel="noopener noreferrer">${label} ↗</a>`;
  });
  // Bold **text**
  safe = safe.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
  // Bare URLs (not already inside href="...")
  safe = safe.replace(/(^|[^"'>])(https?:\/\/[^\s<]+)/g, (match, prefix, url) => {
    const cleanUrl = url.replace(/[.,;!?，。；！？]+$/, '');
    const tail = url.slice(cleanUrl.length);
    return `${prefix}<a href="${cleanUrl}" target="_blank" rel="noopener noreferrer">${cleanUrl} ↗</a>${tail}`;
  });
  return safe;
}

function stripMarkdownForMedia(text) {
  if (!text) return '';
  return text
    .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)/g, '$1')
    .replace(/\*\*([^*]+)\*\*/g, '$1');
}

// Lightbox
function openLightbox(date, periodKey, itemId) {
  const day = state.timeline.days.find((d) => d.date === date);
  if (!day) return;
  const list = [...day.day, ...day.night];
  const idx = list.findIndex((x) => x.id === itemId);
  state.lightboxList = list;
  state.lightboxIdx = Math.max(0, idx);
  renderLightbox();
  $('lightbox').classList.remove('hidden');
}

function renderLightbox() {
  const it = state.lightboxList[state.lightboxIdx];
  if (!it) return;
  const media = $('lightboxMedia');
  if (it.kind === 'video') {
    media.innerHTML = `<video src="/api/media/${it.id}" controls autoplay playsinline></video>`;
  } else {
    media.innerHTML = `<img src="${thumbUrl(it, 1400)}" alt="${it.filename}" />`;
  }
  $('lightboxMeta').textContent = `${it.date} ${it.time}${it.apple_location ? ' · 📍 ' + it.apple_location : ''} · ${it.filename}`;
  const setLocBtn = $('lbSetLocBtn');
  if (it.apple_location) {
    const curList = parseLocationList(state.journal.days[it.date]?.location || '');
    const alreadyIn = curList.includes(it.apple_location);
    setLocBtn.classList.remove('hidden');
    setLocBtn.textContent = alreadyIn ? '📍 已在当天地点' : '📍 加入当天地点';
    setLocBtn.title = alreadyIn
      ? `点击从 ${it.date} 的地点中移除 ${it.apple_location}`
      : `将 ${it.apple_location} 加入 ${it.date} 的地点（支持多选）`;
  } else {
    setLocBtn.classList.add('hidden');
  }
  const starred = isStarred(it.date, it.id);
  $('lbStarBtn').textContent = starred ? '★ 已精选（点击取消）' : '☆ 精选入年度总结';
}

// Curate slides/entries for Poster & Video
function collectCuratedEntries(scope, maxDays = 999) {
  const days = state.timeline?.days || [];
  let picked = [];

  if (scope === 'auto_year') {
    // Pick up to 2 representative days per month (preferring journaled/starred/most photos)
    const byMonth = {};
    for (const d of days) {
      if (!byMonth[d.month]) byMonth[d.month] = [];
      byMonth[d.month].push(d);
    }
    for (let m = 1; m <= 12; m++) {
      const arr = byMonth[m] || [];
      arr.sort((a, b) => {
        const ja = state.journal.days[a.date];
        const jb = state.journal.days[b.date];
        const sa = (ja?.text?.trim() ? 1000 : 0) + (ja?.starred?.length || 0) * 100 + a.total_count;
        const sb = (jb?.text?.trim() ? 1000 : 0) + (jb?.starred?.length || 0) * 100 + b.total_count;
        return sb - sa;
      });
      picked.push(...arr.slice(0, 2));
    }
    picked.sort((a, b) => a.date.localeCompare(b.date));
    picked = picked.slice(0, maxDays);
  } else {
    picked = days.filter((d) => {
      const dj = state.journal.days[d.date];
      const hasJ = !!(dj && ((dj.text && dj.text.trim()) || (dj.title && dj.title.trim())));
      const hasS = !!(dj && dj.starred && dj.starred.length > 0);
      if (scope === 'journaled') return hasJ;
      return hasJ || hasS;
    });
  }

  return picked.map((d) => {
    const dj = state.journal.days[d.date] || { title: '', text: '', starred: [] };
    const allItems = [...d.day, ...d.night];
    let chosen = [];
    if (dj.starred && dj.starred.length) {
      chosen = dj.starred.map((id) => allItems.find((x) => x.id === id)).filter(Boolean);
    }
    if (!chosen.length) {
      // Auto pick up to 2 photos (preferring non-screenshot photos)
      const photos = allItems.filter((x) => x.kind === 'photo' && !x.tags.includes('截屏'));
      const pool = photos.length ? photos : allItems;
      if (pool.length <= 2) chosen = pool;
      else chosen = [pool[0], pool[Math.floor(pool.length / 2)]];
    }
    const photoLocs = getPhotoLocationsForDay(d, dj.starred);
    const resolvedLoc = (dj.location || '').trim() || photoLocs[0] || '';
    return {
      date: d.date,
      weekday: d.weekday,
      top_tags: d.top_tags,
      location: resolvedLoc,
      day_title: dj.title || (d.top_tags?.slice(0, 2).join(' · ') || ''),
      summary: dj.text || '',
      items: chosen.slice(0, 3),
    };
  });
}

// High-DPI Canvas Poster Generator
function loadImage(url) {
  return new Promise((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => resolve(img);
    img.onerror = () => resolve(null);
    img.src = url;
  });
}

function wrapLines(ctx, text, maxW) {
  if (!text) return [];
  const paragraphs = text.split('\n');
  const lines = [];
  for (const para of paragraphs) {
    let cur = '';
    for (const ch of para) {
      if (ctx.measureText(cur + ch).width > maxW && cur) {
        lines.push(cur);
        cur = ch;
      } else {
        cur += ch;
      }
    }
    if (cur) lines.push(cur);
  }
  return lines;
}

function drawRoundedImage(ctx, img, x, y, w, h, r) {
  ctx.save();
  ctx.beginPath();
  ctx.roundRect(x, y, w, h, r);
  ctx.clip();
  const iw = img.naturalWidth || img.width;
  const ih = img.naturalHeight || img.height;
  const scale = Math.max(w / iw, h / ih);
  const dw = iw * scale;
  const dh = ih * scale;
  ctx.drawImage(img, x + (w - dw) / 2, y + (h - dh) / 2, dw, dh);
  ctx.restore();
}

async function renderPoster() {
  const scope = $('posterScope').value;
  const themeKey = $('posterTheme').value;
  const title = $('globalTitle').value.trim() || '我的 2026 年度总结';
  const subtitle = $('posterSubtitle').value.trim();
  const footer = $('posterFooter').value.trim() || '2026 · 感谢这一年的每一刻';

  const entries = collectCuratedEntries(scope, 18);
  const status = $('posterStatus');
  if (!entries.length) {
    status.textContent = '当前范围内没有可生成的日期，请先写几条每日总结、精选照片，或选择「全年智能精选」预览！';
    return;
  }

  status.textContent = `正在加载 ${entries.length} 天的精选高清图片并排版…`;
  $('btnRenderPoster').disabled = true;
  $('btnDownloadPoster').disabled = true;

  // Load images
  for (const e of entries) {
    e.loadedImgs = await Promise.all(e.items.map((it) => loadImage(thumbUrl(it, 1400))));
    e.loadedImgs = e.loadedImgs.filter(Boolean);
  }

  const themes = {
    warm: { bg: '#f7f3eb', card: '#ffffff', ink: '#1f1b18', muted: '#78716c', accent: '#c58325', border: '#e8e0d2' },
    dark: { bg: '#121216', card: '#1c1c22', ink: '#f5f2eb', muted: '#a19d96', accent: '#e5b567', border: '#2e2e38' },
    clean: { bg: '#ffffff', card: '#fafafa', ink: '#18181b', muted: '#71717a', accent: '#18181b', border: '#e4e4e7' },
  };
  const T = themes[themeKey] || themes.warm;

  const W = 1200;
  const PAD = 64;
  const CARD_W = W - PAD * 2;
  const INNER_W = CARD_W - 64;

  // Measure pass
  const tmpCanvas = document.createElement('canvas');
  const mctx = tmpCanvas.getContext('2d');
  mctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';

  const headerH = 340;
  const footerH = 180;
  let totalH = headerH;
  const layouts = entries.map((e) => {
    const imgCount = e.loadedImgs.length;
    const imgH = imgCount === 0 ? 0 : (imgCount === 1 ? 520 : 340);
    const lines = wrapLines(mctx, stripMarkdownForMedia(e.summary), INNER_W);
    const textH = lines.length ? (lines.length * 40 + 24) : 0;
    const cardH = 104 + imgH + (imgH ? 24 : 0) + textH + 28;
    const y = totalH;
    totalH += cardH + 34;
    return { y, cardH, imgH, lines };
  });
  totalH += footerH;

  const canvas = $('posterCanvas');
  canvas.width = W;
  canvas.height = totalH;
  const ctx = canvas.getContext('2d');

  // Background
  ctx.fillStyle = T.bg;
  ctx.fillRect(0, 0, W, totalH);

  // Header
  ctx.fillStyle = T.accent;
  ctx.fillRect(PAD, 68, 72, 6);
  ctx.fillStyle = T.ink;
  ctx.font = '700 62px "PingFang SC", -apple-system, sans-serif';
  ctx.fillText(title, PAD, 152);
  ctx.fillStyle = T.muted;
  ctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';
  ctx.fillText(subtitle, PAD, 204);

  const st = state.timeline?.stats || {};
  const placesStr = (st.places || []).slice(0, 8).join(' · ');
  ctx.fillStyle = T.accent;
  ctx.font = '600 22px "PingFang SC", -apple-system, sans-serif';
  ctx.fillText(`2026 影像足迹：${st.total_days || 0} 天 · ${st.total_items || 0} 项影像${placesStr ? ' · ' + placesStr : ''}`, PAD, 260);

  // Draw cards
  entries.forEach((e, i) => {
    const L = layouts[i];
    ctx.save();
    ctx.fillStyle = T.card;
    ctx.strokeStyle = T.border;
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.roundRect(PAD, L.y, CARD_W, L.cardH, 22);
    ctx.fill();
    ctx.stroke();
    ctx.restore();

    const cx = PAD + 32;
    let cy = L.y + 46;

    // Date, location & title
    const dateLocStr = `${e.date.replace(/-/g, '.')}  ${e.weekday}${e.location ? '  ·  📍 ' + e.location : ''}`;
    ctx.fillStyle = T.accent;
    ctx.font = '700 28px "PingFang SC", -apple-system, sans-serif';
    ctx.fillText(dateLocStr, cx, cy);

    if (e.day_title) {
      ctx.fillStyle = T.ink;
      ctx.font = '700 28px "PingFang SC", -apple-system, sans-serif';
      const dateW = ctx.measureText(`${dateLocStr}   `).width;
      ctx.fillText(e.day_title, cx + dateW, cy);
    }

    cy += 34;
    // Images
    const imgs = e.loadedImgs;
    if (imgs.length === 1) {
      drawRoundedImage(ctx, imgs[0], cx, cy, INNER_W, L.imgH, 14);
      cy += L.imgH + 28;
    } else if (imgs.length === 2) {
      const gap = 16;
      const bw = (INNER_W - gap) / 2;
      drawRoundedImage(ctx, imgs[0], cx, cy, bw, L.imgH, 14);
      drawRoundedImage(ctx, imgs[1], cx + bw + gap, cy, bw, L.imgH, 14);
      cy += L.imgH + 28;
    } else if (imgs.length >= 3) {
      const gap = 14;
      const bw = (INNER_W - gap * 2) / 3;
      for (let k = 0; k < 3; k++) {
        drawRoundedImage(ctx, imgs[k], cx + k * (bw + gap), cy, bw, L.imgH, 14);
      }
      cy += L.imgH + 28;
    }

    // Journal text
    if (L.lines.length) {
      ctx.fillStyle = T.ink;
      ctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';
      for (const line of L.lines) {
        cy += 38;
        ctx.fillText(line, cx, cy);
      }
    }
  });

  // Footer
  const fy = totalH - 86;
  ctx.fillStyle = T.muted;
  ctx.font = '500 24px "PingFang SC", -apple-system, sans-serif';
  ctx.textAlign = 'center';
  ctx.fillText(footer, W / 2, fy);
  ctx.textAlign = 'left';

  canvas.style.display = 'block';
  $('posterPlaceholder').classList.add('hidden');
  $('btnRenderPoster').disabled = false;
  $('btnDownloadPoster').disabled = false;
  status.textContent = `已生成高清长图（${W} × ${totalH} px，共收录 ${entries.length} 天）`;
}

async function startVideoExport() {
  const scope = $('videoScope').value;
  const aspect = $('videoAspect').value;
  const maxPerSlide = parseInt($('videoMaxPerSlide').value, 10) || 6;
  const bgmPath = $('videoBgm').value;

  const wrap = $('videoProgressWrap');
  const fill = $('videoProgressFill');
  const status = $('videoStatus');
  wrap.classList.remove('hidden');

  $('btnStartVideo').disabled = true;
  $('btnDownloadVideo').classList.add('hidden');
  fill.style.width = '3%';
  status.textContent = '正在分析 BGM 真实鼓点并编排全量分镜…';

  const res = await fetch('/api/export-video', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      scope,
      aspect,
      max_per_slide: maxPerSlide,
      title: $('globalTitle').value.trim() || state.config.title || `我的 ${state.config.year} 年度总结`,
      subtitle: $('posterSubtitle').value.trim() || state.config.subtitle || '',
      bgm_path: bgmPath,
    }),
  });
  const data = await res.json();
  if (!data.ok) {
    status.textContent = `启动失败：${data.error}`;
    $('btnStartVideo').disabled = false;
    return;
  }
  const sm = data.summary || {};
  status.textContent = `已锁定 ${sm.days || ''} 天 / ${sm.photos || ''} 张照片 → ${sm.slides || ''} 个卡点镜头（${sm.bpm || ''} BPM），开始硬件渲染…`;

  clearInterval(state.videoPollTimer);
  state.videoPollTimer = setInterval(async () => {
    const jr = await fetch(`/api/export-video/${data.job_id}`);
    const job = await jr.json();
    fill.style.width = `${Math.max(5, job.progress || 0)}%`;
    if (job.status === 'running') {
      status.textContent = `正在硬件渲染 1080p 剧场风卡点 MP4（${job.days_count || ''} 天 / ${job.photos_count || ''} 张图 / ${job.slides_count} 镜头）… ${job.progress}%`;
    } else if (job.status === 'done') {
      clearInterval(state.videoPollTimer);
      status.textContent = `✅ 卡点视频剪辑完成！大小 ${job.size_mb} MB（${job.days_count} 天 · ${job.photos_count} 张全量收录）`;
      $('btnStartVideo').disabled = false;
      const dl = $('btnDownloadVideo');
      dl.href = `${job.url}?download=1`;
      dl.download = job.filename;
      dl.classList.remove('hidden');
      const player = $('videoPlayer');
      player.src = job.url;
      player.classList.remove('hidden');
      $('videoPlaceholder').classList.add('hidden');
    } else {
      clearInterval(state.videoPollTimer);
      status.textContent = `❌ 渲染失败：${job.error}`;
      $('btnStartVideo').disabled = false;
    }
  }, 1200);
}

function bindEvents() {
  $('globalTitle').addEventListener('input', (e) => {
    state.journal.meta.title = e.target.value;
    scheduleMetaSave();
  });
  $('posterSubtitle').addEventListener('input', (e) => {
    state.journal.meta.subtitle = e.target.value;
    scheduleMetaSave();
  });
  $('posterFooter').addEventListener('input', (e) => {
    state.journal.meta.footer = e.target.value;
    scheduleMetaSave();
  });

  // Flush any pending edits immediately on refresh / tab switch / close
  window.addEventListener('beforeunload', flushAllPendingWithBeacon);
  window.addEventListener('pagehide', flushAllPendingWithBeacon);
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') flushAllPendingWithBeacon();
  });

  $('filterTabs').addEventListener('click', (e) => {
    const btn = e.target.closest('.seg-btn');
    if (!btn) return;
    $('filterTabs').querySelectorAll('.seg-btn').forEach((b) => b.classList.remove('active'));
    btn.classList.add('active');
    state.filter = btn.dataset.filter;
    renderTimeline();
  });

  $('searchInput').addEventListener('input', (e) => {
    state.search = e.target.value;
    renderTimeline();
  });

  $('btnSort').addEventListener('click', () => {
    state.sortAsc = !state.sortAsc;
    $('btnSort').textContent = state.sortAsc ? '↓ 正序' : '↑ 倒序';
    renderTimeline();
  });

function showNoticeToast(msg) {
  state.lastDeletedId = null;
  state.lastDeletedBatchId = null;
  $('undoToastMsg').textContent = msg;
  $('undoToastBtn').classList.add('hidden');
  $('undoToast').classList.remove('hidden');
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => {
    $('undoToast').classList.add('hidden');
    $('undoToastBtn').classList.remove('hidden');
  }, 3500);
}

async function uploadPhotoToDay(date, file, period = 'day') {
  const filename = file.name || `paste_${Date.now()}.png`;
  const url = `/api/add-photo?date=${encodeURIComponent(date)}&period=${encodeURIComponent(period)}&filename=${encodeURIComponent(filename)}`;
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': file.type || 'image/png' },
    body: await file.arrayBuffer(),
  });
  const data = await res.json();
  if (!data.ok) {
    alert(`添加照片失败：${data.error || '未知错误'}`);
    return false;
  }
  const newItem = data.item;
  const dayObj = state.timeline.days.find((d) => d.date === date);
  if (dayObj) {
    dayObj[newItem.period].push(newItem);
    dayObj[newItem.period].sort((a, b) => a.timestamp.localeCompare(b.timestamp));
    dayObj.total_count = dayObj.day.length + dayObj.night.length;
  }
  state.timeline.stats.photos = (state.timeline.stats.photos || 0) + 1;
  state.timeline.stats.total_items = state.timeline.stats.photos;
  updateGlobalStats();
  renderTimeline();
  return true;
}

async function pasteImageFromClipboardButton(date) {
  state.activeDate = date;
  if (navigator.clipboard && navigator.clipboard.read) {
    try {
      const clipItems = await navigator.clipboard.read();
      let added = 0;
      for (const ci of clipItems) {
        const imgType = ci.types.find((t) => t.startsWith('image/'));
        if (imgType) {
          const blob = await ci.getType(imgType);
          const ext = imgType.split('/')[1]?.replace('jpeg', 'jpg') || 'png';
          const file = new File([blob], `clipboard_${Date.now()}.${ext}`, { type: imgType });
          if (await uploadPhotoToDay(date, file, 'day')) added++;
        }
      }
      if (added > 0) {
        showNoticeToast(`✅ 已粘贴 ${added} 张照片到 ${date}`);
        return;
      }
      showNoticeToast('剪贴板里没有图片（可先截图或复制图片后再按 ⌘+V）');
      return;
    } catch (e) {
      // Fallback hint if browser requires direct Cmd+V gesture
      showNoticeToast(`已选中 ${date}，请直接按 ⌘+V 粘贴剪贴板图片`);
      return;
    }
  }
  showNoticeToast(`已选中 ${date}，请直接按 ⌘+V 粘贴剪贴板图片`);
}

// Interactive Non-Destructive Mosaic / Blur Studio
function buildMosaicEffectLayers(srcImg) {
  const w = srcImg.naturalWidth;
  const h = srcImg.naturalHeight;
  const maxDim = Math.max(w, h);
  const blockFactor = state.mosaicSize === 'sm' ? 0.012 : (state.mosaicSize === 'lg' ? 0.032 : 0.020);
  const blockPx = Math.max(8, Math.round(maxDim * blockFactor));

  // 1. Pre-rendered pixelated full-image layer
  const pSmall = document.createElement('canvas');
  pSmall.width = Math.max(1, Math.round(w / blockPx));
  pSmall.height = Math.max(1, Math.round(h / blockPx));
  const psCtx = pSmall.getContext('2d');
  psCtx.drawImage(srcImg, 0, 0, pSmall.width, pSmall.height);

  const pFull = document.createElement('canvas');
  pFull.width = w;
  pFull.height = h;
  const pfCtx = pFull.getContext('2d');
  pfCtx.imageSmoothingEnabled = false;
  pfCtx.drawImage(pSmall, 0, 0, w, h);
  state.mosaicPixelCanvas = pFull;

  // 2. Pre-rendered blurred full-image layer
  const blurPx = Math.max(10, Math.round(maxDim * (state.mosaicSize === 'sm' ? 0.012 : (state.mosaicSize === 'lg' ? 0.035 : 0.022))));
  const bFull = document.createElement('canvas');
  bFull.width = w;
  bFull.height = h;
  const bfCtx = bFull.getContext('2d');
  bfCtx.filter = `blur(${blurPx}px)`;
  bfCtx.drawImage(srcImg, 0, 0, w, h);
  bfCtx.filter = 'none';
  state.mosaicBlurCanvas = bFull;
}

function getActiveMosaicSource() {
  return state.mosaicStyle === 'blur' ? state.mosaicBlurCanvas : state.mosaicPixelCanvas;
}

function pushMosaicHistory() {
  const c = $('mosaicCanvas');
  const snap = document.createElement('canvas');
  snap.width = c.width;
  snap.height = c.height;
  snap.getContext('2d').drawImage(c, 0, 0);
  state.mosaicHistory.push(snap);
  if (state.mosaicHistory.length > 20) state.mosaicHistory.shift();
  $('btnMosaicUndo').disabled = state.mosaicHistory.length === 0;
}

function getMosaicCanvasCoords(e) {
  const c = $('mosaicCanvas');
  const rect = c.getBoundingClientRect();
  const sx = c.width / rect.width;
  const sy = c.height / rect.height;
  return {
    x: (e.clientX - rect.left) * sx,
    y: (e.clientY - rect.top) * sy,
    cssX: e.clientX - rect.left,
    cssY: e.clientY - rect.top,
  };
}

function paintMosaicCircle(cx, cy) {
  const c = $('mosaicCanvas');
  const effect = getActiveMosaicSource();
  if (!effect) return;
  const radius = Math.max(16, Math.round(Math.max(c.width, c.height) * (state.mosaicSize === 'sm' ? 0.022 : (state.mosaicSize === 'lg' ? 0.058 : 0.038))));
  const ctx = c.getContext('2d');
  ctx.save();
  ctx.beginPath();
  ctx.arc(cx, cy, radius, 0, Math.PI * 2);
  ctx.clip();
  ctx.drawImage(effect, 0, 0);
  ctx.restore();
}

function paintMosaicRect(x1, y1, x2, y2) {
  const c = $('mosaicCanvas');
  const effect = getActiveMosaicSource();
  if (!effect) return;
  const x = Math.min(x1, x2);
  const y = Math.min(y1, y2);
  const w = Math.abs(x2 - x1);
  const h = Math.abs(y2 - y1);
  if (w < 4 || h < 4) return;
  const ctx = c.getContext('2d');
  ctx.save();
  ctx.beginPath();
  ctx.rect(x, y, w, h);
  ctx.clip();
  ctx.drawImage(effect, 0, 0);
  ctx.restore();
}

function openMosaicModal(item) {
  state.mosaicItem = item;
  state.mosaicHistory = [];
  state.mosaicDrawing = false;
  state.mosaicRectStart = null;
  $('btnMosaicUndo').disabled = true;
  $('mosaicRectPreview').classList.add('hidden');
  $('mosaicModal').classList.remove('hidden');

  const img = new Image();
  img.crossOrigin = 'anonymous';
  img.onload = () => {
    state.mosaicOrigImg = img;
    const c = $('mosaicCanvas');
    c.width = img.naturalWidth;
    c.height = img.naturalHeight;
    c.getContext('2d').drawImage(img, 0, 0);
    buildMosaicEffectLayers(img);
  };
  img.src = thumbUrl(item, 2400);
}

async function saveMosaicPhoto() {
  const item = state.mosaicItem;
  const c = $('mosaicCanvas');
  if (!item || !c.width) return;
  const btn = $('btnMosaicSave');
  btn.disabled = true;
  btn.textContent = '正在保存…';
  try {
    const blob = await new Promise((resolve) => c.toBlob(resolve, 'image/jpeg', 0.92));
    const res = await fetch(`/api/crop-photo?id=${encodeURIComponent(item.id)}`, {
      method: 'POST',
      headers: { 'Content-Type': 'image/jpeg' },
      body: await blob.arrayBuffer(),
    });
    const data = await res.json();
    if (!data.ok) {
      alert(`保存打码失败：${data.error || '未知错误'}`);
      return;
    }
    item.v = data.item.v;
    item.edited_path = data.item.edited_path;
    renderTimeline();
    if (!$('lightbox').classList.contains('hidden')) {
      renderLightbox();
    }
    $('mosaicModal').classList.add('hidden');
    showNoticeToast('✅ 已保存打码效果（原照片未修改）');
  } finally {
    btn.disabled = false;
    btn.textContent = '💾 保存打码（不影响原图）';
  }
}

// Interactive Non-Destructive Image Cropper
function applyCropBoxUI() {
  const img = $('cropImg');
  const box = $('cropBox');
  const r = state.cropRect;
  box.style.left = `${r.x}px`;
  box.style.top = `${r.y}px`;
  box.style.width = `${r.w}px`;
  box.style.height = `${r.h}px`;
  if (img.clientWidth > 0 && img.naturalWidth > 0) {
    const sx = img.naturalWidth / img.clientWidth;
    const sy = img.naturalHeight / img.clientHeight;
    $('cropDims').textContent = `输出尺寸约 ${Math.round(r.w * sx)} × ${Math.round(r.h * sy)} px`;
  }
}

function resetCropBoxForRatio(ratio) {
  const img = $('cropImg');
  const iw = img.clientWidth;
  const ih = img.clientHeight;
  if (!iw || !ih) return;
  let w = iw * 0.82;
  let h = ih * 0.82;
  if (ratio) {
    if (w / h > ratio) w = h * ratio;
    else h = w / ratio;
  }
  state.cropRect = {
    x: Math.round((iw - w) / 2),
    y: Math.round((ih - h) / 2),
    w: Math.round(w),
    h: Math.round(h),
  };
  applyCropBoxUI();
}

function renderRotatedCropPreview(fullFrame = false) {
  const srcImg = state.cropSourceImg;
  if (!srcImg || !srcImg.naturalWidth) return;
  const angle = ((state.cropAngle % 360) + 360) % 360;
  const sw = srcImg.naturalWidth;
  const sh = srcImg.naturalHeight;
  const swap = angle === 90 || angle === 270;
  const c = document.createElement('canvas');
  c.width = swap ? sh : sw;
  c.height = swap ? sw : sh;
  const ctx = c.getContext('2d');
  ctx.translate(c.width / 2, c.height / 2);
  ctx.rotate((angle * Math.PI) / 180);
  ctx.drawImage(srcImg, -sw / 2, -sh / 2);

  const img = $('cropImg');
  img.onload = () => {
    $('cropBox').classList.remove('hidden');
    if (fullFrame) {
      state.cropRect = { x: 0, y: 0, w: img.clientWidth, h: img.clientHeight };
      applyCropBoxUI();
    } else {
      resetCropBoxForRatio(state.cropRatio);
    }
  };
  img.src = c.toDataURL('image/jpeg', 0.94);
}

function openCropModal(item, initialAngle = 0) {
  state.cropItem = item;
  state.cropRatio = null;
  state.cropAngle = initialAngle;
  state.cropSourceImg = null;
  $('cropRatioTabs').querySelectorAll('.seg-btn').forEach((b) => {
    b.classList.toggle('active', b.dataset.ratio === 'free');
  });
  $('cropDims').textContent = '正在加载高清原图…';
  $('cropBox').classList.add('hidden');
  $('cropModal').classList.remove('hidden');

  const loader = new Image();
  loader.crossOrigin = 'anonymous';
  loader.onload = () => {
    state.cropSourceImg = loader;
    // If opened via Rotate button, select full rotated frame by default so user can 1-click save!
    renderRotatedCropPreview(initialAngle !== 0);
  };
  loader.src = thumbUrl(item, 2400);
}

async function saveCroppedPhoto() {
  const item = state.cropItem;
  const img = $('cropImg');
  if (!item || !img.naturalWidth || !img.clientWidth) return;
  const btn = $('btnCropSaveCopy');
  btn.disabled = true;
  btn.textContent = '正在保存…';
  try {
    const sx = img.naturalWidth / img.clientWidth;
    const sy = img.naturalHeight / img.clientHeight;
    const r = state.cropRect;
    const cx = Math.max(0, Math.round(r.x * sx));
    const cy = Math.max(0, Math.round(r.y * sy));
    const cw = Math.max(20, Math.min(img.naturalWidth - cx, Math.round(r.w * sx)));
    const ch = Math.max(20, Math.min(img.naturalHeight - cy, Math.round(r.h * sy)));

    const canvas = document.createElement('canvas');
    canvas.width = cw;
    canvas.height = ch;
    const ctx = canvas.getContext('2d');
    ctx.drawImage(img, cx, cy, cw, ch, 0, 0, cw, ch);

    const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.92));
    const res = await fetch(`/api/crop-photo?id=${encodeURIComponent(item.id)}&mode=copy`, {
      method: 'POST',
      headers: { 'Content-Type': 'image/jpeg' },
      body: await blob.arrayBuffer(),
    });
    const data = await res.json();
    if (!data.ok) {
      alert(`保存裁剪失败：${data.error || '未知错误'}`);
      return;
    }
    const updated = data.item;
    item.v = updated.v;
    item.edited_path = updated.edited_path;
    renderTimeline();
    if (!$('lightbox').classList.contains('hidden')) {
      renderLightbox();
    }
    $('cropModal').classList.add('hidden');
    showNoticeToast(`✅ 已更新显示（原照片未修改，不再重复展示）`);
  } finally {
    btn.disabled = false;
    btn.textContent = '💾 保存新图（保留原图）';
  }
}

async function refreshTrashCounts() {
  try {
    const res = await fetch('/api/trash/counts');
    const data = await res.json();
    state.trashCounts = data.counts || {};
  } catch (e) {}
}

function getTrashPageItems() {
  const totalPages = Math.max(1, Math.ceil(state.trashModalItems.length / state.trashPageSize));
  state.trashPage = Math.max(1, Math.min(state.trashPage, totalPages));
  const start = (state.trashPage - 1) * state.trashPageSize;
  return {
    items: state.trashModalItems.slice(start, start + state.trashPageSize),
    totalPages,
  };
}

function updateTrashToolbar() {
  const cnt = state.trashSelected.size;
  const total = state.trashModalItems.length;
  const { items: pageItems, totalPages } = getTrashPageItems();
  $('trashModalCount').textContent = `${state.trashModalDate} 共 ${total} 张已删照片 · 第 ${state.trashPage}/${totalPages} 页（已勾选 ${cnt} 张）`;
  const btn = $('btnTrashRestoreSel');
  btn.disabled = cnt === 0;
  btn.textContent = `↩️ 批量放回 (${cnt})`;
  const allPageSel = pageItems.length > 0 && pageItems.every((it) => state.trashSelected.has(it.filename));
  $('btnTrashSelectAll').textContent = allPageSel ? '取消本页全选' : '全选本页';

  const pag = $('trashPagination');
  if (totalPages <= 1) {
    pag.classList.add('hidden');
  } else {
    pag.classList.remove('hidden');
    $('btnTrashPrev').disabled = state.trashPage <= 1;
    $('btnTrashNext').disabled = state.trashPage >= totalPages;
    const nums = [];
    for (let p = 1; p <= totalPages; p++) {
      if (p === 1 || p === totalPages || Math.abs(p - state.trashPage) <= 2) {
        nums.push(`<button type="button" class="page-num-btn ${p === state.trashPage ? 'active' : ''}" data-trash-page="${p}">${p}</button>`);
      } else if (nums[nums.length - 1] !== '<span style="color:var(--muted)">…</span>') {
        nums.push('<span style="color:var(--muted)">…</span>');
      }
    }
    $('trashPageNums').innerHTML = nums.join('');
  }
}

function renderTrashGrid() {
  const grid = $('trashGrid');
  if (!state.trashModalItems.length) {
    grid.innerHTML = '<div class="empty-state" style="grid-column:1/-1;">这一天已经没有已删除的照片了 ✨</div>';
    updateTrashToolbar();
    return;
  }
  const { items: pageItems } = getTrashPageItems();
  grid.innerHTML = pageItems.map((it) => {
    const sel = state.trashSelected.has(it.filename);
    const enc = encodeURIComponent(it.filename);
    return `
      <div class="trash-tile ${sel ? 'selected' : ''}" data-fn="${escapeAttr(it.filename)}" title="${escapeAttr(it.filename)}">
        <img loading="lazy" decoding="async" src="/api/trash/thumb/${enc}?size=480" alt="${escapeAttr(it.filename)}" />
        <span class="trash-check">${sel ? '✓' : ''}</span>
        <button type="button" class="trash-restore-one" data-restore-fn="${escapeAttr(it.filename)}">↩️ 放回</button>
        <span class="tile-time">${it.time}</span>
      </div>
    `;
  }).join('');
  grid.scrollTop = 0;
  updateTrashToolbar();
}

async function openDayTrashModal(date) {
  state.trashModalDate = date;
  state.trashSelected.clear();
  state.trashModalItems = [];
  state.trashPage = 1;
  $('trashModalTitle').textContent = `🗑️ ${date} 已删除的照片`;
  $('trashPagination').classList.add('hidden');
  $('trashGrid').innerHTML = '<div class="loading-state" style="grid-column:1/-1;">正在读取该日已删除照片…</div>';
  $('trashModal').classList.remove('hidden');
  const res = await fetch(`/api/trash/day?date=${encodeURIComponent(date)}`);
  const data = await res.json();
  state.trashModalItems = data.items || [];
  renderTrashGrid();
}

async function restoreTrashFilenames(filenames) {
  if (!filenames.length) return;
  const res = await fetch('/api/trash/restore', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ filenames }),
  });
  const data = await res.json();
  if (!data.ok) {
    alert(`放回失败：${data.error || '未知错误'}`);
    return;
  }
  const doneSet = new Set(filenames);
  state.trashModalItems = state.trashModalItems.filter((x) => !doneSet.has(x.filename));
  for (const fn of filenames) state.trashSelected.delete(fn);
  renderTrashGrid();

  // Refresh timeline & trash counts
  const [tlRes] = await Promise.all([fetch('/api/timeline'), refreshTrashCounts()]);
  state.timeline = await tlRes.json();
  updateGlobalStats();
  renderMonthPills();
  renderTimeline();
  showNoticeToast(`✅ 已放回 ${data.count} 张照片到 ${state.trashModalDate}`);
}

async function confirmAddCustomDay() {
  const dateStr = ($('addDayDate').value || '').trim();
  const title = ($('addDayTitle').value || '').trim();
  const errEl = $('addDayError');
  errEl.textContent = '';
  const yr = state.config.year || 2026;
  if (!new RegExp(`^${yr}-\\d{2}-\\d{2}$`).test(dateStr)) {
    errEl.textContent = `请选择 ${yr} 年内的有效日期`;
    return;
  }
  $('btnConfirmAddDay').disabled = true;
  try {
    const res = await fetch('/api/add-day', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ date: dateStr, title }),
    });
    const data = await res.json();
    if (!data.ok) {
      errEl.textContent = data.error || '添加失败';
      return;
    }
    if (!data.existed && data.day) {
      state.timeline.days.push(data.day);
      state.timeline.days.sort((a, b) => a.date.localeCompare(b.date));
      state.timeline.stats.total_days = state.timeline.days.length;
    }
    if (title) {
      const dj = getDayJournal(dateStr);
      if (!dj.title) dj.title = title;
    }
    // Reset filters so the newly added day is guaranteed visible
    if (state.filter !== 'all' || state.search) {
      state.filter = 'all';
      state.search = '';
      $('searchInput').value = '';
      $('filterTabs').querySelectorAll('.seg-btn').forEach((b) => {
        b.classList.toggle('active', b.dataset.filter === 'all');
      });
    }
    $('addDayModal').classList.add('hidden');
    $('addDayTitle').value = '';
    updateGlobalStats();
    renderMonthPills();
    renderTimeline();

    const card = document.querySelector(`.day-card[data-date="${dateStr}"]`);
    if (card) {
      state.activeDate = dateStr;
      card.classList.add('active-paste-target');
      card.scrollIntoView({ behavior: 'smooth', block: 'center' });
      const ta = card.querySelector('.journal-textarea');
      if (ta) setTimeout(() => ta.focus(), 350);
    }
    showNoticeToast(data.existed ? `已定位到 ${dateStr}` : `✅ 已添加自定义日期 ${dateStr}`);
  } finally {
    $('btnConfirmAddDay').disabled = false;
  }
}

function triggerFilePickerForDay(date) {
  const input = document.createElement('input');
  input.type = 'file';
  input.accept = 'image/*';
  input.multiple = true;
  input.onchange = async () => {
    const files = Array.from(input.files || []);
    if (!files.length) return;
    let added = 0;
    for (const f of files) {
      if (await uploadPhotoToDay(date, f, 'day')) added++;
    }
    if (added > 0) showNoticeToast(`✅ 已添加 ${added} 张照片到 ${date}`);
  };
  input.click();
}

async function deletePhoto(date, itemId, fromLightbox = false) {
  const res = await fetch('/api/delete-photo', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ id: itemId }),
  });
  const data = await res.json();
  if (!data.ok) {
    alert(`删除失败：${data.error || '未知错误'}`);
    return;
  }
  // Remove from local state.timeline
  const days = state.timeline.days;
  const dIdx = days.findIndex((d) => d.date === date);
  if (dIdx >= 0) {
    const d = days[dIdx];
    d.day = d.day.filter((x) => x.id !== itemId);
    d.night = d.night.filter((x) => x.id !== itemId);
    d.total_count = d.day.length + d.night.length;
    if (d.total_count === 0) days.splice(dIdx, 1);
  }
  state.timeline.stats.photos = Math.max(0, (state.timeline.stats.photos || 1) - 1);
  state.timeline.stats.total_items = state.timeline.stats.photos;
  state.timeline.stats.total_days = days.length;

  // Remove from starred if needed
  const dj = state.journal.days[date];
  if (dj && Array.isArray(dj.starred) && dj.starred.includes(itemId)) {
    dj.starred = dj.starred.filter((id) => id !== itemId);
    saveDayNow(date);
  }

  state.trashCounts[date] = (state.trashCounts[date] || 0) + 1;
  updateGlobalStats();
  renderMonthPills();
  renderTimeline();

  if (fromLightbox) {
    state.lightboxList = state.lightboxList.filter((x) => x.id !== itemId);
    if (!state.lightboxList.length) {
      $('lightbox').classList.add('hidden');
      $('lightboxMedia').innerHTML = '';
    } else {
      state.lightboxIdx = Math.min(state.lightboxIdx, state.lightboxList.length - 1);
      renderLightbox();
    }
  }

  // Show Undo Toast
  state.lastDeletedId = itemId;
  state.lastDeletedBatchId = null;
  $('undoToastBtn').classList.remove('hidden');
  $('undoToastMsg').textContent = '已删除照片（移至 _网页回收站_2026）';
  $('undoToast').classList.remove('hidden');
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => {
    $('undoToast').classList.add('hidden');
  }, 6000);
}

function updateBatchBar() {
  const cnt = state.selectedIds.size;
  $('batchCount').textContent = `已选中 ${cnt} 张照片`;
  const delBtn = $('btnBatchDelete');
  delBtn.disabled = cnt === 0;
  delBtn.textContent = cnt > 0 ? `🗑️ 批量删除 (${cnt})` : '🗑️ 批量删除';
  $('batchBar').classList.toggle('hidden', !state.batchMode);
  $('btnBatchMode').classList.toggle('active-mode', state.batchMode);
  $('btnBatchMode').textContent = state.batchMode ? '✓ 退出批量' : '☑️ 批量选择';
}

function toggleBatchMode(forceVal) {
  state.batchMode = typeof forceVal === 'boolean' ? forceVal : !state.batchMode;
  if (!state.batchMode) {
    state.selectedIds.clear();
    state.isDraggingSelect = false;
    state.lastSelectedId = null;
  }
  document.body.classList.toggle('batch-mode-active', state.batchMode);
  updateBatchBar();
  renderTimeline();
}

function setTileSelected(tileEl, itemId, shouldSelect) {
  const has = state.selectedIds.has(itemId);
  if (shouldSelect === has) return;
  if (shouldSelect) {
    state.selectedIds.add(itemId);
    tileEl.classList.add('selected');
    const chk = tileEl.querySelector('.tile-check');
    if (chk) chk.textContent = '✓';
  } else {
    state.selectedIds.delete(itemId);
    tileEl.classList.remove('selected');
    const chk = tileEl.querySelector('.tile-check');
    if (chk) chk.textContent = '';
  }
  updateBatchBar();
}

function toggleSelectTile(tileEl, itemId) {
  setTileSelected(tileEl, itemId, !state.selectedIds.has(itemId));
}

function selectRangeInDOM(fromId, toId, shouldSelect) {
  const tiles = Array.from(document.querySelectorAll('#timelineRoot .media-tile'));
  const i1 = tiles.findIndex((t) => t.dataset.id === fromId);
  const i2 = tiles.findIndex((t) => t.dataset.id === toId);
  if (i1 < 0 || i2 < 0) return false;
  const [lo, hi] = i1 <= i2 ? [i1, i2] : [i2, i1];
  for (let i = lo; i <= hi; i++) {
    setTileSelected(tiles[i], tiles[i].dataset.id, shouldSelect);
  }
  return true;
}

function toggleSelectItems(itemIds) {
  const allSelected = itemIds.every((id) => state.selectedIds.has(id));
  for (const id of itemIds) {
    if (allSelected) state.selectedIds.delete(id);
    else state.selectedIds.add(id);
  }
  updateBatchBar();
  renderTimeline();
}

async function batchDeleteSelected() {
  const ids = Array.from(state.selectedIds);
  if (!ids.length) return;
  $('btnBatchDelete').disabled = true;
  $('btnBatchDelete').textContent = '正在删除…';

  const res = await fetch('/api/delete-photos-batch', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ ids }),
  });
  const data = await res.json();
  if (!data.ok) {
    alert(`批量删除失败：${data.error || '未知错误'}`);
    updateBatchBar();
    return;
  }

  const deletedSet = new Set(data.deleted_ids || ids);
  const days = state.timeline.days;
  const affectedDates = new Set();
  for (let i = days.length - 1; i >= 0; i--) {
    const d = days[i];
    const before = d.total_count;
    d.day = d.day.filter((x) => !deletedSet.has(x.id));
    d.night = d.night.filter((x) => !deletedSet.has(x.id));
    d.total_count = d.day.length + d.night.length;
    if (d.total_count !== before) affectedDates.add(d.date);
    if (d.total_count === 0) days.splice(i, 1);
  }
  state.timeline.stats.photos = Math.max(0, (state.timeline.stats.photos || 0) - deletedSet.size);
  state.timeline.stats.total_items = state.timeline.stats.photos;
  state.timeline.stats.total_days = days.length;

  for (const date of affectedDates) {
    const dj = state.journal.days[date];
    if (dj && Array.isArray(dj.starred)) {
      const beforeS = dj.starred.length;
      dj.starred = dj.starred.filter((id) => !deletedSet.has(id));
      if (dj.starred.length !== beforeS) saveDayNow(date);
    }
  }

  state.selectedIds.clear();
  await refreshTrashCounts();
  updateBatchBar();
  updateGlobalStats();
  renderMonthPills();
  renderTimeline();

  state.lastDeletedId = null;
  state.lastDeletedBatchId = data.batch_id;
  $('undoToastBtn').classList.remove('hidden');
  $('undoToastMsg').textContent = `已批量删除 ${data.count} 张照片（移至 _网页回收站_2026）`;
  $('undoToast').classList.remove('hidden');
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => {
    $('undoToast').classList.add('hidden');
  }, 8000);
}

async function undoLastDelete() {
  if (state.lastDeletedBatchId) {
    const bid = state.lastDeletedBatchId;
    state.lastDeletedBatchId = null;
    $('undoToast').classList.add('hidden');
    const res = await fetch('/api/restore-photos-batch', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ batch_id: bid }),
    });
    const data = await res.json();
    if (data.ok) {
      const tlRes = await fetch('/api/timeline');
      state.timeline = await tlRes.json();
      updateGlobalStats();
      renderMonthPills();
      renderTimeline();
    }
    return;
  }
  if (!state.lastDeletedId) return;
  const id = state.lastDeletedId;
  state.lastDeletedId = null;
  $('undoToast').classList.add('hidden');
  const res = await fetch('/api/restore-photo', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ id }),
  });
  const data = await res.json();
  if (data.ok) {
    // Reload fresh timeline from server
    const tlRes = await fetch('/api/timeline');
    state.timeline = await tlRes.json();
    updateGlobalStats();
    renderMonthPills();
    renderTimeline();
  }
}

  $('btnAddDay').addEventListener('click', () => {
    $('addDayError').textContent = '';
    $('addDayModal').classList.remove('hidden');
    $('addDayDate').focus();
  });
  $('btnConfirmAddDay').addEventListener('click', confirmAddCustomDay);
  $('addDayTitle').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') confirmAddCustomDay();
  });

  // Trash modal events
  $('trashGrid').addEventListener('click', (e) => {
    const oneBtn = e.target.closest('.trash-restore-one');
    if (oneBtn) {
      e.stopPropagation();
      restoreTrashFilenames([oneBtn.dataset.restoreFn]);
      return;
    }
    const tile = e.target.closest('.trash-tile');
    if (tile) {
      const fn = tile.dataset.fn;
      if (state.trashSelected.has(fn)) state.trashSelected.delete(fn);
      else state.trashSelected.add(fn);
      tile.classList.toggle('selected', state.trashSelected.has(fn));
      const chk = tile.querySelector('.trash-check');
      if (chk) chk.textContent = state.trashSelected.has(fn) ? '✓' : '';
      updateTrashToolbar();
    }
  });
  $('btnTrashSelectAll').addEventListener('click', () => {
    const { items: pageItems } = getTrashPageItems();
    const allPageSel = pageItems.length > 0 && pageItems.every((it) => state.trashSelected.has(it.filename));
    for (const it of pageItems) {
      if (allPageSel) state.trashSelected.delete(it.filename);
      else state.trashSelected.add(it.filename);
    }
    renderTrashGrid();
  });
  $('btnTrashPrev').addEventListener('click', () => {
    if (state.trashPage > 1) {
      state.trashPage -= 1;
      renderTrashGrid();
    }
  });
  $('btnTrashNext').addEventListener('click', () => {
    const totalPages = Math.max(1, Math.ceil(state.trashModalItems.length / state.trashPageSize));
    if (state.trashPage < totalPages) {
      state.trashPage += 1;
      renderTrashGrid();
    }
  });
  $('trashPageNums').addEventListener('click', (e) => {
    const btn = e.target.closest('[data-trash-page]');
    if (!btn) return;
    state.trashPage = parseInt(btn.dataset.trashPage, 10) || 1;
    renderTrashGrid();
  });
  $('btnTrashRestoreSel').addEventListener('click', () => {
    restoreTrashFilenames(Array.from(state.trashSelected));
  });

  $('btnBatchMode').addEventListener('click', () => toggleBatchMode());
  $('btnBatchExit').addEventListener('click', () => toggleBatchMode(false));
  $('btnBatchClear').addEventListener('click', () => {
    state.selectedIds.clear();
    updateBatchBar();
    renderTimeline();
  });
  $('btnBatchDelete').addEventListener('click', batchDeleteSelected);

  // Drag-to-select (press & sweep across tiles) + Shift-range select in batch mode
  $('timelineRoot').addEventListener('mousedown', (e) => {
    if (!state.batchMode || e.button !== 0) return;
    if (e.target.closest('.tile-star')) return;
    const tile = e.target.closest('.media-tile');
    if (!tile) return;
    e.preventDefault();
    const id = tile.dataset.id;
    const shouldSelect = !state.selectedIds.has(id);
    state.dragAction = shouldSelect ? 'add' : 'remove';
    state.isDraggingSelect = true;
    state.dragMoved = true;
    if (e.shiftKey && state.lastSelectedId) {
      selectRangeInDOM(state.lastSelectedId, id, shouldSelect);
    } else {
      setTileSelected(tile, id, shouldSelect);
    }
    state.lastSelectedId = id;
  });

  $('timelineRoot').addEventListener('mouseover', (e) => {
    if (!state.batchMode || !state.isDraggingSelect) return;
    const tile = e.target.closest('.media-tile');
    if (!tile) return;
    setTileSelected(tile, tile.dataset.id, state.dragAction === 'add');
    state.lastSelectedId = tile.dataset.id;
  });

  window.addEventListener('mouseup', () => {
    if (state.isDraggingSelect) {
      state.isDraggingSelect = false;
      setTimeout(() => { state.dragMoved = false; }, 0);
    }
  });

  // Global Cmd+V / Ctrl+V image paste into the active/focused day card
  document.addEventListener('paste', async (e) => {
    const items = Array.from(e.clipboardData?.items || []);
    const imgItems = items.filter((it) => it.kind === 'file' && it.type.startsWith('image/'));
    if (!imgItems.length) return; // Let normal text paste work untouched!

    const card = e.target.closest?.('.day-card');
    const targetDate = card?.dataset?.date || state.activeDate;
    if (!targetDate) {
      showNoticeToast('请先点击任意一天的卡片，再按 ⌘+V 粘贴图片');
      return;
    }
    e.preventDefault();
    let added = 0;
    for (const it of imgItems) {
      const f = it.getAsFile();
      if (f && (await uploadPhotoToDay(targetDate, f, 'day'))) added++;
    }
    if (added > 0) showNoticeToast(`✅ 已粘贴 ${added} 张照片到 ${targetDate}`);
  });

async function persistDayOrder(date) {
  const dayObj = state.timeline.days.find((d) => d.date === date);
  if (!dayObj) return;
  try {
    await fetch('/api/reorder-day', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        date,
        day_ids: dayObj.day.map((x) => x.id),
        night_ids: dayObj.night.map((x) => x.id),
      }),
    });
  } catch (e) {}
}

function reorderWithinDay(date, srcId, targetId) {
  if (!srcId || !targetId || srcId === targetId) return;
  const dayObj = state.timeline.days.find((d) => d.date === date);
  if (!dayObj) return;

  // Locate and remove src item from either day or night
  let srcItem = null;
  let idx = dayObj.day.findIndex((x) => x.id === srcId);
  if (idx >= 0) {
    srcItem = dayObj.day.splice(idx, 1)[0];
  } else {
    idx = dayObj.night.findIndex((x) => x.id === srcId);
    if (idx >= 0) srcItem = dayObj.night.splice(idx, 1)[0];
  }
  if (!srcItem) return;

  // Insert right before targetId (in whichever bucket targetId lives in)
  let tIdx = dayObj.day.findIndex((x) => x.id === targetId);
  if (tIdx >= 0) {
    srcItem.period = 'day';
    dayObj.day.splice(tIdx, 0, srcItem);
  } else {
    tIdx = dayObj.night.findIndex((x) => x.id === targetId);
    if (tIdx >= 0) {
      srcItem.period = 'night';
      dayObj.night.splice(tIdx, 0, srcItem);
    } else {
      dayObj[srcItem.period].push(srcItem);
    }
  }

  renderTimeline();
  persistDayOrder(date);
  showNoticeToast(`已调整 ${date} 照片顺序`);
}

// Drag & drop: internal tile reordering + external Finder image upload onto any day card
  $('timelineRoot').addEventListener('dragstart', (e) => {
    if (state.batchMode) return;
    const tile = e.target.closest('.media-tile');
    if (!tile) return;
    state.draggingTile = { date: tile.dataset.date, id: tile.dataset.id };
    tile.classList.add('dragging-tile');
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', tile.dataset.id);
  });

  $('timelineRoot').addEventListener('dragend', () => {
    state.draggingTile = null;
    document.querySelectorAll('.dragging-tile, .drop-target-tile').forEach((el) => {
      el.classList.remove('dragging-tile', 'drop-target-tile');
    });
  });

  $('timelineRoot').addEventListener('dragover', (e) => {
    if (state.draggingTile) {
      const targetTile = e.target.closest('.media-tile');
      if (targetTile && targetTile.dataset.date === state.draggingTile.date && targetTile.dataset.id !== state.draggingTile.id) {
        e.preventDefault();
        e.dataTransfer.dropEffect = 'move';
        document.querySelectorAll('.drop-target-tile').forEach((el) => {
          if (el !== targetTile) el.classList.remove('drop-target-tile');
        });
        targetTile.classList.add('drop-target-tile');
      }
      return;
    }
    const card = e.target.closest('.day-card');
    if (!card) return;
    if (Array.from(e.dataTransfer?.types || []).includes('Files')) {
      e.preventDefault();
      card.classList.add('drag-over');
    }
  });
  $('timelineRoot').addEventListener('dragleave', (e) => {
    const tile = e.target.closest('.media-tile');
    if (tile) tile.classList.remove('drop-target-tile');
    const card = e.target.closest('.day-card');
    if (card) card.classList.remove('drag-over');
  });
  $('timelineRoot').addEventListener('drop', async (e) => {
    if (state.draggingTile) {
      const targetTile = e.target.closest('.media-tile');
      const src = state.draggingTile;
      state.draggingTile = null;
      document.querySelectorAll('.dragging-tile, .drop-target-tile').forEach((el) => {
        el.classList.remove('dragging-tile', 'drop-target-tile');
      });
      if (targetTile && targetTile.dataset.date === src.date && targetTile.dataset.id !== src.id) {
        e.preventDefault();
        reorderWithinDay(src.date, src.id, targetTile.dataset.id);
      }
      return;
    }
    const card = e.target.closest('.day-card');
    if (!card) return;
    card.classList.remove('drag-over');
    const files = Array.from(e.dataTransfer?.files || []).filter((f) => f.type.startsWith('image/'));
    if (!files.length) return;
    e.preventDefault();
    const date = card.dataset.date;
    let added = 0;
    for (const f of files) {
      if (await uploadPhotoToDay(date, f, 'day')) added++;
    }
    if (added > 0) showNoticeToast(`✅ 已拖入 ${added} 张照片到 ${date}`);
  });

  // Track active day card for Cmd+V paste
  $('timelineRoot').addEventListener('click', (e) => {
    const card = e.target.closest('.day-card');
    if (card) {
      state.activeDate = card.dataset.date;
      document.querySelectorAll('.day-card.active-paste-target').forEach((c) => c.classList.remove('active-paste-target'));
      card.classList.add('active-paste-target');
    }
    const addPhotoBtn = e.target.closest('.btn-add-photo');
    if (addPhotoBtn) {
      e.stopPropagation();
      triggerFilePickerForDay(addPhotoBtn.dataset.date);
      return;
    }
    const pastePhotoBtn = e.target.closest('.btn-paste-photo');
    if (pastePhotoBtn) {
      e.stopPropagation();
      pasteImageFromClipboardButton(pastePhotoBtn.dataset.date);
      return;
    }
    const locPickBtn = e.target.closest('.loc-pick-chip');
    if (locPickBtn) {
      const date = locPickBtn.dataset.locDate;
      const val = locPickBtn.dataset.locVal;
      const dj = getDayJournal(date);
      const list = parseLocationList(dj.location);
      const idx = list.indexOf(val);
      if (idx >= 0) list.splice(idx, 1);
      else list.push(val);
      dj.location = joinLocationList(list);
      const activeSet = new Set(list);
      const inp = document.querySelector(`.journal-loc-input[data-date="${date}"]`);
      if (inp) inp.value = dj.location;
      const card = locPickBtn.closest('.day-card');
      if (card) {
        card.classList.toggle('has-journal', !!(dj.location || dj.title || dj.text));
        card.querySelectorAll('.loc-pick-chip').forEach((c) => {
          c.classList.toggle('active', activeSet.has(c.dataset.locVal));
        });
      }
      saveDayNow(date);
      return;
    }
    const openTrashBtn = e.target.closest('.btn-open-trash');
    if (openTrashBtn) {
      e.stopPropagation();
      openDayTrashModal(openTrashBtn.dataset.date);
      return;
    }
    const insLinkBtn = e.target.closest('.btn-insert-link');
    if (insLinkBtn) {
      const date = insLinkBtn.dataset.date;
      const ta = document.querySelector(`.journal-textarea[data-date="${date}"]`);
      if (!ta) return;
      const start = ta.selectionStart ?? ta.value.length;
      const end = ta.selectionEnd ?? ta.value.length;
      const selected = ta.value.slice(start, end).trim();
      const rawUrl = window.prompt('请输入链接地址 (URL)：', 'https://');
      if (!rawUrl || rawUrl.trim() === 'https://' || !rawUrl.trim()) return;
      const url = normalizeUrl(rawUrl);
      const label = window.prompt('请输入链接显示文字：', selected || '相关链接');
      if (label === null) return;
      const mdLink = `[${(label.trim() || url)}](${url})`;
      ta.value = ta.value.slice(0, start) + mdLink + ta.value.slice(end);
      ta.focus();
      const caret = start + mdLink.length;
      ta.setSelectionRange(caret, caret);
      ta.dispatchEvent(new Event('input', { bubbles: true }));
      saveDayNow(date);
      return;
    }
    const toggleMdBtn = e.target.closest('.btn-toggle-md');
    if (toggleMdBtn) {
      const date = toggleMdBtn.dataset.date;
      const ta = document.querySelector(`.journal-textarea[data-date="${date}"]`);
      const pv = document.querySelector(`.journal-md-preview[data-date="${date}"]`);
      if (!ta || !pv) return;
      const showingPreview = !pv.classList.contains('hidden');
      if (showingPreview) {
        pv.classList.add('hidden');
        ta.classList.remove('hidden');
        toggleMdBtn.classList.remove('active');
        toggleMdBtn.textContent = '👁 预览';
      } else {
        pv.innerHTML = renderMarkdownHtml(ta.value);
        ta.classList.add('hidden');
        pv.classList.remove('hidden');
        toggleMdBtn.classList.add('active');
        toggleMdBtn.textContent = '✏️ 编辑';
      }
      return;
    }
    const selSlotBtn = e.target.closest('[data-select-slot]');
    if (selSlotBtn) {
      const [date, period] = selSlotBtn.dataset.selectSlot.split('|');
      const d = state.timeline.days.find((x) => x.date === date);
      if (d) toggleSelectItems((d[period] || []).map((x) => x.id));
      return;
    }
    const selDayBtn = e.target.closest('[data-select-day]');
    if (selDayBtn) {
      const date = selDayBtn.dataset.selectDay;
      const d = state.timeline.days.find((x) => x.date === date);
      if (d) toggleSelectItems([...d.day, ...d.night].map((x) => x.id));
      return;
    }
    const delBtn = e.target.closest('.tile-delete');
    if (delBtn) {
      e.stopPropagation();
      deletePhoto(delBtn.dataset.date, delBtn.dataset.id, false);
      return;
    }
    const starBtn = e.target.closest('.tile-star');
    if (starBtn) {
      e.stopPropagation();
      toggleStar(starBtn.dataset.date, starBtn.dataset.id);
      return;
    }
    const expBtn = e.target.closest('.expand-btn');
    if (expBtn) {
      const k = expBtn.dataset.slot;
      if (state.expandedSlots.has(k)) state.expandedSlots.delete(k);
      else state.expandedSlots.add(k);
      renderTimeline();
      return;
    }
    const tile = e.target.closest('.media-tile');
    if (tile) {
      if (state.batchMode) {
        if (!state.dragMoved) {
          toggleSelectTile(tile, tile.dataset.id);
          state.lastSelectedId = tile.dataset.id;
        }
      } else {
        openLightbox(tile.dataset.date, tile.dataset.period, tile.dataset.id);
      }
    }
  });

  $('timelineRoot').addEventListener('input', (e) => {
    if (e.target.classList.contains('journal-loc-input')) {
      const date = e.target.dataset.date;
      const val = e.target.value;
      getDayJournal(date).location = val;
      const activeSet = new Set(parseLocationList(val));
      e.target.closest('.day-card').classList.add('has-journal');
      e.target.closest('.day-card').querySelectorAll('.loc-pick-chip').forEach((c) => {
        c.classList.toggle('active', activeSet.has(c.dataset.locVal));
      });
      scheduleDaySave(date);
    } else if (e.target.classList.contains('journal-title-input')) {
      const date = e.target.dataset.date;
      getDayJournal(date).title = e.target.value;
      e.target.closest('.day-card').classList.add('has-journal');
      scheduleDaySave(date);
      updateGlobalStats();
    } else if (e.target.classList.contains('journal-textarea')) {
      const date = e.target.dataset.date;
      const val = e.target.value;
      getDayJournal(date).text = val;
      e.target.closest('.day-card').classList.toggle('has-journal', !!val.trim());
      autoResizeTextarea(e.target);
      const cc = document.querySelector(`.day-char-count[data-date="${date}"]`);
      if (cc) cc.textContent = `${val.length} 字`;
      const lb = document.querySelector(`.journal-links-bar[data-date="${date}"]`);
      if (lb) lb.innerHTML = renderLinksBarHtml(val);
      const pv = document.querySelector(`.journal-md-preview[data-date="${date}"]`);
      if (pv) pv.innerHTML = renderMarkdownHtml(val);
      scheduleDaySave(date);
      updateGlobalStats();
    }
  });

  // Immediate save when leaving an input/textarea
  $('timelineRoot').addEventListener('focusout', (e) => {
    if (e.target.classList.contains('journal-loc-input') || e.target.classList.contains('journal-title-input') || e.target.classList.contains('journal-textarea')) {
      const date = e.target.dataset.date;
      if (state.dirtyDays.has(date)) saveDayNow(date);
    }
  });

  // Modals close
  document.addEventListener('click', (e) => {
    const closeId = e.target.dataset?.close;
    if (closeId) {
      $(closeId).classList.add('hidden');
      if (closeId === 'lightbox') $('lightboxMedia').innerHTML = '';
    }
  });

  // Lightbox nav
  $('lbPrev').addEventListener('click', () => {
    if (!state.lightboxList.length) return;
    state.lightboxIdx = (state.lightboxIdx - 1 + state.lightboxList.length) % state.lightboxList.length;
    renderLightbox();
  });
  $('lbNext').addEventListener('click', () => {
    if (!state.lightboxList.length) return;
    state.lightboxIdx = (state.lightboxIdx + 1) % state.lightboxList.length;
    renderLightbox();
  });
  $('lbSetLocBtn').addEventListener('click', () => {
    const it = state.lightboxList[state.lightboxIdx];
    if (!it || !it.apple_location) return;
    const dj = getDayJournal(it.date);
    const list = parseLocationList(dj.location);
    const idx = list.indexOf(it.apple_location);
    let msg = '';
    if (idx >= 0) {
      list.splice(idx, 1);
      msg = `已从 ${it.date} 地点中移除「${it.apple_location}」`;
    } else {
      list.push(it.apple_location);
      msg = `📍 已将「${it.apple_location}」加入 ${it.date} 的地点`;
    }
    dj.location = joinLocationList(list);
    saveDayNow(it.date);
    renderTimeline();
    renderLightbox();
    showNoticeToast(msg);
  });
  $('lbMosaicBtn').addEventListener('click', () => {
    const it = state.lightboxList[state.lightboxIdx];
    if (!it) return;
    openMosaicModal(it);
  });
  $('mosaicToolTabs').addEventListener('click', (e) => {
    const b = e.target.closest('.seg-btn');
    if (!b) return;
    $('mosaicToolTabs').querySelectorAll('.seg-btn').forEach((x) => x.classList.remove('active'));
    b.classList.add('active');
    state.mosaicTool = b.dataset.tool;
  });
  $('mosaicStyleTabs').addEventListener('click', (e) => {
    const b = e.target.closest('.seg-btn');
    if (!b) return;
    $('mosaicStyleTabs').querySelectorAll('.seg-btn').forEach((x) => x.classList.remove('active'));
    b.classList.add('active');
    state.mosaicStyle = b.dataset.style;
  });
  $('mosaicSizeTabs').addEventListener('click', (e) => {
    const b = e.target.closest('.seg-btn');
    if (!b) return;
    $('mosaicSizeTabs').querySelectorAll('.seg-btn').forEach((x) => x.classList.remove('active'));
    b.classList.add('active');
    state.mosaicSize = b.dataset.size;
    if (state.mosaicOrigImg) buildMosaicEffectLayers(state.mosaicOrigImg);
  });
  $('btnMosaicUndo').addEventListener('click', () => {
    const prev = state.mosaicHistory.pop();
    if (!prev) return;
    const c = $('mosaicCanvas');
    c.getContext('2d').drawImage(prev, 0, 0);
    $('btnMosaicUndo').disabled = state.mosaicHistory.length === 0;
  });
  $('btnMosaicReset').addEventListener('click', () => {
    if (!state.mosaicOrigImg) return;
    pushMosaicHistory();
    const c = $('mosaicCanvas');
    c.getContext('2d').drawImage(state.mosaicOrigImg, 0, 0);
  });
  $('mosaicCanvas').addEventListener('mousedown', (e) => {
    if (!state.mosaicOrigImg || e.button !== 0) return;
    e.preventDefault();
    pushMosaicHistory();
    state.mosaicDrawing = true;
    const pt = getMosaicCanvasCoords(e);
    if (state.mosaicTool === 'brush') {
      paintMosaicCircle(pt.x, pt.y);
    } else {
      state.mosaicRectStart = pt;
      const box = $('mosaicRectPreview');
      box.style.left = `${pt.cssX}px`;
      box.style.top = `${pt.cssY}px`;
      box.style.width = '0px';
      box.style.height = '0px';
      box.classList.remove('hidden');
    }
  });
  window.addEventListener('mousemove', (e) => {
    if (!state.mosaicDrawing) return;
    const pt = getMosaicCanvasCoords(e);
    if (state.mosaicTool === 'brush') {
      paintMosaicCircle(pt.x, pt.y);
    } else if (state.mosaicRectStart) {
      const s = state.mosaicRectStart;
      const box = $('mosaicRectPreview');
      box.style.left = `${Math.min(s.cssX, pt.cssX)}px`;
      box.style.top = `${Math.min(s.cssY, pt.cssY)}px`;
      box.style.width = `${Math.abs(pt.cssX - s.cssX)}px`;
      box.style.height = `${Math.abs(pt.cssY - s.cssY)}px`;
    }
  });
  window.addEventListener('mouseup', (e) => {
    if (!state.mosaicDrawing) return;
    state.mosaicDrawing = false;
    if (state.mosaicTool === 'rect' && state.mosaicRectStart) {
      const pt = getMosaicCanvasCoords(e);
      paintMosaicRect(state.mosaicRectStart.x, state.mosaicRectStart.y, pt.x, pt.y);
      state.mosaicRectStart = null;
      $('mosaicRectPreview').classList.add('hidden');
    }
  });
  $('btnMosaicSave').addEventListener('click', saveMosaicPhoto);

  $('lbRotateBtn').addEventListener('click', () => {
    const it = state.lightboxList[state.lightboxIdx];
    if (!it) return;
    openCropModal(it, 90);
  });
  $('lbCropBtn').addEventListener('click', () => {
    const it = state.lightboxList[state.lightboxIdx];
    if (!it) return;
    openCropModal(it, 0);
  });
  $('btnRotateLeft').addEventListener('click', () => {
    state.cropAngle = (state.cropAngle - 90 + 360) % 360;
    renderRotatedCropPreview(true);
  });
  $('btnRotateRight').addEventListener('click', () => {
    state.cropAngle = (state.cropAngle + 90) % 360;
    renderRotatedCropPreview(true);
  });
  $('btnCropFull').addEventListener('click', () => {
    const img = $('cropImg');
    if (!img.clientWidth) return;
    state.cropRatio = null;
    $('cropRatioTabs').querySelectorAll('.seg-btn').forEach((b) => {
      b.classList.toggle('active', b.dataset.ratio === 'free');
    });
    state.cropRect = { x: 0, y: 0, w: img.clientWidth, h: img.clientHeight };
    applyCropBoxUI();
  });
  $('cropRatioTabs').addEventListener('click', (e) => {
    const btn = e.target.closest('.seg-btn');
    if (!btn) return;
    $('cropRatioTabs').querySelectorAll('.seg-btn').forEach((b) => b.classList.remove('active'));
    btn.classList.add('active');
    state.cropRatio = btn.dataset.ratio === 'free' ? null : parseFloat(btn.dataset.ratio);
    resetCropBoxForRatio(state.cropRatio);
  });
  $('cropBox').addEventListener('mousedown', (e) => {
    e.preventDefault();
    const handle = e.target.dataset?.handle || 'move';
    state.cropDrag = {
      type: handle,
      startX: e.clientX,
      startY: e.clientY,
      orig: { ...state.cropRect },
    };
  });
  window.addEventListener('mousemove', (e) => {
    if (!state.cropDrag) return;
    const img = $('cropImg');
    const iw = img.clientWidth;
    const ih = img.clientHeight;
    const dx = e.clientX - state.cropDrag.startX;
    const dy = e.clientY - state.cropDrag.startY;
    const o = state.cropDrag.orig;
    const MIN = 40;
    let { x, y, w, h } = o;

    if (state.cropDrag.type === 'move') {
      x = Math.max(0, Math.min(iw - w, o.x + dx));
      y = Math.max(0, Math.min(ih - h, o.y + dy));
    } else {
      const t = state.cropDrag.type;
      if (t.includes('e')) w = Math.max(MIN, Math.min(iw - o.x, o.w + dx));
      if (t.includes('s')) h = Math.max(MIN, Math.min(ih - o.y, o.h + dy));
      if (t.includes('w')) {
        const nx = Math.max(0, Math.min(o.x + o.w - MIN, o.x + dx));
        w = o.x + o.w - nx;
        x = nx;
      }
      if (t.includes('n')) {
        const ny = Math.max(0, Math.min(o.y + o.h - MIN, o.y + dy));
        h = o.y + o.h - ny;
        y = ny;
      }
      if (state.cropRatio) {
        h = w / state.cropRatio;
        if (y + h > ih) {
          h = ih - y;
          w = h * state.cropRatio;
        }
        if (x + w > iw) {
          w = iw - x;
          h = w / state.cropRatio;
        }
      }
    }
    state.cropRect = { x: Math.round(x), y: Math.round(y), w: Math.round(w), h: Math.round(h) };
    applyCropBoxUI();
  });
  window.addEventListener('mouseup', () => { state.cropDrag = null; });
  $('btnCropSaveCopy').addEventListener('click', saveCroppedPhoto);

  $('lbStarBtn').addEventListener('click', () => {
    const it = state.lightboxList[state.lightboxIdx];
    if (!it) return;
    toggleStar(it.date, it.id);
    renderLightbox();
  });
  $('lbDeleteBtn').addEventListener('click', () => {
    const it = state.lightboxList[state.lightboxIdx];
    if (!it) return;
    deletePhoto(it.date, it.id, true);
  });
  $('undoToastBtn').addEventListener('click', undoLastDelete);
  document.addEventListener('keydown', (e) => {
    if (!$('lightbox').classList.contains('hidden')) {
      if (e.key === 'Escape') { $('lightbox').classList.add('hidden'); $('lightboxMedia').innerHTML = ''; }
      if (e.key === 'ArrowLeft') $('lbPrev').click();
      if (e.key === 'ArrowRight') $('lbNext').click();
    }
  });

  // Poster modal
  $('btnPoster').addEventListener('click', () => $('posterModal').classList.remove('hidden'));
  $('btnRenderPoster').addEventListener('click', renderPoster);
  $('btnDownloadPoster').addEventListener('click', () => {
    const a = document.createElement('a');
    a.href = $('posterCanvas').toDataURL('image/png');
    a.download = `2026_年度总结长图_${new Date().toISOString().slice(0, 10)}.png`;
    a.click();
  });

  // Video modal
  $('btnVideo').addEventListener('click', () => $('videoModal').classList.remove('hidden'));
  $('btnStartVideo').addEventListener('click', startVideoExport);
  $('videoBgmUpload').addEventListener('change', async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const res = await fetch(`/api/upload-bgm?filename=${encodeURIComponent(file.name)}`, {
      method: 'POST',
      body: await file.arrayBuffer(),
    });
    const data = await res.json();
    if (data.ok) {
      const sel = $('videoBgm');
      const opt = document.createElement('option');
      opt.value = data.path;
      opt.textContent = data.name;
      sel.appendChild(opt);
      sel.value = data.path;
    }
  });
}

init();
