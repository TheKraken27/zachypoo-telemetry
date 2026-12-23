"""pip install lupa pillow ; python tests/test_ztelem.py [name filter]

Every test runs on its own mock radio, once per Lua version, in parallel processes.
"""
import math, os, random, sys, time, traceback
from concurrent.futures import ProcessPoolExecutor, as_completed
from radio import AP, EV, ROOT, TAP, Radio, crsf, crsf_text, sport

HOME = (47.397742, 8.545594)


def near(a, b, tol, what=""):
    assert a is not None and abs(a - b) <= tol, f"{what}: got {a}, wanted {b} +/- {tol}"


def eq(a, b):
    assert a == b, f"got {a!r}, wanted {b!r}"


def fly_ap(r, link="crsf", frame=1, mode=11, armed=True, volt=15.6, extra=(), multi=False):
    """ArduPilot passthrough for a few seconds."""
    def feed(i):
        ps = [AP.param(1, frame), AP.status(mode, armed, thr=55), AP.attitude(12, -5), AP.velyaw(-1.5, 18.3, 271),
              AP.gps(14, 6, 0.8, 520), AP.batt(volt, 12.4, 830), AP.home(1234, 87.5, 135), AP.waypoint(4, 350, 90),
              AP.wind(210, 6.2), AP.param(6, 3), *extra]
        if link == "sport":
            r.queue += [sport(p, signed=r.lua == "5.3") for p in ps]
        elif multi:
            r.queue += [crsf(*ps[j:j + 3]) for j in range(0, len(ps), 3)]
        else:
            r.queue += [crsf(p) for p in ps]
    return r.run(4, 25, feed)


def check_ap(s):
    eq(s.fam, "ArduPilot"); eq(s.mode, "RTL"); eq(s.armed, True)
    near(s.roll, 12, .11, "roll"); near(s.pitch, -5, .11, "pitch"); near(s.yaw, 271, .2, "yaw")
    near(s.vs, -1.5, .05, "vs"); near(s.gs, 18, .51, "gs"); near(s.volt, 15.6, .01, "volt")
    near(s.curr, 12, .51, "curr"); eq(s.mah, 830); eq(s.sats, 14); eq(s.fix, 6)
    near(s.hdist, 1230, 5, "home dist"); near(s.alt, 87.5, .1, "alt"); near(s.hbrg, 135, 3, "home bearing")
    eq(s.wp, 4); near(s.wpdist, 350, 1, "wp dist"); near(s.thr, 55, 2, "throttle")
    near(s.wdir, 210, 3, "wind dir"); near(s.wspd, 6.2, .1, "wind")


# ------------------------------------------------------------ ArduPilot
def test_ap_crsf(lua):
    r = Radio(lua); r.core(); check_ap(fly_ap(r))


def test_ap_crsf_multi(lua):
    r = Radio(lua); r.core(); s = fly_ap(r, multi=True); check_ap(s); assert not s.bridge


def test_ap_sport(lua):
    r = Radio(lua, crsf=False); r.core(); check_ap(fly_ap(r, "sport"))


def test_ap_modes(lua):
    want = {1: {5: "FlyByWireA", 10: "Auto", 19: "QLoiter", 26: "AutoLand", 27: "Glide"},
            2: {0: "Stabilize", 5: "Loiter", 9: "Land", 16: "PosHold", 21: "SmartRTL", 28: "Turtle"},
            10: {4: "Hold", 10: "Auto", 15: "Guided"}, 7: {3: "Loiter"}, 20: {18: "QHover"}}
    for frame, modes in want.items():
        for m, name in modes.items():
            r = Radio(lua); r.core(); eq(fly_ap(r, frame=frame, mode=m).mode, name); r.close()


def test_ap_text_sport(lua):
    r = Radio(lua, crsf=False); r.core(); fly_ap(r, "sport")
    for sev, msg in ((3, "Bad compass health"), (6, "Mission: 4 WP"), (1, "Land"), (5, "Four"), (4, "abc")):
        r.queue += [sport(p, lua == "5.3") for p in AP.text(sev, msg)]
        s = r.run(1)
        m = s.msgs[s.msgN - 1]
        eq((m.text, m.sev), (msg, sev))


def test_ap_text_crsf(lua):
    r = Radio(lua); r.core(); fly_ap(r)
    r.queue += [crsf_text(2, "Crash: Disarming")] * 3
    s = r.run(1); m = s.msgs[s.msgN - 1]
    eq((m.text, m.sev, m.n), ("Crash: Disarming", 2, 3))


def test_ap_high_voltage(lua):
    """12S+: the packet wraps at 51.2 V. A wrong guess would show a full pack as empty."""
    r = Radio(lua); r.sensor("RxBt", 58.2, "V"); r.core(); near(fly_ap(r, volt=58.3).volt, 58.3, .01, "crsf")
    r = Radio(lua, crsf=False).config(cells=14); r.core(); near(fly_ap(r, "sport", volt=58.3).volt, 58.3, .01, "sport")
    r = Radio(lua, crsf=False).config(cells=12); r.core(); near(fly_ap(r, "sport", volt=49.9).volt, 49.9, .01, "low")


