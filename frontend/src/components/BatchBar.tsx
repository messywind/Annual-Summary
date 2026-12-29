interface BatchBarProps {
  visible: boolean;
  selectedCount: number;
  deleting: boolean;
  onClear: () => void;
  onDelete: () => void;
  onExit: () => void;
}

export function BatchBar({
  visible,
  selectedCount,
  deleting,
  onClear,
  onDelete,
  onExit,
}: BatchBarProps) {
  if (!visible) return null;
  return (
    <div id="batchBar" className="batch-bar">
      <div>
        <span id="batchCount">已选中 {selectedCount} 张照片</span>
        <span className="batch-hint">（按住鼠标滑动连选 / Shift+点击区间连选）</span>
      </div>
      <div className="batch-bar-actions">
        <button id="btnBatchClear" type="button" className="btn btn-ghost" onClick={onClear}>
          清空选择
        </button>
        <button
          id="btnBatchDelete"
          type="button"
          className="btn btn-danger"
          disabled={selectedCount === 0 || deleting}
          onClick={onDelete}
        >
          {deleting
            ? '正在删除…'
            : selectedCount > 0
              ? `🗑️ 批量删除 (${selectedCount})`
              : '🗑️ 批量删除'}
        </button>
        <button id="btnBatchExit" type="button" className="btn btn-secondary" onClick={onExit}>
          退出批量
        </button>
      </div>
    </div>
  );
}
