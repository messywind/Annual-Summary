import os
import re
import json
import math
import hashlib
import sqlite3
import subprocess
from collections import Counter
from config import load_config

CFG = load_config()
ROOT = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(ROOT, 'data')
CACHE_DIR = os.path.join(ROOT, 'cache')
TIMELINE_PATH = os.path.join(DATA_DIR, 'timeline.json')
JOURNAL_DB_PATH = os.path.join(DATA_DIR, 'journal.db')
BEAT_BIN = os.path.join(ROOT, 'tools', 'beat_analyzer')
FIXED_BGM_PATH = os.path.join(DATA_DIR, 'bgm', 'Ave_Mujica_Sora_no_Musica.mp3')
DEFAULT_BGM = FIXED_BGM_PATH if os.path.exists(FIXED_BGM_PATH) else CFG['default_bgm']
BLOG_AVATAR = CFG['avatar_path']

# Studio-verified click-track grid for Ave Mujica - 天球(そら)のMúsica (duration 279.48s)
# Exact tempo: 195.60 BPM -> 1 beat = 0.30675s, half-bar (2 beats) = 0.6135s, full-bar (4 beats) = 1.2270s
# Visual lead compensation (-42ms = ~1.25 frames @ 30fps) counters human retinal/visual-cortex latency
# and MP3 decoder priming so cuts feel dead-on instantaneous with every drum transient!
SORA_NO_MUSICA_BPM = 195.60
SORA_BEAT = 0.30675
SORA_HALF_BAR = SORA_BEAT * 2.0  # 0.6135s
SORA_BAR = SORA_BEAT * 4.0       # 1.2270s
VISUAL_LEAD_SEC = 0.042

SORA_INTRO_END = 5.259
SORA_OUTRO_START = 264.975
SORA_TOTAL_DUR = 278.800

# Major musical drops & structural anchors (raw acoustic timestamps before visual lead)
SORA_MAJOR_DROPS = {
    22.437:  1.00,  # Opening Chorus DROP 1
    42.069:  0.80,  # Verse 1 start
    61.701:  0.82,  # Pre-Chorus 1
    71.517:  1.00,  # Chorus 1 DROP 2
    91.149:  0.96,  # Chorus 1 Part 2
    113.235: 1.00,  # Staccato Break Hit 1
    113.848: 1.00,  # Staccato Break Hit 2
    114.461: 1.00,  # Staccato Break Hit 3
    115.689: 0.90,  # Clean Guitar Interlude
    125.505: 0.82,  # Piano Bridge Vocal
    145.137: 0.92,  # Bridge Rock Lift
    164.769: 0.98,  # Blazing Guitar Solo
    181.947: 0.80,  # Verse 2
    215.895: 1.00,  # Final Chorus DROP 3
    235.527: 0.96,  # Final Chorus Part 2
    255.159: 0.78,  # Quiet Piano Outro
}

ROMAN_MONTHS = {
    1: 'ACT I · 1月', 2: 'ACT II · 2月', 3: 'ACT III · 3月', 4: 'ACT IV · 4月',
    5: 'ACT V · 5月', 6: 'ACT VI · 6月', 7: 'ACT VII · 7月', 8: 'ACT VIII · 8月',
    9: 'ACT IX · 9月', 10: 'ACT X · 10月', 11: 'ACT XI · 11月', 12: 'ACT XII · 12月',
}

