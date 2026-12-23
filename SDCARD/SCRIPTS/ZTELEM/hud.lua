-- Zachypoo Telemetry - color HUD in the style of MCS (GPL-3.0-or-later)
-- Layout, scales and colors follow the HUD of MCS - Mission Control System (GPL-3.0),
-- https://github.com/Mat-Map-Lab/MCS, src/panels/hud. Added here: home arrow, cell voltage,
-- flight timer in place of the clock, and a lasting ARMED label.
local C, D, G = ...
local ink, rect, text, fit = G.ink, G.rect, G.text, G.fit
local measure = lcd.sizeText or G.measure           -- called often, so without the wrapper
local floor, abs, max, min, sin, cos, rad = math.floor, math.abs, math.max, math.min, math.sin, math.cos, math.rad
local fmt, drawLine, drawText = string.format, lcd.drawLine, lcd.drawText
local rgb = lcd.RGB
local clear = lcd.drawFilledTriangle ~= nil          -- EdgeTX: triangles and see-through boxes

local WHITE, BLACK = rgb(255, 255, 255), rgb(0, 0, 0)
local SKY_TOP, SKY, SKY_LOW = rgb(15, 79, 168), rgb(45, 115, 200), rgb(80, 150, 232)
local GROUND, GROUND_LOW = rgb(150, 103, 50), rgb(100, 67, 30)
local RED, GREEN, YELLOW = rgb(255, 32, 32), rgb(48, 224, 96), rgb(255, 208, 0)
local PILL_RED, PILL_GREEN, AMBER = rgb(200, 34, 26), rgb(39, 163, 58), rgb(240, 192, 0)
local ORANGE, FAINT, PANEL = rgb(255, 128, 48), rgb(150, 160, 170), rgb(27, 36, 48)
local NAMES = { [0] = "N", [45] = "NE", [90] = "E", [135] = "SE", [180] = "S", [225] = "SW", [270] = "W", [315] = "NW" }

local ARC = { -60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60 }

local lh                                             -- height of the small font

local function shade(x, y, w, h)
  if clear then lcd.drawFilledRectangle(floor(x), floor(y), floor(w), floor(h), ink(BLACK), 9) end
end

local function outlined(x, y, t, f, c)               -- readable on sky and ground
  x, y = floor(x), floor(y)
  lcd.drawText(x + 1, y + 1, t, f + ink(BLACK))
  lcd.drawText(x, y, t, f + ink(c or WHITE))
end

local function right(x, y, t, f, c) outlined(x - measure(t, f, lh), y, t, f, c) end

local function box(x, y, w, h)
  rect(x, y, w, h, BLACK)
  lcd.drawRectangle(floor(x), floor(y), floor(w), floor(h), ink(WHITE))
end

local function pill(cx, y, t, bg, fg)
  local w = measure(t, SMLSIZE, 15)
  rect(cx - w / 2 - 5, y, w + 10, lh, bg)
  text(cx - w / 2, y, t, SMLSIZE, fg or WHITE)
end

local function heading(s, x, y, w, k)
  local cx, h, ppd = floor(x + w / 2), lh + floor(6 * k), w / 70
  shade(x, y, w, h)
  local yaw = s.yaw
  if yaw then
    -- one color per loop: OpenTX keeps a single custom color, and setting it once is cheaper
    local white, y2 = ink(WHITE), y + h - 1
    for i = floor((yaw - 35) / 5) + 1, floor((yaw + 35) / 5) do
      local tx, n = floor(cx + (i * 5 - yaw) * ppd), i * 5 % 360
      local big = n % 15 == 0
      if tx >= x and tx < x + w then
        drawLine(tx, y2 - (big and 4 or 2), tx, y2, SOLID, white)
        if big then
          local t = NAMES[n] or "" .. n
          local tw = measure(t, SMLSIZE, 15)
          local lx = floor(tx - tw / 2)
          if lx > x and lx + tw < x + w then
            drawText(lx, y, t, SMLSIZE + (NAMES[n] and ink(YELLOW) or white))
            if NAMES[n] then white = ink(WHITE) end
          end
        end
      end
    end
  end
  local t = yaw and fmt("%03d", C.round(yaw) % 360) or "---"
  local tw = measure(t, SMLSIZE, 15)
  box(cx - tw / 2 - 5, y + h, tw + 10, lh + 1)
  text(cx - tw / 2, y + h, t, SMLSIZE, WHITE)
end

