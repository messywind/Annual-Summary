import os
import re
import json
import sqlite3
import hashlib
import subprocess
from datetime import datetime, timezone, timedelta
from collections import defaultdict
from config import load_config

CFG = load_config()
YEAR = CFG['year']
SOURCE_DIR = CFG['photos_dir']
PROJECT_ROOT = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(PROJECT_ROOT, 'data')
OUT_PATH = os.path.join(DATA_DIR, 'timeline.json')

IMAGE_EXTS = {'.jpg', '.jpeg', '.png', '.heic', '.heif', '.webp', '.dng', '.cr3', '.raf', '.nef', '.arw', '.tiff', '.tif', '.bmp', '.gif'}
VIDEO_EXTS = {'.mov', '.mp4', '.m4v', '.avi', '.mkv', '.3gp'}
TZ_CST = timezone(timedelta(hours=8))

def file_id(rel_path):
    return hashlib.sha1(rel_path.encode('utf-8')).hexdigest()[:16]

def parse_mdls_timestamp(tok):
    # Format: "2026-09-30 09:20:15 +0000"
    tok = tok.strip()
    if not tok or tok == '(null)':
        return None
    try:
        dt = datetime.strptime(tok, '%Y-%m-%d %H:%M:%S %z')
        return dt.astimezone(TZ_CST)
    except Exception:
        return None

def parse_filename_tags(fn):
    stem = os.path.splitext(fn)[0]
    # Format: YYYYMMDD_loc_scene_01 or YYYYMMDD_scene_01
    parts = stem.split('_')
    tags = []
    if len(parts) >= 2 and len(parts[0]) == 8 and parts[0].isdigit():
        for p in parts[1:]:
            if p.isdigit() or re.fullmatch(r'dup\d+', p, re.I):
                continue
            tags.append(p)
    return tags

