-- Zachypoo Telemetry for black and white radios (GPL-3.0-or-later)
-- Model settings > Display > Script > ztelem
local C, U

local function init()
  C = loadScript("/SCRIPTS/ZTELEM/core.lua")()
  U = loadScript("/SCRIPTS/ZTELEM/ui_bw.lua")(C)
end

local function background()
  if C then C.tick() end
end

local function run(event)
  if not U then init() end
  return U.run(event)
end

return { init = init, background = background, run = run }
