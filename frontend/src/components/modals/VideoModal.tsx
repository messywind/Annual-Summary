import { useEffect, useRef, useState } from 'react';
import { pollVideoJobApi, startVideoExportApi } from '../../api/client';

interface VideoModalProps {
  open: boolean;
  year: number;
  title: string;
  subtitle: string;
  outroTitle: string;
  outroSubtitle: string;
  outroStats: string;
  onTitleChange: (val: string) => void;
  onSubtitleChange: (val: string) => void;
  onOutroTitleChange: (val: string) => void;
  onOutroSubtitleChange: (val: string) => void;
  onOutroStatsChange: (val: string) => void;
  onClose: () => void;
}

export function VideoModal({
  open,
  year,
  title,
  subtitle,
  outroTitle,
  outroSubtitle,
  outroStats,
  onTitleChange,
  onSubtitleChange,
  onOutroTitleChange,
  onOutroSubtitleChange,
  onOutroStatsChange,
  onClose,
}: VideoModalProps) {
  const [scope, setScope] = useState('all_curated');
  const [aspect, setAspect] = useState('16:9');
  const [maxPerSlide, setMaxPerSlide] = useState(0);
  const [exporting, setExporting] = useState(false);
  const [progress, setProgress] = useState<number | null>(null);
  const [status, setStatus] = useState('');
  const [videoUrl, setVideoUrl] = useState('');
  const [downloadFilename, setDownloadFilename] = useState('');
  const pollTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (pollTimerRef.current !== null) {
        window.clearInterval(pollTimerRef.current);
      }
    };
  }, []);

  if (!open) return null;

  const handleStartExport = async (previewMode = false) => {
    if (pollTimerRef.current !== null) {
      window.clearInterval(pollTimerRef.current);
      pollTimerRef.current = null;
    }
    setExporting(true);
    setProgress(3);
    setVideoUrl('');
    setDownloadFilename('');
    setStatus(
      previewMode
        ? `正在随机抽取 4 个代表性日子生成 ${aspect} 快速预览（开头 + 4幕 + 结尾，约 19 秒）…`
        : '正在按《天球(そら)のMúsica》精编小节强拍编排全量分镜…',
    );

    try {
      const data = await startVideoExportApi({
        scope,
        aspect,
        max_per_slide: maxPerSlide,
        title: title.trim() || `我的 ${year} 年度总结`,
        subtitle: subtitle.trim(),
        outro_title: outroTitle.trim() || `${year} · 终幕致谢`,
        outro_subtitle: outroSubtitle.trim(),
        outro_stats: outroStats.trim(),
        preview_mode: previewMode,
      });

      if (!data.ok || !data.job_id) {
        setStatus(`启动失败：${data.error || '未知错误'}`);
        setExporting(false);
        return;
      }

      const sm = data.summary || {};
      setStatus(
        previewMode
          ? `⚡ 快速预览已就绪：随机抽取 ${sm.days || 4} 天 / ${sm.photos || ''} 张照片（${aspect}），开始极速渲染…`
          : `已锁定 ${sm.days || ''} 天 / ${sm.photos || ''} 张照片 → ${sm.slides || ''} 个镜头，开始硬件渲染…`,
      );

      const jobId = data.job_id;
      pollTimerRef.current = window.setInterval(async () => {
        try {
          const job = await pollVideoJobApi(jobId);
          setProgress(Math.max(5, job.progress || 0));
          if (job.status === 'running') {
            setStatus(
              previewMode
                ? `⚡ 正在极速渲染 ${aspect} 快速预览 MP4（开头 + ${job.days_count || 4} 天 + 结尾）… ${job.progress || 0}%`
                : `正在硬件渲染 1080p 剧场风卡点 MP4（${job.days_count || ''} 天 / ${job.photos_count || ''} 张图 / ${job.slides_count || ''} 镜头）… ${job.progress || 0}%`,
            );
          } else if (job.status === 'done') {
            if (pollTimerRef.current !== null) {
              window.clearInterval(pollTimerRef.current);
              pollTimerRef.current = null;
            }
            setExporting(false);
            setStatus(
              previewMode
                ? `⚡ 快速预览渲染完成！大小 ${job.size_mb} MB（${aspect} · 开头 + 随机 ${job.days_count} 天 + 结尾）`
                : `✅ 卡点视频剪辑完成！大小 ${job.size_mb} MB（${job.days_count} 天 · ${job.photos_count} 张全量收录）`,
            );
            setVideoUrl(job.url || '');
            setDownloadFilename(job.filename || `${year}_annual_summary.mp4`);
          } else {
            if (pollTimerRef.current !== null) {
              window.clearInterval(pollTimerRef.current);
              pollTimerRef.current = null;
            }
            setExporting(false);
            setStatus(`❌ 渲染失败：${job.error || '未知错误'}`);
          }
        } catch {
          if (pollTimerRef.current !== null) {
            window.clearInterval(pollTimerRef.current);
            pollTimerRef.current = null;
          }
          setExporting(false);
          setStatus('❌ 查询渲染进度失败，请检查本地服务');
        }
      }, 1200);
    } catch {
      setStatus('❌ 无法连接到本地服务');
      setExporting(false);
    }
  };

  return (
    <div id="videoModal" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="studio-card">
        <div className="studio-header">
          <div>
            <h2>🎬 {year} 年度总结 · 博客剧场风卡点视频</h2>
            <p className="muted">
              歌词投在舞台背幕上，前景字幕随演唱扫亮；照片按乐段切镜，底部保留日期时间线。
            </p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="studio-body">
          <div className="studio-controls">
            <div className="locked-bgm-card">
              <div className="locked-bgm-title">🎵 Ave Mujica - 天球(そら)のMúsica</div>
              <div className="locked-bgm-meta">
                190 / 196 BPM 分段卡点 · 歌词跟随原曲时间轴
              </div>
            </div>

            <label className="field">
              <span>收录范围（全量）</span>
              <select
                id="videoScope"
                value={scope}
                onChange={(e) => setScope(e.target.value)}
              >
                <option value="all_curated">全部已写总结或已保留照片的日期（全量收录）</option>
                <option value="journaled">仅收录已写标题/总结文字的日期</option>
              </select>
            </label>

            <div className="field-row">
              <label className="field">
                <span>画面比例</span>
                <select
                  id="videoAspect"
                  value={aspect}
                  onChange={(e) => setAspect(e.target.value)}
                >
                  <option value="16:9">16:9 横屏 (1080p · 60 fps)</option>
                  <option value="9:16">9:16 竖屏 (1080p · 60 fps)</option>
                </select>
              </label>
              <label className="field">
                <span>每屏拼贴密度</span>
                <select
                  id="videoMaxPerSlide"
                  value={String(maxPerSlide)}
                  onChange={(e) => {
                    const parsed = parseInt(e.target.value, 10);
                    setMaxPerSlide(Number.isNaN(parsed) ? 0 : parsed);
                  }}
                >
                  <option value="0">不限制（全部同屏）</option>
                  <option value="6">最多 6 张 / 屏</option>
                  <option value="4">最多 4 张 / 屏</option>
                </select>
              </label>
            </div>

            <div className="studio-section-divider">开场幕布文字（自动保存）</div>
            <label className="field">
              <span>开头主标题</span>
              <input
                type="text"
                value={title}
                onChange={(e) => onTitleChange(e.target.value)}
                placeholder={`我的 ${year} 年度总结`}
              />
            </label>
            <label className="field">
              <span>开头副标题</span>
              <input
                type="text"
                value={subtitle}
                onChange={(e) => onSubtitleChange(e.target.value)}
                placeholder="光影为序，记录这一年的每一次出发与相遇"
              />
            </label>

            <div className="studio-section-divider">终幕致谢文字（自动保存）</div>
            <label className="field">
              <span>结尾主标题</span>
              <input
                type="text"
                value={outroTitle}
                onChange={(e) => onOutroTitleChange(e.target.value)}
                placeholder={`${year} · 终幕致谢`}
              />
            </label>
            <label className="field">
              <span>结尾副标题</span>
              <input
                type="text"
                value={outroSubtitle}
                onChange={(e) => onOutroSubtitleChange(e.target.value)}
                placeholder="愿下一幕的星光与旅程，依然炽热"
              />
            </label>
            <label className="field">
              <span>结尾落款</span>
              <input
                type="text"
                value={outroStats}
                onChange={(e) => onOutroStatsChange(e.target.value)}
                placeholder={`未完待续 · ${year + 1} 见`}
              />
            </label>

            <div className="studio-btn-row">
              <button
                id="btnQuickPreviewVideo"
                type="button"
                className="btn btn-secondary"
                disabled={exporting}
                onClick={() => handleStartExport(true)}
              >
                ⚡ 快速预览（开头+4天+结尾）
              </button>
              <button
                id="btnStartVideo"
                type="button"
                className="btn btn-primary"
                disabled={exporting}
                onClick={() => handleStartExport(false)}
              >
                🎬 开始全量卡点剪辑 MP4
              </button>
              {videoUrl && (
                <a
                  id="btnDownloadVideo"
                  className="btn btn-secondary"
                  href={`${videoUrl}?download=1`}
                  download={downloadFilename}
                >
                  ⬇ 下载 MP4 视频
                </a>
              )}
            </div>
            {progress !== null && (
              <div id="videoProgressWrap" className="progress-wrap">
                <div className="progress-bar">
                  <div
                    id="videoProgressFill"
                    className="progress-fill"
                    style={{ width: `${progress}%` }}
                  />
                </div>
                <div id="videoStatus" className="status-text">
                  {status}
                </div>
              </div>
            )}
          </div>
          <div className="studio-preview video-preview-box">
            {videoUrl ? (
              <video id="videoPlayer" src={videoUrl} controls playsInline />
            ) : (
              <div id="videoPlaceholder" className="preview-placeholder">
                确认开场与终幕文字后点击「开始全量卡点剪辑 MP4」，渲染完毕可在此直接播放和下载
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
