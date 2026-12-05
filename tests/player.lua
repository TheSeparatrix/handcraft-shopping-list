-- Tests that need a real, connected player with a character: the window and crafting.
-- In a headless CLI run no player is connected, so these only print "skipped". They run when
-- the tests are started in-game (FactorioTest's "Tests" button) or with `--graphics`.

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api
local lists = H.lists

H.isolate()

local function real_player()
  local player = game.get_player(1)
  if player and player.connected and player.character and player.character.valid then return player end
  local message = "skipped: needs a connected player with a character (run in-game or with --graphics)"
  print(message)
  log(message)
  return nil
end

-- Unlocks recipes on the player's force for one test and puts them back afterwards.
local function unlock(player, names)
  local previous = {}
  for _, name in ipairs(names) do
    local recipe = player.force.recipes[name]
    previous[name] = recipe.enabled
    recipe.enabled = true
  end
  after_test(function()
    for name, enabled in pairs(previous) do player.force.recipes[name].enabled = enabled end
  end)
end

local function window_was_visible(player)
  local visible = api.pdata(player.index).visible
  after_test(function()
    if visible then api.show_window(player) else api.hide_window(player) end
  end)
end

describe("window", function()
  test("pinning opens the window and lists the entry", function()
    local player = real_player()
    if not player then return end
    unlock(player, {"iron-gear-wheel"})
    window_was_visible(player)
    lists.clear(lists.of(player))

    api.pin_target(player, {item = "iron-gear-wheel"}, 2)

    local entries = lists.of(player).entries
    H.eq(#entries, 1, "entry count")
    H.eq(entries[1], {item = "iron-gear-wheel", recipe = "iron-gear-wheel", count = 2})
    local window = api.get_window(player)
    H.truthy(window and window.visible, "window visible")
    H.truthy(#window.hsl_inner.hsl_scroll.hsl_body.children > 0, "window has content")
  end)

  test("items that need a machine are pinned with their machine recipe", function()
    local player = real_player()
    if not player then return end
    window_was_visible(player)
    lists.clear(lists.of(player))

    api.pin_target(player, {item = "iron-plate"}, 1)

    H.eq(lists.of(player).entries[1], {item = "iron-plate", recipe = "iron-plate", count = 1})
    H.eq(api.pdata(player.index).message.text[1], "hsl.added-machine")
  end)

  test("items without a recipe become collect entries", function()
    local player = real_player()
    if not player then return end
    window_was_visible(player)
    lists.clear(lists.of(player))

    api.pin_target(player, {item = "iron-ore"}, 1)

    H.eq(lists.of(player).entries[1], {item = "iron-ore", count = 1})
    H.eq(api.pdata(player.index).message.text[1], "hsl.added-collect")
  end)

  test("renders hand, collect, unfolded and intermediate rows without errors", function()
    local player = real_player()
    if not player then return end
    unlock(player, {"iron-gear-wheel", "electronic-circuit", "copper-cable", "assembling-machine-1"})
    window_was_visible(player)
    local list = lists.of(player)
    lists.clear(list)
    lists.add(list, "assembling-machine-1", "assembling-machine-1", 1)
    lists.add(list, "iron-plate", nil, 5)
    lists.add(list, "plastic-bar", "plastic-bar", 2) -- machine entry with a fluid
    api.pdata(player.index).open["plastic-bar"] = true
    lists.set_unfolded(list, "iron-plate", true)
    lists.set_unfolded(list, "electronic-circuit", true)
    api.pdata(player.index).open["assembling-machine-1"] = true
    api.pdata(player.index).show_intermediates = true

    api.show_window(player)

    H.truthy(#api.get_window(player).hsl_inner.hsl_scroll.hsl_body.children > 5, "rows rendered")
  end)
end)

describe("shared lists", function()
  test("a list change made elsewhere redraws the window within one refresh interval", function()
    local player = real_player()
    if not player then return end
    window_was_visible(player)
    local list = lists.of(player)
    lists.clear(list)
    api.show_window(player)
    local body = api.get_window(player).hsl_inner.hsl_scroll.hsl_body
    local before = #body.children

    -- Like another player on a shared list: change the list, but neither refresh this player
    -- nor mark them dirty. Only the list's version tells the window to redraw.
    lists.add(list, "iron-plate", nil, 3)
    api.pdata(player.index).dirty = false

    after_ticks(11, function()
      H.eq(api.pdata(player.index).list_version, list.version, "window drew the new version")
      H.truthy(#body.children > before, "row added")
    end)
  end)
end)

describe("crafting", function()
  test("crafting takes the entry off the list, cancelling puts it back", function()
    local player = real_player()
    if not player then return end
    if not settings.get_player_settings(player)["hsl-auto-remove"].value then
      print("skipped: hsl-auto-remove is off for this player")
      return
    end
    unlock(player, {"iron-gear-wheel"})
    window_was_visible(player)
    local inventory = player.character.get_main_inventory()
    local inserted = inventory.insert{name = "iron-plate", count = 4}
    H.eq(inserted, 4, "room for 4 iron plates")
    after_test(function()
      inventory.remove{name = "iron-plate", count = 4}
    end)
    lists.clear(lists.of(player))
    lists.add(lists.of(player), "iron-gear-wheel", "iron-gear-wheel", 2)

    local started = api.craft_entry(player, "iron-gear-wheel", true)

    H.eq(started, 2, "crafts started")
    H.eq(#lists.of(player).entries, 0, "removed from the list")

    local queue_index
    for _, queued in ipairs(player.character.crafting_queue or {}) do
      if queued.recipe == "iron-gear-wheel" and not queued.prerequisite then queue_index = queued.index end
    end
    H.truthy(queue_index, "gear craft queued")
    player.character.cancel_crafting{index = queue_index, count = 2}

    local entries = lists.of(player).entries
    H.eq(#entries, 1, "back on the list")
    H.eq(entries[1].count, 2, "count restored")
  end)
end)
