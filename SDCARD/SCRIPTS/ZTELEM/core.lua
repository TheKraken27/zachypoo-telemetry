-- Zachypoo Telemetry - engine shared by every radio (GPL-3.0-or-later)
--
-- Turns ArduPilot, PX4 and INAV telemetry into one set of values (C.s, SI units).
-- The passthrough packet layout was worked out by Alessandro Apostoli's Yaapu project
-- and ArduPilot's AP_Frsky_SPort_Passthrough.cpp.
--
-- This script only listens. It never sends anything to the aircraft, so a ground station
-- can stay connected at the same time.
local DIR = "/SCRIPTS/ZTELEM/"
local C = {}
local s, pt, cfg, cfgmod
local floor, abs, sqrt, cos, sin, rad = math.floor, math.abs, math.sqrt, math.cos, math.sin, math.rad
local bx, bor, shl = bit32.extract, bit32.bor, bit32.lshift
local fmt = string.format
local P10 = { [0] = 1, 10, 100, 1000 }
local FRESH = 500                      -- passthrough beats a plain sensor for 5 s
local MSGS = 40
local M_PER_DEG = 111319.5

C.version = "1.0.0"

local function load(name, ...)
  local f, e = loadScript(DIR .. name .. ".lua")
  if not f then error(e or name) end
  return f(...)
end
C.load = load

local function round(v) return floor(v + 0.5) end
C.round = round

local now, modelName, modes, modesFor = 0, nil, nil, nil
local lastTick, lastSlow, lastCfg, lastField, lastAtt = -100, -1000, -1000, -1000, 0
local buf, lastChunk, field = "", nil, {}
local prev, alarm = {}, {}
local px, isCrsf, homeN, pending, waited

local function reset()
  s = { fam = nil, link = false, msgN = 0, msgs = {}, stat = {}, flight = 0 }
  pt = {}
  C.s = s
  modes, modesFor, buf, lastChunk = nil, nil, "", nil
  prev, alarm, px, homeN = {}, {}, {}, 0
  field, lastField = {}, -1000
end

-- ---------------------------------------------------------------- alerts

local function say(file, tone)
  if cfg.sound == 1 and file then
    playFile(DIR .. "en/" .. file .. ".wav")
  elseif cfg.sound <= 2 then
    playTone(tone or 1200, 150, 50, 0)
  end
end

function C.message(sev, text)
  local last = s.msgs[(s.msgN - 1) % MSGS]
  if s.msgN > 0 and last.text == text then
    last.n = last.n + 1
    last.t = now
  else
    s.msgs[s.msgN % MSGS] = { sev = sev, text = text, n = 1, t = now, ft = s.flight }
    s.msgN = s.msgN + 1
  end
  if cfg.sound <= 2 and sev <= 4 then
    playTone(sev <= 3 and 1800 or 900, 120, 40, 0)
    playHaptic(15, 0)
  end
end

-- true every `every` seconds while cond holds
local function due(key, cond, every)
  if not cond then
    alarm[key] = nil
    return false
  end
  if alarm[key] == nil or now - alarm[key] >= every * 100 then
    alarm[key] = now
    return true
  end
  return false
end

-- like due, but only after the condition has held for 3 s, so voltage sag stays quiet
local function dueHeld(key, cond, every)
  if not cond then
    alarm[key .. "0"] = nil
    alarm[key] = nil
    return false
  end
  if not alarm[key .. "0"] then alarm[key .. "0"] = now end
  return now - alarm[key .. "0"] >= 300 and due(key, true, every)
end

-- ---------------------------------------------------------------- flight modes

local function setMode(name)
  if name and name ~= "" then s.mode = name end
end

local function frameClass(t)
  if t == 1 or t == 16 or (t >= 19 and t <= 25) or t == 28 then return "plane" end
  if t == 10 or t == 11 then return "rover" end
  if t == 7 then return "blimp" end
  return "copter"
end

local function modeName(list, n)
  if modesFor ~= list then
    modes, modesFor = load("modes", list), list
  end
  return modes[n]
end

