local toolName = "TNS|ZTelem Setup|TNE"
-- Zachypoo Telemetry settings for the current model (GPL-3.0-or-later)
-- Turn the wheel to move, press to edit, press again to finish. Saved on every change.
local M, cfg, name, armList
local sel, edit, top, failed = 1, false, 1, false
local color = LCD_W >= 320

local function init()
  M = loadScript("/SCRIPTS/ZTELEM/config.lua")()
  name = M.model()
  cfg = M.load(name)
  armList = M.switches()
end

local function choices(it) return it[1] == "armsw" and armList or type(it[4]) == "table" and it[4] end

local function index(list, v)
  for i = 1, #list do if list[i] == v then return i end end
  return 1
end

local function shown(it)
  local v = cfg[it[1]]
  if it[1] == "armsw" then return v end
  if choices(it) then return it[4][v] end
  if v == 0 then return it[1] == "cells" and "Auto" or "Off" end
  if it[1] == "clow" then return string.format("%.1f V", v / 10) end
  return "" .. v
end

local function change(it, by)
  local k, list = it[1], choices(it)
  if k == "armsw" then
    cfg[k] = list[(index(list, cfg[k]) - 1 + by) % #list + 1]
  elseif list then
    cfg[k] = (cfg[k] - 1 + by) % #list + 1
  else
    cfg[k] = math.max(it[4], math.min(it[5], cfg[k] + by * it[6]))
  end
  failed = not M.save(name, cfg)
end

local function run(event, touch)
  if not M then init() end
  local n, e = #M.items, event or 0
  local by = 0
  local rowH = color and math.floor((LCD_H - 34) / (LCD_H >= 300 and n or 9)) or 9
  local rows = color and math.floor((LCD_H - 34) / rowH) or 6
  if e ~= 0 then
    if e == EVT_VIRTUAL_EXIT then
      if not edit then return 1 end
      edit = false
    elseif e == EVT_VIRTUAL_ENTER then edit = not edit
    elseif e == EVT_TOUCH_TAP and touch and touch.y >= 34 then
      local row = top + math.floor((touch.y - 34) / rowH)
      if row <= n then
        if row == sel then change(M.items[sel], touch.x < LCD_W / 2 and -1 or 1) end
        sel = row
      end
    elseif e == EVT_VIRTUAL_NEXT or e == EVT_VIRTUAL_INC or e == EVT_VIRTUAL_NEXT_REPT or e == EVT_VIRTUAL_INC_REPT then by = 1
    elseif e == EVT_VIRTUAL_PREV or e == EVT_VIRTUAL_DEC or e == EVT_VIRTUAL_PREV_REPT or e == EVT_VIRTUAL_DEC_REPT then by = -1 end
  end
  if by ~= 0 then
    if edit then change(M.items[sel], by) else sel = (sel - 1 + by) % n + 1 end
  end
  if sel < top then top = sel elseif sel >= top + rows then top = sel - rows + 1 end

  lcd.clear()
  local title = failed and "CANNOT SAVE - check SD card" or "ZTelem: " .. name
  if color then
    lcd.drawText(8, 5, title, 0)
    lcd.drawLine(0, 30, LCD_W - 1, 30, SOLID, 0)
  else
    lcd.drawText(1, 1, title, SMLSIZE)
    lcd.drawLine(0, 8, LCD_W - 1, 8, SOLID, FORCE or 0)
  end
  for i = 0, rows - 1 do
    local it = M.items[top + i]
    if it then
      local on = top + i == sel
      local y = color and 34 + i * rowH or 10 + i * rowH
      local f = color and (LCD_W < 400 and SMLSIZE or 0) or SMLSIZE
      lcd.drawText(color and 24 or 6, y, it[2], f)
      if on then lcd.drawText(color and 8 or 0, y, ">", f) end
      lcd.drawText(color and math.floor(LCD_W * 0.55) or math.floor(LCD_W * 0.62), y, shown(it),
        f + (on and (edit and INVERS + BLINK or INVERS) or 0))
    end
  end
  return 0
end

return { init = init, run = run }
