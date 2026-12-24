-- Written by Liftoff; `setup.sh off` removes it.

-- The overview starts out looking like the desktop, so a fade would only hide
-- the first part of the motion.
hl.layer_rule({ match = { namespace = "^liftoff$" }, no_anim = true, animation = "none" })

-- Three fingers up: follow the fingers if the Hyprland plugin is loaded.
-- Otherwise load.sh makes it open in one motion, from outside: here, replacing a
-- swipe that may not exist would put an error on the screen.
local load = '"${XDG_DATA_HOME:-$HOME/.local/share}/liftoff/load.sh"'
if hl.plugin and hl.plugin.liftoff then
  hl.plugin.liftoff.bind(3)
else
  hl.exec_cmd(load .. " swipe")
end

hl.on("hyprland.start", function() hl.exec_cmd(load) end)
