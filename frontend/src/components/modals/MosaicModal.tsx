import { useEffect, useRef, useState } from 'react';
import { saveEditedPhotoApi, thumbUrl } from '../../api/client';
import type { MediaItem } from '../../types';

type MosaicTool = 'brush' | 'rect';
type MosaicStyle = 'pixel' | 'blur';
type MosaicSize = 'sm' | 'md' | 'lg';

interface MosaicModalProps {
  item: MediaItem | null;
  onClose: () => void;
  onSaved: (updated: MediaItem) => void;
}

export function MosaicModal({ item, onClose, onSaved }: MosaicModalProps) {
  const [tool, setTool] = useState<MosaicTool>('brush');
  const [style, setStyle] = useState<MosaicStyle>('pixel');
  const [size, setSize] = useState<MosaicSize>('md');
  const [historyLen, setHistoryLen] = useState(0);
  const [saving, setSaving] = useState(false);
  const [rectBox, setRectBox] = useState<{
    left: number;
    top: number;
    width: number;
    height: number;
  } | null>(null);

  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const origImgRef = useRef<HTMLImageElement | null>(null);
  const pixelCanvasRef = useRef<HTMLCanvasElement | null>(null);
  const blurCanvasRef = useRef<HTMLCanvasElement | null>(null);
  const historyRef = useRef<HTMLCanvasElement[]>([]);
  const drawingRef = useRef(false);
  const rectStartRef = useRef<{ x: number; y: number; cssX: number; cssY: number } | null>(null);

  const toolRef = useRef(tool);
  toolRef.current = tool;
  const styleRef = useRef(style);
  styleRef.current = style;
  const sizeRef = useRef(size);
  sizeRef.current = size;

  const buildEffectLayers = (srcImg: HTMLImageElement, targetSize: MosaicSize) => {
    const w = srcImg.naturalWidth;
    const h = srcImg.naturalHeight;
    const maxDim = Math.max(w, h);
    const blockFactor = targetSize === 'sm' ? 0.012 : targetSize === 'lg' ? 0.032 : 0.02;
    const blockPx = Math.max(8, Math.round(maxDim * blockFactor));

    const pSmall = document.createElement('canvas');
    pSmall.width = Math.max(1, Math.round(w / blockPx));
    pSmall.height = Math.max(1, Math.round(h / blockPx));
    pSmall.getContext('2d')!.drawImage(srcImg, 0, 0, pSmall.width, pSmall.height);

    const pFull = document.createElement('canvas');
    pFull.width = w;
    pFull.height = h;
    const pfCtx = pFull.getContext('2d')!;
    pfCtx.imageSmoothingEnabled = false;
    pfCtx.drawImage(pSmall, 0, 0, w, h);
    pixelCanvasRef.current = pFull;

    const blurPx = Math.max(
      10,
      Math.round(maxDim * (targetSize === 'sm' ? 0.012 : targetSize === 'lg' ? 0.035 : 0.022)),
    );
    const bFull = document.createElement('canvas');
    bFull.width = w;
    bFull.height = h;
    const bfCtx = bFull.getContext('2d')!;
    bfCtx.filter = `blur(${blurPx}px)`;
    bfCtx.drawImage(srcImg, 0, 0, w, h);
    bfCtx.filter = 'none';
    blurCanvasRef.current = bFull;
  };

  useEffect(() => {
    if (!item) return;
    historyRef.current = [];
    setHistoryLen(0);
    setRectBox(null);
    drawingRef.current = false;
    rectStartRef.current = null;
    origImgRef.current = null;

    let cancelled = false;
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      if (cancelled) return;
      origImgRef.current = img;
      const c = canvasRef.current;
      if (!c) return;
      c.width = img.naturalWidth;
      c.height = img.naturalHeight;
      c.getContext('2d')!.drawImage(img, 0, 0);
      buildEffectLayers(img, sizeRef.current);
    };
    img.src = thumbUrl(item, 2400);

    return () => {
      cancelled = true;
    };
  }, [item]);

  useEffect(() => {
    if (origImgRef.current) {
      buildEffectLayers(origImgRef.current, size);
    }
  }, [size]);

  useEffect(() => {
    if (!item) return;

    const getCoords = (e: MouseEvent) => {
      const c = canvasRef.current!;
      const rect = c.getBoundingClientRect();
      const sx = c.width / rect.width;
      const sy = c.height / rect.height;
      return {
        x: (e.clientX - rect.left) * sx,
        y: (e.clientY - rect.top) * sy,
        cssX: e.clientX - rect.left,
        cssY: e.clientY - rect.top,
      };
    };

    const getEffect = () =>
      styleRef.current === 'blur' ? blurCanvasRef.current : pixelCanvasRef.current;

    const paintCircle = (cx: number, cy: number) => {
      const c = canvasRef.current;
      const effect = getEffect();
      if (!c || !effect) return;
      const sz = sizeRef.current;
      const radius = Math.max(
        16,
        Math.round(Math.max(c.width, c.height) * (sz === 'sm' ? 0.022 : sz === 'lg' ? 0.058 : 0.038)),
      );
      const ctx = c.getContext('2d')!;
      ctx.save();
      ctx.beginPath();
      ctx.arc(cx, cy, radius, 0, Math.PI * 2);
      ctx.clip();
      ctx.drawImage(effect, 0, 0);
      ctx.restore();
    };

    const paintRect = (x1: number, y1: number, x2: number, y2: number) => {
      const c = canvasRef.current;
      const effect = getEffect();
      if (!c || !effect) return;
      const x = Math.min(x1, x2);
      const y = Math.min(y1, y2);
      const w = Math.abs(x2 - x1);
      const h = Math.abs(y2 - y1);
      if (w < 4 || h < 4) return;
      const ctx = c.getContext('2d')!;
      ctx.save();
      ctx.beginPath();
      ctx.rect(x, y, w, h);
      ctx.clip();
      ctx.drawImage(effect, 0, 0);
      ctx.restore();
    };

    const onMouseMove = (e: MouseEvent) => {
      if (!drawingRef.current || !canvasRef.current) return;
      const pt = getCoords(e);
      if (toolRef.current === 'brush') {
        paintCircle(pt.x, pt.y);
      } else if (rectStartRef.current) {
        const s = rectStartRef.current;
        setRectBox({
          left: Math.min(s.cssX, pt.cssX),
          top: Math.min(s.cssY, pt.cssY),
          width: Math.abs(pt.cssX - s.cssX),
          height: Math.abs(pt.cssY - s.cssY),
        });
      }
    };

    const onMouseUp = (e: MouseEvent) => {
      if (!drawingRef.current) return;
      drawingRef.current = false;
      if (toolRef.current === 'rect' && rectStartRef.current && canvasRef.current) {
        const pt = getCoords(e);
        paintRect(rectStartRef.current.x, rectStartRef.current.y, pt.x, pt.y);
        rectStartRef.current = null;
        setRectBox(null);
      }
    };

    window.addEventListener('mousemove', onMouseMove);
    window.addEventListener('mouseup', onMouseUp);
    return () => {
      window.removeEventListener('mousemove', onMouseMove);
      window.removeEventListener('mouseup', onMouseUp);
    };
  }, [item]);

  if (!item) return null;

  const pushHistory = () => {
    const c = canvasRef.current;
    if (!c) return;
    const snap = document.createElement('canvas');
    snap.width = c.width;
    snap.height = c.height;
    snap.getContext('2d')!.drawImage(c, 0, 0);
    historyRef.current.push(snap);
    if (historyRef.current.length > 20) historyRef.current.shift();
    setHistoryLen(historyRef.current.length);
  };

  const handleCanvasMouseDown = (e: React.MouseEvent<HTMLCanvasElement>) => {
    if (!origImgRef.current || e.button !== 0 || !canvasRef.current) return;
    e.preventDefault();
    pushHistory();
    drawingRef.current = true;
    const c = canvasRef.current;
    const rect = c.getBoundingClientRect();
    const pt = {
      x: ((e.clientX - rect.left) * c.width) / rect.width,
      y: ((e.clientY - rect.top) * c.height) / rect.height,
      cssX: e.clientX - rect.left,
      cssY: e.clientY - rect.top,
    };

    if (tool === 'brush') {
      const effect = style === 'blur' ? blurCanvasRef.current : pixelCanvasRef.current;
      if (effect) {
        const radius = Math.max(
          16,
          Math.round(
            Math.max(c.width, c.height) * (size === 'sm' ? 0.022 : size === 'lg' ? 0.058 : 0.038),
          ),
        );
        const ctx = c.getContext('2d')!;
        ctx.save();
        ctx.beginPath();
        ctx.arc(pt.x, pt.y, radius, 0, Math.PI * 2);
        ctx.clip();
        ctx.drawImage(effect, 0, 0);
        ctx.restore();
      }
    } else {
      rectStartRef.current = pt;
      setRectBox({ left: pt.cssX, top: pt.cssY, width: 0, height: 0 });
    }
  };

  const handleUndo = () => {
    const prev = historyRef.current.pop();
    if (!prev || !canvasRef.current) return;
    canvasRef.current.getContext('2d')!.drawImage(prev, 0, 0);
    setHistoryLen(historyRef.current.length);
  };

  const handleReset = () => {
    if (!origImgRef.current || !canvasRef.current) return;
    pushHistory();
    canvasRef.current.getContext('2d')!.drawImage(origImgRef.current, 0, 0);
  };

  const handleSave = async () => {
    const c = canvasRef.current;
    if (!c || !c.width) return;
    setSaving(true);
    try {
      const blob = await new Promise<Blob | null>((resolve) =>
        c.toBlob(resolve, 'image/jpeg', 0.92),
      );
      if (!blob) return;
      const data = await saveEditedPhotoApi(item.id, blob);
      if (!data.ok || !data.item) {
        window.alert(`保存打码失败：${data.error || '未知错误'}`);
        return;
      }
      onSaved(data.item);
      onClose();
    } finally {
      setSaving(false);
    }
  };

  return (
    <div id="mosaicModal" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="studio-card crop-modal-card">
        <div className="studio-header">
          <div>
            <h2>🟦 图片打码（无损）</h2>
            <p className="muted">
              按住鼠标涂抹或框选需要打码的区域（绝不修改原照片，保存后自动替换展示）
            </p>
          </div>
          <button type="button" className="modal-close" onClick={onClose}>
            ✕
          </button>
        </div>
        <div className="crop-toolbar">
          <div className="crop-toolbar-left">
            <div className="segmented" id="mosaicToolTabs">
              <button
                type="button"
                className={`seg-btn${tool === 'brush' ? ' active' : ''}`}
                onClick={() => setTool('brush')}
              >
                🖌️ 涂抹
              </button>
              <button
                type="button"
                className={`seg-btn${tool === 'rect' ? ' active' : ''}`}
                onClick={() => setTool('rect')}
              >
                ⬜ 框选
              </button>
            </div>
            <div className="segmented" id="mosaicStyleTabs">
              <button
                type="button"
                className={`seg-btn${style === 'pixel' ? ' active' : ''}`}
                onClick={() => setStyle('pixel')}
              >
                马赛克
              </button>
              <button
                type="button"
                className={`seg-btn${style === 'blur' ? ' active' : ''}`}
                onClick={() => setStyle('blur')}
              >
                模糊
              </button>
            </div>
            <div className="segmented" id="mosaicSizeTabs">
              {(['sm', 'md', 'lg'] as MosaicSize[]).map((sz) => (
                <button
                  key={sz}
                  type="button"
                  className={`seg-btn${size === sz ? ' active' : ''}`}
                  onClick={() => setSize(sz)}
                >
                  {sz === 'sm' ? '小' : sz === 'md' ? '中' : '大'}
                </button>
              ))}
            </div>
          </div>
          <div className="rotate-btns">
            <button
              id="btnMosaicUndo"
              type="button"
              className="btn btn-ghost"
              disabled={historyLen === 0}
              onClick={handleUndo}
            >
              ↩️ 撤销
            </button>
            <button
              id="btnMosaicReset"
              type="button"
              className="btn btn-ghost"
              onClick={handleReset}
            >
              重置
            </button>
          </div>
        </div>
        <div className="crop-stage mosaic-stage" id="mosaicStage">
          <div className="mosaic-wrap">
            <canvas ref={canvasRef} id="mosaicCanvas" onMouseDown={handleCanvasMouseDown} />
            {rectBox && (
              <div
                id="mosaicRectPreview"
                className="mosaic-rect-preview"
                style={{
                  left: `${rectBox.left}px`,
                  top: `${rectBox.top}px`,
                  width: `${rectBox.width}px`,
                  height: `${rectBox.height}px`,
                }}
              />
            )}
          </div>
        </div>
        <div className="crop-footer">
          <button type="button" className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <div className="crop-footer-right">
            <button
              id="btnMosaicSave"
              type="button"
              className="btn btn-primary"
              disabled={saving}
              onClick={handleSave}
            >
              {saving ? '正在保存…' : '💾 保存打码（不影响原图）'}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