def test_ap_negative(lua):
    r = Radio(lua); r.core()
    s = fly_ap(r, extra=[AP.home(12, -23.4, 350), AP.attitude(-170, 60), AP.velyaw(12.5, 45, 359, air=True)])
    near(s.alt, -23.4, .1, "alt"); near(s.roll, -170, .11, "roll"); near(s.pitch, 60, .11, "pitch")
    near(getattr(s, "as"), 45, .5, "airspeed"); near(s.hbrg, 350, 3, "bearing")


def test_ap_flags(lua):
    for kw, banner in ((dict(fs=True), "FAILSAFE"), (dict(ekf=True), "EKF ERROR"), (dict(batt_fs=True), "LOW BATTERY"),
                       (dict(fence=True, breach=True), "FENCE BREACH")):
        r = Radio(lua); r.core(); fly_ap(r, extra=[AP.status(11, True, **kw)]); eq(r.C.banner(), banner); r.close()


def test_ap_without_passthrough(lua):
    """RC_OPTIONS bit 8 not set: only plain CRSF sensors arrive."""
    r = Radio(lua); std(r, "FBWA*"); r.core(); s = r.run(7)
    eq((s.fam, s.mode, s.armed), ("ArduPilot", "FBWA", False)); near(s.pitch, 5, .1, "pitch")
    r.sensor("FM", "RTL "); s = r.run(2); eq((s.mode, s.armed), ("RTL", True))
    r = Radio(lua); std(r, "FBWA"); r.core(); s = r.run(3); eq(s.armed, None)       # never guess


def test_stale(lua):
    """Radio link alive, autopilot silent: must not pass old numbers off as live."""
    r = Radio(lua); r.core(); fly_ap(r); eq(r.C.banner(), None)
    r.run(7); eq(r.C.banner(), "AUTOPILOT DATA STOPPED")
    r.rssi = 0; r.run(1); eq(r.C.banner(), "NO TELEMETRY")
    r.rssi = 90; fly_ap(r); eq(r.C.banner(), None)


# ------------------------------------------------------------ plain sensors: PX4 and INAV
def std(r, fm, pitch=5, lat=HOME[0], lon=HOME[1], alt=488, volt=16.2):
    rad = math.radians
    r.sensor("RxBt", volt, "V"); r.sensor("Curr", 9.5, "A"); r.sensor("Capa", 420, "mah"); r.sensor("Bat%", 76, "pct")
    r.sensor("GPS", (lat, lon)); r.sensor("GSpd", 36.0, "kmh"); r.sensor("Hdg", 90.0, "deg")
    r.sensor("GAlt", alt, "m"); r.sensor("Sats", 13)
    r.sensor("Ptch", rad(pitch), "rad"); r.sensor("Roll", rad(-20), "rad"); r.sensor("Yaw", rad(-90), "rad")
    r.sensor("FM", fm)


def test_px4_crsf(lua):
    r = Radio(lua); std(r, "Altitude"); r.core(); s = r.run(7)
    eq((s.fam, s.mode, s.armed), ("PX4", "Altitude", None)); eq(r.C.armText(), "ARM ?")
    near(s.gs, 10, .01, "speed"); near(s.roll, -20, .1, "roll"); near(s.pitch, 5, .1, "pitch"); near(s.yaw, 270, .1, "yaw")
    near(s.alt, 0, .01, "height above home"); eq(s.pct, 76)
    r.sensor("GPS", (HOME[0] + .001, HOME[1] + .001)); r.sensor("GAlt", 538, "m"); r.sensor("FM", "Mission")
    s = r.run(2)
    eq(s.mode, "Mission"); near(s.alt, 50, .01, "alt")
    near(s.hdist, 134.4, 1.5, "dist"); near(s.hbrg, 214.1, 1, "bearing")


def test_px4_modes(lua):
    for m in ("Manual", "Altitude Cruise", "Position", "Cruise", "Return", "Auto", "Acro", "Terminate", "Offboard", "Stabilized"):
        r = Radio(lua); std(r, m); r.core(); s = r.run(1); eq((s.fam, s.mode), ("PX4", m)); r.close()


def test_px4_arm_switch(lua):
    r = Radio(lua).config(armsw="sf down"); std(r, "Position"); r.core()
    eq(r.run(7).armed, False)
    r.switches["sf"] = 1024; s = r.run(10); eq(s.armed, True); near(s.flight, 9.5, 1.1, "timer")
    assert "armed" in r.played