-- Text modes. The three autopilots spell theirs differently, which also tells them apart.
local INAV_OFF = { OK = true, WAIT = true, ["!ERR"] = true }
local INAV_ON = { ["!FS!"] = "Failsafe", HRST = "Home Reset", RTH = "RTH", WRTH = "WP RTH",
  LOTR = "Loiter", CRUZ = "Cruise", CRSH = "Course Hold", WP = "Mission", AH = "Alt Hold",
  ANGL = "Angle", HOR = "Horizon", ANGH = "Angle Hold", TURT = "Turtle", GEO = "Geozone" }
local INAV_SHARED = { MANU = "Manual", HOLD = "Pos Hold", LAND = "Land", ACRO = "Acro" }
local PX4_TEXT = { Manual = 1, Altitude = 1, ["Altitude Cruise"] = 1, ["Manual Parking"] = 1,
  Position = 1, Cruise = 1, Return = 1, Mission = 1, Auto = 1, Acro = 1, Terminate = 1,
  Offboard = 1, Stabilized = 1 }

local function onModeText(t)
  if type(t) ~= "string" or t == "" then return end
  local star = string.sub(t, -1) == "*"
  if star then t = string.sub(t, 1, -2) end
  t = string.gsub(t, "%s+$", "")
  if cfg.fw == 1 and not C.passthrough() then
    if INAV_OFF[t] or INAV_ON[t] then s.fam = "INAV"
    elseif PX4_TEXT[t] then s.fam = "PX4"
    elseif s.fam == nil and not INAV_SHARED[t] and string.find(t, "^%u%w+$") then s.fam = "ArduPilot" end
  end
  if s.fam == "INAV" then
    if INAV_OFF[t] then
      s.armed = false
      setMode(t == "OK" and "Ready" or t == "WAIT" and "Wait GPS" or "Not Ready")
    else
      s.armed = not star
      setMode(INAV_ON[t] or INAV_SHARED[t] or t)
    end
    s.fs = t == "!FS!"
  elseif s.fam == "PX4" then
    if PX4_TEXT[t] then setMode(t) end
  elseif not pt.mode or now - pt.mode > FRESH then
    setMode(t)
    if star then s.armed = false; s.star = true
    elseif s.star then s.armed = true end       -- star seen before, so its absence means armed
  end
end

-- INAV over S.Port packs its state in decimal digits
local function onInavDigits(v)
  local function d(p) return floor(v / p) % 10 end
  local ones, tens, hund, thou, tenk = d(1), d(10), d(100), d(1000), d(10000)
  if ones == 0 then return end
  s.fam = "INAV"
  s.armed = ones >= 4
  s.fs = tenk >= 4
  if s.fs then setMode("Failsafe")
  elseif not s.armed then setMode(ones % 4 == 1 and "Ready" or "Not Ready")
  elseif thou == 1 then setMode("RTH")
  elseif thou == 2 then setMode("Mission")
  elseif thou >= 8 then setMode(hund % 4 >= 2 and "Cruise" or "Course Hold")
  elseif hund >= 4 then setMode("Pos Hold")
  elseif hund >= 2 then setMode("Alt Hold")
  elseif tens >= 4 then setMode("Manual")
  elseif tens == 2 then setMode("Horizon")
  elseif tens == 1 then setMode("Angle")
  else setMode("Acro") end
end

-- ---------------------------------------------------------------- passthrough packets

local function put(k, v) s[k] = v; pt[k] = now end

function C.passthrough() return s.lastPt ~= nil and now - s.lastPt <= FRESH end

local function num(v, off, digits, pow, scale)     -- ArduPilot's "prep_number" format
  return bx(v, off + pow, digits) * P10[bx(v, off, pow)] * scale
end

local function sign(v, bit) return bx(v, bit) == 1 and -1 or 1 end

local function battery(v, n, volt)
  local raw = bx(v, 0, 9)
  -- 9 bits stop at 51.1 V, then wrap. The plain sensor or the cell count tells the real value.
  if volt and volt * 10 - raw > 256 then
    raw = raw + 512 * round((volt * 10 - raw) / 512)
  elseif not volt and cfg.cells >= 12 and raw < cfg.cells * 20 then
    raw = raw + 512
  end
  if raw > 0 then put("volt" .. n, raw / 10) end
  put("curr" .. n, num(v, 9, 7, 1, 0.1))
  put("mah" .. n, bx(v, 17, 15))
