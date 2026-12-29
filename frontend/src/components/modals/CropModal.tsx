import { useCallback, useEffect, useRef, useState } from 'react';
import { saveEditedPhotoApi, thumbUrl } from '../../api/client';
import type { MediaItem } from '../../types';

interface CropRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

const RATIOS: Array<{ key: string; label: string; value: number | null }> = [
  { key: 'free', label: '自由', value: null },
  { key: '1', label: '1:1', value: 1 },
  { key: '1.3333', label: '4:3', value: 1.3333 },
  { key: '0.75', label: '3:4', value: 0.75 },
  { key: '1.7778', label: '16:9', value: 1.7778 },
  { key: '0.5625', label: '9:16', value: 0.5625 },
];

interface CropModalProps {
  item: MediaItem | null;
  initialAngle: number;
  onClose: () => void;
  onSaved: (updated: MediaItem) => void;
}

export function CropModal({ item, initialAngle, onClose, onSaved }: CropModalProps) {
  const [ratio, setRatio] = useState<number | null>(null);
  const [angle, setAngle] = useState(initialAngle);
  const [previewSrc, setPreviewSrc] = useState('');
  const [ready, setReady] = useState(false);
  const [cropRect, setCropRect] = useState<CropRect>({ x: 0, y: 0, w: 100, h: 100 });
  const [dimsText, setDimsText] = useState('正在加载高清原图…');
  const [saving, setSaving] = useState(false);

  const imgRef = useRef<HTMLImageElement | null>(null);
  const sourceImgRef = useRef<HTMLImageElement | null>(null);
  const fullFrameNextRef = useRef(false);
  const ratioRef = useRef<number | null>(null);
  ratioRef.current = ratio;
  const dragRef = useRef<{
    type: string;
    startX: number;
    startY: number;
    orig: CropRect;
  } | null>(null);

  const updateDims = useCallback((r: CropRect) => {
    const img = imgRef.current;
    if (img && img.clientWidth > 0 && img.naturalWidth > 0) {
      const sx = img.naturalWidth / img.clientWidth;
      const sy = img.naturalHeight / img.clientHeight;
      setDimsText(`输出尺寸约 ${Math.round(r.w * sx)} × ${Math.round(r.h * sy)} px`);
    }
  }, []);

  const computeRectForRatio = useCallback((targetRatio: number | null): CropRect | null => {
    const img = imgRef.current;
    if (!img || !img.clientWidth || !img.clientHeight) return null;
    const iw = img.clientWidth;
    const ih = img.clientHeight;
    let w = iw * 0.82;
    let h = ih * 0.82;
    if (targetRatio) {
      if (w / h > targetRatio) w = h * targetRatio;
      else h = w / targetRatio;
    }
    return {
      x: Math.round((iw - w) / 2),
      y: Math.round((ih - h) / 2),
      w: Math.round(w),
      h: Math.round(h),
    };
  }, []);

  const renderRotatedPreview = useCallback((srcImg: HTMLImageElement, targetAngle: number, fullFrame: boolean) => {
    const normalized = ((targetAngle % 360) + 360) % 360;
    const sw = srcImg.naturalWidth;
    const sh = srcImg.naturalHeight;
    const swap = normalized === 90 || normalized === 270;
    const c = document.createElement('canvas');
    c.width = swap ? sh : sw;
    c.height = swap ? sw : sh;
    const ctx = c.getContext('2d')!;
    ctx.translate(c.width / 2, c.height / 2);
    ctx.rotate((normalized * Math.PI) / 180);
    ctx.drawImage(srcImg, -sw / 2, -sh / 2);
    fullFrameNextRef.current = fullFrame;
    setPreviewSrc(c.toDataURL('image/jpeg', 0.94));
  }, []);

  useEffect(() => {
    if (!item) return;
    setRatio(null);
    setAngle(initialAngle);
    setPreviewSrc('');
    setReady(false);
    setDimsText('正在加载高清原图…');
    sourceImgRef.current = null;

    let cancelled = false;
    const loader = new Image();
    loader.crossOrigin = 'anonymous';
    loader.onload = () => {
      if (cancelled) return;
      sourceImgRef.current = loader;
      renderRotatedPreview(loader, initialAngle, initialAngle !== 0);
    };
    loader.src = thumbUrl(item, 2400);

    return () => {
      cancelled = true;
    };
  }, [item, initialAngle, renderRotatedPreview]);

  useEffect(() => {
    if (!item) return;

    const onMouseMove = (e: MouseEvent) => {
      const drag = dragRef.current;
      const img = imgRef.current;
      if (!drag || !img) return;
      const iw = img.clientWidth;
      const ih = img.clientHeight;
      const dx = e.clientX - drag.startX;
      const dy = e.clientY - drag.startY;
      const o = drag.orig;
      const MIN = 40;
      let { x, y, w, h } = o;

      if (drag.type === 'move') {
        x = Math.max(0, Math.min(iw - w, o.x + dx));
        y = Math.max(0, Math.min(ih - h, o.y + dy));
      } else {
        const t = drag.type;
        if (t.includes('e')) w = Math.max(MIN, Math.min(iw - o.x, o.w + dx));
        if (t.includes('s')) h = Math.max(MIN, Math.min(ih - o.y, o.h + dy));
        if (t.includes('w')) {
          const nx = Math.max(0, Math.min(o.x + o.w - MIN, o.x + dx));
          w = o.x + o.w - nx;
          x = nx;
        }
        if (t.includes('n')) {
          const ny = Math.max(0, Math.min(o.y + o.h - MIN, o.y + dy));
          h = o.y + o.h - ny;
          y = ny;
        }
        const activeRatio = ratioRef.current;
        if (activeRatio) {
          h = w / activeRatio;
          if (y + h > ih) {
            h = ih - y;
            w = h * activeRatio;
          }
          if (x + w > iw) {
            w = iw - x;
            h = w / activeRatio;
          }
        }
      }

      const next: CropRect = {
        x: Math.round(x),
        y: Math.round(y),
        w: Math.round(w),
        h: Math.round(h),
      };
      setCropRect(next);
      updateDims(next);
    };

    const onMouseUp = () => {
      dragRef.current = null;
    };

    window.addEventListener('mousemove', onMouseMove);
    window.addEventListener('mouseup', onMouseUp);
    return () => {
      window.removeEventListener('mousemove', onMouseMove);
      window.removeEventListener('mouseup', onMouseUp);
    };
  }, [item, updateDims]);

  if (!item) return null;

  const handleImgLoad = () => {
    const img = imgRef.current;
    if (!img) return;
    setReady(true);
    const next = fullFrameNextRef.current
      ? { x: 0, y: 0, w: img.clientWidth, h: img.clientHeight }
      : computeRectForRatio(ratioRef.current);
    if (next) {
      setCropRect(next);
      updateDims(next);
    }
  };

  const handleRotate = (delta: number) => {
    if (!sourceImgRef.current) return;
    const nextAngle = (angle + delta + 360) % 360;
    setAngle(nextAngle);
    renderRotatedPreview(sourceImgRef.current, nextAngle, true);
  };

  const handleFullFrame = () => {
    const img = imgRef.current;
    if (!img || !img.clientWidth) return;
    setRatio(null);
    const next = { x: 0, y: 0, w: img.clientWidth, h: img.clientHeight };
    setCropRect(next);
    updateDims(next);
  };

  const handleSelectRatio = (val: number | null) => {
    setRatio(val);
    const next = computeRectForRatio(val);
    if (next) {
      setCropRect(next);
      updateDims(next);
    }
  };

  const handleSave = async () => {
    const img = imgRef.current;
    if (!img || !img.naturalWidth || !img.clientWidth) return;
    setSaving(true);
    try {
      const sx = img.naturalWidth / img.clientWidth;
      const sy = img.naturalHeight / img.clientHeight;
      const cx = Math.max(0, Math.round(cropRect.x * sx));
      const cy = Math.max(0, Math.round(cropRect.y * sy));
      const cw = Math.max(20, Math.min(img.naturalWidth - cx, Math.round(cropRect.w * sx)));
      const ch = Math.max(20, Math.min(img.naturalHeight - cy, Math.round(cropRect.h * sy)));

      const canvas = document.createElement('canvas');
      canvas.width = cw;
      canvas.height = ch;
      canvas.getContext('2d')!.drawImage(img, cx, cy, cw, ch, 0, 0, cw, ch);

      const blob = await new Promise<Blob | null>((resolve) =>
        canvas.toBlob(resolve, 'image/jpeg', 0.92),
      );
      if (!blob) return;
      const data = await saveEditedPhotoApi(item.id, blob, 'copy');
      if (!data.ok || !data.item) {
        window.alert(`保存裁剪失败：${data.error || '未知错误'}`);
        return;
      }
      onSaved(data.item);
      onClose();
    } finally {
      setSaving(false);
    }
  };

  return (
    <div id="cropModal" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="studio-card crop-modal-card">
        <div className="studio-header">
          <div>
            <h2>✂️ 裁剪与旋转照片</h2>
            <p className="muted" id="cropSubtitle">
              支持 90° 旋转、拖动裁剪框与四角缩放（绝不修改原照片，保存后自动生成新图）
            </p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="crop-toolbar">
          <div className="crop-toolbar-left">
            <div className="segmented" id="cropRatioTabs">
              {RATIOS.map((r) => (
                <button
                  key={r.key}
                  type="button"
                  className={`seg-btn${ratio === r.value ? ' active' : ''}`}
                  onClick={() => handleSelectRatio(r.value)}
                >
                  {r.label}
                </button>
              ))}
            </div>
            <div className="rotate-btns">
              <button
                id="btnRotateLeft"
                type="button"
                className="btn btn-ghost"
                onClick={() => handleRotate(-90)}
              >
                ↺ 左转 90°
              </button>
              <button
                id="btnRotateRight"
                type="button"
                className="btn btn-ghost"
                onClick={() => handleRotate(90)}
              >
                ↻ 右转 90°
              </button>
              <button
                id="btnCropFull"
                type="button"
                className="btn btn-ghost"
                onClick={handleFullFrame}
              >
                全图
              </button>
            </div>
          </div>
          <span id="cropDims" className="status-text">
            {dimsText}
          </span>
        </div>
        <div className="crop-stage" id="cropStage">
          <div className="crop-wrap" id="cropWrap">
            {previewSrc && (
              <img
                ref={imgRef}
                id="cropImg"
                src={previewSrc}
                alt="裁剪预览"
                draggable={false}
                onLoad={handleImgLoad}
              />
            )}
            {ready && (
              <div
                className="crop-box"
                id="cropBox"
                style={{
                  left: `${cropRect.x}px`,
                  top: `${cropRect.y}px`,
                  width: `${cropRect.w}px`,
                  height: `${cropRect.h}px`,
                }}
                onMouseDown={(e) => {
                  e.preventDefault();
                  const handle = (e.target as HTMLElement).dataset?.handle || 'move';
                  dragRef.current = {
                    type: handle,
                    startX: e.clientX,
                    startY: e.clientY,
                    orig: { ...cropRect },
                  };
                }}
              >
                <div className="crop-grid" />
                <span className="crop-handle nw" data-handle="nw" />
                <span className="crop-handle ne" data-handle="ne" />
                <span className="crop-handle sw" data-handle="sw" />
                <span className="crop-handle se" data-handle="se" />
              </div>
            )}
          </div>
        </div>
        <div className="crop-footer">
          <button type="button" className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <div className="crop-footer-right">
            <button
              id="btnCropSaveCopy"
              type="button"
              className="btn btn-primary"
              disabled={saving || !ready}
              onClick={handleSave}
            >
              {saving ? '正在保存…' : '💾 保存新图（保留原图）'}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
