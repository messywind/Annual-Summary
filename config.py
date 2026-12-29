import os
import json
from datetime import datetime

ROOT = os.path.dirname(os.path.abspath(__file__))
CONFIG_PATH = os.path.join(ROOT, 'config.json')

def _expand(p):
    return os.path.expanduser(p) if p else ''

def load_config():
    cur_year = datetime.now().year
    cfg = {
        'year': cur_year,
        'photos_dir': os.path.expanduser('~/Pictures'),
        'photos_library_db': os.path.expanduser('~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite'),
        'trash_dir': os.path.join(ROOT, 'data', 'trash'),
        'backup_json_path': '',
        'bgm_dirs': [],
        'default_bgm': '',
        'avatar_path': '',
        'author': '',
        'title': '',
        'subtitle': '',
        'footer': '',
        'outro_title': '',
        'outro_subtitle': '',
        'outro_stats': '',
        'port': 8765,
    }
    if os.path.exists(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, 'r', encoding='utf-8') as f:
                user_cfg = json.load(f)
            if isinstance(user_cfg, dict):
                cfg.update(user_cfg)
        except Exception as e:
            print(f"Warning: failed to load {CONFIG_PATH}: {e}", flush=True)

    # Environment overrides (used by start.sh / CLI flags)
    if os.environ.get('ANNUAL_YEAR'):
        cfg['year'] = int(os.environ['ANNUAL_YEAR'])
    if os.environ.get('ANNUAL_PHOTOS_DIR'):
        cfg['photos_dir'] = os.environ['ANNUAL_PHOTOS_DIR']
    if os.environ.get('PORT'):
        cfg['port'] = int(os.environ['PORT'])

    year = int(cfg['year'])
    cfg['year'] = year
    cfg['photos_dir'] = _expand(cfg['photos_dir'])
    cfg['photos_library_db'] = _expand(cfg['photos_library_db'])
    cfg['trash_dir'] = _expand(cfg['trash_dir']) or os.path.join(ROOT, 'data', f'trash_{year}')
    cfg['backup_json_path'] = _expand(cfg['backup_json_path'])
    cfg['default_bgm'] = _expand(cfg['default_bgm'])
    cfg['avatar_path'] = _expand(cfg['avatar_path'])
    cfg['bgm_dirs'] = [_expand(d) for d in (cfg.get('bgm_dirs') or []) if d]

    author = (cfg.get('author') or '').strip()
    if not cfg.get('title'):
        cfg['title'] = f"我的 {year} 年度总结"
    if not cfg.get('subtitle'):
        cfg['subtitle'] = f"{author} · {year} ANNUAL ARCHIVE" if author else f"{year} · 光影与文字的年度记忆"
    if not cfg.get('footer'):
        cfg['footer'] = f"{year} · 感谢这一年的每一刻"
    if not cfg.get('outro_title'):
        cfg['outro_title'] = f"{year} · 终幕致谢"
    if not cfg.get('outro_subtitle'):
        cfg['outro_subtitle'] = "愿下一幕的星光与旅程，依然炽热"
    if not cfg.get('outro_stats'):
        cfg['outro_stats'] = f"{author} · {year + 1} 见" if author else f"未完待续 · {year + 1} 见"
    return cfg