# Comprehensive Chinese & major city dictionary for clean all-cities footprint extraction
KNOWN_CITIES = [
    '北京', '上海', '广州', '深圳', '香港', '澳门', '台北',
    '成都', '重庆', '武汉', '杭州', '南京', '苏州', '无锡', '常州', '扬州', '徐州', '南通',
    '济南', '青岛', '淄博', '潍坊', '青州', '烟台', '威海', '泰安', '日照', '临沂', '济宁', '曲阜', '聊城', '德州', '东营', '枣庄',
    '洛阳', '郑州', '开封', '安阳', '西安', '咸阳', '宝鸡',
    '长沙', '株洲', '湘潭', '张家界', '南昌', '九江', '景德镇', '上饶', '赣州',
    '厦门', '福州', '泉州', '漳州', '合肥', '芜湖', '黄山', '淮北', '蚌埠',
    '佛山', '珠海', '东莞', '中山', '惠州', '江门', '汕头', '潮州',
    '宁波', '温州', '嘉兴', '湖州', '绍兴', '金华', '舟山', '台州',
    '天津', '石家庄', '秦皇岛', '承德', '保定', '太原', '大同', '平遥', '呼和浩特',
    '沈阳', '大连', '哈尔滨', '长春', '延吉',
    '昆明', '大理', '丽江', '西双版纳', '贵阳', '南宁', '桂林', '北海', '海口', '三亚',
    '兰州', '敦煌', '西宁', '银川', '乌鲁木齐', '拉萨',
    '东京', '大阪', '京都', '神户', '名古屋', '横滨', '福冈', '札幌', '冲绳', '首尔', '新加坡', '曼谷',
]


def extract_city_name(token):
    if not token:
        return None
    t = token.strip()
    if not t:
        return None
    for c in KNOWN_CITIES:
        if t == c or t == c + '市' or t.startswith(c):
            return c
    return None


def collect_all_visited_cities(tl_days, j_days):
    """Collect all visited cities strictly from user-filled journal locations (no auto-filled EXIF noise).
    Falls back to photo metadata only when the entire journal has zero filled city locations."""
    city_days = Counter()
    first_seen_order = {}
    for idx, d in enumerate(tl_days):
        date_str = d['date']
        dj = j_days.get(date_str, {})
        if dj.get('hidden'):
            continue
        raw_j_loc = (dj.get('location') or '').strip()
        if not raw_j_loc:
            continue
        day_cities = set()
        for part in re.split(r'[、,，;；]+', raw_j_loc):
            c = extract_city_name(part.split(' · ')[0])
            if c:
                day_cities.add(c)
        for c in day_cities:
            city_days[c] += 1
            if c not in first_seen_order:
                first_seen_order[c] = idx

    # Fallback only if user hasn't manually filled any city locations at all
    if not city_days:
        for idx, d in enumerate(tl_days):
            date_str = d['date']
            dj = j_days.get(date_str, {})
            if dj.get('hidden'):
                continue
            day_cities = set()
            for ap in (d.get('apple_locations') or []):
                c = extract_city_name(ap.split(' · ')[0])
                if c:
                    day_cities.add(c)
            for c in day_cities:
                city_days[c] += 1
                if c not in first_seen_order:
                    first_seen_order[c] = idx

    # Sort primarily by days visited descending, tie-break by chronological first appearance
    ordered = sorted(city_days.keys(), key=lambda c: (-city_days[c], first_seen_order[c]))
    return ordered


def prepare_summary_for_video(text):
    """Preserve Markdown links [label](url) and **bold** for rich CoreText rendering (blue + ↗)."""
    if not text:
        return ''
    return re.sub(r'\n{3,}', '\n\n', text).strip()


def visible_text_len(text):
    if not text:
        return 0
    s = re.sub(r'\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)', r'\1', text)
    s = re.sub(r'\*\*([^*]+)\*\*', r'\1', s)
    return len(s.strip())


def resolve_bgm_path(bgm_path=None):
    if bgm_path and os.path.exists(bgm_path):
        return bgm_path
    if os.path.exists(FIXED_BGM_PATH):
        return FIXED_BGM_PATH
    if DEFAULT_BGM and os.path.exists(DEFAULT_BGM):
        return DEFAULT_BGM
    return ''


def is_sora_no_musica(bgm_path):
    if not bgm_path or not os.path.exists(bgm_path):
        return False
    bn = os.path.basename(bgm_path).lower()
    if 'sora_no_musica' in bn or 'mu_sica' in bn or '天球' in bn:
        return True
    try:
        return os.path.getsize(bgm_path) == 6709009
    except OSError:
        return False


