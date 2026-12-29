import type { ToastState } from '../types';

interface ToastProps {
  toast: ToastState;
  onUndo: () => void;
}

export function Toast({ toast, onUndo }: ToastProps) {
  if (!toast.visible) return null;
  return (
    <div id="undoToast" className="undo-toast">
      <span id="undoToastMsg">{toast.message}</span>
      {toast.showUndo && (
        <button id="undoToastBtn" type="button" className="undo-btn" onClick={onUndo}>
          撤销
        </button>
      )}
    </div>
  );
}
