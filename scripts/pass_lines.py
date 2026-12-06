#!/usr/bin/python3
# The pass-line numbers of a Diagnostics export (Phase 35, decision 8).
#
# Usage: /usr/bin/python3 -I scripts/pass_lines.py <export> [--from 2026-11-21T17:06:57] [--to ...] [--events] [--notes]
#
# Reads the "== Playback log ==" section of the export (up to the next "== " heading; a file
# without that heading is read whole, but never the checklist section below) and, when it has one,
# the "== Test checklist" section. Times are UTC, as the export's. --from and --to keep the
# events that START inside the window (the earlier lines still set the address and engine in force);
# they do not filter the checklist block, which always shows every answer. --events adds the event
# list of the playback numbers and does nothing to the checklist block.
#
# It prints numbers and short fixed words only: never a raw log line, an item tag, a URL, host,
# address, path, name or any free text from the export. A word that isn't one of the fixed words
# prints as "?". Python 3 standard library only. The one exception is the flag --notes (below):
# without it, no text a person typed into the export is ever printed, and a checklist step's title
# is never printed, with or without any flag.
#
# --notes: each checklist row then also shows its note, the text the user typed for that step.
# That is the only free text this script can print, and only on that flag. A note is printed
# through safe_text: every character that is not printable (str.isprintable(): control characters,
# line and paragraph separators, no-break and other special spaces, unassigned and format
# characters) becomes "?", so a note cannot carry a terminal control sequence or an extra line.
#
# The address word is `?` until an `address …` line has come since the launch (or the start of the
# log); it is not guessed.
#
# Lines it parses (the formats the code writes; each line is "<ISO 8601 UTC time> <event>"):
#   app launched                                          FinMusic/Composition/PlaybackFactory.swift
#   address <outcome> in <n> ms[, checked again]          PlaybackCoordinator.recordAddress
#   load at <s>[, reverify]                               PlaybackCoordinator (load)
#   open <TAG> <delivery> at <s> quality <q>              PlaybackCoordinator (open)
#   seek <s> -> <s>                                       PlaybackCoordinator.seek
#   player <waiting|playing|paused> at <s>                PlaybackCoordinator.engineState
#   failure <kind> at <s> <delivery>, decision <d>        PlaybackCoordinator (failure)
#   fallback aac128 chosen (connection), try <n>, network failures <n>   PlaybackCoordinator (Phase 36,
#     increment 5: the AAC 128 fallback for a slow connection, decision 6)
#   fallback aac128 plays <TAG>                           the fallback song's first sound (once a song)
#   fallback aac128 gave up (<kind>), try <n>             the fallback song gave up after its tries
#   fallback aac128 ended (local)                         its download finished: the file plays instead
#   item <TAG> engine <own|queue>[ (<reason>)]            older exports only: RoutingPlayerEngine.give (also
#     "follows on engine", "opened alone"), until Phase 36's increment 6. A newer export has no such
#     line: an item with the own engine's source line (below) is on the own engine
#   own engine: item <TAG> source <kind> <container>      OwnPlayerEngine.item (C8)
#   own engine: item <TAG> opened: ..., codec <word>      OwnPlayerEngine (Phase 36, increment 3)
#   own engine: item <TAG> unsupported format[ ahead]: <reader> <problem>   OwnPlayerEngine.recordRefusal
#     (counted once per item until it opens again; "ahead" lines, a song refused while opened
#     ahead, which the coordinator opens again as another item at its turn, are counted apart;
#     "converted after" counts a refusal followed by the coordinator's
#     `failure unsupportedFormat ..., decision retry(... forceTranscode: true)` and then its next
#     `open <TAG> transcode...`, with no other open, failure or launch between)
#   own engine: item <TAG> has no reader for its format   OwnPlayerEngine.item
#   own engine: item <TAG> seek to <s>                    OwnPlayerEngine.seek
#   own engine: item <TAG> fetch #<n> start <a> to <b>    RangeFetcher via fetcherLog
#   own engine: item <TAG> stalled at sample <n>          OwnPlayerEngine
#   own engine: item <TAG> resumed at sample <n> after <s> s
#   own engine: item <TAG> margin <word>: rate <r|?>, song <KB/s|?> KB/s, buffer <s|whole> s,
#     margin <s|-> s, waited <s> s (<load|seek|refill|recovery|resume>)   OwnPlayerEngine (Phase 36,
#     increment 4: the slow-link rule, `EngineMargin.words`; written just before the start's or the
#     resume's own line, so it belongs to the next start, scrub or resume; a start is then also
#     counted when an own-engine stall comes within STALL_WINDOW seconds of its first sound)
#   own engine: item <TAG> joined at tick <n>
#   own engine: item <TAG> failed: <failure> / failed ahead: <failure>
#   own engine: rebuild | renderer lost (...) | clock stuck at ... | clock still stuck at ...
#   own engine: recover: nothing plays | recovered song <n> at sample <n>
#   own engine: clock believed after <n> ms, <n> reads set aside
#   item <TAG> stalled at <s>                             older exports only: AVQueuePlayerEngine (the queue
#     engine's stall), until Phase 36's increment 6
#   autoplay ask left <n> batch <k> offline <0|1>         PlaybackCoordinator (Phase 38: autoplay), the "Autoplay"
#   autoplay add <n> of <m> in <t> ms, server <S>         block below the playback table; <S> is one of
#   autoplay none of <m> in <t> ms, server <S>            notAsked | answered <c> | timedOut | failed, each
#     optionally followed by " in <ms> ms" (the server part's own time; in practice answered, timedOut and
#     failed carry it and notAsked does not, but the script reads it on any of them)
#   autoplay drop <scope|replaced|stopped|off|repeat|seed>   (no server part and no time)
#   autoplay wait | autoplay late start <ms> ms | autoplay wait ended <timeout|none|dropped|user>
#     (numbers and the fixed words only; any other drop, server or wait-ended word counts as "other"; a
#     line that does not fit counts under "lines not read" and is never printed)
#
# The checklist section (Phase 39: the test checklist's answers; written only once the user has
# answered a step; it comes after the header lines and before the playback log, and ends at the
# first blank line, which the app always writes after the last row and never inside the section,
# or at the next line that starts with "== ", whichever comes first). Only the first such section
# before the playback log is read.
#   == Test checklist (<list id>, <answered> of <total> answered) ==   Privacy/TestChecklistExport.swift
#   <time> step <n> <pass|fail|skip>: <title>
#   <time> step <n> <pass|fail|skip> (note <count>): <title> | <note>
# <time> is like a playback line's (UTC, fractional seconds, an optional Z). <title> and <note> are
# free text on one line. The note is exactly the LAST <count> Unicode code points of the line, after
# the three characters " | " (the title may hold " | " too), so the line is cut by that count and is
# never stripped (a no-break space can end a note). Numbers have 1 to 9 ASCII digits. The block
# printed before the playback numbers holds: the list id (only if it is 1 to 40 of a-z, 0-9 and "-",
# else "?"), "<answered> of <total> answered", the counts of pass, fail and skip read, and one row per
# answer in file order: step number, word, time as HH:MM:SS and the note's length ("-" for none; with
# --notes, also the note). A line that does not fit (a bad time, an unknown word, a count the line
# cannot hold, no " | " before the note, any other text) is never printed: the block ends with
# "lines not read: <n>". A header whose <answered> differs from the rows read says so with both
# numbers. A line of spaces is not blank: it is a line that cannot be read. The section's lines are never read as playback lines.
import datetime
import re
import statistics
import sys

