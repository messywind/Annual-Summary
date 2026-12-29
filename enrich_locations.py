import os
import re
import json
import math
import sqlite3
import plistlib
import subprocess
from datetime import datetime, timezone, timedelta
from collections import defaultdict
from config import load_config

CFG = load_config()
ROOT = os.path.dirname(os.path.abspath(__file__))
TIMELINE_PATH = os.path.join(ROOT, 'data', 'timeline.json')
PHOTOS_DB = CFG['photos_library_db']
GEOCODE_BIN = os.path.join(ROOT, 'tools', 'geo_lookup')
EPOCH = datetime(2001, 1, 1, tzinfo=timezone.utc)
TZ_CST = timezone(timedelta(hours=8))

NOISY_POI_RE = re.compile(r'(交叉口|方向\d+米|西南\d+米|东北\d+米|西北\d+米|东南\d+米|以东\d+米|以西\d+米|以南\d+米|以北\d+米|派出所|公厕|卫生间|停车场|ATM|中国移动|中国联通|中国电信|菜鸟驿站|丰巢|快递)')

def clean_city(c):
    if not c or c == '$null':
        return ''
    c = str(c).strip()
    for suf in ('特别行政区', '自治区', '市'):
        if c.endswith(suf) and len(c) > len(suf):
            c = c[:-len(suf)]
    return c

def clean_str(s):
    if not s or s == '$null':
        return ''
    return str(s).strip()

def resolve_plist(objs, val, depth=0):
    if depth > 12:
        return None
    if isinstance(val, plistlib.UID):
        return resolve_plist(objs, objs[val.data], depth + 1)
    if isinstance(val, dict):
        if 'NS.objects' in val and 'NS.keys' not in val:
            return [resolve_plist(objs, x, depth + 1) for x in val['NS.objects']]
        if 'NS.keys' in val and 'NS.objects' in val:
            return {
                resolve_plist(objs, k, depth + 1): resolve_plist(objs, v, depth + 1)
                for k, v in zip(val['NS.keys'], val['NS.objects'])
            }
        return {k: resolve_plist(objs, v, depth + 1) for k, v in val.items() if k != '$class'}
    if isinstance(val, list):
        return [resolve_plist(objs, x, depth + 1) for x in val]
    return val

def parse_apple_revgeo(blob):
    """Extract clean Apple Photos specific location + candidate options from ZREVERSELOCATIONDATA."""
    try:
        pl = plistlib.loads(blob)
        root = resolve_plist(pl['$objects'], pl['$top']['root'])
        if not isinstance(root, dict):
            return '', []
    except Exception:
        return '', []

    pa = root.get('postalAddress') or {}
    mi = root.get('mapItem') or {}
    city = clean_city(pa.get('_city') or pa.get('_state') or '')
    district = clean_str(pa.get('_subLocality') or '')
    street = clean_str(pa.get('_street') or '')

    pois = []
    roads = []
    areas = []

    for group_key in ('finalPlaceInfos', 'sortedPlaceInfos'):
        for info in (mi.get(group_key) or []):
            if not isinstance(info, dict):
                continue
            pt = info.get('placeType')
            name = clean_str(info.get('name'))
            if not name or name in ('CN', '中国', 'HK', 'MO', 'TW') or len(name) > 22:
                continue
            if NOISY_POI_RE.search(name):
                continue
            if pt == 8:  # POI / Landmark / Mall / Station / Park
                if name not in pois:
                    pois.append(name)
            elif pt in (12, 17):  # Road / Street / Sub-area
                if name not in roads:
                    roads.append(name)
            elif pt == 6:  # District / Sub-locality
                if not district:
                    district = name
                if name not in areas:
                    areas.append(name)
            elif pt == 4 and not city:
                city = clean_city(name)

    # Clean street if noisy
    if street and (NOISY_POI_RE.search(street) or len(street) > 18):
        street = ''

    options = []
    def add_opt(s):
        s = s.strip(' ·')
        if s and s not in options:
            options.append(s)

    # Top POI with city
    for poi in pois[:2]:
        if city and not poi.startswith(city):
            add_opt(f"{city} · {poi}")
        else:
            add_opt(poi)

    # District + road/street
    best_road = roads[0] if roads else street
    if city and district and best_road and best_road != district:
        add_opt(f"{city} · {district} · {best_road}")
    elif city and best_road and best_road != city:
        add_opt(f"{city} · {best_road}")

    if city and district and district != city:
        add_opt(f"{city} · {district}")
    elif city:
        add_opt(city)

    primary = options[0] if options else ''
    return primary, options[:3]