def test_px4_sport(lua):
    def feed(i):
        r.queue.append(sport((0x5000, 128 + 3))); r.queue.append(sport((0x5001, 11 * 10 + 3)))
    r = Radio(lua, crsf=False); r.sensor("VFAS", 15.9, "V"); r.sensor("Fuel", 64, "pct"); r.core()
    s = r.run(5, 25, feed)
    eq((s.fam, s.mode, s.sats, s.fix, s.pct), ("PX4", "Mission", 11, 3, 64)); eq(s.roll, None); eq(s.msgN, 0)


def test_ap_sport_never_px4(lua):
    """ArduPilot text endings can look like PX4 mode packets."""
    def feed(i):
        r.queue += [sport((0x5000, 0x80)), sport(AP.status(10, True)), sport(AP.attitude(1, 1))]
    r = Radio(lua, crsf=False); r.core(); eq(r.run(6, 25, feed).fam, "ArduPilot")


def bridge(r, frame, custom_mode, armed=True):
    """ExpressLRS MAVLink mode: MAVLink.cpp + format_ap_status()"""
    r.queue += [crsf(AP.param(1, frame), AP.status(custom_mode, armed, temp=19)), crsf(AP.attitude(3, 4)),
                crsf(AP.gps(12, 3)), crsf(AP.home(40, 30, 10)), crsf(AP.batt(15, 5, 100))]


def test_px4_elrs_mavlink(lua):
    px4_mission = 4 << 16 | 4 << 24
    r = Radio(lua); r.core(); s = r.run(5, 50, lambda i: bridge(r, 2, px4_mission))
    eq(s.mode, "Stabilize?")                                     # never a confident wrong mode
    assert any("PX4" in s.msgs[i].text for i in range(s.msgN)), "no hint shown"
    r = Radio(lua).config(fw=3); r.core(); s = r.run(5, 50, lambda i: bridge(r, 2, px4_mission))
    eq((s.fam, s.mode, s.armed), ("PX4", "PX4 mode n/a", True)); near(s.alt, 30, .1, "alt")


def test_ap_elrs_mavlink(lua):
    r = Radio(lua); r.core(); s = r.run(3, 50, lambda i: bridge(r, 1, 10)); eq(s.mode, "Auto")
    s = r.run(3, 50, lambda i: bridge(r, 1, 0)); eq(s.mode, "Manual")          # proven ArduPilot by now
    r = Radio(lua).config(fw=2); r.core(); eq(r.run(3, 50, lambda i: bridge(r, 1, 0)).mode, "Manual")


def test_inav_crsf(lua):
    r = Radio(lua); std(r, "OK", pitch=5, alt=0); r.core(); s = r.run(7)
    eq((s.fam, s.mode, s.armed), ("INAV", "Ready", False))
    near(s.pitch, -5, .1, "INAV sends nose down as positive")
    for fm, mode in (("ANGL", "Angle"), ("CRUZ", "Cruise"), ("WP", "Mission"), ("RTH", "RTH"), ("MANU", "Manual"), ("LOTR", "Loiter")):
        r.sensor("FM", fm); r.sensor("GAlt", 42, "m"); s = r.run(1); eq((s.mode, s.armed), (mode, True))
    near(s.alt, 42, .01, "alt"); r.sensor("FM", "!FS!"); r.run(1); eq(r.C.banner(), "FAILSAFE")
    r.sensor("FM", "!ERR"); s = r.run(1); eq((s.mode, s.armed), ("Not Ready", False))


def test_inav_sport(lua):
    r = Radio(lua, crsf=False); r.core()
    for k, v in {"0430": 85, "0440": -150, "0480": 3917}.items(): r.sensor(k, v)
    for v, mode, armed in ((11, "Ready", False), (12, "Not Ready", False), (15, "Angle", True), (1215, "RTH", True),
                           (2215, "Mission", True), (8215, "Cruise", True), (8015, "Course Hold", True), (415, "Pos Hold", True),
                           (45, "Manual", True), (40015, "Failsafe", True), (5, "Acro", True)):
        r.sensor("0470", v); s = r.run(1); eq((s.fam, s.mode, s.armed), ("INAV", mode, armed))
    s = r.run(1); eq((s.sats, s.fix), (17, 3)); near(s.pitch, -8.5, .01, "pitch"); near(s.roll, -15, .01, "roll")


# ------------------------------------------------------------ position, alerts, settings
def test_garbage_packets(lua):
    """Corrupt or unknown packets must never stop the script."""
    rnd = random.Random(7); r = Radio(lua); r.core(); g = lambda n: bytes(rnd.randrange(256) for _ in range(n))
    def feed(i):
        r.queue += [(rnd.choice((0x80, 0x7F, 0x29, 0x3A)), rnd.choice((b"", b"\xF0", b"\xF1", b"\xF2")) + g(rnd.randrange(60))) for _ in range(15)]
        r.queue += [crsf((0x5000 + rnd.randrange(16), rnd.randrange(1 << 32)))]
    r.run(60, 10, feed)
    r = Radio(lua, crsf=False); r.core()
    r.run(60, 10, lambda i: r.queue.extend(sport((0x5000 + rnd.randrange(256), rnd.randrange(1 << 32)), lua == "5.3") for _ in range(8)))


