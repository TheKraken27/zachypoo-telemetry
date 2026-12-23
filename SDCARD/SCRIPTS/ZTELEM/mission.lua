-- Zachypoo Telemetry - reads mission files saved by ground stations (GPL-3.0-or-later)
--   .waypoints / .txt   Mission Planner, MCS, APM Planner, MAVProxy ("QGC WPL 110")
--   .plan               QGroundControl
--   .mission            MCS (JSON), or INAV Configurator and mwp (XML)
-- A file is read a little at a time, because radios stop scripts that work for too long.
local M = {}
local DIR = "/SCRIPTS/ZTELEM/MISSION/"
local EXT = { "waypoints", "plan", "mission", "txt" }
local MAX = 100
local file, kind, rest, cmd, seq, lat, inside

local function add(m, n, lat, lon)
  lat, lon = tonumber(lat), tonumber(lon)
  if not lat or not lon or (lat == 0 and lon == 0) then return end
  if lat < -90 or lat > 90 or lon < -180 or lon > 180 then return end
  if m.n >= MAX then m.cut = true return end
  m.n = m.n + 1
  m[m.n * 3 - 2], m[m.n * 3 - 1], m[m.n * 3] = lat, lon, tonumber(n) or m.n
end

-- Looks for <model name>.<ext>, then mission.<ext>
function M.open(modelName)
  if file then io.close(file) file = nil end
  local names = { modelName, "mission" }
  for i = 1, 2 do
    for j = 1, #EXT do
      local f = io.open(DIR .. names[i] .. "." .. EXT[j], "r")
      if f then
        file, kind, rest, cmd, seq, lat, inside = f, EXT[j], "", nil, nil, nil, false
        return { n = 0, name = names[i] .. "." .. EXT[j], loading = true }
      end
    end
  end
  return nil
end

local function wpl(m, line)                          -- index cur frame cmd p1 p2 p3 p4 lat lon alt auto
  local n, c, lat, lon = string.match(line,
    "^%s*(%d+)%s+%d+%s+%d+%s+(%d+)%s+%S+%s+%S+%s+%S+%s+%S+%s+(%S+)%s+(%S+)")
  if n and tonumber(n) > 0 and tonumber(c) < 96 then add(m, n, lat, lon) end    -- row 0 is home
end

local function inav(m, tag)
  local n = string.match(tag, 'no="(%d+)"')
  if n and not string.find(tag, 'action="SET_POI"') and not string.find(tag, 'action="JUMP"') then
    add(m, n, string.match(tag, 'lat="([^"]+)"'), string.match(tag, 'lon="([^"]+)"'))
  end
end

-- QGroundControl writes keys in alphabetical order: command, doJumpId, frame, params
local function plan(m)
  while true do
    local a, b, key, val = string.find(rest, '"(%a+)"%s*:%s*([%d%[][^,%]]*)')
    if not a then
      if #rest > 200 then rest = string.sub(rest, -60) end
      return
    end
    if key == "params" then
      local e = string.find(rest, "]", a, true)
      if not e then rest = string.sub(rest, a) return end
      if cmd and cmd < 96 then
        local lat, lon = string.match(string.sub(rest, a, e),
          "%[[^,]*,[^,]*,[^,]*,[^,]*,%s*([^,%s]+)%s*,%s*([^,%s]+)")
        add(m, seq, lat, lon)
      end
      cmd = nil
      b = e
    elseif b == #rest then                           -- number may continue in the next piece
      rest = string.sub(rest, a)
      return
    elseif key == "command" then cmd = tonumber(val)
    elseif key == "doJumpId" then seq = tonumber(val) end
    rest = string.sub(rest, b + 1)
  end
end

-- MCS keeps the whole plan in one file: home, mission, fence, rally... all with the same field
-- names, so only rows between "mission" and "fence" count. Returns true at the end of them.
local function mcs(m)
  while true do
    local a, b, key, val = string.find(rest, '"(%a+)"%s*:%s*([%[%-%+%.%deE]*)')
    if not a then
      if #rest > 200 then rest = string.sub(rest, -60) end
      return false
    end
    if b == #rest then                               -- value may continue in the next piece
      rest = string.sub(rest, a)
      return false
    end
    if key == "mission" then
      if val == "[" then inside, seq = true, 0 end
    elseif key == "fence" then return true
    elseif inside then
      if key == "command" then cmd, lat, seq = tonumber(val), nil, seq + 1
      elseif key == "x" then lat = val
      elseif key == "y" and cmd and cmd < 96 then add(m, seq, lat, val) end
    end
    rest = string.sub(rest, b + 1)
  end
end

local function finish(m)
  io.close(file)
  file, rest, m.loading = nil, nil, false
end

function M.step(m)                                   -- call until m.loading is false
  if not file then m.loading = false return end
  local piece = io.read(file, kind == "mcs" and 400 or 160)
  if not piece or piece == "" then
    if kind == "waypoints" or kind == "txt" then wpl(m, rest) end
    return finish(m)
  end
  if kind == "mission" and rest == "" and string.find(piece, "^%s*{") then kind = "mcs" end
  rest = rest .. piece
  if kind == "mcs" then
    if mcs(m) then finish(m) end
    return
  end
  if kind == "plan" then return plan(m) end
  local mark = kind == "mission" and ">" or "\n"
  while true do
    local e = string.find(rest, mark, 1, true)
    if not e then break end
    local part = string.sub(rest, 1, e)
    rest = string.sub(rest, e + 1)
    if kind == "mission" then
      if string.find(part, "<missionitem", 1, true) or string.find(part, "<MISSIONITEM", 1, true) then
        inav(m, part)
      end
    else
      wpl(m, part)
    end
  end
  if #rest > 1000 then rest = "" end                 -- not a mission file
end

return M