TAG = r'[0-9A-F]{8}'
CHECK_HEAD = '== Test checklist ('
PLAYBACK_HEADING = '== Playback log =='
CHECK_HEADING = re.compile(r'(.*), ([0-9]{1,9}) of ([0-9]{1,9}) answered\) ==', re.S)
LIST_ID = re.compile(r'[a-z0-9-]{1,40}')
ANSWER = re.compile(r'([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.[0-9]+)?Z?'
                    r' step ([0-9]{1,9}) (pass|fail|skip)(?: \(note ([0-9]{1,9})\))?: ', re.S)
TIME = re.compile(r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.(\d+))?Z? (.*)$')
OWN = 'own engine: '
AUTOPLAY = 'autoplay '
AUTOPLAY_ASK = re.compile(r'^autoplay ask left (\d{1,9}) batch (\d{1,9}) offline ([01])$')
AUTOPLAY_ADD = re.compile(r'^autoplay add (\d{1,9}) of (\d{1,9}) in (\d{1,9}) ms, server (.+)$')
AUTOPLAY_NONE = re.compile(r'^autoplay none of (\d{1,9}) in (\d{1,9}) ms, server (.+)$')
AUTOPLAY_SERVER = re.compile(r'^(?:(notAsked|timedOut|failed)|answered (\d{1,9}))(?: in (\d{1,9}) ms)?$')
AUTOPLAY_DROP = re.compile(r'^autoplay drop (.+)$')
AUTOPLAY_LATE = re.compile(r'^autoplay late start (\d{1,9}) ms$')
AUTOPLAY_ENDED = re.compile(r'^autoplay wait ended (.+)$')
AUTOPLAY_DROPS = ['scope', 'replaced', 'stopped', 'off', 'repeat', 'seed']
AUTOPLAY_ENDS = ['timeout', 'none', 'dropped', 'user']
AUTOPLAY_SERVERS = ['notAsked', 'answered', 'timedOut', 'failed']

ADDRESS_WORDS = {'localNetwork': 'home', 'tailscale': 'tailnet', 'internet': 'internet'}
QUEUE_REASONS = {'switch off': 'switch-off', 'local': 'local', 'not direct': 'not-direct',
                 'not flac': 'not-flac', 'metered': 'metered', 'offline': 'offline'}
KINDS = {'direct', 'transcode', 'local'}
CONTAINERS = {'flac', 'mp3', 'm4a', 'm4b', 'mp4', 'mov', 'aac', 'wav', 'aif', 'aiff', 'caf', 'other', 'none'}
FAILURES = {'network', 'unsupportedFormat', 'server', 'sessionExpired', 'noServer', 'other'}
# EngineCodec's words (the open line's `codec <word>`).
CODECS = {'flac', 'pcm', 'mp3', 'aac', 'heAAC', 'heAACv2', 'appleLossless', 'uLaw', 'aLaw', 'appleIMA4',
          'imaADPCM', 'msADPCM', 'gsm610', 'other'}
