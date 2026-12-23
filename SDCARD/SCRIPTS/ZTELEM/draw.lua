-- Zachypoo Telemetry - drawing helpers for every screen (GPL-3.0-or-later)
-- EdgeTX 2.11+ rejects fractions as coordinates and OpenTX misbehaves when lines leave the
-- screen, so everything is rounded and clipped here.
local D = {}
local floor, abs, cos, sin, rad = math.floor, math.abs, math.cos, math.sin, math.rad
local missionLib, mission, missionFor

function D.line(x1, y1, x2, y2, box, flags)          -- box = {left, top, right, bottom}, inclusive
  local l, t, r, b = box[1], box[2], box[3], box[4]
  if x1 >= l and x1 <= r and x2 >= l and x2 <= r and y1 >= t and y1 <= b and y2 >= t and y2 <= b then
    lcd.drawLine(floor(x1), floor(y1), floor(x2), floor(y2), SOLID, flags)       -- the usual case
    return
  end
  local t0, t1, dx, dy = 0, 1, x2 - x1, y2 - y1
  for i = 1, 4 do
    local p, q
    if i == 1 then p, q = -dx, x1 - box[1]
    elseif i == 2 then p, q = dx, box[3] - x1
    elseif i == 3 then p, q = -dy, y1 - box[2]
    else p, q = dy, box[4] - y1 end
    if p == 0 then
      if q < 0 then return end
    else
      local r = q / p
      if p < 0 then
        if r > t1 then return end
        if r > t0 then t0 = r end
      else
        if r < t0 then return end
        if r < t1 then t1 = r end
      end
    end
  end
  x1, y1 = x1 + 0.5, y1 + 0.5                        -- to nearest: a hair outside must not become -1
  lcd.drawLine(floor(x1 + t0 * dx), floor(y1 + t0 * dy), floor(x1 + t1 * dx), floor(y1 + t1 * dy),
    SOLID, flags)
end

-- Horizon. ground(x, y, w, h, fill) paints one strip; ladder flags may be nil.
function D.horizon(box, roll, pitch, strip, ppd, ground, flags, fill)
  local x0, y0, x1, y1 = box[1], box[2], box[3], box[4]
  local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
  local r = rad(roll)
  local upside = cos(r) < 0
  local c, sn = cos(r), sin(r)
  if c > -0.02 and c < 0.02 then c = upside and -0.02 or 0.02 end
  local slope = -sn / c                              -- right wing down: horizon rises to the right
  local mid = cy + pitch * ppd / c                   -- nose up: horizon moves down
  local w, at, rise = strip, mid + slope * (x0 + strip / 2 - cx) + 0.5, slope * strip
  for x = x0, x1, strip do
    if x + w > x1 + 1 then w = x1 + 1 - x end
    local y = floor(at)
    at = at + rise
    if y < y0 then y = y0 elseif y > y1 + 1 then y = y1 + 1 end
    if upside then
      if y > y0 then ground(x, y0, w, y - y0, fill) end
    elseif y <= y1 then
      ground(x, y, w, y1 + 1 - y, fill)
    end
  end
  if not flags then return end
  for a = -30, 30, 10 do
    local d = (pitch - a) * ppd                      -- distance below the centre along "aircraft down"
    local half = a == 0 and (x1 - x0) or (x1 - x0) / 8
    local px, py = cx + d * sin(r), cy + d * cos(r)
    local dx, dy = half * cos(r), -half * sin(r)
    if a == 0 or abs(d) < (y1 - y0) * 0.45 then
      D.line(px - dx, py - dy, px + dx, py + dy, box, flags)
    end
  end
end

-- The ground as a polygon: the box cut along the horizon line, d pixels below the middle.
-- sn and c are the sine and cosine of the roll. EdgeTX only.
function D.ground(box, sn, c, d, flags)
  local cx, cy = (box[1] + box[3]) / 2, (box[2] + box[4]) / 2
  local reach = abs(sn) * (box[3] - cx) + abs(c) * (box[4] - cy)
  if d >= reach then return end                      -- all of the box is above the line
  if d <= -reach then
    lcd.drawFilledRectangle(box[1], box[2], box[3] - box[1] + 1, box[4] - box[2] + 1, flags)
    return
  end
  local vx, vy, n = {}, {}, 0
  local px, py = box[1], box[4]                      -- previous corner: bottom left
  local pd = sn * (px - cx) + c * (py - cy) - d      -- above zero = below the horizon
  for i = 1, 4 do
    local x = (i == 2 or i == 3) and box[3] or box[1]
    local y = i >= 3 and box[4] or box[2]
    local e = sn * (x - cx) + c * (y - cy) - d
    if (e > 0) ~= (pd > 0) then
      local f = pd / (pd - e)
      n = n + 1
      vx[n], vy[n] = floor(px + (x - px) * f + 0.5), floor(py + (y - py) * f + 0.5)
    end
    if e > 0 then n = n + 1; vx[n], vy[n] = x, y end
    px, py, pd = x, y, e
  end
  for i = 3, n do
    lcd.drawFilledTriangle(vx[1], vy[1], vx[i - 1], vy[i - 1], vx[i], vy[i], flags)
  end
end