end

local function apPacket(id, v)
  s.lastPt = now
  if s.fam ~= "ArduPilot" and cfg.fw ~= 3 then s.fam = "ArduPilot" end
  if id == 0x5006 then
    put("roll", (math.min(bx(v, 0, 11), 1800) - 900) * 0.2)
    put("pitch", (math.min(bx(v, 11, 10), 900) - 450) * 0.2)
    local g = num(v, 21, 10, 1, 0.01)
    put("rng", g > 0 and g or nil)                   -- 0 = no rangefinder
  elseif id == 0x5005 then
    put("vs", num(v, 0, 7, 1, 0.1) * sign(v, 8))
    put(bx(v, 28) == 1 and "as" or "gs", num(v, 9, 7, 1, 0.1))
    put("yaw", bx(v, 17, 11) * 0.2)
  elseif id == 0x5001 then
    put("armed", bx(v, 8) == 1)
    s.battfs, s.ekf = bx(v, 9) == 1, bx(v, 10, 2) > 0
    s.fs = bx(v, 12) == 1
    s.fence = bx(v, 13) == 1 and bx(v, 14) == 1
    put("thr", round(bx(v, 19, 6) * sign(v, 25) * 1.58))
    local m = bx(v, 0, 5)
    if m ~= 1 then s.modeSure = true end
    if s.fam == "PX4" then
      setMode("PX4 mode n/a")        -- the ExpressLRS MAVLink bridge drops PX4's mode number
    elseif s.frame and m > 0 then
      local name = modeName(frameClass(s.frame), m - 1)
      if s.bridge and not s.modeSure and cfg.fw == 1 then name = (name or "") .. "?" end
      put("mode", name ~= "" and name or "Mode " .. (m - 1))
    end
  elseif id == 0x5002 then
    put("sats", bx(v, 0, 4))
    local fix = bx(v, 4, 2)
    if fix == 3 then fix = 3 + bx(v, 14, 2) end
    put("fix", fix)
    put("hdop", num(v, 6, 7, 1, 0.1))
  elseif id == 0x5003 then battery(v, "", s.sensVolt)
  elseif id == 0x5008 then battery(v, "2", nil)
  elseif id == 0x5004 then
    put("hdist", num(v, 0, 10, 2, 1))
    put("alt", num(v, 12, 10, 2, 0.1) * sign(v, 24))
    put("hbrg", bx(v, 25, 7) * 3)
  elseif id == 0x5007 then
    local k, val = bx(v, 24, 4), bx(v, 0, 24)
    if k == 1 then s.frame = val
    elseif k == 4 then s.cap = val end
  elseif id == 0x5009 then                          -- older ArduPilot
    put("wp", bx(v, 0, 10)); put("wpdist", num(v, 10, 10, 2, 1))
  elseif id == 0x500D then
    put("wp", bx(v, 0, 11)); put("wpdist", num(v, 11, 10, 2, 1)); put("wpbrg", bx(v, 23, 7) * 3)
  elseif id == 0x500A then
    local r = bx(v, 0, 16)
    put("rpm", (r > 32767 and r - 65536 or r) * 10)
  elseif id == 0x500B then
    put("agl", num(v, 0, 10, 2, 0.1) * sign(v, 12))
  elseif id == 0x500C then
    put("wdir", bx(v, 0, 7) * 3); put("wspd", num(v, 7, 7, 1, 0.1))
  elseif id == 0x50F2 then
    put("as", num(v, 0, 7, 1, 0.1))
  elseif id == 0x5000 and v ~= lastChunk then       -- status text, four letters at a time
    lastChunk = v
    for i = 24, 0, -8 do
      local ch = bx(v, i, 7)
      if ch == 0 or #buf > 60 then
        if buf ~= "" then C.message(bx(v, 7) + bx(v, 15) * 2 + bx(v, 23) * 4, buf) end
        buf = ""
        break
      end
      buf = buf .. string.char(ch)
    end
  end
end

