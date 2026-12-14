"""Adds the sound effects in sfx/ to launch.mp4. Times follow the SCENES in compose.py."""
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
OPEN, REVEAL, ROLL, SPEAK, MOTION, VOTE, TRY, END, TOTAL = 0, 2.6, 5.6, 9.4, 14.8, 17.6, 20.8, 24.6, 28.8

# (file, time the sound should be heard, gain, seconds of leading silence to skip, max length)
cues = [("gavel", OPEN + 1.5, 1.0, 0.109, None), ("boom", REVEAL + 0.05, 0.55, 0.19, 2.6)]
cues += [("whoosh", s - 0.12, 0.3, 0.21, 0.8) for s in (ROLL, SPEAK, MOTION, VOTE, TRY, END)]
cues += [("click", ROLL + t, 0.7, 0, 0.25) for t in [0.6 + i * 0.3 for i in range(5)] + [2.5]]
cues += [("click", SPEAK + t, 0.7, 0, 0.25) for t in [0.45 + i * 0.35 for i in range(4)] + [2.2]]
cues += [("tick", SPEAK + 2.9, 1.6, 0, MOTION - (SPEAK + 2.9) - 0.1)]
cues += [("click", MOTION + 1.3, 0.8, 0, 0.25)]
cues += [("pop", VOTE + t, 0.45, 0, 0.2) for t in [0.4 + i * 0.3 for i in range(5)] + [2.0]]
cues += [("ding", TRY + 1.9, 0.6, 0, None), ("gavel", END + 0.75, 0.7, 0.109, None)]

args, chains = ["ffmpeg", "-y", "-loglevel", "error", "-i", str(HERE / "launch.mp4")], []
for n, (name, at, gain, skip, length) in enumerate(cues, 1):
    args += ["-i", str(HERE / "sfx" / f"{name}.mp3")]
    cut = f"atrim=start={skip}" + (f":duration={length:.3f}" if length else "") + ",asetpts=PTS-STARTPTS"
    tail = f",afade=t=out:st={max(0, length - 0.08):.3f}:d=0.08" if length else ""
    chains.append(f"[{n}:a]aformat=sample_rates=48000:channel_layouts=stereo,{cut}{tail},volume={gain},adelay={round(at * 1000)}:all=1[a{n}]")
mix = "".join(f"[a{n}]" for n in range(1, len(cues) + 1))
chains.append(f"{mix}amix=inputs={len(cues)}:normalize=0,alimiter=limit=0.89:level=false,apad,atrim=duration={TOTAL}[a]")
tmp = HERE / "launch.tmp.mp4"
subprocess.run(args + ["-filter_complex", ";".join(chains), "-map", "0:v", "-map", "[a]",
                       "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(tmp)], check=True)
tmp.replace(HERE / "launch.mp4")
print(len(cues), "sounds mixed")
