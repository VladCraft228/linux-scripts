local active_binds = {}
local bind_calls = 0
local unbind_calls = {}
local callbacks = {}
local dispatches = {}

local function find_bind(keys)
  for _, binding in ipairs(active_binds) do
    if binding.keys == keys then
      return binding
    end
  end
end

hl = {
  dsp = {
    event = function(name)
      return { event = name }
    end
  },
  unbind = function(keys)
    unbind_calls[#unbind_calls + 1] = keys
    for index = #active_binds, 1, -1 do
      if active_binds[index].keys == keys then
        table.remove(active_binds, index)
      end
    end
  end,
  bind = function(keys, dispatcher, options)
    bind_calls = bind_calls + 1
    active_binds[#active_binds + 1] = {
      keys = keys,
      dispatcher = dispatcher,
      options = options
    }
  end,
  on = function(event, callback)
    callbacks[event] = callback
  end,
  dispatch = function(dispatcher)
    dispatches[#dispatches + 1] = dispatcher
  end
}

dofile("switcher-bindings.lua")

assert(#unbind_calls == 2)
assert(unbind_calls[1] == "ALT + TAB")
assert(unbind_calls[2] == "ALT + SHIFT + TAB")
assert(bind_calls == 2)
assert(#active_binds == 2)
assert(find_bind("ALT + TAB").dispatcher.event == "prychal.switch.next")
assert(find_bind("ALT + SHIFT + TAB").dispatcher.event == "prychal.switch.previous")
assert(find_bind("ALT + TAB").options["repeat"] == true)

dofile("switcher-bindings.lua")
assert(bind_calls == 4)
assert(#unbind_calls == 4)
assert(#active_binds == 2)
local callback_count = 0
for _ in pairs(callbacks) do
  callback_count = callback_count + 1
end
assert(callback_count == 1)

local on_key = callbacks["input.keyboard.key"]
on_key(64, "Alt_L", 1)
on_key(108, "Alt_R", 1)
on_key(50, "Shift_L", 0)
on_key(64, "Alt_L", 0)
assert(#dispatches == 0)
on_key(108, "Alt_R", 0)
assert(#dispatches == 1)
assert(dispatches[1].event == "prychal.switch.commit")