def load_photos_sqlite_geo():
    """Index all 2026 (and nearby) Apple Photos assets that have ZREVERSELOCATIONDATA."""
    by_ts = defaultdict(list)       # int(unix_ts) -> list of (size, lat, lon, primary, opts)
    geo_points = []                 # list of (lat, lon, primary, opts)
    if not os.path.exists(PHOTOS_DB):
        return by_ts, geo_points

    conn = sqlite3.connect(f'file:{PHOTOS_DB}?mode=ro', uri=True)
    rows = conn.execute('''
        SELECT a.ZDATECREATED, a.ZLATITUDE, a.ZLONGITUDE, aa.ZORIGINALFILESIZE, aa.ZREVERSELOCATIONDATA
        FROM ZASSET a
        JOIN ZADDITIONALASSETATTRIBUTES aa ON a.ZADDITIONALATTRIBUTES = aa.Z_PK
        WHERE aa.ZREVERSELOCATIONDATA IS NOT NULL
    ''').fetchall()
    conn.close()

    blob_cache = {}
    grid_seen = set()
    for zdate, lat, lon, fsize, blob in rows:
        bkey = hash(blob)
        parsed = blob_cache.get(bkey)
        if parsed is None:
            parsed = parse_apple_revgeo(blob)
            blob_cache[bkey] = parsed
        primary, opts = parsed
        if not primary:
            continue
        if zdate is not None:
            unix_ts = int((EPOCH + timedelta(seconds=float(zdate))).timestamp())
            by_ts[unix_ts].append((fsize or 0, lat, lon, primary, opts))
        if lat is not None and lon is not None and -90 <= lat <= 90 and -180 <= lon <= 180 and (abs(lat) > 0.1 or abs(lon) > 0.1):
            gkey = (round(lat, 4), round(lon, 4))
            if gkey not in grid_seen:
                grid_seen.add(gkey)
                geo_points.append((lat, lon, primary, opts))
    return by_ts, geo_points

def batch_mdls_gps(paths):
    gps = {}
    CHUNK = 120
    for i in range(0, len(paths), CHUNK):
        batch = paths[i:i+CHUNK]
        lat_out = subprocess.run(['mdls', '-name', 'kMDItemLatitude', '-raw'] + batch, capture_output=True, text=True).stdout.split('\x00')
        lon_out = subprocess.run(['mdls', '-name', 'kMDItemLongitude', '-raw'] + batch, capture_output=True, text=True).stdout.split('\x00')
        if len(lat_out) != len(batch) or len(lon_out) != len(batch):
            continue
        for fp, la, lo in zip(batch, lat_out, lon_out):
            la, lo = la.strip(), lo.strip()
            if la and lo and la != '(null)' and lo != '(null)':
                try:
                    gps[fp] = (float(la), float(lo))
                except ValueError:
                    pass
    return gps

def find_nearest_geo(lat, lon, geo_points, max_deg=0.0012):
    # ~0.0012 deg is ~120 meters
    best = None
    best_d2 = max_deg * max_deg
    for glat, glon, primary, opts in geo_points:
        dlat = lat - glat
        if abs(dlat) > max_deg:
            continue
        dlon = lon - glon
        if abs(dlon) > max_deg:
            continue
        d2 = dlat * dlat + dlon * dlon
        if d2 < best_d2:
            best_d2 = d2
            best = (primary, opts)
    return best

def geocode_via_apple_clgeocoder(coords_list):
    """Use compiled Swift CoreLocation CLGeocoder for any remaining GPS coords not in Photos.sqlite."""
    if not coords_list or not os.path.exists(GEOCODE_BIN):
        return {}
    inp = "\n".join(f"{la:.6f},{lo:.6f}" for la, lo in coords_list)
    proc = subprocess.run([GEOCODE_BIN], input=inp, capture_output=True, text=True, timeout=180)
    res = {}
    for line in proc.stdout.splitlines():
        try:
            obj = json.loads(line)
            res[obj['key']] = (obj.get('primary', ''), obj.get('options', []))
        except Exception:
            pass
    return res

