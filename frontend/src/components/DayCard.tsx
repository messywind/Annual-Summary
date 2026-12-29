import React, { useEffect, useMemo, useRef, useState } from 'react';
import { thumbUrl } from '../api/client';
import type { DayJournal, MediaItem, SaveStatus, TimelineDay } from '../types';
import { getPhotoLocationsForDay, joinLocationList, parseLocationList } from '../utils/locations';
import { extractLinks, normalizeUrl, parseMarkdownSegments } from '../utils/markdown';

const INITIAL_MEDIA_LIMIT = 12;

export interface DayCardProps {
  day: TimelineDay;
  journal: DayJournal;
  isActive: boolean;
  isExpanded: boolean;
  batchMode: boolean;
  selectedIds: Set<string>;
  trashCount: number;
  daySaveStatus?: SaveStatus;
  draggingTile: { date: string; id: string } | null;
  onActivateDay: (date: string) => void;
  onToggleExpand: (date: string) => void;
  onToggleStar: (date: string, itemId: string) => void;
  onDeletePhoto: (date: string, itemId: string) => void;
  onOpenLightbox: (date: string, itemId: string) => void;
  onTileMouseDown: (e: React.MouseEvent, itemId: string) => void;
  onTileMouseEnter: (itemId: string) => void;
  onTileClickBatch: (itemId: string) => void;
  onSelectDayAll: (itemIds: string[]) => void;
  onUploadFiles: (date: string, files: File[]) => void;
  onPasteButton: (date: string) => void;
  onOpenTrash: (date: string) => void;
  onToggleHideDay: (date: string) => void;
  onDeleteDay: (date: string) => void;
  onJournalChange: (date: string, patch: Partial<DayJournal>, immediate?: boolean) => void;
  onJournalBlur: (date: string) => void;
  onDragTileStart: (date: string, id: string) => void;
  onDragTileEnd: () => void;
  onReorderWithinDay: (date: string, srcId: string, targetId: string) => void;
}

