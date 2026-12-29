import React from 'react';
import type { DayJournal, SaveStatus, TimelineDay } from '../types';
import { DayCard } from './DayCard';

const EMPTY_JOURNAL: DayJournal = { title: '', text: '', starred: [], location: '' };

interface TimelineProps {
  loading: boolean;
  year: number;
  days: TimelineDay[];
  journalDays: Record<string, DayJournal>;
  activeDate: string | null;
  expandedSlots: Set<string>;
  batchMode: boolean;
  selectedIds: Set<string>;
  trashCounts: Record<string, number>;
  daySaveStatuses: Record<string, SaveStatus>;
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

export function Timeline({
  loading,
  year,
  days,
  journalDays,
  activeDate,
  expandedSlots,
  batchMode,
  selectedIds,
  trashCounts,
  daySaveStatuses,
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
}: TimelineProps) {
  if (loading) {
    return (
      <div id="timelineRoot" className="timeline">
        <div className="loading-state">正在读取 {year} 年影像时间轴…</div>
      </div>
    );
  }

  if (!days.length) {
    return (
      <div id="timelineRoot" className="timeline">
        <div className="empty-state">没有匹配的日期记录，试试切换筛选条件或清空搜索框。</div>
      </div>
    );
  }

  let lastMonth: number | null = null;

  return (
    <div id="timelineRoot" className="timeline">
      {days.map((d) => {
        const showMonthDivider = d.month !== lastMonth;
        lastMonth = d.month;
        return (
          <React.Fragment key={d.date}>
            {showMonthDivider && (
              <div className="month-divider" id={`month-${d.month}`}>
                {year} 年 {d.month} 月
              </div>
            )}
            <DayCard
              day={d}
              journal={journalDays[d.date] || EMPTY_JOURNAL}
              isActive={activeDate === d.date}
              isExpanded={expandedSlots.has(d.date)}
              batchMode={batchMode}
              selectedIds={selectedIds}
              trashCount={trashCounts[d.date] || 0}
              daySaveStatus={daySaveStatuses[d.date]}
              draggingTile={draggingTile}
              onActivateDay={onActivateDay}
              onToggleExpand={onToggleExpand}
              onToggleStar={onToggleStar}
              onDeletePhoto={onDeletePhoto}
              onOpenLightbox={onOpenLightbox}
              onTileMouseDown={onTileMouseDown}
              onTileMouseEnter={onTileMouseEnter}
              onTileClickBatch={onTileClickBatch}
              onSelectDayAll={onSelectDayAll}
              onUploadFiles={onUploadFiles}
              onPasteButton={onPasteButton}
              onOpenTrash={onOpenTrash}
              onToggleHideDay={onToggleHideDay}
              onDeleteDay={onDeleteDay}
              onJournalChange={onJournalChange}
              onJournalBlur={onJournalBlur}
              onDragTileStart={onDragTileStart}
              onDragTileEnd={onDragTileEnd}
              onReorderWithinDay={onReorderWithinDay}
            />
          </React.Fragment>
        );
      })}
    </div>
  );
}
