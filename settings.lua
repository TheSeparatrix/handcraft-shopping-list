data:extend({
  {
    type = "bool-setting",
    -- Renamed from "hsl-shared-list" (default on) in 0.7.1 so existing saves become personal.
    name = "hsl-share-list",
    setting_type = "runtime-global",
    default_value = false,
    order = "a"
  },
  {
    type = "bool-setting",
    name = "hsl-auto-remove",
    setting_type = "runtime-per-user",
    default_value = true,
    order = "b"
  },
  {
    type = "bool-setting",
    name = "hsl-show-button",
    setting_type = "runtime-per-user",
    default_value = true,
    order = "c"
  }
})
