#!/usr/bin/env python3
"""Checks Video Boss's MCP with made-up media and temporary folders. Opens a test copy of the app.

  python3 Scripts/mcp_checks.py "<path>/Video Boss.app" jobs|guards|apps

The suites use separate folders, so they can run at the same time.
"""
import functools, http.server, json, os, re, shutil, subprocess, sys, tempfile, threading, time
from pathlib import Path

BUNDLE, SUITE = Path(sys.argv[1]), sys.argv[2]
APP, HELPER, FFMPEG = (BUNDLE / "Contents" / p for p in ("MacOS/VideoBoss", "Helpers/VideoBossMCP", "Helpers/ffmpeg"))
ROOT = Path(tempfile.mkdtemp(prefix="videoboss-%s-" % SUITE)).resolve()
MEDIA, OUT = ROOT / "media", ROOT / "out"; MEDIA.mkdir(); OUT.mkdir()
ENV = dict(os.environ, VB_MCP_DIR=str(ROOT / "mcp"), VB_OUTPUT_DIR=str(OUT))
passed, app = 0, None


def done(code=0):
    if app: app.kill(); app.wait()
    if code == 0: shutil.rmtree(ROOT)
    sys.exit(code)


def check(what, ok, detail=""):
    global passed
    if not ok: print("FAIL [%s] %s %s\nfolders kept: %s" % (SUITE, what, detail, ROOT)); done(1)
    passed += 1


def switches(**apps):   # each AI app's own switch, in this suite's temporary folder
    folder = ROOT / "mcp"; folder.mkdir(exist_ok=True); f = folder / "apps.json"
    now = json.loads(f.read_text()) if f.exists() else {}
    for k, v in apps.items(): now.setdefault(k, {})["on"] = v
    (folder / "apps.new").write_text(json.dumps(now)); os.replace(folder / "apps.new", f)


def launch(on=True):
    global app   # the launch argument overrides the saved switch without changing it
    app = subprocess.Popen([str(APP), "-mcpEnabled", "YES" if on else "NO", "-ApplePersistenceIgnoreState", "YES"], env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def clip(name, seconds=6, size="320x240", speech=None):
    out = MEDIA / name
    audio = ["-f", "lavfi", "-i", "sine=duration=%s" % seconds]
    if speech:
        for _ in range(5):   # macOS sometimes cuts speech short when the Mac is busy; this sentence takes about 2.8 seconds
            subprocess.run(["say", "-o", str(ROOT / "s.aiff"), speech], check=True)
            if "Duration: 00:00:02" in subprocess.run([str(FFMPEG), "-i", str(ROOT / "s.aiff")], capture_output=True, text=True).stderr: break
        else: raise SystemExit("The Mac's speech tool kept cutting the test recording short, so transcription wasn't checked.")
        audio = ["-i", str(ROOT / "s.aiff")]
    subprocess.run([str(FFMPEG), "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=%s:rate=30:duration=%s" % (size, seconds)] + audio +
                   ["-pix_fmt", "yuv420p", "-preset", "ultrafast", str(out)], check=True)
    return str(out)


def cuts_clip(name):   # red, green, blue: cuts at 2 and 4.5 seconds
    out = MEDIA / name
    subprocess.run([str(FFMPEG), "-y", "-v", "error"] + sum((["-f", "lavfi", "-i", "color=%s:size=320x240:rate=30:duration=%s" % x] for x in (("red", 2), ("green", 2.5), ("blue", 2))), []) +
                   ["-f", "lavfi", "-i", "sine=duration=6.5", "-filter_complex", "[0][1][2]concat=n=3:v=1[v]", "-map", "[v]", "-map", "3:a", "-pix_fmt", "yuv420p", str(out)], check=True)
    return str(out)


def chapters(path):
    t = subprocess.run([str(FFMPEG), "-i", str(path)], capture_output=True, text=True).stderr
    return [(round(float(a), 1), b.strip()) for a, b in re.findall(r"Chapter #0:\d+: start ([\d.]+), end [\d.]+\s+Metadata:\s+title\s*: (.*)", t)]


def probe(path):
    t = subprocess.run([str(FFMPEG), "-i", str(path)], capture_output=True, text=True).stderr
    h, m, s = re.search(r"Duration: (\d+):(\d+):([\d.]+)", t).groups()
    return int(h) * 3600 + int(m) * 60 + float(s), tuple(map(int, re.search(r"Video:.*?(\d{2,5})x(\d{2,5})", t).groups()))


class Agent:
    def __init__(self, name, *args):
        self.p = subprocess.Popen([str(HELPER), *args], env=ENV, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); self.n = 0
        self.hello = self.ask("initialize", protocolVersion="2025-06-18", clientInfo={"name": name})

    def ask(self, method, **params):
        self.n += 1
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params}) + "\n"); self.p.stdin.flush()
        return json.loads(self.p.stdout.readline())["result"]

    def call(self, tool, **a):
        r = self.ask("tools/call", name=tool, arguments=a); t = r["content"][0]["text"]
        return (t, True) if r["isError"] else (json.loads(t), False)

    def ok(self, tool, **a): r, bad = self.call(tool, **a); check(tool + " works", not bad, r); return r
    def refused(self, tool, **a): r, bad = self.call(tool, **a); check("%s refuses %s" % (tool, a), bad, r); return r

    def wait(self, job, state="done", limit=60):
        end = time.time() + limit
        while time.time() < end:
            r = self.ok("job", job_id=job)
            if r["state"] in ("done", "failed", "canceled"): check("job ends " + state, r["state"] == state, r); return r
            time.sleep(0.15)
        check("job finished in time", False, r)

    def ready(self):
        for _ in range(100):
            r, bad = self.call("status")
            if not bad: return r
            time.sleep(0.2)
        check("app answers", False, r)


