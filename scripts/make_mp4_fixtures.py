#!/usr/bin/env python3
"""Makes the generated MP4-family and CAF test files of the playback engine's Apple-parser reader
(Phase 35, increment 5b): M4A, M4B, MP4 and MOV with AAC or Apple Lossless, CAF with AAC or
Apple Lossless.

Run:  python3 -I scripts/make_mp4_fixtures.py
Needs `ffmpeg` (Homebrew; the committed files were made with ffmpeg 9.0.2) and Apple's
`afconvert` and `afinfo` (macOS). The files are committed, so this is only run again when the files
have to change. The signal is the one of `scripts/make_mp3_fixtures.py` (two sweeps and a low
tone, generated, never music); the 24-bit one is the same signal times 256 plus a small
whole-number pattern in the low 8 bits.

  m4a-af-aac.m4a        3 s, `afconvert -f m4af -d aac`: AAC-LC, `moov` first, priming 2112
  m4a-ff-aac-end.m4a    3 s, `ffmpeg -c:a aac`: `moov` after `mdat`, priming 1024 (its edit list)
  m4a-ff-aac-fast.m4a   the same with `-movflags +faststart` (`moov` first)
  m4a-af-he.m4a         3 s, `afconvert -d aach`: HE-AAC, decoded at twice the base layer's rate
  m4a-af-hev2.m4a       6 s, `afconvert -d aacp`: HE-AAC v2 (a mono base layer with parametric stereo)
  m4a-af-alac16.m4a     1 s, `afconvert -d alac`: Apple Lossless, 16 bit (a packet table)
  m4a-af-alac24.m4a     1 s, the same from 24-bit samples
  m4a-ff-alac.m4a       1 s, `ffmpeg -c:a alac`: no packet table (its total from `stts`), `moov` last
  m4a-ff-two-tracks.m4a 1 s, `ffmpeg -c:a aac` with two sound tracks, the signal and then silence, their
                        packets in turn in `mdat` (the first track's are not next to each other)
  m4b-ff-chapters.m4b   3 s, `ffmpeg -c:a aac` with two chapters (a chapter text track), faststart
  mp4-ff-aac.mp4        3 s, `ffmpeg -c:a aac -f mp4`, `moov` last
  mov-ff-aac.mov        3 s, `ffmpeg -c:a aac -f mov`, `moov` last: QuickTime, the same packets as
                        m4a-ff-aac-end.m4a (same encoder, settings and samples)
  mp4-ff-video.mp4      1 s, `ffmpeg -c:a aac` with a picture track before the sound track (two frames
                        of 32 x 32, `-c:v mpeg4`, a generated test pattern), `moov` last
  mov-ff-video.mov      the same as QuickTime (`-f mov`)
  m4a-ff-aac-51.m4a     1 s, `ffmpeg -ac 6 -c:a aac`: six channels (5.1), which the reader plays since Phase 36
  caf-af-aac.caf        3 s, `afconvert -f caff -d aac`
  caf-af-alac.caf       1 s, `afconvert -f caff -d alac`
  caf-ff-alac.caf       1 s, `ffmpeg -c:a alac`: the packet table (`pakt`) after the audio, the format's
                        flags 0 (the source's bit depth only in the magic cookie)

Beside each file a `.json` lists its sample rate, channels, the samples given to the encoder,
the top-level boxes (MP4) and whether `moov` comes after `mdat`, and Apple's own count
(`afinfo`'s valid frames and priming) where `afinfo` reads the file.

`--out DIR` writes the files into DIR instead of the package's Fixtures folder. `afconvert`'s
M4A files hold their writing time, so a new run's differ from the committed ones in those bytes.
"""
import json, os, re, struct, subprocess, sys, tempfile, wave

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SCRIPTS)
import make_mp3_fixtures as mp3  # noqa: E402  (the same signal)

TARGET = mp3.TARGET
RATE = mp3.RATE
AF_AAC = ["afconvert", "-f", "m4af", "-d", "aac", "-b", "96000", "IN", "OUT"]
FF = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", "IN"]
# A picture track (a generated test pattern, two frames) and the sound.
FF_VIDEO = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc=s=32x32:r=2:d=1", "-i", "IN",
            "-c:v", "mpeg4", "-q:v", "20", "-c:a", "aac", "-b:a", "96k", "-shortest"]

