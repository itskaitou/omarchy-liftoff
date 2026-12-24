-- Written by Liftoff; `setup.sh off` removes it.

-- The overview starts out looking like the desktop, so a fade would only hide
-- the first part of the motion.
hl.layer_rule({ match = { namespace = "^liftoff$" }, no_anim = true, animation = "none" })

-- Three fingers up: follow the fingers if the Hyprland plugin is loaded,
-- otherwise open in one motion.
pcall(hl.gesture, { fingers = 3, direction = "up", action = "unset" }) -- there may be none
if not (hl.plugin and hl.plugin.liftoff and hl.plugin.liftoff.bind(3)) then
  hl.gesture({ fingers = 3, direction = "up", action = function() hl.dispatch(hl.dsp.global("liftoff:toggle")) end })
end

hl.on("hyprland.start", function()
  hl.exec_cmd('"${XDG_DATA_HOME:-$HOME/.local/share}/liftoff/load.sh"')
end)
