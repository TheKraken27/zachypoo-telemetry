-- Zachypoo Telemetry - black and white screens, 128x64 and 212x64 (GPL-3.0-or-later)
local C = ...
local D = C.load("draw")
local U = {}
local W, H = LCD_W, LCD_H
local fmt = string.format
local page, scroll, note, noteT = 1, 0, nil, 0
local PAGES = 4
local FILL = FORCE or 0

local function text(x, y, t, f) lcd.drawText(x, y, t, f or 0) end

local function topBar()
  local s = C.s
  lcd.drawFilledRectangle(0, 0, W, 9, FILL)
  local b = C.banner()
  if b and C.now % 200 < 120 then
    text(1, 1, b, SMLSIZE + INVERS)
  else
    text(1, 1, s.mode or s.fam or "---", SMLSIZE + INVERS)
  end
  if not b then text(W - 1, 1, C.armText(), SMLSIZE + INVERS + RIGHT) end
end

local function label(x, y, name, v, unit)
  text(x, y, name, SMLSIZE)
  text(x + 12, y, v .. (unit or ""), SMLSIZE)
end

local function flight()
  local s = C.s
  local hw = W >= 200 and 84 or 52
  local x0 = W >= 200 and 64 or 38
  local box = { x0, 10, x0 + hw - 1, 54 }
  if s.roll and s.pitch and s.link then
    D.horizon(box, s.roll, s.pitch, 2, 1, function(x, y, w, h)
      -- a dotted ground keeps the aircraft mark readable
      for i = x, x + w - 1 do lcd.drawLine(i, y, i, y + h - 1, DOTTED, FILL) end
    end)
    local r = math.rad(s.roll)
    local d = s.pitch
    local cx, cy = (box[1] + box[3]) / 2 + d * math.sin(r), 32 + d * math.cos(r)
    D.line(cx - 100 * math.cos(r), cy + 100 * math.sin(r), cx + 100 * math.cos(r),
      cy - 100 * math.sin(r), box, FILL)
  else
    text(x0 + 3, 28, "no attitude", SMLSIZE)
  end
  local cx = C.round((box[1] + box[3]) / 2)
  lcd.drawFilledRectangle(cx - 9, 31, 6, 2, FILL)
  lcd.drawFilledRectangle(cx + 4, 31, 6, 2, FILL)
  lcd.drawFilledRectangle(cx - 1, 31, 3, 2, FILL)
  lcd.drawRectangle(box[1] - 1, 9, hw + 2, 47, FILL)

  text(0, 11, s.volt and fmt("%.1fV", s.volt) or "--V", s.low and INVERS or 0)
  text(0, 21, s.cell and fmt("%.2f/c", s.cell) or "", SMLSIZE)
  text(0, 30, s.curr and fmt("%.0fA", s.curr) or "--A", SMLSIZE)
  text(0, 39, s.mah and fmt("%dmAh", C.round(s.mah)) or "", SMLSIZE)
  text(0, 48, s.pct and fmt("%d%%", C.round(s.pct)) or "", SMLSIZE)

  local x = box[3] + 4
  local v, u = C.height(s.alt)
  text(x, 11, v .. u)
  v, u = C.speed(s.gs)
  text(x, 21, v .. (W >= 200 and u or ""), 0)
  v, u = C.dist(s.hdist)
  text(x, 31, v .. u, SMLSIZE)
  if s.hbrg and s.hdist and s.hdist >= 3 then
    D.arrow(W - 9, 46, 7, s.hbrg - (s.yaw or 0), { x, 38, W - 1, 54 }, FILL)
  end
  if s.yaw then text(x, 42, fmt("%03d", C.round(s.yaw) % 360), SMLSIZE) end

  text(0, H - 7, (s.sats and s.sats .. "sat " or "") .. (s.fix and C.fix() or ""), SMLSIZE)
  text(W - 1, H - 7, C.time(s.flight), SMLSIZE + RIGHT)
end