-- PX4's S.Port driver reuses 0x5000 and 0x5001 for its own two values. Nothing else in the
-- 0x50xx range comes from PX4, so any other ID proves ArduPilot.
local function onSport(id, v)
  if id < 0x5000 or id > 0x50FF then return end
  if id > 0x5001 then px.no = true end
  if cfg.fw == 3 or (cfg.fw == 1 and not px.no and not C.passthrough()) then
    if id == 0x5000 and bx(v, 8, 24) == 0 and bx(v, 0, 8) >= 128 and bx(v, 0, 8) <= 158 then
      px.n = (px.n or 0) + 1
      if px.n >= 8 or cfg.fw == 3 then              -- certain enough not to be a text ending
        s.fam = "PX4"
        s.lastPx = now
        local name = modeName("px4", bx(v, 0, 8) - 128)
        setMode(name ~= "" and name or nil)
      end
      return
    elseif id == 0x5001 and s.fam == "PX4" then
      if bx(v, 0, 16) < 1000 then
        put("sats", floor(bx(v, 0, 16) / 10))
        put("fix", math.min(bx(v, 0, 16) % 10, 6))
      end
      return
    elseif cfg.fw == 1 and id == 0x5000 and bx(v, 24, 8) ~= 0 then
      px.no = true                                  -- real text
    else
      return
    end
  end
  if cfg.fw ~= 4 then apPacket(id, v) end
end

local function word(d, i) return d[i] + d[i + 1] * 256 end

local function value(d, i)
  return bor(d[i], shl(d[i + 1], 8), shl(d[i + 2], 16), shl(d[i + 3], 24))
end

local function onCrsf(cmd, d)
  if (cmd ~= 0x80 and cmd ~= 0x7F) or type(d) ~= "table" or cfg.fw == 4 then return end
  local n, sub = #d, d[1]
  if sub == 0xF0 and n >= 7 then
    apPacket(word(d, 2), value(d, 4))
  elseif sub == 0xF1 and n >= 3 then
    local t = ""
    for i = 3, n, 8 do                               -- eight at a time: far cheaper than one by one
      t = t .. string.char(d[i], d[i + 1] or 0, d[i + 2] or 0, d[i + 3] or 0,
        d[i + 4] or 0, d[i + 5] or 0, d[i + 6] or 0, d[i + 7] or 0)
    end
    t = string.gsub(string.match(t, "^[^%z]*"), "[^ -~]", "")
    s.lastPt = now
    if t ~= "" then C.message(d[2] % 8, t) end
  elseif sub == 0xF2 and n >= 8 then
    -- ExpressLRS' MAVLink bridge always pairs these two; ArduPilot itself does not
    if d[2] == 2 and n >= 14 and word(d, 3) == 0x5007 and word(d, 9) == 0x5001 then
      px.pair = (px.pair or 0) + 1
      if px.pair >= 2 then s.bridge = true end
    end
    for i = 0, d[2] - 1 do
      local o = 3 + i * 6
      if o + 5 > n then break end
      apPacket(word(d, o), value(d, o + 2))
    end
  end
end

-- ---------------------------------------------------------------- plain sensors

-- factors from EdgeTX/OpenTX unit numbers to SI
local UNIT = { [4] = 0.514444, [5] = 1, [6] = 0.3048, [7] = 1 / 3.6, [8] = 0.44704,
  [9] = 1, [10] = 0.3048, [20] = 1, [21] = 57.29578 }

local function read(name)
  local f = field[name]
  if f == nil then
    f = getFieldInfo(name) or false
    field[name] = f
  end
  if not f then return nil end
  return getValue(f.id or name), UNIT[f.unit or 0] or 1
end

local function sens(k, v)
  if v ~= nil and (pt[k] == nil or now - pt[k] > FRESH) then s[k] = v end
end

local function scaled(k, name, mul)
  local v, u = read(name)
  if type(v) == "number" then sens(k, v * u * (mul or 1)) end
end

local function attitude()
  local r, ru = read("Roll")
  local p, pu = read("Ptch")
  local flip = s.fam == "INAV" and -1 or 1           -- INAV counts nose down as positive
  if type(r) == "number" and type(p) == "number" then
    sens("roll", r * ru); sens("pitch", p * pu * flip)
  elseif s.fam == "INAV" then                        -- INAV over S.Port, tenths of a degree
    r, p = read("0440"), read("0430")
    if r and p then sens("roll", r / 10); sens("pitch", p / 10 * flip) end
  end
  local y, yu = read("Yaw")
  if type(y) ~= "number" then y, yu = read("Hdg") end
  if type(y) == "number" then sens("yaw", (y * yu) % 360) end