-- Speed on the left, altitude on the right. SI value in, shown in the pilot's unit.
local function tape(x, y, w, h, left, si, mul, unit)
  x, y, w, h = floor(x), floor(y), floor(w), floor(h)
  shade(x, y, w, h)
  local cy = floor(y + h / 2)
  local v = si and si * mul
  local bh = lh + 6
  if v then
    local major, step = left and 5 or 20, left and 2.5 or 10
    local range = major * 5
    local ppu, edge, dir = h / range, left and x + w - 1 or x, left and -1 or 1
    local first = floor((v - range / 2) / step) + 1
    local white, half, tx = ink(WHITE), lh / 2, edge + dir * 10
    local y2, hi, lo = y + h, cy - bh / 2 - lh / 2, cy + bh / 2 + lh * 1.5
    local short, long = edge + dir * 4, edge + dir * 7
    for i = first, first + floor(range / step) - 1 do
      local a = i * step
      local ty = floor(cy - (a - v) * ppu)
      if ty >= y and ty < y2 then
        local big = a % major == 0
        drawLine(edge, ty, big and long or short, ty, SOLID, white)
        -- numbers that the value box would half cover are left out
        if big and (ty < hi or ty > lo) and ty - half >= y and ty + half <= y2 then
          local t = "" .. floor(a)
          drawText(left and tx - measure(t, SMLSIZE, 15) or tx, floor(ty - half), t, SMLSIZE + white)
        end
      end
    end
  end
  box(x + 1, cy - bh / 2, w - 2, bh)
  local t = v and "" .. C.round(v) or "---"
  local f, tw, th = fit(t, w - 6, bh, 2)
  text(x + (w - tw) / 2, cy - th / 2, t, f, WHITE)
  tw = measure(unit, SMLSIZE, 15)
  box(x + (w - tw) / 2 - 3, cy + bh / 2, tw + 6, lh)
  text(x + (w - tw) / 2, cy + bh / 2, unit, SMLSIZE, WHITE)
end

local function rollArc(s, cx, top, r, b)
  local cy = top + r
  local lx, ly
  local white = ink(WHITE)
  -- points too close to the edge are left out, which is cheaper than clipping every line
  local x0, y0, x1, y1 = b[1] + 8, b[2] + 8, b[3] - 8, b[4] - 8
  local roll, far = rad(s.roll), r + 7 + lh * 0.6
  for i = 1, #ARC do                                 -- the arc turns with the horizon
    local a = ARC[i]
    local t = rad(a) - roll
    local sn, c = sin(t), cos(t)
    local x, y = floor(cx + sn * r), floor(cy - c * r)
    local major = a % 30 == 0
    local q = r + (major and 7 or 4)
    if x < x0 or x > x1 or y < y0 or y > y1 then
      lx, major = nil, false
    else
      if lx then drawLine(lx, ly, x, y, SOLID, white) end
      drawLine(x, y, floor(cx + sn * q), floor(cy - c * q), SOLID, white)
      lx, ly = x, y
    end
    if major then
      if a ~= 0 then
        q = far
        local n = "" .. abs(a)
        local w = measure(n, SMLSIZE, 15)
        local px, py = floor(cx + sn * q - w / 2), floor(cy - c * q - lh / 2)
        if px >= b[1] and px + w < b[3] and py >= b[2] and py + lh < b[4] then
          drawText(px, py, n, SMLSIZE + white)
        end
      end
    end
  end
  local p = floor(top + 2)
  if clear then
    lcd.drawFilledTriangle(cx, p, cx - 6, p + 9, cx + 6, p + 9, ink(RED))
  else
    for i = 0, 3 do rect(cx - i * 2, p + i * 2, i * 4 + 1, 2, RED) end
  end
end

local function ladder(s, x, w, ppd, b, reach)       -- reach: how far from the middle, to clear the arc
  local r = rad(s.roll)
  local sn, c = sin(r), cos(r)
  local cx, cy = (b[1] + b[3]) / 2, (b[2] + b[4]) / 2
  local d = s.pitch * ppd                            -- the horizon line itself
  local hx, hy = cx + d * sn, cy + d * c
  local far = b[3] - b[1] + b[4] - b[2]
  local white, line = ink(WHITE), D.line
  line(hx - far * c, hy + far * sn, hx + far * c, hy - far * sn, b, white)
  line(hx - far * c, hy + far * sn + 1, hx + far * c, hy - far * sn + 1, b, white)
  local span = min(17, reach / ppd)
  for i = floor((s.pitch - span) / 5) + 1, floor((s.pitch + span) / 5) do
    local p = i * 5
    if p ~= 0 and p >= -90 and p <= 90 then
      d = (s.pitch - p) * ppd
      local big = p % 10 == 0
      local half = big and w * 0.09 or w * 0.04
      local px, py = cx + d * sn, cy + d * c
      line(px - half * c, py + half * sn, px + half * c, py - half * sn, b, white)
      if big then
        local t = "" .. p
        local tw = measure(t, SMLSIZE, 15)
        local q = half + 5 + tw / 2
        for e = -1, 1, 2 do
          local tx, ty = floor(px + e * q * c - tw / 2), floor(py - e * q * sn - lh / 2)
          if tx > b[1] and tx + tw < b[3] and ty > b[2] and ty + lh < b[4] then
            drawText(tx, ty, t, SMLSIZE + white)
          end
        end
      end
    end
  end
