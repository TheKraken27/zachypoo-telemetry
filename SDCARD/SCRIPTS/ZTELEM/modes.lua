-- Zachypoo Telemetry - flight mode names (GPL-3.0-or-later)
-- Loaded only when the autopilot family changes, then released.
-- Lists start at mode number 0. "" = unused number.
local which = ...

if which == "plane" then
  return { [0] = "Manual", "Circle", "Stabilize", "Training", "Acro", "FlyByWireA", "FlyByWireB",
    "Cruise", "Autotune", "", "Auto", "RTL", "Loiter", "Takeoff", "AvoidADSB", "Guided",
    "Initializing", "QStabilize", "QHover", "QLoiter", "QLand", "QRTL", "QAutotune", "QAcro",
    "Thermal", "LoiterQLand", "AutoLand", "Glide" }
elseif which == "copter" then
  return { [0] = "Stabilize", "Acro", "AltHold", "Auto", "Guided", "Loiter", "RTL", "Circle", "",
    "Land", "", "Drift", "", "Sport", "Flip", "Autotune", "PosHold", "Brake", "Throw", "AvoidADSB",
    "GuidedNoGPS", "SmartRTL", "FlowHold", "Follow", "ZigZag", "SystemID", "Autorotate", "AutoRTL",
    "Turtle" }
elseif which == "rover" then
  return { [0] = "Manual", "Acro", "", "Steering", "Hold", "Loiter", "Follow", "Simple", "Dock",
    "Circle", "Auto", "RTL", "SmartRTL", "", "", "Guided", "Initializing" }
elseif which == "blimp" then
  return { [0] = "Land", "Manual", "Velocity", "Loiter", "RTL" }
elseif which == "px4" then            -- vehicle_status nav_state, named as in QGroundControl
  return { [0] = "Manual", "Altitude", "Position", "Mission", "Hold", "Return", "Position Slow",
    "Guided Course", "Altitude Cruise", "Parking", "Acro", "", "Descend", "Terminate", "Offboard",
    "Stabilized", "", "Takeoff", "Land", "Follow Me", "Precision Land", "Orbit", "VTOL Takeoff",
    "External 1", "External 2", "External 3", "External 4", "External 5", "External 6",
    "External 7", "External 8" }
end
return {}