# A refusal's two words: the reader's kind (or `flac`, `any`) and its problem.
REFUSAL_READERS = {'flac', 'pcm', 'mp3', 'adts', 'mp4', 'caf', 'any'}
# AudioQuality's words (the open line's and the fallback lines' quality).
QUALITIES = {'original', 'aac256', 'aac128'}
REFUSAL_PROBLEMS = {'notThisFormat', 'damagedHeader', 'unsupportedEncoding', 'truncated', 'noAudio', 'damagedAudio',
                    'reader', 'decoder', 'sampleRate', 'other'}
# EngineMargin.Reason's words, and what the margin line was for.
MARGIN_WORDS = ['arrived', 'unknown', 'fast', 'slow', 'capped']
MARGIN_KINDS = {'load', 'seek', 'refill', 'recovery', 'resume'}
MARGIN = re.compile(r'^item (%s) margin (\w+): rate ([0-9.]+|\?), song ([0-9.]+|\?) KB/s, buffer ([0-9.]+|whole) s, '
                    r'margin ([0-9.]+|-) s, waited ([0-9.]+) s \((\w+)\)$' % TAG)
# A stall this many seconds or less after a start's or a scrub's first sound counts against it.
STALL_WINDOW = 10.0


def parse_time(text):
    """A UTC time as the log writes it (fractional seconds optional, a trailing Z allowed)."""
    m = re.match(r'^(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d)(?:\.(\d+))?)?Z?$', text.strip())
    if not m:
        raise ValueError('time')
    y, mo, d, h, mi, s, frac = m.groups()
    micro = int((frac or '0')[:6].ljust(6, '0'))
    return datetime.datetime(int(y), int(mo), int(d), int(h), int(mi), int(s or 0), micro)


def without_checklist(text):
    """The text without its checklist section(s). Cut on "\n" only: a note holding U+2028, U+0085 or
    the like must not become lines of its own (a fake heading or playback line) in splitlines()."""
    if CHECK_HEAD not in text:
        return text
    out, skipping = [], False
    for line in text.split('\n'):
        if line.startswith('== '):
            skipping = line.startswith(CHECK_HEAD)
        elif line == '':
            skipping = False
        if not skipping:
            out.append(line)
    return '\n'.join(out)


def playback_section(text):
    """The lines of the export's playback log; the whole text when it has no such heading.
    The checklist section is never part of it."""
    lines = without_checklist(text).splitlines()
    for i, line in enumerate(lines):
        if line.strip() == PLAYBACK_HEADING:
            out = []
            for rest in lines[i + 1:]:
                if rest.startswith('== '):
                    break
                out.append(rest)
            return out
    return lines


def checklist_section(text):
    """(heading, answer lines) of the first checklist section before the playback heading, or None."""
    heading, rows = None, []
    for line in text.split('\n'):
        if line.strip() == PLAYBACK_HEADING:
            break
        if heading is None:
            if line.startswith(CHECK_HEAD):
                heading = line
        elif line == '' or line.startswith('== '):
            break
        else:
            rows.append(line)
    return None if heading is None else (heading, rows)


def parse_answer(line):
    """(step, word, time of day, note length, note or None) of one answer line, or None. The title is
    not kept. The note is the last <count> code points, preceded by " | " after the title's start."""
    m = ANSWER.match(line)
    if not m:
        return None
    y, mo, d, h, mi, s, step, word, count = m.groups()
    try:
        when = datetime.datetime(int(y), int(mo), int(d), int(h), int(mi), int(s))
    except ValueError:
        return None
    if count is None:
        return int(step), word, when, None, None
    count = int(count)
    start = len(line) - count
    if count < 1 or start - 3 < m.end() or line[start - 3:start] != ' | ':
        return None
    return int(step), word, when, count, line[start:]


def parse_checklist(section):
    """The checklist as numbers: list id, header counts (None when the heading is unreadable), the
    rows read and how many lines could not be read."""
    heading, lines = section
    m = CHECK_HEADING.fullmatch(heading[len(CHECK_HEAD):])
    c = {'list': '?', 'answered': None, 'total': None, 'rows': [], 'unread': 0}
    if m:
        c['list'] = m.group(1) if LIST_ID.fullmatch(m.group(1)) else '?'
        c['answered'], c['total'] = int(m.group(2)), int(m.group(3))
    else:
        c['unread'] += 1
    for line in lines:
        answer = parse_answer(line)
        if answer:
            c['rows'].append(answer)
        else:
            c['unread'] += 1
    return c


def safe_text(text):
    """A note as printed on --notes: every character that is not printable becomes ?."""
    return ''.join(ch if ch.isprintable() else '?' for ch in text)


def render_checklist(c, notes=False):
    """The checklist block's lines: numbers and fixed words, and with `notes` the notes' text."""
    rows = c['rows']
    words = {w: sum(1 for r in rows if r[1] == w) for w in ('pass', 'fail', 'skip')}
    out = ['test checklist %s: %s of %s answered; pass %d, fail %d, skip %d' % (
        c['list'], '?' if c['answered'] is None else c['answered'], '?' if c['total'] is None else c['total'],
        words['pass'], words['fail'], words['skip'])]
    for step, word, when, length, note in rows:
        line = 'step %d %s %s note %s' % (step, word, when.strftime('%H:%M:%S'), '-' if length is None else length)
        if notes and note is not None:
            line += ': ' + safe_text(note)
        out.append(line)
    if c['answered'] is not None and c['answered'] != len(rows):
        out.append('header says %d answered, %d rows read' % (c['answered'], len(rows)))
    if c['unread']:
        out.append('lines not read: %d' % c['unread'])
    return out


