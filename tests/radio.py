"""A mock EdgeTX/OpenTX radio, plus packet encoders written from each autopilot's own source.

It is stricter than a real radio: fractional coordinates, lines that leave the screen, and
string or table functions that some radios lack all raise an error.
"""
import functools, math, pathlib, shutil, struct, tempfile
import lupa.lua52, lupa.lua53
from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
LUA = {"5.2": lupa.lua52, "5.3": lupa.lua53}     # EdgeTX to 2.10 and OpenTX / EdgeTX 2.11+
EV = {k: i + 1 for i, k in enumerate(
    "EXIT NEXT PREV ENTER NEXT_PAGE PREV_PAGE NEXT_REPT PREV_REPT INC DEC INC_REPT DEC_REPT MENU ENTER_LONG".split())}
TAP = 50
MIDSIZE, DBLSIZE, SMLSIZE, INVERS, BLINK, RIGHT, FORCE = 0x200, 0x300, 0x100, 1, 2, 4, 8
COLOR_SIZE = {0: 20, SMLSIZE: 15, MIDSIZE: 28, DBLSIZE: 38}
UNITS = dict(V=1, A=2, kts=4, mps=5, kmh=7, m=9, pct=13, mah=14, deg=20, rad=21)


def signed(v):
    v &= 0xFFFFFFFF
    return v - 0x100000000 if v > 0x7FFFFFFF else v


# What the radio's own bit32 gives on EdgeTX 2.11+: signed 32-bit integers. It is native code
# there, so it is Python here and doesn't count as Lua instructions.
BIT32 = dict(extract=lambda v, o, n=1: ((v & 0xFFFFFFFF) >> o) & ((1 << n) - 1),
             lshift=lambda v, n: signed(v << n),
             bor=lambda *a: signed(functools.reduce(lambda x, y: x | y, a, 0)))


@functools.lru_cache(None)
def font(px):
    return ImageFont.load_default(px)


