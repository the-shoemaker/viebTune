#!/usr/bin/env python3
"""Builds the App Store pictures, the header and the search picture.

  design/store/build.py <folder of screenshots> [out]      <folder>/phone/de/home.png …

Headlines come from listing.json, the look from frame.html and wide.html. Needs a Chromium (CHROME=…) and ffmpeg.
The pictures go to ~/Library/Caches/viebTune-build/store, not in here: this folder is synced.
"""
import concurrent.futures, glob, json, os, pathlib, subprocess, sys, tempfile, urllib.parse

HERE = pathlib.Path(__file__).resolve().parent
SHOTS = pathlib.Path(sys.argv[1]).resolve()
OUT = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else "~/Library/Caches/viebTune-build/store").expanduser().resolve()
CHROME = os.environ.get("CHROME") or sorted(glob.glob(os.path.expanduser(
    "~/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-*/headless_shell")))[-1]
DEVICES = {"phone": (1320, 2868), "duo": (1398, 2034), "duo-open": (2007, 2853), "pad": (2752, 2064)}


def picture(page, out, w, h, **values):
    """JPEG for the screenshots, PNG where Apple wants it."""
    out.parent.mkdir(parents=True, exist_ok=True)
    url = (HERE / page).as_uri() + "?" + urllib.parse.urlencode({"w": w, "h": h, **values}, quote_via=urllib.parse.quote)
    with tempfile.TemporaryDirectory() as temp:
        png = f"{temp}/a.png"
        subprocess.run([CHROME, "--headless", "--hide-scrollbars", "--allow-file-access-from-files", f"--window-size={w},{h}",
                        f"--user-data-dir={temp}/profile", f"--screenshot={png}", url], check=True, capture_output=True)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", png, "-pix_fmt", "rgb24" if out.suffix == ".png" else "yuvj444p",
                        "-q:v", "2", str(out)], check=True)


jobs = []
for locale, texts in json.loads((HERE / "listing.json").read_text())["languages"].items():
    for number, (name, headline) in enumerate(texts["headlines"].items(), 1):
        for device, (w, h) in DEVICES.items():
            shot = SHOTS / device / locale[:2] / f"{name}.png"
            if shot.exists():
                # On its side, the iPad's player has the lyrics beside it already. It shows an album there instead.
                headline = texts.get("onPad", {}).get(name, headline) if device == "pad" else headline
                jobs.append(("frame.html", OUT / locale / device / f"{number}-{name}.jpg", w, h,
                             dict(device=device, shot=shot.as_uri(), text=headline, n=number, of=len(texts["headlines"]))))
            else:
                print("missing:", shot)
    jobs.append(("wide.html", OUT / locale / "header.png", 3840, 1646, dict(text=texts["big"], size=235, wide=1600, y=823, side=940, room=1720)))
    jobs.append(("wide.html", OUT / locale / "search.png", 3840, 2560, dict(text=texts["big"], size=300, wide=2100, y=1280, side=1080, room=2040)))

with concurrent.futures.ThreadPoolExecutor(4) as pool:
    for _ in pool.map(lambda job: picture(*job[:4], **job[4]), jobs):
        pass
print(len(jobs), "pictures in", OUT)
