import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  addCustomDayApi,
  beaconJournalDay,
  beaconJournalMeta,
  deleteDayApi,
  deletePhotoApi,
  deletePhotosBatchApi,
  fetchInitialData,
  fetchTimeline,
  fetchTrashCounts,
  reorderDayApi,
  restorePhotoApi,
  restorePhotosBatchApi,
  saveJournalDay,
  saveJournalMeta,
  uploadPhotoToDayApi,
} from './api/client';
import { BatchBar } from './components/BatchBar';
import { PlacesBar } from './components/PlacesBar';
import { Timeline } from './components/Timeline';
import { Toast } from './components/Toast';
import { TopBar } from './components/TopBar';
import { AddDayModal } from './components/modals/AddDayModal';
import { CropModal } from './components/modals/CropModal';
import { LightboxModal } from './components/modals/LightboxModal';
import { MosaicModal } from './components/modals/MosaicModal';
import { PosterModal } from './components/modals/PosterModal';
import { TrashModal } from './components/modals/TrashModal';
import { VideoModal } from './components/modals/VideoModal';
import type {
  AppConfig,
  DayJournal,
  FilterMode,
  JournalData,
  MediaItem,
  SaveStatus,
  TimelineData,
  ToastState,
} from './types';
import { joinLocationList, parseLocationList } from './utils/locations';

const EMPTY_DAY_JOURNAL: DayJournal = { title: '', text: '', starred: [], location: '' };

