#!/usr/bin/env python3
"""Makes the generated FLAC test files of the playback engine (Phase 33).

Run:  python3 -I scripts/make_flac_fixtures.py
Needs the reference encoder `flac` (Homebrew; the committed files were made with flac 1.4.3,
and another version may give other bytes). The files are committed, so this is only run again
when the files have to change.

The samples are whole numbers computed without floating point, so a test can compute the
expected audio itself, without a second decoder:

  hash16(n, seed) = ((((n + seed) * 2654435761) mod 2**32) >> 13) & 0xFFFF

Signal "position": every sample is a function of its position n, so a decoded sample says
where in the file it is (read both channels: the 16 bit right channel alone repeats after
65536 samples, the pair never does).
  t = n mod 200;  tri = t if t < 100 else 200 - t          (0 … 100)
  engine-16-44.flac   2 s, 44.1 kHz, 16 bit, stereo, seed 0
      left  = tri * 200 - 10000 + (hash16 >> 12) - 8
      right = (n & 0xFFFF) - 32768
  engine-16-44-long.flac   8 s, 44.1 kHz, 16 bit, stereo, seed 9000011 (the same formulas;
      the real-renderer suite's pause, seeks and slow link, Phase 35)
  engine-24-96.flac   1 s, 96 kHz, 24 bit, stereo, seed 1000003
      left  = tri * 50000 - 2500000 + (hash16 >> 10) - 32
      right = n - 2**23
  engine-16-44-small-blocks.flac   2 s, 44.1 kHz, 16 bit, stereo, seed 3000017, block size 256
      the same formulas as engine-16-44; about 345 frames, so the frame numbers past 127 are
      coded in two bytes (the others' 22 to 24 frames need one byte only)
The encoder codes these with its fixed predictors and independent channels only.

Signal "oscillators": two whole-number oscillators and a little noise, the channels nearly
equal, so that the encoder uses what real music makes it use: LPC subframes and a stereo
pair coded as a difference (the script checks that it did).
  engine-16-44-lpc.flac   2 s, 44.1 kHz, 16 bit, stereo, seed 2000003
      start: x1 = 9000, y1 = 0, x2 = 4000, y2 = 0; then for n = 0, 1, 2, …
      left  = x1 + x2 + (hash16 >> 13) - 4
      right = left + (n & 0x3F) - 32
      x1 += y1 >> 5;  y1 -= x1 >> 5;  x2 += y2 >> 3;  y2 -= x2 >> 3     (>> rounds down)

Files of small blocks, written frame by frame here (the reference encoder can't vary its block
size, nor write a STREAMINFO other than its own). Apple's FLAC converter refuses a STREAMINFO
whose smallest block is under 192 samples; these are for the decoder's way round that. Every
frame is verbatim (both channels' samples as they are, 16 bit), with its CRC-8 and CRC-16;
STREAMINFO holds the right MD5 of the samples. The script checks each with the reference
decoder (`flac --test`, and `flac -d` compared sample by sample) and compares its own frame
list with the reference `--analyze`. Signal "position", 44.1 kHz, 16 bit, stereo:
  engine-16-44-tiny-blocks    variable block sizes, mostly 16 to 191 samples, some 192 to
      1024; STREAMINFO min 16, max over 191; the last frame 1 sample; seed 4000037
  engine-16-44-min-100        variable sizes from 100 to 192; STREAMINFO min 100, max 192;
      the last frame 15 samples; seed 5000011
  engine-16-44-block-128      fixed block size 128 (min = max = 128): the converter told these
      sizes as they are refuses it (its largest block is under 192 too); the last frame 16
      samples; seed 6000011
  engine-16-44-placeholder    fixed frames of 4096, but a STREAMINFO of min 16, max 65535 and
      frame sizes unknown (0), as a streaming encoder may write; seed 7000003
  engine-16-44-large-blocks   variable frames of 65535, 40000, 4096 and 100 samples: blocks
      over the 32768 the converter takes; STREAMINFO min 4096, max 65535; seed 8000009. The
      decoder refuses the first two (iOS 18.5 decodes them to nothing) and decodes the others.

Beside each file a `.json` lists what the encoder's own analysis says about it: the STREAMINFO
block, where the audio starts and every frame's offset, length, first sample and block size.
The same formulas are in the tests' `FLACFixture` (Swift), and a test there compares the
MD5 of its samples with the one the encoder wrote into STREAMINFO.

`--out DIR` writes the files into DIR instead of the two Fixtures folders (to compare them with
the committed ones first).
"""
import hashlib, json, os, re, struct, subprocess, sys, tempfile, wave

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TARGETS = [
    os.path.join(REPO, "Packages/JellyfinMusicCore/Tests/JellyfinMusicCoreTests/Fixtures"),
    os.path.join(REPO, "FinMusicTests/Fixtures"),
]
FILES = [
    # name, signal, sample rate, bits, samples, seed, extra encoder options
    ("engine-16-44", "position", 44100, 16, 88200, 0, []),
    # 8 s: the real-renderer suite's pause, seeks and slow link (Phase 35, increment 1c)
    ("engine-16-44-long", "position", 44100, 16, 352800, 9000011, []),
    ("engine-24-96", "position", 96000, 24, 96000, 1000003, []),
    ("engine-16-44-lpc", "oscillators", 44100, 16, 88200, 2000003, []),
    ("engine-16-44-small-blocks", "position", 44100, 16, 88200, 3000017, ["--blocksize=256"]),
]