def parse_autoplay(body, a):
    """One `autoplay ...` line into the lists of `a`, as numbers and fixed words. A server, drop or
    wait-ended word that is not a known one is kept as '?'; a line that does not fit is only counted."""
    def server(text):
        x = AUTOPLAY_SERVER.match(text)
        if not x:
            return '?', None, None
        word = x.group(1) or 'answered'
        return word, int(x.group(2)) if x.group(2) else None, int(x.group(3)) if x.group(3) else None

    x = AUTOPLAY_ASK.match(body)
    if x:
        a['asks'].append((int(x.group(1)), x.group(3) == '1'))
        return
    x = AUTOPLAY_ADD.match(body)
    if x:
        a['adds'].append((int(x.group(1)), int(x.group(2)), int(x.group(3))) + server(x.group(4)))
        return
    x = AUTOPLAY_NONE.match(body)
    if x:
        a['nones'].append((int(x.group(1)), int(x.group(2))) + server(x.group(3)))
        return
    x = AUTOPLAY_DROP.match(body)
    if x:
        a['drops'].append(x.group(1) if x.group(1) in AUTOPLAY_DROPS else '?')
        return
    if body == 'autoplay wait':
        a['waits'] += 1
        return
    x = AUTOPLAY_LATE.match(body)
    if x:
        a['late'].append(int(x.group(1)))
        return
    x = AUTOPLAY_ENDED.match(body)
    if x:
        a['ends'].append(x.group(1) if x.group(1) in AUTOPLAY_ENDS else '?')
        return
    a['unread'] += 1


