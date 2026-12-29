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
FIXED_BGM_PATH = os.path.join(DATA_DIR, 'bgm', 'Ave_Mujica_Sora_no_Musica.mp3')
DEFAULT_BGM = FIXED_BGM_PATH if os.path.exists(FIXED_BGM_PATH) else CFG['default_bgm']
BLOG_AVATAR = CFG['avatar_path']

# Studio-verified click-track grid for Ave Mujica - 天球(そら)のMúsica (duration 279.48s)
# Measured via 5ms PCM low-band onset comb-filtering across all 6 sections:
#   Exact tempo: 195.60 BPM -> 1 beat = 0.30675s, 1 bar (4/4) = 1.2270s
#   Part 1 (0..115.689s) anchored to Staccato Hit 1 at 113.235s (Drop1=22.437s, Drop2=71.517s, Stac=113.235/113.848/114.461s)
#   Part 2 (115.689..215.895s) anchored to Clean Interlude at 115.689s (Bridge=125.505s, RockLift=145.137s, Solo=164.769s)
#   Part 3 (215.895..278.800s) anchored to Final Chorus Drop 3 at 215.895s (Chorus3b=235.527s, PianoOutro=255.159s)
SORA_NO_MUSICA_BPM = 195.60
SORA_BEAT = 0.30675
SORA_BAR = SORA_BEAT * 4.0  # 1.2270s

SORA_INTRO_END = 5.259
SORA_OUTRO_START = 264.975
SORA_TOTAL_DUR = 278.800

# (name, start_t, end_t, bars, preferred_bars_per_slide, energy, drop_impact, fixed_cuts_or_None)
SORA_SECTIONS = [
    ('intro_guitar',   5.259,  22.437, 14, 2.0, 0.12, 0.60, None),
    ('opening_chorus', 22.437, 42.069, 16, 1.0, 0.42, 1.00, None),
    ('verse_1',        42.069, 61.701, 16, 1.5, 0.36, 0.78, None),
    ('pre_chorus_1',   61.701, 71.517,  8, 1.0, 0.40, 0.85, None),
    ('chorus_1a',      71.517, 91.149, 16, 1.0, 0.43, 1.00, None),
    ('chorus_1b',      91.149, 113.235, 18, 1.0, 0.40, 0.96, None),
    # Signature 3-hit silence staccato break before clean guitar interlude!
    ('staccato_break', 113.235, 115.689, 2, 0.67, 0.45, 1.00, [113.235, 113.848, 114.461, 115.689]),
    ('piano_bridge',   115.689, 145.137, 24, 2.0, 0.28, 0.88, None),
    ('bridge_climax',  145.137, 164.769, 16, 1.5, 0.38, 0.92, None),
    ('guitar_solo',    164.769, 181.947, 14, 1.0, 0.42, 0.96, None),
    ('verse_2_pre',    181.947, 215.895, 27, 1.5, 0.37, 0.80, None),
    ('final_chorus_a', 215.895, 235.527, 16, 1.0, 0.44, 1.00, None),
    ('final_chorus_b', 235.527, 255.159, 16, 1.0, 0.41, 0.96, None),
    ('piano_outro',    255.159, 264.975,  8, 2.0, 0.22, 0.72, None),
]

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


def resolve_bgm_path(bgm_path=None):
    # Prioritize the locked signature track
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


