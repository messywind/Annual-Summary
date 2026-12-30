import type {
  AppConfig,
  BgmItem,
  DayJournal,
  JournalData,
  JournalMeta,
  MediaItem,
  TimelineData,
  TimelineDay,
  TrashItem,
  VideoJob,
} from '../types';

export function thumbUrl(item: Pick<MediaItem, 'id' | 'v'>, size = 480): string {
  return `/api/thumb/${item.id}?size=${size}${item.v ? `&v=${item.v}` : ''}`;
}

export function mediaUrl(itemId: string): string {
  return `/api/media/${itemId}`;
}

export function trashThumbUrl(filename: string, size = 480): string {
  return `/api/trash/thumb/${encodeURIComponent(filename)}?size=${size}`;
}

export async function fetchInitialData(): Promise<{
  config: AppConfig;
  timeline: TimelineData;
  journal: JournalData;
  bgmList: BgmItem[];
  trashCounts: Record<string, number>;
}> {
  const [cfgRes, tlRes, jRes, bgmRes, trRes] = await Promise.all([
    fetch('/api/config'),
    fetch('/api/timeline'),
    fetch('/api/journal'),
    fetch('/api/bgm-list'),
    fetch('/api/trash/counts'),
  ]);
  const [config, timeline, journal, bgmData, trData] = await Promise.all([
    cfgRes.json(),
    tlRes.json(),
    jRes.json(),
    bgmRes.json(),
    trRes.json(),
  ]);
  return {
    config,
    timeline,
    journal: {
      meta: journal?.meta || {},
      days: journal?.days || {},
    },
    bgmList: bgmData?.items || [],
    trashCounts: trData?.counts || {},
  };
}

export async function fetchTimeline(): Promise<TimelineData> {
  const res = await fetch('/api/timeline');
  return res.json();
}

export async function fetchTrashCounts(): Promise<Record<string, number>> {
  const res = await fetch('/api/trash/counts');
  const data = await res.json();
  return data?.counts || {};
}

export async function fetchTrashForDay(date: string): Promise<TrashItem[]> {
  const res = await fetch(`/api/trash/day?date=${encodeURIComponent(date)}`);
  const data = await res.json();
  return data?.items || [];
}

export async function saveJournalDay(
  date: string,
  dj: DayJournal,
): Promise<{ ok: boolean; saved_at?: string }> {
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
      hidden: !!dj.hidden,
    }),
  });
  return res.json();
}

export async function saveJournalMeta(
  meta: JournalMeta,
): Promise<{ ok: boolean; saved_at?: string }> {
  const res = await fetch('/api/journal/meta', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    keepalive: true,
    body: JSON.stringify(meta || {}),
  });
  return res.json();
}

export function beaconJournalMeta(meta: JournalMeta): void {
  const blob = new Blob([JSON.stringify(meta || {})], { type: 'application/json' });
  navigator.sendBeacon('/api/journal/meta', blob);
}

export function beaconJournalDay(date: string, dj: DayJournal): void {
  const payload = JSON.stringify({
    date,
    title: dj.title || '',
    text: dj.text || '',
    starred: dj.starred || [],
    location: dj.location || '',
    hidden: !!dj.hidden,
  });
  const blob = new Blob([payload], { type: 'application/json' });
  navigator.sendBeacon('/api/journal/day', blob);
}

export async function uploadPhotoToDayApi(
  date: string,
  file: File,
  period: 'day' | 'night' = 'day',
): Promise<{ ok: boolean; item?: MediaItem; error?: string }> {
  const filename = file.name || `paste_${Date.now()}.png`;
  const url = `/api/add-photo?date=${encodeURIComponent(date)}&period=${encodeURIComponent(period)}&filename=${encodeURIComponent(filename)}`;
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': file.type || 'image/png' },
    body: await file.arrayBuffer(),
  });
  return res.json();
}

export async function deletePhotoApi(id: string): Promise<{ ok: boolean; error?: string }> {
  const res = await fetch('/api/delete-photo', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ id }),
  });
  return res.json();
}

export async function deletePhotosBatchApi(ids: string[]): Promise<{
  ok: boolean;
  deleted_ids?: string[];
  batch_id?: string;
  count?: number;
  error?: string;
}> {
  const res = await fetch('/api/delete-photos-batch', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ ids }),
  });
  return res.json();
}

export async function restorePhotoApi(id: string): Promise<{ ok: boolean }> {
  const res = await fetch('/api/restore-photo', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ id }),
  });
  return res.json();
}

export async function restorePhotosBatchApi(batchId: string): Promise<{ ok: boolean }> {
  const res = await fetch('/api/restore-photos-batch', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ batch_id: batchId }),
  });
  return res.json();
}

export async function restoreTrashApi(
  filenames: string[],
): Promise<{ ok: boolean; count?: number; error?: string }> {
  const res = await fetch('/api/trash/restore', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ filenames }),
  });
  return res.json();
}

export async function addCustomDayApi(
  date: string,
  title: string,
): Promise<{ ok: boolean; existed?: boolean; day?: TimelineDay; error?: string }> {
  const res = await fetch('/api/add-day', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ date, title }),
  });
  return res.json();
}

export async function deleteDayApi(
  date: string,
): Promise<{ ok: boolean; date?: string; error?: string }> {
  const res = await fetch('/api/delete-day', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ date }),
  });
  return res.json();
}

export async function reorderDayApi(
  date: string,
  dayIds: string[],
  nightIds: string[],
): Promise<void> {
  await fetch('/api/reorder-day', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ date, day_ids: dayIds, night_ids: nightIds }),
  });
}

export async function saveEditedPhotoApi(
  itemId: string,
  blob: Blob,
  mode?: 'copy',
): Promise<{ ok: boolean; item?: MediaItem; error?: string }> {
  const qs = mode ? `?id=${encodeURIComponent(itemId)}&mode=${mode}` : `?id=${encodeURIComponent(itemId)}`;
  const res = await fetch(`/api/crop-photo${qs}`, {
    method: 'POST',
    headers: { 'Content-Type': 'image/jpeg' },
    body: await blob.arrayBuffer(),
  });
  return res.json();
}

export async function uploadBgmApi(
  file: File,
): Promise<{ ok: boolean; path?: string; name?: string; error?: string }> {
  const res = await fetch(`/api/upload-bgm?filename=${encodeURIComponent(file.name)}`, {
    method: 'POST',
    body: await file.arrayBuffer(),
  });
  return res.json();
}

export async function startVideoExportApi(payload: {
  scope: string;
  aspect: string;
  max_per_slide: number;
  title: string;
  subtitle: string;
  outro_title: string;
  outro_subtitle: string;
  outro_stats: string;
  bgm_path?: string;
  preview_mode?: boolean;
}): Promise<{
  ok: boolean;
  job_id?: string;
  summary?: { days?: number; photos?: number; slides?: number; bpm?: number; preview?: boolean };
  error?: string;
}> {
  const res = await fetch('/api/export-video', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  return res.json();
}

export async function pollVideoJobApi(jobId: string): Promise<VideoJob> {
  const res = await fetch(`/api/export-video/${encodeURIComponent(jobId)}`);
  return res.json();
}
