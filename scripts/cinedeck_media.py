"""Prepare a local video for CineDeck. Requires Python 3.10+, FFmpeg and ffprobe."""
from pathlib import Path
import argparse
import json
import subprocess
import tempfile


def info(path):
    raw = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "V:0",
        "-show_entries", "stream=codec_name,width,height,color_transfer:format=duration",
        "-of", "json", str(path)
    ])
    data = json.loads(raw)
    if not data["streams"]:
        raise ValueError("No video track")
    return data["streams"][0], float(data["format"]["duration"])


def prepare(src, mode):
    stream, duration = info(src)
    preview = mode == "preview"
    dst = src.with_name(src.name + (".cdpreview" if preview else f".{mode}.mp4"))
    if dst.exists():
        raise FileExistsError(dst)
    if not preview and stream.get("color_transfer") in ("smpte2084", "arib-std-b67"):
        raise ValueError("HDR: keep original dynamic range; use preview instead of the SDR preset")
    opts = ["-map", "0:V:0", "-sn", "-dn"]
    if preview:
        # One independently decodable frame per 83 ms. The main player still opens the original.
        opts += ["-an", "-vf", "fps=12,scale=640:360:force_original_aspect_ratio=decrease:"
                 "force_divisible_by=2,setsar=1", "-c:v", "libx264", "-g", "1", "-bf", "0",
                 "-preset", "veryfast", "-crf", "28"]
    else:
        opts += ["-map", "0:a:0?", "-c:a", "aac", "-b:a", "256k",
                 "-c:v", "libx265" if mode == "hevc" else "libx264",
                 "-preset", "fast", "-crf", "19", "-force_key_frames", "expr:gte(t,n_forced*1)"]
        if mode == "hevc":
            opts += ["-tag:v", "hvc1"]
    with tempfile.TemporaryDirectory(dir=src.parent) as tmp:
        stage = Path(tmp) / "video.mp4"
        subprocess.run(["ffmpeg", "-nostdin", "-n", "-loglevel", "error", "-i", str(src),
                        *opts, "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(stage)], check=True)
        video, seconds = info(stage)
        if abs(duration - seconds) > 0.5:
            raise ValueError("Duration mismatch; refusing misaligned timeline")
        if not preview and any(video[k] != stream[k] for k in ("width", "height")):
            raise ValueError("Unexpected resolution change")
        if dst.exists():
            raise FileExistsError(dst)
        stage.rename(dst)
    print(dst.name, video["codec_name"], video["width"], video["height"], seconds, dst.stat().st_size)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("source", type=Path)
    cli.add_argument("--mode", choices=["preview", "hevc", "h264"], default="preview")
    args = cli.parse_args()
    prepare(args.source.resolve(strict=True), args.mode)
