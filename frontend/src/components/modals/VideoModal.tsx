import { useEffect, useRef, useState } from 'react';
import { pollVideoJobApi, startVideoExportApi, uploadBgmApi } from '../../api/client';
import type { BgmItem } from '../../types';

interface VideoModalProps {
  open: boolean;
  year: number;
  title: string;
  subtitle: string;
  bgmList: BgmItem[];
  onAddBgm: (item: BgmItem) => void;
  onClose: () => void;
}

export function VideoModal({
  open,
  year,
  title,
  subtitle,
  bgmList,
  onAddBgm,
  onClose,
}: VideoModalProps) {
  const [scope, setScope] = useState('all_curated');
  const [aspect, setAspect] = useState('16:9');
  const [maxPerSlide, setMaxPerSlide] = useState(0);
  const [bgmPath, setBgmPath] = useState('');
  const [exporting, setExporting] = useState(false);
  const [progress, setProgress] = useState<number | null>(null);
  const [status, setStatus] = useState('');
  const [videoUrl, setVideoUrl] = useState('');
  const [downloadFilename, setDownloadFilename] = useState('');
  const pollTimerRef = useRef<number | null>(null);

  useEffect(() => {
    if (!bgmPath && bgmList.length > 0) {
      setBgmPath(bgmList[0].path);
    }
  }, [bgmList, bgmPath]);

  useEffect(() => {
    return () => {
      if (pollTimerRef.current !== null) {
        window.clearInterval(pollTimerRef.current);
      }
    };
  }, []);

  if (!open) return null;

  const handleStartExport = async () => {
    if (pollTimerRef.current !== null) {
      window.clearInterval(pollTimerRef.current);
      pollTimerRef.current = null;
    }
    setExporting(true);
    setProgress(3);
    setVideoUrl('');
    setDownloadFilename('');
    setStatus('正在分析 BGM 真实鼓点并编排全量分镜…');

    try {
      const data = await startVideoExportApi({
        scope,
        aspect,
        max_per_slide: maxPerSlide,
        title: title.trim() || `我的 ${year} 年度总结`,
        subtitle: subtitle.trim(),
        bgm_path: bgmPath,
      });

      if (!data.ok || !data.job_id) {
        setStatus(`启动失败：${data.error || '未知错误'}`);
        setExporting(false);
        return;
      }

      const sm = data.summary || {};
      setStatus(
        `已锁定 ${sm.days || ''} 天 / ${sm.photos || ''} 张照片 → ${sm.slides || ''} 个卡点镜头（${sm.bpm || ''} BPM），开始硬件渲染…`,
      );

      const jobId = data.job_id;
      pollTimerRef.current = window.setInterval(async () => {
        try {
          const job = await pollVideoJobApi(jobId);
          setProgress(Math.max(5, job.progress || 0));
          if (job.status === 'running') {
            setStatus(
              `正在硬件渲染 1080p 剧场风卡点 MP4（${job.days_count || ''} 天 / ${job.photos_count || ''} 张图 / ${job.slides_count || ''} 镜头）… ${job.progress || 0}%`,
            );
          } else if (job.status === 'done') {
            if (pollTimerRef.current !== null) {
              window.clearInterval(pollTimerRef.current);
              pollTimerRef.current = null;
            }
            setExporting(false);
            setStatus(
              `✅ 卡点视频剪辑完成！大小 ${job.size_mb} MB（${job.days_count} 天 · ${job.photos_count} 张全量收录）`,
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

  const handleUploadBgm = async (file: File | undefined) => {
    if (!file) return;
    const data = await uploadBgmApi(file);
    if (data.ok && data.path && data.name) {
      onAddBgm({ path: data.path, name: data.name });
      setBgmPath(data.path);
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
              复刻 Ave Mujica 暗夜假面剧场视觉 + 真实 BGM 鼓点卡点，全量收录每天照片、具体地点与总结文字
            </p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="studio-body">
          <div className="studio-controls">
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
                  <option value="16:9">16:9 横屏 (1080p 剧场)</option>
                  <option value="9:16">9:16 竖屏 (小红书/视频号)</option>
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
                  <option value="0">不限制（单日全部照片同屏展示）</option>
                  <option value="6">每屏最多 6 张（按屏拆分）</option>
                  <option value="4">每屏最多 4 张（节奏更紧凑）</option>
                </select>
              </label>
            </div>
            <label className="field">
              <span>背景音乐 BGM（自动检测鼓点卡点）</span>
              <select
                id="videoBgm"
                value={bgmPath}
                onChange={(e) => setBgmPath(e.target.value)}
              >
                <option value="">无背景音乐（静音）</option>
                {bgmList.map((it) => (
                  <option key={it.path} value={it.path}>
                    {it.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="field">
              <span>或上传替换其他音频 (.mp3 / .m4a)</span>
              <input
                id="videoBgmUpload"
                type="file"
                accept="audio/*"
                onChange={(e) => handleUploadBgm(e.target.files?.[0])}
              />
            </label>
            <div className="studio-btn-row">
              <button
                id="btnStartVideo"
                type="button"
                className="btn btn-primary"
                disabled={exporting}
                onClick={handleStartExport}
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
                配置好参数后点击「开始一键剪辑 MP4」，渲染完毕可在此直接播放和下载
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
