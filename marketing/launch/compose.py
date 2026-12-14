"""Builds launch.mp4 (1080x1920 Reels) from shots/ (capture.mjs) and text.html."""
import math, subprocess, tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
W, H, FPS = 1080, 1920, 30
BG = (14, 18, 24, 255)
tmp = Path(tempfile.mkdtemp())

def text(name):
    out = tmp / f"{name}.png"
    subprocess.run([EDGE, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                    f"--window-size={W},{H}", "--default-background-color=00000000", "--virtual-time-budget=8000",
                    f"--screenshot={out}", (HERE / "text.html").as_uri() + "?l=" + name],
                   check=True, capture_output=True)
    img = Image.open(out).convert("RGBA")
    return img.crop(img.getbbox())

T = {n: text(n) for n in "out name yours roll roll_s speak speak_s motion motion_s vote vote_s try try_s end url".split()}
LOGO = Image.open(HERE / "../../public/logo.png").convert("RGBA")

def clamp(x): return max(0.0, min(1.0, x))
def out_(x): return 1 - (1 - clamp(x)) ** 3
def in_(x): return clamp(x) ** 3
def inout(x): x = clamp(x); return 4 * x**3 if x < .5 else 1 - (-2 * x + 2) ** 3 / 2

def fade(img, a):
    if a >= 1: return img
    img = img.copy()
    img.putalpha(img.getchannel("A").point(lambda v: int(v * max(0, a))))
    return img

def put(c, img, cx, cy, alpha=1.0, scale=1.0):
    if alpha <= 0: return
    if scale != 1: img = img.resize((round(img.width * scale), round(img.height * scale)), Image.LANCZOS)
    c.alpha_composite(fade(img, alpha), (round(cx - img.width / 2), round(cy - img.height / 2)))

def rise(c, key, cy, t, start=0.0, dur=0.6):
    p = out_((t - start) / dur)
    put(c, T[key], W / 2, cy + (1 - p) * 50, p)

# ---------- app screens in a rounded card ----------
CW, CH = 920, 1317
MASK = Image.new("L", (CW, CH), 0)
ImageDraw.Draw(MASK).rounded_rectangle((0, 0, CW - 1, CH - 1), 42, fill=255)
SHADOW = Image.new("RGBA", (CW + 160, CH + 160), (0, 0, 0, 0))
ImageDraw.Draw(SHADOW).rounded_rectangle((80, 100, CW + 80, CH + 100), 42, fill=(59, 120, 204, 70))
SHADOW = SHADOW.filter(ImageFilter.GaussianBlur(45))
cache = {}

def shot(name):
    if name not in cache:
        img = Image.open(HERE / "shots" / f"{name}.png").convert("RGBA")
        if name == "login":  # the captcha widget renders clipped and in Turkish; paint it out
            ImageDraw.Draw(img).rectangle((100, 1580, 700, 1700), fill=img.getpixel((760, 1650)))
        cache[name] = img
    return cache[name]

def view(name, zoom=1.0, fx=0.5, fy=0.5):
    """Crop of a screenshot around (fx, fy), resized to the card."""
    img = shot(name)
    w, h = img.width / zoom, img.height / zoom
    x = min(max(fx * img.width - w / 2, 0), img.width - w)
    y = min(max(fy * img.height - h / 2, 0), img.height - h)
    return img.resize((CW, CH), Image.LANCZOS, box=(x, y, x + w, y + h))

def states(t, seq):
    """seq = [(start, shot)]: the screen at time t, with a short crossfade between states."""
    i = max(k for k, (s, _) in enumerate(seq) if s <= t or k == 0)
    start, name = seq[i]
    return name, (seq[i - 1][1] if i and t - start < 0.12 else None), clamp((t - start) / 0.12)