def get_beats_for_audio(bgm_path):
    if not bgm_path or not os.path.exists(bgm_path):
        return None
    key = hashlib.sha1((bgm_path + str(os.path.getsize(bgm_path))).encode('utf-8')).hexdigest()[:12]
    cache_p = os.path.join(DATA_DIR, f'beats_{key}.json')
    if os.path.exists(cache_p):
        with open(cache_p, 'r', encoding='utf-8') as f:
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
    cols = {r[1] for r in conn.execute('PRAGMA table_info(days)').fetchall()}
    has_hidden = 'hidden' in cols
    q = (
        'SELECT date, title, text, starred, location, hidden FROM days ORDER BY date ASC'
        if has_hidden
        else 'SELECT date, title, text, starred, location, 0 FROM days ORDER BY date ASC'
    )
    for date, title, text, starred, loc, hidden in conn.execute(q).fetchall():
        res['days'][date] = {
            'title': title or '',
            'text': text or '',
            'starred': json.loads(starred or '[]'),
            'location': loc or '',
            'hidden': bool(hidden),
        }
    conn.close()
    return res


def compute_slide_weight(img_count, summary_len):
    """
    Photo-count driven duration weight:
      - 0..1 photo:  0.72  (~0.61s - 1.23s crisp quick cut)
      - 2..3 photos: 0.98  (~1.23s)
      - 4..6 photos: 1.42  (~1.84s)
      - 7..10 photos: 1.98 (~2.45s)
      - 11..15 photos: 2.60 (~3.07s - 3.68s)
      - 16..21 photos: 3.25 (~3.68s - 4.29s)
      - 22+ photos:   3.95  (~4.29s - 4.91s generous viewing time!)
    Plus a gentle reading bonus when long summary text is present.
    """
    if img_count <= 1:
        w = 0.72
    elif img_count <= 3:
        w = 0.98 + (img_count - 2) * 0.14
    elif img_count <= 6:
        w = 1.36 + (img_count - 4) * 0.18
    elif img_count <= 10:
        w = 1.92 + (img_count - 7) * 0.16
    elif img_count <= 15:
        w = 2.55 + (img_count - 11) * 0.13
    elif img_count <= 21:
        w = 3.20 + (img_count - 16) * 0.12
    else:
        w = 3.95 + min(0.65, (img_count - 22) * 0.09)

    if summary_len > 100:
        w += 0.45
    elif summary_len > 35:
        w += 0.22
    return w


def _section_energy_at(t):
    if t < 22.4:
        return 0.12
    if t < 42.0:
        return 0.42
    if t < 61.7:
        return 0.36
    if t < 71.5:
        return 0.40
    if t < 113.2:
        return 0.43
    if t < 115.7:
        return 0.46
    if t < 145.1:
        return 0.26
    if t < 164.7:
        return 0.38
    if t < 181.9:
        return 0.43
    if t < 215.8:
        return 0.37
    if t < 255.1:
        return 0.44
    return 0.22


def _build_sora_beat_grid():
    """
    Build the exact half-bar (2-beat = 0.6135s) & full-bar (4-beat = 1.2270s) studio grid
    across all 3 phase-locked parts of《天球(そら)のMúsica》.
    Each grid point is (raw_t, is_full_bar_downbeat, drop_impact).
    """
    pts = []

    def add_pt(t_val, is_bar):
        rt = round(t_val, 3)
        # Match major drop within 15ms
        drop_imp = 0.0
        for dt, imp in SORA_MAJOR_DROPS.items():
            if abs(dt - rt) <= 0.020:
                drop_imp = imp
                rt = dt
                break
        if pts and abs(pts[-1][0] - rt) < 0.08:
            pts[-1] = (rt, pts[-1][1] or is_bar, max(pts[-1][2], drop_imp))
        else:
            pts.append((rt, is_bar, drop_imp))

    # Part 1: 5.259s .. 113.235s (anchored at 113.235s, step = 0.6135s = half-bar)
    # 113.235 - 5.259 = 107.976s = 88.0 bars = 176 half-bars
    for hb in range(-176, 1):
        t = 113.235 + hb * SORA_HALF_BAR
        add_pt(t, hb % 2 == 0)

    # Staccato Break: exact 3 hits + interlude downbeat
    add_pt(113.848, True)   # Hit 2 (treat as strong accent!)
    add_pt(114.461, True)   # Hit 3
    add_pt(115.689, True)   # Clean Guitar Interlude

    # Part 2: 115.689s .. 215.895s (163 half-bars; snap cleanly into Drop 3 at 215.895s)
    hb = 1
    while True:
        t = 115.689 + hb * SORA_HALF_BAR
        if t >= 215.895 - 0.38:
            break
        add_pt(t, hb % 2 == 0)
        hb += 1

    # Part 3: 215.895s .. 264.975s (40.0 bars = 80 half-bars)
    for hb3 in range(0, 81):
        t = 215.895 + hb3 * SORA_HALF_BAR
        if t > SORA_OUTRO_START + 0.05:
            break
        add_pt(t, hb3 % 2 == 0)

    return pts