export const DayCard = React.memo(function DayCard({
  day,
  journal,
  isActive,
  isExpanded,
  batchMode,
  selectedIds,
  trashCount,
  daySaveStatus,
  draggingTile,
  onActivateDay,
  onToggleExpand,
  onToggleStar,
  onDeletePhoto,
  onOpenLightbox,
  onTileMouseDown,
  onTileMouseEnter,
  onTileClickBatch,
  onSelectDayAll,
  onUploadFiles,
  onPasteButton,
  onOpenTrash,
  onToggleHideDay,
  onDeleteDay,
  onJournalChange,
  onJournalBlur,
  onDragTileStart,
  onDragTileEnd,
  onReorderWithinDay,
}: DayCardProps) {
  const [showMdPreview, setShowMdPreview] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [dragOverCard, setDragOverCard] = useState(false);
  const [dropTargetTileId, setDropTargetTileId] = useState<string | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    if (!confirmDelete) return;
    const t = window.setTimeout(() => setConfirmDelete(false), 4000);
    return () => window.clearTimeout(t);
  }, [confirmDelete]);

  const allItems = useMemo<MediaItem[]>(() => [...day.day, ...day.night], [day.day, day.night]);
  const visibleItems = isExpanded ? allItems : allItems.slice(0, INITIAL_MEDIA_LIMIT);

  const hasJournal = !!(
    (journal.text && journal.text.trim()) ||
    (journal.title && journal.title.trim()) ||
    (journal.location && journal.location.trim())
  );

  const photoLocs = useMemo(
    () => getPhotoLocationsForDay(day, journal.starred),
    [day, journal.starred],
  );
  const curLocList = useMemo(() => parseLocationList(journal.location), [journal.location]);
  const curLocSet = useMemo(() => new Set(curLocList), [curLocList]);
  const starSet = useMemo(() => new Set(journal.starred || []), [journal.starred]);
  const links = useMemo(() => extractLinks(journal.text), [journal.text]);
  const mdSegments = useMemo(
    () => (showMdPreview ? parseMarkdownSegments(journal.text) : []),
    [showMdPreview, journal.text],
  );

  const placeholderTitle = day.top_tags?.length
    ? `当日标题（如：${day.top_tags.slice(0, 2).join(' · ')}）`
    : '当日标题（可选）';
  const placeholderLoc = photoLocs[0]
    ? `📍 地点（可多选，如：${photoLocs[0]}）`
    : '📍 地点（支持多个，用、分隔）';

  useEffect(() => {
    const ta = textareaRef.current;
    if (!ta) return;
    if (journal.text.length > 60 || ta.scrollHeight > 76) {
      ta.style.height = 'auto';
      ta.style.height = `${Math.min(520, Math.max(76, ta.scrollHeight))}px`;
    } else {
      ta.style.height = '';
    }
  }, [journal.text, showMdPreview]);

  const handleToggleLocChip = (loc: string) => {
    const list = parseLocationList(journal.location);
    const idx = list.indexOf(loc);
    if (idx >= 0) list.splice(idx, 1);
    else list.push(loc);
    onJournalChange(day.date, { location: joinLocationList(list) }, true);
  };

  const handleInsertLink = () => {
    const ta = textareaRef.current;
    const text = journal.text || '';
    const start = ta?.selectionStart ?? text.length;
    const end = ta?.selectionEnd ?? text.length;
    const selected = text.slice(start, end).trim();
    const rawUrl = window.prompt('请输入链接地址 (URL)：', 'https://');
    if (!rawUrl || rawUrl.trim() === 'https://' || !rawUrl.trim()) return;
    const url = normalizeUrl(rawUrl);
    const label = window.prompt('请输入链接显示文字：', selected || '相关链接');
    if (label === null) return;
    const mdLink = `[${label.trim() || url}](${url})`;
    const nextText = text.slice(0, start) + mdLink + text.slice(end);
    onJournalChange(day.date, { text: nextText }, true);
    requestAnimationFrame(() => {
      if (ta) {
        ta.focus();
        const caret = start + mdLink.length;
        ta.setSelectionRange(caret, caret);
      }
    });
  };

  const badgeText = daySaveStatus
    ? daySaveStatus.text
    : journal.updated_at
      ? `已保存 ${journal.updated_at.slice(11, 16)}`
      : hasJournal
        ? '已持久保存'
        : '本地数据库自动保存';
  const badgeClass = daySaveStatus
    ? daySaveStatus.state
    : hasJournal
      ? 'saved'
      : '';

  return (
    <article
      className={`day-card${hasJournal ? ' has-journal' : ''}${journal.hidden ? ' is-hidden-day' : ''}${isActive ? ' active-paste-target' : ''}${dragOverCard ? ' drag-over' : ''}`}
      data-date={day.date}
      onClick={() => onActivateDay(day.date)}
      onDragOver={(e) => {
        if (draggingTile) return;
        if (Array.from(e.dataTransfer?.types || []).includes('Files')) {
          e.preventDefault();
          setDragOverCard(true);
        }
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node | null)) {
          setDragOverCard(false);
        }
      }}
      onDrop={(e) => {
        if (draggingTile) return;
        setDragOverCard(false);
        const files = Array.from(e.dataTransfer?.files || []).filter((f) =>
          f.type.startsWith('image/'),
        );
        if (!files.length) return;
        e.preventDefault();
        onUploadFiles(day.date, files);
      }}
    >
      <input
        ref={fileInputRef}
        type="file"
        accept="image/*"
        multiple
        style={{ display: 'none' }}
        onChange={(e) => {
          const files = Array.from(e.target.files || []);
          e.target.value = '';
          if (files.length) onUploadFiles(day.date, files);
        }}
      />

      <div className="day-header">
        <div className="day-date-group">
          <span className="day-date">{day.date}</span>
          <span className="day-weekday">
            {day.weekday} · 共 {day.total_count} 项
          </span>
          {batchMode && (
            <button
              type="button"
              className="select-all-btn"
              onClick={(e) => {
                e.stopPropagation();
                onSelectDayAll(allItems.map((x) => x.id));
              }}
            >
              全选当天
            </button>
          )}
          <span className="day-add-actions">
            <button
              type="button"
              className="day-add-btn btn-add-photo"
              title="从本地选择照片添加到这一天"
              onClick={(e) => {
                e.stopPropagation();
                fileInputRef.current?.click();
              }}
            >
              ➕ 添加照片
            </button>
            <button
              type="button"
              className="day-add-btn btn-paste-photo"
              title="直接粘贴剪贴板里的图片（也支持点击卡片后按 ⌘+V）"
              onClick={(e) => {
                e.stopPropagation();
                onPasteButton(day.date);
              }}
            >
              📋 粘贴照片
            </button>
            {trashCount > 0 && (
              <button
                type="button"
                className="day-add-btn day-trash-btn btn-open-trash"
                title="查看这一天已删除的照片，可随时放回"
                onClick={(e) => {
                  e.stopPropagation();
                  onOpenTrash(day.date);
                }}
              >
                🗑️ 已删 ({trashCount})
              </button>
            )}
            <button
              type="button"
              className={`day-add-btn day-hide-btn${journal.hidden ? ' is-unhide' : ''}`}
              title={
                journal.hidden
                  ? '恢复显示这一天（重新参与时间轴、长图与视频）'
                  : '隐藏这一天（不删除数据，仅从时间轴、长图与视频中隐藏）'
              }
              onClick={(e) => {
                e.stopPropagation();
                setConfirmDelete(false);
                onToggleHideDay(day.date);
              }}
            >
              {journal.hidden ? '👁 恢复显示' : '🙈 隐藏'}
            </button>
            {day.total_count === 0 &&
              (confirmDelete ? (
                <span
                  className="inline-confirm-group"
                  onClick={(e) => e.stopPropagation()}
                >
                  <button
                    type="button"
                    className="day-add-btn day-delete-confirm-btn"
                    onClick={() => {
                      setConfirmDelete(false);
                      onDeleteDay(day.date);
                    }}
                  >
                    确认删除
                  </button>
                  <button
                    type="button"
                    className="day-add-btn day-delete-cancel-btn"
                    onClick={() => setConfirmDelete(false)}
                  >
                    取消
                  </button>
                </span>
              ) : (
                <button
                  type="button"
                  className="day-add-btn day-delete-btn"
                  title="删除这个无照片的日期节点及其文字记录"
                  onClick={(e) => {
                    e.stopPropagation();
                    setConfirmDelete(true);
                  }}
                >
                  ✕ 删除当天
                </button>
              ))}
          </span>
        </div>
        <div className="day-tags">
          {(day.top_tags || []).map((t) => (
            <span key={t} className="tag-pill">
              {t}
            </span>
          ))}
        </div>
      </div>

      {allItems.length > 0 && (
        <div className="period-block">
          <div className="media-grid">
            {visibleItems.map((it) => {
              const starred = starSet.has(it.id);
              const isSel = batchMode && selectedIds.has(it.id);
              const isDragging = draggingTile?.id === it.id;
              const isDropTarget = dropTargetTileId === it.id;
              return (
                <div
                  key={it.id}
                  className={`media-tile${isSel ? ' selected' : ''}${isDragging ? ' dragging-tile' : ''}${isDropTarget ? ' drop-target-tile' : ''}`}
                  draggable={!batchMode}
                  data-date={day.date}
                  data-period={it.period || 'day'}
                  data-id={it.id}
                  onMouseDown={(e) => {
                    if (batchMode) onTileMouseDown(e, it.id);
                  }}
                  onMouseEnter={() => {
                    if (batchMode) onTileMouseEnter(it.id);
                  }}
                  onClick={(e) => {
                    e.stopPropagation();
                    onActivateDay(day.date);
                    if (batchMode) {
                      onTileClickBatch(it.id);
                    } else {
                      onOpenLightbox(day.date, it.id);
                    }
                  }}
                  onDragStart={(e) => {
                    if (batchMode) return;
                    onDragTileStart(day.date, it.id);
                    e.dataTransfer.effectAllowed = 'move';
                    e.dataTransfer.setData('text/plain', it.id);
                  }}
                  onDragEnd={() => {
                    setDropTargetTileId(null);
                    onDragTileEnd();
                  }}
                  onDragOver={(e) => {
                    if (
                      draggingTile &&
                      draggingTile.date === day.date &&
                      draggingTile.id !== it.id
                    ) {
                      e.preventDefault();
                      e.dataTransfer.dropEffect = 'move';
                      setDropTargetTileId(it.id);
                    }
                  }}
                  onDragLeave={() => {
                    if (dropTargetTileId === it.id) setDropTargetTileId(null);
                  }}
                  onDrop={(e) => {
                    if (
                      draggingTile &&
                      draggingTile.date === day.date &&
                      draggingTile.id !== it.id
                    ) {
                      e.preventDefault();
                      e.stopPropagation();
                      setDropTargetTileId(null);
                      onReorderWithinDay(day.date, draggingTile.id, it.id);
                    }
                  }}
                >
                  <img
                    loading="lazy"
                    decoding="async"
                    src={thumbUrl(it, 480)}
                    alt={it.filename}
                    draggable={false}
                  />
                  {batchMode ? (
                    <span className="tile-check">{isSel ? '✓' : ''}</span>
                  ) : (
                    <button
                      type="button"
                      className="tile-delete"
                      title="删除此照片（可撤销）"
                      onClick={(e) => {
                        e.stopPropagation();
                        onDeletePhoto(day.date, it.id);
                      }}
                    >
                      🗑️
                    </button>
                  )}
                  <button
                    type="button"
                    className={`tile-star${starred ? ' starred' : ''}`}
                    title="精选加入年度总结"
                    onMouseDown={(e) => e.stopPropagation()}
                    onClick={(e) => {
                      e.stopPropagation();
                      onToggleStar(day.date, it.id);
                    }}
                  >
                    ★
                  </button>
                  <span className="tile-time">{it.time}</span>
                </div>
              );
            })}
          </div>
          {allItems.length > INITIAL_MEDIA_LIMIT && (
            <button
              type="button"
              className="expand-btn"
              onClick={(e) => {
                e.stopPropagation();
                onToggleExpand(day.date);
              }}
            >
              {isExpanded
                ? '收起'
                : `展开全部 ${allItems.length} 张（还有 ${allItems.length - INITIAL_MEDIA_LIMIT} 张）`}
            </button>
          )}
        </div>
      )}

      {day.total_count === 0 && (
        <div className="empty-day-hint">
          这一天还没有照片 — 可以直接点上方「➕ 添加照片」「📋 粘贴照片」或按 ⌘+V 贴入图片，也可以只记录文字总结。
        </div>
      )}

      <div className="journal-box">
        <div className="journal-top-row">
          <input
            className="journal-loc-input"
            list="allPlacesDatalist"
            placeholder={placeholderLoc}
            value={journal.location || ''}
            onChange={(e) => onJournalChange(day.date, { location: e.target.value })}
            onBlur={() => onJournalBlur(day.date)}
          />
          <input
            className="journal-title-input"
            placeholder={placeholderTitle}
            value={journal.title || ''}
            onChange={(e) => onJournalChange(day.date, { title: e.target.value })}
            onBlur={() => onJournalBlur(day.date)}
          />
        </div>

        {photoLocs.length > 0 && (
          <div className="loc-suggestions">
            <span>照片具体地点（可多选）：</span>
            {photoLocs.map((loc) => (
              <button
                key={loc}
                type="button"
                className={`loc-pick-chip${curLocSet.has(loc) ? ' active' : ''}`}
                onClick={(e) => {
                  e.stopPropagation();
                  handleToggleLocChip(loc);
                }}
              >
                📍 {loc}
              </button>
            ))}
          </div>
        )}

        <textarea
          ref={textareaRef}
          className={`journal-textarea${showMdPreview ? ' hidden' : ''}`}
          placeholder={`写下 ${day.date} 这一天的记录总结（支持 Markdown 链接 [标题](https://...)，实时写入本地数据库）…`}
          value={journal.text || ''}
          onChange={(e) => onJournalChange(day.date, { text: e.target.value })}
          onBlur={() => onJournalBlur(day.date)}
        />

        {showMdPreview && (
          <div className="journal-md-preview">
            {!journal.text?.trim() ? (
              <span style={{ color: 'var(--muted)' }}>（暂无内容）</span>
            ) : (
              mdSegments.map((seg, idx) => {
                if (seg.type === 'link') {
                  return (
                    <a
                      key={idx}
                      href={seg.url}
                      target="_blank"
                      rel="noopener noreferrer"
                    >
                      {seg.label} ↗
                    </a>
                  );
                }
                if (seg.type === 'bold') {
                  return <strong key={idx}>{seg.value}</strong>;
                }
                return <React.Fragment key={idx}>{seg.value}</React.Fragment>;
              })
            )}
          </div>
        )}

        <div className="journal-links-bar">
          {links.map((l) => (
            <a
              key={`${l.url}|${l.label}`}
              className="journal-link-chip"
              href={l.url}
              target="_blank"
              rel="noopener noreferrer"
              title={l.url}
            >
              🔗 {l.label} ↗
            </a>
          ))}
        </div>

        <div className="journal-footer-row">
          <div className="journal-footer-left">
            <button
              type="button"
              className="mini-tool-btn btn-insert-link"
              title="插入 Markdown 链接 [标题](URL)"
              onClick={handleInsertLink}
            >
              🔗 插入链接
            </button>
            <button
              type="button"
              className={`mini-tool-btn btn-toggle-md${showMdPreview ? ' active' : ''}`}
              title="切换 Markdown 链接预览"
              onClick={() => setShowMdPreview((prev) => !prev)}
            >
              {showMdPreview ? '✏️ 编辑' : '👁 预览'}
            </button>
            <span className="day-char-count">{(journal.text || '').length} 字</span>
          </div>
          <div className="journal-footer-right">
            <span className={`day-save-badge${badgeClass ? ` ${badgeClass}` : ''}`}>
              {badgeText}
            </span>
          </div>
        </div>
      </div>
    </article>
  );
});
