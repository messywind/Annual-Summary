import { useRef, useState } from 'react';
import type { JournalData, PosterScope, PosterTheme, TimelineData } from '../../types';
import { renderPosterToCanvas } from '../../utils/poster';

interface PosterModalProps {
  open: boolean;
  year: number;
  title: string;
  subtitle: string;
  footer: string;
  timeline: TimelineData | null;
  journal: JournalData;
  onSubtitleChange: (val: string) => void;
  onFooterChange: (val: string) => void;
  onClose: () => void;
}

export function PosterModal({
  open,
  year,
  title,
  subtitle,
  footer,
  timeline,
  journal,
  onSubtitleChange,
  onFooterChange,
  onClose,
}: PosterModalProps) {
  const [scope, setScope] = useState<PosterScope>('journaled_or_starred');
  const [theme, setTheme] = useState<PosterTheme>('warm');
  const [rendering, setRendering] = useState(false);
  const [hasPreview, setHasPreview] = useState(false);
  const [status, setStatus] = useState('');
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  if (!open) return null;

  const handleRender = async () => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    setRendering(true);
    try {
      const result = await renderPosterToCanvas({
        canvas,
        timeline,
        journal,
        year,
        scope,
        theme,
        title: title.trim() || `我的 ${year} 年度总结`,
        subtitle: subtitle.trim(),
        footer: footer.trim() || `${year} · 感谢这一年的每一刻`,
        onProgress: setStatus,
      });
      if (!result) {
        setStatus('当前范围内没有可生成的日期，请先写几条每日总结、精选照片，或选择「全年智能精选」预览！');
        return;
      }
      setHasPreview(true);
      setStatus(`已生成高清长图（${result.width} × ${result.height} px，共收录 ${result.entriesCount} 天）`);
    } finally {
      setRendering(false);
    }
  };

  const handleDownload = () => {
    const canvas = canvasRef.current;
    if (!canvas || !hasPreview) return;
    const a = document.createElement('a');
    a.href = canvas.toDataURL('image/png');
    a.download = `${year}_年度总结长图_${new Date().toISOString().slice(0, 10)}.png`;
    a.click();
  };

  return (
    <div id="posterModal" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="studio-card">
        <div className="studio-header">
          <div>
            <h2>✨ 一键生成 {year} 年度总结长图</h2>
            <p className="muted">将你的年度文字总结与精选照片排版成高清杂志风长图（PNG）</p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="studio-body">
          <div className="studio-controls">
            <label className="field">
              <span>收录范围</span>
              <select
                id="posterScope"
                value={scope}
                onChange={(e) => setScope(e.target.value as PosterScope)}
              >
                <option value="journaled">仅收录已写总结的日期</option>
                <option value="journaled_or_starred">已写总结 或 已精选照片的日期</option>
                <option value="auto_year">全年智能精选（按月挑 18 天，适合快速预览）</option>
              </select>
            </label>
            <label className="field">
              <span>排版风格</span>
              <select
                id="posterTheme"
                value={theme}
                onChange={(e) => setTheme(e.target.value as PosterTheme)}
              >
                <option value="warm">暖纸杂志风（经典米白）</option>
                <option value="dark">暗夜胶片风（深炭流金）</option>
                <option value="clean">极简留白风（纯净白卡）</option>
              </select>
            </label>
            <label className="field">
              <span>副标题</span>
              <input
                id="posterSubtitle"
                type="text"
                value={subtitle}
                onChange={(e) => onSubtitleChange(e.target.value)}
              />
            </label>
            <label className="field">
              <span>结尾寄语</span>
              <input
                id="posterFooter"
                type="text"
                value={footer}
                onChange={(e) => onFooterChange(e.target.value)}
              />
            </label>
            <div className="studio-btn-row">
              <button
                id="btnRenderPoster"
                type="button"
                className="btn btn-primary"
                disabled={rendering}
                onClick={handleRender}
              >
                生成 / 刷新预览
              </button>
              <button
                id="btnDownloadPoster"
                type="button"
                className="btn btn-secondary"
                disabled={!hasPreview || rendering}
                onClick={handleDownload}
              >
                ⬇ 下载高清长图 (PNG)
              </button>
            </div>
            <div id="posterStatus" className="status-text">
              {status}
            </div>
          </div>
          <div className="studio-preview">
            <canvas
              ref={canvasRef}
              id="posterCanvas"
              style={{ display: hasPreview ? 'block' : 'none' }}
            />
            {!hasPreview && (
              <div id="posterPlaceholder" className="preview-placeholder">
                点击「生成 / 刷新预览」即可在此查看高清年度总结长图
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