def enrich():
    with open(TIMELINE_PATH, 'r', encoding='utf-8') as f:
        tl = json.load(f)

    all_items = [it for d in tl.get('days', []) for it in (d.get('day', []) + d.get('night', []))]
    print(f"Enriching {len(all_items)} photos with Apple specific locations...", flush=True)

    by_ts, geo_points = load_photos_sqlite_geo()
    print(f"Loaded Photos.sqlite revgeo: {len(by_ts)} timestamps, {len(geo_points)} unique GPS points", flush=True)

    paths = [it['path'] for it in all_items if os.path.exists(it['path'])]
    gps_map = batch_mdls_gps(paths)
    print(f"Photos with EXIF GPS on disk: {len(gps_map)}/{len(all_items)}", flush=True)

    matched_ts = 0
    matched_gps = 0
    unmatched_gps_coords = {}  # key -> (lat, lon)
    item_pending_geo = []      # (item, key)

    for it in all_items:
        p = it['path']
        # Compute unix timestamp from item.timestamp (CST)
        try:
            dt = datetime.strptime(it['timestamp'], '%Y-%m-%d %H:%M:%S').replace(tzinfo=TZ_CST)
            uts = int(dt.timestamp())
        except Exception:
            uts = None

        found = None
        # 1. Exact/near timestamp match in Photos.sqlite (±3 seconds)
        if uts is not None:
            for delta in (0, -1, 1, -2, 2, -3, 3):
                cands = by_ts.get(uts + delta)
                if cands:
                    # Prefer matching file size if multiple
                    sz = it.get('size', 0)
                    exact_sz = [c for c in cands if c[0] == sz]
                    pick = exact_sz[0] if exact_sz else cands[0]
                    found = (pick[3], pick[4])
                    matched_ts += 1
                    break

        # 2. Nearest GPS match in Photos.sqlite (~120m)
        if not found and p in gps_map:
            lat, lon = gps_map[p]
            near = find_nearest_geo(lat, lon, geo_points)
            if near:
                found = near
                matched_gps += 1
            else:
                gkey = f"{round(lat, 3):.3f},{round(lon, 3):.3f}"
                unmatched_gps_coords[gkey] = (lat, lon)
                item_pending_geo.append((it, gkey))

        if found:
            it['apple_location'] = found[0]
            it['apple_location_options'] = found[1]
        if p in gps_map:
            it['lat'] = round(gps_map[p][0], 5)
            it['lon'] = round(gps_map[p][1], 5)

    # 3. Fallback: Apple CoreLocation CLGeocoder for unmatched GPS coordinates
    cl_matched = 0
    if unmatched_gps_coords:
        print(f"Reverse geocoding {len(unmatched_gps_coords)} remaining GPS points via Apple CLGeocoder...", flush=True)
        cl_map = geocode_via_apple_clgeocoder(list(unmatched_gps_coords.values()))
        for it, gkey in item_pending_geo:
            if gkey in cl_map and cl_map[gkey][0]:
                it['apple_location'] = cl_map[gkey][0]
                it['apple_location_options'] = cl_map[gkey][1]
                cl_matched += 1

    # Also build per-day aggregated apple_locations
    days_with_loc = 0
    for d in tl.get('days', []):
        loc_counts = defaultdict(int)
        for it in (d.get('day', []) + d.get('night', [])):
            al = it.get('apple_location')
            if al:
                loc_counts[al] += 1
        d['apple_locations'] = [k for k, _ in sorted(loc_counts.items(), key=lambda x: -x[1])[:8]]
        if d['apple_locations']:
            days_with_loc += 1

    tmp = TIMELINE_PATH + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(tl, f, ensure_ascii=False)
    os.replace(tmp, TIMELINE_PATH)

    total_matched = sum(1 for it in all_items if it.get('apple_location'))
    print(f"DONE! Matched photos: {total_matched}/{len(all_items)} (ts={matched_ts}, gps={matched_gps}, cl={cl_matched}) | Days with specific Apple location: {days_with_loc}/{len(tl['days'])}", flush=True)
    # Print 12 real day samples
    shown = 0
    for d in tl['days']:
        if d.get('apple_locations'):
            print(f"  {d['date']}: {d['apple_locations'][:3]}")
            shown += 1
            if shown >= 12:
                break

if __name__ == '__main__':
    enrich()