end

local function sensors()
  local v = read("RxBt")
  if not v or v == 0 then v = read("VFAS") end
  if type(v) == "number" and v > 0 then s.sensVolt = v; sens("volt", v) end
  scaled("curr", "Curr"); scaled("mah", "Capa")
  v = read("Bat%")
  if type(v) ~= "number" and s.fam == "PX4" then v = read("Fuel") end   -- INAV may send mAh here
  if type(v) == "number" then s.pct = v
  elseif s.cap and s.cap > 0 and s.mah then
    s.pct = math.max(0, 100 - 100 * s.mah / s.cap)
  end

  scaled("gs", "GSpd"); scaled("vs", "VSpd"); scaled("as", "ASpd")
  if read("Sats") then scaled("sats", "Sats") end

  onModeText((read("FM")))
  if cfg.fw == 1 or cfg.fw == 4 then
    v = read("0470") or (cfg.fw == 4 and read("Tmp1"))
    if type(v) == "number" then onInavDigits(v) end
    v = read("0480") or (cfg.fw == 4 and read("Tmp2"))
    if type(v) == "number" and v > 0 and s.fam == "INAV" then
      sens("sats", v % 100)
      sens("fix", floor(v / 1000) % 2 == 1 and 3 or 1)
    end
  end

  -- altitude above home: a barometer sensor if there is one, else GPS height minus home height
  v = read("GPS")
  if type(v) == "table" and v.lat and v.lon and (v.lat ~= 0 or v.lon ~= 0) then
    s.lat, s.lon = v.lat, v.lon
  end
  local g, gu = read("GAlt")
  local a, au = read("Alt")
  if type(a) == "number" then
    sens("alt", a * au)
  elseif type(g) == "number" then
    s.galt = g * gu
    if s.fam == "INAV" then sens("alt", s.galt)
    elseif s.homeAlt then sens("alt", s.galt - s.homeAlt) end
  end
end

-- ---------------------------------------------------------------- position

-- Flat-earth maths: exact enough for line of sight, and safe with the 32-bit floats of
-- EdgeTX 2.11+, where the usual haversine formula falls apart at short range.
function C.offset(lat1, lon1, lat2, lon2)            -- metres north, east from 1 to 2
  local dlon = lon2 - lon1
  if dlon > 180 then dlon = dlon - 360 elseif dlon < -180 then dlon = dlon + 360 end
  return (lat2 - lat1) * M_PER_DEG, dlon * M_PER_DEG * cos(rad((lat1 + lat2) / 2))
end

local function bearing(n, e)
  if n == 0 and e == 0 then return 0 end
  return math.deg(math.atan2 and math.atan2(e, n) or math.atan(e, n)) % 360
end

function C.setHome()
  if not s.lat then return false end
  s.hlat, s.hlon, s.homeAlt = s.lat, s.lon, s.galt
  return true
end

local function position()
  if not s.lat then return end
  if not s.hlat then
    if s.armed and pt.hdist and s.hdist > 20 then
      -- radio switched on mid-flight: work back from the autopilot's own distance and bearing
      local b = rad(s.hbrg)
      s.hlat = s.lat + s.hdist * cos(b) / M_PER_DEG
      s.hlon = s.lon + s.hdist * sin(b) / (M_PER_DEG * cos(rad(s.lat)))
    else
      homeN = (s.sats or 0) >= 6 and homeN + 1 or 0
      if homeN >= 10 then C.setHome() end            -- 5 s of good GPS
    end
  end
  if s.hlat then
    local n, e = C.offset(s.lat, s.lon, s.hlat, s.hlon)
    sens("hdist", sqrt(n * n + e * e))
    sens("hbrg", bearing(n, e))
  end
  -- breadcrumb trail for the map: a point every 10 m or more, thinned out when full
  local tr = s.trail or { n = 0, gap = 10 }
  s.trail = tr
  local far = tr.n == 0
  if not far then
    local n, e = C.offset(tr[tr.n * 2 - 1], tr[tr.n * 2], s.lat, s.lon)
    far = n * n + e * e > tr.gap * tr.gap
  end
  if far then
    if tr.n >= 60 then
      for i = 1, 30 do tr[i * 2 - 1], tr[i * 2] = tr[i * 4 - 1], tr[i * 4] end
      for i = 61, 120 do tr[i] = nil end
      tr.n, tr.gap = 30, tr.gap * 2
    end
    tr.n = tr.n + 1
    tr[tr.n * 2 - 1], tr[tr.n * 2] = s.lat, s.lon
  end