def test_no_rangefinder(lua):
    r = Radio(lua); r.core(); eq(fly_ap(r).rng, None); near(fly_ap(r, extra=[AP.attitude(0, 0, 450)]).rng, 4.5, .01)


def test_offset(lua):
    r = Radio(lua); C = r.core()
    n, e = C.offset(0, 179.999, 0, -179.999); near(e, 222.6, 1, "date line")
    n, e = C.offset(-33.9, 151.2, -33.91, 151.2); near(n, -1113, 1, "south")


def test_home_midflight(lua):
    """Radio restarted in the air: home comes from the autopilot, not from where the aircraft is now."""
    r = Radio(lua); std(r, "AUTO"); r.core(); s = fly_ap(r)
    n, e = r.C.offset(s.lat, s.lon, s.hlat, s.hlon)
    near(math.hypot(n, e), 1230, 15, "dist"); near(math.degrees(math.atan2(e, n)), 135, 3, "bearing")


def test_trail_bounded(lua):
    r = Radio(lua); std(r, "Mission"); r.core()
    def feed(i): r.sensor("GPS", (HOME[0] + i * 2e-4, HOME[1]))
    s = r.run(200, 50, feed); assert 25 <= s.trail.n <= 60, s.trail.n
    assert len(list(s.trail.values())) <= 122


def test_low_battery(lua):
    r = Radio(lua); r.core(); fly_ap(r, volt=16.0); r.played.clear()
    r.run(2, 25, lambda i: r.queue.append(crsf(AP.batt(13.2, 60, 900))) or r.queue.append(crsf(AP.status(10, True))))
    assert "lowbat" not in r.played, "short sag must stay quiet"
    def feed(i): r.queue.extend([crsf(AP.batt(13.2, 20, 900)), crsf(AP.status(10, True))])
    r.run(8, 25, feed); eq(r.played.count("lowbat"), 1); r.run(20, 25, feed); eq(r.played.count("lowbat"), 2)


def test_voice(lua):
    r = Radio(lua); std(r, "Position"); r.core(); r.run(2); r.played.clear()
    r.sensor("FM", "Return"); r.run(1); eq(r.played, ["rtl"])
    r.sensor("FM", "Offboard"); n = r.tones; r.run(1); eq(r.played, ["rtl"]); assert r.tones > n, "no beep for a mode without a voice"
    r = Radio(lua).config(sound=3); r.core(); fly_ap(r); fly_ap(r, mode=5); eq((r.played, r.tones), ([], 0))


def test_voice_files_exist(lua):
    import re
    src = (ROOT / "SDCARD/SCRIPTS/ZTELEM/core.lua").read_text()
    names = set(re.findall(r'say\("(\w+)"', src)) | {"gpsfix", "gpsnofix"} | set(re.findall(r'= "(\w+)"', src.split("MODE_WAV = {")[1].split("}")[0]))
    for n in names: assert (ROOT / f"SDCARD/SCRIPTS/ZTELEM/en/{n}.wav").exists(), n


def test_config(lua):
    r = Radio(lua).config(fw=99, cells="x", clow=36, armsw="sa up"); C = r.core(); r.run(.2)
    eq((C.cfg.fw, C.cfg.cells, C.cfg.clow, C.cfg.armsw), (1, 0, 36, "sa up"))


def test_model_change(lua):
    r = Radio(lua); r.core(); fly_ap(r); r.name = "Other/Plane"; s = r.run(1); eq((s.mode, s.volt, r.C.model), (None, None, "Other_Plane"))


def test_listen_only(lua):
    """Nothing in the project may transmit to the aircraft."""
    for f in (ROOT / "SDCARD").rglob("*.lua"):
        t = f.read_text(encoding="utf8")
        assert "sportTelemetryPush" not in t, f
        eq(t.count("crossfireTelemetryPush"), 2 if f.name == "core.lua" else 0)
    r = Radio(lua); sent = []
    r.L.globals().crossfireTelemetryPush = lambda *a: sent.append(a) or True
    r.core(); fly_ap(r); assert sent and all(a == () for a in sent)


# ------------------------------------------------------------ missions
WPL = "QGC WPL 110\r\n0\t1\t0\t16\t0\t0\t0\t0\t47.397742\t8.545594\t488.0\t1\r\n1\t0\t3\t22\t15\t0\t0\t0\t0\t0\t50\t1\r\n" + "".join(
    f"{i}\t0\t3\t16\t0.00000000\t0\t0\t0\t{47.398 + i * .001:.8f}\t{8.546 + (i % 3) * .002:.8f}\t100.000000\t1\r\n" for i in range(2, 9)) + "9\t0\t3\t178\t0\t15\t0\t0\t0\t0\t0\t1\n10\t0\t3\t21\t0\t0\t0\t0\t47.3977\t8.5455\t0\t1"