def lcg_sizes(count, low, high, seed):
    """`count` block sizes from low to high (both included), from a fixed whole-number sequence."""
    state, sizes = seed, []
    for _ in range(count):
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF
        sizes.append(low + (state >> 8) % (high - low + 1))
    return sizes


def tiny_sizes():
    # Mostly 16 to 191, every ninth frame 192 to 1024, both ends present; the last frame 1.
    sizes = lcg_sizes(160, 16, 191, 4000037)
    big = lcg_sizes(20, 192, 1024, 4000039)
    for i in range(0, len(sizes), 9):
        sizes[i] = big[i // 9]
    sizes[1], sizes[2], sizes[3] = 16, 191, 192
    return sizes + [1]


def min100_sizes():
    sizes = lcg_sizes(60, 100, 192, 5000011)
    sizes[0], sizes[1] = 100, 192
    return sizes + [15]


# name, seed, blocking ("variable": headers hold sample numbers, "fixed": frame numbers), block
# sizes, STREAMINFO (min block, max block, min frame, max frame; None: from the frames)
VERBATIM = [
    ("engine-16-44-tiny-blocks", 4000037, "variable", tiny_sizes(), None),
    ("engine-16-44-min-100", 5000011, "variable", min100_sizes(), None),
    ("engine-16-44-block-128", 6000011, "fixed", [128] * 50 + [16], None),
    ("engine-16-44-placeholder", 7000003, "fixed", [4096] * 5 + [1000], (16, 65535, 0, 0)),
    ("engine-16-44-large-blocks", 8000009, "variable", [65535, 40000, 4096, 100], None),
]


def hash16(n, seed):
    return ((((n + seed) * 2654435761) & 0xFFFFFFFF) >> 13) & 0xFFFF


def sample(n, bits, seed):
    t = n % 200
    tri = t if t < 100 else 200 - t
    if bits == 16:
        return tri * 200 - 10000 + (hash16(n, seed) >> 12) - 8, (n & 0xFFFF) - 32768
    return tri * 50000 - 2500000 + (hash16(n, seed) >> 10) - 32, n - (1 << 23)


def samples(signal, bits, total, seed):
    """Every (left, right) of a file, in order."""
    if signal == "position":
        return [sample(n, bits, seed) for n in range(total)]
    assert signal == "oscillators" and bits == 16
    result = []
    x1, y1, x2, y2 = 9000, 0, 4000, 0
    for n in range(total):
        left = x1 + x2 + (hash16(n, seed) >> 13) - 4
        right = left + (n & 0x3F) - 32
        assert -32768 <= left <= 32767 and -32768 <= right <= 32767
        result.append((left, right))
        x1 += y1 >> 5
        y1 -= x1 >> 5
        x2 += y2 >> 3
        y2 -= x2 >> 3
    return result


def write_wav(path, signal, rate, bits, total, seed):
    data = bytearray()
    for left, right in samples(signal, bits, total, seed):
        if bits == 16:
            data += struct.pack("<hh", left, right)
        else:
            data += struct.pack("<i", left)[:3] + struct.pack("<i", right)[:3]
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(bits // 8)
        w.setframerate(rate)
        w.writeframes(bytes(data))


def crc8(data):
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def crc16(data):
    crc = 0
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x8005) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def coded_number(value):
    """A frame or sample number as FLAC codes it: like UTF-8, up to 36 bits."""
    if value < 0x80:
        return bytes([value])
    extra = 1
    while extra < 6 and value >= 1 << (6 * extra + 6 - extra):
        extra += 1
    lead = ((0xFF << (7 - extra)) & 0xFF) | ((value >> (6 * extra)) & (0x3F >> extra))
    return bytes([lead] + [0x80 | ((value >> (6 * (extra - 1 - i))) & 0x3F) for i in range(extra)])


BLOCK_CODES = {192: 1, 576: 2, 1152: 3, 2304: 4, 4608: 5, 256: 8, 512: 9, 1024: 10, 2048: 11, 4096: 12,
               8192: 13, 16384: 14, 32768: 15}


def verbatim_frame(index, first, size, seed, blocking):
    """One frame of 16 bit stereo at 44.1 kHz: both channels verbatim."""
    code = BLOCK_CODES.get(size, 6 if size <= 256 else 7)
    header = bytearray([0xFF, 0xF9 if blocking == "variable" else 0xF8, code << 4 | 9, 1 << 4 | 4 << 1])
    header += coded_number(first if blocking == "variable" else index)
    if code == 6:
        header.append(size - 1)
    elif code == 7:
        header += struct.pack(">H", size - 1)
    header.append(crc8(header))
    frame, pcm = bytearray(header), bytearray()
    left, right = bytearray([0x02]), bytearray([0x02])
    for n in range(first, first + size):
        l, r = sample(n, 16, seed)
        left += struct.pack(">h", l)
        right += struct.pack(">h", r)
        pcm += struct.pack("<hh", l, r)
    frame += left + right
    frame += struct.pack(">H", crc16(frame))
    return bytes(frame), bytes(pcm)


def write_verbatim(seed, blocking, sizes, stream_info):
    """The file and its frames, (offset, length, first sample, block size)."""
    frames, blobs, md5, first = [], [], hashlib.md5(), 0
    offset = 42
    for index, size in enumerate(sizes):
        frame, pcm = verbatim_frame(index, first, size, seed, blocking)
        md5.update(pcm)
        frames.append([offset, len(frame), first, size])
        blobs.append(frame)
        offset += len(frame)
        first += size
    if stream_info is None:
        # The smallest and largest block leave out the last frame, as the format says.
        body = sizes[:-1]
        lengths = [f[1] for f in frames]
        stream_info = (min(body), max(body), min(lengths), max(lengths))
    low, high, low_frame, high_frame = stream_info
    info = struct.pack(">HH", low, high) + low_frame.to_bytes(3, "big") + high_frame.to_bytes(3, "big")
    info += ((44100 << 44) | (1 << 41) | (15 << 36) | first).to_bytes(8, "big") + md5.digest()
    blob = b"fLaC" + bytes([0x80, 0, 0, 34]) + info + b"".join(blobs)
    return blob, frames, first


def check_verbatim(name, blob, frames, seed, total, work):
    """The reference decoder's view: it decodes, its MD5 check passes, every sample is the
    signal's, and its own frame list is this one."""
    flac = os.path.join(work, name + ".flac")
    wav = os.path.join(work, name + ".wav")
    with open(flac, "wb") as f:
        f.write(blob)
    subprocess.run(["flac", "--silent", "--test", flac], check=True)
    subprocess.run(["flac", "--silent", "--decode", "--force", "-o", wav, flac], check=True)
    with wave.open(wav, "rb") as w:
        assert (w.getnchannels(), w.getsampwidth(), w.getframerate()) == (2, 2, 44100)
        data = w.readframes(w.getnframes())
    expected = b"".join(struct.pack("<hh", *sample(n, 16, seed)) for n in range(total))
    assert data == expected, "the reference decoder gives other samples"
    analysed, _ = analyse(flac, work)
    assert analysed == frames, "the reference decoder sees other frames"


def analyse(flac_path, work):
    """The encoder's own list of frames, (offset, length, first sample, block size), and its text."""
    out = os.path.join(work, "analysis.txt")
    subprocess.run(["flac", "--silent", "--analyze", "--force", "-o", out, flac_path], check=True)
    frames, first = [], 0
    text = open(out).read()
    with open(out) as f:
        for line in f:
            m = re.match(r"frame=\d+\toffset=(\d+)\tbits=(\d+)\tblocksize=(\d+)\t", line)
            if m:
                offset, bits, block = int(m.group(1)), int(m.group(2)), int(m.group(3))
                assert bits % 8 == 0
                frames.append([offset, bits // 8, first, block])
                first += block
    return frames, text


def main():
    targets = TARGETS
    if "--out" in sys.argv:
        targets = [os.path.abspath(sys.argv[sys.argv.index("--out") + 1])]
    with tempfile.TemporaryDirectory() as work:
        version = subprocess.run(["flac", "--version"], check=True, capture_output=True, text=True).stdout.strip()
        for name, signal, rate, bits, total, seed, extra in FILES:
            wav = os.path.join(work, name + ".wav")
            flac = os.path.join(work, name + ".flac")
            write_wav(wav, signal, rate, bits, total, seed)
            subprocess.run(["flac", "--silent", "--force", "-5", "--padding=512", *extra, "-o", flac, wav], check=True)
            subprocess.run(["flac", "--silent", "--test", flac], check=True)
            blob = open(flac, "rb").read()
            assert blob[:4] == b"fLaC" and blob[4] & 0x7F == 0 and blob[5:8] == b"\x00\x00\x22"
            frames, analysis = analyse(flac, work)
            if signal == "oscillators":
                # What this file is for: the decoder paths that real music uses.
                assert "type=LPC" in analysis, "no LPC subframe"
                assert re.search(r"channel_assignment=(?!INDEPENDENT)", analysis), "no stereo pair coded as a difference"
            if extra:
                assert len(frames) > 128, "too few frames for two-byte frame numbers"
            assert sum(f[3] for f in frames) == total
            assert frames[-1][0] + frames[-1][1] == len(blob)
            for a, b in zip(frames, frames[1:]):
                assert a[0] + a[1] == b[0]
            listing = {
                "sampleRate": rate,
                "channels": 2,
                "bitsPerSample": bits,
                "totalSamples": total,
                "seed": seed,
                "signal": signal,
                "encoder": version,
                "fileLength": len(blob),
                "streamInfoHex": blob[8:42].hex(),
                "audioStart": frames[0][0],
                "frames": frames,
            }
            write(targets, name, blob, listing)
            print(f"{name}: {len(blob)} bytes, {len(frames)} frames, audio starts at {frames[0][0]}")
        for name, seed, blocking, sizes, stream_info in VERBATIM:
            blob, frames, total = write_verbatim(seed, blocking, sizes, stream_info)
            check_verbatim(name, blob, frames, seed, total, work)
            listing = {
                "sampleRate": 44100,
                "channels": 2,
                "bitsPerSample": 16,
                "totalSamples": total,
                "seed": seed,
                "signal": "position",
                "encoder": "verbatim frames of make_flac_fixtures.py",
                "fileLength": len(blob),
                "streamInfoHex": blob[8:42].hex(),
                "audioStart": frames[0][0],
                "frames": frames,
            }
            write(targets, name, blob, listing)
            sizes_text = f"blocks {min(sizes)} to {max(sizes)}, last {sizes[-1]}"
            print(f"{name}: {len(blob)} bytes, {len(frames)} frames, {sizes_text}, checked by the reference decoder")


def write(targets, name, blob, listing):
    for target in targets:
        os.makedirs(target, exist_ok=True)
        with open(os.path.join(target, name + ".flac"), "wb") as f:
            f.write(blob)
        with open(os.path.join(target, name + ".json"), "w") as f:
            json.dump(listing, f, separators=(",", ":"))
            f.write("\n")


if __name__ == "__main__":
    sys.exit(main())