def card(c, t, seq, zoom=1.0, fx=0.5, fy=0.5, top=520):
    name, prev, mix = states(t, seq)
    img = view(name, zoom, fx, fy)
    if prev: img = Image.blend(view(prev, zoom, fx, fy), img, mix)
    p = out_(t / 0.7)
    y = round(top + (1 - p) * 140)
    c.alpha_composite(fade(SHADOW, p), (W // 2 - CW // 2 - 80, y - 80))
    img.putalpha(MASK)
    c.alpha_composite(fade(img, p), (W // 2 - CW // 2, y))
    ImageDraw.Draw(c).rounded_rectangle((W // 2 - CW // 2, y, W // 2 + CW // 2, y + CH), 42,
                                        outline=(45, 53, 66, int(255 * p)), width=3)

def titles(c, t, key):
    rise(c, key, 290, t, 0.05)
    rise(c, key + "_s", 405, t, 0.25)

# ---------- gavel ----------
def gavel_parts():
    s = 2  # drawn at 2x, scaled down for smooth edges
    base, ham = Image.new("RGBA", (W * s, H * s)), Image.new("RGBA", (W * s, H * s))
    ox, oy = 200, 1180
    def rr(img, x, y, w, h, r, col):
        ImageDraw.Draw(img).rounded_rectangle(((ox + x * 1.45) * s, (oy + y * 1.45) * s,
                                               (ox + (x + w) * 1.45) * s, (oy + (y + h) * 1.45) * s), r * 1.45 * s, fill=col)
    rr(base, 34, 206, 132, 16, 6, "#2f63ad"); rr(base, 20, 222, 160, 24, 8, "#3b78cc")
    rr(ham, 140, 101, 270, 28, 14, "#3b78cc"); rr(ham, 338, 97, 82, 36, 18, "#2f63ad")
    rr(ham, 58, 38, 84, 160, 12, "#3b78cc")
    rr(ham, 48, 30, 104, 34, 12, "#8db6f0"); rr(ham, 48, 172, 104, 34, 12, "#8db6f0")
    pivot = (ox + 395 * 1.45, oy + 115 * 1.45)
    return base.resize((W, H), Image.LANCZOS), ham.resize((W, H), Image.LANCZOS), pivot, (ox + 100 * 1.45, oy + 206 * 1.45)

BASE, HAMMER, PIVOT, HITAT = gavel_parts()

def gavel(c, t, hit):
    a = out_((t - (hit - 1.0)) / 0.25)
    if a <= 0: return
    if t < hit - 0.35: ang = 36 * out_((t - (hit - 0.9)) / 0.45)
    elif t < hit: ang = 36 * (1 - in_((t - (hit - 0.22)) / 0.22))
    else: ang = 7 * math.sin(math.pi * clamp((t - hit) / 0.25))
    c.alpha_composite(fade(BASE, a))
    c.alpha_composite(fade(HAMMER.rotate(-ang, resample=Image.BICUBIC, center=PIVOT), a))
    p = (t - hit) / 0.5
    if 0 <= p < 1:
        d = ImageDraw.Draw(c)
        x, y = HITAT
        r = 140 + 130 * out_(p)
        for deg in (150, 180, 210, 330, 0, 30):
            q = math.radians(deg)
            ln = 75 * (1 - p)
            d.line([(x + math.cos(q) * r, y + math.sin(q) * r * .7), (x + math.cos(q) * (r + ln), y + math.sin(q) * (r + ln) * .7)],
                   fill=(238, 241, 246, int(255 * (1 - p))), width=11)

def shake(c, t, hit):
    q = (t - hit) / 0.35
    if not 0 <= q < 1: return c
    s = Image.new("RGBA", (W, H), BG)
    s.paste(c, (0, round(24 * (1 - q) * math.cos(q * 22))))
    return s

# ---------- scenes: (seconds, draw) ----------
def s_open(c, t):
    rise(c, "name", 520, t, 0.1)
    rise(c, "out", 790, t, 0.45)
    gavel(c, t, 1.5)
    return shake(c, t, 1.5)

def s_reveal(c, t):
    p = out_(t / 0.8)
    put(c, LOGO, W / 2, 620, p, 0.66 * (1.3 - 0.3 * p))
    rise(c, "end", 1040, t, 0.3)

def s_roll(c, t):
    seq = [(0, "roll0")] + [(0.6 + i * 0.3, f"roll{i + 1}") for i in range(5)] + [(2.5, "rollall")]
    card(c, t, seq, 1.0 + 0.08 * inout(t / 3.8), 0.4, 0.27)
    titles(c, t, "roll")

def s_speak(c, t):
    seq = [(0, "gsl0")] + [(0.45 + i * 0.35, f"gsl{i + 1}") for i in range(4)] + [(2.2, "spk0")] \
          + [(2.9 + i * 0.3, f"spk{i + 1}") for i in range(8)]
    k = inout((t - 2.2) / 0.8)  # push in on the clock once speeches start
    z = 1.04 + 0.04 * clamp(t / 2.2) + 0.14 * k
    card(c, t, seq, z, 0.5, 0.5 - 0.3 * k)
    titles(c, t, "speak")

def s_motion(c, t):
    card(c, t, [(0, "mot0"), (1.3, "mot1")], 1.02 + 0.08 * inout(t / 2.8), 0.5, 0.4)
    titles(c, t, "motion")

def s_vote(c, t):
    seq = [(0, "vote1")] + [(0.4 + i * 0.3, f"vote2_0{2 * i + 1}") for i in range(5)] + [(2.0, "vote3")]
    card(c, t, seq, 1.12 - 0.06 * inout(t / 3.2), 0.5, 0.3)
    titles(c, t, "vote")

def s_try(c, t):
    k = inout((t - 0.7) / 1.0)
    z, fx, fy = 1.0 + 0.35 * k, 0.5, 0.5 + 0.5 * k
    card(c, t, [(0, "login")], z, fx, fy, top=640)
    rise(c, "try", 320, t, 0.05)
    rise(c, "try_s", 510, t, 0.5)
    # ring around "Start a committee without signing in" (rect in screenshot pixels)
    img = shot("login")
    w, h = img.width / z, img.height / z
    x0 = min(max(fx * img.width - w / 2, 0), img.width - w)
    y0 = min(max(fy * img.height - h / 2, 0), img.height - h)
    bx, by, bw, bh = 495, 1881, 546, 50
    X = lambda v: W / 2 - CW / 2 + (v - x0) / w * CW
    Y = lambda v: 640 + (v - y0) / h * CH
    a = out_((t - 1.9) / 0.4)
    if a > 0:
        grow = 14 + 8 * math.sin(max(0, t - 1.9) * 5)
        ImageDraw.Draw(c).rounded_rectangle((X(bx) - grow, Y(by) - grow, X(bx + bw) + grow, Y(by + bh) + grow),
                                            30, outline=(232, 114, 12, int(255 * a)), width=8)

def s_end(c, t):
    p = out_(t / 0.8)
    put(c, LOGO, W / 2, 470, p, 0.5 * (1.3 - 0.3 * p))
    rise(c, "name", 760, t, 0.2)
    rise(c, "yours", 1090, t, 0.7)
    rise(c, "url", 1420, t, 1.3)

SCENES = [(2.6, s_open), (3.0, s_reveal), (3.8, s_roll), (5.4, s_speak), (2.8, s_motion), (3.2, s_vote),
          (3.8, s_try), (4.2, s_end)]

def frame(scene, length, t, last):
    c = Image.new("RGBA", (W, H), BG)
    c = scene(c, t) or c
    if not last:
        o = in_((t - (length - 0.3)) / 0.3)
        if o: c = Image.blend(c, Image.new("RGBA", (W, H), BG), o)
    return c.convert("RGB")

ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}",
                       "-r", str(FPS), "-i", "-", "-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p",
                       "-movflags", "+faststart", str(HERE / "launch.mp4")], stdin=subprocess.PIPE)
at = 0.0
for i, (length, scene) in enumerate(SCENES):
    print(f"{scene.__name__[2:]:8s} {at:5.1f}s")
    at += length
    for n in range(round(length * FPS)):
        ff.stdin.write(frame(scene, length, n / FPS, i == len(SCENES) - 1).tobytes())
ff.stdin.close()
assert ff.wait() == 0
print(f"total    {at:5.1f}s")

subprocess.run(["python", str(HERE / "sound.py")], check=True)  # re-add the sound effects