def qgc_plan():
    import json
    def item(i, cmd, lat, lon):
        return dict(AMSLAltAboveTerrain=None, Altitude=50, AltitudeMode=1, autoContinue=True, command=cmd, doJumpId=i, frame=3,
                    params=[0, 0, 0, None, lat, lon, 50], type="SimpleItem")
    survey = {"TransectStyleComplexItem": {"CameraCalc": {"AdjustedFootprintFrontal": 25}, "Items": [item(i, 16, 47.41 + i * .001, 8.55) for i in range(4, 7)],
              "VisualTransectPoints": [[47.1, 8.1], [47.2, 8.2]], "version": 1}, "polygon": [[47.4, 8.5], [47.5, 8.6]], "type": "ComplexItem"}
    return json.dumps(dict(fileType="Plan", geoFence=dict(circles=[], polygons=[dict(polygon=[[47.3, 8.4], [47.3, 8.6]])], version=2), groundStation="QGroundControl",
        mission=dict(cruiseSpeed=15, firmwareType=12, items=[item(1, 22, 47.398, 8.546), item(2, 16, 47.4, 8.547), item(3, 178, 0, 0), survey, item(7, 21, 47.3977, -8.5455)],
        plannedHomePosition=[47.397742, 8.545594, 488], vehicleType=2, version=2), rallyPoints=dict(points=[], version=2), version=1), indent=4)


INAV = """<?xml version="1.0" encoding="utf-8"?><mission><version value="2.3-pre8"/><mwp cx="8.5" cy="47.4" home-x="8.5" home-y="47.4" zoom="14"/>
<missionitem no="1" action="WAYPOINT" lat="47.3990000" lon="8.5460000" alt="50" parameter1="0" parameter2="0" parameter3="0" flag="0"></missionitem>
<missionitem no="2" action="JUMP" lat="0.0000000" lon="0.0000000" alt="0" parameter1="1" parameter2="2" parameter3="0" flag="0"/>
<missionitem no="3" action="POSHOLD_TIME" lat="47.4010000" lon="-8.5480000" alt="60" parameter1="30" parameter2="0" parameter3="0" flag="0"/>
<missionitem no="4" action="RTH" lat="0" lon="0" alt="0" parameter1="1" parameter2="0" parameter3="0" flag="165"/></mission>"""


def mission(r, name, text):
    (r.sd / "SCRIPTS/ZTELEM/MISSION" / name).write_bytes(text.encode())
    M = r.load("/SCRIPTS/ZTELEM/mission.lua")(); m = M.open(r.name); n = 0
    while m and m.loading:
        M.step(m); n += 1; assert n < 5000
    return m and [(round(m[i * 3 + 1], 6), round(m[i * 3 + 2], 6), m[i * 3 + 3]) for i in range(m.n)]


def test_mission_planner_file(lua):
    p = mission(Radio(lua), "Test Plane.waypoints", WPL); eq([x[2] for x in p], [2, 3, 4, 5, 6, 7, 8, 10]); eq(p[0][:2], (47.4, 8.55)); eq(p[-1][:2], (47.3977, 8.5455))


def test_qgc_file(lua):
    p = mission(Radio(lua), "mission.plan", qgc_plan()); eq([x[2] for x in p], [1, 2, 4, 5, 6, 7]); eq(p[3][:2], (47.415, 8.55)); eq(p[-1][:2], (47.3977, -8.5455))
    import json; p2 = mission(Radio(lua), "mission.plan", json.dumps(json.loads(qgc_plan()), separators=(",", ":"))); eq(p2, p)


def test_inav_file(lua):
    p = mission(Radio(lua), "mission.mission", INAV); eq(p, [(47.399, 8.546, 1), (47.401, -8.548, 3)])


def mcs_plan(n=2, indent=2):
    """MCS crates/mcs-mission/src/missionfile.rs: serde writes the fields in this order."""
    import json
    def row(cmd, x, y, **kw): return dict(command=cmd, frame=3, param1=0.0, param2=0.0, param3=0.0, param4=0.0, x=x, y=y, z=50.0, autocontinue=True, **kw)
    rows = [row(22, 0.0, 0.0), row(16, -35.36, 149.16, survey=1), row(177, 0.0, 0.0), row(16, -35.3712345, 149.17, locks=["pos", "alt"])]
    rows += [row(16, -35.3 - i * 1e-3, 149.1) for i in range(n - 2)]
    return json.dumps(dict(format="mcs-mission", version=1, generator="MCS test", name='Field "3"', notes='tricky "mission": [ {"command": 16, "x": 1, "y": 2} ' + "long " * 400,
        home=row(16, -35.3632621, 149.1652374, locks=["bearing"]), mission=rows, fence=[row(5001, -35.1, 149.0)], rally=[row(5100, -35.2, 149.0)],
        surveys=[dict(id=1, polygon=[dict(x=1.0, y=2.0)])], overlays=[], gcs=dict(home=True, points=[]), mission2=[row(16, 5, 5)]), indent=indent) + "\n"


