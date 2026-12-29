import os
import re
import json
import math
import hashlib
import sqlite3
import subprocess
from config import load_config

CFG = load_config()
ROOT = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(ROOT, 'data')
CACHE_DIR = os.path.join(ROOT, 'cache')
TIMELINE_PATH = os.path.join(DATA_DIR, 'timeline.json')
JOURNAL_DB_PATH = os.path.join(DATA_DIR, 'journal.db')
BEAT_BIN = os.path.join(ROOT, 'tools', 'beat_analyzer')
DEFAULT_BGM = CFG['default_bgm']
BLOG_AVATAR = CFG['avatar_path']

ROMAN_MONTHS = {
    1: 'ACT I · 1月', 2: 'ACT II · 2月', 3: 'ACT III · 3月', 4: 'ACT IV · 4月',
    5: 'ACT V · 5月', 6: 'ACT VI · 6月', 7: 'ACT VII · 7月', 8: 'ACT VIII · 8月',
    9: 'ACT IX · 9月', 10: 'ACT X · 10月', 11: 'ACT XI · 11月', 12: 'ACT XII · 12月',
}

def strip_markdown(text):
    if not text:
        return ''
    s = re.sub(r'\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)', r'\1', text)
    s = re.sub(r'\*\*([^*]+)\*\*', r'\1', s)
    s = re.sub(r'https?:\/\/[^\s]+', '', s)
    return re.sub(r'\n{3,}', '\n\n', s).strip()

def get_beats_for_audio(bgm_path):
    if not bgm_path or not os.path.exists(bgm_path):
        return None
    # Reuse cached analysis
    key = hashlib.sha1((bgm_path + str(os.path.getsize(bgm_path))).encode('utf-8')).hexdigest()[:12]
    cache_p = os.path.join(DATA_DIR, f'beats_{key}.json')
    if os.path.exists(cache_p):
        with open(cache_p, 'r', encoding='utf-8') as f:
            return json.load(f)
    # Also check pre-computed bgm_beats.json if default BGM
    pre_p = os.path.join(DATA_DIR, 'bgm_beats.json')
    if os.path.abspath(bgm_path) == os.path.abspath(DEFAULT_BGM) and os.path.exists(pre_p):
        with open(pre_p, 'r', encoding='utf-8') as f:
            return json.load(f)
    res = subprocess.run([BEAT_BIN, bgm_path], capture_output=True, text=True)
    if res.returncode == 0 and res.stdout.strip():
        data = json.loads(res.stdout)
        with open(cache_p, 'w', encoding='utf-8') as f:
            json.dump(data, f)
        return data
    return None

def split_photos_balanced(photos, max_per_slide=0):
    n = len(photos)
    if n == 0:
        return [[]]
    if max_per_slide <= 0 or n <= max_per_slide:
        return [photos]
    k = math.ceil(n / max_per_slide)
    base, rem = divmod(n, k)
    chunks = []
    idx = 0
    for i in range(k):
        sz = base + (1 if i < rem else 0)
        chunks.append(photos[idx:idx + sz])
        idx += sz
    return chunks

def load_journal_map():
    res = {'meta': {}, 'days': {}}
    if not os.path.exists(JOURNAL_DB_PATH):
        return res
    conn = sqlite3.connect(JOURNAL_DB_PATH)
    for k, v in conn.execute('SELECT k, v FROM meta').fetchall():
        res['meta'][k] = v
    for date, title, text, starred, loc in conn.execute(
        'SELECT date, title, text, starred, location FROM days ORDER BY date ASC'
    ).fetchall():
        res['days'][date] = {
            'title': title or '',
            'text': text or '',
            'starred': json.loads(starred or '[]'),
            'location': loc or '',
        }
    conn.close()
    return res

