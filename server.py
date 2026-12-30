import os
import re
import json
import uuid
import sqlite3
import mimetypes
import threading
import subprocess
from datetime import datetime
from urllib.parse import urlparse, parse_qs, unquote
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from config import load_config

CFG = load_config()
YEAR = CFG['year']
ROOT = os.path.dirname(os.path.abspath(__file__))
WEB_DIR = os.path.join(ROOT, 'web')
DATA_DIR = os.path.join(ROOT, 'data')
CACHE_DIR = os.path.join(ROOT, 'cache', 'thumbs')
EXPORT_DIR = os.path.join(ROOT, 'exports')
EDITED_DIR = os.path.join(DATA_DIR, 'edited_photos')
BGM_UPLOAD_DIR = os.path.join(ROOT, 'cache', 'bgm')
TIMELINE_PATH = os.path.join(DATA_DIR, 'timeline.json')
JOURNAL_PATH = os.path.join(DATA_DIR, 'journal.json')
JOURNAL_DB_PATH = os.path.join(DATA_DIR, 'journal.db')
EXTERNAL_BACKUP_PATH = CFG['backup_json_path']
TRASH_DIR = CFG['trash_dir']
PHOTOS_DIR = CFG['photos_dir']
THUMB_BIN = os.path.join(ROOT, 'tools', 'thumb_gen')
VIDEO_BIN = os.path.join(ROOT, 'tools', 'video_maker')
TIMELINE_LOCK = threading.Lock()
DELETED_HISTORY = {}
DELETED_BATCHES = {}

os.makedirs(DATA_DIR, exist_ok=True)
os.makedirs(CACHE_DIR, exist_ok=True)
os.makedirs(EXPORT_DIR, exist_ok=True)
os.makedirs(EDITED_DIR, exist_ok=True)
os.makedirs(BGM_UPLOAD_DIR, exist_ok=True)

# In-memory lookup map: item_id -> item dict
ITEM_MAP = {}
TIMELINE_CACHE = None
THUMB_LOCKS = {}
THUMB_LOCKS_GUARD = threading.Lock()
THUMB_SEMA = threading.Semaphore(4)
JOURNAL_LOCK = threading.Lock()
VIDEO_JOBS = {}

def _journal_nonempty_dates():
    dates = set()
    try:
        j = load_journal()
        for dt, d in (j.get('days') or {}).items():
            if (d.get('title') or '').strip() or (d.get('text') or '').strip() or (d.get('location') or '').strip():
                dates.add(dt)
    except Exception:
        pass
    return dates


def _ensure_journal_days_in_timeline(data):
    """Ensure every day with written journal content stays visible in timeline even if all its photos were deleted."""
    if not data or 'days' not in data:
        return data
    existing = {d['date'] for d in data['days']}
    weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
    added = False
    for dt_str in sorted(_journal_nonempty_dates()):
        if dt_str not in existing and re.match(rf'^{YEAR}-\d{{2}}-\d{{2}}$', dt_str):
            dt_obj = datetime.strptime(dt_str, '%Y-%m-%d')
            data['days'].append({
                'date': dt_str,
                'month': int(dt_str[5:7]),
                'weekday': weekdays[dt_obj.weekday()],
                'top_tags': ['文字记录'],
                'total_count': 0,
                'custom': True,
                'day': [],
                'night': [],
            })
            existing.add(dt_str)
            added = True
    if added:
        data['days'].sort(key=lambda x: x['date'])
        data.setdefault('stats', {})['total_days'] = len(data['days'])
    return data


def load_timeline():
    global TIMELINE_CACHE, ITEM_MAP
    if not os.path.exists(TIMELINE_PATH):
        TIMELINE_CACHE = _ensure_journal_days_in_timeline(
            {'stats': {'total_days': 0, 'total_items': 0, 'photos': 0, 'videos': 0, 'places': []}, 'days': []}
        )
        ITEM_MAP = {}
        return TIMELINE_CACHE
    with open(TIMELINE_PATH, 'r', encoding='utf-8') as f:
        data = json.load(f)
    _ensure_journal_days_in_timeline(data)
    m = {}
    for d in data.get('days', []):
        for it in d.get('day', []):
            m[it['id']] = it
        for it in d.get('night', []):
            m[it['id']] = it
    TIMELINE_CACHE = data
    ITEM_MAP = m
    return data

DEFAULT_META = {
    'title': CFG['title'],
    'subtitle': CFG['subtitle'],
    'footer': CFG['footer'],
}

def _get_db():
    conn = sqlite3.connect(JOURNAL_DB_PATH, timeout=30)
    conn.execute('PRAGMA journal_mode=WAL')
    conn.execute('PRAGMA synchronous=NORMAL')
    return conn

def init_journal_db():
    with JOURNAL_LOCK:
        conn = _get_db()
        conn.execute('CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT)')
        conn.execute('''
            CREATE TABLE IF NOT EXISTS days (
                date TEXT PRIMARY KEY,
                title TEXT NOT NULL DEFAULT '',
                text TEXT NOT NULL DEFAULT '',
                starred TEXT NOT NULL DEFAULT '[]',
                updated_at TEXT NOT NULL DEFAULT '',
                location TEXT NOT NULL DEFAULT ''
            )
        ''')
        # Safe migration for existing DBs without location / hidden columns
        try:
            conn.execute("ALTER TABLE days ADD COLUMN location TEXT NOT NULL DEFAULT ''")
        except sqlite3.OperationalError:
            pass
        try:
            conn.execute("ALTER TABLE days ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0")
        except sqlite3.OperationalError:
            pass
        # Migrate existing journal JSON (or configured external backup) if DB is empty
        cnt = conn.execute('SELECT COUNT(*) FROM days').fetchone()[0]
        mcnt = conn.execute('SELECT COUNT(*) FROM meta').fetchone()[0]
        src_json = JOURNAL_PATH if os.path.exists(JOURNAL_PATH) else (
            EXTERNAL_BACKUP_PATH if EXTERNAL_BACKUP_PATH and os.path.exists(EXTERNAL_BACKUP_PATH) else ''
        )
        if cnt == 0 and mcnt == 0 and src_json:
            try:
                with open(src_json, 'r', encoding='utf-8') as f:
                    old = json.load(f)
                for k, v in (old.get('meta') or {}).items():
                    conn.execute('INSERT OR REPLACE INTO meta(k, v) VALUES(?, ?)', (k, str(v)))
                now = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
                for date, d in (old.get('days') or {}).items():
                    conn.execute(
                        'INSERT OR REPLACE INTO days(date, title, text, starred, updated_at, location, hidden) VALUES(?, ?, ?, ?, ?, ?, ?)',
                        (
                            date,
                            d.get('title') or '',
                            d.get('text') or '',
                            json.dumps(d.get('starred') or [], ensure_ascii=False),
                            d.get('updated_at') or now,
                            d.get('location') or '',
                            1 if d.get('hidden') else 0,
                        )
                    )
            except Exception as e:
                print('Journal JSON migration warning:', e, flush=True)
        conn.commit()
        conn.close()