def test_mcs_file(lua):
    for indent in (2, None):
        p = mission(Radio(lua), "mission.mission", mcs_plan(indent=indent))
        eq([x[2] for x in p], [2, 4]); near(p[1][0], -35.3712345, 1e-6); eq(p[0], (-35.36, 149.16, 2))
    eq(len(mission(Radio(lua), "mission.mission", mcs_plan(150))), 100)
    eq(mission(Radio(lua), "Test Plane.waypoints", "QGC WPL 110\n0\t1\t0\t16\t0\t0\t0\t0\t41.85\t-87.6\t181\t1\n1\t0\t0\t5001\t5\t0\t0\t0\t41.86\t-87.61\t0\t0\n"), [])   # a geofence file


def test_bad_missions(lua):
    rnd = random.Random(1); r = Radio(lua)
    eq(mission(r, "nothing.xyz", "x"), None)
    for ext in ("waypoints", "plan", "mission"):
        for junk in ("", "\0" * 3000, "[" * 5000, '"params": [' * 300, "".join(chr(rnd.randrange(32, 126)) for _ in range(4000)), qgc_plan()[:900], WPL[:200], mcs_plan()[:3300], "{" + '"mission": [' * 200):
            r = Radio(lua); mission(r, "mission." + ext, junk); r.close()


# ------------------------------------------------------------ screens
def widget(r, page=1):
    w = r.load("/WIDGETS/ZTelem/main.lua")()
    zone = r.L.table(x=0, y=0, w=r.size[0], h=r.size[1])
    data = w.create(zone, r.L.table(Page=page, NextPage=0))
    return w, data


STATES = ("empty", "ap", "px4", "inverted", "steep")