export function App() {
  const [loading, setLoading] = useState(true);
  const [config, setConfig] = useState<AppConfig>({
    year: 2026,
    title: '我的年度总结',
    subtitle: '',
    footer: '',
  });
  const [timeline, setTimeline] = useState<TimelineData | null>(null);
  const [journal, setJournal] = useState<JournalData>({ meta: {}, days: {} });
  const [trashCounts, setTrashCounts] = useState<Record<string, number>>({});

  // Filters & view state
  const [filter, setFilter] = useState<FilterMode>('all');
  const [search, setSearch] = useState('');
  const [sortAsc, setSortAsc] = useState(true);
  const [expandedSlots, setExpandedSlots] = useState<Set<string>>(() => new Set());
  const [activeDate, setActiveDate] = useState<string | null>(null);

  // Save indicators
  const [saveStatus, setSaveStatus] = useState<SaveStatus>({
    text: '已连接本地数据库',
    state: '',
  });
  const [daySaveStatuses, setDaySaveStatuses] = useState<Record<string, SaveStatus>>({});

  // Batch mode & selection
  const [batchMode, setBatchMode] = useState(false);
  const [selectedIds, setSelectedIds] = useState<Set<string>>(() => new Set());
  const [batchDeleting, setBatchDeleting] = useState(false);
  const [draggingTile, setDraggingTile] = useState<{ date: string; id: string } | null>(null);

  // Modals
  const [lightboxState, setLightboxState] = useState<{ list: MediaItem[]; index: number } | null>(
    null,
  );
  const [posterOpen, setPosterOpen] = useState(false);
  const [videoOpen, setVideoOpen] = useState(false);
  const [addDayOpen, setAddDayOpen] = useState(false);
  const [trashModalDate, setTrashModalDate] = useState<string | null>(null);
  const [mosaicItem, setMosaicItem] = useState<MediaItem | null>(null);
  const [cropModalState, setCropModalState] = useState<{
    item: MediaItem;
    initialAngle: number;
  } | null>(null);

  // Toast & undo delete
  const [toast, setToast] = useState<ToastState>({
    visible: false,
    message: '',
    showUndo: false,
  });

  // Refs for timers, beacon flush, and pointer drag-select
  const journalRef = useRef(journal);
  journalRef.current = journal;
  const timelineRef = useRef(timeline);
  timelineRef.current = timeline;
  const activeDateRef = useRef(activeDate);
  activeDateRef.current = activeDate;
  const selectedIdsRef = useRef(selectedIds);
  selectedIdsRef.current = selectedIds;

  const daySaveTimersRef = useRef<Record<string, number>>({});
  const dirtyDaysRef = useRef<Set<string>>(new Set());
  const metaSaveTimerRef = useRef<number | null>(null);
  const dirtyMetaRef = useRef(false);
  const toastTimerRef = useRef<number | null>(null);
  const lastDeletedIdRef = useRef<string | null>(null);
  const lastDeletedBatchIdRef = useRef<string | null>(null);

  const isDraggingSelectRef = useRef(false);
  const dragActionRef = useRef<'add' | 'remove'>('add');
  const dragMovedRef = useRef(false);
  const lastSelectedIdRef = useRef<string | null>(null);

  const year = config.year || 2026;

  // Initial load
  useEffect(() => {
    let cancelled = false;
    fetchInitialData()
      .then((data) => {
        if (cancelled) return;
        const yr = data.config.year || 2026;
        document.title = `${yr} 年度总结 · 时光手账`;
        setConfig(data.config);
        setTimeline(data.timeline);
        setJournal({
          meta: {
            title: data.journal.meta.title || data.config.title || `我的 ${yr} 年度总结`,
            subtitle:
              data.journal.meta.subtitle ||
              data.config.subtitle ||
              '光影为序，记录这一年的每一次出发与相遇',
            footer:
              data.journal.meta.footer || data.config.footer || `${yr} · 感谢这一年的每一刻`,
            outro_title:
              data.journal.meta.outro_title || data.config.outro_title || `${yr} · 终幕致谢`,
            outro_subtitle:
              data.journal.meta.outro_subtitle ||
              data.config.outro_subtitle ||
              '愿下一幕的星光与旅程，依然炽热',
            outro_stats:
              data.journal.meta.outro_stats || data.config.outro_stats || `未完待续 · ${yr + 1} 见`,
          },
          days: data.journal.days || {},
        });
        setTrashCounts(data.trashCounts);
      })
      .catch(() => {
        if (!cancelled) {
          setSaveStatus({ text: '连接本地服务失败，请检查 server.py', state: '' });
        }
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });

    return () => {
      cancelled = true;
    };
  }, []);

  // Sync body.batch-mode-active for CSS rules
  useEffect(() => {
    document.body.classList.toggle('batch-mode-active', batchMode);
    return () => {
      document.body.classList.remove('batch-mode-active');
    };
  }, [batchMode]);

  // Global mouseup to end drag-to-select
  useEffect(() => {
    const onMouseUp = () => {
      if (isDraggingSelectRef.current) {
        isDraggingSelectRef.current = false;
        window.setTimeout(() => {
          dragMovedRef.current = false;
        }, 0);
      }
    };
    window.addEventListener('mouseup', onMouseUp);
    return () => window.removeEventListener('mouseup', onMouseUp);
  }, []);

  // Flush pending edits with sendBeacon on unload/hide
  useEffect(() => {
    const flushAllPendingWithBeacon = () => {
      if (dirtyMetaRef.current) {
        beaconJournalMeta(journalRef.current.meta || {});
        if (metaSaveTimerRef.current !== null) {
          window.clearTimeout(metaSaveTimerRef.current);
          metaSaveTimerRef.current = null;
        }
        dirtyMetaRef.current = false;
      }
      for (const date of Array.from(dirtyDaysRef.current)) {
        const dj = journalRef.current.days[date] || EMPTY_DAY_JOURNAL;
        beaconJournalDay(date, dj);
        if (daySaveTimersRef.current[date]) {
          window.clearTimeout(daySaveTimersRef.current[date]);
          delete daySaveTimersRef.current[date];
        }
        dirtyDaysRef.current.delete(date);
      }
    };

    const onVisibility = () => {
      if (document.visibilityState === 'hidden') flushAllPendingWithBeacon();
    };

    window.addEventListener('beforeunload', flushAllPendingWithBeacon);
    window.addEventListener('pagehide', flushAllPendingWithBeacon);
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      window.removeEventListener('beforeunload', flushAllPendingWithBeacon);
      window.removeEventListener('pagehide', flushAllPendingWithBeacon);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, []);

  const showNoticeToast = useCallback((message: string, duration = 3500) => {
    lastDeletedIdRef.current = null;
    lastDeletedBatchIdRef.current = null;
    setToast({ visible: true, message, showUndo: false });
    if (toastTimerRef.current !== null) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => {
      setToast((prev) => ({ ...prev, visible: false }));
    }, duration);
  }, []);

  const showUndoToast = useCallback((message: string, duration = 6000) => {
    setToast({ visible: true, message, showUndo: true });
    if (toastTimerRef.current !== null) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => {
      setToast((prev) => ({ ...prev, visible: false }));
    }, duration);
  }, []);

  const saveDayNow = useCallback(async (date: string, overrideDay?: DayJournal) => {
    if (daySaveTimersRef.current[date]) {
      window.clearTimeout(daySaveTimersRef.current[date]);
      delete daySaveTimersRef.current[date];
    }
    dirtyDaysRef.current.delete(date);
    const dj = overrideDay || journalRef.current.days[date] || EMPTY_DAY_JOURNAL;
    setSaveStatus({ text: `正在保存 ${date}…`, state: 'saving' });
    setDaySaveStatuses((prev) => ({
      ...prev,
      [date]: { text: '保存中…', state: 'saving' },
    }));
    try {
      const data = await saveJournalDay(date, dj);
      if (data.ok) {
        const savedAt = data.saved_at || '';
        setSaveStatus({ text: `已持久保存 ${savedAt}`, state: 'saved' });
        setDaySaveStatuses((prev) => ({
          ...prev,
          [date]: { text: `已保存 ${savedAt}`, state: 'saved' },
        }));
      } else {
        dirtyDaysRef.current.add(date);
        setSaveStatus({ text: '保存失败，请勿关闭页面', state: '' });
        setDaySaveStatuses((prev) => ({
          ...prev,
          [date]: { text: '保存失败', state: '' },
        }));
      }
    } catch {
      dirtyDaysRef.current.add(date);
      setSaveStatus({ text: '保存失败，请检查本地服务', state: '' });
      setDaySaveStatuses((prev) => ({
        ...prev,
        [date]: { text: '网络异常', state: '' },
      }));
    }
  }, []);

  const scheduleDaySave = useCallback(
    (date: string) => {
      dirtyDaysRef.current.add(date);
      setSaveStatus({ text: `待保存 ${date}…`, state: 'saving' });
      setDaySaveStatuses((prev) => ({
        ...prev,
        [date]: { text: '输入中…', state: 'saving' },
      }));
      if (daySaveTimersRef.current[date]) {
        window.clearTimeout(daySaveTimersRef.current[date]);
      }
      daySaveTimersRef.current[date] = window.setTimeout(() => {
        void saveDayNow(date);
      }, 350);
    },
    [saveDayNow],
  );

  const saveMetaNow = useCallback(async (overrideMeta?: JournalData['meta']) => {
    if (metaSaveTimerRef.current !== null) {
      window.clearTimeout(metaSaveTimerRef.current);
      metaSaveTimerRef.current = null;
    }
    dirtyMetaRef.current = false;
    setSaveStatus({ text: '正在保存标题…', state: 'saving' });
    try {
      const data = await saveJournalMeta(overrideMeta || journalRef.current.meta || {});
      if (data.ok) {
        setSaveStatus({ text: `已持久保存 ${data.saved_at || ''}`, state: 'saved' });
      }
    } catch {
      dirtyMetaRef.current = true;
      setSaveStatus({ text: '保存失败，请检查服务', state: '' });
    }
  }, []);

  const updateMetaField = useCallback(
    (
      key: 'title' | 'subtitle' | 'footer' | 'outro_title' | 'outro_subtitle' | 'outro_stats',
      val: string,
    ) => {
      setJournal((prev) => {
        const nextMeta = { ...prev.meta, [key]: val };
        journalRef.current = { ...prev, meta: nextMeta };
        return { ...prev, meta: nextMeta };
      });
      dirtyMetaRef.current = true;
      if (metaSaveTimerRef.current !== null) {
        window.clearTimeout(metaSaveTimerRef.current);
      }
      metaSaveTimerRef.current = window.setTimeout(() => {
        void saveMetaNow();
      }, 350);
    },
    [saveMetaNow],
  );

  const handleJournalChange = useCallback(
    (date: string, patch: Partial<DayJournal>, immediate = false) => {
      const cur = journalRef.current.days[date] || EMPTY_DAY_JOURNAL;
      const nextDay: DayJournal = { ...cur, ...patch };
      const nextJournal: JournalData = {
        ...journalRef.current,
        days: { ...journalRef.current.days, [date]: nextDay },
      };
      journalRef.current = nextJournal;
      setJournal(nextJournal);
      if (immediate) {
        void saveDayNow(date, nextDay);
      } else {
        scheduleDaySave(date);
      }
    },
    [saveDayNow, scheduleDaySave],
  );

  const handleJournalBlur = useCallback(
    (date: string) => {
      if (dirtyDaysRef.current.has(date)) {
        void saveDayNow(date);
      }
    },
    [saveDayNow],
  );

  const handleToggleStar = useCallback(
    (date: string, itemId: string) => {
      const cur = journalRef.current.days[date] || EMPTY_DAY_JOURNAL;
      const starred = [...(cur.starred || [])];
      const idx = starred.indexOf(itemId);
      if (idx >= 0) starred.splice(idx, 1);
      else starred.push(itemId);
      handleJournalChange(date, { starred }, true);
    },
    [handleJournalChange],
  );

  const uploadSinglePhoto = useCallback(
    async (date: string, file: File, period: 'day' | 'night' = 'day'): Promise<boolean> => {
      const data = await uploadPhotoToDayApi(date, file, period);
      if (!data.ok || !data.item) {
        window.alert(`添加照片失败：${data.error || '未知错误'}`);
        return false;
      }
      const newItem = data.item;
      setTimeline((prev) => {
        if (!prev) return prev;
        const days = prev.days.map((d) => {
          if (d.date !== date) return d;
          const bucket = [...d[newItem.period], newItem].sort((a, b) =>
            a.timestamp.localeCompare(b.timestamp),
          );
          const nextDay = { ...d, [newItem.period]: bucket };
          nextDay.total_count = nextDay.day.length + nextDay.night.length;
          return nextDay;
        });
        const nextPhotos = (prev.stats.photos || 0) + 1;
        return {
          ...prev,
          days,
          stats: { ...prev.stats, photos: nextPhotos, total_items: nextPhotos },
        };
      });
      return true;
    },
    [],
  );

  const handleUploadFiles = useCallback(
    async (date: string, files: File[]) => {
      let added = 0;
      for (const f of files) {
        if (await uploadSinglePhoto(date, f, 'day')) added++;
      }
      if (added > 0) showNoticeToast(`✅ 已添加 ${added} 张照片到 ${date}`);
    },
    [uploadSinglePhoto, showNoticeToast],
  );

  const handlePasteButton = useCallback(
    async (date: string) => {
      setActiveDate(date);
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
              if (await uploadSinglePhoto(date, file, 'day')) added++;
            }
          }
          if (added > 0) {
            showNoticeToast(`✅ 已粘贴 ${added} 张照片到 ${date}`);
            return;
          }
          showNoticeToast('剪贴板里没有图片（可先截图或复制图片后再按 ⌘+V）');
          return;
        } catch {
          showNoticeToast(`已选中 ${date}，请直接按 ⌘+V 粘贴剪贴板图片`);
          return;
        }
      }
      showNoticeToast(`已选中 ${date}，请直接按 ⌘+V 粘贴剪贴板图片`);
    },
    [uploadSinglePhoto, showNoticeToast],
  );

  // Global Cmd+V / Ctrl+V image paste
  useEffect(() => {
    const onPaste = async (e: ClipboardEvent) => {
      const items = Array.from(e.clipboardData?.items || []);
      const imgItems = items.filter((it) => it.kind === 'file' && it.type.startsWith('image/'));
      if (!imgItems.length) return;

      const targetEl = e.target as HTMLElement | null;
      const card = targetEl?.closest?.('.day-card') as HTMLElement | null;
      const targetDate = card?.dataset?.date || activeDateRef.current;
      if (!targetDate) {
        showNoticeToast('请先点击任意一天的卡片，再按 ⌘+V 粘贴图片');
        return;
      }
      e.preventDefault();
      let added = 0;
      for (const it of imgItems) {
        const f = it.getAsFile();
        if (f && (await uploadSinglePhoto(targetDate, f, 'day'))) added++;
      }
      if (added > 0) showNoticeToast(`✅ 已粘贴 ${added} 张照片到 ${targetDate}`);
    };
    document.addEventListener('paste', onPaste);
    return () => document.removeEventListener('paste', onPaste);
  }, [uploadSinglePhoto, showNoticeToast]);

  const handleDeletePhoto = useCallback(
    async (date: string, itemId: string, fromLightbox = false) => {
      const data = await deletePhotoApi(itemId);
      if (!data.ok) {
        window.alert(`删除失败：${data.error || '未知错误'}`);
        return;
      }

      setTimeline((prev) => {
        if (!prev) return prev;
        const nextDays = prev.days
          .map((d) => {
            if (d.date !== date) return d;
            const dayArr = d.day.filter((x) => x.id !== itemId);
            const nightArr = d.night.filter((x) => x.id !== itemId);
            const nextCount = dayArr.length + nightArr.length;
            return {
              ...d,
              day: dayArr,
              night: nightArr,
              total_count: nextCount,
              custom: nextCount === 0 ? true : d.custom,
            };
          })
          .filter((d) => {
            if (d.total_count > 0 || d.custom) return true;
            const djCur = journalRef.current.days[d.date];
            return !!(
              djCur &&
              ((djCur.title || '').trim() ||
                (djCur.text || '').trim() ||
                (djCur.location || '').trim())
            );
          });
        const nextPhotos = Math.max(0, (prev.stats.photos || 1) - 1);
        return {
          ...prev,
          days: nextDays,
          stats: {
            ...prev.stats,
            photos: nextPhotos,
            total_items: nextPhotos,
            total_days: nextDays.length,
          },
        };
      });

      const dj = journalRef.current.days[date];
      if (dj && Array.isArray(dj.starred) && dj.starred.includes(itemId)) {
        handleJournalChange(
          date,
          { starred: dj.starred.filter((id) => id !== itemId) },
          true,
        );
      }

      setTrashCounts((prev) => ({ ...prev, [date]: (prev[date] || 0) + 1 }));

      if (fromLightbox) {
        setLightboxState((prev) => {
          if (!prev) return null;
          const nextList = prev.list.filter((x) => x.id !== itemId);
          if (!nextList.length) return null;
          return {
            list: nextList,
            index: Math.min(prev.index, nextList.length - 1),
          };
        });
      }

      lastDeletedIdRef.current = itemId;
      lastDeletedBatchIdRef.current = null;
      showUndoToast(`已删除照片（移至 _网页回收站_${year}）`, 6000);
    },
    [handleJournalChange, showUndoToast, year],
  );

  const handleToggleBatchMode = useCallback((forceVal?: boolean) => {
    setBatchMode((prev) => {
      const next = typeof forceVal === 'boolean' ? forceVal : !prev;
      if (!next) {
        setSelectedIds(new Set());
        isDraggingSelectRef.current = false;
        lastSelectedIdRef.current = null;
      }
      return next;
    });
  }, []);

  const setTileSelected = useCallback((itemId: string, shouldSelect: boolean) => {
    setSelectedIds((prev) => {
      const has = prev.has(itemId);
      if (has === shouldSelect) return prev;
      const next = new Set(prev);
      if (shouldSelect) next.add(itemId);
      else next.delete(itemId);
      return next;
    });
  }, []);

  const handleTileMouseDown = useCallback(
    (e: React.MouseEvent, itemId: string) => {
      if (e.button !== 0) return;
      e.preventDefault();
      const shouldSelect = !selectedIdsRef.current.has(itemId);
      dragActionRef.current = shouldSelect ? 'add' : 'remove';
      isDraggingSelectRef.current = true;
      dragMovedRef.current = true;

      if (e.shiftKey && lastSelectedIdRef.current) {
        const tiles = Array.from(
          document.querySelectorAll<HTMLElement>('#timelineRoot .media-tile'),
        );
        const i1 = tiles.findIndex((t) => t.dataset.id === lastSelectedIdRef.current);
        const i2 = tiles.findIndex((t) => t.dataset.id === itemId);
        if (i1 >= 0 && i2 >= 0) {
          const [lo, hi] = i1 <= i2 ? [i1, i2] : [i2, i1];
          setSelectedIds((prev) => {
            const next = new Set(prev);
            for (let i = lo; i <= hi; i++) {
              const tid = tiles[i].dataset.id;
              if (!tid) continue;
              if (shouldSelect) next.add(tid);
              else next.delete(tid);
            }
            return next;
          });
        } else {
          setTileSelected(itemId, shouldSelect);
        }
      } else {
        setTileSelected(itemId, shouldSelect);
      }
      lastSelectedIdRef.current = itemId;
    },
    [setTileSelected],
  );

  const handleTileMouseEnter = useCallback(
    (itemId: string) => {
      if (!isDraggingSelectRef.current) return;
      setTileSelected(itemId, dragActionRef.current === 'add');
      lastSelectedIdRef.current = itemId;
    },
    [setTileSelected],
  );

  const handleTileClickBatch = useCallback(
    (itemId: string) => {
      if (!dragMovedRef.current) {
        setTileSelected(itemId, !selectedIdsRef.current.has(itemId));
        lastSelectedIdRef.current = itemId;
      }
    },
    [setTileSelected],
  );

  const handleSelectDayAll = useCallback((itemIds: string[]) => {
    setSelectedIds((prev) => {
      const allSelected = itemIds.every((id) => prev.has(id));
      const next = new Set(prev);
      for (const id of itemIds) {
        if (allSelected) next.delete(id);
        else next.add(id);
      }
      return next;
    });
  }, []);

  const handleBatchDelete = useCallback(async () => {
    const ids = Array.from(selectedIdsRef.current);
    if (!ids.length) return;
    setBatchDeleting(true);
    try {
      const data = await deletePhotosBatchApi(ids);
      if (!data.ok) {
        window.alert(`批量删除失败：${data.error || '未知错误'}`);
        return;
      }

      const deletedSet = new Set(data.deleted_ids || ids);
      const affectedDates = new Set<string>();

      setTimeline((prev) => {
        if (!prev) return prev;
        const nextDays = prev.days
          .map((d) => {
            const dayArr = d.day.filter((x) => !deletedSet.has(x.id));
            const nightArr = d.night.filter((x) => !deletedSet.has(x.id));
            const nextCount = dayArr.length + nightArr.length;
            if (nextCount !== d.total_count) affectedDates.add(d.date);
            return {
              ...d,
              day: dayArr,
              night: nightArr,
              total_count: nextCount,
              custom: nextCount === 0 ? true : d.custom,
            };
          })
          .filter((d) => {
            if (d.total_count > 0 || d.custom) return true;
            const djCur = journalRef.current.days[d.date];
            return !!(
              djCur &&
              ((djCur.title || '').trim() ||
                (djCur.text || '').trim() ||
                (djCur.location || '').trim())
            );
          });
        const nextPhotos = Math.max(0, (prev.stats.photos || 0) - deletedSet.size);
        return {
          ...prev,
          days: nextDays,
          stats: {
            ...prev.stats,
            photos: nextPhotos,
            total_items: nextPhotos,
            total_days: nextDays.length,
          },
        };
      });

      for (const date of affectedDates) {
        const dj = journalRef.current.days[date];
        if (dj && Array.isArray(dj.starred)) {
          const nextStarred = dj.starred.filter((id) => !deletedSet.has(id));
          if (nextStarred.length !== dj.starred.length) {
            handleJournalChange(date, { starred: nextStarred }, true);
          }
        }
      }

      setSelectedIds(new Set());
      const counts = await fetchTrashCounts();
      setTrashCounts(counts);

      lastDeletedIdRef.current = null;
      lastDeletedBatchIdRef.current = data.batch_id || null;
      showUndoToast(
        `已批量删除 ${data.count || ids.length} 张照片（移至 _网页回收站_${year}）`,
        8000,
      );
    } finally {
      setBatchDeleting(false);
    }
  }, [handleJournalChange, showUndoToast, year]);

  const handleUndoDelete = useCallback(async () => {
    setToast((prev) => ({ ...prev, visible: false }));
    if (lastDeletedBatchIdRef.current) {
      const bid = lastDeletedBatchIdRef.current;
      lastDeletedBatchIdRef.current = null;
      const data = await restorePhotosBatchApi(bid);
      if (data.ok) {
        const [tl, counts] = await Promise.all([fetchTimeline(), fetchTrashCounts()]);
        setTimeline(tl);
        setTrashCounts(counts);
      }
      return;
    }
    if (lastDeletedIdRef.current) {
      const id = lastDeletedIdRef.current;
      lastDeletedIdRef.current = null;
      const data = await restorePhotoApi(id);
      if (data.ok) {
        const [tl, counts] = await Promise.all([fetchTimeline(), fetchTrashCounts()]);
        setTimeline(tl);
        setTrashCounts(counts);
      }
    }
  }, []);

  const handleReorderWithinDay = useCallback(
    (date: string, srcId: string, targetId: string) => {
      if (!srcId || !targetId || srcId === targetId) return;
      let nextDayIds: string[] = [];
      let nextNightIds: string[] = [];

      setTimeline((prev) => {
        if (!prev) return prev;
        const days = prev.days.map((d) => {
          if (d.date !== date) return d;
          const dayArr = [...d.day];
          const nightArr = [...d.night];
          let srcItem: MediaItem | null = null;
          let idx = dayArr.findIndex((x) => x.id === srcId);
          if (idx >= 0) {
            srcItem = { ...dayArr.splice(idx, 1)[0] };
          } else {
            idx = nightArr.findIndex((x) => x.id === srcId);
            if (idx >= 0) srcItem = { ...nightArr.splice(idx, 1)[0] };
          }
          if (!srcItem) return d;

          let tIdx = dayArr.findIndex((x) => x.id === targetId);
          if (tIdx >= 0) {
            srcItem.period = 'day';
            dayArr.splice(tIdx, 0, srcItem);
          } else {
            tIdx = nightArr.findIndex((x) => x.id === targetId);
            if (tIdx >= 0) {
              srcItem.period = 'night';
              nightArr.splice(tIdx, 0, srcItem);
            } else {
              if (srcItem.period === 'day') dayArr.push(srcItem);
              else nightArr.push(srcItem);
            }
          }

          nextDayIds = dayArr.map((x) => x.id);
          nextNightIds = nightArr.map((x) => x.id);
          return { ...d, day: dayArr, night: nightArr };
        });
        return { ...prev, days };
      });

      setDraggingTile(null);
      if (nextDayIds.length || nextNightIds.length) {
        void reorderDayApi(date, nextDayIds, nextNightIds).catch(() => {});
        showNoticeToast(`已调整 ${date} 照片顺序`);
      }
    },
    [showNoticeToast],
  );

  const handleToggleExpand = useCallback((date: string) => {
    setExpandedSlots((prev) => {
      const next = new Set(prev);
      if (next.has(date)) next.delete(date);
      else next.add(date);
      return next;
    });
  }, []);

  const handleOpenLightbox = useCallback((date: string, itemId: string) => {
    const day = timelineRef.current?.days.find((d) => d.date === date);
    if (!day) return;
    const list = [...day.day, ...day.night];
    const idx = Math.max(
      0,
      list.findIndex((x) => x.id === itemId),
    );
    setLightboxState({ list, index: idx });
  }, []);

  const handlePhotoEdited = useCallback(
    (updated: MediaItem, message: string) => {
      setTimeline((prev) => {
        if (!prev) return prev;
        const patchList = (arr: MediaItem[]) =>
          arr.map((it) =>
            it.id === updated.id
              ? { ...it, v: updated.v, edited_path: updated.edited_path }
              : it,
          );
        return {
          ...prev,
          days: prev.days.map((d) => ({
            ...d,
            day: patchList(d.day),
            night: patchList(d.night),
          })),
        };
      });
      setLightboxState((prev) => {
        if (!prev) return prev;
        return {
          ...prev,
          list: prev.list.map((it) =>
            it.id === updated.id
              ? { ...it, v: updated.v, edited_path: updated.edited_path }
              : it,
          ),
        };
      });
      showNoticeToast(message);
    },
    [showNoticeToast],
  );

  const handleConfirmAddDay = useCallback(
    async (dateStr: string, title: string): Promise<string | null> => {
      const data = await addCustomDayApi(dateStr, title);
      if (!data.ok) {
        return data.error || '添加失败';
      }
      if (!data.existed && data.day) {
        const newDay = data.day;
        setTimeline((prev) => {
          if (!prev) return prev;
          const days = [...prev.days, newDay].sort((a, b) => a.date.localeCompare(b.date));
          return {
            ...prev,
            days,
            stats: { ...prev.stats, total_days: days.length },
          };
        });
      }
      if (title) {
        const cur = journalRef.current.days[dateStr] || EMPTY_DAY_JOURNAL;
        if (!cur.title) {
          handleJournalChange(dateStr, { title }, false);
        }
      }
      setFilter('all');
      setSearch('');
      setActiveDate(dateStr);

      window.setTimeout(() => {
        const card = document.querySelector(`.day-card[data-date="${dateStr}"]`);
        if (card) {
          card.scrollIntoView({ behavior: 'smooth', block: 'center' });
          const ta = card.querySelector<HTMLTextAreaElement>('.journal-textarea');
          if (ta) window.setTimeout(() => ta.focus(), 350);
        }
      }, 60);

      showNoticeToast(data.existed ? `已定位到 ${dateStr}` : `✅ 已添加自定义日期 ${dateStr}`);
      return null;
    },
    [handleJournalChange, showNoticeToast],
  );

  const handleTrashRestored = useCallback(
    async (count: number, date: string) => {
      const [tl, counts] = await Promise.all([fetchTimeline(), fetchTrashCounts()]);
      setTimeline(tl);
      setTrashCounts(counts);
      showNoticeToast(`✅ 已放回 ${count} 张照片到 ${date}`);
    },
    [showNoticeToast],
  );

  const handleToggleHideDay = useCallback(
    (date: string) => {
      const cur = journalRef.current.days[date] || EMPTY_DAY_JOURNAL;
      const nextHidden = !cur.hidden;
      handleJournalChange(date, { hidden: nextHidden }, true);
      showNoticeToast(
        nextHidden
          ? `🙈 已隐藏 ${date}（不出现在时间轴与视频中，可在「已隐藏」恢复）`
          : `👁 已恢复显示 ${date}`,
      );
    },
    [handleJournalChange, showNoticeToast],
  );

  const handleDeleteDay = useCallback(
    async (date: string) => {
      if (daySaveTimersRef.current[date]) {
        window.clearTimeout(daySaveTimersRef.current[date]);
        delete daySaveTimersRef.current[date];
      }
      dirtyDaysRef.current.delete(date);

      const data = await deleteDayApi(date);
      if (!data.ok) {
        window.alert(`删除日期失败：${data.error || '未知错误'}`);
        return;
      }

      setTimeline((prev) => {
        if (!prev) return prev;
        const nextDays = prev.days.filter((d) => d.date !== date);
        return {
          ...prev,
          days: nextDays,
          stats: { ...prev.stats, total_days: nextDays.length },
        };
      });

      setJournal((prev) => {
        const nextDays = { ...prev.days };
        delete nextDays[date];
        const nextJournal = { ...prev, days: nextDays };
        journalRef.current = nextJournal;
        return nextJournal;
      });

      setActiveDate((prev) => (prev === date ? null : prev));
      showNoticeToast(`🗑️ 已删除无图日期 ${date}`);
    },
    [showNoticeToast],
  );

  const handleDragTileStart = useCallback((date: string, id: string) => {
    setDraggingTile({ date, id });
  }, []);

  const handleDragTileEnd = useCallback(() => {
    setDraggingTile(null);
  }, []);

  // Derived data
  const statsText = useMemo(() => {
    if (loading) return `正在加载 ${year} 时间轴...`;
    const st = timeline?.stats;
    let journaledDays = 0;
    let starredCount = 0;
    for (const d of Object.values(journal.days || {})) {
      if ((d.text && d.text.trim()) || (d.title && d.title.trim())) journaledDays++;
      if (Array.isArray(d.starred)) starredCount += d.starred.length;
    }
    return `${st?.total_days || 0} 天 · ${st?.photos || 0} 张 ${year} 照片 · 已记录 ${journaledDays} 天 · 已精选 ${starredCount} 张`;
  }, [loading, timeline, journal.days, year]);

  const { hiddenCount, textOnlyCount } = useMemo(() => {
    let hCnt = 0;
    let tCnt = 0;
    for (const d of timeline?.days || []) {
      const dj = journal.days[d.date];
      if (dj?.hidden) {
        hCnt++;
      } else if (
        d.total_count === 0 &&
        dj &&
        ((dj.title || '').trim() || (dj.text || '').trim() || (dj.location || '').trim())
      ) {
        tCnt++;
      }
    }
    return { hiddenCount: hCnt, textOnlyCount: tCnt };
  }, [timeline?.days, journal.days]);

  const monthCounts = useMemo(() => {
    const counts: Record<number, number> = {};
    for (const d of timeline?.days || []) {
      const dj = journal.days[d.date];
      const isHidden = !!dj?.hidden;
      if (filter === 'hidden' ? !isHidden : isHidden) continue;
      if (
        filter === 'text_only' &&
        !(
          d.total_count === 0 &&
          dj &&
          ((dj.title || '').trim() || (dj.text || '').trim() || (dj.location || '').trim())
        )
      ) {
        continue;
      }
      counts[d.month] = (counts[d.month] || 0) + 1;
    }
    const list: Array<{ month: number; count: number }> = [];
    for (let m = 1; m <= 12; m++) {
      if (counts[m]) list.push({ month: m, count: counts[m] });
    }
    return list;
  }, [timeline?.days, journal.days, filter]);

  const filteredDays = useMemo(() => {
    const days = [...(timeline?.days || [])];
    if (!sortAsc) days.reverse();
    const q = search.trim().toLowerCase();
    return days.filter((d) => {
      const dj = journal.days[d.date];
      const isHidden = !!dj?.hidden;
      if (filter === 'hidden') {
        if (!isHidden) return false;
      } else {
        if (isHidden) return false;
      }
      const hasJournal = !!(dj && ((dj.text && dj.text.trim()) || (dj.title && dj.title.trim())));
      const hasAnyText = !!(
        dj &&
        ((dj.text && dj.text.trim()) ||
          (dj.title && dj.title.trim()) ||
          (dj.location && dj.location.trim()))
      );
      const hasStarred = !!(dj && dj.starred && dj.starred.length > 0);
      if (filter === 'journaled' && !hasJournal) return false;
      if (filter === 'starred' && !hasStarred) return false;
      if (filter === 'text_only' && !(d.total_count === 0 && hasAnyText)) return false;
      if (q) {
        const hay = [
          d.date,
          d.weekday,
          ...(d.top_tags || []),
          ...(d.apple_locations || []),
          dj?.title || '',
          dj?.text || '',
          dj?.location || '',
        ]
          .join(' ')
          .toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [timeline?.days, sortAsc, search, filter, journal.days]);

  const isStarred = useCallback(
    (date: string, itemId: string) => {
      const dj = journal.days[date];
      return !!(dj && Array.isArray(dj.starred) && dj.starred.includes(itemId));
    },
    [journal.days],
  );

  const activeLightboxItem = lightboxState ? lightboxState.list[lightboxState.index] : null;

  return (
    <>
      <TopBar
        year={year}
        title={journal.meta.title ?? config.title ?? `我的 ${year} 年度总结`}
        onTitleChange={(val) => updateMetaField('title', val)}
        statsText={statsText}
        saveStatus={saveStatus}
        monthCounts={monthCounts}
        filter={filter}
        textOnlyCount={textOnlyCount}
        hiddenCount={hiddenCount}
        onFilterChange={setFilter}
        search={search}
        onSearchChange={setSearch}
        batchMode={batchMode}
        onToggleBatchMode={() => handleToggleBatchMode()}
        sortAsc={sortAsc}
        onToggleSort={() => setSortAsc((s) => !s)}
        onOpenPoster={() => setPosterOpen(true)}
        onOpenVideo={() => setVideoOpen(true)}
        onOpenAddDay={() => setAddDayOpen(true)}
        onJumpMonth={(m) => {
          const el = document.getElementById(`month-${m}`);
          if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }}
      />

      <main className="container">
        <PlacesBar
          year={year}
          places={timeline?.stats?.places || []}
          onSelectPlace={setSearch}
        />
        <Timeline
          loading={loading}
          year={year}
          days={filteredDays}
          journalDays={journal.days}
          activeDate={activeDate}
          expandedSlots={expandedSlots}
          batchMode={batchMode}
          selectedIds={selectedIds}
          trashCounts={trashCounts}
          daySaveStatuses={daySaveStatuses}
          draggingTile={draggingTile}
          onActivateDay={setActiveDate}
          onToggleExpand={handleToggleExpand}
          onToggleStar={handleToggleStar}
          onDeletePhoto={(date, id) => void handleDeletePhoto(date, id, false)}
          onOpenLightbox={handleOpenLightbox}
          onTileMouseDown={handleTileMouseDown}
          onTileMouseEnter={handleTileMouseEnter}
          onTileClickBatch={handleTileClickBatch}
          onSelectDayAll={handleSelectDayAll}
          onUploadFiles={(date, files) => void handleUploadFiles(date, files)}
          onPasteButton={(date) => void handlePasteButton(date)}
          onOpenTrash={setTrashModalDate}
          onToggleHideDay={handleToggleHideDay}
          onDeleteDay={(date) => void handleDeleteDay(date)}
          onJournalChange={handleJournalChange}
          onJournalBlur={handleJournalBlur}
          onDragTileStart={handleDragTileStart}
          onDragTileEnd={handleDragTileEnd}
          onReorderWithinDay={handleReorderWithinDay}
        />
      </main>

      {lightboxState && activeLightboxItem && (
        <LightboxModal
          items={lightboxState.list}
          index={lightboxState.index}
          isStarred={isStarred}
          dayLocation={journal.days[activeLightboxItem.date]?.location || ''}
          onClose={() => setLightboxState(null)}
          onPrev={() =>
            setLightboxState((prev) =>
              prev
                ? {
                    ...prev,
                    index: (prev.index - 1 + prev.list.length) % prev.list.length,
                  }
                : null,
            )
          }
          onNext={() =>
            setLightboxState((prev) =>
              prev ? { ...prev, index: (prev.index + 1) % prev.list.length } : null,
            )
          }
          onToggleLocation={(it) => {
            if (!it.apple_location) return;
            const cur = journalRef.current.days[it.date] || EMPTY_DAY_JOURNAL;
            const list = parseLocationList(cur.location);
            const idx = list.indexOf(it.apple_location);
            let msg = '';
            if (idx >= 0) {
              list.splice(idx, 1);
              msg = `已从 ${it.date} 地点中移除「${it.apple_location}」`;
            } else {
              list.push(it.apple_location);
              msg = `📍 已将「${it.apple_location}」加入 ${it.date} 的地点`;
            }
            handleJournalChange(it.date, { location: joinLocationList(list) }, true);
            showNoticeToast(msg);
          }}
          onOpenMosaic={(it) => setMosaicItem(it)}
          onOpenRotate={(it) => setCropModalState({ item: it, initialAngle: 90 })}
          onOpenCrop={(it) => setCropModalState({ item: it, initialAngle: 0 })}
          onDelete={(it) => void handleDeletePhoto(it.date, it.id, true)}
          onToggleStar={(it) => handleToggleStar(it.date, it.id)}
        />
      )}

      <PosterModal
        open={posterOpen}
        year={year}
        title={journal.meta.title || config.title || `我的 ${year} 年度总结`}
        subtitle={
          journal.meta.subtitle ??
          config.subtitle ??
          '光影为序，记录这一年的每一次出发与相遇'
        }
        footer={journal.meta.footer ?? config.footer ?? `${year} · 感谢这一年的每一刻`}
        timeline={timeline}
        journal={journal}
        onSubtitleChange={(val) => updateMetaField('subtitle', val)}
        onFooterChange={(val) => updateMetaField('footer', val)}
        onClose={() => setPosterOpen(false)}
      />

      <VideoModal
        open={videoOpen}
        year={year}
        title={journal.meta.title ?? config.title ?? `我的 ${year} 年度总结`}
        subtitle={
          journal.meta.subtitle ??
          config.subtitle ??
          '光影为序，记录这一年的每一次出发与相遇'
        }
        outroTitle={journal.meta.outro_title ?? config.outro_title ?? `${year} · 终幕致谢`}
        outroSubtitle={
          journal.meta.outro_subtitle ??
          config.outro_subtitle ??
          '愿下一幕的星光与旅程，依然炽热'
        }
        outroStats={journal.meta.outro_stats ?? config.outro_stats ?? `未完待续 · ${year + 1} 见`}
        onTitleChange={(val) => updateMetaField('title', val)}
        onSubtitleChange={(val) => updateMetaField('subtitle', val)}
        onOutroTitleChange={(val) => updateMetaField('outro_title', val)}
        onOutroSubtitleChange={(val) => updateMetaField('outro_subtitle', val)}
        onOutroStatsChange={(val) => updateMetaField('outro_stats', val)}
        onClose={() => setVideoOpen(false)}
      />

      <MosaicModal
        item={mosaicItem}
        onClose={() => setMosaicItem(null)}
        onSaved={(updated) => handlePhotoEdited(updated, '✅ 已保存打码效果（原照片未修改）')}
      />

      <CropModal
        item={cropModalState?.item || null}
        initialAngle={cropModalState?.initialAngle || 0}
        onClose={() => setCropModalState(null)}
        onSaved={(updated) =>
          handlePhotoEdited(updated, '✅ 已更新显示（原照片未修改，不再重复展示）')
        }
      />

      <TrashModal
        date={trashModalDate}
        onClose={() => setTrashModalDate(null)}
        onRestored={handleTrashRestored}
      />

      <AddDayModal
        open={addDayOpen}
        year={year}
        onClose={() => setAddDayOpen(false)}
        onConfirm={handleConfirmAddDay}
      />

      <BatchBar
        visible={batchMode}
        selectedCount={selectedIds.size}
        deleting={batchDeleting}
        onClear={() => setSelectedIds(new Set())}
        onDelete={() => void handleBatchDelete()}
        onExit={() => handleToggleBatchMode(false)}
      />

      <Toast toast={toast} onUndo={() => void handleUndoDelete()} />
    </>
  );
}
