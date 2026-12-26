#!/usr/bin/env python3
"""Generate short, silent reference signals for Arcveil's iOS video check."""
import argparse
import json
import struct
import subprocess
from pathlib import Path

WIDTH, HEIGHT, FRAMES, FPS = 960, 540, 96, 24
# Distinct signals. PQ stops span black, near-black, paper white and specular highlights.
PATTERNS = [
    ("01-SDR-709-8bit", 8, "bt709", "bt709", "bt709"),
    ("02-SDR-709-10bit", 10, "bt709", "bt709", "bt709"),
    ("03-HDR10-PQ-1000nit", 10, "bt2020", "smpte2084", "bt2020nc"),
    ("04-HLG-10bit", 10, "bt2020", "arib-std-b67", "bt2020nc"),
    ("05-Unspecified-10bit", 10, "unknown", "unknown", "unknown"),
]


def pq(nits):
    ratio = (nits / 10000) ** (2610 / 16384)
    return ((3424 / 4096 + 2413 / 128 * ratio) / (1 + 2392 / 128 * ratio)) ** (2523 / 32)


def samples(row, depth):
    values = [round((16 + 219 * value) * (1 << (depth - 8))) for value in row]
    return bytes(values) if depth == 8 else struct.pack("<" + "H" * len(values), *values)


def encode(destination, label, depth, primaries, transfer, matrix):
    pixel = "yuv420p" if depth == 8 else "yuv420p10le"
    output = destination / (label + ".mp4")
    if output.exists():
        raise FileExistsError(output)
    params = ["pools=none", "frame-threads=2", "keyint=24", "log-level=error"]
    # Signal VUI inside the HEVC stream as well as the MP4 color box.
    if transfer != "unknown":
        params += [f"colorprim={primaries}", f"transfer={transfer}", f"colormatrix={matrix}"]
    if transfer == "smpte2084":
        params += ["hdr10=1", "max-cll=1000,400",
                   "master-display=G(8500,39850)B(6550,2300)R(35400,14600)WP(15635,16450)L(10000000,1)"]
    cmd = ["ffmpeg", "-nostdin", "-n", "-loglevel", "error", "-f", "rawvideo", "-pixel_format", pixel,
           "-video_size", f"{WIDTH}x{HEIGHT}", "-framerate", str(FPS), "-i", "-", "-an", "-c:v", "libx265",
           "-preset", "fast", "-crf", "10", "-tag:v", "hvc1", "-x265-params", ":".join(params),
           "-color_range", "tv", "-colorspace", matrix, "-color_trc", transfer,
           "-color_primaries", primaries, "-movflags", "+faststart", str(output)]
    steps = ([pq(x) for x in (0, 0.1, 1, 5, 10, 25, 50, 100, 203, 400, 600, 1000)]
             if transfer == "smpte2084" else [x / 11 for x in range(12)])
    blocks = samples([steps[x * 12 // WIDTH] for x in range(WIDTH)], depth)
    gradient = samples([steps[-1] * x / (WIDTH - 1) for x in range(WIDTH)], depth)
    uv = (bytes([128]) if depth == 8 else struct.pack("<H", 512)) * (WIDTH * HEIGHT // 2)
    fixed = blocks * (HEIGHT // 2) + gradient * (HEIGHT // 3)
    with subprocess.Popen(cmd, stdin=subprocess.PIPE) as proc:
        for index in range(FRAMES):
            left = (WIDTH - 24) * index // (FRAMES - 1)
            moving = samples([steps[-1] if left <= x < left + 24 else 0 for x in range(WIDTH)], depth)
            proc.stdin.write(fixed + moving * (HEIGHT // 6) + uv)
        proc.stdin.close()
        if proc.wait():
            raise RuntimeError(f"ffmpeg failed for {label}")
    report = subprocess.check_output(["ffprobe", "-v", "error", "-show_streams", "-of", "json", str(output)])
    stream = json.loads(report)["streams"][0]
    expected = dict(codec_name="hevc", pix_fmt=pixel, color_primaries=primaries, color_transfer=transfer,
                    color_space=matrix, nb_frames=str(FRAMES))
    for key, value in expected.items():
        if stream.get(key, "unknown") != value:
            raise ValueError(f"{label}: {key} expected {value}, got {stream.get(key)}")
    print(f"{output.name}  {pixel}  {transfer}  {FRAMES} frames")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="New or empty destination directory")
    target = parser.parse_args().directory
    target.mkdir(parents=True, exist_ok=True)
    for pattern in PATTERNS:
        encode(target, *pattern)