def feed_state(r, state):
    if state == "empty": r.rssi = 0; return lambda i: None
    std(r, "Mission" if state == "px4" else "AUTO")
    def feed(i):
        r.sensor("GPS", (HOME[0] + .004 * math.sin(i / 20), HOME[1] + .006 * math.cos(i / 20)))
        if state == "px4": return
        roll, pitch = {"ap": (25, 8), "inverted": (179, -40), "steep": (90, 88)}[state]
        r.queue.extend([crsf(AP.param(1, 1), AP.status(10, True, thr=60), AP.attitude(roll, pitch)), crsf(AP.velyaw(2, 21, i * 3 % 360), AP.gps(15, 4), AP.batt(15.1, 14, 900)),
                        crsf(AP.home(420, 88, 200), AP.waypoint(5, 240, 80), AP.wind(100, 5))])
        if i % 10 == 0: r.queue.append(crsf_text(i // 10 % 7, "Reached waypoint #%d at a rather long distance" % i))
    return feed


def screen_case(lua, size, opentx=False):
    for state in STATES:
        r = Radio(lua, size, opentx=opentx)
        (r.sd / "SCRIPTS/ZTELEM/MISSION/mission.waypoints").write_text(WPL)
        w, d = widget(r); feed = feed_state(r, state); cost = {}
        r.run(8, 25, feed, lambda: w.background(d))
        for page in range(1, 5):
            d.page = page
            for _ in range(12):
                feed(_ + 40); r.now += 25; r.clear()
                cost[page] = max(cost.get(page, 0), r.L.globals().measured(w.refresh, d, None))
            for x, y, tw, th, t in r.texts:
                assert x >= -1 and y >= -1 and x + tw <= size[0] + 2 and y + th <= size[1] + 3, f"{state} p{page} text off screen: {t!r} {x, y, tw, th} on {size}"
        assert max(cost.values()) < 16000, f"{state}: instructions per page {cost}, 20000 allowed"
        r.close()


def test_color_480x272(lua): screen_case(lua, (480, 272))
def test_color_480x320(lua): screen_case(lua, (480, 320))
def test_color_320x480(lua): screen_case(lua, (320, 480))
def test_color_320x240(lua): screen_case(lua, (320, 240))
def test_color_800x480(lua): screen_case(lua, (800, 480))
def test_color_tile_225x98(lua): screen_case(lua, (225, 98))
def test_color_tile_180x70(lua): screen_case(lua, (180, 70))
def test_color_tile_70x39(lua): screen_case(lua, (70, 39))
def test_color_tile_392x170(lua): screen_case(lua, (392, 170))
def test_color_tile_460x50(lua): screen_case(lua, (460, 50))


def test_opentx_color(lua):
    if lua == "5.2": screen_case(lua, (480, 272), opentx=True)


def hud_stress(lua, size, opentx=False):
    """Every field filled in, any attitude: the HUD must stay well under the radio's 20,000."""
    rnd = random.Random(5); r = Radio(lua, size, opentx=opentx); w, d = widget(r); std(r, "AUTO"); worst = 0
    for name, v in (("Bat%", 12), ("Curr", 14.2), ("VSpd", -3.4), ("ASpd", 22.2), ("Capa", 900)): r.sensor(name, v)
    for i in range(300):
        a = (180, 90) if i % 2 else (40, 20)
        r.sensor("GPS", (HOME[0] + .004 * math.sin(i / 20), HOME[1] + .006 * math.cos(i / 20)))
        r.queue.extend([crsf(AP.param(1, 1), AP.status(10, True, thr=60), AP.attitude(rnd.uniform(-a[0], a[0]), rnd.uniform(-a[1], a[1]))),
                        crsf(AP.velyaw(2, 21, rnd.randrange(360)), AP.gps(15, 4), AP.batt(13.1, 14, 900)),
                        crsf(AP.home(rnd.randrange(9000), 88, 200), AP.waypoint(5, 240, 80), AP.wind(100, 5))])
        if i % 7 == 0: r.queue.append(crsf_text(i % 8, "Reached waypoint #%d at a rather long distance" % i))
        r.now += rnd.choice((5, 10, 25)); r.clear()
        worst = max(worst, r.L.globals().measured(w.refresh, d, None))
    assert worst < 18000, f"{worst} instructions, 20000 allowed"
    r.close()


def test_hud_stress_landscape(lua): hud_stress(lua, (480, 272))
def test_hud_stress_portrait(lua): hud_stress(lua, (320, 480))
def test_hud_stress_opentx(lua):
    if lua == "5.2": hud_stress(lua, (480, 272), opentx=True)


def test_worst_map(lua):
    """100 waypoints and a full trail must still fit in the CPU budget."""
    r = Radio(lua, (800, 480)); std(r, "Mission")
    rows = "".join(f"{i}\t0\t3\t16\t0\t0\t0\t0\t{47.39 + (i // 10) * .002}\t{8.54 + (i % 10) * .003}\t50\t1\n" for i in range(1, 140))
    (r.sd / "SCRIPTS/ZTELEM/MISSION/mission.waypoints").write_text("QGC WPL 110\n" + rows)
    w, d = widget(r, 2); most = 0
    def move(i): r.sensor("GPS", (HOME[0] + .01 * math.sin(i / 60), HOME[1] + .01 * math.cos(i / 47)))
    w.refresh(d); r.run(120, 25, move, lambda: w.background(d))         # fill the trail without drawing
    for i in range(480, 560):                                           # 80 frames: loads the file, trail grows and thins
        move(i); r.now += 25; r.clear(); most = max(most, r.L.globals().measured(w.refresh, d, None))
    assert r.shows("100+ waypoints"); assert most < 18000, f"{most} instructions, 20000 allowed"


def test_widget_controls(lua):
    r = Radio(lua); w, d = widget(r); touch = r.L.table(x=400, y=100)
    w.refresh(d, 0); eq(d.page, 1); w.refresh(d, EV["NEXT_PAGE"]); eq(d.page, 2); w.refresh(d, TAP, touch); eq(d.page, 3)
    w.refresh(d, EV["PREV_PAGE"]); eq(d.page, 2)
    for _ in range(3): w.refresh(d, EV["NEXT"])
    eq(d.page, 1)
    r.switches["sa"] = -1024; d.options.NextPage = "sa"; w.refresh(d); r.switches["sa"] = 1024; w.refresh(d); w.refresh(d); eq(d.page, 2)


def bw_case(lua, size, crsf_link=True):
    for state in STATES:
        r = Radio(lua, size, color=False)
        (r.sd / "SCRIPTS/ZTELEM/MISSION/mission.waypoints").write_text(WPL)
        t = r.load("/SCRIPTS/TELEMETRY/ztelem.lua")(); t.init(); feed = feed_state(r, state)
        r.run(8, 25, feed, t.background)
        for page in range(4):
            for i in range(12):
                feed(i + 40); r.now += 25; t.run(0)
            for x, y, tw, th, s in r.texts:
                assert x >= 0 and y >= 0 and x + tw <= size[0] + 1 and y + th <= size[1] + 2, f"{state} page {page + 1}: {s!r} at {x, y, tw, th}"
            t.run(EV["NEXT_PAGE"])
        r.close()


def test_bw_128x64(lua): bw_case(lua, (128, 64))
def test_bw_212x64(lua): bw_case(lua, (212, 64))


def test_bw_memory(lua):
    r = Radio(lua, (128, 64), color=False); kb = lambda: (r.L.execute("collectgarbage()"), r.L.eval("(collectgarbage('count'))"))[1]
    base = kb(); t = r.load("/SCRIPTS/TELEMETRY/ztelem.lua")(); t.init(); feed = feed_state(r, "ap"); r.run(20, 25, feed, t.background)
    for _ in range(5): t.run(0); t.run(EV["NEXT_PAGE"])
    used = kb() - base; r.run(60, 25, feed, t.background); later = kb() - base
    assert used < 220, f"{used:.0f} KB (64-bit PC; a radio needs roughly half)"
    assert later < used + 40, f"memory grows: {used:.0f} -> {later:.0f} KB"


def test_horizon_direction(lua): horizon(lua, False)


def test_horizon_direction_opentx(lua):
    if lua == "5.2": horizon(lua, True)


def horizon(lua, opentx):
    """Getting this backwards is dangerous, so check actual pixels."""
    def brown(r, x, y): p = r.image.getpixel((x, y)); return p[0] > p[2]
    for roll, pitch, ground in ((0, 0, "bottom"), (60, 0, "right"), (-60, 0, "left"), (180, 0, "top")):
        r = Radio(lua, (480, 272), opentx=opentx); w, d = widget(r)
        r.run(3, 25, lambda i: r.queue.append(crsf(AP.attitude(roll, pitch))), lambda: w.background(d)); r.clear(); w.refresh(d)
        spots = dict(top=(200, 60), bottom=(200, 210), left=(125, 160), right=(350, 160)); got = {k: brown(r, *p) for k, p in spots.items()}
        opposite = dict(top="bottom", bottom="top", left="right", right="left")
        assert got[ground] and not got[opposite[ground]], f"roll {roll}: ground seen at {got}"; r.close()
    share = {}
    for pitch in (-20, 0, 20):
        r = Radio(lua, (480, 272), opentx=opentx); w, d = widget(r)
        r.run(3, 25, lambda i: r.queue.append(crsf(AP.attitude(0, pitch))), lambda: w.background(d)); r.clear(); w.refresh(d)
        share[pitch] = sum(brown(r, 170, y) for y in range(40, 230)); r.close()
    assert share[-20] > share[0] > share[20], f"nose down must show more ground: {share}"


def test_setup_tool(lua):
    for size, color in (((128, 64), False), ((212, 64), False), ((480, 272), True), ((480, 320), True), ((320, 240), True)):
        r = Radio(lua, size, color=color); t = r.load("/SCRIPTS/TOOLS/ZTelemSetup.lua")(); t.init()
        eq(t.run(0), 0); t.run(EV["ENTER"]); t.run(EV["NEXT"]); t.run(EV["NEXT"]); t.run(EV["ENTER"]); t.run(0); assert r.shows("PX4")
        t.run(EV["NEXT"]); t.run(EV["NEXT"]); t.run(EV["ENTER"]); t.run(EV["NEXT"]); eq(t.run(EV["EXIT"]), 0); eq(t.run(EV["EXIT"]), 1)
        for _ in range(12): t.run(EV["NEXT"])
        for x, y, tw, th, s in r.texts: assert x >= 0 and x + tw <= size[0] + 1 and y + th <= size[1] + 2, (s, x, y, tw, th, size)
        r.core(); r.run(.2); eq((r.C.cfg.fw, r.C.cfg.armsw), (3, "sa up")); r.close()


# ------------------------------------------------------------ runner
def short():
    e = sys.exc_info()
    where = [f"{os.path.basename(f.filename)}:{f.lineno}" for f in traceback.extract_tb(e[2]) if f.filename.endswith(".py")]
    return f"  {' > '.join(where[1:])}\n  {e[0].__name__}: {str(e[1])[:300]}"


def one(name, lua):
    t = time.time()
    try: globals()[name](lua); return name, lua, None, time.time() - t
    except BaseException: return name, lua, short(), time.time() - t


if __name__ == "__main__":
    want = sys.argv[1] if len(sys.argv) > 1 else ""
    jobs = [(n, l) for n in list(globals()) if n.startswith("test_") and want in n for l in ("5.2", "5.3")]
    jobs.sort(key=lambda j: not any(k in j[0] for k in ("color", "bw_", "bad_")))           # long ones first
    bad, t0 = 0, time.time()
    with ProcessPoolExecutor(max(1, min(8, (os.cpu_count() or 2) - 2))) as pool:
        done = [f.result() for f in as_completed([pool.submit(one, *j) for j in jobs])]
    for name, lua, err, dt in sorted(done):
        if err: bad += 1; print(f"FAIL {name} (Lua {lua})\n{err}")
    slow = max(done, key=lambda d: d[3])
    print(f"{len(done) - bad} of {len(done)} passed in {time.time() - t0:.1f} s (slowest {slow[0]} {slow[3]:.1f} s)")
    sys.exit(bad > 0)
