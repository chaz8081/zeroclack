"""Pick evenly spaced LibriSpeech utterances, convert to 16 kHz WAV, write manifest.json."""
import json
import subprocess
import sys
from pathlib import Path

src, out, count = Path(sys.argv[1]), Path(sys.argv[2]), int(sys.argv[3])
utterances = []
for transcript in sorted(src.rglob("*.trans.txt")):
    for line in transcript.read_text().splitlines():
        uid, text = line.split(" ", 1)
        utterances.append((uid, text, transcript.parent / f"{uid}.flac"))

step = max(1, len(utterances) // count)
manifest = []
for uid, text, flac in utterances[::step][:count]:
    wav = out / f"{uid}.wav"
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", str(flac), str(wav)], check=True)
    manifest.append({"id": uid, "audio": wav.name, "reference": text.lower()})

(out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(f"wrote {len(manifest)} utterances to {out}")