end

-- ---------------------------------------------------------------- twice a second

local function stat(k, v, low)
  if v and (s.stat[k] == nil or (low and v < s.stat[k]) or (not low and v > s.stat[k])) then
    s.stat[k] = v
  end
end

local MODE_WAV = { hold = "loiter", return_ = "rtl", altitude = "althold", stabilized = "stabilize",
  position = "poshold", followme = "follow", rth = "rtl", wprth = "rtl" }

local function events()
  if s.link ~= prev.link then
    if prev.link then say(nil, 500); C.message(3, "Telemetry lost") end
    prev.link = s.link
  end
  if not s.link then return end
  if s.armed ~= prev.armed then
    if s.armed then
      s.stat, s.t0, s.flight = {}, now, 0
      if not s.hdist or s.hdist < 50 then C.setHome() end
      say("armed", 1500)
    elseif prev.armed then
      say("disarmed", 700)
    end
    prev.armed = s.armed
  end
  if s.armed and s.t0 then s.flight = floor((now - s.t0) / 100) end
  if s.mode ~= prev.mode then
    if prev.mode then
      local k = string.lower(string.gsub(s.mode, "[^%w]", ""))
      if k == "return" then k = "return_" end
      k = MODE_WAV[k] or k
      -- only name a file that is on the card; otherwise beep
      local f = cfg.sound == 1 and io.open(DIR .. "en/" .. k .. ".wav", "r")
      if f then io.close(f) end
      say(f and k or nil, 1000)
    end
    prev.mode = s.mode
  end
  local ok = (s.fix or 0) >= 3 or (s.fix == nil and (s.sats or 0) >= 6)
  if s.fix or s.sats then
    if prev.gps ~= nil and ok ~= prev.gps then say(ok and "gpsfix" or "gpsnofix", ok and 1500 or 600) end
    prev.gps = ok
  end
  if due("fs", s.fs, 10) then say("failsafe", 600) end
  if due("ekf", s.ekf, 10) then say("ekf", 600) end
  if due("fence", s.fence, 10) then say("fencebreach", 600) end
  s.low = (s.pct and s.pct <= cfg.plow and cfg.plow > 0 and s.pct > 0)
    or (s.cell and s.cell * 10 < cfg.clow) or s.battfs or false
  if dueHeld("low", s.low and s.armed ~= false, 20) then say("lowbat", 600); playHaptic(30, 0) end
  if due("alt", cfg.maxalt > 0 and s.alt and s.alt > cfg.maxalt, 10) then say("maxalt", 800) end
  if due("dist", cfg.maxdist > 0 and s.hdist and s.hdist > cfg.maxdist, 10) then say("maxdist", 800) end
  stat("alt", s.alt); stat("dist", s.hdist); stat("gs", s.gs); stat("curr", s.curr)
  stat("volt", s.volt, true)
end

local function armSwitch()
  if pt.armed or s.fam == "INAV" or s.star or cfg.armsw == "None" then return end
  local name, dir = string.match(cfg.armsw, "^(%w+) (%w+)$")
  local v = name and getValue(name)
  if type(v) == "number" then
    if dir == "up" then s.armed = v < -500 else s.armed = v > 500 end
    s.armBySwitch = true
  end
end

local function cells()
  if not s.volt then return end
  if cfg.cells > 0 then s.cells = cfg.cells
  elseif not s.cells and s.volt > 3 then s.cells = math.ceil(s.volt / 4.35) end
  if s.cells then s.cell = s.volt / s.cells end
end