end

local function symbol(cx, cy, k)
  local w = 67 * k
  local a, m, d = floor(w * 0.35), floor(w * 0.17), floor(w * 0.18)
  w = floor(w)
  local f = ink(RED)
  for i = -1, 1 do
    local y = cy + i
    drawLine(cx - w, y, cx - a, y, SOLID, f); drawLine(cx - a, y, cx - m, y + d, SOLID, f)
    drawLine(cx - m, y + d, cx, y, SOLID, f); drawLine(cx, y, cx + m, y + d, SOLID, f)
    drawLine(cx + m, y + d, cx + a, y, SOLID, f); drawLine(cx + a, y, cx + w, y, SOLID, f)
  end
end

local function link(s, x, y)                         -- right-aligned signal bars and quality
  local q = s.link and s.rssi or 0
  local t = q .. "%"
  local tw = measure(t, SMLSIZE, 15)
  outlined(x - tw, y, t, SMLSIZE)
  local lit = q > 80 and 4 or q > 50 and 3 or q > 20 and 2 or q > 0 and 1 or 0
  local c = lit <= 1 and RED or lit == 2 and YELLOW or GREEN
  for i = 1, 4 do
    local h = floor((lh - 4) * i / 4)
    rect(x - tw - 28 + i * 5, y + lh - 2 - h, 4, h, i <= lit and c or FAINT)
  end
end

local function battery(s, x, y, room)
  local c = s.low and RED or WHITE
  local h = lh - 2
  lcd.drawRectangle(floor(x), floor(y + 2), 9, h, ink(c))
  rect(x + 3, y, 3, 2, c)
  if s.pct then
    local fh = floor((h - 4) * max(0, min(100, s.pct)) / 100)
    rect(x + 2, y + 2 + h - 2 - fh, 5, fh, s.low and RED or s.pct < 40 and YELLOW or GREEN)
  end
  local t = (s.volt and fmt("%.1f", s.volt) or "--") .. "v " .. (s.curr and fmt("%.1f", s.curr) or "--") .. "A"
  if s.pct then t = t .. " " .. C.round(s.pct) .. "%" end
  outlined(x + 13, y, t, SMLSIZE, c)
  if s.cell then                                     -- only where it fits beside the middle labels
    local tw = measure(t, SMLSIZE, 15)
    local cell = fmt("%.2f/c", s.cell)
    if 13 + tw + 6 + measure(cell, SMLSIZE, 15) < room then
      outlined(x + 19 + tw, y, cell, SMLSIZE, c)
    end
  end
end