def build_video_config(
    output_path,
    aspect='16:9',
    bgm_path=None,
    title=None,
    subtitle=None,
    max_per_slide=0,
    scope='all_curated'
):
    with open(TIMELINE_PATH, 'r', encoding='utf-8') as f:
        tl = json.load(f)
    journal = load_journal_map()
    j_meta = journal['meta']
    j_days = journal['days']

    bgm = bgm_path if bgm_path is not None else DEFAULT_BGM
    beats_data = get_beats_for_audio(bgm) if (bgm and os.path.exists(bgm)) else None

    raw_slides = []
    included_days = 0
    included_photos = 0
    all_locs = []

    for d in tl.get('days', []):
        date_str = d['date']
        items = d.get('day', []) + d.get('night', [])
        dj = j_days.get(date_str, {})
        day_title = (dj.get('title') or '').strip()
        summary = strip_markdown(dj.get('text') or '')
        loc = (dj.get('location') or '').strip()
        if not loc and d.get('apple_locations'):
            loc = d['apple_locations'][0]
        if loc:
            all_locs.append(loc.split(' · ')[0].split('、')[0])

        has_text = bool(day_title or summary)
        has_photos = len(items) > 0

        if scope == 'journaled' and not has_text:
            continue
        if not has_text and not has_photos:
            continue

        # Resolve disk path with smart fallback: edited -> full original -> 2400 -> 1400 -> 480 cache
        thumb_dir = os.path.join(CACHE_DIR, 'thumbs')
        photo_paths = []
        for it in items:
            iid = it.get('id', '')
            candidates = [
                it.get('edited_path'),
                it.get('path'),
                os.path.join(thumb_dir, f'{iid}_2400.jpg'),
                os.path.join(thumb_dir, f'{iid}_1400.jpg'),
                os.path.join(thumb_dir, f'{iid}_480.jpg'),
            ]
            for c in candidates:
                if c and os.path.exists(c):
                    photo_paths.append(c)
                    break

        included_days += 1
        included_photos += len(photo_paths)

        chunks = split_photos_balanced(photo_paths, max_per_slide=max_per_slide)
        act_label = ROMAN_MONTHS.get(d.get('month', 1), f"ACT · {date_str[5:7]}月")
        for ci, chunk in enumerate(chunks):
            part_label = f"{ci + 1} / {len(chunks)}" if len(chunks) > 1 else ''
            # Weight: days with rich text or dense photo grids get more viewing time
            density_bonus = 0.45 if len(chunk) >= 16 else (0.30 if len(chunk) >= 9 else (0.15 if len(chunk) >= 4 else 0.0))
            base_weight = 1.0 + (0.28 if (ci == 0 and len(summary) > 40) else 0.0) + density_bonus
            raw_slides.append({
                'images': chunk,
                'act': act_label,
                'date': date_str.replace('-', '.'),
                'weekday': d.get('weekday', ''),
                'location': loc,
                'day_title': day_title,
                'summary': summary,
                'part_label': part_label,
                'base_weight': base_weight,
            })

    if not raw_slides:
        raise ValueError('没有可用于剪辑的日期或照片')

    # Compute exact beat-synced timestamps!
    n = len(raw_slides)
    if beats_data and beats_data.get('beats'):
        total_dur = float(beats_data['duration'])
        beats = beats_data['beats']
        # Pick intro_end right on a beat near ~4.9s, outro_start near total_dur - 7.5s
        def nearest_beat(target_t):
            return min(beats, key=lambda b: abs(b['t'] - target_t))

        intro_b = nearest_beat(4.90)
        outro_b = nearest_beat(max(total_dur - 7.5, total_dur * 0.94))
        intro_end = intro_b['t']
        outro_start = outro_b['t']
        span = max(10.0, outro_start - intro_end)

        # Modulate each slide's weight by the music's energy at its approximate timestamp:
        # Calm intro/bridge/outro -> linger longer; High-energy chorus/solo -> punchy fast cuts!
        energies = []
        weights = []
        for i, sl in enumerate(raw_slides):
            approx_t = intro_end + (i / max(1, n)) * span
            nb = nearest_beat(approx_t)
            e = nb.get('energy', 0.3)
            energies.append(e)
            if e < 0.16:
                tempo_mult = 1.55   # calm intro / quiet piano outro
            elif e < 0.30:
                tempo_mult = 1.25   # emotional ballad bridge
            elif e > 0.385:
                tempo_mult = 0.85   # peak rock chorus / guitar solo
            else:
                tempo_mult = 1.0
            weights.append(sl['base_weight'] * tempo_mult)

        total_w = sum(weights)
        # Convert cumulative ideal cut times to exact real beat timestamps (strictly increasing, min 2 beats apart)
        min_gap = max(0.55, float(beats_data.get('beat_period', 0.306)) * 2.0)
        cuts = [intro_end]
        cum = 0.0
        for i in range(n - 1):
            cum += weights[i]
            ideal_t = intro_end + (cum / total_w) * span
            # Find nearest beat >= cuts[-1] + min_gap and leaving room for remaining slides
            rem = n - 1 - i
            max_allowed = outro_start - rem * 0.45
            cands = [b for b in beats if cuts[-1] + min_gap * 0.85 <= b['t'] <= max_allowed]
            if cands:
                # Prefer strong onset beats within ±0.35s of ideal_t!
                near_cands = [b for b in cands if abs(b['t'] - ideal_t) <= 0.38]
                if near_cands:
                    chosen = max(near_cands, key=lambda b: b['strength'] - abs(b['t'] - ideal_t) * 0.15)
                else:
                    chosen = min(cands, key=lambda b: abs(b['t'] - ideal_t))
                cuts.append(chosen['t'])
            else:
                cuts.append(min(max_allowed, max(cuts[-1] + 0.45, ideal_t)))
        cuts.append(outro_start)

        max_str = max((b['strength'] for b in beats), default=0.1) or 0.1
        final_slides = []
        for i, sl in enumerate(raw_slides):
            st = round(cuts[i], 3)
            et = round(cuts[i + 1], 3)
            nb = nearest_beat(st)
            impact = min(1.0, (nb['strength'] / max_str) * 1.45)
            # Boost impact right on big chorus drops (>20s energy jump)
            if 20.5 <= st <= 23.0 or 126.0 <= st <= 148.0 or 212.0 <= st <= 220.0:
                impact = max(impact, 0.85)
            final_slides.append({
                'images': sl['images'],
                'start_time': st,
                'end_time': et,
                'energy': round(nb['energy'], 4),
                'impact': round(impact, 3),
                'act': sl['act'],
                'date': sl['date'],
                'weekday': sl['weekday'],
                'location': sl['location'],
                'day_title': sl['day_title'],
                'summary': sl['summary'],
                'part_label': sl['part_label'],
            })
    else:
        # Fallback if silent
        intro_end = 3.5
        cur = intro_end
        final_slides = []
        for sl in raw_slides:
            dur = 2.4
            final_slides.append({
                'images': sl['images'],
                'start_time': round(cur, 3),
                'end_time': round(cur + dur, 3),
                'energy': 0.25,
                'impact': 0.3,
                'act': sl['act'],
                'date': sl['date'],
                'weekday': sl['weekday'],
                'location': sl['location'],
                'day_title': sl['day_title'],
                'summary': sl['summary'],
                'part_label': sl['part_label'],
            })
            cur += dur
        outro_start = cur
        total_dur = outro_start + 3.5

    # Unique visited places for stats line
    places = tl.get('stats', {}).get('places', [])[:8]
    places_str = ' / '.join(places)
    w, h = (1080, 1920) if aspect == '9:16' else (1920, 1080)

    return {
        'output': output_path,
        'width': w,
        'height': h,
        'fps': 30,
        'title': title or j_meta.get('title') or CFG['title'],
        'subtitle': subtitle or j_meta.get('subtitle') or CFG['subtitle'],
        'stats_line': f"{included_days} 个珍贵日子 · {included_photos} 帧精选光影" + (f" · {places_str}" if places_str else ""),
        'outro_title': CFG['outro_title'],
        'outro_subtitle': CFG['outro_subtitle'],
        'outro_stats': CFG['outro_stats'],
        'avatar_path': BLOG_AVATAR if (BLOG_AVATAR and os.path.exists(BLOG_AVATAR)) else '',
        'bgm_path': bgm if (bgm and os.path.exists(bgm)) else '',
        'intro_end': round(intro_end, 3),
        'outro_start': round(outro_start, 3),
        'total_duration': round(total_dur, 3),
        'slides': final_slides,
        '_meta_summary': {
            'days': included_days,
            'photos': included_photos,
            'slides': len(final_slides),
            'duration': round(total_dur, 1),
            'bpm': beats_data['bpm'] if beats_data else 0,
        }
    }

if __name__ == '__main__':
    cfg = build_video_config('/tmp/test_preview.mp4')
    print("Plan summary:", cfg['_meta_summary'])
    print("Intro end:", cfg['intro_end'], "| Outro start:", cfg['outro_start'], "| Total:", cfg['total_duration'])
    for s in cfg['slides'][:6]:
        print(f"  {s['start_time']:6.2f}s->{s['end_time']:6.2f}s ({s['end_time']-s['start_time']:.2f}s) imp={s['impact']:.2f} | {s['date']} | {len(s['images'])} imgs | {s['location']} | {s['day_title']}")