local function slow()
  local m = cfgmod.model()
  if m ~= modelName then
    modelName = m
    reset()
    lastCfg = -1000
  end
  C.model = m
  -- pick up changes made in the setup tool, but leave the SD card alone in flight
  if now - lastCfg > 500 and not s.armed then
    lastCfg = now
    cfg = cfgmod.load(m)
    C.cfg = cfg
  end
  if now - lastField > 500 then field, lastField = {}, now end    -- sensors may appear later
  if cfg.fw == 2 then s.fam = "ArduPilot" elseif cfg.fw == 3 then s.fam = "PX4"
  elseif cfg.fw == 4 then s.fam = "INAV" end

  if cfg.link > 1 then isCrsf = cfg.link == 2
  else isCrsf = crossfireTelemetryPush ~= nil and crossfireTelemetryPush() ~= nil end

  local rssi = getRSSI()
  s.link = (rssi or 0) > 0
  s.rssi = rssi
  if s.link then
    sensors()
    armSwitch()
    cells()
  end
  -- link is up but the autopilot has gone quiet: say so instead of showing old numbers as live
  s.stale = s.link and s.lastPt ~= nil and now - s.lastPt > FRESH
  if s.bridge and not s.modeSure and cfg.fw == 1 and not s.warned and s.mode then
    s.warned = true
    C.message(4, "Mode unsure. If PX4, set Firmware")
  end
end

local function slow2()                               -- on the next call, to spread the work
  if s.link then position() end
  events()
end

-- Call as often as possible; safe to call from several widgets at once.
function C.tick()
  now = getTime()
  if now == lastTick then return end
  lastTick = now
  C.now = now
  local texts = s and s.msgN
  if isCrsf ~= nil then
    for _ = 1, 20 do
      if isCrsf then
        local cmd, d = crossfireTelemetryPop()
        if cmd == nil then break end
        onCrsf(cmd, d)
      else
        local _, prim, id, v = sportTelemetryPop()
        if id == nil then break end
        if prim == 0x10 then onSport(id, v) end
      end
    end
  end
  -- Decoding a text message is the dearest packet, so the periodic work then waits one call
  if texts and s.msgN > texts and not waited then
    waited = true
    return
  end
  waited = false
  if pending then
    pending = false
    slow2()
  elseif now - lastSlow >= 50 or now < lastSlow then
    lastSlow = now
    slow()
    pending = true
  end
  if s.link and now - lastAtt >= 8 then              -- smooth horizon without passthrough
    lastAtt = now
    attitude()
  end
end

-- ---------------------------------------------------------------- text for the displays

function C.dist(v)
  if not v then return "--", "" end
  if cfg.units == 2 then
    v = v * 3.28084
    if v >= 5280 then return fmt("%.1f", v / 5280), "mi" end
    return fmt("%d", round(v)), "ft"
  end
  if v >= 10000 then return fmt("%.1f", v / 1000), "km" end
  return fmt("%d", round(v)), "m"
end

function C.height(v)
  if not v then return "--", "" end
  if cfg.units == 2 then return fmt("%d", round(v * 3.28084)), "ft" end
  if abs(v) < 100 then return fmt("%.1f", v), "m" end
  return fmt("%d", round(v)), "m"
end

function C.speed(v)
  if not v then return "--", "" end
  if cfg.units == 2 then return fmt("%d", round(v * 2.23694)), "mph" end
  return fmt("%.1f", v), "m/s"
end

function C.time(t) return fmt("%02d:%02d", floor(t / 60), floor(t % 60)) end

local FIX = { [0] = "No GPS", "No fix", "2D", "3D", "DGPS", "RTK flt", "RTK" }
function C.fix() return s.fix and FIX[s.fix] or "GPS" end

function C.armText()
  if s.armed == nil then return "ARM ?" end
  return s.armed and "ARMED" or "DISARMED"
end

-- the most urgent thing to tell the pilot, or nil
function C.banner()
  if not s.link then return "NO TELEMETRY" end
  if s.stale then return "AUTOPILOT DATA STOPPED" end
  if s.fs then return "FAILSAFE" end
  if s.ekf then return "EKF ERROR" end
  if s.fence then return "FENCE BREACH" end
  if s.low then return "LOW BATTERY" end
  if not s.lastPt and not s.mode and not s.volt then return "DISCOVER SENSORS" end
end

cfgmod = load("config")
cfg = cfgmod.defaults()
C.cfg = cfg
C.model = ""
reset()
return C
