import statistics
import tempfile
import unittest
from pathlib import Path

from beat_planner import (VIDEO_FPS, _build_sora_beat_grid, _plan_sora_dp_photo_weighted,
                          _section_energy_at, compute_slide_weight, is_sora_no_musica,
                          read_lyric_cues, select_preview_slides)


class VideoTimingTests(unittest.TestCase):
    def plan(self, counts):
        slides = [{'images': ['image'] * n, 'base_weight': compute_slide_weight(n, 0)} for n in counts]
        cuts, intro, outro = _plan_sora_dp_photo_weighted(slides)
        self.assertEqual(len(cuts), len(counts))
        self.assertEqual([start for _, start, *_ in cuts] + [outro],
                         [intro] + [end for _, _, end, *_ in cuts])
        self.assertTrue(all(round(end * VIDEO_FPS) > round(start * VIDEO_FPS) for _, start, end, *_ in cuts))
        return cuts

    def test_sparse_days_get_a_full_bar_and_dense_days_still_get_longer(self):
        cuts = self.plan([1, 2, 5, 15] * 36)
        grid = {t for t, _, _ in _build_sora_beat_grid()}
        self.assertTrue(all(start in grid and end in grid for _, start, end, *_ in cuts))
        sparse = [end - start for s, start, end, *_ in cuts if len(s['images']) <= 2]
        dense = [end - start for s, start, end, *_ in cuts if len(s['images']) == 15]
        self.assertGreater(min(sparse), 1.2)
        self.assertGreater(statistics.median(dense), statistics.median(sparse))

    def test_sparse_export_does_not_dump_remaining_time_on_last_day(self):
        durations = [end - start for _, start, end, *_ in self.plan([1, 1, 1])]
        target = statistics.mean(durations)
        self.assertTrue(all(abs(d - target) <= 2 * 240 / 190 for d in durations))

    def test_staccato_accents_match_decoded_audio_within_a_frame(self):
        accents = [t for t, _, impact in _build_sora_beat_grid() if impact == 1]
        for onset in (113.577, 114.193, 115.416):
            self.assertLess(min(abs(round(t * VIDEO_FPS) / VIDEO_FPS - onset) for t in accents), 1 / VIDEO_FPS)

    def test_dense_export_can_use_every_sixtieth_of_a_second(self):
        self.assertEqual(VIDEO_FPS, 60)
        grid = _build_sora_beat_grid()
        capacity = round(grid[-1][0] * 60) - round(grid[0][0] * 60)
        self.plan([1] * capacity)
        with self.assertRaises(ValueError):
            self.plan([1] * (capacity + 1))

    def test_more_slides_than_half_bars(self):
        self.plan([1, 8] * 270)

    def test_lrc_credits_breaks_multiple_tags_and_instrumental_gaps(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'song.lrc'
            path.write_text('{"t":0}\n[00:01.5][00:20.75] One\n[00:23.000]\n[00:40.123] Two\n', encoding='utf-8')
            self.assertEqual(read_lyric_cues(path, 45), [
                {'start': 1.5, 'end': 11.5, 'text': 'One'},
                {'start': 20.75, 'end': 23, 'text': 'One'},
                {'start': 40.123, 'end': 45, 'text': 'Two'},
            ])

    def test_filename_and_size_do_not_enable_another_recordings_lyrics(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'Ave_Mujica_Sora_no_Musica.mp3'
            with path.open('wb') as stream:
                stream.truncate(6709009)
            self.assertFalse(is_sora_no_musica(path))

    def test_section_energy_matches_chorus_and_outro_lyrics(self):
        # Chorus 1 & Final Chorus opening lines trigger burst (>= 0.42), quiet piano outro does not
        self.assertGreaterEqual(_section_energy_at(21.744), 0.42)
        self.assertGreaterEqual(_section_energy_at(70.80), 0.42)
        self.assertGreaterEqual(_section_energy_at(214.95), 0.42)
        self.assertLess(_section_energy_at(254.81), 0.42)

    def test_select_preview_slides_picks_diverse_chronological_subset(self):
        raw = [
            {'images': ['a'], 'day_title': 's1', 'summary': 'x'},
            {'images': ['a'] * 5, 'day_title': 'm1', 'summary': 'x'},
            {'images': ['a'] * 12, 'day_title': 'd1', 'summary': 'x'},
            {'images': [], 'day_title': 'lit', 'summary': 'text'},
            {'images': ['a'] * 2, 'day_title': 's2', 'summary': 'x'},
            {'images': ['a'] * 15, 'day_title': 'd2', 'summary': 'x'},
        ]
        picked = select_preview_slides(raw, count=4)
        self.assertEqual(len(picked), 4)
        indices = [raw.index(item) for item in picked]
        self.assertEqual(indices, sorted(indices))