-- arrow pointing at angle a (degrees, 0 = up)
function D.arrow(x, y, size, a, box, flags)
  local function p(d, r) return x + r * sin(rad(a + d)), y - r * cos(rad(a + d)) end
  local ax, ay = p(0, size)
  local bx, by = p(145, size)
  local cx, cy = p(215, size)
  local ex, ey = p(180, size * 0.35)
  D.line(ax, ay, bx, by, box, flags); D.line(bx, by, ex, ey, box, flags)
  D.line(ex, ey, cx, cy, box, flags); D.line(cx, cy, ax, ay, box, flags)
end

-- Loads the mission for this model piece by piece. Returns the mission, or nil.
function D.mission(C)
  if missionFor ~= C.model then
    missionFor = C.model
    missionLib = missionLib or C.load("mission")
    mission = missionLib.open(C.model)
  end
  if mission and mission.loading then missionLib.step(mission) end
  return mission
end

function D.reloadMission() missionFor = nil end          -- also run after moving home

-- The route in metres from the map's origin, worked out once per mission and home position.
local route = {}
local function project(m, lat0, lon0, ke, kn)
  if route.m == m and route.lat == lat0 and route.lon == lon0 then return route end
  route = { m = m, lat = lat0, lon = lon0, x = {}, y = {}, n = 0, loN = 0, hiN = 0, loE = 0, hiE = 0 }
  local r = route
  local dn, de = 0, (m[2] - lon0) * ke
  dn = (m[1] - lat0) * kn
  m.far = dn * dn + de * de > 50000 * 50000          -- another field: must not squash the map
  if m.far then return r end
  for i = 1, m.n do
    local e, v = (m[i * 3 - 1] - lon0) * ke, (m[i * 3 - 2] - lat0) * kn
    r.x[i], r.y[i] = e, v
    if v < r.loN then r.loN = v elseif v > r.hiN then r.hiN = v end
    if e < r.loE then r.loE = e elseif e > r.hiE then r.hiE = e end
  end
  r.n = m.n
  return r
end

-- North-up map: route, trail, home and aircraft, zoomed to fit. st has the colours.
-- Every point is inside the box by construction, so lines need no clipping. EdgeTX stops a
-- widget after 20000 instructions, which is why this avoids function calls in its loops.
function D.map(C, box, st)
  local s, m = C.s, D.mission(C)
  local ready = m and m.n > 0 and not m.loading
  local lat0, lon0 = s.hlat or s.lat, s.hlon or s.lon
  if not lat0 and ready then lat0, lon0 = m[1], m[2] end
  if not lat0 then return false, m end
  local kn = 111319.5
  local ke = kn * cos(rad(lat0))
  local old = route
  local r = ready and project(m, lat0, lon0, ke, kn)
  if r and r ~= old then return false, m end         -- that was enough work for one frame
  local loN, hiN, loE, hiE = 0, 0, 0, 0
  if r then loN, hiN, loE, hiE = r.loN, r.hiN, r.loE, r.hiE end
  local tx, ty, tr = {}, {}, s.trail
  local tn = tr and tr.n or 0
  for i = 1, tn + 1 do                               -- the trail, then the aircraft itself
    local lat, lon = s.lat or lat0, s.lon or lon0
    if i <= tn then lat, lon = tr[i * 2 - 1], tr[i * 2] end
    local e, v = (lon - lon0) * ke, (lat - lat0) * kn
    tx[i], ty[i] = e, v
    if v < loN then loN = v elseif v > hiN then hiN = v end
    if e < loE then loE = e elseif e > hiE then hiE = e end
  end
  local pad = st.pad
  local k = math.min((box[3] - box[1] - 2 * pad) / math.max(hiE - loE, 40),
    (box[4] - box[2] - 2 * pad) / math.max(hiN - loN, 40))
  local ox = (box[1] + box[3]) / 2 - (loE + hiE) / 2 * k
  local oy = (box[2] + box[4]) / 2 + (loN + hiN) / 2 * k
  local draw, solid, fl = lcd.drawLine, SOLID, floor
  local a, b, lx, ly
  if r and r.n > 0 then
    local rx, ry, flags = r.x, r.y, st.route
    local mark, gap, wp, n = st.wp, st.gap, s.wp, r.n
    local gx, gy = -99, -99
    for i = 1, n do
      a, b = fl(ox + rx[i] * k), fl(oy - ry[i] * k)
      if lx and (a ~= lx or b ~= ly) then draw(lx, ly, a, b, solid, flags) end
      lx, ly = a, b
      local num = m[i * 3]
      if num == wp or a - gx > gap or gx - a > gap or b - gy > gap or gy - b > gap then
        mark(a, b, num, num == wp, n)                -- markers that would overlap are skipped
        gx, gy = a, b
      end
    end
  end
  lx = nil
  local flags = st.trail
  for i = 1, tn do
    a, b = fl(ox + tx[i] * k), fl(oy - ty[i] * k)
    if lx and (a ~= lx or b ~= ly) then draw(lx, ly, a, b, solid, flags) end
    lx, ly = a, b
  end
  if s.hlat then st.home(fl(ox), fl(oy)) end
  if s.lat then
    D.arrow(fl(ox + tx[tn + 1] * k), fl(oy - ty[tn + 1] * k), st.size, s.yaw or 0, box, st.plane)
  end
  return true, m, k
end

return D
