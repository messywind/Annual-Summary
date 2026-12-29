import { useEffect, useMemo, useRef, useState } from 'react';
import { fetchTrashForDay, restoreTrashApi, trashThumbUrl } from '../../api/client';
import type { TrashItem } from '../../types';

const PAGE_SIZE = 24;

interface TrashModalProps {
  date: string | null;
  onClose: () => void;
  onRestored: (count: number, date: string) => Promise<void>;
}

export function TrashModal({ date, onClose, onRestored }: TrashModalProps) {
  const [items, setItems] = useState<TrashItem[]>([]);
  const [loading, setLoading] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(() => new Set());
  const [page, setPage] = useState(1);
  const gridRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!date) return;
    let cancelled = false;
    setLoading(true);
    setSelected(new Set());
    setPage(1);
    setItems([]);
    fetchTrashForDay(date)
      .then((list) => {
        if (!cancelled) setItems(list);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [date]);

  const totalPages = Math.max(1, Math.ceil(items.length / PAGE_SIZE));
  const safePage = Math.max(1, Math.min(page, totalPages));
  const pageItems = useMemo(() => {
    const start = (safePage - 1) * PAGE_SIZE;
    return items.slice(start, start + PAGE_SIZE);
  }, [items, safePage]);

  useEffect(() => {
    if (gridRef.current) gridRef.current.scrollTop = 0;
  }, [safePage]);

  if (!date) return null;

  const allPageSelected =
    pageItems.length > 0 && pageItems.every((it) => selected.has(it.filename));

  const toggleSelectOne = (fn: string) => {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(fn)) next.delete(fn);
      else next.add(fn);
      return next;
    });
  };

  const toggleSelectPage = () => {
    setSelected((prev) => {
      const next = new Set(prev);
      for (const it of pageItems) {
        if (allPageSelected) next.delete(it.filename);
        else next.add(it.filename);
      }
      return next;
    });
  };

  const handleRestore = async (filenames: string[]) => {
    if (!filenames.length) return;
    const data = await restoreTrashApi(filenames);
    if (!data.ok) {
      window.alert(`放回失败：${data.error || '未知错误'}`);
      return;
    }
    const doneSet = new Set(filenames);
    setItems((prev) => prev.filter((x) => !doneSet.has(x.filename)));
    setSelected((prev) => {
      const next = new Set(prev);
      for (const fn of filenames) next.delete(fn);
      return next;
    });
    await onRestored(data.count || filenames.length, date);
  };

  const pageTokens: Array<number | 'ellipsis'> = [];
  for (let p = 1; p <= totalPages; p++) {
    if (p === 1 || p === totalPages || Math.abs(p - safePage) <= 2) {
      pageTokens.push(p);
    } else if (pageTokens[pageTokens.length - 1] !== 'ellipsis') {
      pageTokens.push('ellipsis');
    }
  }

  return (
    <div id="trashModal" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="studio-card trash-modal-card">
        <div className="studio-header">
          <div>
            <h2 id="trashModalTitle">🗑️ {date} 已删除的照片</h2>
            <p className="muted">
              点击照片可勾选批量放回，或直接点每张右上角的「↩️ 放回」立刻恢复到当天时间轴
            </p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="trash-toolbar">
          <span id="trashModalCount" className="status-text">
            {loading
              ? '加载中…'
              : `${date} 共 ${items.length} 张已删照片 · 第 ${safePage}/${totalPages} 页（已勾选 ${selected.size} 张）`}
          </span>
          <div className="trash-toolbar-actions">
            <button
              id="btnTrashSelectAll"
              type="button"
              className="btn btn-ghost"
              onClick={toggleSelectPage}
            >
              {allPageSelected ? '取消本页全选' : '全选本页'}
            </button>
            <button
              id="btnTrashRestoreSel"
              type="button"
              className="btn btn-primary"
              disabled={selected.size === 0}
              onClick={() => handleRestore(Array.from(selected))}
            >
              ↩️ 批量放回 ({selected.size})
            </button>
          </div>
        </div>
        <div ref={gridRef} id="trashGrid" className="trash-grid">
          {loading ? (
            <div className="loading-state" style={{ gridColumn: '1/-1' }}>
              正在读取该日已删除照片…
            </div>
          ) : items.length === 0 ? (
            <div className="empty-state" style={{ gridColumn: '1/-1' }}>
              这一天已经没有已删除的照片了 ✨
            </div>
          ) : (
            pageItems.map((it) => {
              const sel = selected.has(it.filename);
              return (
                <div
                  key={it.filename}
                  className={`trash-tile${sel ? ' selected' : ''}`}
                  title={it.filename}
                  onClick={() => toggleSelectOne(it.filename)}
                >
                  <img
                    loading="lazy"
                    decoding="async"
                    src={trashThumbUrl(it.filename, 480)}
                    alt={it.filename}
                  />
                  <span className="trash-check">{sel ? '✓' : ''}</span>
                  <button
                    type="button"
                    className="trash-restore-one"
                    onClick={(e) => {
                      e.stopPropagation();
                      handleRestore([it.filename]);
                    }}
                  >
                    ↩️ 放回
                  </button>
                  <span className="tile-time">{it.time}</span>
                </div>
              );
            })
          )}
        </div>
        {totalPages > 1 && (
          <div id="trashPagination" className="trash-pagination">
            <button
              id="btnTrashPrev"
              type="button"
              className="btn btn-ghost"
              disabled={safePage <= 1}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
            >
              ← 上一页
            </button>
            <div id="trashPageNums" className="trash-page-nums">
              {pageTokens.map((tok, i) =>
                tok === 'ellipsis' ? (
                  <span key={`e-${i}`} style={{ color: 'var(--muted)' }}>
                    …
                  </span>
                ) : (
                  <button
                    key={tok}
                    type="button"
                    className={`page-num-btn${tok === safePage ? ' active' : ''}`}
                    onClick={() => setPage(tok)}
                  >
                    {tok}
                  </button>
                ),
              )}
            </div>
            <button
              id="btnTrashNext"
              type="button"
              className="btn btn-ghost"
              disabled={safePage >= totalPages}
              onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
            >
              下一页 →
            </button>
          </div>
        )}
      </div>
    </div>
  );
}
