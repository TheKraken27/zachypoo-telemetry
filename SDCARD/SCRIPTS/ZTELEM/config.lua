-- Zachypoo Telemetry - settings, one small text file per model (GPL-3.0-or-later)
local M = {}
local floor = math.floor
local DIR = "/SCRIPTS/ZTELEM/CFG/"

-- key, label, default, then either a list of choices or min, max, step
M.items = {
  { "fw", "Firmware", 1, { "Auto", "ArduPilot", "PX4", "INAV" } },
  { "link", "Radio link", 1, { "Auto", "CRSF / ELRS", "FrSky S.Port" } },
  { "armsw", "Arm switch", 1, nil },          -- choices filled in by M.switches()
  { "cells", "Battery cells", 0, 0, 24, 1 },  -- 0 = guess from the first voltage
  { "clow", "Low cell x0.1V", 35, 25, 42, 1 },
  { "plow", "Low battery %", 20, 0, 60, 5 },
  { "maxalt", "Max altitude m", 0, 0, 2000, 10 },
  { "maxdist", "Max distance m", 0, 0, 20000, 100 },
  { "units", "Units", 1, { "Metric", "Imperial" } },
  { "sound", "Sounds", 1, { "Voice", "Beeps", "Off" } },
}

-- Only offer switches this radio has. The name is saved, not the position in the list.
function M.switches()
  local out, n = { "None" }, 1
  local names = "sa sb sc sd se sf sg sh si sj SW1 SW2 SW3 SW4 SW5 SW6"
  for s in string.gmatch(names, "%w+") do
    if getFieldInfo(s) then
      out[n + 1] = s .. " up"
      out[n + 2] = s .. " down"
      n = n + 2
    end
  end
  return out, n
end

function M.model()
  local i = model.getInfo()
  local name = i and i.name or ""
  name = string.gsub(name, "[^%w%-_ ]", "_")
  if name == "" then name = "model" end
  return name
end

function M.defaults()
  local c = {}
  for i = 1, #M.items do c[M.items[i][1]] = M.items[i][3] end
  c.armsw = "None"
  return c
end

function M.load(name)
  local c = M.defaults()
  local f = io.open(DIR .. name .. ".txt", "r")
  if not f then return c end
  local s = io.read(f, 512) or ""
  io.close(f)
  for k, v in string.gmatch(s, "(%w+)=([^\r\n]*)") do
    if k == "armsw" then
      c.armsw = v
    elseif c[k] ~= nil and tonumber(v) then
      c[k] = floor(tonumber(v))
    end
  end
  -- a damaged file must never put a setting outside its range
  for i = 1, #M.items do
    local it = M.items[i]
    if it[1] ~= "armsw" then
      local lo, hi = it[4], it[5]
      if hi == nil then lo, hi = 1, #it[4] end
      if c[it[1]] < lo or c[it[1]] > hi then c[it[1]] = it[3] end
    end
  end
  return c
end

function M.save(name, c)
  local f = io.open(DIR .. name .. ".txt", "w")
  if not f then return false end
  for i = 1, #M.items do
    local k = M.items[i][1]
    io.write(f, k .. "=" .. c[k] .. "\n")
  end
  io.close(f)
  return true
end

return M