def analyze(lines, since=None, until=None):
    """Every class of event, from the log's lines. Only numbers and fixed words are kept."""
    r = {k: [] for k in ('starts', 'scrubs', 'joins', 'stalls', 'resumes', 'failures', 'engine_failures',
                         'recoveries', 'clock', 'launches', 'opened', 'refusals', 'refused_ahead', 'resume_margins',
                         'fallbacks_chosen', 'fallbacks_played', 'fallbacks_gave_up', 'fallbacks_ended')}
    r['converted_after_refusal'] = 0
    # Autoplay (Phase 38): numbers and fixed words only; the words a line may carry are checked below.
    r['autoplay'] = {'asks': [], 'adds': [], 'nones': [], 'drops': [], 'waits': 0, 'late': [], 'ends': [],
                     'unread': 0}
    refusal = None   # None, 'refused' (a refusal counted), 'retry' (the coordinator asked for the converted song)
    refused_tags = set()  # items whose refusal was counted, until they open again
    address = '?'
    engine = {}      # tag -> 'own' | 'queue/<reason>' | 'queue' (an older export's route lines)
    c8 = {}          # tag -> (kind, container)
    load = None      # (time, tag or None)
    seek = None      # dict: t, own (bool), tag, requests, reopen
    state = '?'      # the last `player <state>` word
    margin = None    # the last start margin line not yet given to a start or scrub: dict
    resume_margin = None  # the last resume margin line not yet given to a resume: dict

    def inside(t):
        return (since is None or t >= since) and (until is None or t <= until)

    def describe(tag):
        kind, container = c8.get(tag, ('-', '-'))
        # Without a route line (every newer export), the own engine's source line says the engine.
        return engine.get(tag, 'own' if tag in c8 else '?'), kind, container

    for raw in lines:
        m = TIME.match(raw)
        if not m or 'ENGINE-PROOF' in raw:
            continue
        y, mo, d, h, mi, s, frac, body = m.groups()
        try:
            t = datetime.datetime(int(y), int(mo), int(d), int(h), int(mi), int(s),
                                  int((frac or '0')[:6].ljust(6, '0')))
        except ValueError:
            continue
        if body.startswith(OWN):
            own = body[len(OWN):]
            x = re.match(r'^item (%s) source (\S+) (\S+)$' % TAG, own)
            if x:
                kind = x.group(2) if x.group(2) in KINDS else '?'
                container = x.group(3) if x.group(3) in CONTAINERS else '?'
                c8[x.group(1)] = (kind, container)
                continue
            x = re.match(r'^item (%s) opened: .*, codec (\S+)$' % TAG, own)
            if x:
                refused_tags.discard(x.group(1))
                if inside(t):
                    kind = c8.get(x.group(1), ('-', '-'))[0]
                    r['opened'].append((t, kind, x.group(2) if x.group(2) in CODECS else '?'))
                continue
            x = re.match(r'^item (%s) unsupported format( ahead)?: (\S+) (\S+)$' % TAG, own)
            y = re.match(r'^item (%s) has no reader for its format$' % TAG, own)
            if x or y:
                if x:
                    reason = '%s-%s' % (x.group(3) if x.group(3) in REFUSAL_READERS else '?',
                                        x.group(4) if x.group(4) in REFUSAL_PROBLEMS else '?')
                else:
                    reason = 'no-reader'
                tag = (x or y).group(1)
                kind = c8.get(tag, ('-', '-'))[0]
                if x and x.group(2):
                    if inside(t):
                        r['refused_ahead'].append((t, kind, reason))
                elif tag not in refused_tags:
                    refused_tags.add(tag)
                    refusal = 'refused'
                    if inside(t):
                        r['refusals'].append((t, kind, reason))
                continue
            x = MARGIN.match(own)
            if x:
                word = x.group(2) if x.group(2) in MARGIN_WORDS else '?'
                found = {'t': t, 'word': word,
                         'rate': None if x.group(3) == '?' else float(x.group(3)),
                         'wait': float(x.group(7))}
                if x.group(8) == 'resume':
                    resume_margin = found
                elif x.group(8) in MARGIN_KINDS:
                    margin = found
                continue
            x = re.match(r'^item (%s) seek to [0-9.?]+$' % TAG, own)
            if x:
                if state != 'paused':
                    seek = {'t': t, 'own': True, 'tag': x.group(1), 'requests': 0, 'reopen': False}
                continue
            x = re.match(r'^item (%s) fetch #\d+ start\b' % TAG, own)
            if x:
                if seek and seek['own'] and seek['tag'] == x.group(1):
                    seek['requests'] += 1
                continue
            if re.match(r'^item %s stalled at sample \d+$' % TAG, own):
                if inside(t):
                    r['stalls'].append((t, 'own'))
                continue
            x = re.match(r'^item %s resumed at sample \d+ after ([0-9.]+) s$' % TAG, own)
            if x:
                if inside(t):
                    r['resumes'].append((t, float(x.group(1))))
                    if resume_margin:
                        r['resume_margins'].append((t, resume_margin['word'], resume_margin['rate'], resume_margin['wait']))
                resume_margin = None
                continue
            if re.match(r'^item %s joined (?:at tick |after %s, though replaced$)' % (TAG, TAG), own):
                if inside(t):
                    r['joins'].append(t)
                continue
            if re.match(r'^item %s failed(?: ahead)?: ' % TAG, own):
                if inside(t):
                    r['engine_failures'].append(t)
                continue
            x = re.match(r'^clock believed after (\d+) ms', own)
            if x:
                if inside(t):
                    r['clock'].append((t, int(x.group(1))))
                continue
            word = None
            if own == 'rebuild':
                word = 'rebuild'
            elif 'renderer lost' in own:
                word = 'renderer-lost'
            elif re.search(r'\bclock (?:still )?stuck at\b', own):
                word = 'clock-stuck'
            elif own.startswith('recover: nothing plays'):
                word = 'recover-nothing-plays'
            elif own.startswith('recovered song'):
                word = 'recovered'
            if word and inside(t):
                r['recoveries'].append((t, word))
            continue

        if body.startswith(AUTOPLAY):
            if inside(t):
                parse_autoplay(body, r['autoplay'])
            continue

        if body == 'app launched':
            address, load, seek, state = '?', None, None, '?'
            refusal, margin, resume_margin = None, None, None
            if inside(t):
                r['launches'].append(t)
            continue
        x = re.match(r'^address (\w+) in \d+ ms', body)
        if x:
            address = ADDRESS_WORDS.get(x.group(1), '?') if x.group(1) != 'failed' else address
            continue
        if re.match(r'^load at [0-9.?]+', body):
            load, seek = (t, None), None
            continue
        x = re.match(r'^open (%s) ' % TAG, body)
        if x:
            if refusal == 'retry' and re.match(r'^open %s transcode\b' % TAG, body):
                r['converted_after_refusal'] += 1
            refusal = None
            if load:
                load = (load[0], x.group(1))
            elif seek and not seek['own']:
                # a converted song can't seek in place: the coordinator opens it again
                seek['reopen'], seek['tag'] = True, x.group(1)
            continue
        x = re.match(r'^fallback (\w+) chosen \(connection\), try (\d+), network failures \d+$', body)
        if x:
            if inside(t):
                r['fallbacks_chosen'].append((t, x.group(1) if x.group(1) in QUALITIES else '?', int(x.group(2))))
            continue
        x = re.match(r'^fallback (\w+) plays %s$' % TAG, body)
        if x:
            if inside(t):
                r['fallbacks_played'].append((t, x.group(1) if x.group(1) in QUALITIES else '?'))
            continue
        x = re.match(r'^fallback (\w+) gave up \((\w+)\), try (\d+)$', body)
        if x:
            if inside(t):
                r['fallbacks_gave_up'].append((t, x.group(2) if x.group(2) in FAILURES else '?', int(x.group(3))))
            continue
        x = re.match(r'^fallback (\w+) ended \(local\)$', body)
        if x:
            if inside(t):
                r['fallbacks_ended'].append((t, x.group(1) if x.group(1) in QUALITIES else '?'))
            continue
        x = re.match(r'^item (%s) engine (own|queue)(?: \(([a-z ]+)\))?$' % TAG, body)
        if x:
            word = x.group(2)
            if word == 'queue':
                word += '/' + QUEUE_REASONS.get(x.group(3), '?') if x.group(3) else ''
            engine[x.group(1)] = word
            continue
        x = re.match(r'^item (%s) (?:follows on engine|opened alone on engine) (own|queue)\b' % TAG, body)
        if x:
            engine.setdefault(x.group(1), x.group(2))
            continue
        if re.match(r'^seek [0-9.?]+ -> [0-9.?]+$', body):
            if seek is None and state != 'paused':
                seek = {'t': t, 'own': False, 'tag': None, 'requests': 0, 'reopen': False}
            continue
        x = re.match(r'^failure (\S+) at ', body)
        if x:
            if inside(t):
                r['failures'].append((t, x.group(1) if x.group(1) in FAILURES else '?'))
            if 'decision giveUp' in body:
                load, seek = None, None
            if refusal == 'refused' and x.group(1) == 'unsupportedFormat' and 'forceTranscode: true' in body:
                refusal = 'retry'
            else:
                refusal = None
            continue
        x = re.match(r'^item %s stalled at [0-9.?]+$' % TAG, body)
        if x:
            if inside(t):
                r['stalls'].append((t, 'queue'))
            continue
        x = re.match(r'^player (playing|paused|waiting) at ', body)
        if x:
            state = x.group(1)
            if state == 'paused':
                seek = None
        if x and state == 'playing':
            # The margin line of this start (written after its load or seek began), once.
            began = load[0] if load else (seek['t'] if seek else None)
            given = margin if margin and began is not None and margin['t'] >= began else None
            margin = None
            words = {'margin': given['word'] if given else '-', 'rate': given['rate'] if given else None,
                     'wait': given['wait'] if given else None, 'played': t}
            if load:
                eng, kind, container = describe(load[1])
                if inside(load[0]):
                    r['starts'].append(dict({'t': load[0], 'sec': (t - load[0]).total_seconds(),
                                             'address': address, 'engine': eng, 'kind': kind,
                                             'container': container}, **words))
                load = None
            if seek:
                if seek['own']:
                    eng, kind, container = describe(seek['tag'])
                    arrived, requests = seek['requests'] == 0, seek['requests']
                elif seek['reopen']:
                    eng, kind, container = describe(seek['tag'])
                    arrived, requests = None, None
                else:
                    eng, kind, container, arrived, requests = 'queue', '-', '-', None, None
                if inside(seek['t']):
                    r['scrubs'].append(dict({'t': seek['t'], 'sec': (t - seek['t']).total_seconds(),
                                             'arrived': arrived, 'requests': requests, 'reopen': seek['reopen'],
                                             'address': address, 'engine': eng, 'kind': kind,
                                             'container': container}, **words))
                seek = None
    # A stall of the own engine soon after a start's or a scrub's first sound (the slow-link pass line).
    own_stalls = [st for st, w in r['stalls'] if w == 'own']
    for item in r['starts'] + r['scrubs']:
        played = item['played']
        item['stall_soon'] = any(played <= st and (st - played).total_seconds() <= STALL_WINDOW for st in own_stalls)
    return r


