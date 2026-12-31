import os
import re
import json
import math
import random
import hashlib
import sqlite3
import subprocess
from collections import Counter
from config import load_config

CFG = load_config()
ROOT = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(ROOT, 'data')
ASSETS_DIR = os.path.join(DATA_DIR, 'assets')
CACHE_DIR = os.path.join(ROOT, 'cache')
TIMELINE_PATH = os.path.join(DATA_DIR, 'timeline.json')
JOURNAL_DB_PATH = os.path.join(DATA_DIR, 'journal.db')
BEAT_BIN = os.path.join(ROOT, 'tools', 'beat_analyzer')
FIXED_BGM_PATH = os.path.join(DATA_DIR, 'bgm', 'Ave_Mujica_Sora_no_Musica.mp3')
DEFAULT_BGM = FIXED_BGM_PATH if os.path.exists(FIXED_BGM_PATH) else CFG['default_bgm']
BLOG_AVATAR = CFG['avatar_path']
INTRO_GIF_PATH = os.path.join(ASSETS_DIR, 'intro_masquerade.gif')
EMBLEM_IMG_PATH = os.path.join(ASSETS_DIR, 'prima_aurora_logo.webp')
COVER_BG_IMG_PATH = os.path.join(ASSETS_DIR, 'prima_aurora_kv2.webp')
OUTRO_BG_IMG_PATH = os.path.join(ASSETS_DIR, 'prima_aurora_kv1.webp')
FOOTPRINT_MAP_PATH = os.path.join(ASSETS_DIR, 'footprint_map.jpg')
STAMPS_DIR = os.path.join(ASSETS_DIR, 'stamps')
BAND_PATHS = [os.path.join(ASSETS_DIR, 'band', name + '.mov')
              for name in ('amoris', 'timoris', 'doloris', 'mortis', 'oblivionis')]
INTRO_STAMP_FILES = ['sakiko-1.png', 'uika-1.png', 'mutsumi-1.png', 'umiri-1.png', 'nyamu-1.png']
OUTRO_STAMP_FILES = ['tomori-1.png', 'anon-1.png', 'raana-1.png', 'soyo-1.png', 'taki-1.png']

VIDEO_FPS = 60
SORA_NO_MUSICA_BPM = 196
SORA_SONG_END = 276.629   # Final audible reverb second of《天球(そら)のMúsica》
OUTRO_SILENT_DUR = 5.600  # 1.6s velvet curtain close-and-open interlude + 4.0s silent lingering ending
SORA_TOTAL_DUR = round(SORA_SONG_END + OUTRO_SILENT_DUR, 3)
VISUAL_LEAD_SEC = 0.042  # Generic analyzer only; the fixed track uses decoded onset times.

SORA_AUDIO_SHA256 = 'dee151b8f072075fc0685713d9338fc1060d0eac59204bbf9b856c73e46201e5'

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
    if not bgm_path or not os.path.isfile(bgm_path) or os.path.getsize(bgm_path) != 6709009:
        return False
    with open(bgm_path, 'rb') as audio:
        return hashlib.sha256(audio.read()).hexdigest() == SORA_AUDIO_SHA256


def read_lyric_cues(path, duration):
    entries = {}
    with open(path, encoding='utf-8-sig') as lyrics:
        for line in lyrics:
            rest = line.strip()
            times = []
            while match := re.match(r'^\[(\d+):([0-5]\d(?:\.\d{1,3})?)\]', rest):
                times.append(int(match[1]) * 60 + float(match[2]))
                rest = rest[match.end():]
            for t in times:
                if t < duration:
                    entries[t] = rest.strip()
    starts = sorted(entries)
    return [{'start': t, 'end': min(end, t + 10), 'text': entries[t]}
            for t, end in zip(starts, starts[1:] + [duration]) if entries[t]]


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
    if img_count <= 3:
        w = 1.28 + img_count * 0.05
    elif img_count <= 6:
        w = 1.50 + (img_count - 4) * 0.18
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
    # Aligned to decoded 190/196 BPM section boundaries of《天球(そら)のMúsica》
    if t < 21.70:
        return 0.12
    if t < 41.30:
        return 0.43  # Opening Chorus (21.744s .. 41.336s)
    if t < 60.90:
        return 0.36  # Verse 1
    if t < 70.70:
        return 0.40  # Pre-Chorus 1
    if t < 113.55:
        return 0.44  # Chorus 1 (70.724s .. 113.581s)
    if t < 115.40:
        return 0.46  # Staccato Break
    if t < 145.70:
        return 0.26  # Clean Guitar & Piano Bridge (190 BPM)
    if t < 165.90:
        return 0.38  # Bridge Rock Lift
    if t < 181.85:
        return 0.43  # Guitar Solo
    if t < 214.85:
        return 0.37  # Verse 2 & Pre-Chorus 2
    if t < 254.55:
        return 0.45  # Final Chorus (215.404s .. 254.588s)
    return 0.20      # Quiet Piano Outro (254.588s .. end)