local function map()
  local s = C.s
  local box = { 0, 10, W - 1, H - 9 }
  local ok, m = D.map(C, box, {
    pad = 6, size = 5, gap = 4, route = FILL, trail = FILL, plane = FILL,
    wp = function(x, y, _, active)
      local r = active and 2 or 1
      lcd.drawFilledRectangle(x - r, y - r, r * 2 + 1, r * 2 + 1, FILL)
    end,
    home = function(x, y) text(x - 2, y - 3, "H", SMLSIZE + INVERS) end,
  })
  if not ok then text(W / 2 - 30, 28, "Waiting for GPS", SMLSIZE) end
  local v, u = C.dist(s.hdist)
  text(0, H - 7, "H " .. v .. u, SMLSIZE)
  if s.wp and s.wp > 0 then
    v, u = C.dist(s.wpdist)
    text(W - 1, H - 7, "WP" .. s.wp .. " " .. v .. u, SMLSIZE + RIGHT)
  elseif m then
    text(W - 1, H - 7, m.loading and "loading" or m.far and "mission far away" or m.n .. " WP",
      SMLSIZE + RIGHT)
  end
end

local function messages()
  local s = C.s
  if s.msgN == 0 then text(2, 28, "No messages", SMLSIZE) return end
  local rows = 7
  if scroll > s.msgN - rows then scroll = math.max(0, s.msgN - rows) end
  if scroll > 40 - rows then scroll = 40 - rows end
  local wide = W >= 200 and 42 or 26
  for i = 0, rows - 1 do
    local n = s.msgN - 1 - scroll - i
    local m = n >= 0 and n > s.msgN - 41 and s.msgs[n % 40]
    if m then
      text(0, 10 + i * 7, string.sub((m.n > 1 and m.n .. "x " or "") .. m.text, 1, wide),
        SMLSIZE + (m.sev <= 3 and INVERS or 0))
    end
  end
end

local function details()
  local s = C.s
  local x2 = W / 2 + 2
  local function row(x, i, name, v) text(x, 3 + i * 8, name, SMLSIZE) text(x + 26, 3 + i * 8, v, SMLSIZE) end
  local function join(a, b) return a .. b end
  row(0, 1, "FC", s.fam or "?")
  row(0, 2, "Lat", s.lat and fmt("%.4f", s.lat) or "--")
  row(0, 3, "Lon", s.lon and fmt("%.4f", s.lon) or "--")
  row(0, 4, "Wind", s.wspd and join(C.speed(s.wspd)) or "--")
  row(0, 5, "Asp", join(C.speed(s.as)))
  row(0, 6, "Thr", s.thr and s.thr .. "%" or "--")
  row(x2, 1, "Max H", join(C.height(s.stat.alt)))
  row(x2, 2, "Max D", join(C.dist(s.stat.dist)))
  row(x2, 3, "Max S", join(C.speed(s.stat.gs)))
  row(x2, 4, "Min V", s.stat.volt and fmt("%.1f", s.stat.volt) or "--")
  row(x2, 5, "Max A", s.stat.curr and fmt("%.0f", s.stat.curr) or "--")
  row(x2, 6, "HDOP", s.hdop and fmt("%.1f", s.hdop) or "--")
end

local function is(e, ...)
  for i = 1, select("#", ...) do
    local x = select(i, ...)
    if x and e == x then return true end
  end
  return false
end

function U.run(event)
  C.tick()
  if event and event ~= 0 then
    if is(event, EVT_VIRTUAL_NEXT_PAGE, EVT_VIRTUAL_MENU) then page = page % PAGES + 1
    elseif is(event, EVT_VIRTUAL_PREV_PAGE) then page = (page - 2) % PAGES + 1
    elseif is(event, EVT_VIRTUAL_NEXT, EVT_VIRTUAL_NEXT_REPT, EVT_VIRTUAL_INC, EVT_VIRTUAL_INC_REPT) then
      if page == 3 and scroll < C.s.msgN - 7 then scroll = scroll + 1 else page = page % PAGES + 1; scroll = 0 end
    elseif is(event, EVT_VIRTUAL_PREV, EVT_VIRTUAL_PREV_REPT, EVT_VIRTUAL_DEC, EVT_VIRTUAL_DEC_REPT) then
      if page == 3 and scroll > 0 then scroll = scroll - 1 else page = (page - 2) % PAGES + 1; scroll = 0 end
    elseif is(event, EVT_VIRTUAL_ENTER_LONG) and page == 2 then
      if killEvents then killEvents(event) end
      note, noteT = C.setHome() and "Home set" or "No GPS yet", C.now
      D.reloadMission()
    end
  end
  lcd.clear()
  topBar()
  if page == 1 then flight() elseif page == 2 then map() elseif page == 3 then messages() else details() end
  if note then
    if C.now - noteT > 200 then note = nil
    else
      lcd.drawFilledRectangle(W / 2 - 32, 26, 64, 11, FILL)
      text(W / 2 - 28, 28, note, SMLSIZE + INVERS)
    end
  end
  return 0
end

return U