# name, extension, samples, bits, command
FILES = [
    ("m4a-af-aac", "m4a", 132300, 16, AF_AAC),
    ("m4a-ff-aac-end", "m4a", 132300, 16, FF + ["-c:a", "aac", "-b:a", "96k", "OUT"]),
    ("m4a-ff-aac-fast", "m4a", 132300, 16, FF + ["-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", "OUT"]),
    ("m4a-af-he", "m4a", 132300, 16, ["afconvert", "-f", "m4af", "-d", "aach", "-b", "48000", "IN", "OUT"]),
    ("m4a-af-hev2", "m4a", 264600, 16, ["afconvert", "-f", "m4af", "-d", "aacp", "-b", "32000", "IN", "OUT"]),
    ("m4a-af-alac16", "m4a", 44100, 16, ["afconvert", "-f", "m4af", "-d", "alac", "IN", "OUT"]),
    ("m4a-af-alac24", "m4a", 44100, 24, ["afconvert", "-f", "m4af", "-d", "alac", "IN", "OUT"]),
    ("m4a-ff-alac", "m4a", 44100, 16, FF + ["-c:a", "alac", "OUT"]),
    ("m4a-ff-two-tracks", "m4a", 44100, 16, FF + ["-i", "SILENCE", "-map", "0:a", "-map", "1:a", "-c:a", "aac", "-b:a", "96k", "OUT"]),
    ("m4b-ff-chapters", "m4b", 132300, 16, None),
    ("mp4-ff-aac", "mp4", 132300, 16, FF + ["-c:a", "aac", "-b:a", "96k", "-f", "mp4", "OUT"]),
    ("mov-ff-aac", "mov", 132300, 16, FF + ["-c:a", "aac", "-b:a", "96k", "-f", "mov", "OUT"]),
    ("mp4-ff-video", "mp4", 44100, 16, FF_VIDEO + ["-f", "mp4", "OUT"]),
    ("mov-ff-video", "mov", 44100, 16, FF_VIDEO + ["-f", "mov", "OUT"]),
    ("m4a-ff-aac-51", "m4a", 44100, 16, FF + ["-ac", "6", "-c:a", "aac", "-b:a", "96k", "OUT"]),
    ("caf-af-aac", "caf", 132300, 16, ["afconvert", "-f", "caff", "-d", "aac", "-b", "96000", "IN", "OUT"]),
    ("caf-af-alac", "caf", 44100, 16, ["afconvert", "-f", "caff", "-d", "alac", "IN", "OUT"]),
    ("caf-ff-alac", "caf", 44100, 16, FF + ["-c:a", "alac", "OUT"]),
]

CHAPTERS = ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=1500\ntitle=One\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=1500\nEND=3000\ntitle=Two\n"


def write_wav(path, total, bits):
    if bits == 16:
        mp3.write_wav(path, total, False)
        return
    frames = bytearray()
    state = 77003
    for n in range(total):
        left, right, state = mp3.signal(n, False, state)
        for value in (left * 256 + (n * 37) % 256 - 128, right * 256 + (n * 91) % 256 - 128):
            frames += struct.pack("<i", max(-(1 << 23), min((1 << 23) - 1, value)))[:3]
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(3)
        out.setframerate(RATE)
        out.writeframes(bytes(frames))


def write_silence(path, total):
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(bytes(4 * total))


def boxes(blob):
    at, out = 0, []
    while at + 8 <= len(blob):
        size, name = struct.unpack(">I4s", blob[at:at + 8])
        if size == 1:
            size = struct.unpack(">Q", blob[at + 8:at + 16])[0]
        if size == 0:
            size = len(blob) - at
        out.append((name.decode("latin1"), at, size))
        if size < 8:
            break
        at += size
    return out


def apple_info(path):
    result = subprocess.run(["afinfo", path], capture_output=True, text=True)
    if result.returncode != 0:
        return None, None
    found = re.search(r"audio (\d+) valid frames \+ (\d+) priming", result.stdout)
    return (int(found.group(1)), int(found.group(2))) if found else (None, None)


def main():
    target = TARGET
    if "--out" in sys.argv:
        target = os.path.abspath(sys.argv[sys.argv.index("--out") + 1])
    os.makedirs(target, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        for name, ext, total, bits, command in FILES:
            source = os.path.join(work, f"{name}.wav")
            write_wav(source, total, bits)
            out = os.path.join(target, f"{name}.{ext}")
            if command is None:
                chapters = os.path.join(work, "chapters.txt")
                with open(chapters, "w") as handle:
                    handle.write(CHAPTERS)
                command = FF + ["-i", chapters, "-map_metadata", "1", "-map_chapters", "1", "-c:a", "aac", "-b:a", "96k",
                                "-movflags", "+faststart", "-f", "mp4", "OUT"]
            silence = os.path.join(work, "silence.wav")
            if "SILENCE" in command:
                write_silence(silence, total)
            words = {"IN": source, "OUT": out, "SILENCE": silence}
            subprocess.run([words.get(part, part) for part in command], check=True)
            blob = open(out, "rb").read()
            channels = 6 if "-ac" in command else 2
            listing = {"container": ext, "sampleRate": RATE, "channels": channels, "bits": bits, "sourceSamples": total, "fileLength": len(blob)}
            if ext != "caf":
                top = boxes(blob)
                listing["boxes"] = [name for name, _, _ in top]
                names = listing["boxes"]
                listing["moovAtEnd"] = "mdat" in names and "moov" in names and names.index("moov") > names.index("mdat")
            valid, priming = apple_info(out)
            listing["appleValidFrames"] = valid
            listing["applePriming"] = priming
            with open(os.path.join(target, f"{name}.json"), "w") as handle:
                json.dump(listing, handle, indent=2, sort_keys=True)
                handle.write("\n")
            print(f"{name}.{ext}: {len(blob)} bytes, Apple valid {valid} priming {priming}, boxes {listing.get('boxes')}")


if __name__ == "__main__":
    main()