class Radio:
    def __init__(self, lua="5.2", size=(480, 272), color=True, opentx=False, crsf=True, name="Test Plane"):
        self.lua, self.size, self.color, self.opentx = lua, size, color, opentx
        self.crsf, self.name = crsf, name
        self.sd = pathlib.Path(tempfile.mkdtemp())
        shutil.copytree(ROOT / "SDCARD", self.sd, dirs_exist_ok=True,
                        ignore=shutil.ignore_patterns("*.wav"))
        for w in (ROOT / "SDCARD/SCRIPTS/ZTELEM/en").glob("*.wav"):
            (self.sd / "SCRIPTS/ZTELEM/en" / w.name).touch()
        self.now, self.rssi = 1000, 99
        self.sensors, self.switches = {}, {"sa": 1024, "sf": -1024}
        self.queue, self.played, self.tones = [], [], 0
        self.current = 0
        self.image = Image.new("RGB", size)
        self.texts = []
        self.start()

    def close(self):
        shutil.rmtree(self.sd, ignore_errors=True)

    def config(self, **kw):
        (self.sd / f"SCRIPTS/ZTELEM/CFG/{self.name}.txt").write_text(
            "".join(f"{k}={v}\n" for k, v in kw.items()))
        return self

    def sensor(self, name, value, unit=None):
        self.sensors[name] = (value, UNITS.get(unit, 0))

    # ------------------------------------------------------------ Lua environment
    def start(self):
        L = self.L = LUA[self.lua].LuaRuntime(unpack_returned_tuples=True)
        g = L.globals()
        g.SD = str(self.sd).replace("\\", "/")
        if self.lua == "5.3":
            g.bit32 = L.table_from(BIT32)
        L.execute("""
          local open, find, sd = io.open, string.find, SD
          io = { open = function(p, m) return open(sd .. p, (m or 'r') .. 'b') end,
                 close = function(f) f:close() end, read = function(f, n) return f:read(n) or '' end,
                 write = function(f, s) f:write(s) end }
          local hook = debug.sethook
          function measured(fn, ...)
            local n = 0
            hook(function() n = n + 10 end, '', 10); fn(...); hook()
            return n
          end
          local info = debug.getinfo
          function profile(fn, ...)    -- where they go: "file:line = count" by function
            local n = {}
            hook(function()
              local i = info(2, 'S'); local k = i.short_src .. ':' .. i.linedefined
              n[k] = (n[k] or 0) + 10
            end, '', 10); fn(...); hook()
            return n
          end
          function loadScript(p)
            local f = open(sd .. p, 'rb'); if not f then return nil, 'missing ' .. p end
            local s = f:read('*a'); f:close(); return assert(load(s, '@' .. p))
          end
          function mktable(...) return {...} end
          getmetatable('').__index = nil
          table, os, require, package, debug = nil
        """)
        g.getTime = lambda: self.now
        g.getRSSI = lambda: self.rssi
        g.model = L.table(getInfo=lambda: L.table(name=self.name))
        g.LCD_W, g.LCD_H = self.size
        g.playFile = lambda p: self.played.append(pathlib.Path(p).stem)
        g.playTone = lambda *a: setattr(self, "tones", self.tones + 1)
        g.playHaptic = lambda *a: None
        g.killEvents = lambda *a: None
        g.getFieldInfo = self.info
        g.getValue = self.value
        g.sportTelemetryPop = lambda: None if self.crsf or not self.queue else self.queue.pop(0)
        g.crossfireTelemetryPop = self.pop_crsf
        g.crossfireTelemetryPush = lambda *a: True if self.crsf else None
        for k, v in EV.items():
            g["EVT_VIRTUAL_" + k] = v
        g.EVT_TOUCH_TAP = TAP
        g.VALUE, g.SOURCE = 0, 1
        g.SOLID, g.DOTTED = 255, 85
        for k in ("SMLSIZE", "MIDSIZE", "DBLSIZE", "INVERS", "BLINK", "RIGHT"):
            g[k] = globals()[k]
        lcd = dict(clear=self.clear, drawText=self.text, drawLine=self.line,
                   drawFilledRectangle=self.rect, drawRectangle=self.frame)
        if self.color:
            if self.opentx:
                g.CUSTOM_COLOR = 1 << 16
                lcd["setColor"] = lambda i, c: setattr(self, "current", c)
                lcd["RGB"] = lambda r, gr, b: (r >> 3) << 11 | (gr >> 2) << 5 | b >> 3
            else:
                lcd["sizeText"] = lambda t, f=0, *a: self.measure(t, f)
                lcd["RGB"] = self.rgb
                lcd["drawFilledTriangle"] = self.triangle
        else:
            g.FORCE = FORCE
        g.lcd = L.table(**lcd)

    @staticmethod
    def whole(*values):                                     # in Python, so it costs the script nothing
        for v in values:
            assert isinstance(v, (int, float)) and v == v and v % 1 == 0, f"not a whole number: {v!r}"

    def rgb(self, r, g, b):
        v = ((r >> 3) << 11 | (g >> 2) << 5 | b >> 3) << 16 | 0x8000
        return v - (1 << 32) if v >= 1 << 31 else v        # negative, as on a real radio

    def info(self, n):
        if n in self.sensors:
            return self.L.table(id=n, name=n, unit=self.sensors[n][1])
        return self.L.table(id=n, name=n) if n in self.switches else None

    def value(self, n):
        v = self.sensors[n][0] if n in self.sensors else self.switches.get(n, 0)
        return self.L.table(lat=v[0], lon=v[1]) if isinstance(v, tuple) else v

    def pop_crsf(self):
        if not self.crsf or not self.queue:
            return None
        cmd, data = self.queue.pop(0)
        return cmd, self.L.globals().mktable(*data)

    # ------------------------------------------------------------ running scripts
    def load(self, path):
        return self.L.globals().loadScript(path)

    def core(self):
        self.C = self.load("/SCRIPTS/ZTELEM/core.lua")()
        return self.C

    def run(self, seconds=1.0, step=5, feed=None, call=None):
        for i in range(int(seconds * 100 / step)):
            if feed:
                feed(i)
            (call or self.C.tick)()
            self.now += step
        return self.C.s if getattr(self, "C", None) else None

    # ------------------------------------------------------------ screen
    def ink(self, f):
        f = int(f)
        if not self.color:
            return (0, 0, 0)
        if self.opentx:
            c = self.current if f >> 16 & 1 else 0
        else:
            f &= 0xFFFFFFFF
            c = f >> 16 if f & 0x8000 else 0
        return ((c >> 11) << 3, (c >> 5 & 63) << 2, (c & 31) << 3)

    def clear(self, *a):
        self.texts = []
        self.image.paste((214, 222, 206) if not self.color else (255, 255, 255), (0, 0, *self.size))

    def px(self, f):
        if self.color:
            return COLOR_SIZE[int(f) & 0x300]
        return 7 if int(f) & 0x300 == SMLSIZE else 9

    def measure(self, t, f=0):
        px = self.px(f)
        return math.ceil(font(px * 0.82).getlength(str(t))), px

    def text(self, x, y, t, f=0):
        self.whole(x, y, f)
        assert isinstance(t, (str, int, float)), f"drawText got {t!r}"
        f, t = int(f), str(t)
        if self.color:
            w, h = self.measure(t, f)
        else:                                               # fixed cell widths of the real fonts
            h = self.px(f)
            w = sum(3 if c in ".:!' ,il1" else 5 for c in t) if h == 7 else sum(4 if c in ".: " else 6 for c in t)
        if f & RIGHT:
            x -= w
        self.texts.append((x, y, w, h, t))
        d = ImageDraw.Draw(self.image)
        c = self.ink(f)
        if f & INVERS:
            d.rectangle((x - 1, y - 1, x + w, y + h - 1), fill=c)
            c = (214, 222, 206) if not self.color else (255, 255, 255)
        if self.color:
            d.text((x, y), t, font=font(h * 0.82), fill=c)
        else:
            cx = x
            for ch in t:
                cw = (3 if ch in ".:!' ,il1" else 5) if h == 7 else (4 if ch in ".: " else 6)
                d.text((cx, y - 1), ch, font=font(h), fill=c)
                cx += cw

    def line(self, x1, y1, x2, y2, pat, f=0):
        self.whole(x1, y1, x2, y2, pat, f)
        w, h = self.size
        assert 0 <= x1 < w and 0 <= x2 < w and 0 <= y1 < h and 0 <= y2 < h, f"line off screen {x1, y1, x2, y2}"
        d = ImageDraw.Draw(self.image)
        if pat == 85:
            for y in range(int(min(y1, y2)), int(max(y1, y2)) + 1):
                if (y + int(x1)) % 2 == 0:
                    d.point((x1, y), self.ink(f))
        else:
            d.line((x1, y1, x2, y2), fill=self.ink(f))

    def rect(self, x, y, w, h, f=0, see_through=0):
        self.whole(x, y, w, h, f, see_through)
        assert w > 0 and h > 0 and x >= 0 and y >= 0 and x + w <= self.size[0] and y + h <= self.size[1], \
            f"rectangle off screen {x, y, w, h}"
        area = tuple(int(v) for v in (x, y, x + w, y + h))
        if see_through:                                     # EdgeTX: 0 solid ... 15 invisible
            part = self.image.crop(area)
            self.image.paste(Image.blend(Image.new("RGB", part.size, self.ink(f)), part, see_through / 15), area)
        else:
            self.image.paste(self.ink(f), area)

    def triangle(self, x1, y1, x2, y2, x3, y3, f=0):
        self.whole(x1, y1, x2, y2, x3, y3, f)
        assert all(0 <= x < self.size[0] for x in (x1, x2, x3)) and all(0 <= y < self.size[1] for y in (y1, y2, y3))
        ImageDraw.Draw(self.image).polygon((x1, y1, x2, y2, x3, y3), fill=self.ink(f))

    def frame(self, x, y, w, h, f=0, *a):
        self.whole(x, y, w, h, f)
        ImageDraw.Draw(self.image).rectangle((x, y, x + w - 1, y + h - 1), outline=self.ink(f))

    def shows(self, t):
        return any(t in str(x[4]) for x in self.texts)


