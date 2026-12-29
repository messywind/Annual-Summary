import type { TimelineDay } from '../types';

export const NON_LOCATION_TAGS = new Set([
  '照片', '视频', '人像', '人群', '建筑', '风景', '美食', '夜景', '截屏', '录屏',
  '天空', '文档', '室内', '街景', '植物', '花卉', '出行', '二次元', '大疆视频',
  '水景', '山景', '海边', '甜品', '饮品', '猫咪', '狗狗', '电脑', '屏幕', '手办',
  '玩偶', '餐厅', '公园', '森林', '古建', '桥梁', '演出', '自拍', '车辆', '动物',
  '运动', '户外', '书籍', '文字', '票据', '白板', '水果', '雪景', '日落', '日出',
  '烟花', '艺术', '插画', '自定义', '自定义日期', '春节', '除夕', '跨年夜',
]);

export function parseLocationList(str?: string): string[] {
  if (!str) return [];
  return str
    .split(/[、,，;；]+/)
    .map((s) => s.trim())
    .filter(Boolean);
}

export function joinLocationList(list: string[]): string {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const item of list) {
    const t = (item || '').trim();
    if (t && !seen.has(t)) {
      seen.add(t);
      out.push(t);
    }
  }
  return out.join('、');
}

export function getPhotoLocationsForDay(dayObj: TimelineDay, starredIds: string[] = []): string[] {
  const all = [...(dayObj.day || []), ...(dayObj.night || [])];
  const starSet = new Set(starredIds || []);
  const starredWithLoc = all.filter(
    (it) =>
      starSet.has(it.id) &&
      (it.apple_location || (it.apple_location_options && it.apple_location_options.length > 0)),
  );
  const pool = starredWithLoc.length ? starredWithLoc : all;

  const counts: Record<string, number> = {};
  const addScore = (loc: string | undefined, w: number) => {
    if (!loc) return;
    counts[loc] = (counts[loc] || 0) + w;
  };
  for (const it of pool) {
    if (it.apple_location) addScore(it.apple_location, 10);
    for (const opt of it.apple_location_options || []) {
      addScore(opt, 3);
    }
  }
  const appleList = Object.entries(counts)
    .sort((a, b) => b[1] - a[1])
    .map((x) => x[0])
    .slice(0, 8);
  if (appleList.length) return appleList;

  const tagCounts: Record<string, number> = {};
  for (const it of all) {
    const tags = it.tags || [];
    if (tags.length >= 2 && !NON_LOCATION_TAGS.has(tags[0])) {
      tagCounts[tags[0]] = (tagCounts[tags[0]] || 0) + 1;
    }
  }
  return Object.entries(tagCounts)
    .sort((a, b) => b[1] - a[1])
    .map((x) => x[0])
    .slice(0, 4);
}