def summary_row(label, values, unit):
    if not values:
        return None
    return '%-34s %4d %9.2f %9.2f %9.2f %s' % (label, len(values), statistics.median(values),
                                                min(values), max(values), unit)


def groups(items, key):
    out = {}
    for item in items:
        out.setdefault(item[key], []).append(item['sec'])
    return out


def autoplay_row(label, values, unit):
    if not values:
        return '%-34s %4d' % (label, 0)
    return '%-34s %4d %9.2f %9.2f %s' % (label, len(values), statistics.median(values), max(values), unit)


def word_counts(words, order):
    """'; word n' for each known word seen, in `order`, then the other words together as 'other n'."""
    out = ''.join('; %s %d' % (w, words.count(w)) for w in order if w in words)
    other = sum(1 for w in words if w not in order)
    return out + ('; other %d' % other if other else '')


def render_autoplay(a):
    """The Autoplay block's lines: counts, medians and maxima of the numbers; never any text of the log.
    No lines at all (none inside the window) gives no block."""
    asks, adds, nones = a['asks'], a['adds'], a['nones']
    if not (asks or adds or nones or a['drops'] or a['waits'] or a['late'] or a['ends'] or a['unread']):
        return []
    servers = [x[3] for x in adds] + [x[2] for x in nones]
    batches = [(x[3], x[4], x[5]) for x in adds] + [(x[2], x[3], x[4]) for x in nones]
    ms = lambda word: [float(t) for w, _, t in batches if w == word and t is not None]
    answered = [float(c) for w, c, _ in batches if w == 'answered' and c is not None]
    out = ['autoplay',
           '%-34s %4s %9s %9s' % ('class', 'n', 'median', 'max'),
           autoplay_row('ask: songs left', [float(n) for n, _ in asks], 'songs'),
           autoplay_row('add: songs added', [float(x[0]) for x in adds], 'songs'),
           autoplay_row('add: refill time', [float(x[2]) for x in adds], 'ms'),
           autoplay_row('server answered: songs', answered, 'songs'),
           autoplay_row('server answered: time', ms('answered'), 'ms'),
           autoplay_row('server timedOut: time', ms('timedOut'), 'ms'),
           autoplay_row('server failed: time', ms('failed'), 'ms'),
           autoplay_row('late start', [float(v) for v in a['late']], 'ms'),
           'asks %d; offline %d' % (len(asks), sum(1 for _, off in asks if off)),
           'batches added %d; songs added %d, offered %d' % (len(adds), sum(x[0] for x in adds),
                                                              sum(x[1] for x in adds)),
           'nones %d' % len(nones),
           'server %s' % '; '.join('%s %d' % (w, servers.count(w)) for w in AUTOPLAY_SERVERS)
           + ('; other %d' % servers.count('?') if '?' in servers else ''),
           'drops %d%s' % (len(a['drops']), word_counts(a['drops'], AUTOPLAY_DROPS)),
           'waits started %d; late starts %d' % (a['waits'], len(a['late'])),
           'wait ended %d%s' % (len(a['ends']), word_counts(a['ends'], AUTOPLAY_ENDS)),
           'asks without an add, none or drop after them %d' % max(
               0, len(asks) - len(adds) - len(nones) - len(a['drops']))]
    if a['unread']:
        out.append('lines not read %d' % a['unread'])
    return out