def jobs():
    a = clip("One.mp4", speech="The quick brown fox jumps over the lazy dog."); b = clip("Two.mp4", 4, "640x360"); big = clip("Big.mp4", 90, "1280x720")
    before = {p: p.read_bytes() for p in MEDIA.iterdir()}
    switches(**{"claude-code": True, "codex": True})
    launch(); c, d = Agent("claude-code"), Agent("codex-mcp-client"); c.ready()
    ids = {"export": c.ok("export", segments=[{"path": a, "start": 0, "end": 1}, {"path": b, "start": 1, "end": 2.5}]),
           "split": d.ok("split", path=a, at=[2, 4]), "frames": c.ok("frames", path=b, per_second=1, format="JPEG"),
           "compress": d.ok("compress", path=b, target_mb=1), "good": c.ok("compress", path=big, start=0, end=5, quality="Small"),
           "prores": d.ok("compress", path=b, preset="ProRes LT"), "upload": c.ok("compress", path=b, preset="Upload 1080p"), "once": d.ok("compress", path=big, end=20, preset="Under 10 MB", passes=1),
           "whole": d.ok("export", segments=[{"path": b, "turns": 1}]), "words": c.ok("transcribe", path=a)}
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *_): pass
    web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=str(MEDIA))); threading.Thread(target=web.serve_forever, daemon=True).start()
    ids["download"] = d.ok("download", url="http://127.0.0.1:%d/Two.mp4" % web.server_port, name="Fetched")
    s = c.ok("status"); check("both agents and their jobs shown", s["connected"] == ["Claude Code", "Codex"] and len(s["active_jobs"]) >= 4, s)
    r = {k: c.wait(v["job_id"]) for k, v in ids.items()}
    check("two ranges joined", abs(probe(r["export"]["outputs"][0])[0] - 2.5) < 0.2)
    check("split parts", [round(probe(p)[0]) for p in r["split"]["outputs"]] == [2, 2, 2], r["split"])
    check("frames", len(list(Path(r["frames"]["outputs"][0]).glob("*.jp*g"))) == 4, r["frames"])
    check("compressed under target", os.path.getsize(r["compress"]["outputs"][0]) <= 1048576)
    check("presets", r["prores"]["outputs"][0].endswith("ProRes LT.mov") and probe(r["upload"]["outputs"][0])[1] == (640, 360) and os.path.getsize(r["once"]["outputs"][0]) <= 10_000_000, [r[k]["outputs"] for k in ("prores", "upload", "once")])
    listed = next(t for t in c.ask("tools/list")["tools"] if t["name"] == "compress")["inputSchema"]["properties"]["preset"]["enum"]
    source = (Path(__file__).parent.parent / "src/ExportPresets.swift").read_text(); named = re.findall(r'ExportPreset\(name: "([^"]+)"', source)
    check("every preset in the window is offered", set(listed) == set(named) - {"Your own size"}, (listed, named))
    check("two ways at once are refused", "only one" in json.dumps(c.wait(c.ok("compress", path=b, preset="ProRes LT", target_mb=2)["job_id"], "failed")))
    check("quality size", max(probe(r["good"]["outputs"][0])[1]) == 854, probe(r["good"]["outputs"][0]))
    check("rotation, and end defaults to full length", probe(r["whole"]["outputs"][0])[1] == (360, 640) and abs(probe(r["whole"]["outputs"][0])[0] - 4) < 0.2)
    check("download", abs(probe(r["download"]["outputs"][0])[0] - 4) < 0.2)
    check("transcript wording only on request", r["words"]["words"] >= 7 and "fox" not in json.dumps(r["words"]) and "fox" in d.ok("read_transcript", job_id=ids["words"]["job_id"])["srt"])
    check("each job has its own folder", len({Path(x["outputs"][0]).parent for x in r.values()}) == len(ids))
    scenes = cuts_clip("Cuts.mp4"); before[Path(scenes)] = Path(scenes).read_bytes()
    f = c.wait(c.ok("find_scenes", path=scenes)["job_id"]); check("scenes found", [round(x, 2) for x in f["cuts"]] == [2, 4.5] and f["outputs"] == [] and not list(OUT.glob("*" + f["job_id"])), f)
    marks = [{"time": 2, "note": "Green; #2 = go"}, {"time": 4.5, "color": "Red"}]
    x = c.ok("export", segments=[{"path": scenes, "start": 1, "markers": marks}])["job_id"]; y = d.ok("compress", path=scenes, target_mb=1, markers=marks)["job_id"]
    z = c.ok("export", segments=[{"path": scenes, "start": 1, "end": 3, "markers": marks}, {"path": b}])["job_id"]
    check("markers become chapters", chapters(c.wait(x)["outputs"][0]) == [(0, "Chapter 1"), (1, "Green; #2 = go"), (3.5, "Chapter 3")], chapters(c.wait(x)["outputs"][0]))
    check("compressed videos too", [t for t, _ in chapters(c.wait(y)["outputs"][0])] == [0, 2, 4.5])
    check("joined videos too", chapters(c.wait(z)["outputs"][0]) == [(0, "Cuts"), (1, "Green; #2 = go"), (2, "Two")], chapters(c.wait(z)["outputs"][0]))
    draw = [{"kind": "Box", "x1": 0.1, "y1": 0.1, "x2": 0.5, "y2": 0.5, "start": 1, "end": 3, "color": "White"}, {"kind": "Text", "x1": 0.5, "y1": 0.8, "start": 1, "end": 3, "text": "Hi"}]
    both = [(t, c.ok(t, **a)["job_id"], c.ok(t, drawings=draw, **a)["job_id"]) for t, a in (("compress", {"path": scenes, "target_mb": 1}), ("split", {"path": scenes, "at": [3]}), ("frames", {"path": scenes, "per_second": 1}))]
    both.append(("export", c.ok("export", segments=[{"path": scenes}])["job_id"], c.ok("export", segments=[{"path": scenes, "drawings": draw}])["job_id"]))
    def still(path, t):   # one frame as raw gray pixels
        path = Path(path); images = path.is_dir(); src = sorted(path.iterdir())[int(t)] if images else path
        return subprocess.run([str(FFMPEG), "-v", "error"] + ([] if images else ["-ss", str(t)]) + ["-i", str(src), "-frames:v", "1", "-pix_fmt", "gray", "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    turned = [dict(draw[0], color="#FFFFFF", size_pixels=40, rotation=45)]; both.append(("export, turned and thicker,", both[-1][1], c.ok("export", segments=[{"path": scenes, "drawings": turned}])["job_id"]))
    still5 = {"path": scenes, "freezes": [{"at": 1, "seconds": 2}]}; both.append(("a freeze it starts just after,", c.ok("export", segments=[still5])["job_id"], c.ok("export", segments=[dict(still5, drawings=[dict(draw[0], start=1.01, end=1.5)])])["job_id"]))
    fading = {"kind": "Box", "x1": 0.1, "y1": 0.1, "x2": 0.9, "y2": 0.9, "start": 1, "end": 3.9, "color": "White", "size_pixels": 60, "animate_in": {"style": "Slide", "direction": "Left", "seconds": 1.8}, "animate_out": {"style": "None"}}
    moving = [c.ok("export", segments=[{"path": scenes, "drawings": [d], "animate": a}])["job_id"] for d, a in ((fading, True), (fading, False))]
    p, q = [c.wait(j)["outputs"][0] for j in moving]; gap = [sum(abs(m - n) > 60 for m, n in zip(still(p, t), still(q, t))) for t in (1.5, 3.3)]
    check("an animated drawing slides into place, and animate=false leaves it there from the start", gap[0] > 400 and gap[1] < 60, gap)
    for tool, without, drawn in both:
        p, q = c.wait(without)["outputs"][0], c.wait(drawn)["outputs"][0]; diff = [sum(abs(m - n) > 60 for m, n in zip(still(p, t), still(q, t))) for t in (0, 2)]
        check("drawings show in " + tool + " only at their time", diff[0] < 20 and diff[1] > 400, diff)
    voice = str(MEDIA / "voice.wav"); subprocess.run([str(FFMPEG), "-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=1000:duration=1", voice], check=True); before[Path(voice)] = Path(voice).read_bytes()
    extra = {"freezes": [{"at": 1, "seconds": 2}], "voiceovers": [{"path": voice, "start": 1}], "voiceover_sound": "Mute", "captions": [{"start": 1, "end": 2, "text": "Hello"}], "caption_place": "Top"}
    made = {"export": c.ok("export", segments=[dict(extra, path=scenes), {"path": b}]), "compress": d.ok("compress", path=scenes, target_mb=1, **extra), "split": c.ok("split", path=scenes, at=[3], **extra),
            "gif": d.ok("gif", path=scenes, end=3, size=200, freezes=extra["freezes"], captions=extra["captions"]), "mp3": c.ok("mp3", path=scenes, kbps=128, **{k: extra[k] for k in ("freezes", "voiceovers", "voiceover_sound")}),
            "contact_sheet": d.ok("contact_sheet", path=scenes, pictures=20), "job": c.ok("compress", path=a, target_mb=1, captions_job=ids["words"]["job_id"]), "plain": c.ok("compress", path=a, target_mb=1)}
    made = {k: c.wait(v["job_id"])["outputs"] for k, v in made.items()}
    check("freezes lengthen every kind", [round(probe(made[k][0])[0], 1) for k in ("export", "compress", "split")] == [12.5, 8.5, 5] and abs(probe(made["gif"][0])[0] - 5) < 0.15, {k: probe(made[k][0])[0] for k in ("export", "compress", "split", "gif")})
    check("gif size", probe(made["gif"][0])[1] == (200, 150)); t = subprocess.run([str(FFMPEG), "-i", made["mp3"][0]], capture_output=True, text=True).stderr
    check("mp3", "128 kb/s" in t and "00:00:08.5" in t, t); check("contact sheet", Path(made["contact_sheet"][0]).read_bytes()[:4] == b"%PDF")
    gone = {"removed": [{"start": 1, "end": 3}], "cuts": [0.5]}; hole = {"removed": [{"start": 1, "end": 3, "leave_gap": True}]}
    short = {"export": c.ok("export", segments=[dict(gone, path=scenes)]), "compress": d.ok("compress", path=scenes, target_mb=1, **gone), "split": c.ok("split", path=scenes, at=[4], **gone), "gif": d.ok("gif", path=scenes, end=4, size=200, **gone),
             "mp3": c.ok("mp3", path=scenes, **gone), "frames": d.ok("frames", path=scenes, per_second=1, **gone), "contact_sheet": c.ok("contact_sheet", path=scenes, pictures=6, **gone), "gap": d.ok("export", segments=[dict(hole, path=scenes)]), "whole": c.ok("frames", path=scenes, per_second=1)}
    short = {k: c.wait(v["job_id"])["outputs"] for k, v in short.items()}; full = probe(scenes)[0]
    check("removed parts are left out of every kind", all(abs(probe(short[k][0])[0] - want) < 0.15 for k, want in (("export", full - 2), ("compress", full - 2), ("split", 2), ("gif", 2), ("gap", full))), {k: probe(short[k][0])[0] for k in ("export", "compress", "split", "gif", "gap")})
    check("and of saved images", len(list(Path(short["whole"][0]).iterdir())) - len(list(Path(short["frames"][0]).iterdir())) == 2)
    check("a gap is black", max(still(short["gap"][0], 2)) < 24 and max(still(short["gap"][0], 3.5)) > 40)
    check("captions come straight from a transcribe job", sum(abs(m - n) > 60 for m, n in zip(still(made["job"][0], 1), still(made["plain"][0], 1))) > 400)
    check("caption wording isn't shown in jobs", "fox" not in json.dumps(c.ok("jobs")) and "fox" not in "".join(f.read_text() for f in (ROOT / "mcp").rglob("*.json")))
    slow = c.ok("compress", path=big, target_mb=8)["job_id"]; queued = d.ok("export", segments=[{"path": b}])["job_id"]
    c.ok("cancel", job_id=queued); check("waiting job canceled", c.ok("job", job_id=queued)["state"] == "canceled")
    d.ok("cancel", job_id=slow); r = c.wait(slow, "canceled"); check("canceled job saved nothing", r["outputs"] == [] and not list(OUT.glob("*" + slow)))
    check("window untouched by jobs", c.ok("status")["clips"] == [])
    again = c.ok("compress", path=big, target_mb=8)["job_id"]
    while c.ok("job", job_id=again)["state"] == "queued": time.sleep(0.05)
    app.kill(); app.wait(); subprocess.run(["pkill", "-f", str(OUT)])
    check("closed app is reported at once", "isn't open" in c.refused("status"))
    launch(); c.ready(); check("interrupted job is reported", "closed before" in c.wait(again, "failed")["message"])
    check("sources unchanged", all(p.read_bytes() == v for p, v in before.items()))


def guards():
    switches(**{"claude-code": True, "grok": True})
    a = clip("One.mp4"); c, d = Agent("claude-code"), Agent("grok-cli")
    names = [t["name"] for t in c.ask("tools/list")["tools"]]
    check("no tool turns the switch on", len(names) == 30 and not [n for n in names if re.search("enable|switch|setting", n)], names)
    check("helper version matches the app", c.hello["serverInfo"]["version"] == Path("VERSION").read_text().strip())
    launch(False); check("off is reported", c.ready()["mcp_switch"] == "off")
    for n in names:
        if n != "status": check(n + " says it is off", "switched off" in c.refused(n))
    app.kill(); app.wait(); launch(); s = c.ready()
    r = c.ok("set_timeline", segments=[{"path": a, "start": 0, "end": 2}])
    check("another agent can't replace it unread", "nothing was changed" in d.refused("set_timeline", segments=[{"path": a, "start": 3, "end": 4}]))
    d.refused("set_timeline", segments=[{"path": a}], queue_revision=s["queue_revision"])
    check("queue kept", [x["end"] for x in d.ok("status")["clips"]] == [2])
    r = d.ok("set_timeline", segments=[{"path": a, "start": 3, "end": 4}, {"path": a, "start": 0, "end": 1}], queue_revision=d.ok("status")["queue_revision"])
    c.refused("set_timeline", segments=[{"path": a, "start": 0, "end": 99}], queue_revision=r["queue_revision"])
    check("bad range leaves the queue alone", len(c.ok("status")["clips"]) == 2)
    c.ok("select_clip", index=2); c.ok("seek", seconds=0.5); c.refused("select_clip", index=9)
    check("window queue exports as a job", abs(probe(c.wait(c.ok("export")["job_id"])["outputs"][0])[0] - 2) < 0.2)
    v = c.ok("status")["queue_revision"]; m = c.ok("set_markers", index=1, markers=[{"time": 3.5, "color": "Green", "note": "Fast break"}])
    check("marker shown with its color and note", c.ok("status")["clips"][0]["markers"] == [{"time": 3.5, "color": "Green", "note": "Fast break"}] and m["queue_revision"] != v)
    check("another agent can't replace markers unread", "nothing was changed" in d.refused("set_markers", index=1, markers=[]))
    d.refused("set_markers", index=1, markers=[], queue_revision=v)
    for bad in ([{"time": 99}], [{"time": 1, "color": "Plaid"}], [{"note": "no time"}], "x"): c.refused("set_markers", index=1, markers=bad, queue_revision=m["queue_revision"])
    box = {"kind": "Box", "x1": 0.1, "y1": 0.2, "x2": 0.5, "y2": 0.6, "start": 3, "end": 4, "color": "Cyan", "size": "Large"}; words = {"kind": "Text", "x1": 0.5, "y1": 0.5, "start": 3, "end": 4, "text": "Help side"}
    usual = {"style": "Draw", "direction": "Left", "seconds": 0.5, "easing": "In and out"}; on = {"animate_in": usual, "animate_out": usual}
    m = c.ok("set_drawings", index=1, drawings=[box, words]); check("drawings shown as sent, drawn on and off", c.ok("status")["clips"][0]["drawings"] == [dict(box, **on), dict(words, color="Red", size="Medium", **on)], m)
    fine = [dict(box, color="#1A2B3C", size_pixels=22.5, rotation=-30), dict(words, color="Red", size="Medium", size_pixels=120, rotation=15)]; fine = [dict(fine[0], animate_in={"style": "Bounce", "direction": "Top", "seconds": 1, "easing": "In and out"}, animate_out={"style": "None"}), dict(fine[1], animate_in={"style": "Fade", "direction": "Left", "seconds": 0.3, "easing": "Out"}, animate_out={"style": "Slide", "direction": "Bottom", "seconds": 2, "easing": "In"})]
    m = c.ok("set_drawings", index=1, drawings=fine, queue_revision=m["queue_revision"]); check("any color, exact sizes, rotation and animation shown as sent", c.ok("status")["clips"][0]["drawings"] == fine, m)
    check("another agent can't replace drawings unread", "nothing was changed" in d.refused("set_drawings", index=1, drawings=[]))
    m = c.ok("set_drawings", index=1, drawings=fine, animate=False, queue_revision=m["queue_revision"]); check("animation off for a clip", c.ok("status")["clips"][0]["extras"]["animate"] is False, m)
    m = c.ok("set_drawings", index=1, drawings=fine, animate=True, queue_revision=m["queue_revision"]); check("and on again", c.ok("status")["clips"][0]["extras"]["animate"] is True, m)
    for bad in ([dict(box, animate_in={"style": "Spin"})], [dict(box, animate_in={})], [dict(box, animate_out={"style": "Bounce"})], [dict(box, animate_in={"style": "Draw", "seconds": 9})], [dict(box, animate_in={"style": "Slide", "direction": "Up"})], [dict(box, x1=2)], [dict(box, end=99)], [dict(box, end=1)], [dict(box, kind="Star")], [dict(box, color="Plaid")], [dict(box, color="#12345")], [dict(box, size_pixels=61)], [dict(words, size_pixels=5)], [dict(box, rotation=181)], [dict(box, rotation="left")], [dict(words, text="")], [{"kind": "Arrow", "x1": 0, "y1": 0, "start": 0, "end": 1}], "x"):
        c.refused("set_drawings", index=1, drawings=bad, queue_revision=m["queue_revision"])
    c.refused("export", segments=[{"path": a, "drawings": [dict(box, kind="Star")]}])
    rev = lambda: c.ok("status")["queue_revision"]
    voice = str(MEDIA / "v.wav"); subprocess.run([str(FFMPEG), "-y", "-v", "error", "-f", "lavfi", "-i", "sine=duration=1", voice], check=True)
    c.ok("set_freezes", index=1, freezes=[{"at": 3.5, "seconds": 2}]); c.ok("set_voiceovers", index=1, voiceovers=[{"path": voice, "start": 3}], voiceover_sound="Keep"); c.ok("set_captions", index=1, captions=[{"start": 3, "end": 4, "text": "Secret words"}], caption_size="Small")
    s = c.ok("status"); k = s["clips"][0]; check("freezes, voiceovers and captions shown", k["saved_length"] == 3 and k["extras"]["freezes"] == [{"at": 3.5, "seconds": 2}] and k["extras"]["voiceover_sound"] == "Keep" and k["caption_count"] == 1, k)
    check("status keeps caption wording out", "Secret" not in json.dumps(s) and c.ok("read_captions", index=1)["captions"][0]["text"] == "Secret words")
    c.ok("set_cuts", index=1, cuts=[3.4], removed=[{"start": 3.6, "end": 3.8, "leave_gap": True}]); e = c.ok("status")["clips"][0]["extras"]
    check("cuts and removed parts shown as sent", e["cuts"] == [3.4] and e["removed"] == [{"start": 3.6, "end": 3.8, "leave_gap": True}], e); check("another agent can't clear cuts unread", "nothing was changed" in d.refused("set_cuts", index=1, cuts=[], removed=[]))
    for bad in ({"removed": [{"start": 0, "end": 99}]}, {"cuts": [99]}, {"cuts": ["a"]}, {"removed": [{"start": 2, "end": 1}]}, {"removed": [{"start": 1}]}, {"removed": [{"start": 1, "end": 2, "leave_gap": "yes"}]}): c.refused("set_cuts", index=1, queue_revision=rev(), **bad)
    c.refused("export", segments=[{"path": a, "start": 0, "end": 1, "removed": [{"start": 0, "end": 1}]}]); c.ok("set_cuts", index=1, cuts=[], removed=[], queue_revision=rev())
    for tool, args in (("set_freezes", {"freezes": []}), ("set_voiceovers", {"voiceovers": []}), ("set_captions", {"captions": []})): check("another agent can't clear them unread", "nothing was changed" in d.refused(tool, index=1, **args))
    for tool, args in (("set_freezes", {"freezes": [{"at": 1, "seconds": 99}]}), ("set_freezes", {"freezes": [{"at": 99, "seconds": 1}]}), ("set_voiceovers", {"voiceovers": [{"path": "/no.wav", "start": 0}]}), ("set_voiceovers", {"voiceovers": [], "voiceover_sound": "Loud"}),
                       ("set_captions", {}), ("set_captions", {"captions": [{"start": 2, "end": 1, "text": "x"}]}), ("set_captions", {"captions_job": "nope"})): c.refused(tool, index=1, queue_revision=rev(), **args)
    c.refused("contact_sheet", path="relative.mp4"); c.refused("gif", path=a, freezes=[{"at": 1}])
    check("window queue exports with them", abs(probe(c.wait(c.ok("export")["job_id"])["outputs"][0])[0] - 4) < 0.1)
    p1, p2 = c.ok("save_project", name="Game/1")["path"], c.ok("save_project", name="Game/1")["path"]
    check("projects never overwrite", Path(p1).name == "Game-1.videoboss" and Path(p2).name == "Game-1 2.videoboss", [p1, p2])
    c.refused("save_project", output_dir="/no/such/folder"); c.refused("open_project", path=a)
    check("unsaved edits are protected", c.ok("status")["unsaved_edits"] and "unsaved" in c.refused("open_project", path=p1, queue_revision=c.ok("status")["queue_revision"]))
    c.ok("set_timeline", segments=[{"path": a}], queue_revision=c.ok("status")["queue_revision"]); c.refused("open_project", path=p1)
    c.ok("open_project", path=p1, queue_revision=c.ok("status")["queue_revision"]); s = c.ok("status")
    check("project opens as saved", Path(s["project"]).resolve() == Path(p1).resolve() and not s["unsaved_edits"] and [(x["start"], x["end"]) for x in s["clips"]] == [(3, 4), (0, 1)] and s["clips"][0]["markers"][0]["note"] == "Fast break" and len(s["clips"][0]["drawings"]) == 2 and s["clips"][0]["saved_length"] == 3 and s["clips"][0]["caption_count"] == 1, s)
    lost = MEDIA / "Lost.mp4"; lost.write_bytes(Path(a).read_bytes()); c.ok("set_timeline", segments=[{"path": str(lost), "start": 1, "markers": [{"time": 2, "note": "Press"}]}], queue_revision=rev()); p3 = c.ok("save_project", name="Lost")["path"]
    kept = MEDIA / "elsewhere"; kept.mkdir(); c.ok("set_timeline", segments=[{"path": a}], queue_revision=rev()); lost.rename(kept / "x.mp4"); (kept / "y.mp4").write_bytes((kept / "x.mp4").read_bytes()); (kept / "x.mp4").unlink()
    c.ok("open_project", path=p3, queue_revision=rev()); k = c.ok("status")["clips"][0]; check("a project with its video missing says so and keeps its edits", k["error"] and k["markers"][0]["note"] == "Press", k)
    c.refused("find_video", index=1, path=str(kept / "no.mp4")); c.refused("find_video", index=5, path=str(kept / "y.mp4")); c.ok("find_video", index=1, path=str(kept / "y.mp4")); k = c.ok("status")["clips"][0]
    check("find_video puts it back under them", not k["error"] and k["start"] == 1 and k["markers"][0]["note"] == "Press" and Path(k["path"]).name == "y.mp4", k); c.refused("find_video", index=1, path=a); p4 = c.ok("save_project", name="Found")["path"]
    for p in (p1, p2, p3, p4): os.remove(p)
    c.refused("compress", path="relative.mp4"); c.refused("compress", path=str(MEDIA)); c.refused("export", segments=[{"path": a, "start": 3, "end": 2}])
    c.refused("download", url="file:///etc/hosts"); c.refused("download", url="--exec=x"); c.refused("transcribe"); c.refused("job", job_id="../x")
    c.refused("export", segments=[{"path": a}], output_dir="/no/such/folder")
    c.wait(c.ok("split", path=a, at=[50])["job_id"], "failed")
    check("failed job leaves no folder", len(list(OUT.iterdir())) == 2, list(OUT.iterdir()))
    second = subprocess.Popen([str(APP), "-mcpEnabled", "YES", "-ApplePersistenceIgnoreState", "YES"], env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(2); before = len(c.ok("jobs")["jobs"]); c.wait(c.ok("export", segments=[{"path": a}])["job_id"])
    check("two open copies don't both answer", len(c.ok("jobs")["jobs"]) == before + 1); second.kill(); second.wait()
    wrap = ROOT / "codex"
    subprocess.run(["xcrun", "clang", "-x", "c", "-", "-o", str(wrap)], check=True, text=True, input=
        "#include <unistd.h>\n#include <sys/wait.h>\nint main(int c,char**v){if(!fork()){execv(v[1],v+1);_exit(1);}int s;wait(&s);return 0;}")
    p = subprocess.Popen([str(wrap), str(HELPER)], env=ENV, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"clientInfo": {"name": "mcp"}}}) + "\n"); p.stdin.flush(); p.stdout.readline(); time.sleep(1.6)
    check("agent named behind a wrapper", c.ok("status")["connected"] == ["Claude Code", "Codex", "Grok"], c.ok("status")["connected"])
    p.stdin.close(); p.wait(); time.sleep(1.6); check("a departed agent is dropped", c.ok("status")["connected"] == ["Claude Code", "Grok"])