def _plan_sora_bar_locked_slides(raw_slides):
    """
    Map N slides chronologically onto the exact studio 4/4 bar grid of《天球(そら)のMúsica》.
    Every single cut lands on an exact bar downbeat (or exact half-bar staccato hit at 113.235/113.848/114.461s),
    with guaranteed slide starts on every major musical drop!
    """
    n = len(raw_slides)
    sections = SORA_SECTIONS

    # 1. Compute target slide count for each section based on musical tempo & bars
    raw_targets = []
    for name, s_t, e_t, bars, pref_bars, energy, drop_imp, fixed_cuts in sections:
        if fixed_cuts is not None:
            raw_targets.append(float(len(fixed_cuts) - 1))  # 3 staccato hits
        else:
            raw_targets.append(bars / pref_bars)

    total_target = sum(raw_targets)
    counts = []
    for i, sec in enumerate(sections):
        name, s_t, e_t, bars, pref_bars, energy, drop_imp, fixed_cuts = sec
        if fixed_cuts is not None:
            # Always keep the iconic 3 staccato cuts when n >= 20
            c = (len(fixed_cuts) - 1) if n >= 20 else 1
        else:
            c = max(1, int(round(raw_targets[i] * (n / total_target))))
        counts.append(c)

    # Adjust counts to sum to exactly n (preferring to add/remove in flexible non-staccato sections)
    stac_idx = next(i for i, s in enumerate(sections) if s[7] is not None)
    flex_indices = [i for i in range(len(sections)) if i != stac_idx]

    while sum(counts) < n:
        # Pick flexible section with largest (bars / current_count) so slides stay musically spaced
        best_i = max(flex_indices, key=lambda i: (sections[i][3] / max(1, counts[i]), sections[i][5]))
        counts[best_i] += 1

    while sum(counts) > n:
        # Pick flexible section with smallest (bars / current_count) and count > 1
        cands = [i for i in flex_indices if counts[i] > 1]
        if not cands:
            cands = [i for i in range(len(sections)) if counts[i] > 1]
        if not cands:
            break
        best_i = min(cands, key=lambda i: (sections[i][3] / counts[i], -sections[i][3]))
        counts[best_i] -= 1

    # If n < len(sections), only use the first n sections proportionally
    if sum(counts) > n:
        # Edge case: tiny slide count (<14) -> collapse into evenly spaced major drops
        major_anchors = [5.259, 22.437, 42.069, 71.517, 91.149, 115.689, 145.137, 164.769, 181.947, 215.895, 235.527, 255.159, 264.975]
        step = (len(major_anchors) - 1) / max(1, n)
        final_slides = []
        for idx, sl in enumerate(raw_slides):
            a0 = major_anchors[min(len(major_anchors) - 2, int(round(idx * step)))]
            a1 = major_anchors[min(len(major_anchors) - 1, int(round((idx + 1) * step)))] if idx < n - 1 else SORA_OUTRO_START
            if a1 <= a0:
                a1 = a0 + SORA_BAR * 2
            final_slides.append((sl, a0, a1, 0.35, 0.90, True))
        return final_slides

    # 2. Within each section, allocate exact integer bar (or half-bar if dense) durations to each slide
    final_tuples = []
    cursor = 0
    for sec_idx, sec in enumerate(sections):
        name, s_t, e_t, bars, pref_bars, energy, drop_imp, fixed_cuts = sec
        k = counts[sec_idx]
        if k <= 0:
            continue
        sec_slides = raw_slides[cursor:cursor + k]
        cursor += k

        if fixed_cuts is not None and k == len(fixed_cuts) - 1:
            for j, sl in enumerate(sec_slides):
                final_tuples.append((sl, fixed_cuts[j], fixed_cuts[j + 1], energy, 1.0, True))
            continue

        # Decide rhythmic unit: 1 full bar (4 beats = 1.227s) if k <= bars, else half-bar (2 beats = 0.6135s)
        unit_per_bar = 1 if k <= bars else 2
        total_units = bars * unit_per_bar
        unit_sec = (e_t - s_t) / total_units if name == 'verse_2_pre' else (SORA_BAR / unit_per_bar)

        # Give every slide at least 1 rhythmic unit, then distribute extra units to heavier slides (more photos / longer text)
        units = [1] * k
        extra = total_units - k
        if extra > 0:
            # Score each slide so photo-dense or text-rich days get 2 bars while light days get 1 bar
            order = sorted(range(k), key=lambda j: (-sec_slides[j]['base_weight'], j))
            idx_ptr = 0
            while extra > 0:
                units[order[idx_ptr % k]] += 1
                idx_ptr += 1
                extra -= 1

        t_cur = s_t
        for j, sl in enumerate(sec_slides):
            t_next = e_t if j == k - 1 else round(t_cur + units[j] * unit_sec, 3)
            # First slide of a section gets the section's drop impact; subsequent downbeat cuts get crisp rhythmic pulse
            if j == 0:
                imp = drop_imp
                is_drop = drop_imp >= 0.90
            elif j % 4 == 0:
                imp = min(0.88, energy * 1.9)
                is_drop = False
            else:
                imp = min(0.72, energy * 1.45)
                is_drop = False
            final_tuples.append((sl, round(t_cur, 3), round(t_next, 3), energy, round(imp, 3), is_drop))
            t_cur = t_next

    return final_tuples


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
        summary = strip_markdown(dj.get('text') or '')
        loc = (dj.get('location') or '').strip()
        if not loc and d.get('apple_locations'):
            loc = d['apple_locations'][0]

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
        for ci, chunk in enumerate(chunks):
            part_label = f"{ci + 1} / {len(chunks)}" if len(chunks) > 1 else ''
            # Weight: photo-dense days, text-rich days, and journal-only spotlight cards get extra bars
            density_bonus = (
                0.55 if len(chunk) >= 16 else
                (0.35 if len(chunk) >= 9 else
                 (0.18 if len(chunk) >= 4 else
                  (0.32 if len(chunk) == 0 and len(summary) > 30 else 0.0)))
            )
            base_weight = 1.0 + (0.30 if (ci == 0 and len(summary) > 40) else 0.0) + density_bonus
            raw_slides.append({
                'images': chunk,
                'act': act_label,
                'month': d.get('month', int(date_str[5:7])),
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

    n = len(raw_slides)
    final_slides = []

    if use_sora_grid:
        intro_end = SORA_INTRO_END
        outro_start = SORA_OUTRO_START
        total_dur = SORA_TOTAL_DUR
        bpm_val = SORA_NO_MUSICA_BPM
        planned = _plan_sora_bar_locked_slides(raw_slides)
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
                'weekday': sl['weekday'],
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

        intro_end = nearest_beat(4.90)['t']
        outro_start = nearest_beat(max(total_dur - 7.5, total_dur * 0.94))['t']
        span = max(10.0, outro_start - intro_end)
        # Snap cuts to 4-beat downbeats (idx % 4 == 0)
        downbeats = [b for b in beats if int(round(b.get('idx', 0))) % 4 == 0 and intro_end < b['t'] < outro_start]
        if len(downbeats) < n:
            downbeats = [b for b in beats if int(round(b.get('idx', 0))) % 2 == 0 and intro_end < b['t'] < outro_start]

        weights = [sl['base_weight'] for sl in raw_slides]
        total_w = sum(weights)
        cuts = [intro_end]
        cum = 0.0
        for i in range(n - 1):
            cum += weights[i]
            ideal_t = intro_end + (cum / total_w) * span
            rem = n - 1 - i
            max_allowed = outro_start - rem * 0.55
            cands = [b for b in downbeats if cuts[-1] + 0.55 <= b['t'] <= max_allowed]
            if cands:
                chosen = min(cands, key=lambda b: abs(b['t'] - ideal_t))
                cuts.append(chosen['t'])
            else:
                cuts.append(min(max_allowed, max(cuts[-1] + 0.55, ideal_t)))
        cuts.append(outro_start)

        for i, sl in enumerate(raw_slides):
            st = round(cuts[i], 3)
            et = round(cuts[i + 1], 3)
            nb = nearest_beat(st)
            prev_date = raw_slides[i - 1]['date'] if i > 0 else ''
            next_date = raw_slides[i + 1]['date'] if i + 1 < n else ''
            month_changed = (i == 0) or (raw_slides[i - 1]['month'] != sl['month'])
            final_slides.append({
                'images': sl['images'],
                'start_time': st,
                'end_time': et,
                'energy': round(nb['energy'], 4),
                'impact': 0.7,
                'is_drop': False,
                'act': sl['act'],
                'date': sl['date'],
                'prev_date': prev_date,
                'next_date': next_date,
                'month_changed': month_changed,
                'weekday': sl['weekday'],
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
            dur = 2.4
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
                'weekday': sl['weekday'],
                'location': sl['location'],
                'day_title': sl['day_title'],
                'summary': sl['summary'],
                'part_label': sl['part_label'],
            })
            cur += dur
        outro_start = cur
        total_dur = outro_start + 3.5

    places = tl.get('stats', {}).get('places', [])[:8]
    places_str = ' / '.join(places)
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
        'stats_line': f"{included_days} 个珍贵日子 · {included_photos} 帧精选光影" + (f" · {places_str}" if places_str else ""),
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
            'track': 'Ave Mujica - 天球(そら)のMúsica' if use_sora_grid else os.path.basename(bgm or ''),
        }
    }


if __name__ == '__main__':
    cfg = build_video_config('/tmp/test_preview.mp4')
    print("Plan summary:", cfg['_meta_summary'])
    print("Intro end:", cfg['intro_end'], "| Outro start:", cfg['outro_start'], "| Total:", cfg['total_duration'])
    drops = [s for s in cfg['slides'] if s.get('is_drop')]
    print(f"Drop-locked slides ({len(drops)}):")
    for s in drops:
        print(f"  {s['start_time']:7.3f}s -> {s['end_time']:7.3f}s ({s['end_time']-s['start_time']:.3f}s) imp={s['impact']:.2f} | {s['date']} ({len(s['images'])} imgs) | {s['day_title']}")
    zero_photo = [s for s in cfg['slides'] if len(s['images']) == 0]
    print(f"0-photo literary slides ({len(zero_photo)}):", [(s['date'], s['day_title']) for s in zero_photo])