# ---------------------------------------------------------------- ArduPilot encoder
# Port of AP_Frsky_SPort::prep_number and AP_Frsky_SPort_Passthrough::calc_*
def prep(number, digits, power):
    a, res = abs(int(number)), 0
    r = lambda v: int(math.floor(v + 0.5))
    if (digits, power) == (2, 0):
        return min(a, 63) | 0x40 if number < 0 else min(a, 127)
    if (digits, power) == (2, 1):
        res = a << 1 if a < 100 else (r(a * 0.1) << 1 | 1 if a < 1270 else 0xFF)
        return res | (0x100 if number < 0 else 0)
    if (digits, power) == (2, 2):
        for e in range(4):
            if a < 100 * 10 ** e or e == 3:
                res = min(r(a / 10 ** e), 127) << 2 | e
                break
        return res | (0x200 if number < 0 else 0)
    if (digits, power) == (3, 1):
        res = a << 1 if a < 1000 else (r(a * 0.1) << 1 | 1 if a < 10240 else 0x7FF)
        return res | (0x800 if number < 0 else 0)
    if (digits, power) == (3, 2):
        for e in range(4):
            if a < 1000 * 10 ** e or e == 3:
                res = min(r(a / 10 ** e), 1023) << 2 | e
                break
        return res | (0x1000 if number < 0 else 0)


