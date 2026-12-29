import type { FilterMode, SaveStatus } from '../types';

interface TopBarProps {
  year: number;
  title: string;
  onTitleChange: (val: string) => void;
  statsText: string;
  saveStatus: SaveStatus;
  monthCounts: Array<{ month: number; count: number }>;
  filter: FilterMode;
  textOnlyCount: number;
  hiddenCount: number;
  onFilterChange: (f: FilterMode) => void;
  search: string;
  onSearchChange: (q: string) => void;
  batchMode: boolean;
  onToggleBatchMode: () => void;
  sortAsc: boolean;
  onToggleSort: () => void;
  onOpenPoster: () => void;
  onOpenVideo: () => void;
  onOpenAddDay: () => void;
  onJumpMonth: (month: number) => void;
}

export function TopBar({
  year,
  title,
  onTitleChange,
  statsText,
  saveStatus,
  monthCounts,
  filter,
  textOnlyCount,
  hiddenCount,
  onFilterChange,
  search,
  onSearchChange,
  batchMode,
  onToggleBatchMode,
  sortAsc,
  onToggleSort,
  onOpenPoster,
  onOpenVideo,
  onOpenAddDay,
  onJumpMonth,
}: TopBarProps) {
  return (
    <header className="topbar">
      <div className="topbar-inner">
        <div className="brand">
          <div className="brand-badge">{year}</div>
          <div>
            <input
              id="globalTitle"
              className="brand-title-input"
              value={title}
              onChange={(e) => onTitleChange(e.target.value)}
              aria-label="年度总结标题"
            />
            <div className="brand-stats" id="globalStats">
              {statsText}
            </div>
          </div>
        </div>
        <div className="topbar-actions">
          <span
            id="saveIndicator"
            className={`save-indicator${saveStatus.state ? ` ${saveStatus.state}` : ''}`}
          >
            {saveStatus.text}
          </span>
          <a
            href="/api/export-markdown"
            className="btn btn-ghost"
            title="导出全部每日总结为 Markdown 文件"
          >
            📝 导出文稿
          </a>
          <button id="btnPoster" className="btn btn-secondary" onClick={onOpenPoster}>
            ✨ 生成年度总结图
          </button>
          <button id="btnVideo" className="btn btn-primary" onClick={onOpenVideo}>
            🎬 一键剪辑视频
          </button>
        </div>
      </div>

      <div className="toolbar">
        <div className="month-pills" id="monthPills">
          {monthCounts.map(({ month, count }) => (
            <button
              key={month}
              type="button"
              className="month-pill"
              onClick={() => onJumpMonth(month)}
            >
              {month}月<span className="m-cnt">{count}</span>
            </button>
          ))}
        </div>
        <div className="filter-controls">
          <div className="segmented" id="filterTabs">
            <button
              type="button"
              className={`seg-btn${filter === 'all' ? ' active' : ''}`}
              onClick={() => onFilterChange('all')}
            >
              全部日期
            </button>
            <button
              type="button"
              className={`seg-btn${filter === 'journaled' ? ' active' : ''}`}
              onClick={() => onFilterChange('journaled')}
            >
              已写总结
            </button>
            <button
              type="button"
              className={`seg-btn${filter === 'starred' ? ' active' : ''}`}
              onClick={() => onFilterChange('starred')}
            >
              已精选图
            </button>
            <button
              type="button"
              className={`seg-btn${filter === 'text_only' ? ' active' : ''}`}
              onClick={() => onFilterChange('text_only')}
              title="筛选没有照片但写有文字/标题/地点的日期"
            >
              无图文字{textOnlyCount > 0 ? ` (${textOnlyCount})` : ''}
            </button>
            {(hiddenCount > 0 || filter === 'hidden') && (
              <button
                type="button"
                className={`seg-btn${filter === 'hidden' ? ' active' : ''}`}
                onClick={() => onFilterChange('hidden')}
              >
                已隐藏 ({hiddenCount})
              </button>
            )}
          </div>
          <input
            id="searchInput"
            className="search-input"
            type="search"
            placeholder="搜索日期 / 城市 / 场景 / 总结..."
            value={search}
            onChange={(e) => onSearchChange(e.target.value)}
          />
          <button
            id="btnAddDay"
            type="button"
            className="btn btn-ghost"
            title={`手动添加一个 ${year} 年的自定义日期节点`}
            onClick={onOpenAddDay}
          >
            📅 添加日期
          </button>
          <button
            id="btnBatchMode"
            type="button"
            className={`btn btn-ghost${batchMode ? ' active-mode' : ''}`}
            title="进入批量选择删除模式"
            onClick={onToggleBatchMode}
          >
            {batchMode ? '✓ 退出批量' : '☑️ 批量选择'}
          </button>
          <button
            id="btnSort"
            type="button"
            className="btn btn-ghost"
            title="切换时间顺序"
            onClick={onToggleSort}
          >
            {sortAsc ? '↓ 正序' : '↑ 倒序'}
          </button>
        </div>
      </div>
    </header>
  );
}