def _plan_sora_dp_photo_weighted(raw_slides):
    """
    Global Dynamic Programming Beat-Grid Aligner:
    Schedules every slide's duration proportionally to its photo count (many photos -> 3..5s,
    1 photo -> 0.6..1.2s), while locking cuts onto exact bar/half-bar downbeats AND rewarding
    hits on all 16 major musical drops & staccato hits of《天球(そら)のMúsica》!
    Applies VISUAL_LEAD_SEC (-42ms) so cuts appear right on the acoustic attack with zero lag.
    """
    n = len(raw_slides)
    grid = _build_sora_beat_grid()
    m = len(grid) - 1  # grid[0] = start, grid[m] = outro_start

    total_span = grid[-1][0] - grid[0][0]
    weights = [sl['base_weight'] for sl in raw_slides]
    total_w = sum(weights)
    ideal_durs = [max(0.58, (w / total_w) * total_span) for w in weights]

    # Cumulative ideal timestamps help prevent global drift across sections
    ideal_cum = [grid[0][0]]
    for d in ideal_durs:
        ideal_cum.append(ideal_cum[-1] + d)

    INF = 1e18
    # dp[i][g] = min cost after placing first i slides ending at grid index g
    dp = [[INF] * (m + 1) for _ in range(n + 1)]
    parent = [[-1] * (m + 1) for _ in range(n + 1)]
    dp[0][0] = 0.0

    MAX_STEP = 14  # up to 14 half-bars = 7 full bars (~8.6s) max per slide

    for i in range(n):
        id_dur = ideal_durs[i]
        img_cnt = len(raw_slides[i]['images'])
        id_end_t = ideal_cum[i + 1]
        min_g = i
        max_g = m - (n - i)
        for g in range(min_g, max_g + 1):
            base_cost = dp[i][g]
            if base_cost >= INF * 0.5:
                continue
            t0 = grid[g][0]
            upper_g2 = min(m - (n - 1 - i), g + MAX_STEP)
            if i == n - 1:
                g2_range = [m]
            else:
                g2_range = range(g + 1, upper_g2 + 1)

            for g2 in g2_range:
                t1, is_bar2, drop_imp2 = grid[g2]
                dur = t1 - t0

                # 1. Photo-count proportional duration fidelity cost
                rel_err = (dur - id_dur) / id_dur
                # Asymmetric penalty: penalize rushing a dense photo day (>10 photos) much harder!
                if img_cnt >= 10 and dur < id_dur:
                    dur_cost = 4.2 * (rel_err * rel_err)
                elif img_cnt <= 2 and dur > id_dur * 1.45:
                    dur_cost = 2.8 * (rel_err * rel_err)
                else:
                    dur_cost = 2.2 * (rel_err * rel_err)

                # Hard floor for dense days so 15..27 photo collages never flash past in 0.6s!
                if img_cnt >= 15 and dur < 2.2:
                    dur_cost += 12.0
                elif img_cnt >= 8 and dur < 1.5:
                    dur_cost += 6.0

                # 2. Gentle macro-timeline anchor so sections stay balanced
                drift_err = (t1 - id_end_t) / 18.0
                drift_cost = 0.12 * (drift_err * drift_err)

                # 3. Musical meter preference: strongly prefer 4-beat full-bar downbeats;
                # allow half-bar (0.614s) cuts mostly on 1-2 photo days in energetic sections
                e_at = _section_energy_at(t1)
                if is_bar2:
                    meter_cost = 0.0
                else:
                    meter_cost = 0.22 if (img_cnt <= 2 and e_at >= 0.36) else 0.78

                # 4. Reward landing exact slide boundaries on major drops & the 3 staccato hits!
                drop_bonus = -1.65 * drop_imp2 if drop_imp2 > 0 else 0.0

                total_c = base_cost + dur_cost + drift_cost + meter_cost + drop_bonus
                if total_c < dp[i + 1][g2]:
                    dp[i + 1][g2] = total_c
                    parent[i + 1][g2] = g

    # Backtrack optimal grid indices
    chosen_g = [0] * (n + 1)
    cur_g = m
    for i in range(n, 0, -1):
        chosen_g[i] = cur_g
        cur_g = parent[i][cur_g]
    chosen_g[0] = 0

    # Convert grid points to visual-lead-compensated timestamps (-42ms for zero-lag drum lock!)
    def lead_t(raw_t):
        return round(max(0.5, raw_t - VISUAL_LEAD_SEC), 3)

    final_tuples = []
    for i in range(n):
        g0 = chosen_g[i]
        g1 = chosen_g[i + 1]
        raw_t0, is_bar0, drop_imp0 = grid[g0]
        raw_t1, _, _ = grid[g1]
        st = lead_t(raw_t0)
        et = lead_t(raw_t1)
        energy = _section_energy_at(raw_t0)
        if drop_imp0 >= 0.85:
            imp = drop_imp0
            is_drop = True
        elif is_bar0:
            imp = min(0.82, 0.35 + energy * 1.1)
            is_drop = False
        else:
            imp = min(0.65, 0.25 + energy * 0.9)
            is_drop = False
        final_tuples.append((raw_slides[i], st, et, energy, round(imp, 3), is_drop))

    return final_tuples, lead_t(grid[0][0]), lead_t(grid[m][0])