def render(r, events=False, since=None, until=None):
    out = []
    window = 'window %s to %s (UTC)' % (since.strftime('%Y-%m-%dT%H:%M:%S') if since else 'start',
                                        until.strftime('%Y-%m-%dT%H:%M:%S') if until else 'end')
    out.append('pass lines, ' + window)
    out.append('%-34s %4s %9s %9s %9s' % ('class', 'n', 'median', 'min', 'max'))

    scrubs = r['scrubs']
    classes = [
        ('start', r['starts']),
        ('scrub new part (own)', [s for s in scrubs if s['arrived'] is False]),
        ('scrub arrived (own)', [s for s in scrubs if s['arrived'] is True]),
        ('scrub reopen (converted)', [s for s in scrubs if s['reopen']]),
        ('scrub (queue engine)', [s for s in scrubs if s['arrived'] is None and not s['reopen']]),
    ]
    for name, items in classes:
        row = summary_row(name, [i['sec'] for i in items], 's')
        out.append(row if row else '%-34s %4d' % (name, 0))
        if not items:
            continue
        for field, label in (('address', 'address'), ('kind', 'kind'), ('container', 'container'),
                             ('engine', 'engine'), ('margin', 'margin')):
            for word, values in sorted(groups(items, field).items()):
                out.append(summary_row('  %s %s' % (label, word), values, 's'))
    row = summary_row('resume after stall', [v for _, v in r['resumes']], 's')
    out.append(row if row else '%-34s %4d' % ('resume after stall', 0))
    row = summary_row('clock believed', [float(v) for _, v in r['clock']], 'ms')
    out.append(row if row else '%-34s %4d' % ('clock believed', 0))
    begun = r['starts'] + scrubs
    for name, values in (
            ('margin wait (start, scrub)', [i['wait'] for i in begun if i['wait'] is not None]),
            ('margin wait (resume)', [w for _, _, _, w in r['resume_margins']]),
            ('rate / song rate (start, scrub)', [i['rate'] for i in begun if i['rate'] is not None]),
            ('rate / song rate (resume)', [v for _, _, v, _ in r['resume_margins'] if v is not None])):
        unit = 'x' if name.startswith('rate') else 's'
        row = summary_row(name, values, unit)
        out.append(row if row else '%-34s %4d' % (name, 0))

    out.append('')
    out.append('joins %d' % len(r['joins']))
    own_stalls = sum(1 for _, w in r['stalls'] if w == 'own')
    out.append('stalls %d (own engine %d, queue engine %d); resumes %d, longest %s' % (
        len(r['stalls']), own_stalls, len(r['stalls']) - own_stalls, len(r['resumes']),
        ('%.2f s' % max(v for _, v in r['resumes'])) if r['resumes'] else '-'))
    kinds = {}
    for _, w in r['failures']:
        kinds[w] = kinds.get(w, 0) + 1
    out.append('engine failures %d' % len(r['engine_failures']))
    out.append('failures %d%s' % (len(r['failures']),
                                  ''.join('; %s %d' % (w, n) for w, n in sorted(kinds.items()))))
    words = {}
    for _, w in r['recoveries']:
        words[w] = words.get(w, 0) + 1
    out.append('recoveries %d%s' % (len(r['recoveries']),
                                    ''.join('; %s %d' % (w, n) for w, n in sorted(words.items()))))
    new = [s for s in scrubs if s['arrived'] is False]
    out.append('scrubs into a part not yet arrived: %d, new requests %d' % (len(new), sum(s['requests'] for s in new)))

    def margin_counts(words):
        counts = {}
        for w in words:
            counts[w] = counts.get(w, 0) + 1
        order = MARGIN_WORDS + ['?']
        return ''.join('; %s %d' % (w, counts[w]) for w in order if w in counts)
    marked = [i for i in begun if i['margin'] != '-']
    out.append('margins %d (starts and scrubs)%s; resumes %d%s' % (
        len(marked), margin_counts(i['margin'] for i in marked),
        len(r['resume_margins']), margin_counts(w for _, w, _, _ in r['resume_margins'])))
    by = {}
    for i in begun:
        total, soon = by.get(i['margin'], (0, 0))
        by[i['margin']] = (total + 1, soon + (1 if i['stall_soon'] else 0))
    out.append('stalls within %d s of a start or scrub: %d of %d%s' % (
        STALL_WINDOW, sum(1 for i in begun if i['stall_soon']), len(begun),
        ''.join('; margin %s %d of %d' % (w, by[w][1], by[w][0]) for w in MARGIN_WORDS + ['?', '-'] if w in by)))
    codecs = {}
    for _, kind, codec in r['opened']:
        codecs[(kind, codec)] = codecs.get((kind, codec), 0) + 1
    out.append('opened %d%s' % (len(r['opened']),
                                ''.join('; %s %s %d' % (k, c, n) for (k, c), n in sorted(codecs.items()))))
    reasons = {}
    for _, kind, reason in r['refusals']:
        reasons[(kind, reason)] = reasons.get((kind, reason), 0) + 1
    out.append('unsupported-format refusals %d%s; converted after %d; refused ahead %d' % (
        len(r['refusals']), ''.join('; %s %s %d' % (k, w, n) for (k, w), n in sorted(reasons.items())),
        r['converted_after_refusal'], len(r['refused_ahead'])))
    out.append('connection fallbacks: chosen %d, played %d, gave up %d, ended by a download %d' % (
        len(r['fallbacks_chosen']), len(r['fallbacks_played']), len(r['fallbacks_gave_up']), len(r['fallbacks_ended'])))
    out.append('launches %d%s' % (len(r['launches']),
                                  (': ' + ', '.join(t.strftime('%H:%M:%S') for t in r['launches'])) if r['launches'] else ''))

    block = render_autoplay(r['autoplay'])
    if block:   # an export with no autoplay line prints exactly what it printed before Phase 38
        out.append('')
        out.extend(block)

    if events:
        rows = []
        def margin_text(i):
            if i['margin'] == '-':
                return ' stall-soon=%s' % ('yes' if i['stall_soon'] else 'no')
            return ' margin=%s rate=%s wait=%.2f stall-soon=%s' % (
                i['margin'], '%.2f' % i['rate'] if i['rate'] is not None else '?', i['wait'],
                'yes' if i['stall_soon'] else 'no')
        for i in r['starts']:
            rows.append((i['t'], 'start %.2f s address=%s engine=%s kind=%s container=%s%s' % (
                i['sec'], i['address'], i['engine'], i['kind'], i['container'], margin_text(i))))
        for i in scrubs:
            if i['reopen']:
                split = 'split=reopen'
            elif i['arrived'] is None:
                split = 'split=unknown'
            else:
                split = 'new-part=%s requests=%d' % ('no' if i['arrived'] else 'yes', i['requests'])
            rows.append((i['t'], 'scrub %.2f s %s address=%s engine=%s kind=%s container=%s%s' % (
                i['sec'], split, i['address'], i['engine'], i['kind'], i['container'], margin_text(i))))
        rows += [(t, 'join') for t in r['joins']]
        rows += [(t, 'stall engine=%s' % w) for t, w in r['stalls']]
        rows += [(t, 'resume %.2f s' % v) for t, v in r['resumes']]
        rows += [(t, 'resume-margin %s rate=%s wait=%.2f' % (w, '%.2f' % v if v is not None else '?', wait))
                 for t, w, v, wait in r['resume_margins']]
        rows += [(t, 'failure %s' % w) for t, w in r['failures']]
        rows += [(t, 'engine-failure') for t in r['engine_failures']]
        rows += [(t, 'recovery %s' % w) for t, w in r['recoveries']]
        rows += [(t, 'clock-believed %d ms' % v) for t, v in r['clock']]
        rows += [(t, 'launch') for t in r['launches']]
        rows += [(t, 'opened kind=%s codec=%s' % (k, c)) for t, k, c in r['opened']]
        rows += [(t, 'refusal kind=%s reason=%s' % (k, w)) for t, k, w in r['refusals']]
        rows += [(t, 'refusal-ahead kind=%s reason=%s' % (k, w)) for t, k, w in r['refused_ahead']]
        rows += [(t, 'fallback-chosen quality=%s try=%d' % (q, n)) for t, q, n in r['fallbacks_chosen']]
        rows += [(t, 'fallback-played quality=%s' % q) for t, q in r['fallbacks_played']]
        rows += [(t, 'fallback-gave-up failure=%s try=%d' % (w, n)) for t, w, n in r['fallbacks_gave_up']]
        rows += [(t, 'fallback-ended quality=%s reason=local' % q) for t, q in r['fallbacks_ended']]
        rows.sort(key=lambda row: row[0])
        out.append('')
        out.append('events (UTC; a start or scrub is at its beginning)')
        for t, text in rows:
            out.append('%s.%03d %s' % (t.strftime('%H:%M:%S'), t.microsecond // 1000, text))
    return '\n'.join(out)


def main(argv):
    try:   # a terminal that cannot show a note's characters gets "?" for them, not a traceback
        sys.stdout.reconfigure(errors='replace')
    except (AttributeError, ValueError):
        pass
    args = list(argv)
    since = until = None
    events = False
    notes = False
    path = None
    try:
        while args:
            a = args.pop(0)
            if a == '--events':
                events = True
            elif a == '--notes':
                notes = True
            elif a == '--from':
                since = parse_time(args.pop(0))
            elif a == '--to':
                until = parse_time(args.pop(0))
            elif path is None and not a.startswith('--'):
                path = a
            else:
                raise ValueError(a)
    except (ValueError, IndexError):
        print('usage: pass_lines.py <export> [--from 2026-11-21T17:06:57] [--to ...] [--events] [--notes]')
        return 2
    if path is None:
        print('usage: pass_lines.py <export> [--from 2026-11-21T17:06:57] [--to ...] [--events] [--notes]')
        return 2
    try:
        # newline='': only CRLF is a line end of the checklist section; a lone CR stays a character of its row
        with open(path, encoding='utf-8', errors='replace', newline='') as handle:
            text = handle.read().replace('\r\n', '\n')
    except OSError:
        print('cannot read the export')
        return 2
    section = checklist_section(text)
    if section:
        print('\n'.join(render_checklist(parse_checklist(section), notes)))
        print()
    print(render(analyze(playback_section(text), since, until), events, since, until))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
