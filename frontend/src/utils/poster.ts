import { thumbUrl } from '../api/client';
import type {
  JournalData,
  MediaItem,
  PosterScope,
  PosterTheme,
  TimelineData,
  TimelineDay,
} from '../types';
import { getPhotoLocationsForDay, parseLocationList } from './locations';
import { stripMarkdownForMedia } from './markdown';

export interface CuratedEntry {
  date: string;
  weekday: string;
  top_tags?: string[];
  location: string;
  day_title: string;
  summary: string;
  items: MediaItem[];
}

export function collectCuratedEntries(
  timeline: TimelineData | null,
  journal: JournalData,
  scope: PosterScope,
  maxDays = 999,
): CuratedEntry[] {
  const days = (timeline?.days || []).filter((d) => !journal.days[d.date]?.hidden);
  let picked: TimelineDay[] = [];

  if (scope === 'auto_year') {
    const byMonth: Record<number, TimelineDay[]> = {};
    for (const d of days) {
      if (!byMonth[d.month]) byMonth[d.month] = [];
      byMonth[d.month].push(d);
    }
    for (let m = 1; m <= 12; m++) {
      const arr = [...(byMonth[m] || [])];
      arr.sort((a, b) => {
        const ja = journal.days[a.date];
        const jb = journal.days[b.date];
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
      const dj = journal.days[d.date];
      const hasJ = !!(dj && ((dj.text && dj.text.trim()) || (dj.title && dj.title.trim())));
      const hasS = !!(dj && dj.starred && dj.starred.length > 0);
      if (scope === 'journaled') return hasJ;
      return hasJ || hasS;
    });
  }

  return picked.map((d) => {
    const dj = journal.days[d.date] || { title: '', text: '', starred: [], location: '' };
    const allItems = [...d.day, ...d.night];
    let chosen: MediaItem[] = [];
    if (dj.starred && dj.starred.length) {
      chosen = dj.starred
        .map((id) => allItems.find((x) => x.id === id))
        .filter((x): x is MediaItem => Boolean(x));
    }
    if (!chosen.length) {
      const photos = allItems.filter((x) => x.kind === 'photo' && !(x.tags || []).includes('截屏'));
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
      day_title: dj.title || d.top_tags?.slice(0, 2).join(' · ') || '',
      summary: dj.text || '',
      items: chosen.slice(0, 3),
    };
  });
}

function loadImage(url: string): Promise<HTMLImageElement | null> {
  return new Promise((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => resolve(img);
    img.onerror = () => resolve(null);
    img.src = url;
  });
}

function wrapLines(ctx: CanvasRenderingContext2D, text: string, maxW: number): string[] {
  if (!text) return [];
  const paragraphs = text.split('\n');
  const lines: string[] = [];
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

function drawRoundedImage(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
): void {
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

const POSTER_THEMES: Record<
  PosterTheme,
  { bg: string; card: string; ink: string; muted: string; accent: string; border: string }
> = {
  warm: {
    bg: '#f7f3eb',
    card: '#ffffff',
    ink: '#1f1b18',
    muted: '#78716c',
    accent: '#c58325',
    border: '#e8e0d2',
  },
  dark: {
    bg: '#121216',
    card: '#1c1c22',
    ink: '#f5f2eb',
    muted: '#a19d96',
    accent: '#e5b567',
    border: '#2e2e38',
  },
  clean: {
    bg: '#ffffff',
    card: '#fafafa',
    ink: '#18181b',
    muted: '#71717a',
    accent: '#18181b',
    border: '#e4e4e7',
  },
};

export async function renderPosterToCanvas(options: {
  canvas: HTMLCanvasElement;
  timeline: TimelineData | null;
  journal: JournalData;
  year: number;
  scope: PosterScope;
  theme: PosterTheme;
  title: string;
  subtitle: string;
  footer: string;
  onProgress?: (msg: string) => void;
}): Promise<{ width: number; height: number; entriesCount: number } | null> {
  const { canvas, timeline, journal, year, scope, theme, title, subtitle, footer, onProgress } =
    options;
  const entries = collectCuratedEntries(timeline, journal, scope, 18);
  if (!entries.length) {
    return null;
  }

  onProgress?.(`正在加载 ${entries.length} 天的精选高清图片并排版…`);

  const loadedEntries = await Promise.all(
    entries.map(async (entry) => {
      const imgs = (
        await Promise.all(entry.items.map((it) => loadImage(thumbUrl(it, 1400))))
      ).filter((img): img is HTMLImageElement => Boolean(img));
      return { ...entry, loadedImgs: imgs };
    }),
  );

  const T = POSTER_THEMES[theme] || POSTER_THEMES.warm;
  const W = 1200;
  const PAD = 64;
  const CARD_W = W - PAD * 2;
  const INNER_W = CARD_W - 64;

  const tmpCanvas = document.createElement('canvas');
  const mctx = tmpCanvas.getContext('2d')!;
  mctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';

  const headerH = 340;
  const footerH = 180;
  let totalH = headerH;
  const layouts = loadedEntries.map((e) => {
    const imgCount = e.loadedImgs.length;
    const imgH = imgCount === 0 ? 0 : imgCount === 1 ? 520 : 340;
    const locs = parseLocationList(e.location);
    let locRows = 0;
    if (locs.length) {
      mctx.font = '600 24px "PingFang SC", -apple-system, sans-serif';
      let curX = 0;
      locRows = 1;
      for (const loc of locs) {
        const bw = Math.min(INNER_W, mctx.measureText(`✦ ${loc}`).width + 30);
        if (curX > 0 && curX + bw > INNER_W) {
          locRows += 1;
          curX = bw + 12;
        } else {
          curX += bw + 12;
        }
      }
    }
    const locBlockH = locRows ? locRows * 46 + 10 : 0;
    mctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';
    const lines = wrapLines(mctx, stripMarkdownForMedia(e.summary), INNER_W);
    const textH = lines.length ? lines.length * 40 + 24 : 0;
    const cardH = 96 + locBlockH + imgH + (imgH ? 24 : 0) + textH + 28;
    const y = totalH;
    totalH += cardH + 34;
    return { y, cardH, imgH, lines, locs, locBlockH };
  });
  totalH += footerH;

  canvas.width = W;
  canvas.height = totalH;
  const ctx = canvas.getContext('2d')!;

  ctx.fillStyle = T.bg;
  ctx.fillRect(0, 0, W, totalH);

  ctx.fillStyle = T.accent;
  ctx.fillRect(PAD, 68, 72, 6);
  ctx.fillStyle = T.ink;
  ctx.font = '700 62px "PingFang SC", -apple-system, sans-serif';
  ctx.fillText(title || `我的 ${year} 年度总结`, PAD, 152);
  ctx.fillStyle = T.muted;
  ctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';
  ctx.fillText(subtitle, PAD, 204);

  const st = timeline?.stats;
  const placesStr = (st?.places || []).slice(0, 8).join(' · ');
  ctx.fillStyle = T.accent;
  ctx.font = '600 22px "PingFang SC", -apple-system, sans-serif';
  ctx.fillText(
    `${year} 影像足迹：${st?.total_days || 0} 天 · ${st?.total_items || 0} 项影像${placesStr ? ` · ${placesStr}` : ''}`,
    PAD,
    260,
  );

  loadedEntries.forEach((e, i) => {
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

    const dateStr = `${e.date.replace(/-/g, '.')}  ${e.weekday}`;
    ctx.fillStyle = T.accent;
    ctx.font = '700 30px "PingFang SC", -apple-system, sans-serif';
    ctx.fillText(dateStr, cx, cy);

    if (e.day_title) {
      ctx.fillStyle = T.ink;
      ctx.font = '700 30px "PingFang SC", -apple-system, sans-serif';
      const dateW = ctx.measureText(`${dateStr}   `).width;
      ctx.fillText(e.day_title, cx + dateW, cy);
    }

    if (L.locs.length) {
      cy += 22;
      ctx.font = '600 24px "PingFang SC", -apple-system, sans-serif';
      let lx = cx;
      const pillH = 38;
      for (const loc of L.locs) {
        const label = `✦ ${loc}`;
        const bw = Math.min(INNER_W, ctx.measureText(label).width + 30);
        if (lx > cx && lx - cx + bw > INNER_W) {
          lx = cx;
          cy += pillH + 8;
        }
        ctx.save();
        ctx.fillStyle = theme === 'dark' ? 'rgba(229, 181, 103, 0.14)' : 'rgba(197, 131, 37, 0.10)';
        ctx.strokeStyle = theme === 'dark' ? 'rgba(229, 181, 103, 0.45)' : 'rgba(197, 131, 37, 0.38)';
        ctx.lineWidth = 1.5;
        ctx.beginPath();
        ctx.roundRect(lx, cy, bw, pillH, 10);
        ctx.fill();
        ctx.stroke();
        ctx.restore();

        ctx.fillStyle = T.accent;
        ctx.fillText(label, lx + 15, cy + 27);
        lx += bw + 12;
      }
      cy += pillH + 22;
    } else {
      cy += 34;
    }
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

    if (L.lines.length) {
      ctx.fillStyle = T.ink;
      ctx.font = '400 26px "PingFang SC", -apple-system, sans-serif';
      for (const line of L.lines) {
        cy += 38;
        ctx.fillText(line, cx, cy);
      }
    }
  });

  const fy = totalH - 86;
  ctx.fillStyle = T.muted;
  ctx.font = '500 24px "PingFang SC", -apple-system, sans-serif';
  ctx.textAlign = 'center';
  ctx.fillText(footer || `${year} · 感谢这一年的每一刻`, W / 2, fy);
  ctx.textAlign = 'left';

  return { width: W, height: totalH, entriesCount: loadedEntries.length };
}