def apps():
    big = clip("Big.mp4", 90, "1280x720"); launch()
    c, g, o = Agent("mcp", "app=claude"), Agent("claude-lookalike", "app=gemini"), Agent("My Editor", "app=other")
    s = c.ready(); check("every app starts off", s["app_switch"] == "off" and s["app"] == "Claude app" and "clips" not in s, s)
    names = [t["name"] for t in c.ask("tools/list")["tools"]]
    for n in names:
        if n != "status": check(n + " says its app is off", "Claude app is switched off" in c.refused(n))
    saved = lambda: json.loads((ROOT / "mcp/apps.json").read_text())
    check("a refused app isn't marked as used", not (ROOT / "mcp/apps.json").exists())
    switches(claude=True); s = c.ok("status"); check("one switch lets one app in", s["app_switch"] == "on" and s["connected"] == ["Claude", "Gemini", "My Editor"], s)
    check("the others stay out", "Gemini CLI is switched off" in g.refused("jobs") and "Other apps is switched off" in o.refused("jobs"))
    t, u = Agent("claude-code", "app=claude-code"), Agent("claude-code")
    check("Claude Code has its own switch", all("Claude Code (Terminal) is switched off" in x.refused("jobs") for x in (t, u)))
    switches(**{"claude": False, "claude-code": True}); t.ok("jobs"); u.ok("jobs"); check("and the Claude app's is separate", "Claude app is switched off" in c.refused("jobs")); switches(claude=True)
    check("last use kept", "lastUsed" in saved()["claude"] and "gemini" not in saved(), saved())
    switches(gemini=True, other=True); o.ok("jobs"); mine = c.ok("compress", path=big, target_mb=8)["job_id"]; theirs = g.ok("export", segments=[{"path": big, "end": 2}])["job_id"]
    switches(claude=False); check("off takes effect at once", "switched off" in c.refused("job", job_id=mine))
    check("the other app's job still finishes", len(g.wait(theirs)["outputs"]) == 1)
    check("other switches kept", saved()["gemini"]["on"] and saved()["other"]["on"] and not saved()["claude"]["on"], saved())
    check("the switched-off app's job stopped", g.wait(mine, "canceled")["outputs"] == [])
    app.kill(); app.wait(); launch(); g.ready(); check("switches survive a restart", "switched off" in c.refused("jobs") and not g.call("jobs")[1])


t = time.time(); {"jobs": jobs, "guards": guards, "apps": apps}[SUITE]()
print("PASS [%s] %d checks in %.0f s" % (SUITE, passed, time.time() - t)); done()