def _build_sora_beat_grid():
    # Origins are measured in decoded audio time. The interlude changes tempo and the finale re-enters off the preceding grid.
    sections = [
        (21.744, 190, range(-26, 0), {}),
        (21.744, 196, range(152), {0: 1.0, 32: .80, 64: .82, 80: 1.0, 112: .96, 150: 1.0, 151: 1.0}),
        (115.418, 190, range(103), {0: 1.0, 16: .82, 48: .92, 80: .98}),
        (181.876, 196, range(-2, 53), {0: .80}),
        (214.305, 196, range(1), {0: 1.0}),
        (215.404, 196, range(101), {0: 1.0, 32: .96, 64: .78}),
    ]
    return [(round(origin + i * 120 / bpm, 3), i % 2 == 0, accents.get(i, 0))
            for origin, bpm, indices, accents in sections for i in indices]


def _sora_cut_indices(grid, raw_slides):
    n = len(raw_slides)
    m = len(grid) - 1
    weights = [sl['base_weight'] for sl in raw_slides]
    total_w = sum(weights)
    if n > m:
        # Dense exports can exhaust the half-bars. Subdivide in frame space so every cut is renderable.
        if n > round(grid[-1][0] * VIDEO_FPS) - round(grid[0][0] * VIDEO_FPS):
            raise ValueError('镜头数量超过这首音乐可容纳的视频帧数，请减少分镜')
        while len(grid) - 1 < n:
            finer = []
            for a, b in zip(grid, grid[1:]):
                finer.append(a)
                f1, f2 = round(a[0] * VIDEO_FPS), round(b[0] * VIDEO_FPS)
                if f2 - f1 >= 2:
                    finer.append((((f1 + f2) // 2) / VIDEO_FPS, False, 0))
            grid[:] = finer + [grid[-1]]
        spare = len(grid) - 1 - n
        chosen = [0]
        prefix = 0.0
        for i, w in enumerate(weights, 1):
            prefix += w
            chosen.append(i + round(spare * prefix / total_w))
        return chosen

    min_step = 2 if m >= 2 * n else 1
    total_span = grid[-1][0] - grid[0][0]
    ideal_durs = [w / total_w * total_span for w in weights]

    # Cumulative ideal timestamps help prevent global drift across sections
    ideal_cum = [grid[0][0]]
    for d in ideal_durs:
        ideal_cum.append(ideal_cum[-1] + d)

    INF = 1e18
    # dp[i][g] = min cost after placing first i slides ending at grid index g
    dp = [[INF] * (m + 1) for _ in range(n + 1)]
    parent = [[-1] * (m + 1) for _ in range(n + 1)]
    dp[0][0] = 0.0

    max_step = max(14, math.ceil(m * max(weights) / total_w) + 4)

    for i in range(n):
        id_dur = ideal_durs[i]
        img_cnt = len(raw_slides[i]['images'])
        id_end_t = ideal_cum[i + 1]
        min_g = i * min_step
        max_g = m - (n - i) * min_step
        for g in range(min_g, max_g + 1):
            base_cost = dp[i][g]
            if base_cost >= INF * 0.5:
                continue
            t0 = grid[g][0]
            upper_g2 = min(m - (n - 1 - i) * min_step, g + max_step)
            if i == n - 1:
                g2_range = [m]
            else:
                g2_range = range(g + min_step, upper_g2 + 1)

            for g2 in g2_range:
                t1, is_bar2, drop_imp2 = grid[g2]
                dur = t1 - t0

                # A short hold costs more than missing an accent when the timeline is crowded.
                rel_err = (dur - id_dur) / min(id_dur, 5.0)
                dur_cost = (4.2 if img_cnt >= 10 and dur < id_dur else 2.2) * rel_err ** 2
                if dur < 1.15:
                    dur_cost += 4.0

                # Hard floor for dense days so 15..27 photo collages never flash past in 0.6s!
                if img_cnt >= 15 and dur < 2.2:
                    dur_cost += 12.0
                elif img_cnt >= 8 and dur < 1.5:
                    dur_cost += 6.0

                # 2. Gentle macro-timeline anchor so sections stay balanced
                drift_err = (t1 - id_end_t) / 18.0
                drift_cost = 0.12 * (drift_err * drift_err)

                meter_cost = 0.0 if is_bar2 else 0.25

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
    return chosen_g


def _plan_sora_dp_photo_weighted(raw_slides):
    grid = _build_sora_beat_grid()
    chosen = _sora_cut_indices(grid, raw_slides)
    final_tuples = []
    for i, (g0, g1) in enumerate(zip(chosen, chosen[1:])):
        st, is_bar0, drop_imp0 = grid[g0]
        et = grid[g1][0]
        energy = _section_energy_at(st)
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

    return final_tuples, grid[0][0], grid[-1][0]


def select_preview_slides(raw_slides, count=4, rng=None):
    """Randomly pick 3-4 diverse representative days (sparse, medium, dense, literary/text-rich)
    sorted chronologically so quick preview exercises every layout & typography mode."""
    n = len(raw_slides)
    if n <= count:
        return list(raw_slides)
    r = rng if rng is not None else random
    buckets = [
        [i for i, s in enumerate(raw_slides) if 1 <= len(s['images']) <= 2],
        [i for i, s in enumerate(raw_slides) if 3 <= len(s['images']) <= 7],
        [i for i, s in enumerate(raw_slides) if len(s['images']) >= 8],
        [i for i, s in enumerate(raw_slides) if len(s['images']) == 0 or (len(s['day_title']) > 0 and len(s['summary']) == 0)],
    ]
    picked = []
    used = set()
    for b in buckets:
        avail = [i for i in b if i not in used]
        if avail and len(picked) < count:
            idx = r.choice(avail)
            picked.append(idx)
            used.add(idx)
    remaining = [i for i in range(n) if i not in used]
    while len(picked) < count and remaining:
        idx = r.choice(remaining)
        picked.append(idx)
        used.add(idx)
        remaining.remove(idx)
    picked.sort()
    return [raw_slides[i] for i in picked]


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
    scope='all_curated',
    preview_mode=False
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

    if preview_mode:
        raw_slides = select_preview_slides(raw_slides, count=4)

    n = len(raw_slides)
    final_slides = []
    bgm_offset = 0.0
    out_fps = 30 if preview_mode else VIDEO_FPS

    if preview_mode and use_sora_grid:
        # Quick Preview (~22s): starts 4.5 bars before 21.744s so Cover + Storybook Opening (5.51s)
        # lands Slide 1 directly on Chorus 1 DROP, followed by 4 diverse days, velvet curtain interlude & silent ending!
        bpm_val = SORA_NO_MUSICA_BPM
        bar = 240.0 / 196.0  # 1.2245s per full 4-beat bar
        bgm_offset = round(21.744 - 4.5 * bar, 3)  # 16.234s
        intro_end = round(21.744 - bgm_offset, 3)  # 5.510s
        weights = [sl['base_weight'] for sl in raw_slides]
        w_sum = sum(weights) or 1.0
        total_bars = max(n, 9)
        alloc = [max(1, round(total_bars * w / w_sum)) for w in weights]
        while sum(alloc) > total_bars:
            idx_max = max(range(n), key=lambda k: alloc[k])
            if alloc[idx_max] <= 1:
                break
            alloc[idx_max] -= 1
        while sum(alloc) < total_bars:
            idx_min = max(range(n), key=lambda k: weights[k] / alloc[k])
            alloc[idx_min] += 1

        cur = intro_end
        for i, sl in enumerate(raw_slides):
            st = round(cur, 3)
            et = round(cur + alloc[i] * bar, 3)
            prev_date = raw_slides[i - 1]['date'] if i > 0 else ''
            next_date = raw_slides[i + 1]['date'] if i + 1 < n else ''
            month_changed = (i == 0) or (raw_slides[i - 1]['month'] != sl['month'])
            final_slides.append({
                'images': sl['images'],
                'start_time': st,
                'end_time': et,
                'energy': 0.43,
                'impact': 1.0 if i == 0 else 0.78,
                'is_drop': i == 0,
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
            cur = et
        outro_start = round(cur, 3)
        total_dur = round(outro_start + OUTRO_SILENT_DUR, 3)
    elif preview_mode:
        bpm_val = beats_data['bpm'] if (beats_data and beats_data.get('bpm')) else 0
        intro_end = 5.2
        cur = intro_end
        for i, sl in enumerate(raw_slides):
            dur = round(max(1.8, min(3.4, 1.5 * sl['base_weight'])), 3)
            prev_date = raw_slides[i - 1]['date'] if i > 0 else ''
            next_date = raw_slides[i + 1]['date'] if i + 1 < n else ''
            month_changed = (i == 0) or (raw_slides[i - 1]['month'] != sl['month'])
            final_slides.append({
                'images': sl['images'],
                'start_time': round(cur, 3),
                'end_time': round(cur + dur, 3),
                'energy': 0.38,
                'impact': 0.85 if i == 0 else 0.65,
                'is_drop': i == 0,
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
        outro_start = round(cur, 3)
        total_dur = round(outro_start + OUTRO_SILENT_DUR, 3)
    elif use_sora_grid:
        bpm_val = SORA_NO_MUSICA_BPM
        planned, intro_end, outro_start = _plan_sora_dp_photo_weighted(raw_slides)
        total_dur = round(outro_start + OUTRO_SILENT_DUR, 3)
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
        song_dur = float(beats_data['duration'])
        bpm_val = beats_data['bpm']
        beats = beats_data['beats']

        def nearest_beat(target_t):
            return min(beats, key=lambda b: abs(b['t'] - target_t))

        intro_end = max(0.5, nearest_beat(5.20)['t'] - VISUAL_LEAD_SEC)
        outro_start = max(intro_end + 5.0, round(song_dur - 0.25, 3))
        total_dur = round(outro_start + OUTRO_SILENT_DUR, 3)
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

    raw_lyrics = read_lyric_cues(os.path.join(ROOT, 'tools', 'sora-no-musica.lrc'), SORA_SONG_END) if use_sora_grid else []
    lyrics = []
    for cue in raw_lyrics:
        adj_start = round(cue['start'] - bgm_offset, 3)
        adj_end = round(cue['end'] - bgm_offset, 3)
        if adj_end <= 0 or adj_start >= outro_start:
            continue
        lyrics.append({
            'start': max(0.0, adj_start),
            'end': min(outro_start, adj_end),
            'text': cue['text'],
            'burst': _section_energy_at(cue['start']) >= 0.42,
        })

    intro_stamps = [os.path.join(STAMPS_DIR, f) for f in INTRO_STAMP_FILES if os.path.exists(os.path.join(STAMPS_DIR, f))]
    outro_stamps = [os.path.join(STAMPS_DIR, f) for f in OUTRO_STAMP_FILES if os.path.exists(os.path.join(STAMPS_DIR, f))]

    return {
        'output': output_path,
        'width': w,
        'height': h,
        'fps': out_fps,
        'title': resolved_title,
        'subtitle': resolved_subtitle,
        'stats_line': cities_line,
        'outro_title': resolved_outro_title,
        'outro_subtitle': resolved_outro_subtitle,
        'outro_stats': resolved_outro_stats,
        'avatar_path': BLOG_AVATAR if (BLOG_AVATAR and os.path.exists(BLOG_AVATAR)) else '',
        'intro_gif_path': INTRO_GIF_PATH if os.path.exists(INTRO_GIF_PATH) else '',
        'emblem_path': EMBLEM_IMG_PATH if os.path.exists(EMBLEM_IMG_PATH) else '',
        'cover_bg_path': COVER_BG_IMG_PATH if os.path.exists(COVER_BG_IMG_PATH) else '',
        'outro_bg_path': OUTRO_BG_IMG_PATH if os.path.exists(OUTRO_BG_IMG_PATH) else '',
        'footprint_map_path': FOOTPRINT_MAP_PATH if os.path.exists(FOOTPRINT_MAP_PATH) else '',
        'intro_band': BAND_PATHS if all(map(os.path.isfile, BAND_PATHS)) else [],
        'intro_stamps': intro_stamps,
        'outro_stamps': outro_stamps,
        'bgm_path': bgm,
        'bgm_offset': round(bgm_offset, 3),
        'bgm_end': round(outro_start, 3),
        'lyrics': lyrics,
        'intro_end': round(intro_end, 3),
        'outro_start': round(outro_start, 3),
        'total_duration': round(total_dur, 3),
        'slides': final_slides,
        '_meta_summary': {
            'days': len(raw_slides) if preview_mode else included_days,
            'photos': sum(len(s['images']) for s in raw_slides) if preview_mode else included_photos,
            'slides': len(final_slides),
            'duration': round(total_dur, 1),
            'bpm': bpm_val,
            'cities': all_cities,
            'preview': preview_mode,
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
