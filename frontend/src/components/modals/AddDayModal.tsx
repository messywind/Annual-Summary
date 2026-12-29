import { useEffect, useRef, useState } from 'react';

interface AddDayModalProps {
  open: boolean;
  year: number;
  onClose: () => void;
  onConfirm: (date: string, title: string) => Promise<string | null>;
}

export function AddDayModal({ open, year, onClose, onConfirm }: AddDayModalProps) {
  const [date, setDate] = useState(`${year}-12-31`);
  const [title, setTitle] = useState('');
  const [error, setError] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const dateInputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    if (open) {
      setDate(`${year}-12-31`);
      setError('');
      requestAnimationFrame(() => dateInputRef.current?.focus());
    }
  }, [open, year]);

  if (!open) return null;

  const handleSubmit = async () => {
    const trimmedDate = date.trim();
    const trimmedTitle = title.trim();
    if (!new RegExp(`^${year}-\\d{2}-\\d{2}$`).test(trimmedDate)) {
      setError(`请选择 ${year} 年内的有效日期`);
      return;
    }
    setError('');
    setSubmitting(true);
    try {
      const errMsg = await onConfirm(trimmedDate, trimmedTitle);
      if (errMsg) {
        setError(errMsg);
      } else {
        setTitle('');
        onClose();
      }
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div id="addDayModal" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="mini-modal-card">
        <div className="studio-header">
          <div>
            <h2>📅 添加自定义日期</h2>
            <p className="muted">
              为原本没有照片的 {year} 年日期新建时间轴节点，添加后可直接写总结或粘贴照片
            </p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="mini-modal-body">
          <label className="field">
            <span>选择 {year} 年日期</span>
            <input
              ref={dateInputRef}
              id="addDayDate"
              type="date"
              min={`${year}-01-01`}
              max={`${year}-12-31`}
              value={date}
              onChange={(e) => setDate(e.target.value)}
            />
          </label>
          <label className="field">
            <span>当日标题（可选）</span>
            <input
              id="addDayTitle"
              type="text"
              placeholder="例如：跨年、搬新家、某个难忘的一天…"
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter') handleSubmit();
              }}
            />
          </label>
          <div id="addDayError" className="status-text" style={{ color: '#dc2626' }}>
            {error}
          </div>
          <div className="mini-modal-actions">
            <button type="button" className="btn btn-secondary" onClick={onClose}>
              取消
            </button>
            <button
              id="btnConfirmAddDay"
              type="button"
              className="btn btn-primary"
              disabled={submitting}
              onClick={handleSubmit}
            >
              添加并跳转
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
