-- Zachypoo Telemetry - color screens, any size (GPL-3.0-or-later)
local C = ...
local D = C.load("draw")
local U = { PAGES = 4 }
local floor, fmt = math.floor, string.format

-- EdgeTX takes a color directly as a flag. OpenTX wants it stored in CUSTOM_COLOR first.
local probe = lcd.RGB(255, 255, 255)
local direct = probe > 65535 or probe < 0
local function ink(c)
  if direct then return c end
  lcd.setColor(CUSTOM_COLOR, c)
  return CUSTOM_COLOR
end

local K = {
  bg = lcd.RGB(14, 20, 28), panel = lcd.RGB(27, 36, 48), line = lcd.RGB(70, 84, 100),
  text = lcd.RGB(255, 255, 255), dim = lcd.RGB(160, 174, 190),
  ok = lcd.RGB(60, 200, 110), warn = lcd.RGB(255, 184, 40), bad = lcd.RGB(224, 48, 48),
  route = lcd.RGB(255, 184, 40), trail = lcd.RGB(90, 190, 255), black = lcd.RGB(0, 0, 0),
}

local FONTS = { { DBLSIZE, 38 }, { MIDSIZE, 28 }, { 0, 20 }, { SMLSIZE, 15 } }
local function measure(t, f, h)
  if lcd.sizeText then return lcd.sizeText(t, f) end
  return floor(#t * h * 0.52), h
end

local function rect(x, y, w, h, c)
  if w > 0 and h > 0 then lcd.drawFilledRectangle(floor(x), floor(y), floor(w), floor(h), ink(c)) end
end

local function text(x, y, t, f, c) lcd.drawText(floor(x), floor(y), t, f + ink(c)) end

-- biggest font that fits; returns font, width, height
local function fit(t, w, h, from)
  local f, tw, th
  for i = from or 1, #FONTS do
    f = FONTS[i][1]
    tw, th = measure(t, f, FONTS[i][2])
    if tw <= w and th <= h then break end
  end
  return f, tw, th
end

local function centered(x, y, w, h, t, c, from)
  local f, tw, th = fit(t, w, h, from)
  text(x + (w - tw) / 2, y + (h - th) / 2, t, f, c)
end

-- a labelled value in a box
local function cell(x, y, w, h, name, v, unit, c)
  rect(x, y, w, h, K.panel)
  local lw, lh = measure(name, SMLSIZE, 15)
  local pad = w < 60 and 2 or 4
  if lw > w - pad * 2 then name = string.sub(name, 1, floor(#name * (w - pad * 2) / lw)) end
  if h >= lh * 2 + 2 then
    text(x + pad, y + 1, name, SMLSIZE, K.dim)
  else
    lh = 0
  end
  local uw, sh = 0
  if unit and unit ~= "" then
    uw, sh = measure(unit, SMLSIZE, 15)
    uw = uw + 2
  end
  local f, tw, th = fit(v, w - uw - pad * 2, h - lh)
  local ty = y + lh + (h - lh - th) / 2
  text(x + pad, ty, v, f, c or K.text)
  if uw > 0 and tw + uw + pad * 2 <= w then
    text(x + pad + tw + 2, ty + th - sh - 1, unit, SMLSIZE, K.dim)
  end
end

local function battColor(s)
  if s.low then return K.bad end
  if (s.pct and s.pct <= C.cfg.plow + 15) or (s.cell and s.cell * 10 < C.cfg.clow + 1) then return K.warn end
  return K.text
end

local hud = C.load("hud", C, D, { ink = ink, rect = rect, text = text, measure = measure, fit = fit })

local function bar(x, y, w, h)                       -- mode, arm state and warnings
  local s = C.s
  local b = C.banner()
  local armed = C.armText()
  local aw = floor(w * 0.32)
  rect(x, y, w, h, K.panel)
  if b then
    local soft = b == "DISCOVER SENSORS" or b == "NO TELEMETRY"
    rect(x, y, w - aw, h, soft and K.line or K.bad)
    centered(x + 2, y, w - aw - 4, h, b, K.text, 2)
  else
    centered(x + 2, y, w - aw - 4, h, s.mode or s.fam or "Waiting", K.text, 2)
  end
  rect(x + w - aw, y, aw, h, s.armed and K.bad or s.armed == false and K.ok or K.line)
  centered(x + w - aw + 2, y, aw - 4, h, armed, s.armed == false and K.black or K.text, 3)
end

local function values()
  local s = C.s
  local v = {}
  local function add(name, val, unit, c) v[#v + 1] = { name, val, unit, c } end
  local a, u
  add("Battery", s.volt and fmt("%.1f", s.volt) or "--", "V", battColor(s))
  a, u = C.height(s.alt); add("Altitude", a, u)
  add(s.cells and "Cell x" .. s.cells or "Cell", s.cell and fmt("%.2f", s.cell) or "--", "V", battColor(s))
  a, u = C.speed(s.gs); add("Speed", a, u)
  add("Current", s.curr and fmt("%.1f", s.curr) or "--", "A")
  a, u = C.dist(s.hdist); add("Home", a, u)
  if s.pct then add("Remaining", fmt("%d", C.round(s.pct)), "%", battColor(s))
  else add("Used", s.mah and fmt("%d", C.round(s.mah)) or "--", "mAh") end
  a, u = C.speed(s.vs); add("Climb", a, u)
  return v
end

local function flight(x, y, w, h)
  if w >= h then return hud(x, y, w, h) end
  local hh = floor(h * 0.6)                          -- portrait: values under the horizon
  hud(x, y, w, hh)
  local s, cw, ch = C.s, floor(w / 2), floor((h - hh) / 2)
  local y1 = y + hh + 1
  local c = battColor(s)
  cell(x, y1, cw - 1, ch - 1, "Battery", s.volt and fmt("%.1f", s.volt) or "--", "V", c)
  cell(x, y1 + ch, cw - 1, ch - 1, s.cells and "Cell x" .. s.cells or "Cell",
    s.cell and fmt("%.2f", s.cell) or "--", "V", c)
  local a, u = C.height(s.alt)
  cell(x + cw, y1, cw - 1, ch - 1, "Altitude", a, u)
  a, u = C.dist(s.hdist)
  cell(x + cw, y1 + ch, cw - 1, ch - 1, "Home", a, u)
end

local function scaleBar(x, y, k)                     -- a round distance about 60 px long
  local goal, best = 60 / k, 10
  for _, d in ipairs({ 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000 }) do
    if d <= goal * 1.3 then best = d end
  end
  local v, u = C.dist(best)
  local len = floor(best * k)
  rect(x, y, len, 2, K.text)
  text(x + len + 4, y - 9, v .. " " .. u, SMLSIZE, K.text)
end

local function map(x, y, w, h)
  local s = C.s
  local top = math.max(24, floor(h * 0.11))
  bar(x, y, w, top)
  local my, mh = y + top + 2, h - top - 2
  rect(x, my, w, mh, K.panel)
  local box = { floor(x), floor(my), floor(x + w - 1), floor(my + mh - 1) }
  local function dot(px, py, r, c)
    if px - r >= box[1] and px + r <= box[3] and py - r >= box[2] and py + r <= box[4] then
      rect(px - r, py - r, r * 2 + 1, r * 2 + 1, c)
    end
  end
  -- OpenTX holds one custom color at a time, so lines there are all drawn in the plain color
  local function pen(c) return direct and c or ink(K.text) end
  local ok, m, k = D.map(C, box, {
    pad = 24, size = 11, gap = 14, route = pen(K.route), trail = pen(K.trail), plane = pen(K.text),
    wp = function(px, py, n, active, total)
      if total > 25 and not active then
        lcd.drawFilledRectangle(px - 2, py - 2, 5, 5, pen(K.route))
        return
      end
      dot(px, py, active and 5 or 3, active and K.ok or K.route)
      if h > 200 and px < box[3] - 26 and py > box[2] + 16 then
        text(px + 5, py - 15, "" .. n, SMLSIZE, K.dim)
      end
      pen(K.text)
    end,
    home = function(px, py)
      dot(px, py, 6, K.ok)
      pen(K.text)
    end,
  })
  if not ok then
    centered(x, my, w, mh, m and m.n > 0 and "Loading mission" or "Waiting for GPS", K.dim, 3)
    return
  end
  scaleBar(x + 6, my + mh - 8, k)
  local d, u = C.dist(s.hdist)
  text(x + 6, my + 2, "Home " .. d .. " " .. u, SMLSIZE, K.text)
  local a, au = C.height(s.alt)
  text(x + 6, my + 18, "Alt " .. a .. " " .. au, SMLSIZE, K.text)
  local t = ""
  if m then t = m.loading and "Loading mission" or m.far and "Mission is over 50 km away"
    or m.n .. (m.cut and "+" or "") .. " waypoints" end
  if s.wp and s.wp > 0 then
    d, u = C.dist(s.wpdist)
    t = "Next WP " .. s.wp .. ": " .. d .. " " .. u
  end
  if t ~= "" then
    local tw = measure(t, SMLSIZE, 15)
    text(x + w - tw - 6, my + 2, t, SMLSIZE, K.route)
  end
end

local function messages(x, y, w, h)
  local s = C.s
  local top = math.max(24, floor(h * 0.11))
  bar(x, y, w, top)
  if s.msgN == 0 then centered(x, y + top, w, h - top, "No messages yet", K.dim, 3) return end
  local _, rh = measure("Ag", SMLSIZE, 15)
  rh = rh + 2
  local rows = floor((h - top - 4) / rh)
  for i = 0, math.min(rows, 40) - 1 do
    local n = s.msgN - 1 - i
    if n < 0 then break end
    local m = s.msgs[n % 40]
    text(x + 4, y + top + 4 + i * rh,
      C.time(m.ft) .. "  " .. m.text .. (m.n > 1 and " (x" .. m.n .. ")" or ""), SMLSIZE,
      m.sev <= 3 and K.bad or m.sev == 4 and K.warn or K.text)
  end
end

local function details(x, y, w, h)
  local s = C.s
  local top = math.max(24, floor(h * 0.11))
  bar(x, y, w, top)
  local v = {}
  local function add(name, val, unit) v[#v + 1] = { name, val, unit } end
  add("Autopilot", s.fam or "?")
  add("Latitude", s.lat and fmt("%.5f", s.lat) or "--")
  add("Longitude", s.lon and fmt("%.5f", s.lon) or "--")
  add("HDOP", s.hdop and fmt("%.1f", s.hdop) or "--")
  add("Airspeed", C.speed(s.as))
  add("Wind", C.speed(s.wspd))
  add("Throttle", s.thr and "" .. s.thr or "--", "%")
  add("Above ground", C.height(s.agl or s.rng))
  add("Max altitude", C.height(s.stat.alt))
  add("Max distance", C.dist(s.stat.dist))
  add("Max speed", C.speed(s.stat.gs))
  add("Lowest volts", s.stat.volt and fmt("%.1f", s.stat.volt) or "--", "V")
  add("Max current", s.stat.curr and fmt("%.1f", s.stat.curr) or "--", "A")
  add("Battery 2", s.volt2 and fmt("%.1f", s.volt2) or "--", "V")
  add("RPM", s.rpm and fmt("%d", C.round(s.rpm)) or "--")
  add("Armed from", (s.armBySwitch and not s.star) and "Switch" or s.armed ~= nil and "Autopilot" or "--")
  local cols = w >= h and 4 or 2
  local rows = math.ceil(#v / cols)
  local cw, ch = floor(w / cols), floor((h - top - 2) / rows)
  for i = 1, #v do
    cell(x + ((i - 1) % cols) * cw, y + top + 2 + floor((i - 1) / cols) * ch, cw - 2, ch - 2,
      v[i][1], v[i][2], v[i][3])
  end
end

local function small(x, y, w, h)                     -- home screen tiles
  local s = C.s
  local top = floor(h * 0.36)
  if h < 60 then top = 0 else bar(x, y, w, top) end
  local v = values()
  local pick = w >= 220 and { 1, 2, 6 } or { 1, 2 }
  local cw = floor(w / #pick)
  for i = 1, #pick do
    local q = v[pick[i]]
    cell(x + (i - 1) * cw, y + top + 1, cw - 1, h - top - 1, q[1], q[2], q[3], q[4])
  end
  if top == 0 and (C.banner() and s.link) then rect(x, y, w, 3, K.bad) end
end

function U.draw(page, x, y, w, h)
  if h < 150 or w < 200 then return small(x, y, w, h) end
  rect(x, y, w, h, K.bg)
  if page == 2 then map(x, y, w, h)
  elseif page == 3 then messages(x, y, w, h)
  elseif page == 4 then details(x, y, w, h)
  else flight(x, y, w, h) end
end

function U.note(t, x, y, w, h)
  local tw = measure(t, 0, 20)
  rect(x + (w - tw) / 2 - 10, y + h / 2 - 18, tw + 20, 36, K.black)
  centered(x, y + h / 2 - 18, w, 36, t, K.text, 3)
end

U.reloadMission = D.reloadMission
return U
