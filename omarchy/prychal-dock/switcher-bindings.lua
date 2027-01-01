local state_key = "__prychal_dock_switcher_bindings"
local state = rawget(_G, state_key)
local next_dispatch = hl.dsp.event("prychal.switch.next")
local previous_dispatch = hl.dsp.event("prychal.switch.previous")
local commit_dispatch = hl.dsp.event("prychal.switch.commit")

if not state then
  state = { alt_down = {} }
  rawset(_G, state_key, state)

  hl.on("input.keyboard.key", function(code, _, key_state)
    -- XKB keycodes for Alt_L and Alt_R (evdev keycodes + 8).
    if code ~= 64 and code ~= 108 then
      return
    end

    if key_state == 1 then
      state.alt_down[code] = true
    elseif key_state == 0 then
      local was_down = state.alt_down[code] == true
      state.alt_down[code] = nil
      if was_down and next(state.alt_down) == nil then
        hl.dispatch(commit_dispatch)
      end
    end
  end)
end

hl.unbind("ALT + TAB")
hl.unbind("ALT + SHIFT + TAB")
hl.bind("ALT + TAB",
  next_dispatch,
  { description = "Prychal Dock switcher: next", ["repeat"] = true })
hl.bind("ALT + SHIFT + TAB",
  previous_dispatch,
  { description = "Prychal Dock switcher: previous", ["repeat"] = true })