def build_video_config(
    output_path,
    aspect='16:9',
    bgm_path=None,
    title=None,
    subtitle=None,
    outro_title=None,
    outro_subtitle=None,
    outro_stats=None,
    max_per_slide=0,
    scope='all_curated'
):
    with open(TIMELINE_PATH, 'r', encoding='utf-8') as f:
        tl = json.load(f)
    journal = load_journal_map()
    j_meta = journal['meta']
    j_days = journal['days']

    bgm = resolve_bgm_path(bgm_path)
    use_sora_grid = is_sora_no_musica(bgm)
    beats_data = None if use_sora_grid else (get_beats_for_audio(bgm) if bgm else None)

    raw_slides = []
    included_days = 0
    included_photos = 0

    for d in tl.get('days', []):
        date_str = d['date']
        items = d.get('day', []) + d.get('night', [])
        dj = j_days.get(date_str, {})
        if dj.get('hidden'):
            continue
        day_title = (dj.get('title') or '').strip()
        summary = prepare_summary_for_video(dj.get('text') or '')
        # STRICT RULE: Only show location if the user explicitly filled it in journal! Never auto-fill!
        loc = (dj.get('location') or '').strip()

        has_text = bool(day_title or summary or loc)
        has_photos = len(items) > 0

        if scope == 'journaled' and not bool(day_title or summary):
            continue
        if not has_text and not has_photos:
            continue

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
        vis_len = visible_text_len(summary)
        for ci, chunk in enumerate(chunks):
            part_label = f"{ci + 1} / {len(chunks)}" if len(chunks) > 1 else ''
            base_weight = compute_slide_weight(len(chunk), vis_len if ci == 0 else 0)
            raw_slides.append({
                'images': chunk,
                'act': act_label,
                'month': d.get('month', int(date_str[5:7])),
                'date': date_str.replace('-', '.'),
                'weekday': '',
                'location': loc,
                'day_title': day_title,
                'summary': summary,
                'part_label': part_label,
                'base_weight': base_weight,
            })

    if not raw_slides:
        raise ValueError('没有可用于剪辑的日期或照片')

    n = len(raw_slides)
    final_slides = []

    if use_sora_grid:
        total_dur = SORA_TOTAL_DUR
        bpm_val = SORA_NO_MUSICA_BPM
        planned, intro_end, outro_start = _plan_sora_dp_photo_weighted(raw_slides)
        for i, (sl, st, et, energy, impact, is_drop) in enumerate(planned):
            prev_date = planned[i - 1][0]['date'] if i > 0 else ''
            next_date = planned[i + 1][0]['date'] if i + 1 < len(planned) else ''
            month_changed = (i == 0) or (planned[i - 1][0]['month'] != sl['month'])
            final_slides.append({
                'images': sl['images'],
                'start_time': st,
                'end_time': et,
                'energy': round(energy, 4),
                'impact': round(impact, 3),
                'is_drop': is_drop,
                'act': sl['act'],
                'date': sl['date'],
                'prev_date': prev_date,
                'next_date': next_date,
                'month_changed': month_changed,
                'weekday': '',
                'location': sl['location'],
                'day_title': sl['day_title'],
                'summary': sl['summary'],
                'part_label': sl['part_label'],
            })
    elif beats_data and beats_data.get('beats'):
        total_dur = float(beats_data['duration'])
        bpm_val = beats_data['bpm']
        beats = beats_data['beats']

        def nearest_beat(target_t):
            return min(beats, key=lambda b: abs(b['t'] - target_t))

        intro_end = max(0.5, nearest_beat(4.90)['t'] - VISUAL_LEAD_SEC)
        outro_start = max(intro_end + 5.0, nearest_beat(max(total_dur - 7.5, total_dur * 0.94))['t'] - VISUAL_LEAD_SEC)
        span = max(10.0, outro_start - intro_end)
        downbeats = [b for b in beats if int(round(b.get('idx', 0))) % 2 == 0 and intro_end < b['t'] - VISUAL_LEAD_SEC < outro_start]

        weights = [sl['base_weight'] for sl in raw_slides]
        total_w = sum(weights)
        cuts = [intro_end]
        cum = 0.0
        for i in range(n - 1):
            cum += weights[i]
            ideal_t = intro_end + (cum / total_w) * span
            rem = n - 1 - i
            max_allowed = outro_start - rem * 0.55
            cands = [b for b in downbeats if cuts[-1] + 0.55 <= b['t'] - VISUAL_LEAD_SEC <= max_allowed]
            if cands:
                chosen = min(cands, key=lambda b: abs((b['t'] - VISUAL_LEAD_SEC) - ideal_t))
                cuts.append(round(chosen['t'] - VISUAL_LEAD_SEC, 3))
            else:
                cuts.append(round(min(max_allowed, max(cuts[-1] + 0.55, ideal_t)), 3))
        cuts.append(round(outro_start, 3))

        for i, sl in enumerate(raw_slides):
            st = cuts[i]
            et = cuts[i + 1]
            nb = nearest_beat(st)
            prev_date = raw_slides[i - 1]['date'] if i > 0 else ''
            next_date = raw_slides[i + 1]['date'] if i + 1 < n else ''
            month_changed = (i == 0) or (raw_slides[i - 1]['month'] != sl['month'])
            final_slides.append({
                'images': sl['images'],
                'start_time': st,
                'end_time': et,
                'energy': round(nb['energy'], 4),
                'impact': 0.72,
                'is_drop': False,
                'act': sl['act'],
                'date': sl['date'],
                'prev_date': prev_date,
                'next_date': next_date,
                'month_changed': month_changed,
                'weekday': '',
                'location': sl['location'],
                'day_title': sl['day_title'],
                'summary': sl['summary'],
                'part_label': sl['part_label'],
            })
    else:
        bpm_val = 0
        intro_end = 3.5
        cur = intro_end
        for i, sl in enumerate(raw_slides):
            dur = round(1.4 * sl['base_weight'], 3)
            prev_date = raw_slides[i - 1]['date'] if i > 0 else ''
            next_date = raw_slides[i + 1]['date'] if i + 1 < n else ''
            month_changed = (i == 0) or (raw_slides[i - 1]['month'] != sl['month'])
            final_slides.append({
                'images': sl['images'],
                'start_time': round(cur, 3),
                'end_time': round(cur + dur, 3),
                'energy': 0.25,
                'impact': 0.35,
                'is_drop': False,
                'act': sl['act'],
                'date': sl['date'],
                'prev_date': prev_date,
                'next_date': next_date,
                'month_changed': month_changed,
                'weekday': '',
                'location': sl['location'],
                'day_title': sl['day_title'],
                'summary': sl['summary'],
                'part_label': sl['part_label'],
            })
            cur += dur
        outro_start = cur
        total_dur = outro_start + 3.5

    # Opening stats_line: ONLY all visited city names (no "145个珍贵日子 · 850帧精选光影", no 8-city truncation!)
    all_cities = collect_all_visited_cities(tl.get('days', []), j_days)
    cities_line = ' · '.join(all_cities)

    w, h = (1080, 1920) if aspect == '9:16' else (1920, 1080)

    resolved_title = title or j_meta.get('title') or CFG['title']
    resolved_subtitle = subtitle or j_meta.get('subtitle') or CFG['subtitle']
    resolved_outro_title = outro_title or j_meta.get('outro_title') or CFG['outro_title']
    resolved_outro_subtitle = outro_subtitle or j_meta.get('outro_subtitle') or CFG['outro_subtitle']
    resolved_outro_stats = outro_stats or j_meta.get('outro_stats') or CFG['outro_stats']

    return {
        'output': output_path,
        'width': w,
        'height': h,
        'fps': 30,
        'title': resolved_title,
        'subtitle': resolved_subtitle,
        'stats_line': cities_line,
        'outro_title': resolved_outro_title,
        'outro_subtitle': resolved_outro_subtitle,
        'outro_stats': resolved_outro_stats,
        'avatar_path': BLOG_AVATAR if (BLOG_AVATAR and os.path.exists(BLOG_AVATAR)) else '',
        'bgm_path': bgm,
        'intro_end': round(intro_end, 3),
        'outro_start': round(outro_start, 3),
        'total_duration': round(total_dur, 3),
        'slides': final_slides,
        '_meta_summary': {
            'days': included_days,
            'photos': included_photos,
            'slides': len(final_slides),
            'duration': round(total_dur, 1),
            'bpm': bpm_val,
            'cities': all_cities,
            'track': 'Ave Mujica - 天球(そら)のMúsica' if use_sora_grid else os.path.basename(bgm or ''),
        }
    }


if __name__ == '__main__':
    cfg = build_video_config('/tmp/test_preview.mp4')
    print("Plan summary:", cfg['_meta_summary'])
    print("All cities stats_line:", cfg['stats_line'])
    by_cnt = [(len(s['images']), round(s['end_time'] - s['start_time'], 3), s['date']) for s in cfg['slides']]
    print("Top 10 densest photo days -> scheduled durations:")
    for cnt, dur, dt in sorted(by_cnt, reverse=True)[:10]:
        print(f"  {dt}: {cnt:2d} photos -> {dur:.3f}s")
    print("Sample 1-photo days -> scheduled durations:")
    for cnt, dur, dt in [x for x in by_cnt if x[0] == 1][:8]:
        print(f"  {dt}: {cnt:2d} photo  -> {dur:.3f}s")
    empty_locs = sum(1 for s in cfg['slides'] if not s['location'])
    print(f"Slides with manual location: {len(cfg['slides']) - empty_locs} | Slides without location (kept empty, NOT auto-filled): {empty_locs}")