def build_index(source_dir=SOURCE_DIR):
    os.makedirs(DATA_DIR, exist_ok=True)
    if not os.path.exists(source_dir):
        raise FileNotFoundError(f"Source directory not found: {source_dir}")

    all_files = []
    for fn in sorted(os.listdir(source_dir)):
        if fn.startswith('.'):
            continue
        fp = os.path.join(source_dir, fn)
        if not os.path.isfile(fp):
            continue
        ext = os.path.splitext(fn)[1].lower()
        if ext not in IMAGE_EXTS:
            continue
        all_files.append((fn, fp, ext))

    print(f"Scanning {len(all_files)} photo files in {source_dir}...", flush=True)
    selected_files = all_files

    # Batch mdls for exact capture datetime
    paths = [x[1] for x in selected_files]
    dt_map = {}
    CHUNK = 120
    for i in range(0, len(paths), CHUNK):
        batch = paths[i:i+CHUNK]
        out = subprocess.run(
            ['mdls', '-name', 'kMDItemContentCreationDate', '-raw'] + batch,
            capture_output=True, text=True
        ).stdout
        toks = out.split('\x00')
        if len(toks) != len(batch):
            toks = ['(null)'] * len(batch)
        for fp, tok in zip(batch, toks):
            dt = parse_mdls_timestamp(tok)
            if dt is None:
                dt = datetime.fromtimestamp(os.path.getmtime(fp), tz=TZ_CST)
            dt_map[fp] = dt

    # Group by YYYY-MM-DD and day/night (split at 12:00)
    days_map = defaultdict(lambda: {'day': [], 'night': [], 'tags': defaultdict(int)})
    all_cities = defaultdict(int)
    photo_cnt, video_cnt = 0, 0

    for fn, fp, ext in selected_files:
        dt = dt_map[fp]
        # Prefer explicit YYYYMMDD filename prefix (critical for web-uploaded/pasted/cropped files whose mtime is the edit date)
        m_fn = re.match(rf'^({YEAR})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])', fn)
        if m_fn:
            date_str = f"{m_fn.group(1)}-{m_fn.group(2)}-{m_fn.group(3)}"
            time_str = dt.strftime('%H:%M:%S')
            hour = dt.hour
        else:
            date_str = dt.strftime('%Y-%m-%d')
            time_str = dt.strftime('%H:%M:%S')
            hour = dt.hour

        # Strictly keep only target year dates
        if not date_str.startswith(f'{YEAR}-'):
            continue

        period = 'day' if hour < 12 else 'night'
        kind = 'photo'
        photo_cnt += 1

        tags = parse_filename_tags(fn)
        for t in tags:
            days_map[date_str]['tags'][t] += 1
        if len(tags) >= 2:
            # First tag when >=2 tags is usually city/event (e.g. 武汉, 淄博, 济南, 上海, 广州, 洛阳, 春节)
            all_cities[tags[0]] += 1

        item = {
            'id': file_id(fn),
            'filename': fn,
            'path': fp,
            'kind': kind,
            'ext': ext,
            'date': date_str,
            'time': time_str[:5],
            'timestamp': f"{date_str} {time_str}",
            'period': period,
            'size': os.path.getsize(fp),
            'tags': tags,
        }
        days_map[date_str][period].append(item)

    days_list = []
    for date_str in sorted(days_map.keys()):
        d = days_map[date_str]
        d['day'].sort(key=lambda x: (x['timestamp'], x['filename']))
        d['night'].sort(key=lambda x: (x['timestamp'], x['filename']))
        top_tags = [k for k, _ in sorted(d['tags'].items(), key=lambda x: -x[1])[:4]]
        dt_obj = datetime.strptime(date_str, '%Y-%m-%d')
        weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
        days_list.append({
            'date': date_str,
            'month': int(date_str[5:7]),
            'weekday': weekdays[dt_obj.weekday()],
            'top_tags': top_tags,
            'total_count': len(d['day']) + len(d['night']),
            'day': d['day'],
            'night': d['night'],
        })

    # Preserve custom 0-photo days that already have journal entries in journal.db
    journal_db = os.path.join(DATA_DIR, 'journal.db')
    if os.path.exists(journal_db):
        try:
            existing_dates = {d['date'] for d in days_list}
            weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
            conn = sqlite3.connect(journal_db, timeout=10)
            cols = {r[1] for r in conn.execute('PRAGMA table_info(days)').fetchall()}
            has_loc = 'location' in cols
            q = 'SELECT date, title, text, location FROM days' if has_loc else "SELECT date, title, text, '' FROM days"
            for date_str, title, text, loc in conn.execute(q).fetchall():
                if (
                    date_str not in existing_dates
                    and re.match(rf'^{YEAR}-\d{{2}}-\d{{2}}$', date_str)
                    and ((title or '').strip() or (text or '').strip() or (loc or '').strip())
                ):
                    dt_obj = datetime.strptime(date_str, '%Y-%m-%d')
                    days_list.append({
                        'date': date_str,
                        'month': int(date_str[5:7]),
                        'weekday': weekdays[dt_obj.weekday()],
                        'top_tags': ['自定义日期'],
                        'total_count': 0,
                        'custom': True,
                        'day': [],
                        'night': [],
                    })
                    existing_dates.add(date_str)
            conn.close()
            days_list.sort(key=lambda x: x['date'])
        except Exception as e:
            print(f"Note: skipped custom journal days merge: {e}", flush=True)

    # Top cities/places (filter out generic non-location tags)
    generic = {'照片', '视频', '人像', '人群', '建筑', '风景', '美食', '夜景', '截屏', '录屏', '天空', '文档', '室内', '街景', '植物', '花卉', '出行', '二次元', '大疆视频', '水景', '山景', '海边', '甜品', '饮品', '猫咪', '狗狗', '电脑', '屏幕', '手办', '玩偶', '餐厅', '公园', '森林', '古建', '桥梁', '演出', '自拍', '车辆', '动物', '运动', '户外', '书籍', '文字', '票据', '白板', '水果', '雪景', '日落', '日出', '烟花', '艺术', '插画'}
    places = [k for k, v in sorted(all_cities.items(), key=lambda x: -x[1]) if k not in generic and v >= 3][:16]

    payload = {
        'generated_at': datetime.now(TZ_CST).strftime('%Y-%m-%d %H:%M:%S'),
        'source_dir': source_dir,
        'stats': {
            'total_days': len(days_list),
            'total_items': photo_cnt + video_cnt,
            'photos': photo_cnt,
            'videos': video_cnt,
            'places': places,
        },
        'days': days_list,
    }

    with open(OUT_PATH, 'w', encoding='utf-8') as f:
        json.dump(payload, f, ensure_ascii=False)
    print(f"Saved timeline index: {len(days_list)} days, {photo_cnt} photos, {video_cnt} videos -> {OUT_PATH}", flush=True)
    print(f"Detected places/events: {places}", flush=True)

if __name__ == '__main__':
    build_index()