def _read_journal_unlocked():
    conn = _get_db()
    meta = dict(DEFAULT_META)
    for k, v in conn.execute('SELECT k, v FROM meta').fetchall():
        meta[k] = v
    days = {}
    for date, title, text, starred_json, updated_at, location, hidden in conn.execute(
        'SELECT date, title, text, starred, updated_at, location, hidden FROM days ORDER BY date ASC'
    ).fetchall():
        try:
            starred = json.loads(starred_json) if starred_json else []
        except Exception:
            starred = []
        days[date] = {
            'title': title,
            'text': text,
            'starred': starred,
            'updated_at': updated_at,
            'location': location or '',
            'hidden': bool(hidden),
        }
    conn.close()
    return {'meta': meta, 'days': days}

def _mirror_json_unlocked(snapshot):
    raw = json.dumps(snapshot, ensure_ascii=False, indent=2)
    tmp = JOURNAL_PATH + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        f.write(raw)
    os.replace(tmp, JOURNAL_PATH)
    # Optional mirror to external backup path if configured and mounted
    if EXTERNAL_BACKUP_PATH:
        ext_dir = os.path.dirname(EXTERNAL_BACKUP_PATH)
        if os.path.isdir(ext_dir):
            try:
                etmp = EXTERNAL_BACKUP_PATH + '.tmp'
                with open(etmp, 'w', encoding='utf-8') as f:
                    f.write(raw)
                os.replace(etmp, EXTERNAL_BACKUP_PATH)
            except OSError:
                pass

def load_journal():
    with JOURNAL_LOCK:
        return _read_journal_unlocked()


def delete_journal_day(date):
    with JOURNAL_LOCK:
        conn = _get_db()
        conn.execute('DELETE FROM days WHERE date = ?', (date,))
        conn.commit()
        conn.close()
        snap = _read_journal_unlocked()
        _mirror_json_unlocked(snap)

def save_journal_day(date, title, text, starred, location='', hidden=False):
    now = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
    with JOURNAL_LOCK:
        conn = _get_db()
        conn.execute(
            'INSERT OR REPLACE INTO days(date, title, text, starred, updated_at, location, hidden) VALUES(?, ?, ?, ?, ?, ?, ?)',
            (date, title or '', text or '', json.dumps(starred or [], ensure_ascii=False), now, location or '', 1 if hidden else 0)
        )
        conn.commit()
        conn.close()
        snap = _read_journal_unlocked()
        _mirror_json_unlocked(snap)
    return now

def save_journal_meta(meta):
    with JOURNAL_LOCK:
        conn = _get_db()
        for k, v in (meta or {}).items():
            conn.execute('INSERT OR REPLACE INTO meta(k, v) VALUES(?, ?)', (k, str(v)))
        conn.commit()
        conn.close()
        snap = _read_journal_unlocked()
        _mirror_json_unlocked(snap)

def save_journal(data):
    now = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
    with JOURNAL_LOCK:
        conn = _get_db()
        for k, v in (data.get('meta') or {}).items():
            conn.execute('INSERT OR REPLACE INTO meta(k, v) VALUES(?, ?)', (k, str(v)))
        for date, d in (data.get('days') or {}).items():
            conn.execute(
                'INSERT OR REPLACE INTO days(date, title, text, starred, updated_at, location, hidden) VALUES(?, ?, ?, ?, ?, ?, ?)',
                (date, d.get('title') or '', d.get('text') or '', json.dumps(d.get('starred') or [], ensure_ascii=False), now, d.get('location') or '', 1 if d.get('hidden') else 0)
            )
        conn.commit()
        conn.close()
        snap = _read_journal_unlocked()
        _mirror_json_unlocked(snap)

def build_markdown_export():
    data = load_journal()
    meta = data.get('meta', {})
    lines = [
        f"# {meta.get('title', '我的 2026 年度总结')}",
        '',
        f"> {meta.get('subtitle', '')}",
        '',
    ]
    for date in sorted(data.get('days', {}).keys()):
        d = data['days'][date]
        if d.get('hidden'):
            continue
        title = (d.get('title') or '').strip()
        text = (d.get('text') or '').strip()
        loc = (d.get('location') or '').strip()
        if not title and not text and not loc:
            continue
        heading = f"## {date}" + (f" · 📍 {loc}" if loc else "") + (f" · {title}" if title else "")
        lines.append(heading)
        lines.append('')
        if text:
            lines.append(text)
            lines.append('')
    lines.append('---')
    lines.append(f"*{meta.get('footer', '2026 · 感谢这一年的每一刻')}*")
    return '\n'.join(lines)

def list_available_bgm():
    results = []
    search_dirs = [('已上传', BGM_UPLOAD_DIR)]
    for d in CFG.get('bgm_dirs', []):
        search_dirs.append((os.path.basename(d) or '本地音频', d))
    if CFG.get('default_bgm') and os.path.isfile(CFG['default_bgm']):
        results.append({
            'name': f"[默认] {os.path.basename(CFG['default_bgm'])}",
            'path': CFG['default_bgm'],
        })
    seen = {r['path'] for r in results}
    audio_exts = {'.mp3', '.m4a', '.aac', '.wav', '.flac'}
    for label, d in search_dirs:
        if not d or not os.path.exists(d):
            continue
        for dp, dns, fns in os.walk(d):
            dns[:] = [x for x in dns if not x.startswith('.')]
            for fn in sorted(fns):
                if fn.startswith('.'):
                    continue
                if os.path.splitext(fn)[1].lower() in audio_exts:
                    fp = os.path.join(dp, fn)
                    if fp not in seen:
                        seen.add(fp)
                        results.append({'name': f"[{label}] {fn}", 'path': fp})
    return results

