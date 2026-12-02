-- Keep only the app-drawn titlebar on the two Prychal windows.
if hl.plugin and hl.plugin.hyprbars then
  hl.window_rule({
    match = { title = "^Prychal Dock (Settings|Apps)$" },
    ["hyprbars:no_bar"] = true,
  })
end
