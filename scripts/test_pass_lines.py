#!/usr/bin/python3
# Tests of scripts/pass_lines.py on a GENERATED export (made-up tags and numbers in the formats
# the code writes; no real data). Run: /usr/bin/python3 -I scripts/test_pass_lines.py
# (scripts/test-fast.sh runs it before the package tests.)
import contextlib
import hashlib
import importlib.util
import io
import os
import re
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, 'pass_lines.py')
spec = importlib.util.spec_from_file_location('pass_lines', SCRIPT)
pass_lines = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pass_lines)

D = '2026-11-21T'
FLAC, QUEUE, TRANS, MP3 = 'A1B2C3D4', 'E5F6A7B8', '11223344', '55667788'


def generated_lines():
    """(time, event) pairs, in the formats the code writes."""
    own = 'own engine: '
    return [
        ('17:00:00.000', 'app launched'),
        ('17:00:01.000', 'address localNetwork in 40 ms'),
        # start 1: home, own, direct flac: 0.70 s
        ('17:00:10.000', 'load at 0.0'),
        ('17:00:10.050', 'open %s direct at 0.0 quality original' % FLAC),
        ('17:00:10.060', 'item %s engine own' % FLAC),
        ('17:00:10.070', own + 'item %s source direct flac' % FLAC),
        ('17:00:10.700', 'player playing at 0.0'),
        # start 2: home, queue engine (not flac), no C8 line: 2.00 s
        ('17:00:20.000', 'load at 0.0'),
        ('17:00:20.020', 'open %s direct at 0.0 quality original' % QUEUE),
        ('17:00:20.030', 'item %s engine queue (not flac)' % QUEUE),
        ('17:00:22.000', 'player playing at 0.0'),
        # the address changes to the tailnet
        ('17:00:50.000', 'address tailscale in 80 ms, checked again'),
        # start 3: tailnet, own, transcode m4a: 3.00 s
        ('17:01:00.000', 'load at 0.0'),
        ('17:01:00.010', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac128' % TRANS),
        ('17:01:00.020', 'item %s engine own' % TRANS),
        ('17:01:00.030', own + 'item %s source transcode m4a' % TRANS),
        ('17:01:03.000', 'player playing at 0.0'),
        # start 4: tailnet, own, direct mp3: 1.00 s
        ('17:01:30.000', 'load at 0.0'),
        ('17:01:30.010', 'open %s direct at 0.0 quality original' % MP3),
        ('17:01:30.020', 'item %s engine own' % MP3),
        ('17:01:30.030', own + 'item %s source direct mp3' % MP3),
        ('17:01:31.000', 'player playing at 0.0'),
        # scrub 1: arrived (no request), 0.10 s
        ('17:02:00.000', 'seek 20.0 -> 120.0'),
        ('17:02:00.001', own + 'item %s seek to 120.0' % MP3),
        ('17:02:00.100', 'player playing at 120.0'),
        # scrub 2: not arrived, one request, 0.80 s (a fetch of another item doesn't count)
        ('17:02:10.000', 'seek 120.0 -> 200.0'),
        ('17:02:10.001', own + 'item %s seek to 200.0' % MP3),
        ('17:02:10.100', own + 'item %s fetch #5 start 9000000 to end' % MP3),
        ('17:02:10.200', own + 'item %s fetch #1 start 0 to end' % TRANS),
        ('17:02:10.800', 'player playing at 200.0'),
        # scrub 3: not arrived, two requests, 2.40 s
        ('17:02:20.000', 'seek 200.0 -> 30.0'),
        ('17:02:20.001', own + 'item %s seek to 30.0' % MP3),
        ('17:02:20.100', own + 'item %s fetch #6 start 100 to 200' % MP3),
        ('17:02:20.200', own + 'item %s fetch #7 start 300 to end' % MP3),
        ('17:02:22.400', 'player playing at 30.0'),
        # scrub 4: queue engine's coordinator line only, 1.50 s
        ('17:02:30.000', 'seek 5.0 -> 30.0'),
        ('17:02:31.500', 'player playing at 30.0'),
        # scrub 5: a converted song reopens (no load line, no engine seek): its own class, 2.00 s
        ('17:02:40.000', 'seek 30.0 -> 60.0'),
        ('17:02:40.010', 'open %s transcode(startSeconds: 60.0) at 60.0 quality aac128' % TRANS),
        ('17:02:42.000', 'player playing at 60.0'),
        # a seek while paused is not a scrub: the Play after it must not be measured from it
        ('17:02:50.000', 'player paused at 60.0'),
        ('17:02:51.000', 'seek 60.0 -> 10.0'),
        ('17:02:51.001', own + 'item %s seek to 10.0' % MP3),
        ('17:02:55.000', 'player waiting at 10.0'),
        ('17:02:56.000', 'player playing at 10.0'),
        # joins, stalls, resumes
        ('17:03:00.000', own + 'item %s joined at tick 4821' % MP3),
        ('17:03:05.000', own + 'item %s joined after %s, though replaced' % (MP3, FLAC)),
        ('17:03:10.000', own + 'item %s stalled at sample 44100' % MP3),
        ('17:03:15.490', own + 'item %s resumed at sample 44100 after 5.49 s' % MP3),
        ('17:03:20.000', own + 'item %s stalled at sample 88200' % MP3),
        ('17:03:21.410', own + 'item %s resumed at sample 88200 after 1.41 s' % MP3),
        ('17:03:30.000', 'item %s stalled at 12.5' % QUEUE),
        # failures
        ('17:03:59.000', own + 'item %s failed: playback(network)' % MP3),
        ('17:04:00.000', 'failure network at 5.0 direct, decision retry(attempt: 1)'),
        ('17:04:10.000', 'failure network at 6.0 direct, decision giveUp'),
        ('17:04:20.000', 'failure server at 7.0 direct, decision giveUp'),
        ('17:04:30.000', 'failure Nasty@word at 8.0 direct, decision giveUp'),
        # a load that fails for good: a later Play is not a start
        ('17:04:40.000', 'load at 0.0'),
        ('17:04:40.100', 'failure network at 0.0 direct, decision giveUp(network)'),
        ('17:04:50.000', 'player playing at 0.0'),
        # recoveries and the clock
        ('17:05:00.000', own + 'item %s renderer lost (-1): recover' % MP3),
        ('17:05:10.000', own + 'item %s clock still stuck at 12.5 s: fails' % MP3),
        ('17:05:20.000', own + 'rebuild'),
        ('17:05:30.000', own + 'clock believed after 300 ms, 2 reads set aside'),
        ('17:05:40.000', own + 'clock believed after 900 ms, 0 reads set aside'),
        ('17:05:50.000', own + 'clock believed after 500 ms, 1 reads set aside'),
        # free text and an address that must never reach the output
        ('17:05:55.000', 'proxy %s GET http://192.168.1.5:8096/Audio/secret/stream status 206' % FLAC),
        # a second launch
        ('17:06:00.000', 'app launched'),
        # a malformed time (hour 25) is skipped, not a crash
        ('25:00:00.000', 'app launched'),
    ]


def export_text(lines):
    body = ''.join('%s %s\n' % (D + t, e) for t, e in lines)
    return ('FinMusic diagnostics\nExported 2026-11-21T18:00:00Z (times are UTC)\n\n'
            '== Playback log ==\n' + body +
            '\n== Crash and hang reports (0) ==\n'
            + D + '17:30:00.000 app launched\n')


class PassLinesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.path = os.path.join(cls.folder.name, 'export.txt')
        cls.lines = generated_lines()
        with open(cls.path, 'w', encoding='utf-8') as handle:
            handle.write(export_text(cls.lines))

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    def run_main(self, *args, path=None):
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            code = pass_lines.main([path or self.path, *args])
        return code, buffer.getvalue()

    def analysis(self, since=None, until=None):
        with open(self.path, encoding='utf-8') as handle:
            return pass_lines.analyze(pass_lines.playback_section(handle.read()), since, until)

    # numbers

    def test_starts(self):
        r = self.analysis()
        secs = [round(s['sec'], 2) for s in r['starts']]
        self.assertEqual(secs, [0.70, 2.00, 3.00, 1.00])
        self.assertEqual([s['address'] for s in r['starts']], ['home', 'home', 'tailnet', 'tailnet'])
        self.assertEqual([s['engine'] for s in r['starts']], ['own', 'queue/not-flac', 'own', 'own'])
        self.assertEqual([(s['kind'], s['container']) for s in r['starts']],
                         [('direct', 'flac'), ('-', '-'), ('transcode', 'm4a'), ('direct', 'mp3')])

    def test_scrubs_split_and_request_counts(self):
        r = self.analysis()
        arrived = [s for s in r['scrubs'] if s['arrived'] is True]
        new = [s for s in r['scrubs'] if s['arrived'] is False]
        queue = [s for s in r['scrubs'] if s['arrived'] is None and not s['reopen']]
        reopen = [s for s in r['scrubs'] if s['reopen']]
        self.assertEqual([round(s['sec'], 2) for s in reopen], [2.00])
        self.assertEqual((reopen[0]['engine'], reopen[0]['kind']), ('own', 'transcode'))
        self.assertEqual(len(r['scrubs']), 5)  # the seek while paused is none
        self.assertEqual([round(s['sec'], 2) for s in arrived], [0.10])
        self.assertEqual([round(s['sec'], 2) for s in new], [0.80, 2.40])
        self.assertEqual([s['requests'] for s in new], [1, 2])
        self.assertEqual([round(s['sec'], 2) for s in queue], [1.50])
        self.assertEqual(queue[0]['engine'], 'queue')

    def test_joins_stalls_failures_recoveries_clock_launches(self):
        r = self.analysis()
        self.assertEqual(len(r['joins']), 2)
        self.assertEqual(len(r['starts']), 4)  # the Play after a give-up is no start
        self.assertEqual(len(r['engine_failures']), 1)
        self.assertEqual([w for _, w in r['stalls']], ['own', 'own', 'queue'])
        self.assertEqual([v for _, v in r['resumes']], [5.49, 1.41])
        self.assertEqual(sorted(w for _, w in r['failures']), ['?', 'network', 'network', 'network', 'server'])
        self.assertEqual(sorted(w for _, w in r['recoveries']), ['clock-stuck', 'rebuild', 'renderer-lost'])
        self.assertEqual([v for _, v in r['clock']], [300, 900, 500])
        self.assertEqual(len(r['launches']), 2)  # the line in the next section is not read

    def test_summary_numbers(self):
        code, out = self.run_main()
        self.assertEqual(code, 0)

        def row(label):
            # the label is the first 34 characters; then n, median, min, max
            for line in out.splitlines():
                if line[:34].strip() == label:
                    return line[34:].split()[:4]
            self.fail('no row ' + label)

        self.assertEqual(row('start'), ['4', '1.50', '0.70', '3.00'])
        self.assertEqual(row('address home'), ['2', '1.35', '0.70', '2.00'])
        self.assertEqual(row('address tailnet'), ['2', '2.00', '1.00', '3.00'])
        self.assertEqual(row('kind direct'), ['2', '0.85', '0.70', '1.00'])
        self.assertEqual(row('kind transcode'), ['1', '3.00', '3.00', '3.00'])
        self.assertEqual(row('container flac'), ['1', '0.70', '0.70', '0.70'])
        self.assertEqual(row('engine queue/not-flac'), ['1', '2.00', '2.00', '2.00'])
        self.assertEqual(row('scrub new part (own)'), ['2', '1.60', '0.80', '2.40'])
        self.assertEqual(row('scrub arrived (own)'), ['1', '0.10', '0.10', '0.10'])
        self.assertEqual(row('scrub (queue engine)'), ['1', '1.50', '1.50', '1.50'])
        self.assertEqual(row('resume after stall'), ['2', '3.45', '1.41', '5.49'])
        self.assertEqual(row('clock believed'), ['3', '500.00', '300.00', '900.00'])
        self.assertEqual(row('scrub reopen (converted)'), ['1', '2.00', '2.00', '2.00'])
        self.assertIn('joins 2', out)
        self.assertIn('engine failures 1', out)
        self.assertIn('stalls 3 (own engine 2, queue engine 1); resumes 2, longest 5.49 s', out)
        self.assertIn('failures 5; ? 1; network 3; server 1', out)
        self.assertIn('recoveries 3; clock-stuck 1; rebuild 1; renderer-lost 1', out)
        self.assertIn('scrubs into a part not yet arrived: 2, new requests 3', out)
        self.assertIn('launches 2: 17:00:00, 17:06:00', out)

    def test_c8_split_and_absent_c8(self):
        _, out = self.run_main('--events')
        self.assertIn('kind=direct container=flac', out)
        self.assertIn('kind=transcode container=m4a', out)
        # the queue engine's start has no C8 line: a dash
        self.assertRegex(out, r'start 2\.00 s address=home engine=queue/not-flac kind=- container=-')
        # exports of Phase 34 builds: no C8 line at all
        stripped = [(t, e) for t, e in self.lines if ' source ' not in e]
        path = os.path.join(self.folder.name, 'old.txt')
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(export_text(stripped))
        code, old = self.run_main('--events', path=path)
        self.assertEqual(code, 0)
        self.assertNotIn('kind=direct', old)
        self.assertNotIn('kind=transcode', old)
        self.assertEqual(old.count('kind=- container=-'), 4 + 5)  # four starts and five scrubs

    def test_from_and_to(self):
        r = self.analysis(since=pass_lines.parse_time('2026-11-21T17:01:00'),
                          until=pass_lines.parse_time('2026-11-21T17:02:05'))
        self.assertEqual([round(s['sec'], 2) for s in r['starts']], [3.00, 1.00])
        self.assertEqual([round(s['sec'], 2) for s in r['scrubs']], [0.10])
        self.assertEqual(len(r['launches']), 0)
        # the address set before --from still holds
        self.assertEqual([s['address'] for s in r['starts']], ['tailnet', 'tailnet'])
        r = self.analysis(since=pass_lines.parse_time('2026-11-21T17:00:05'),
                          until=pass_lines.parse_time('2026-11-21T17:00:15'))
        self.assertEqual([s['address'] for s in r['starts']], ['home'])
        self.assertEqual(len(r['starts']), 1)

    def test_events_are_in_time_order(self):
        _, out = self.run_main('--events')
        times = re.findall(r'^(\d\d:\d\d:\d\d\.\d{3}) ', out, re.M)
        self.assertTrue(times)
        self.assertEqual(times, sorted(times))
        self.assertEqual(times[0], '17:00:00.000')

    # nothing but numbers and fixed words

    def test_output_holds_no_tag_url_address_or_line_text(self):
        for extra in ([], ['--events']):
            _, out = self.run_main(*extra)
            self.assertIsNone(re.search(r'\b[0-9A-F]{8}\b', out), out)
            self.assertNotIn('://', out)
            self.assertIsNone(re.search(r'\d+\.\d+\.\d+\.\d+', out))
            for tag in (FLAC, QUEUE, TRANS, MP3):
                self.assertNotIn(tag, out)
            for _, event in self.lines:
                self.assertNotIn(event, out)
            for text in ('Nasty@word', 'secret', 'quality', 'original', 'aac128', os.path.basename(self.path)):
                self.assertNotIn(text, out)

    def test_codecs_opened_and_refusals_converted(self):
        # Phase 36, increment 3: the open line's codec word by source kind, and the songs the own
        # engine refused as an unsupported format, with how many came back as converted songs.
        own = 'own engine: '
        ADPCM, MACE, NOREAD, CONV, ODD = 'AAAA0001', 'AAAA0002', 'AAAA0003', 'AAAA0004', 'AAAA0005'
        lines = [
            ('18:00:00.000', 'app launched'),
            ('18:00:01.000', 'load at 0.0'),
            ('18:00:01.010', 'open %s local at 0.0 quality original' % ADPCM),
            ('18:00:01.020', 'item %s engine own' % ADPCM),
            ('18:00:01.030', own + 'item %s source local wav' % ADPCM),
            ('18:00:01.040', own + 'item %s opened: 44100 Hz, 4 bit, 2 channels, layout stereo, 2.04 s, 90000 bytes, codec imaADPCM' % ADPCM),
            ('18:00:01.100', 'player playing at 0.0'),
            # a download no reader plays: refused, then the converted song
            ('18:00:10.000', 'load at 0.0'),
            ('18:00:10.010', 'open %s local at 0.0 quality original' % MACE),
            ('18:00:10.020', own + 'item %s source local aiff' % MACE),
            ('18:00:10.030', own + 'item %s failed: unreadable(JellyfinMusicCore.EngineReaderKind.pcm, '
                                   'JellyfinMusicCore.EngineFailure.ReadProblem.unsupportedEncoding)' % MACE),
            ('18:00:10.031', own + 'item %s unsupported format: pcm unsupportedEncoding' % MACE),
            ('18:00:10.040', 'failure unsupportedFormat at 0.0 local, decision retry(attempt: 1, after: 0.0 seconds, reverify: false, forceTranscode: true)'),
            ('18:00:10.050', 'load at 0.0'),
            ('18:00:10.060', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac256' % CONV),
            ('18:00:10.070', own + 'item %s source transcode none' % CONV),
            ('18:00:10.080', own + 'item %s opened: 44100 Hz, 0 bit, 2 channels, layout stereo, ? s, 0 bytes, codec aac' % CONV),
            ('18:00:10.500', 'player playing at 0.0'),
            # a streamed original with no reader that gives up (a converted song that fails too)
            ('18:00:20.000', 'load at 0.0'),
            ('18:00:20.010', 'open %s direct at 0.0 quality original' % NOREAD),
            ('18:00:20.020', own + 'item %s source direct other' % NOREAD),
            ('18:00:20.030', own + 'item %s has no reader for its format' % NOREAD),
            ('18:00:20.040', 'failure unsupportedFormat at 0.0 direct, decision giveUp(unsupportedFormat)'),
            # words that aren't the fixed ones print as "?"
            ('18:00:30.000', own + 'item %s source local wav' % ODD),
            ('18:00:30.010', own + 'item %s opened: 8000 Hz, 0 bit, 1 channels, layout mono, 1.00 s, 65 bytes, codec Secret/Name' % ODD),
            ('18:00:30.020', own + 'item %s unsupported format: evil@reader http://x' % ODD),
        ]
        path = os.path.join(self.folder.name, 'codecs.txt')
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(export_text(lines))
        with open(path, encoding='utf-8') as handle:
            r = pass_lines.analyze(pass_lines.playback_section(handle.read()))
        self.assertEqual([(k, c) for _, k, c in r['opened']], [('local', 'imaADPCM'), ('transcode', 'aac'), ('local', '?')])
        self.assertEqual([(k, w) for _, k, w in r['refusals']],
                         [('local', 'pcm-unsupportedEncoding'), ('direct', 'no-reader'), ('local', '?-?')])
        self.assertEqual(r['converted_after_refusal'], 1)
        code, out = self.run_main(path=path)
        self.assertEqual(code, 0)
        self.assertIn('opened 3; local ? 1; local imaADPCM 1; transcode aac 1', out)
        self.assertIn('unsupported-format refusals 3; direct no-reader 1; local ?-? 1; local pcm-unsupportedEncoding 1; converted after 1; '
                      'refused ahead 0', out)
        _, events = self.run_main('--events', path=path)
        self.assertIn('opened kind=local codec=imaADPCM', events)
        self.assertIn('refusal kind=local reason=pcm-unsupportedEncoding', events)
        for text in (out, events):
            self.assertIsNone(re.search(r'\b[0-9A-F]{8}\b', text), text)
            for word in ('Secret', 'evil', 'http', 'aiff', 'JellyfinMusicCore'):
                self.assertNotIn(word, text)
        # the older words are still read: a queue reason of an older export
        self.assertIn('engine queue/not-flac', self.run_main()[1])

    def test_refusals_count_once_per_song_and_conversions_only_after_the_retry(self):
        # A song refused ahead (one item), then again as current (another item): one refusal, one
        # refused ahead, one converted. A repeated line of one item counts once. A converted song
        # opened later for another reason (a continuation after a seek) isn't a conversion; nor is
        # one after a give-up. A retry that waits for the network still counts when it opens.
        own = 'own engine: '
        FIRST, AHEAD, NOW, CONV, LATER, GONE, WAIT, BACK = ('BBBB0001', 'BBBB0002', 'BBBB0003', 'BBBB0004',
                                                             'BBBB0005', 'BBBB0006', 'BBBB0007', 'BBBB0008')
        retry = ('failure unsupportedFormat at 0.0 local, decision retry(attempt: 1, after: 0.0 seconds, '
                 'reverify: false, forceTranscode: true)')
        lines = [
            ('19:00:00.000', 'app launched'),
            ('19:00:01.000', 'load at 0.0'),
            ('19:00:01.010', 'open %s local at 0.0 quality original' % FIRST),
            ('19:00:01.020', own + 'item %s source local flac' % FIRST),
            ('19:00:01.030', own + 'item %s source local aiff' % AHEAD),
            ('19:00:01.040', own + 'item %s failed ahead: unreadable(pcm, unsupportedEncoding)' % AHEAD),
            ('19:00:01.041', own + 'item %s unsupported format ahead: pcm unsupportedEncoding' % AHEAD),
            ('19:00:01.100', 'player playing at 0.0'),
            # at its turn, as another item
            ('19:00:30.000', 'next %s local' % NOW),
            ('19:00:30.010', own + 'item %s source local aiff' % NOW),
            ('19:00:30.020', own + 'item %s unsupported format: pcm unsupportedEncoding' % NOW),
            ('19:00:30.021', own + 'item %s unsupported format: pcm unsupportedEncoding' % NOW),
            ('19:00:30.030', retry),
            ('19:00:30.040', 'load at 0.0'),
            ('19:00:30.050', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac256' % CONV),
            ('19:00:31.000', 'player playing at 0.0'),
            # a later converted song (a reopen after a seek): no conversion
            ('19:00:40.000', 'seek 1.0 -> 60.0'),
            ('19:00:40.010', 'open %s transcode(startSeconds: 60.0) at 60.0 quality aac256' % LATER),
            # a refusal that gives up, then a converted song opened later: no conversion
            ('19:01:00.000', own + 'item %s source direct other' % GONE),
            ('19:01:00.010', own + 'item %s has no reader for its format' % GONE),
            ('19:01:00.020', 'failure unsupportedFormat at 0.0 transcode(startSeconds: 0.0), decision giveUp(unsupportedFormat)'),
            ('19:01:10.000', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac256' % LATER),
            # a retry that waits for the network, then opens converted
            ('19:02:00.000', own + 'item %s source local aiff' % WAIT),
            ('19:02:00.010', own + 'item %s unsupported format: pcm unsupportedEncoding' % WAIT),
            ('19:02:00.020', retry),
            ('19:02:30.000', 'load at 0.0'),
            ('19:02:30.010', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac256' % BACK),
        ]
        path = os.path.join(self.folder.name, 'refusals.txt')
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(export_text(lines))
        with open(path, encoding='utf-8') as handle:
            r = pass_lines.analyze(pass_lines.playback_section(handle.read()))
        self.assertEqual([(k, w) for _, k, w in r['refusals']],
                         [('local', 'pcm-unsupportedEncoding'), ('direct', 'no-reader'), ('local', 'pcm-unsupportedEncoding')])
        self.assertEqual([(k, w) for _, k, w in r['refused_ahead']], [('local', 'pcm-unsupportedEncoding')])
        self.assertEqual(r['converted_after_refusal'], 2)
        code, out = self.run_main(path=path)
        self.assertEqual(code, 0)
        self.assertIn('unsupported-format refusals 3; direct no-reader 1; local pcm-unsupportedEncoding 2; '
                      'converted after 2; refused ahead 1', out)
        _, events = self.run_main('--events', path=path)
        self.assertIn('refusal-ahead kind=local reason=pcm-unsupportedEncoding', events)
        self.assertIsNone(re.search(r'\b[0-9A-F]{8}\b', out + events))

    def test_slow_link_margins_and_stalls_soon_after_a_start(self):
        # Phase 36, increment 4: the slow-link rule's lines, given to the next start, scrub or
        # resume; a start whose first sound is followed by a stall within 10 s counts as such.
        own = 'own engine: '
        SONG, NEXT = 'CCCC0001', 'CCCC0002'
        lines = [
            ('20:00:00.000', 'app launched'),
            ('20:00:00.100', 'address tailscale in 80 ms'),
            # a capped start: waited 8 s past the start rule, a stall 4 s after the first sound
            ('20:00:01.000', 'load at 0.0'),
            ('20:00:01.010', 'open %s direct at 0.0 quality original' % SONG),
            ('20:00:01.020', own + 'item %s source direct flac' % SONG),
            ('20:00:11.000', own + 'item %s margin capped: rate 0.35, song 113.0 KB/s, buffer 3.30 s, '
                                   'margin 6.71 s, waited 8.02 s (load)' % SONG),
            ('20:00:11.001', own + 'item %s started (load) at sample 0: 10.00 s, 2 requests, 400000 bytes' % SONG),
            ('20:00:11.010', 'player playing at 0.0'),
            ('20:00:15.000', own + 'item %s stalled at sample 176400' % SONG),
            ('20:00:15.010', 'player waiting at 4.0'),
            # the resume waited for its margin too
            ('20:00:30.000', own + 'item %s margin slow: rate 0.40, song 113.0 KB/s, buffer 6.30 s, '
                                   'margin 6.25 s, waited 3.50 s (resume)' % SONG),
            ('20:00:30.001', own + 'item %s resumed at sample 176400 after 15.00 s' % SONG),
            ('20:00:30.010', 'player playing at 4.0'),
            # a scrub whose first lump alone met the 0.5 s rule: the rate unknown, so the start goes by
            # the start rule, and a stall comes 4.6 s after its first sound (the case the user chose to
            # read on the iPhone: the row "margin unknown k of n" shows it)
            ('20:01:00.000', 'seek 20.0 -> 100.0'),
            ('20:01:00.001', own + 'item %s seek to 100.0' % SONG),
            ('20:01:00.100', own + 'item %s fetch #3 start 9000000 to end' % SONG),
            ('20:01:00.400', own + 'item %s margin unknown: rate ?, song 113.0 KB/s, buffer 0.64 s, '
                                   'margin - s, waited 0.00 s (seek)' % SONG),
            ('20:01:00.410', 'player playing at 100.0'),
            ('20:01:05.000', own + 'item %s stalled at sample 4615200' % SONG),
            # a whole song arrived (a download): `arrived`; a word the script doesn't know is `?`
            ('20:02:00.000', 'load at 0.0'),
            ('20:02:00.010', 'open %s local at 0.0 quality original' % NEXT),
            ('20:02:00.100', own + 'item %s margin arrived: rate ?, song 900.0 KB/s, buffer whole s, '
                                   'margin - s, waited 0.00 s (load)' % NEXT),
            ('20:02:00.110', 'player playing at 0.0'),
            ('20:03:00.000', own + 'item %s margin Nasty: rate 0.10, song 1.0 KB/s, buffer 0.50 s, '
                                   'margin 9.00 s, waited 8.00 s (resume)' % NEXT),
            ('20:03:00.001', own + 'item %s resumed at sample 10 after 1.00 s' % NEXT),
            # an older export's start without a margin line
            ('20:04:00.000', 'load at 0.0'),
            ('20:04:00.500', 'player playing at 0.0'),
        ]
        path = os.path.join(self.folder.name, 'margins.txt')
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(export_text(lines))
        with open(path, encoding='utf-8') as handle:
            r = pass_lines.analyze(pass_lines.playback_section(handle.read()))
        self.assertEqual([(s['margin'], s['rate'], s['wait'], s['stall_soon']) for s in r['starts']],
                         [('capped', 0.35, 8.02, True), ('arrived', None, 0.0, False), ('-', None, None, False)])
        self.assertEqual([(s['margin'], s['wait'], s['stall_soon']) for s in r['scrubs']], [('unknown', 0.0, True)])
        self.assertEqual([(w, v, wait) for _, w, v, wait in r['resume_margins']], [('slow', 0.4, 3.5), ('?', 0.1, 8.0)])
        code, out = self.run_main(path=path)
        self.assertEqual(code, 0)
        self.assertIn('margins 3 (starts and scrubs); arrived 1; unknown 1; capped 1; resumes 2; slow 1; ? 1', out)
        self.assertIn('stalls within 10 s of a start or scrub: 2 of 4; margin arrived 0 of 1; margin unknown 1 of 1; '
                      'margin capped 1 of 1; margin - 0 of 1', out)
        self.assertIsNotNone(re.search(r'margin wait \(start, scrub\)\s+3\s+0\.00\s+0\.00\s+8\.02 s', out), out)
        self.assertIsNotNone(re.search(r'rate / song rate \(resume\)\s+2\s+0\.25\s+0\.10\s+0\.40 x', out), out)
        self.assertIn('  margin capped', out)
        _, events = self.run_main('--events', path=path)
        self.assertIn('start 10.01 s address=tailnet engine=own kind=direct container=flac margin=capped rate=0.35 '
                      'wait=8.02 stall-soon=yes', events)
        self.assertIn('resume-margin slow rate=0.40 wait=3.50', events)
        self.assertIn('margin=unknown rate=? wait=0.00 stall-soon=yes', events)
        for text in ('Nasty', 'KB/s', 'buffer'):
            self.assertNotIn(text, out + events)
        self.assertIsNone(re.search(r'\b[0-9A-F]{8}\b', out + events))

    def test_connection_fallbacks(self):
        # Phase 36, increment 5: the AAC 128 fallback's lines. One song falls back on its third try
        # and plays; another on its fourth try (the third's address check failed) and gives up; a
        # line in another format, or outside the window, isn't counted; a word it doesn't know is `?`.
        SONG, FALL, OTHER = 'CCCC0001', 'CCCC0002', 'CCCC0003'
        net = 'failure network at 0.0 direct, decision retry(attempt: %d, after: 0.0 seconds, reverify: %s, forceTranscode: false)'
        lines = [
            ('21:00:00.000', 'app launched'),
            ('21:00:01.000', 'load at 0.0'),
            ('21:00:01.010', 'open %s direct at 0.0 quality original' % SONG),
            ('21:00:05.000', net % (1, 'false')),
            ('21:00:06.000', net % (2, 'true')),
            ('21:00:08.000', 'address localNetwork in 40 ms, checked again'),
            ('21:00:08.001', 'fallback aac128 chosen (connection), try 3, network failures 2'),
            ('21:00:08.010', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac128' % FALL),
            ('21:00:09.000', 'player playing at 0.0'),
            ('21:00:09.001', 'fallback aac128 plays %s' % FALL),
            ('21:00:30.000', 'fallback aac128 ended (local)'),
            ('21:00:30.010', 'open %s local at 60.0 quality original' % OTHER),
            ('21:01:00.000', 'fallback aac128 chosen (connection), try 4, network failures 3'),
            ('21:01:30.000', 'fallback aac128 gave up (network), try 6'),
            ('21:01:40.000', 'fallback aac128 chosen because Nasty, try 3'),
            ('21:01:50.000', 'fallback Weird plays %s' % OTHER),
            ('21:02:00.000', 'fallback aac128 gave up (Odd), try 6'),
            ('21:02:10.000', 'fallback aac128 ended (Strange)'),
        ]
        path = os.path.join(self.folder.name, 'fallbacks.txt')
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(export_text(lines))
        with open(path, encoding='utf-8') as handle:
            r = pass_lines.analyze(pass_lines.playback_section(handle.read()))
        self.assertEqual([(q, n) for _, q, n in r['fallbacks_chosen']], [('aac128', 3), ('aac128', 4)])
        self.assertEqual([q for _, q in r['fallbacks_played']], ['aac128', '?'])
        self.assertEqual([(w, n) for _, w, n in r['fallbacks_gave_up']], [('network', 6), ('?', 6)])
        code, out = self.run_main(path=path)
        self.assertEqual(code, 0)
        self.assertEqual([q for _, q in r['fallbacks_ended']], ['aac128'])
        self.assertIn('connection fallbacks: chosen 2, played 2, gave up 2, ended by a download 1', out)
        _, later = self.run_main('--from', '2026-11-21T21:00:30', path=path)
        self.assertIn('connection fallbacks: chosen 1, played 1, gave up 2, ended by a download 1', later)
        _, events = self.run_main('--events', path=path)
        self.assertIn('fallback-chosen quality=aac128 try=3', events)
        self.assertIn('fallback-played quality=aac128', events)
        self.assertIn('fallback-gave-up failure=network try=6', events)
        self.assertIn('fallback-gave-up failure=? try=6', events)
        self.assertIn('fallback-ended quality=aac128 reason=local', events)
        # The fallback song's start is still a start, of a transcode.
        self.assertEqual([round(s['sec'], 2) for s in r['starts']], [8.0])
        for text in ('Nasty', 'Weird', 'Odd', 'Strange'):
            self.assertNotIn(text, out + events)
        self.assertIsNone(re.search(r'\b[0-9A-F]{8}\b', out + events))
        # The main generated export has none.
        _, plain = self.run_main()
        self.assertIn('connection fallbacks: chosen 0, played 0, gave up 0, ended by a download 0', plain)

    def test_older_exports_route_words_are_still_read(self):
        # Every queue reason an older export can hold, and the router's other two lines.
        own = 'own engine: '
        tags = ['A0000001', 'A0000002', 'A0000003', 'A0000004', 'A0000005', 'A0000006', 'A0000007', 'A0000008']
        reasons = ['switch off', 'local', 'not direct', 'not flac', 'metered', 'offline']
        lines = [('20:00:00.000', 'app launched')]
        for n, (tag, reason) in enumerate(zip(tags, reasons)):
            at = '20:00:%02d' % (n * 5 + 5)
            lines += [(at + '.000', 'load at 0.0'),
                      (at + '.010', 'open %s direct at 0.0 quality original' % tag),
                      (at + '.020', 'item %s engine queue (%s)' % (tag, reason)),
                      (at + '.500', 'player playing at 0.0')]
        lines += [('20:01:00.000', 'load at 0.0'),
                  ('20:01:00.010', 'open %s direct at 0.0 quality original' % tags[6]),
                  ('20:01:00.020', 'item %s opened alone on engine queue' % tags[6]),
                  ('20:01:00.500', 'player playing at 0.0'),
                  ('20:01:10.000', 'load at 0.0'),
                  ('20:01:10.010', 'open %s direct at 0.0 quality original' % tags[7]),
                  ('20:01:10.020', 'item %s follows on engine own after the end of engine queue' % tags[7]),
                  ('20:01:10.030', own + 'item %s source direct flac' % tags[7]),
                  ('20:01:10.500', 'player playing at 0.0')]
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'older.txt')
            with open(path, 'w', encoding='utf-8') as handle:
                handle.write(export_text(lines))
            with open(path, encoding='utf-8') as handle:
                r = pass_lines.analyze(pass_lines.playback_section(handle.read()))
            code, out = self.run_main(path=path)
        self.assertEqual(code, 0)
        self.assertEqual([s['engine'] for s in r['starts']],
                         ['queue/switch-off', 'queue/local', 'queue/not-direct', 'queue/not-flac', 'queue/metered',
                          'queue/offline', 'queue', 'own'])
        for word in ('switch-off', 'local', 'not-direct', 'not-flac', 'metered', 'offline'):
            self.assertIn('engine queue/%s' % word, out)

    def test_a_newer_export_without_route_lines(self):
        # Since Phase 36's increment 6 one engine plays everything: no `item ... engine ...` line.
        # The own engine's source line says the engine; an item with none stays unknown.
        own = 'own engine: '
        lines = [('20:00:00.000', 'app launched'),
                 ('20:00:01.000', 'address localNetwork in 40 ms'),
                 ('20:00:10.000', 'load at 0.0'),
                 ('20:00:10.010', 'open %s direct at 0.0 quality original' % FLAC),
                 ('20:00:10.020', own + 'item %s source direct flac' % FLAC),
                 ('20:00:10.020', own + 'item %s source direct mp3' % MP3),
                 ('20:00:10.030', own + 'item %s open at 0.0, next item %s' % (FLAC, MP3)),
                 ('20:00:10.600', 'player playing at 0.0'),
                 ('20:00:20.000', 'seek 5.0 -> 60.0'),
                 ('20:00:20.001', own + 'item %s seek to 60.0' % FLAC),
                 ('20:00:20.300', 'player playing at 60.0'),
                 ('20:00:30.000', 'load at 0.0'),
                 ('20:00:30.010', 'open %s transcode(startSeconds: 0.0) at 0.0 quality aac256' % TRANS),
                 ('20:00:31.000', 'player playing at 0.0')]
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'newer.txt')
            with open(path, 'w', encoding='utf-8') as handle:
                handle.write(export_text(lines))
            with open(path, encoding='utf-8') as handle:
                r = pass_lines.analyze(pass_lines.playback_section(handle.read()))
            code, out = self.run_main('--events', path=path)
        self.assertEqual(code, 0)
        self.assertEqual([(s['engine'], s['kind'], s['container']) for s in r['starts']],
                         [('own', 'direct', 'flac'), ('?', '-', '-')])
        self.assertEqual([(s['engine'], s['arrived']) for s in r['scrubs']], [('own', True)])
        self.assertIn('start 0.60 s address=home engine=own kind=direct container=flac', out)
        self.assertNotIn('queue', out.split('\n\nevents')[1])
        self.assertIn('stalls 0 (own engine 0, queue engine 0)', out)

    def test_command_line(self):
        done = subprocess.run([sys.executable, '-I', SCRIPT, self.path, '--from', '2026-11-21T17:01:00'],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('window 2026-11-21T17:01:00 to end (UTC)', done.stdout)
        missing = subprocess.run([sys.executable, '-I', SCRIPT, os.path.join(self.folder.name, 'none.txt')],
                                 capture_output=True, text=True)
        self.assertEqual(missing.returncode, 2)
        self.assertNotIn('none.txt', missing.stdout + missing.stderr)
        bad = subprocess.run([sys.executable, '-I', SCRIPT, self.path, '--from', 'garbage'],
                             capture_output=True, text=True)
        self.assertEqual(bad.returncode, 2)
        self.assertNotIn('garbage', bad.stdout + bad.stderr)


# The test checklist section (Phase 39, increment 2). The fixtures are made-up text only.

HEAD = 'FinMusic diagnostics\nExported 2026-11-28T22:00:00Z (times are UTC)\n\n'
C = '2026-11-28T'


def row(time, n, word, title='Some step', note=None, count=None):
    """One answer line in the format TestChecklistExport.swift writes; `count` overrides the note's length."""
    if note is None:
        return '%s%s step %s %s: %s' % (C, time, n, word, title)
    return '%s%s step %s %s (note %d): %s | %s' % (C, time, n, word, len(note) if count is None else count, title, note)


def section(rows, list_id='run-a', answered=None, total=5):
    shown = len(rows) if answered is None else answered
    return '== Test checklist (%s, %s of %s answered) ==\n' % (list_id, shown, total) + ''.join(r + '\n' for r in rows)


def checklist_export(sec, lines=None, playback_heading=True):
    """The export as the app writes it: header, the checklist section, a blank line, then the playback log."""
    body = ''.join('%s %s\n' % (D + t, e) for t, e in (generated_lines() if lines is None else lines))
    return (HEAD + sec + '\n' + ('== Playback log ==\n' if playback_heading else '') + body +
            '\n== Crash and hang reports (0) ==\n(none saved)\n')


class ChecklistTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.count = 0
        cls.plain = cls.write(export_text(generated_lines()))
        cls.base = cls.run_path(cls.plain)[1]

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    @classmethod
    def write(cls, text):
        cls.count += 1
        path = os.path.join(cls.folder.name, 'export%d.txt' % cls.count)
        with open(path, 'w', encoding='utf-8', newline='') as handle:
            handle.write(text)
        return path

    @classmethod
    def run_path(cls, path, *args):
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            code = pass_lines.main([path, *args])
        return code, buffer.getvalue()

    def run_text(self, text, *args):
        code, out = self.run_path(self.write(text), *args)
        self.assertEqual(code, 0, out)
        return out

    def block(self, out, base=None):
        """The checklist block: everything before the old output, which it must precede unchanged."""
        tail = '\n' + (self.base if base is None else base)
        self.assertTrue(out.endswith(tail), out)
        return out[:-len(tail)]

    # without the section nothing changes

    def test_an_export_without_the_section_prints_what_it_printed_before(self):
        # sha256 of the output of the generated export of PassLinesTests before Phase 39's increment 2
        # (taken from the unchanged script); update it only when the playback output changes on purpose.
        path = self.plain
        self.assertEqual(hashlib.sha256(self.run_path(path)[1].encode()).hexdigest(),
                         '242729dbbfa3a794f2459103b3ea99587c92c287e4596a5b8545c89f89c362c7')
        self.assertEqual(hashlib.sha256(self.run_path(path, '--events')[1].encode()).hexdigest(),
                         '13b8ff04cfbc4592a504e5e54db4ca8ae46910683295f06aceb2078a288f9bf5')

    def test_notes_without_a_section_changes_nothing(self):
        code, out = self.run_path(self.plain, '--notes')
        self.assertEqual(code, 0)
        self.assertEqual(out, self.base)
        self.assertNotIn('checklist', out)

    # the block

    def test_the_block_text_without_and_with_notes(self):
        note = 'quokkanote came after'
        rows = [row('21:04:05.250', 1, 'pass', 'Open the zephyrtitle screen'),
                row('21:05:06.999', 2, 'fail', 'Swipe the lantern', note),
                row('21:06:07.000', 4, 'skip', 'Wait for zephyrtitle')]
        text = checklist_export(section(rows, total=5))
        plain = ('test checklist run-a: 3 of 5 answered; pass 1, fail 1, skip 1\n'
                 'step 1 pass 21:04:05 note -\n'
                 'step 2 fail 21:05:06 note %d\n'
                 'step 4 skip 21:06:07 note -\n' % len(note))
        out = self.run_text(text)
        self.assertEqual(self.block(out), plain)
        with_notes = plain.replace('note %d\n' % len(note), 'note %d: %s\n' % (len(note), note))
        out = self.run_text(text, '--notes')
        self.assertEqual(self.block(out), with_notes)

    def test_the_note_and_the_title_are_free_text(self):
        rows = [row('21:04:05.250', 1, 'pass', 'Open the zephyrtitle screen'),
                row('21:05:06.000', 2, 'fail', 'Swipe zephyrtitle', 'quokkanote here')]
        text = checklist_export(section(rows))
        out = self.run_text(text)
        self.assertNotIn('quokkanote', out)
        self.assertNotIn('zephyrtitle', out)
        self.assertNotIn('Swipe', out)
        out = self.run_text(text, '--notes')
        self.assertIn('quokkanote here', out)
        self.assertNotIn('zephyrtitle', out)
        self.assertNotIn('Swipe', out)
        events = self.run_text(text, '--notes', '--events')
        self.assertNotIn('zephyrtitle', events)
        events = self.run_text(text, '--events')
        self.assertNotIn('quokkanote', events)
        self.assertNotIn('zephyrtitle', events)

    def test_rows_are_in_file_order_and_the_time_is_cut_not_rounded(self):
        rows = [row('21:04:05.999', 3, 'skip'), row('21:04:06Z', 1, 'pass'), row('21:04:07.5Z', 2, 'fail')]
        out = self.run_text(checklist_export(section(rows)))
        self.assertEqual(self.block(out), 'test checklist run-a: 3 of 5 answered; pass 1, fail 1, skip 1\n'
                                          'step 3 skip 21:04:05 note -\n'
                                          'step 1 pass 21:04:06 note -\n'
                                          'step 2 fail 21:04:07 note -\n')

    def test_the_note_is_the_last_count_code_points(self):
        # a title and a note that hold the separators, a heading start, non-ASCII, a combining mark, an
        # astral character and a trailing no-break space: only the count says where the note starts.
        hard = '== head: a | b é 你 é \U0001f600 end '
        title = 'Part | one: two == three'
        rows = [row('21:04:05.250', 1, 'pass', title, hard),
                row('21:04:06.250', 2, 'pass', 'A | B', 'C | D'),
                row('21:04:07.250', 3, 'skip', '', 'x'),
                row('21:04:08.250', 4, 'fail', 'Last', ' ')]
        text = checklist_export(section(rows, total=4))
        out = self.run_text(text)
        self.assertEqual(self.block(out).splitlines()[1:], ['step 1 pass 21:04:05 note %d' % len(hard),
                                                            'step 2 pass 21:04:06 note 5',
                                                            'step 3 skip 21:04:07 note 1',
                                                            'step 4 fail 21:04:08 note 1'])
        self.assertNotIn('not read', out)
        out = self.run_text(text, '--notes')
        lines = self.block(out).splitlines()
        # the no-break spaces are not printable: they print as ?
        self.assertEqual(lines[1], 'step 1 pass 21:04:05 note %d: == head: a | b é 你 é \U0001f600 end?' % len(hard))
        self.assertEqual(lines[2], 'step 2 pass 21:04:06 note 5: C | D')
        self.assertEqual(lines[3], 'step 3 skip 21:04:07 note 1: x')
        self.assertEqual(lines[4], 'step 4 fail 21:04:08 note 1: ?')
        self.assertNotIn('Part', out)
        self.assertNotIn('A | B', out)

    def test_a_note_prints_every_unprintable_character_as_a_question_mark(self):
        note = 'a\x1b[31mred\x07b c d\u0085e\x7ff‎g\x00h'
        out = self.run_text(checklist_export(section([row('21:04:05.250', 1, 'fail', 'T', note)])), '--notes')
        printed = self.block(out).splitlines()[1]
        expected = ''.join(c if c.isprintable() else '?' for c in note)
        self.assertEqual(printed, 'step 1 fail 21:04:05 note %d: %s' % (len(note), expected))
        self.assertIn('a?[31mred?b?c?d?e?f?g?h', printed)
        for line in out.split('\n'):
            self.assertTrue(line.isprintable(), repr(line))
        self.assertEqual(len(self.block(out).splitlines()), 2)  # no extra line from U+2028 or U+0085

    def test_a_line_that_cannot_be_read_is_counted_and_never_printed(self):
        rows = [row('21:04:05.250', 1, 'pass', 'Fine'),
                '%s25:04:05.250 step 2 pass: Badtimeword' % C,                    # hour 25
                '%s21:04:60.000 step 3 pass: Badsecondsword' % C,                 # second 60
                row('21:04:07.250', 4, 'maybe', 'Unknownword'),                   # an unknown word
                row('21:04:08.250', 5, 'pass', 'Biggercount', 'abc', count=99),   # a count larger than the line
                row('21:04:09.250', 6, 'pass', 'Smallercount', 'abc', count=2),   # a count too short
                row('21:04:10.250', 7, 'pass', 'Longercount', 'abc', count=4),    # a count too long
                row('21:04:11.250', 8, 'pass', 'Zerocount', 'abc', count=0),      # a note of no characters
                row('21:04:11.750', 13, 'pass', 'Emptynote', ''),                 # "(note 0)" ending in " | "
                '%s21:04:11.900 step 14 pass (note 1): | w' % C,       # the " | " is half the header's
                '%s21:04:12.250 step 9 pass (note 3): Nobarword abc' % C,         # no separator before the note
                'garbage Garbageword',
                '%s21:04:13.250 step ٣ pass: Arabicdigitword' % C,           # not an ASCII digit
                '%s21:04:14.250 step 11 pass (note 99999999999999999999): Hugeword | abc' % C,
                row('21:04:15.250', 12, 'skip', 'Fine again')]
        text = checklist_export(section(rows, answered=15, total=15))
        out = self.run_text(text, '--notes')
        self.assertEqual(self.block(out), 'test checklist run-a: 15 of 15 answered; pass 1, fail 0, skip 1\n'
                                          'step 1 pass 21:04:05 note -\n'
                                          'step 12 skip 21:04:15 note -\n'
                                          'header says 15 answered, 2 rows read\n'
                                          'lines not read: 13\n')
        for word in ('Emptynote', 'Badtime', 'Badseconds', 'Unknownword', 'Biggercount', 'Smallercount', 'Longercount', 'Zerocount',
                     'Nobar', 'Garbage', 'Arabic', 'Hugeword', 'abc'):
            self.assertNotIn(word, out)

    def test_a_header_count_that_disagrees_is_reported_with_both_numbers(self):
        rows = [row('21:04:05.250', 1, 'pass'), row('21:04:06.250', 2, 'pass')]
        out = self.run_text(checklist_export(section(rows, answered=5, total=6)))
        self.assertEqual(self.block(out), 'test checklist run-a: 5 of 6 answered; pass 2, fail 0, skip 0\n'
                                          'step 1 pass 21:04:05 note -\n'
                                          'step 2 pass 21:04:06 note -\n'
                                          'header says 5 answered, 2 rows read\n')
        out = self.run_text(checklist_export(section(rows, answered=1, total=6)))
        self.assertIn('header says 1 answered, 2 rows read\n', out)
        out = self.run_text(checklist_export(section(rows, answered=2, total=6)))
        self.assertNotIn('header says', out)
        self.assertNotIn('not read', out)

    def test_a_list_id_is_printed_only_when_it_is_of_the_allowed_form(self):
        rows = [row('21:04:05.250', 1, 'pass')]
        good = ['run-a', 'a', '0-9-z', 'a' * 40]
        for list_id in good:
            out = self.run_text(checklist_export(section(rows, list_id=list_id)))
            self.assertTrue(out.startswith('test checklist %s: 1 of 5 answered' % list_id), list_id)
        bad = ['Run-A', 'run_a', 'a' * 41, 'run a', 'run-٣', 'secretpath/x', '', '-x?']
        for list_id in bad:
            out = self.run_text(checklist_export(section(rows, list_id=list_id)))
            self.assertTrue(out.startswith('test checklist ?: 1 of 5 answered; pass 1'), list_id)
            if list_id:
                self.assertNotIn(list_id, out)
        # a heading that cannot be read at all: ? for the numbers, and the line counts as not read
        text = checklist_export(section(rows).replace('(run-a, 1 of 5 answered)', '(run-a, many answered)'))
        out = self.run_text(text)
        self.assertTrue(out.startswith('test checklist ?: ? of ? answered; pass 1, fail 0, skip 0\n'), out)
        self.assertIn('lines not read: 1\n', out)
        # a digit that is not an ASCII digit in the heading's counts: unreadable too
        text = checklist_export(section(rows).replace('1 of 5 answered', '\u0663 of 5 answered'))
        self.assertTrue(self.run_text(text).startswith('test checklist ?: ? of ? answered'))

    # the old numbers are untouched

    def test_the_playback_numbers_do_not_change_with_the_section(self):
        rows = [row('21:04:05.250', 1, 'pass', 'Open', 'a note'), row('21:04:06.250', 2, 'fail'),
                row('21:04:07.250', 3, 'skip', 'app launched')]
        text = checklist_export(section(rows))
        for extra in ([], ['--events'], ['--from', '2026-11-21T17:01:00', '--to', '2026-11-21T17:02:05']):
            with_section = self.run_text(text, *extra)
            without = self.run_path(self.plain, *extra)[1]
            # the window line differs only by being the old output's own: the old output follows the block
            self.assertTrue(with_section.endswith('\n' + without), extra)
            self.assertEqual(self.block(with_section, without).count('step '), 3)

    def test_from_and_to_do_not_filter_the_block(self):
        rows = [row('21:04:05.250', 1, 'pass'), row('21:04:06.250', 2, 'fail')]
        text = checklist_export(section(rows))
        out = self.run_text(text, '--from', '2026-11-28T23:00:00')
        self.assertIn('step 1 pass 21:04:05 note -\nstep 2 fail 21:04:06 note -\n', out)
        out = self.run_text(text, '--to', '2026-11-01T00:00:00')
        self.assertIn('step 1 pass 21:04:05 note -\nstep 2 fail 21:04:06 note -\n', out)

    def test_a_note_cannot_pose_as_a_heading_or_a_playback_line(self):
        # The app folds line breaks, but the script must hold even for a note with U+2028 and U+0085:
        # Python's splitlines would turn them into lines of their own (a fake heading, a fake launch).
        sneaky = ['x == Playback log == 21:00:00 app launched',
                  'x %s17:00:00.000 app launched' % '2026-11-21T',
                  'x\u0085%s17:00:00.000 app launched' % '2026-11-21T',
                  'x\x0b%s17:00:00.000 app launched' % '2026-11-21T']
        for note in sneaky:
            rows = [row('21:04:05.250', 1, 'pass', 'T', note)]
            for heading in (True, False):
                lines = generated_lines() if heading else [('17:00:00.000', 'address localNetwork in 40 ms')]
                out = self.run_text(checklist_export(section(rows), lines, playback_heading=heading), '--events')
                if heading:
                    self.assertTrue(out.endswith('\n' + self.run_path(self.plain, '--events')[1]), repr(note))
                else:
                    self.assertIn('launches 0\n', out)

    def test_without_a_playback_heading_the_section_is_not_read_as_playback(self):
        # A file with no "== Playback log ==" is read whole as playback; the section's lines are not part of it.
        tail = [('17:00:00.000', 'app launched'), ('17:00:10.000', 'load at 0.0'),
                ('17:00:10.700', 'player playing at 0.0')]
        body = ''.join('%s %s\n' % (D + t, e) for t, e in tail)
        note = 'x %s17:05:00.000 app launched %s17:06:00.000 app launched' % ('2026-11-21T', '2026-11-21T')
        plain = self.run_text(HEAD + body)
        sec = section([row('21:04:05.250', 1, 'pass', 'T', note), row('21:04:06.250', 2, 'pass', 'app launched')])
        out = self.run_text(HEAD + sec + '\n== Crash and hang reports (0) ==\n' + body)
        self.assertTrue(out.endswith('\n' + plain), out)
        self.assertIn('launches 1: 17:00:00\n', out)
        self.assertIn('step 2 pass 21:04:06 note -\n', out)
        # and the section sitting after the playback lines, ahead of another heading
        out = self.run_text(HEAD + body + '\n' + sec + '\n== Crash and hang reports (0) ==\n')
        self.assertTrue(out.endswith('\n' + plain), out)

    def test_only_the_first_section_before_the_playback_log_is_read(self):
        first = section([row('21:04:05.250', 1, 'pass')], list_id='run-a', total=2)
        second = section([row('21:04:06.250', 2, 'fail'), row('21:04:07.250', 3, 'skip')], list_id='run-b', total=3)
        out = self.run_text(checklist_export(first + '\n' + second))
        self.assertEqual(self.block(out), 'test checklist run-a: 1 of 2 answered; pass 1, fail 0, skip 0\n'
                                          'step 1 pass 21:04:05 note -\n')
        # a section after the playback heading (where the app never writes one) is not read
        late = HEAD + '== Playback log ==\n' + ''.join('%s %s\n' % (D + t, e) for t, e in generated_lines())
        out = self.run_text(late + '\n' + first)
        self.assertEqual(out, self.base)

    def test_the_section_text_the_swift_test_pins(self):
        # Copied character for character from TestChecklistTests.swift,
        # theSectionHasTheExactTextAndSitsBeforeThePlaybackLog (Packages/JellyfinMusicCore/Tests/...):
        # both sides pin this one text.
        text = ('FinMusic diagnostics\n'
                'Exported 2027-01-15T09:00:00Z (times are UTC)\n'
                'Addresses, IDs, names, file paths and tokens are replaced by <url>, <ip>, <host>, <id>, <name>, <path> and REDACTED.\n'
                '\n'
                '== Test checklist (run-a, 2 of 4 answered) ==\n'
                '2027-01-15T08:00:00.250 step 1 pass: Open the tulip screen\n'
                '2027-01-15T08:00:01.500 step 3 fail (note 9): Swipe the lantern | too slow!\n'
                '\n'
                '== Playback log ==\n'
                '(not recorded in this build)\n'
                '\n'
                '== Crash and hang reports (0) ==\n'
                '(none saved)\n')
        out = self.run_text(text)
        self.assertTrue(out.startswith('test checklist run-a: 2 of 4 answered; pass 1, fail 1, skip 0\n'
                                       'step 1 pass 08:00:00 note -\n'
                                       'step 3 fail 08:00:01 note 9\n'
                                       '\npass lines, window start to end (UTC)\n'), out)
        self.assertNotIn('tulip', out)
        self.assertNotIn('lantern', out)
        self.assertNotIn('too slow', out)
        out = self.run_text(text, '--notes')
        self.assertIn('step 3 fail 08:00:01 note 9: too slow!\n', out)
        self.assertNotIn('tulip', out)
        self.assertNotIn('lantern', out)

    def test_the_section_ends_at_the_first_blank_line(self):
        # The app writes a blank line after the last row and none inside the section.
        lines = [('17:00:00.000', 'app launched'), ('17:00:10.000', 'load at 0.0'),
                 ('17:00:10.700', 'player playing at 0.0'), ('17:00:20.000', 'app launched')]
        body = ''.join('%s %s\n' % (D + t, e) for t, e in lines)
        plain = self.run_text(HEAD + body)
        sec = section([row('21:04:05.250', 1, 'pass', 'Zephyrtitle')], total=3)
        # no playback heading: the playback lines follow the blank line and are read as before
        out = self.run_text(HEAD + sec + '\n' + body)
        self.assertEqual(out, 'test checklist run-a: 1 of 3 answered; pass 1, fail 0, skip 0\n'
                              'step 1 pass 21:04:05 note -\n\n' + plain)
        self.assertNotIn('not read', out)
        self.assertIn('launches 2: 17:00:00, 17:00:20\n', out)
        # a row after the blank line is no part of the section, and changes no playback number
        late = section([row('21:04:05.250', 1, 'pass')], total=3) + '\n' + row('21:04:06.250', 2, 'fail', 'T', 'quokkanote') + '\n'
        for heading in (True, False):
            text = checklist_export(late, playback_heading=heading)
            out = self.run_text(text, '--notes')
            self.assertTrue(out.startswith('test checklist run-a: 1 of 3 answered; pass 1, fail 0, skip 0\n'
                                           'step 1 pass 21:04:05 note -\n\npass lines,'), out)
            self.assertNotIn('quokkanote', out)
            self.assertNotIn('not read', out)
        out = self.run_text(checklist_export(late))
        self.assertTrue(out.endswith('\n' + self.base))
        # a line of spaces is not blank: it stays inside the section as a line that cannot be read
        spaced = section([row('21:04:05.250', 1, 'pass'), ' ', row('21:04:06.250', 2, 'fail')], total=3)
        out = self.run_text(checklist_export(spaced))
        self.assertEqual(self.block(out), 'test checklist run-a: 3 of 3 answered; pass 1, fail 1, skip 0\n'
                                          'step 1 pass 21:04:05 note -\n'
                                          'step 2 fail 21:04:06 note -\n'
                                          'header says 3 answered, 2 rows read\n'
                                          'lines not read: 1\n')

    def test_a_non_utf8_terminal_gets_replacement_characters_not_a_traceback(self):
        note = 'quokka жук 你好 α end'
        path = self.write(checklist_export(section([row('21:04:05.250', 1, 'fail', 'Titleword', note)])))
        for locale in ('en_US.US-ASCII', 'en_US.ISO8859-1'):
            env = {k: v for k, v in os.environ.items() if not k.startswith('PYTHON') and not k.startswith('LC_')}
            env.update(LC_ALL=locale, LANG=locale)
            done = subprocess.run([sys.executable, '-I', SCRIPT, path, '--notes'], capture_output=True, env=env)
            self.assertEqual(done.returncode, 0, (locale, done.stderr))
            self.assertEqual(done.stderr, b'', locale)
            out = done.stdout.decode('ascii' if 'ASCII' in locale else 'latin-1')
            self.assertIn('step 1 fail 21:04:05 note %d: quokka ' % len(note), out)
            self.assertIn(' end\n', out)
            self.assertNotIn('Titleword', out)

    def test_a_lone_carriage_return_stays_inside_its_row(self):
        # The file is read from disk by main (written byte for byte here): only CRLF is a line end of
        # the checklist section; a lone CR is a character of its row (a note's), never a line end.
        fake = '2026-11-21T17:00:00.000 app launched'
        # (a) with a playback heading: a fake heading and a fake launch line inside a note
        for note in ('x\r\r== Playback log ==\r' + fake, 'x\r\r== Playback log ==\r' + fake + '\r'):
            text = checklist_export(section([row('21:04:05.250', 1, 'pass', 'T', note)]))
            out = self.run_text(text, '--notes')
            self.assertTrue(out.endswith('\n' + self.base), repr(note))  # the playback numbers of the file without it
            self.assertNotIn('\r', out)
        # a note not ending in CR is still read, its CRs printed as ?
        text = checklist_export(section([row('21:04:05.250', 1, 'pass', 'T', 'x\r\r== Playback log ==\r' + fake)]))
        self.assertIn(': x??== Playback log ==?' + fake + '\n', self.run_text(text, '--notes'))
        # (b) no playback heading: the fake launch line is not a launch
        tail = [('17:00:00.000', 'app launched'), ('17:00:10.000', 'load at 0.0'),
                ('17:00:10.700', 'player playing at 0.0'), ('17:00:20.000', 'app launched')]
        body = ''.join('%s %s\n' % (D + t, e) for t, e in tail)
        plain = self.run_text(HEAD + body)
        sec = section([row('21:04:05.250', 1, 'pass', 'T', 'x\r\r' + fake)])
        out = self.run_text(HEAD + sec + '\n' + body)
        self.assertTrue(out.endswith('\n' + plain), out)
        self.assertIn('launches 2: 17:00:00, 17:00:20\n', out)
        # a section written with CRLF line ends is read as with LF
        text = checklist_export(section([row('21:04:05.250', 1, 'fail', 'T', 'a note')])).replace('\n', '\r\n')
        out = self.run_text(text, '--notes')
        self.assertTrue(out.startswith('test checklist run-a: 1 of 5 answered; pass 0, fail 1, skip 0\n'
                                       'step 1 fail 21:04:05 note 6: a note\n\npass lines,'), out)
        self.assertNotIn('not read', out)

    def test_exports_without_the_section_read_crlf_and_a_lone_cr_as_before(self):
        # Both outputs equal the unchanged script's (the hash pinned above) on the same bytes.
        text = export_text(generated_lines())
        crlf = text.replace('\n', '\r\n')
        lone = text.replace('app launched\n%s17:00:01.000' % D, 'app launched\r%s17:00:01.000' % D, 1)
        self.assertNotEqual(lone, text)
        for variant in (crlf, lone):
            code, out = self.run_path(self.write(variant))
            self.assertEqual(code, 0)
            self.assertEqual(out, self.base)

    def test_a_line_of_spaces_does_not_end_the_section_for_the_playback_cut(self):
        # With no playback heading the file is read whole as playback: the lines the section holds are
        # not part of it, a line of spaces inside it included.
        tail = [('17:00:00.000', 'app launched'), ('17:00:10.000', 'load at 0.0'),
                ('17:00:10.700', 'player playing at 0.0')]
        body = ''.join('%s %s\n' % (D + t, e) for t, e in tail)
        plain = self.run_text(HEAD + body)
        sec = section([row('21:04:05.250', 1, 'pass'), '   ', '2026-11-21T17:05:00.000 app launched'])
        out = self.run_text(HEAD + sec + '\n== Crash and hang reports (0) ==\n' + body)
        self.assertIn('launches 1: 17:00:00\n', out)
        self.assertIn('lines not read: 2\n', out)
        self.assertTrue(out.endswith('\n' + plain), out)

    # the command line

    def test_command_line_flags(self):
        path = self.write(checklist_export(section([row('21:04:05.250', 1, 'fail', 'Titleword', 'quokkanote')])))
        done = subprocess.run([sys.executable, '-I', SCRIPT, path, '--notes'], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('step 1 fail 21:04:05 note 10: quokkanote\n', done.stdout)
        done = subprocess.run([sys.executable, '-I', SCRIPT, '--notes', path], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('quokkanote', done.stdout)
        done = subprocess.run([sys.executable, '-I', SCRIPT, path], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertNotIn('quokkanote', done.stdout + done.stderr)
        for bad in (['--note'], ['--notes=1'], ['--titles'], ['--bogus', '--notes']):
            done = subprocess.run([sys.executable, '-I', SCRIPT, path, *bad], capture_output=True, text=True)
            self.assertEqual(done.returncode, 2, bad)
            self.assertNotIn('quokkanote', done.stdout + done.stderr)
            self.assertNotIn('bogus', done.stdout + done.stderr)
        done = subprocess.run([sys.executable, '-I', SCRIPT, '--notes'], capture_output=True, text=True)
        self.assertEqual(done.returncode, 2)
        self.assertIn('--notes', done.stdout)  # the usage line names the new flag


# Autoplay lines (Phase 38): PlaybackCoordinator's `autoplay ...` events, numbers and fixed words only.
SECRET = 'Zebra Crossing Secretsong'


def autoplay_export(events, extra=''):
    """An export whose playback log holds the given (time, event) pairs; `extra` follows the log."""
    return export_text([('17:00:00.000', 'app launched')] + events) + extra


def autoplay_events():
    return [
        ('17:10:00.000', 'autoplay ask left 2 batch 0 offline 0'),
        ('17:10:00.500', 'autoplay add 5 of 8 in 500 ms, server answered 8 in 120 ms'),
        ('17:11:00.000', 'autoplay ask left 3 batch 1 offline 1'),
        ('17:11:01.000', 'autoplay none of 4 in 1000 ms, server timedOut in 3001 ms'),
        ('17:12:00.000', 'autoplay ask left 1 batch 1 offline 0'),
        ('17:12:00.300', 'autoplay add 3 of 6 in 300 ms, server notAsked'),
        ('17:13:00.000', 'autoplay ask left 4 batch 2 offline 0'),
        ('17:13:00.100', 'autoplay drop replaced'),
        ('17:14:00.000', 'autoplay ask left 2 batch 2 offline 0'),
        ('17:14:00.900', 'autoplay add 2 of 2 in 900 ms, server answered 2 in 80 ms'),
        ('17:15:00.000', 'autoplay wait'),
        ('17:15:01.000', 'autoplay late start 1500 ms'),
        ('17:16:00.000', 'autoplay wait'),
        ('17:16:03.000', 'autoplay wait ended timeout'),
        ('17:17:00.000', 'autoplay ask left 0 batch 2 offline 0'),
        ('17:17:00.200', 'autoplay none of 1 in 200 ms, server failed in 50 ms'),
        ('17:18:00.000', 'autoplay drop scope'),
        ('17:18:01.000', 'autoplay wait ended dropped'),
    ]


class AutoplayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.count = 0

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    def run_events(self, events, *args, extra=''):
        type(self).count += 1
        path = os.path.join(self.folder.name, 'export%d.txt' % self.count)
        with open(path, 'w', encoding='utf-8', newline='') as handle:
            handle.write(autoplay_export(events, extra))
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            code = pass_lines.main([path, *args])
        self.assertEqual(code, 0, buffer.getvalue())
        return buffer.getvalue()

    def block(self, out):
        """The autoplay block: from its heading to the next empty line or the end."""
        lines = out.split('\n')
        self.assertIn('autoplay', lines, out)
        rest = lines[lines.index('autoplay'):]
        return rest[:rest.index('')] if '' in rest else rest

    def row(self, out, label):
        for line in self.block(out):
            if line[:34].strip() == label:
                return line[34:].split()
        self.fail('no row ' + label)

    def test_the_counts_of_every_kind_of_line(self):
        b = self.block(self.run_events(autoplay_events()))
        self.assertIn('asks 6; offline 1', b)
        self.assertIn('batches added 3; songs added 10, offered 16', b)
        self.assertIn('nones 2', b)
        self.assertIn('server notAsked 1; answered 2; timedOut 1; failed 1', b)
        self.assertIn('drops 2; scope 1; replaced 1', b)
        self.assertIn('waits started 2; late starts 1', b)
        self.assertIn('wait ended 2; timeout 1; dropped 1', b)

    def test_medians_and_maxima(self):
        out = self.run_events(autoplay_events())
        self.assertEqual(self.row(out, 'ask: songs left')[:3], ['6', '2.00', '4.00'])
        self.assertEqual(self.row(out, 'add: songs added')[:3], ['3', '3.00', '5.00'])
        self.assertEqual(self.row(out, 'add: refill time')[:3], ['3', '500.00', '900.00'])
        self.assertEqual(self.row(out, 'server answered: songs')[:3], ['2', '5.00', '8.00'])
        self.assertEqual(self.row(out, 'server answered: time')[:3], ['2', '100.00', '120.00'])
        self.assertEqual(self.row(out, 'server timedOut: time')[:3], ['1', '3001.00', '3001.00'])
        self.assertEqual(self.row(out, 'server failed: time')[:3], ['1', '50.00', '50.00'])
        self.assertEqual(self.row(out, 'late start')[:3], ['1', '1500.00', '1500.00'])

    def test_every_server_variant_with_and_without_milliseconds(self):
        events = []
        for i, server in enumerate(['notAsked', 'answered 5', 'timedOut', 'failed',
                                    'notAsked in 7 ms', 'answered 5 in 120 ms', 'timedOut in 3001 ms',
                                    'failed in 60 ms']):
            events.append(('17:10:%02d.000' % i, 'autoplay add 1 of 1 in 10 ms, server ' + server))
            events.append(('17:11:%02d.000' % i, 'autoplay none of 1 in 10 ms, server ' + server))
        out = self.run_events(events)
        b = self.block(out)
        self.assertIn('batches added 8; songs added 8, offered 8', b)
        self.assertIn('nones 8', b)
        self.assertIn('server notAsked 4; answered 4; timedOut 4; failed 4', b)
        self.assertNotIn('other', ' '.join(b))
        self.assertNotIn('lines not read', ' '.join(b))
        # the milliseconds are optional: only the "in <ms> ms" forms are timed (2 batches of each word)
        self.assertEqual(self.row(out, 'server answered: songs')[:3], ['4', '5.00', '5.00'])
        self.assertEqual(self.row(out, 'server answered: time')[:3], ['2', '120.00', '120.00'])
        self.assertEqual(self.row(out, 'server timedOut: time')[:3], ['2', '3001.00', '3001.00'])
        self.assertEqual(self.row(out, 'server failed: time')[:3], ['2', '60.00', '60.00'])

    def test_the_time_window(self):
        out = self.run_events(autoplay_events(), '--from', '2026-11-21T17:12:00', '--to', '2026-11-21T17:15:00')
        b = self.block(out)
        self.assertIn('asks 3; offline 0', b)
        self.assertIn('batches added 2; songs added 5, offered 8', b)
        self.assertIn('nones 0', b)
        self.assertIn('drops 1; replaced 1', b)
        self.assertIn('waits started 1; late starts 0', b)
        out = self.run_events(autoplay_events(), '--from', '2026-11-21T19:00:00')
        self.assertNotIn('autoplay', out)

    def test_an_export_without_autoplay_lines(self):
        out = self.run_events([])
        # no autoplay line, no block: the output is what it was before Phase 38 (the pinned hash test)
        self.assertNotIn('autoplay', out)
        self.assertTrue(out.rstrip('\n').endswith('launches 1: 17:00:00'))

    def test_the_derived_line(self):
        b = self.block(self.run_events(autoplay_events()))
        # 6 asks - 3 adds - 2 nones - 2 drops = -1, floored at 0
        self.assertIn('asks without an add, none or drop after them 0', b)
        events = [('17:10:00.000', 'autoplay ask left 2 batch 0 offline 0'),
                  ('17:10:10.000', 'autoplay ask left 2 batch 0 offline 0'),
                  ('17:10:10.500', 'autoplay add 1 of 1 in 10 ms, server notAsked'),
                  ('17:10:20.000', 'autoplay ask left 2 batch 1 offline 0')]
        b = self.block(self.run_events(events))
        self.assertIn('asks without an add, none or drop after them 2', b)

    def test_malformed_lines_are_counted_and_never_printed(self):
        events = [
            ('17:10:00.000', 'autoplay ask left 2 batch 0 offline 0'),
            ('17:10:00.100', 'autoplay ask left many batch 0 offline 0'),
            ('17:10:00.200', 'autoplay ask left 2 batch 0'),
            ('17:10:00.300', 'autoplay add x of 8 in 500 ms, server notAsked'),
            ('17:10:00.400', 'autoplay add 5 of 8 in 500 ms'),
            ('17:10:00.500', 'autoplay none of 8 in soon ms, server notAsked'),
            ('17:10:00.600', 'autoplay late start soon ms'),
            ('17:10:00.700', 'autoplay drop'),
            ('17:10:00.800', 'autoplay frobnicate %s' % SECRET),
            ('17:10:00.900', 'autoplay ask left 2 batch 0 offline 2'),
            ('17:10:01.000', 'autoplay drop vanished'),
            ('17:10:01.100', 'autoplay drop scope %s' % SECRET),
            ('17:10:01.200', 'autoplay wait ended whenever'),
            ('17:10:01.300', 'autoplay add 1 of 1 in 10 ms, server exploded'),
            ('17:10:01.400', 'autoplay add 1 of 1 in 10 ms, server answered'),
            ('17:10:01.500', 'autoplay wait ended'),
        ]
        out = self.run_events(events)
        b = self.block(out)
        self.assertIn('asks 1; offline 0', b)
        self.assertIn('drops 2; other 2', b)
        self.assertIn('wait ended 1; other 1', b)
        self.assertIn('batches added 2; songs added 2, offered 2', b)
        self.assertIn('server notAsked 0; answered 0; timedOut 0; failed 0; other 2', b)
        self.assertIn('lines not read 10', b)
        for text in ('Zebra', 'Secretsong', 'frobnicate', 'vanished', 'exploded', 'whenever', 'many', 'soon'):
            self.assertNotIn(text, out)

    def test_a_song_title_after_a_valid_prefix_is_never_echoed(self):
        events = [
            ('17:10:00.000', 'autoplay ask left 2 batch 0 offline 0 %s' % SECRET),
            ('17:10:00.100', 'autoplay add 5 of 8 in 500 ms, server notAsked %s' % SECRET),
            ('17:10:00.200', 'autoplay none of 8 in 500 ms, server answered 3 in 20 ms %s' % SECRET),
            ('17:10:00.300', 'autoplay drop %s' % SECRET),
            ('17:10:00.400', 'autoplay wait ended %s' % SECRET),
            ('17:10:00.500', 'autoplay late start 5 ms %s' % SECRET),
            ('17:10:00.600', 'autoplay wait %s' % SECRET),
        ]
        out = self.run_events(events, '--events')
        for text in ('Zebra', 'Crossing', 'Secretsong'):
            self.assertNotIn(text, out)

    def test_trailing_text_after_a_valid_prefix_is_counted_not_read(self):
        events = [
            ('17:10:00.000', 'autoplay late start 5 ms %s' % SECRET),
            ('17:10:00.100', 'autoplay ask left 2 batch 0 offline 0 %s' % SECRET),
            ('17:10:00.200', 'autoplay wait ended timeout %s' % SECRET),
            ('17:10:00.300', 'autoplay add 1 of 1 in 10 ms, server answered 3 in 2 ms %s' % SECRET),
        ]
        out = self.run_events(events)
        b = self.block(out)
        self.assertIn('asks 0; offline 0', b)                          # the ask line is not an ask
        self.assertIn('waits started 0; late starts 0', b)             # nor the late start a late start
        self.assertIn('wait ended 1; other 1', b)                      # an unknown wait-ended word
        self.assertIn('batches added 1; songs added 1, offered 1', b)  # the batch counts ...
        self.assertIn('server notAsked 0; answered 0; timedOut 0; failed 0; other 1', b)  # ... its server does not
        self.assertEqual(self.row(out, 'server answered: songs'), ['0'])
        self.assertIn('lines not read 2', b)
        for text in ('Zebra', 'Crossing', 'Secretsong'):
            self.assertNotIn(text, out)

    def test_lines_that_only_contain_the_words_make_no_block(self):
        events = [
            ('17:10:00.000', 'queue note autoplay wait'),
            ('17:10:00.100', 'foo autoplay ask left 1 batch 0 offline 0'),
            ('17:10:00.200', 'own engine: autoplay wait'),
            ('17:10:00.300', 'autoplay wait ENGINE-PROOF'),
            ('17:10:00.400', 'autoplay ask left 1 batch 0 offline 0 ENGINE-PROOF'),
            ('17:10:00.500', 'autoplay'),   # a bare word: not an autoplay line, no block (what the code does)
        ]
        out = self.run_events(events)
        self.assertNotIn('autoplay', out)
        self.assertNotIn('lines not read', out)
        self.assertEqual(out, self.run_events([]))

    def test_only_waits_print_empty_rows_exactly(self):
        out = self.run_events([('17:10:00.000', 'autoplay wait'), ('17:10:01.000', 'autoplay wait')])
        empty = lambda label: '%-34s %4d' % (label, 0)
        self.assertEqual(self.block(out), [
            'autoplay',
            'class                                 n    median       max',
            empty('ask: songs left'), empty('add: songs added'), empty('add: refill time'),
            empty('server answered: songs'), empty('server answered: time'),
            empty('server timedOut: time'), empty('server failed: time'), empty('late start'),
            'asks 0; offline 0',
            'batches added 0; songs added 0, offered 0',
            'nones 0',
            'server notAsked 0; answered 0; timedOut 0; failed 0',
            'drops 0',
            'waits started 2; late starts 0',
            'wait ended 0',
            'asks without an add, none or drop after them 0'])

    def test_numbers_of_ten_and_five_thousand_digits_are_not_read(self):
        events = [('17:10:00.000', 'autoplay late start 1234567890 ms'),
                  ('17:10:00.100', 'autoplay ask left %s batch 0 offline 0' % ('7' * 5000))]
        out = self.run_events(events)
        b = self.block(out)
        self.assertIn('lines not read 2', b)
        self.assertIn('asks 0; offline 0', b)
        self.assertIn('waits started 0; late starts 0', b)
        self.assertNotIn('1234567890', out)
        self.assertNotIn('7777', out)

    def test_a_trailing_z_and_other_prefix_forms_are_read(self):
        text = ('FinMusic diagnostics\n\n== Playback log ==\n'
                '2026-11-21T17:10:00Z autoplay wait\n'
                '2026-11-21T17:10:01.250Z autoplay late start 1250 ms\n'
                'not a time autoplay wait\n')
        path = os.path.join(self.folder.name, 'z.txt')
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(text)
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            pass_lines.main([path])
        self.assertIn('waits started 1; late starts 1', buffer.getvalue())

    def test_a_checklist_note_is_not_read_as_an_autoplay_line(self):
        sec = section([row('21:04:05.250', 1, 'pass', 'Title', 'autoplay wait')])
        text = checklist_export(sec, lines=[('17:10:00.000', 'autoplay wait')])
        path = os.path.join(self.folder.name, 'check.txt')
        with open(path, 'w', encoding='utf-8', newline='') as handle:
            handle.write(text)
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            pass_lines.main([path, '--notes'])
        self.assertIn('waits started 1; late starts 0', buffer.getvalue())

    def test_the_header_names_the_lines(self):
        with open(SCRIPT, encoding='utf-8') as handle:
            head = handle.read().split('import datetime')[0]
        self.assertIn('autoplay ask left', head)
        self.assertIn('autoplay wait ended', head)


if __name__ == '__main__':
    unittest.main()
