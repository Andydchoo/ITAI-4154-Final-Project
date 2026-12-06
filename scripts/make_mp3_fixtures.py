#!/usr/bin/env python3
"""Makes the generated MP3 and ADTS AAC test files of the playback engine's Apple-parser reader
(Phase 35, increment 5).

Run:  python3 -I scripts/make_mp3_fixtures.py
Needs `lame` (Homebrew; the committed files were made with LAME 4.0, and another version may give
other bytes) and Apple's `afconvert` and `afinfo` (macOS). The files are committed, so this is only
run again when the files have to change.

The signal is generated here, never taken from music: two sweeps and a low tone, 16 bit, stereo,
44.1 kHz, and in the VBR file a burst of pseudo-random noise (a fixed whole-number sequence) from
3 to 5 s, so that its frames' sizes vary.
  t = n / 44100
  left  = round(11000 sin(2 pi (150 t + 180 t^2)))
  right = round(8000 sin(2 pi (900 t - 40 t^2)) + 2000 sin(2 pi 97 t))
  burst (VBR only, 3 s <= t < 5 s): both channels + ((lcg >> 16) mod 12001) - 6000

The tests compare every decoded sample with Apple's own read of the same file (`AVAudioFile`), so
the signal's exact values don't matter there.

  mp3-lame-cbr.mp3    366,000 samples, `lame -b 128`: LAME 4.0's Info tag. Apple's count of
      its frames is one too many (it counts them from the bytes: 320 for the tag's 319), so
      `AVAudioFile.length` says 367,152; the tag's total is the 366,000 given to the encoder.
  mp3-lame-vbr.mp3    441,000 samples (10 s), `lame -V 2`: a Xing tag with its TOC.
  mp3-notag.mp3       132,300 samples (3 s), `lame -b 128 -t`: no Xing/Info frame, no gapless
      information: every frame's 1152 samples play.
  adts-lc.aac         176,400 samples (4 s), `afconvert -f adts -d aac -b 96000`: AAC-LC; its
      first packet (6 bytes) decodes to nothing, and ADTS carries no gapless information.
  adts-he.aac         176,400 samples (4 s), `afconvert -f adts -d aach -b 48000`: HE-AAC, the
      base layer at 22,050 Hz, decoded at 44,100.
  adts-hev2.aac       264,600 samples (6 s), `afconvert -f adts -d aacp -b 32000`: HE-AAC v2, a
      mono base layer at 22,050 Hz with parametric stereo, decoded as stereo at 44,100; its
      decoder needs up to 44 packets before a seek's target to be exact (measured).
  adts-ff.aac         176,400 samples (4 s, with noise bursts), `ffmpeg -c:a aac -b:a 128k -f adts`:
      AAC-LC from ffmpeg's own encoder, what the server's converted song (`stream.aac`) is made
      with (Phase 35, increment 6): 1,024 samples of encoder priming at its front that ADTS can't
      mark, noise substitution (a decoder that was reset gives other noise than a new one).

Beside each file a `.json` lists what the files' own headers say: the encoder's delay and padding
and its frame count (MP3's LAME tag), the frames counted by their headers, where the first audio
frame starts, the playable samples expected (the reader's rule: the tag's frames x 1152 - delay -
padding; with no tag every frame's samples), and Apple's count of valid frames as `afinfo` says it.

`--out DIR` writes the files into DIR instead of the package's Fixtures folder.
"""
import json, math, os, re, struct, subprocess, sys, tempfile, wave

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TARGET = os.path.join(REPO, "Packages/JellyfinMusicCore/Tests/JellyfinMusicCoreTests/Fixtures")
RATE = 44100

# name, kind, samples, burst, encoder command (with IN and OUT)
FILES = [
    ("mp3-lame-cbr", "mp3", 366000, False, ["lame", "--quiet", "-b", "128", "IN", "OUT"]),
    ("mp3-lame-vbr", "mp3", 441000, True, ["lame", "--quiet", "-V", "2", "IN", "OUT"]),
    ("mp3-notag", "mp3", 132300, False, ["lame", "--quiet", "-b", "128", "-t", "IN", "OUT"]),
    ("adts-lc", "adts", 176400, False, ["afconvert", "-f", "adts", "-d", "aac", "-b", "96000", "IN", "OUT"]),
    ("adts-he", "adts", 176400, False, ["afconvert", "-f", "adts", "-d", "aach", "-b", "48000", "IN", "OUT"]),
    ("adts-hev2", "adts", 264600, False, ["afconvert", "-f", "adts", "-d", "aacp", "-b", "32000", "IN", "OUT"]),
    ("adts-ff", "adts", 176400, True, ["ffmpeg", "-v", "error", "-y", "-i", "IN", "-c:a", "aac", "-b:a", "128k", "-f", "adts", "OUT"]),
]


def signal(n, burst, state):
    t = n / RATE
    left = round(11000 * math.sin(2 * math.pi * (150 * t + 180 * t * t)))
    right = round(8000 * math.sin(2 * math.pi * (900 * t - 40 * t * t)) + 2000 * math.sin(2 * math.pi * 97 * t))
    if burst and 3 * RATE <= n < 5 * RATE:
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF
        noise = ((state >> 16) % 12001) - 6000
        left, right = left + noise, right + noise
    return max(-32768, min(32767, left)), max(-32768, min(32767, right)), state


