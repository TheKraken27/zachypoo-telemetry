"""Draws the README pictures by running the real scripts on the mock radio.  python tests/screenshots.py"""
import math
from concurrent.futures import ProcessPoolExecutor
from PIL import Image
from radio import AP, EV, ROOT, Radio, crsf, crsf_text
from test_ztelem import HOME, WPL, std, widget

OUT = ROOT / "docs/images"
MSGS = [(6, "ArduPlane V4.6.0"), (6, "EKF3 IMU0 is using GPS"), (5, "Mission: 1 Takeoff"), (4, "Airspeed sensor noisy"),
        (6, "Reached waypoint #3 dist 12m"), (6, "Mission: 4 WP")]


def fly(r, kind, tick):
    std(r, {"ap": "AUTO", "px4": "Mission", "inav": "CRUZ"}[kind], pitch=-6 if kind == "inav" else 6, alt=575 if kind == "px4" else 0, volt=15.3)
    (r.sd / "SCRIPTS/ZTELEM/MISSION/mission.waypoints").write_text(WPL)
    def feed(i):
        a = min(i, 150) / 150 * 4.2
        r.sensor("GPS", (HOME[0] + .0045 * (1 - math.cos(a)) * .8, HOME[1] + .004 * math.sin(a)))
        if kind == "ap":
            r.queue += [crsf(AP.param(1, 1), AP.status(10, True, thr=58), AP.attitude(22, 6)),
                        crsf(AP.velyaw(1.4, 19.6, 305), AP.velyaw(1.4, 22.1, 305, air=True), AP.gps(15, 6, 0.7)),
                        crsf(AP.batt(15.3, 17.8, 1840), AP.home(612, 96.4, 188), AP.waypoint(5, 143, 20)), crsf(AP.wind(240, 5.4))]
            if i % 25 == 0 and i // 25 < len(MSGS): r.queue.append(crsf_text(*MSGS[i // 25]))
    if kind == "px4":
        r.config(armsw="sf up"); r.sensor("GAlt", 488, "m")
        r.run(7, 25, lambda i: None, tick); r.sensor("GAlt", 575, "m")
    r.run(50, 25, feed, tick)


def color(job):
    name, size, kind, page, opentx = job
    r = Radio("5.2" if opentx else "5.3", size, opentx=opentx); w, d = widget(r, page)
    fly(r, kind, lambda: w.background(d))
    for _ in range(12): r.now += 25; r.clear(); w.refresh(d)
    r.image.save(OUT / f"{name}.png"); r.close()


def mono(job):
    name, size, kind, page = job
    r = Radio("5.2", size, color=False); t = r.load("/SCRIPTS/TELEMETRY/ztelem.lua")(); t.init(); fly(r, kind, t.background)
    for _ in range(page - 1): t.run(EV["NEXT_PAGE"])
    for _ in range(12): r.now += 10; t.run(0)
    r.image.resize((size[0] * 3, size[1] * 3), Image.NEAREST).save(OUT / f"{name}.png"); r.close()


def setup(job):
    name, size, col = job
    r = Radio("5.3", size, color=col); t = r.load("/SCRIPTS/TOOLS/ZTelemSetup.lua")(); t.init(); t.run(0)
    (r.image if col else r.image.resize((size[0] * 3, size[1] * 3), Image.NEAREST)).save(OUT / f"{name}.png"); r.close()


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    A, B = (480, 272), (480, 320)
    with ProcessPoolExecutor(8) as p:
        jobs = [p.submit(color, j) for j in (
            ("flight_ardupilot", A, "ap", 1, False), ("map_ardupilot", A, "ap", 2, False), ("messages", A, "ap", 3, False), ("details", A, "ap", 4, False),
            ("flight_px4", B, "px4", 1, False), ("flight_inav", B, "inav", 1, False), ("flight_portrait", (320, 480), "ap", 1, False),
            ("flight_320x240", (320, 240), "ap", 1, False), ("flight_opentx", A, "ap", 1, True), ("flight_800x480", (800, 480), "ap", 1, False), ("tile", (225, 98), "ap", 1, False))]
        jobs += [p.submit(mono, j) for j in (("bw_flight", (128, 64), "ap", 1), ("bw_map", (128, 64), "ap", 2), ("bw_messages", (128, 64), "ap", 3), ("bw_details", (128, 64), "ap", 4), ("bw_flight_212", (212, 64), "ap", 1))]
        jobs += [p.submit(setup, j) for j in (("setup", A, True), ("bw_setup", (128, 64), False))]
        [j.result() for j in jobs]