def get_thumb_lock(key):
    with THUMB_LOCKS_GUARD:
        lk = THUMB_LOCKS.get(key)
        if lk is None:
            lk = threading.Lock()
            THUMB_LOCKS[key] = lk
        return lk

def _parse_trash_date(fn):
    m = re.match(rf'^({YEAR})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])', fn)
    if m:
        return f"{m.group(1)}-{m.group(2)}-{m.group(3)}"
    return None

def get_trash_counts():
    counts = {}
    if not os.path.isdir(TRASH_DIR):
        return counts
    for fn in os.listdir(TRASH_DIR):
        if fn.startswith('.'):
            continue
        d = _parse_trash_date(fn)
        if d:
            counts[d] = counts.get(d, 0) + 1
    return counts

def list_trash_for_date(date_str):
    items = []
    if not os.path.isdir(TRASH_DIR):
        return items
    ymd = date_str.replace('-', '')
    for fn in sorted(os.listdir(TRASH_DIR)):
        if fn.startswith('.') or not fn.startswith(ymd):
            continue
        fp = os.path.join(TRASH_DIR, fn)
        if not os.path.isfile(fp):
            continue
        dt = datetime.fromtimestamp(os.path.getmtime(fp))
        items.append({
            'filename': fn,
            'date': date_str,
            'time': dt.strftime('%H:%M'),
            'period': 'day' if dt.hour < 12 else 'night',
            'size': os.path.getsize(fp),
        })
    return items

def ensure_trash_thumb(filename, max_px=480):
    safe_fn = os.path.basename(filename)
    src = os.path.join(TRASH_DIR, safe_fn)
    if not os.path.isfile(src):
        return None
    import hashlib
    key = hashlib.sha1(('trash:' + safe_fn).encode('utf-8')).hexdigest()[:16]
    size_bucket = 1400 if max_px >= 1000 else 480
    out_path = os.path.join(CACHE_DIR, f"tr_{key}_{size_bucket}.jpg")
    if os.path.exists(out_path) and os.path.getsize(out_path) > 0:
        return out_path
    lk = get_thumb_lock(f"tr_{key}_{size_bucket}")
    with lk:
        if os.path.exists(out_path) and os.path.getsize(out_path) > 0:
            return out_path
        tmp_path = out_path + f".{uuid.uuid4().hex[:6]}.tmp.jpg"
        with THUMB_SEMA:
            res = subprocess.run([THUMB_BIN, src, tmp_path, str(size_bucket)], capture_output=True)
        if res.returncode == 0 and os.path.exists(tmp_path):
            os.replace(tmp_path, out_path)
            return out_path
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        return None

def ensure_thumb(item_id, max_px, use_original=False):
    it = ITEM_MAP.get(item_id)
    if not it:
        return None
    src_path = it['path'] if use_original else (it.get('edited_path') or it['path'])
    if not os.path.exists(src_path):
        src_path = it['path']
    if not os.path.exists(src_path):
        return None
    if max_px >= 2000:
        size_bucket = 2400
    elif max_px >= 1000:
        size_bucket = 1400
    else:
        size_bucket = 480
    prefix = 'orig_' if use_original else ''
    out_path = os.path.join(CACHE_DIR, f"{prefix}{item_id}_{size_bucket}.jpg")
    if os.path.exists(out_path) and os.path.getsize(out_path) > 0:
        return out_path
    lk = get_thumb_lock(f"{prefix}{item_id}_{size_bucket}")
    with lk:
        if os.path.exists(out_path) and os.path.getsize(out_path) > 0:
            return out_path
        tmp_path = out_path + f".{uuid.uuid4().hex[:6]}.tmp.jpg"
        with THUMB_SEMA:
            res = subprocess.run([THUMB_BIN, src_path, tmp_path, str(size_bucket)], capture_output=True)
        if res.returncode == 0 and os.path.exists(tmp_path):
            os.replace(tmp_path, out_path)
            return out_path
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        return None

def run_video_job(job_id, cfg_path, out_filename):
    job = VIDEO_JOBS[job_id]
    try:
        proc = subprocess.Popen(
            [VIDEO_BIN, cfg_path],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1
        )
        for line in proc.stdout:
            line = line.strip()
            if line.startswith('PROGRESS '):
                try:
                    job['progress'] = int(line.split()[1])
                except ValueError:
                    pass
        _, err = proc.communicate()
        if proc.returncode == 0 and os.path.exists(os.path.join(EXPORT_DIR, out_filename)):
            job['status'] = 'done'
            job['progress'] = 100
            job['url'] = f'/exports/{out_filename}'
            job['filename'] = out_filename
            job['size_mb'] = round(os.path.getsize(os.path.join(EXPORT_DIR, out_filename)) / 1024 / 1024, 1)
        else:
            job['status'] = 'error'
            job['error'] = (err or '视频渲染失败').strip()[-300:]
    except Exception as e:
        job['status'] = 'error'
        job['error'] = str(e)
    finally:
        if os.path.exists(cfg_path):
            try:
                os.remove(cfg_path)
            except OSError:
                pass

class ReviewHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        # Quiet normal thumbnail logs
        if args and isinstance(args[0], str) and '/api/thumb/' in args[0]:
            return
        super().log_message(fmt, *args)

    def send_json(self, obj, status=200):
        raw = json.dumps(obj, ensure_ascii=False).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(raw)))
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(raw)

    def send_file_stream(self, path, content_type=None, cache_sec=0, download_name=None):
        if not os.path.exists(path) or not os.path.isfile(path):
            self.send_error(404, 'File not found')
            return
        file_size = os.path.getsize(path)
        ctype = content_type or mimetypes.guess_type(path)[0] or 'application/octet-stream'
        range_header = self.headers.get('Range')
        start, end = 0, file_size - 1
        status = 200
        if range_header and range_header.startswith('bytes='):
            m = re.match(r'bytes=(\d*)-(\d*)', range_header)
            if m:
                s, e = m.group(1), m.group(2)
                if s:
                    start = int(s)
                if e:
                    end = min(int(e), file_size - 1)
                if start <= end < file_size:
                    status = 206
        length = end - start + 1
        self.send_response(status)
        self.send_header('Content-Type', ctype)
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Content-Length', str(length))
        if status == 206:
            self.send_header('Content-Range', f'bytes {start}-{end}/{file_size}')
        if cache_sec > 0:
            self.send_header('Cache-Control', f'public, max-age={cache_sec}')
        if download_name:
            self.send_header('Content-Disposition', f'attachment; filename="{download_name}"')
        self.end_headers()
        with open(path, 'rb') as f:
            f.seek(start)
            remaining = length
            while remaining > 0:
                chunk = f.read(min(256 * 1024, remaining))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except BrokenPipeError:
                    break
                remaining -= len(chunk)

    def do_GET(self):
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        qs = parse_qs(parsed.query)

        if path == '/api/config':
            self.send_json({
                'year': YEAR,
                'author': CFG.get('author', ''),
                'title': CFG.get('title', ''),
                'subtitle': CFG.get('subtitle', ''),
                'footer': CFG.get('footer', ''),
                'outro_title': CFG.get('outro_title', ''),
                'outro_subtitle': CFG.get('outro_subtitle', ''),
                'outro_stats': CFG.get('outro_stats', ''),
                'default_bgm': CFG.get('default_bgm', ''),
                'photos_dir': PHOTOS_DIR,
            })
            return

        if path == '/api/timeline':
            data = TIMELINE_CACHE or load_timeline()
            _ensure_journal_days_in_timeline(data)
            self.send_json(data)
            return

        if path == '/api/journal':
            self.send_json(load_journal())
            return

        if path == '/api/export-markdown':
            md = build_markdown_export().encode('utf-8')
            self.send_response(200)
            self.send_header('Content-Type', 'text/markdown; charset=utf-8')
            self.send_header('Content-Length', str(len(md)))
            self.send_header('Content-Disposition', 'attachment; filename="2026_annual_review.md"')
            self.end_headers()
            self.wfile.write(md)
            return

        if path == '/api/bgm-list':
            self.send_json({'items': list_available_bgm()})
            return

        if path == '/api/trash/counts':
            self.send_json({'counts': get_trash_counts()})
            return

        if path == '/api/trash/day':
            date_str = (qs.get('date', [''])[0] or '').strip()
            self.send_json({'date': date_str, 'items': list_trash_for_date(date_str)})
            return

        if path.startswith('/api/trash/thumb/'):
            fn = path[len('/api/trash/thumb/'):]
            size = int(qs.get('size', ['480'])[0])
            thumb_p = ensure_trash_thumb(fn, size)
            if thumb_p:
                self.send_file_stream(thumb_p, content_type='image/jpeg', cache_sec=86400)
            else:
                self.send_error(404, 'Trash thumb unavailable')
            return

        if path.startswith('/api/thumb/'):
            item_id = path[len('/api/thumb/'):]
            size = int(qs.get('size', ['480'])[0])
            use_orig = qs.get('orig', ['0'])[0] == '1'
            thumb_p = ensure_thumb(item_id, size, use_original=use_orig)
            if thumb_p:
                self.send_file_stream(thumb_p, content_type='image/jpeg', cache_sec=86400)
            else:
                self.send_error(404, 'Thumb unavailable')
            return

        if path.startswith('/api/media/'):
            item_id = path[len('/api/media/'):]
            it = ITEM_MAP.get(item_id)
            if not it or not os.path.exists(it['path']):
                self.send_error(404, 'Media not found')
                return
            self.send_file_stream(it['path'], cache_sec=3600)
            return

        if path.startswith('/api/export-video/'):
            job_id = path[len('/api/export-video/'):]
            job = VIDEO_JOBS.get(job_id)
            if not job:
                self.send_error(404, 'Job not found')
                return
            self.send_json(job)
            return

        if path.startswith('/exports/'):
            fn = os.path.basename(path[len('/exports/'):])
            fp = os.path.join(EXPORT_DIR, fn)
            dl = fn if qs.get('download') else None
            self.send_file_stream(fp, content_type='video/mp4', download_name=dl)
            return

        # Static web files (built from frontend/ into web/)
        rel = 'index.html' if path == '/' else path.lstrip('/')
        fp = os.path.normpath(os.path.join(WEB_DIR, rel))
        if not fp.startswith(WEB_DIR):
            self.send_error(403, 'Forbidden')
            return
        if os.path.isfile(fp):
            cache_sec = 31536000 if rel.startswith('assets/') else 0
            self.send_file_stream(fp, cache_sec=cache_sec)
            return
        # SPA fallback for client-side routes (non-API paths without file extensions)
        if not path.startswith('/api/') and '.' not in os.path.basename(rel):
            index_fp = os.path.join(WEB_DIR, 'index.html')
            if os.path.isfile(index_fp):
                self.send_file_stream(index_fp, content_type='text/html; charset=utf-8', cache_sec=0)
                return
        self.send_error(404, 'Not found')

    def do_POST(self):
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        length = int(self.headers.get('Content-Length', '0'))
        body = self.rfile.read(length) if length > 0 else b''

        if path == '/api/journal/day':
            try:
                d = json.loads(body.decode('utf-8'))
                date = d.get('date', '').strip()
                if not date:
                    self.send_json({'ok': False, 'error': 'Missing date'}, status=400)
                    return
                save_journal_day(
                    date,
                    d.get('title', ''),
                    d.get('text', ''),
                    d.get('starred', []),
                    d.get('location', ''),
                    bool(d.get('hidden', False)),
                )
                self.send_json({
                    'ok': True,
                    'date': date,
                    'chars': len(d.get('text', '')),
                    'saved_at': datetime.now().strftime('%H:%M:%S'),
                })
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=400)
            return

        if path == '/api/journal/meta':
            try:
                m = json.loads(body.decode('utf-8'))
                save_journal_meta(m)
                self.send_json({'ok': True, 'saved_at': datetime.now().strftime('%H:%M:%S')})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=400)
            return

        if path == '/api/journal':
            try:
                data = json.loads(body.decode('utf-8'))
                save_journal(data)
                self.send_json({'ok': True, 'saved_at': datetime.now().strftime('%H:%M:%S')})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=400)
            return

        if path == '/api/reorder-day':
            try:
                req = json.loads(body.decode('utf-8'))
                date_str = (req.get('date') or '').strip()
                day_ids = req.get('day_ids')
                night_ids = req.get('night_ids')
                if not date_str:
                    self.send_json({'ok': False, 'error': 'Missing date'}, status=400)
                    return
                with TIMELINE_LOCK:
                    if TIMELINE_CACHE is None:
                        load_timeline()
                    day_obj = next((d for d in TIMELINE_CACHE['days'] if d['date'] == date_str), None)
                    if not day_obj:
                        self.send_json({'ok': False, 'error': 'Day not found'}, status=404)
                        return
                    all_by_id = {x['id']: x for x in (day_obj.get('day', []) + day_obj.get('night', []))}
                    used = set()
                    new_day = []
                    new_night = []
                    if isinstance(day_ids, list):
                        for iid in day_ids:
                            if iid in all_by_id and iid not in used:
                                it = all_by_id[iid]
                                it['period'] = 'day'
                                new_day.append(it)
                                used.add(iid)
                    if isinstance(night_ids, list):
                        for iid in night_ids:
                            if iid in all_by_id and iid not in used:
                                it = all_by_id[iid]
                                it['period'] = 'night'
                                new_night.append(it)
                                used.add(iid)
                    # Safety: preserve any remaining items in their original bucket
                    for x in day_obj.get('day', []):
                        if x['id'] not in used:
                            new_day.append(x)
                            used.add(x['id'])
                    for x in day_obj.get('night', []):
                        if x['id'] not in used:
                            new_night.append(x)
                            used.add(x['id'])
                    day_obj['day'] = new_day
                    day_obj['night'] = new_night
                    day_obj['total_count'] = len(new_day) + len(new_night)
                    tmp = TIMELINE_PATH + '.tmp'
                    with open(tmp, 'w', encoding='utf-8') as f:
                        json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                    os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'date': date_str})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/crop-photo':
            try:
                qs = parse_qs(parsed.query)
                item_id = (qs.get('id', [''])[0] or '').strip()
                if not item_id or not body:
                    self.send_json({'ok': False, 'error': '缺少图片参数或裁剪数据'}, status=400)
                    return
                with TIMELINE_LOCK:
                    it = ITEM_MAP.get(item_id)
                    if not it or not os.path.exists(it['path']):
                        self.send_json({'ok': False, 'error': '原图不存在'}, status=404)
                        return
                    # Non-destructive overlay: save edited version in app data/edited_photos/, never touch original file!
                    os.makedirs(EDITED_DIR, exist_ok=True)
                    edited_path = os.path.join(EDITED_DIR, f"{item_id}_edited.jpg")
                    with open(edited_path, 'wb') as f:
                        f.write(body)
                    ver = int(datetime.now().timestamp())
                    it['edited_path'] = edited_path
                    it['v'] = ver
                    # Invalidate cached display thumbs so UI immediately shows the edited version
                    for sz_b in (480, 1400, 2400):
                        tp = os.path.join(CACHE_DIR, f"{item_id}_{sz_b}.jpg")
                        if os.path.exists(tp):
                            try:
                                os.remove(tp)
                            except OSError:
                                pass
                    if TIMELINE_CACHE:
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'mode': 'overlay', 'item': it})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/trash/restore':
            try:
                req = json.loads(body.decode('utf-8'))
                filenames = req.get('filenames', [])
                if not filenames:
                    self.send_json({'ok': False, 'error': '未选择要恢复的照片'}, status=400)
                    return
                import hashlib
                dest_dir = PHOTOS_DIR if os.path.isdir(PHOTOS_DIR) else os.path.join(DATA_DIR, 'custom_uploads')
                os.makedirs(dest_dir, exist_ok=True)
                weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
                restored_items = []
                with TIMELINE_LOCK:
                    if TIMELINE_CACHE is None:
                        load_timeline()
                    for raw_fn in filenames:
                        fn = os.path.basename(raw_fn)
                        src = os.path.join(TRASH_DIR, fn)
                        if not os.path.isfile(src):
                            continue
                        dst_fn = fn
                        dst = os.path.join(dest_dir, dst_fn)
                        if os.path.exists(dst):
                            stem, ext = os.path.splitext(fn)
                            i = 1
                            while os.path.exists(os.path.join(dest_dir, f"{stem}_r{i}{ext}")):
                                i += 1
                            dst_fn = f"{stem}_r{i}{ext}"
                            dst = os.path.join(dest_dir, dst_fn)
                        os.rename(src, dst)
                        dt_obj = datetime.fromtimestamp(os.path.getmtime(dst))
                        date_str = _parse_trash_date(dst_fn) or dt_obj.strftime('%Y-%m-%d')
                        hhmm = dt_obj.strftime('%H:%M')
                        period = 'day' if dt_obj.hour < 12 else 'night'
                        ext = os.path.splitext(dst_fn)[1].lower()
                        stem_parts = os.path.splitext(dst_fn)[0].split('_')
                        tags = [p for p in stem_parts[1:] if p and not p.isdigit()]
                        item_id = hashlib.sha1(dst_fn.encode('utf-8')).hexdigest()[:16]
                        new_item = {
                            'id': item_id,
                            'filename': dst_fn,
                            'path': dst,
                            'kind': 'photo',
                            'ext': ext,
                            'date': date_str,
                            'time': hhmm,
                            'timestamp': f"{date_str} {dt_obj.strftime('%H:%M:%S')}",
                            'period': period,
                            'size': os.path.getsize(dst),
                            'tags': tags,
                        }
                        ITEM_MAP[item_id] = new_item
                        restored_items.append(new_item)
                        day_obj = next((d for d in TIMELINE_CACHE['days'] if d['date'] == date_str), None)
                        if day_obj:
                            day_obj[period].append(new_item)
                            day_obj[period].sort(key=lambda x: (x['timestamp'], x['filename']))
                            day_obj['total_count'] = len(day_obj['day']) + len(day_obj['night'])
                        else:
                            d_dt = datetime.strptime(date_str, '%Y-%m-%d')
                            TIMELINE_CACHE['days'].append({
                                'date': date_str,
                                'month': int(date_str[5:7]),
                                'weekday': weekdays[d_dt.weekday()],
                                'top_tags': tags[:4],
                                'total_count': 1,
                                'day': [new_item] if period == 'day' else [],
                                'night': [new_item] if period == 'night' else [],
                            })
                    if restored_items:
                        TIMELINE_CACHE['days'].sort(key=lambda x: x['date'])
                        TIMELINE_CACHE['stats']['total_days'] = len(TIMELINE_CACHE['days'])
                        TIMELINE_CACHE['stats']['photos'] = len(ITEM_MAP)
                        TIMELINE_CACHE['stats']['total_items'] = len(ITEM_MAP)
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'count': len(restored_items), 'items': restored_items})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/delete-day':
            try:
                req = json.loads(body.decode('utf-8'))
                date_str = (req.get('date') or '').strip()
                if not date_str:
                    self.send_json({'ok': False, 'error': 'Missing date'}, status=400)
                    return
                with TIMELINE_LOCK:
                    if TIMELINE_CACHE is None:
                        load_timeline()
                    target_day = next((d for d in TIMELINE_CACHE['days'] if d['date'] == date_str), None)
                    if target_day and target_day.get('total_count', 0) > 0:
                        self.send_json({'ok': False, 'error': '该日期仍有照片，请先删除照片后再删除日期'}, status=400)
                        return
                    if target_day:
                        TIMELINE_CACHE['days'] = [d for d in TIMELINE_CACHE['days'] if d['date'] != date_str]
                        TIMELINE_CACHE['stats']['total_days'] = len(TIMELINE_CACHE['days'])
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                delete_journal_day(date_str)
                self.send_json({'ok': True, 'date': date_str})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/add-day':
            try:
                req = json.loads(body.decode('utf-8'))
                date_str = (req.get('date') or '').strip()
                title = (req.get('title') or '').strip()
                if not re.match(rf'^{YEAR}-\d{{2}}-\d{{2}}$', date_str):
                    self.send_json({'ok': False, 'error': f'请选择 {YEAR} 年的有效日期 (YYYY-MM-DD)'}, status=400)
                    return
                dt_obj = datetime.strptime(date_str, '%Y-%m-%d')
                weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
                existed = False
                with TIMELINE_LOCK:
                    if TIMELINE_CACHE is None:
                        load_timeline()
                    existing = next((d for d in TIMELINE_CACHE['days'] if d['date'] == date_str), None)
                    if existing:
                        existed = True
                        new_day = existing
                    else:
                        new_day = {
                            'date': date_str,
                            'month': int(date_str[5:7]),
                            'weekday': weekdays[dt_obj.weekday()],
                            'top_tags': ['自定义日期'],
                            'total_count': 0,
                            'custom': True,
                            'day': [],
                            'night': [],
                        }
                        TIMELINE_CACHE['days'].append(new_day)
                        TIMELINE_CACHE['days'].sort(key=lambda x: x['date'])
                        TIMELINE_CACHE['stats']['total_days'] = len(TIMELINE_CACHE['days'])
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                if title:
                    cur_j = load_journal().get('days', {}).get(date_str, {})
                    save_journal_day(date_str, cur_j.get('title') or title, cur_j.get('text') or '', cur_j.get('starred') or [])
                self.send_json({'ok': True, 'existed': existed, 'day': new_day})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=400)
            return

        if path == '/api/add-photo':
            try:
                qs = parse_qs(parsed.query)
                date_str = (qs.get('date', [''])[0] or '').strip()
                period = (qs.get('period', ['day'])[0] or 'day').strip()
                if period not in ('day', 'night'):
                    period = 'day'
                raw_name = os.path.basename(unquote(qs.get('filename', ['paste.png'])[0] or 'paste.png'))
                if not re.match(rf'^{YEAR}-\d{{2}}-\d{{2}}$', date_str):
                    self.send_json({'ok': False, 'error': '无效日期格式'}, status=400)
                    return
                if not body:
                    self.send_json({'ok': False, 'error': '图片内容为空'}, status=400)
                    return

                ext = os.path.splitext(raw_name)[1].lower()
                if ext not in {'.jpg', '.jpeg', '.png', '.heic', '.heif', '.webp', '.gif', '.bmp', '.tiff', '.tif'}:
                    ctype = (self.headers.get('Content-Type') or '').lower()
                    if 'jpeg' in ctype or 'jpg' in ctype:
                        ext = '.jpg'
                    elif 'webp' in ctype:
                        ext = '.webp'
                    elif 'gif' in ctype:
                        ext = '.gif'
                    else:
                        ext = '.png'

                target_dir = PHOTOS_DIR if os.path.isdir(PHOTOS_DIR) else os.path.join(DATA_DIR, 'custom_uploads')
                os.makedirs(target_dir, exist_ok=True)

                ymd = date_str.replace('-', '')
                now_hms = datetime.now().strftime('%H%M%S')
                base_fn = f"{ymd}_自定义_{now_hms}{ext}"
                out_path = os.path.join(target_dir, base_fn)
                idx = 1
                while os.path.exists(out_path):
                    base_fn = f"{ymd}_自定义_{now_hms}_{idx:02d}{ext}"
                    out_path = os.path.join(target_dir, base_fn)
                    idx += 1

                with open(out_path, 'wb') as f:
                    f.write(body)

                # Set file mtime to the chosen date & period so re-indexing keeps it in place
                hhmm = '10:00' if period == 'day' else '20:00'
                dt_obj = datetime.strptime(f"{date_str} {hhmm}:00", '%Y-%m-%d %H:%M:%S')
                ts = dt_obj.timestamp()
                os.utime(out_path, (ts, ts))

                import hashlib
                item_id = hashlib.sha1(base_fn.encode('utf-8')).hexdigest()[:16]
                new_item = {
                    'id': item_id,
                    'filename': base_fn,
                    'path': out_path,
                    'kind': 'photo',
                    'ext': ext,
                    'date': date_str,
                    'time': hhmm,
                    'timestamp': f"{date_str} {hhmm}:00",
                    'period': period,
                    'size': len(body),
                    'tags': ['自定义'],
                }

                with TIMELINE_LOCK:
                    ITEM_MAP[item_id] = new_item
                    if TIMELINE_CACHE:
                        day_obj = next((d for d in TIMELINE_CACHE['days'] if d['date'] == date_str), None)
                        if day_obj:
                            day_obj[period].append(new_item)
                            day_obj[period].sort(key=lambda x: (x['timestamp'], x['filename']))
                            day_obj['total_count'] = len(day_obj['day']) + len(day_obj['night'])
                        else:
                            weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
                            new_d = {
                                'date': date_str,
                                'month': int(date_str[5:7]),
                                'weekday': weekdays[dt_obj.weekday()],
                                'top_tags': ['自定义'],
                                'total_count': 1,
                                'day': [new_item] if period == 'day' else [],
                                'night': [new_item] if period == 'night' else [],
                            }
                            TIMELINE_CACHE['days'].append(new_d)
                            TIMELINE_CACHE['days'].sort(key=lambda x: x['date'])
                        TIMELINE_CACHE['stats']['total_days'] = len(TIMELINE_CACHE['days'])
                        TIMELINE_CACHE['stats']['photos'] = len(ITEM_MAP)
                        TIMELINE_CACHE['stats']['total_items'] = len(ITEM_MAP)
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)

                self.send_json({'ok': True, 'item': new_item})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/delete-photos-batch':
            try:
                req = json.loads(body.decode('utf-8'))
                ids = req.get('ids', [])
                if not ids:
                    self.send_json({'ok': False, 'error': '未选中任何照片'}, status=400)
                    return
                batch_id = uuid.uuid4().hex[:10]
                deleted_records = []
                deleted_ids = set()
                affected_dates = set()
                with TIMELINE_LOCK:
                    os.makedirs(TRASH_DIR, exist_ok=True)
                    for item_id in ids:
                        it = ITEM_MAP.get(item_id)
                        if not it:
                            continue
                        src = it['path']
                        dst = os.path.join(TRASH_DIR, os.path.basename(src))
                        if os.path.exists(dst):
                            stem, ext = os.path.splitext(os.path.basename(src))
                            dst = os.path.join(TRASH_DIR, f"{stem}_{uuid.uuid4().hex[:6]}{ext}")
                        if os.path.exists(src):
                            os.rename(src, dst)
                        deleted_records.append({'item': dict(it), 'trash_path': dst})
                        deleted_ids.add(item_id)
                        affected_dates.add(it['date'])
                        del ITEM_MAP[item_id]
                    if deleted_records:
                        DELETED_BATCHES[batch_id] = deleted_records
                    if TIMELINE_CACHE and deleted_ids:
                        journaled_dates = _journal_nonempty_dates()
                        new_days = []
                        for d in TIMELINE_CACHE['days']:
                            if d['date'] in affected_dates:
                                d['day'] = [x for x in d['day'] if x['id'] not in deleted_ids]
                                d['night'] = [x for x in d['night'] if x['id'] not in deleted_ids]
                                d['total_count'] = len(d['day']) + len(d['night'])
                            if d['total_count'] > 0 or d.get('custom') or d['date'] in journaled_dates:
                                if d['total_count'] == 0:
                                    d['custom'] = True
                                new_days.append(d)
                        TIMELINE_CACHE['days'] = new_days
                        TIMELINE_CACHE['stats']['total_days'] = len(new_days)
                        TIMELINE_CACHE['stats']['photos'] = len(ITEM_MAP)
                        TIMELINE_CACHE['stats']['total_items'] = len(ITEM_MAP)
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'batch_id': batch_id, 'deleted_ids': list(deleted_ids), 'count': len(deleted_ids)})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/restore-photos-batch':
            try:
                req = json.loads(body.decode('utf-8'))
                batch_id = req.get('batch_id', '')
                with TIMELINE_LOCK:
                    records = DELETED_BATCHES.pop(batch_id, None)
                    if not records:
                        self.send_json({'ok': False, 'error': '无可撤销的批量记录'}, status=404)
                        return
                    weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
                    for rec in records:
                        it = rec['item']
                        if os.path.exists(rec['trash_path']):
                            os.rename(rec['trash_path'], it['path'])
                        ITEM_MAP[it['id']] = it
                        if TIMELINE_CACHE:
                            day_obj = next((d for d in TIMELINE_CACHE['days'] if d['date'] == it['date']), None)
                            if day_obj:
                                bucket = it['period']
                                day_obj[bucket].append(it)
                                day_obj[bucket].sort(key=lambda x: (x['timestamp'], x['filename']))
                                day_obj['total_count'] = len(day_obj['day']) + len(day_obj['night'])
                            else:
                                dt_obj = datetime.strptime(it['date'], '%Y-%m-%d')
                                new_d = {
                                    'date': it['date'],
                                    'month': int(it['date'][5:7]),
                                    'weekday': weekdays[dt_obj.weekday()],
                                    'top_tags': it.get('tags', [])[:4],
                                    'total_count': 1,
                                    'day': [it] if it['period'] == 'day' else [],
                                    'night': [it] if it['period'] == 'night' else [],
                                }
                                TIMELINE_CACHE['days'].append(new_d)
                    if TIMELINE_CACHE:
                        TIMELINE_CACHE['days'].sort(key=lambda x: x['date'])
                        TIMELINE_CACHE['stats']['total_days'] = len(TIMELINE_CACHE['days'])
                        TIMELINE_CACHE['stats']['photos'] = len(ITEM_MAP)
                        TIMELINE_CACHE['stats']['total_items'] = len(ITEM_MAP)
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'restored': len(records)})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/delete-photo':
            try:
                req = json.loads(body.decode('utf-8'))
                item_id = req.get('id', '')
                with TIMELINE_LOCK:
                    it = ITEM_MAP.get(item_id)
                    if not it:
                        self.send_json({'ok': False, 'error': '照片不存在或已删除'}, status=404)
                        return
                    src = it['path']
                    os.makedirs(TRASH_DIR, exist_ok=True)
                    dst = os.path.join(TRASH_DIR, os.path.basename(src))
                    if os.path.exists(dst):
                        stem, ext = os.path.splitext(os.path.basename(src))
                        dst = os.path.join(TRASH_DIR, f"{stem}_{uuid.uuid4().hex[:6]}{ext}")
                    if os.path.exists(src):
                        os.rename(src, dst)
                    DELETED_HISTORY[item_id] = {'item': dict(it), 'trash_path': dst}
                    del ITEM_MAP[item_id]
                    if TIMELINE_CACHE:
                        journaled_dates = _journal_nonempty_dates()
                        new_days = []
                        for d in TIMELINE_CACHE['days']:
                            if d['date'] == it['date']:
                                d['day'] = [x for x in d['day'] if x['id'] != item_id]
                                d['night'] = [x for x in d['night'] if x['id'] != item_id]
                                d['total_count'] = len(d['day']) + len(d['night'])
                            if d['total_count'] > 0 or d.get('custom') or d['date'] in journaled_dates:
                                if d['total_count'] == 0:
                                    d['custom'] = True
                                new_days.append(d)
                        TIMELINE_CACHE['days'] = new_days
                        TIMELINE_CACHE['stats']['total_days'] = len(new_days)
                        TIMELINE_CACHE['stats']['photos'] = len(ITEM_MAP)
                        TIMELINE_CACHE['stats']['total_items'] = len(ITEM_MAP)
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'id': item_id, 'date': it['date']})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/restore-photo':
            try:
                req = json.loads(body.decode('utf-8'))
                item_id = req.get('id', '')
                with TIMELINE_LOCK:
                    rec = DELETED_HISTORY.pop(item_id, None)
                    if not rec:
                        self.send_json({'ok': False, 'error': '无可撤销记录'}, status=404)
                        return
                    it = rec['item']
                    if os.path.exists(rec['trash_path']):
                        os.rename(rec['trash_path'], it['path'])
                    ITEM_MAP[item_id] = it
                    if TIMELINE_CACHE:
                        day_obj = next((d for d in TIMELINE_CACHE['days'] if d['date'] == it['date']), None)
                        if day_obj:
                            bucket = it['period']
                            day_obj[bucket].append(it)
                            day_obj[bucket].sort(key=lambda x: (x['timestamp'], x['filename']))
                            day_obj['total_count'] = len(day_obj['day']) + len(day_obj['night'])
                        else:
                            dt_obj = datetime.strptime(it['date'], '%Y-%m-%d')
                            weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
                            new_d = {
                                'date': it['date'],
                                'month': int(it['date'][5:7]),
                                'weekday': weekdays[dt_obj.weekday()],
                                'top_tags': it.get('tags', [])[:4],
                                'total_count': 1,
                                'day': [it] if it['period'] == 'day' else [],
                                'night': [it] if it['period'] == 'night' else [],
                            }
                            TIMELINE_CACHE['days'].append(new_d)
                            TIMELINE_CACHE['days'].sort(key=lambda x: x['date'])
                        TIMELINE_CACHE['stats']['total_days'] = len(TIMELINE_CACHE['days'])
                        TIMELINE_CACHE['stats']['photos'] = len(ITEM_MAP)
                        TIMELINE_CACHE['stats']['total_items'] = len(ITEM_MAP)
                        tmp = TIMELINE_PATH + '.tmp'
                        with open(tmp, 'w', encoding='utf-8') as f:
                            json.dump(TIMELINE_CACHE, f, ensure_ascii=False)
                        os.replace(tmp, TIMELINE_PATH)
                self.send_json({'ok': True, 'id': item_id, 'item': it})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/reindex':
            try:
                subprocess.run(['python3', os.path.join(ROOT, 'index_photos.py')], check=True)
                subprocess.run(['python3', os.path.join(ROOT, 'enrich_locations.py')], check=True)
                data = load_timeline()
                self.send_json({'ok': True, 'stats': data['stats']})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        if path == '/api/upload-bgm':
            qs = parse_qs(parsed.query)
            raw_name = os.path.basename(unquote(qs.get('filename', ['custom_bgm.mp3'])[0]))
            safe_name = re.sub(r'[^a-zA-Z0-9._\u4e00-\u9fff-]', '_', raw_name)
            out_p = os.path.join(BGM_UPLOAD_DIR, safe_name)
            with open(out_p, 'wb') as f:
                f.write(body)
            self.send_json({'ok': True, 'path': out_p, 'name': f'[已上传] {safe_name}'})
            return

        if path == '/api/export-video':
            try:
                req = json.loads(body.decode('utf-8'))
                import beat_planner
                aspect = req.get('aspect', '16:9')
                max_per_slide = int(req.get('max_per_slide', 0))
                scope = req.get('scope', 'all_curated')
                preview_mode = bool(req.get('preview_mode', False))
                bgm_path = req.get('bgm_path')
                if bgm_path is None:
                    bgm_path = beat_planner.DEFAULT_BGM

                job_id = uuid.uuid4().hex[:10]
                ts_str = datetime.now().strftime('%Y%m%d_%H%M%S')
                mode_tag = '快速预览' if preview_mode else '剧场卡点'
                out_filename = f'{YEAR}_年度总结_{mode_tag}_{aspect.replace(":", "x")}_{ts_str}.mp4'
                out_path = os.path.join(EXPORT_DIR, out_filename)
                cfg_path = os.path.join(EXPORT_DIR, f'.job_{job_id}.json')

                cfg = beat_planner.build_video_config(
                    output_path=out_path,
                    aspect=aspect,
                    bgm_path=bgm_path,
                    title=(req.get('title') or '').strip() or None,
                    subtitle=(req.get('subtitle') or '').strip() or None,
                    outro_title=(req.get('outro_title') or '').strip() or None,
                    outro_subtitle=(req.get('outro_subtitle') or '').strip() or None,
                    outro_stats=(req.get('outro_stats') or '').strip() or None,
                    max_per_slide=max_per_slide,
                    scope=scope,
                    preview_mode=preview_mode,
                )
                meta_sum = cfg.pop('_meta_summary', {})
                with open(cfg_path, 'w', encoding='utf-8') as f:
                    json.dump(cfg, f, ensure_ascii=False)

                VIDEO_JOBS[job_id] = {
                    'status': 'running',
                    'progress': 1,
                    'slides_count': meta_sum.get('slides', len(cfg['slides'])),
                    'days_count': meta_sum.get('days', 0),
                    'photos_count': meta_sum.get('photos', 0),
                    'bpm': meta_sum.get('bpm', 0),
                    'url': '',
                    'filename': out_filename,
                    'error': '',
                }
                t = threading.Thread(target=run_video_job, args=(job_id, cfg_path, out_filename), daemon=True)
                t.start()
                self.send_json({'ok': True, 'job_id': job_id, 'summary': meta_sum})
            except Exception as e:
                self.send_json({'ok': False, 'error': str(e)}, status=500)
            return

        self.send_error(404, 'Not found')

if __name__ == '__main__':
    init_journal_db()
    load_timeline()
    port = int(CFG['port'])
    server = ThreadingHTTPServer(('127.0.0.1', port), ReviewHandler)
    print(f"Annual Summary Studio ({YEAR}) running at http://127.0.0.1:{port}", flush=True)
    server.serve_forever()