def write_wav(path, total, burst):
    frames = bytearray()
    state = 77003
    for n in range(total):
        left, right, state = signal(n, burst, state)
        frames += struct.pack("<hh", left, right)
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(bytes(frames))


MPEG1_KBPS = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]


def mp3_frames(blob):
    """The first frame's offset, the LAME tag (frames, delay, padding) or None, and the audio
    frames counted by their headers after the Xing/Info frame (MPEG-1 Layer III only here)."""
    at = 0
    if blob[:3] == b"ID3":
        size = (blob[6] << 21) | (blob[7] << 14) | (blob[8] << 7) | blob[9]
        at = 10 + size
    while not (blob[at] == 0xFF and blob[at + 1] & 0xE6 == 0xE2):
        at += 1
    first = at
    tag = None
    side = 17 if (blob[at + 3] >> 6) == 3 else 32
    name = blob[at + 4 + side:at + 8 + side]
    offsets = []
    assert (blob[at + 1] >> 3) & 3 == 3 and (blob[at + 2] >> 2) & 3 == 0, "MPEG-1 at 44.1 kHz only here"
    while at + 4 <= len(blob) and blob[at] == 0xFF and blob[at + 1] & 0xE6 == 0xE2:
        kbps = MPEG1_KBPS[blob[at + 2] >> 4]
        length = 144000 * kbps // RATE + ((blob[at + 2] >> 1) & 1)
        offsets.append(at)
        at += length
    if name in (b"Xing", b"Info"):
        x = first + 4 + side
        flags = struct.unpack(">I", blob[x + 4:x + 8])[0]
        p = x + 8
        frames = None
        if flags & 1:
            frames = struct.unpack(">I", blob[p:p + 4])[0]
            p += 4
        if flags & 2:
            p += 4
        if flags & 4:
            p += 100
        if flags & 8:
            p += 4
        delay = (blob[p + 21] << 4) | (blob[p + 22] >> 4)
        padding = ((blob[p + 22] & 0x0F) << 8) | blob[p + 23]
        tag = {"tag": name.decode(), "frames": frames, "delay": delay, "padding": padding}
        offsets = offsets[1:]
    return offsets, tag


def adts_frames(blob):
    at, offsets = 0, []
    while at + 7 <= len(blob) and blob[at] == 0xFF and blob[at + 1] & 0xF6 == 0xF0:
        offsets.append(at)
        at += ((blob[at + 3] & 3) << 11) | (blob[at + 4] << 3) | (blob[at + 5] >> 5)
    assert at == len(blob), "ADTS frames don't reach the end"
    return offsets


def apple_valid_frames(path):
    text = subprocess.run(["afinfo", path], check=True, capture_output=True, text=True).stdout
    found = re.search(r"audio (\d+) valid frames", text)
    return int(found.group(1)) if found else None


def main():
    target = TARGET
    if "--out" in sys.argv:
        target = os.path.abspath(sys.argv[sys.argv.index("--out") + 1])
    os.makedirs(target, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        for name, kind, total, burst, command in FILES:
            source = os.path.join(work, name + ".wav")
            write_wav(source, total, burst)
            extension = ".mp3" if kind == "mp3" else ".aac"
            out = os.path.join(target, name + extension)
            subprocess.run([source if part == "IN" else out if part == "OUT" else part for part in command], check=True)
            blob = open(out, "rb").read()
            listing = {"kind": kind, "sampleRate": RATE, "channels": 2, "sourceSamples": total, "fileLength": len(blob)}
            if kind == "mp3":
                offsets, tag = mp3_frames(blob)
                listing["audioStart"] = offsets[0]
                listing["frames"] = len(offsets)
                if tag and tag["frames"] is not None:
                    assert tag["frames"] == len(offsets), (name, tag, len(offsets))
                    listing["tag"] = tag["tag"]
                    listing["delay"] = tag["delay"]
                    listing["padding"] = tag["padding"]
                    listing["priming"] = tag["delay"]
                    listing["totalSamples"] = tag["frames"] * 1152 - tag["delay"] - tag["padding"]
                    assert listing["totalSamples"] == total, (name, listing)
                else:
                    listing["priming"] = 0
                    listing["totalSamples"] = len(offsets) * 1152
            else:
                offsets = adts_frames(blob)
                listing["audioStart"] = offsets[0]
                listing["frames"] = len(offsets)
                listing["priming"] = 0
                listing["totalSamples"] = len(offsets) * (2048 if "-he" in name else 1024)
            listing["appleValidFrames"] = apple_valid_frames(out)
            with open(os.path.join(target, name + ".json"), "w") as handle:
                json.dump(listing, handle, indent=2, sort_keys=True)
                handle.write("\n")
            print(f"{name}{extension}: {len(blob)} bytes, {listing['frames']} frames, total {listing['totalSamples']}, "
                  f"Apple's valid frames {listing['appleValidFrames']}")


if __name__ == "__main__":
    main()
