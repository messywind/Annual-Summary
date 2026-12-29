export interface AppConfig {
  year: number;
  author?: string;
  title?: string;
  subtitle?: string;
  footer?: string;
  outro_title?: string;
  outro_subtitle?: string;
  outro_stats?: string;
  default_bgm?: string;
  photos_dir?: string;
}

export interface MediaItem {
  id: string;
  filename: string;
  date: string;
  time: string;
  timestamp: string;
  period: 'day' | 'night';
  kind: 'photo' | 'video';
  tags?: string[];
  apple_location?: string;
  apple_location_options?: string[];
  v?: number;
  edited_path?: string;
}

export interface TimelineDay {
  date: string;
  month: number;
  weekday: string;
  total_count: number;
  custom?: boolean;
  top_tags?: string[];
  apple_locations?: string[];
  day: MediaItem[];
  night: MediaItem[];
}

export interface TimelineStats {
  total_days: number;
  total_items: number;
  photos: number;
  videos?: number;
  places: string[];
}

export interface TimelineData {
  stats: TimelineStats;
  days: TimelineDay[];
}

export interface DayJournal {
  title: string;
  text: string;
  starred: string[];
  location: string;
  updated_at?: string;
  hidden?: boolean;
}

export interface JournalMeta {
  title?: string;
  subtitle?: string;
  footer?: string;
  outro_title?: string;
  outro_subtitle?: string;
  outro_stats?: string;
}

export interface JournalData {
  meta: JournalMeta;
  days: Record<string, DayJournal>;
}

export interface BgmItem {
  name: string;
  path: string;
}

export interface TrashItem {
  filename: string;
  time: string;
}

export interface VideoJob {
  status: 'running' | 'done' | 'error';
  progress?: number;
  days_count?: number;
  photos_count?: number;
  slides_count?: number;
  size_mb?: number;
  url?: string;
  filename?: string;
  error?: string;
}

export type FilterMode = 'all' | 'journaled' | 'starred' | 'text_only' | 'hidden';

export type PosterScope = 'journaled' | 'journaled_or_starred' | 'auto_year';
export type PosterTheme = 'warm' | 'dark' | 'clean';

export interface SaveStatus {
  text: string;
  state: '' | 'saving' | 'saved';
}

export interface ToastState {
  visible: boolean;
  message: string;
  showUndo: boolean;
}