return function(x, y, W, H)
  local s = C.s
  x, y, W, H = floor(x), floor(y), floor(W), floor(H)
  local _
  _, lh = measure("8", SMLSIZE, 15)
  local k = max(0.6, min(2.2, W / 560, H / 420))     -- MCS's HUD unit
  local b = { x, y, x + W - 1, y + H - 1 }
  local cx, cy = floor(x + W / 2), floor(y + H / 2)
  local ppd = H / 50                                 -- 25 degrees up and down fill the height
  local att = s.roll and s.pitch and s.link
  local arcTop = y + lh + floor(6 * k) + lh + 9 + floor(lh * 1.1)     -- below the heading and its box

  if att then
    if clear then
      rect(x, y, W, H, SKY_TOP)
      local r, p, ground = rad(s.roll), s.pitch, D.ground
      local sn, c = sin(r), cos(r)
      ground(b, sn, c, (p - 16) * ppd, ink(SKY))
      ground(b, sn, c, (p - 7) * ppd, ink(SKY_LOW))
      ground(b, sn, c, p * ppd, ink(GROUND))
      ground(b, sn, c, (p + 12) * ppd, ink(GROUND_LOW))
    else
      rect(x, y, W, H, SKY)
      D.horizon(b, s.roll, s.pitch, max(4, floor(W / 40)), ppd, lcd.drawFilledRectangle, nil, ink(GROUND))
    end
    ladder(s, x, W, ppd, b, cy - arcTop - lh)
  else
    rect(x, y, W, H, PANEL)                          -- never draw a level horizon that isn't real
  end

  local hw = floor(W * 0.7)
  heading(s, cx - floor(hw / 2), y, hw, k)
  if att then rollArc(s, cx, arcTop, min(W, H) * 0.42, b) end
  symbol(cx, cy, k)

  -- tapes: 62% of the height, like MCS, but never over the corner readouts
  local tw = max(floor(62 * k), measure("8888", SMLSIZE, 15) + 12)
  local ty = max(y + floor(H * 0.19), y + 2 * lh + 3)
  local bottom = y + H - 3 * lh - 3
  local th = bottom - ty
  local imp = C.cfg.units == 2
  tape(x + 2, ty, tw, th, true, s.as or s.gs, imp and 2.23694 or 1, imp and "mph" or "m/s")
  tape(x + W - tw - 2, ty, tw, th, false, s.alt, imp and 3.28084 or 1, imp and "ft" or "m")

  -- climb rate bar, full scale 5 m/s
  local vw, vx = max(5, floor(8 * k)), x + W - tw - 2 - max(5, floor(8 * k)) - 4
  shade(vx, ty, vw, th)
  if s.vs then
    local len = floor(min(5, abs(s.vs)) / 5 * th / 2)
    local mid = floor(ty + th / 2)
    rect(vx + 1, s.vs >= 0 and mid - len or mid, vw - 2, len, s.vs >= 0 and GREEN or ORANGE)
  end

  -- top corners: home on the left, link and flight time on the right
  link(s, x + W - 3, y)
  right(x + W - 3, y + lh, C.time(s.flight), SMLSIZE)
  local d, u = C.dist(s.hdist)
  outlined(x + 3, y, "H " .. d .. u, SMLSIZE)
  if s.hbrg and s.hdist and s.hdist >= 3 then
    local r = max(6, floor(lh * 0.55))
    D.arrow(x + 5 + r, y + lh + r, r, s.hbrg - (s.yaw or 0), b, ink(YELLOW))
  end

  -- bottom rows
  local r1, r2, r3 = y + H - 3 * lh, y + H - 2 * lh, y + H - lh - 1
  local v, su = C.speed(s.as)
  if s.as then outlined(x + 3, r1, "AS " .. v .. su, SMLSIZE) end
  v, su = C.speed(s.gs)
  outlined(x + 3, r2, "GS " .. v .. su, SMLSIZE)
  battery(s, x + 3, r3, W / 2 - 45)

  local mode = s.mode or "Unknown"
  local f, mw, mh = fit(mode, W * 0.3, lh * 1.6, 2)
  outlined(x + W - 3 - mw, r2 - mh, mode, f, s.mode and WHITE or RED)
  if s.wp and s.wp > 0 then
    d, u = C.dist(s.wpdist)
    right(x + W - 3, r2, d .. u .. ">" .. s.wp, SMLSIZE)
  end
  local good = (s.fix or 0) >= 3 or (s.fix == nil and (s.sats or 0) >= 6)
  local g = C.fix() .. " " .. (s.sats or "--")
  if good then
    right(x + W - 3, r3, g, SMLSIZE)
  else
    pill(x + W - 8 - measure(g, SMLSIZE, 15) / 2, r3, g, PILL_RED)
  end

  if s.armed then pill(cx, r2, "ARMED", AMBER, BLACK)
  elseif s.armed == nil and s.link then pill(cx, r2, "ARM ?", AMBER, BLACK)
  elseif s.fam == "INAV" and s.mode then
    pill(cx, r2, s.mode == "Ready" and "Ready to Arm" or "Not Ready", s.mode == "Ready" and PILL_GREEN or PILL_RED)
  end
  if s.ekf ~= nil then pill(cx, r3, "EKF", s.ekf and PILL_RED or PILL_GREEN) end

  -- the big text: a warning first, then the arm state
  local big, c, bg = C.banner(), WHITE, PILL_RED
  if not big then
    bg = nil
    if s.link and s.armed == false then big, c = "DISARMED", RED
    elseif s.armed and s.t0 and C.now - s.t0 < 500 then big, c = "ARMED", GREEN
    elseif not att then big, c = "No attitude data", FAINT end
  end
  if big then
    local bw
    f, bw, mh = fit(big, W - 2 * tw - 40, H * 0.16, 1)
    local by = cy - H * 0.08 - mh
    if bg then rect(cx - bw / 2 - 8, by, bw + 16, mh, bg) end
    outlined(cx - bw / 2, by, big, f, c)
  end
  local m = s.msgN > 0 and s.msgs[(s.msgN - 1) % 40]
  if m and C.now - m.t < 1000 then                   -- the latest message, for 10 seconds
    f, mw = fit(m.text, W - 2 * tw - 30, lh * 1.5, 4)
    local t = m.text
    local room = W - 2 * tw - 30
    if mw > room then
      t = string.sub(t, 1, floor(#t * room / mw))
      mw = measure(t, SMLSIZE, 15)
    end
    outlined(cx - mw / 2, r2 - lh - 3, t, SMLSIZE, m.sev <= 3 and RED or m.sev == 4 and YELLOW or WHITE)
  end
end
