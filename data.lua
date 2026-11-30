data:extend({
  {
    -- Name kept from 0.5.x so existing key bindings survive the update.
    type = "custom-input",
    name = "hsl-pin-under-cursor",
    key_sequence = "P",
    consuming = "game-only",
    include_selected_prototype = true,
    action = "lua",
    order = "a"
  },
  {
    type = "custom-input",
    name = "hsl-pin-five",
    key_sequence = "SHIFT + P",
    consuming = "none",
    include_selected_prototype = true,
    action = "lua",
    order = "b"
  },
  {
    type = "custom-input",
    name = "hsl-unpin-under-cursor",
    key_sequence = "ALT + P",
    consuming = "none",
    include_selected_prototype = true,
    action = "lua",
    order = "c"
  },
  {
    type = "custom-input",
    name = "hsl-toggle-window",
    key_sequence = "CONTROL + P",
    consuming = "none",
    action = "lua",
    order = "d"
  }
})
