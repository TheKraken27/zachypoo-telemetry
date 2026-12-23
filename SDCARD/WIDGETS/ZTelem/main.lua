-- Zachypoo Telemetry widget for color radios (GPL-3.0-or-later)
local C, U                                           -- shared by every copy of the widget

local options = {
  { "Page", VALUE, 1, 1, 4 },                        -- 1 flight, 2 map, 3 messages, 4 details
  { "NextPage", SOURCE, 0 },                         -- a switch that steps through the pages
}

local function create(zone, opts)
  if not C then
    C = loadScript("/SCRIPTS/ZTELEM/core.lua")()
    U = loadScript("/SCRIPTS/ZTELEM/ui_color.lua")(C)
  end
  return { zone = zone, options = opts, page = opts.Page or 1 }
end

local function update(w, opts)
  w.options = opts
  w.page = opts.Page or 1
end

local function background(w) C.tick() end

local function turn(w, by) w.page = (w.page - 1 + by) % U.PAGES + 1 end

local function refresh(w, event, touch)
  C.tick()
  local src = w.options.NextPage
  if src and src ~= 0 then
    local v = getValue(src)
    local on = type(v) == "number" and v > 512
    if on and w.held == false then turn(w, 1) end
    w.held = on
  end
  local x, y, zw, zh = w.zone.x, w.zone.y, w.zone.w, w.zone.h
  if event ~= nil then                               -- full screen
    x, y, zw, zh = 0, 0, LCD_W, LCD_H
    local e = event
    if e ~= 0 then
      if (e == EVT_VIRTUAL_NEXT_PAGE or e == EVT_VIRTUAL_NEXT) then turn(w, 1)
      elseif (e == EVT_VIRTUAL_PREV_PAGE or e == EVT_VIRTUAL_PREV) then turn(w, -1)
      elseif e == EVT_TOUCH_TAP and touch then turn(w, touch.x < zw / 3 and -1 or 1)
      elseif e == EVT_VIRTUAL_ENTER_LONG and w.page == 2 then
        w.note, w.noteT = C.setHome() and "Home set here" or "No GPS yet", C.now
        U.reloadMission()
      end
    end
  elseif lcd.sizeText then
    x, y = 0, 0                                      -- EdgeTX draws relative to the widget
  end
  U.draw(w.page, x, y, zw, zh)
  if w.note then
    if C.now - w.noteT > 200 then w.note = nil else U.note(w.note, x, y, zw, zh) end
  end
end

return { name = "ZTelem", options = options, create = create, update = update,
  background = background, refresh = refresh }