def rnd(v):
    return int(math.floor(abs(v) + 0.5)) * (1 if v >= 0 else -1)


class AP:
    @staticmethod
    def attitude(roll, pitch, rng_cm=0):
        return 0x5006, (rnd((roll * 100 + 18000) * .05) & 0x7FF) | (rnd((pitch * 100 + 9000) * .05) & 0x3FF) << 11 | prep(rng_cm, 3, 1) << 21

    @staticmethod
    def velyaw(vs, speed, yaw, air=False):
        return 0x5005, prep(rnd(vs * 10), 2, 1) | prep(rnd(speed * 10), 2, 1) << 9 | (rnd(yaw * 100 * .05) & 0x7FF) << 17 | air << 28

    @staticmethod
    def status(mode, armed, flying=False, batt_fs=False, ekf=False, fs=False, fence=False, breach=False, thr=0, temp=30):
        return 0x5001, ((mode + 1) & 0x1F) | flying << 7 | armed << 8 | batt_fs << 9 | ekf << 10 | fs << 12 | fence << 13 | breach << 14 | prep(thr * .63, 2, 0) << 19 | max(0, min(63, temp - 19)) << 26

    @staticmethod
    def gps(sats, status, hdop=0.9, alt=0):
        return 0x5002, min(sats, 15) | min(status, 3) << 4 | prep(rnd(hdop * 10), 2, 1) << 6 | max(0, status - 3) << 14 | prep(rnd(alt * 10), 2, 2) << 22

    @staticmethod
    def batt(volt, amps, mah, second=False):
        return 0x5008 if second else 0x5003, (rnd(volt * 10) & 0x1FF) | prep(rnd(amps * 10), 2, 1) << 9 | min(mah, 0x7FFF) << 17

    @staticmethod
    def home(dist, alt, brg):
        return 0x5004, prep(rnd(dist), 3, 2) | prep(rnd(alt * 10), 3, 2) << 12 | (rnd(brg * 100 * .00333) & 0x7F) << 25

    @staticmethod
    def param(i, v):
        return 0x5007, i << 24 | v

    @staticmethod
    def waypoint(n, dist, brg):
        return 0x500D, min(n, 2047) | prep(rnd(dist), 3, 2) << 11 | rnd(brg * .333) << 23

    @staticmethod
    def wind(brg, speed):
        return 0x500C, prep(rnd(brg / 3), 2, 0) & 0x7F | prep(rnd(speed * 10), 2, 1) << 7

    @staticmethod
    def text(sev, msg):                                     # S.Port: 4 letters per packet, sent 3 times
        b = msg.encode() + b"\0" * (4 - len(msg) % 4)
        out = []
        for i in range(0, len(b), 4):
            v = struct.unpack(">I", b[i:i + 4])[0]
            if i + 4 >= len(b):
                v |= (sev & 1) << 7 | (sev >> 1 & 1) << 15 | (sev >> 2 & 1) << 23
            out += [(0x5000, v)] * 3
        return out


def crsf(*packets):                                         # one or several packets in a CRSF frame
    if len(packets) == 1:
        return 0x80, b"\xF0" + struct.pack("<HI", *packets[0])
    return 0x80, bytes([0xF2, len(packets)]) + b"".join(struct.pack("<HI", *p) for p in packets)


def crsf_text(sev, msg):
    return 0x80, bytes([0xF1, sev]) + msg.encode() + b"\0"


def sport(packet, signed=False):
    v = packet[1]
    return 0x1B, 0x10, packet[0], v - (1 << 32) if signed and v >= 1 << 31 else v
