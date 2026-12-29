import { useEffect } from 'react';
import { mediaUrl, thumbUrl } from '../../api/client';
import type { MediaItem } from '../../types';
import { parseLocationList } from '../../utils/locations';

interface LightboxModalProps {
  items: MediaItem[];
  index: number;
  isStarred: (date: string, itemId: string) => boolean;
  dayLocation: string;
  onClose: () => void;
  onPrev: () => void;
  onNext: () => void;
  onToggleLocation: (item: MediaItem) => void;
  onOpenMosaic: (item: MediaItem) => void;
  onOpenRotate: (item: MediaItem) => void;
  onOpenCrop: (item: MediaItem) => void;
  onDelete: (item: MediaItem) => void;
  onToggleStar: (item: MediaItem) => void;
}

export function LightboxModal({
  items,
  index,
  isStarred,
  dayLocation,
  onClose,
  onPrev,
  onNext,
  onToggleLocation,
  onOpenMosaic,
  onOpenRotate,
  onOpenCrop,
  onDelete,
  onToggleStar,
}: LightboxModalProps) {
  const item = items[index];

  useEffect(() => {
    if (!item) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
      else if (e.key === 'ArrowLeft') onPrev();
      else if (e.key === 'ArrowRight') onNext();
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [item, onClose, onPrev, onNext]);

  if (!item) return null;

  const starred = isStarred(item.date, item.id);
  const locList = parseLocationList(dayLocation);
  const locAlreadyIn = !!(item.apple_location && locList.includes(item.apple_location));

  return (
    <div id="lightbox" className="modal" role="dialog" aria-modal="true">
      <div className="modal-backdrop" onClick={onClose} />
      <div className="lightbox-card">
        <button type="button" className="modal-close" onClick={onClose}>
          ✕
        </button>
        <div className="lightbox-media" id="lightboxMedia">
          {item.kind === 'video' ? (
            <video key={item.id} src={mediaUrl(item.id)} controls autoPlay playsInline />
          ) : (
            <img
              key={`${item.id}-${item.v || 0}`}
              src={thumbUrl(item, 1400)}
              alt={item.filename}
            />
          )}
        </div>
        <div className="lightbox-bar">
          <div className="lightbox-meta" id="lightboxMeta">
            {item.date} {item.time}
            {item.apple_location ? ` · 📍 ${item.apple_location}` : ''} · {item.filename}
          </div>
          <div className="lightbox-actions">
            {item.apple_location && (
              <button
                id="lbSetLocBtn"
                type="button"
                className="btn btn-secondary"
                title={
                  locAlreadyIn
                    ? `点击从 ${item.date} 的地点中移除 ${item.apple_location}`
                    : `将 ${item.apple_location} 加入 ${item.date} 的地点（支持多选）`
                }
                onClick={() => onToggleLocation(item)}
              >
                {locAlreadyIn ? '📍 已在当天地点' : '📍 加入当天地点'}
              </button>
            )}
            <button
              id="lbMosaicBtn"
              type="button"
              className="btn btn-secondary"
              onClick={() => onOpenMosaic(item)}
            >
              🟦 打码
            </button>
            <button
              id="lbRotateBtn"
              type="button"
              className="btn btn-secondary"
              onClick={() => onOpenRotate(item)}
            >
              ↻ 旋转
            </button>
            <button
              id="lbCropBtn"
              type="button"
              className="btn btn-secondary"
              onClick={() => onOpenCrop(item)}
            >
              ✂️ 裁剪
            </button>
            <button
              id="lbDeleteBtn"
              type="button"
              className="btn btn-danger-ghost"
              onClick={() => onDelete(item)}
            >
              🗑️ 删除
            </button>
            <button
              id="lbStarBtn"
              type="button"
              className="btn btn-secondary"
              onClick={() => onToggleStar(item)}
            >
              {starred ? '★ 已精选（点击取消）' : '☆ 精选入年度总结'}
            </button>
            <button id="lbPrev" type="button" className="btn btn-ghost" onClick={onPrev}>
              ← 上一张
            </button>
            <button id="lbNext" type="button" className="btn btn-ghost" onClick={onNext}>
              下一张 →
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
