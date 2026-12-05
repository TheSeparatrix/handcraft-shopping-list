-- Resolving what is under the cursor, and turning it into a list entry.
-- (Only registered when Pyanodons is not active.)

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api
local lists = H.lists

H.isolate()

describe("selected_prototype", function()
  for _, case in ipairs({
    {"item", "iron-plate", {item = "iron-plate"}},
    {"recipe", "iron-gear-wheel", {recipe = "iron-gear-wheel"}},
    {"entity", "assembling-machine-1", {item = "assembling-machine-1"}},
    {"tile", "stone-path", {item = "stone-brick"}},
  }) do
    local base_type, name, expected = case[1], case[2], case[3]
    test("base_type " .. base_type .. ": " .. name, function()
      H.eq(api.target_from_prototype_data{base_type = base_type, derived_type = "x", name = name}, expected)
    end)
  end

  test("unknown names and types give nil", function()
    H.eq(api.target_from_prototype_data{base_type = "item", name = "hsl-no-such-item"}, nil)
    H.eq(api.target_from_prototype_data{base_type = "technology", name = "automation"}, nil)
    H.eq(api.target_from_prototype_data(nil), nil)
  end)
end)

describe("sprite paths", function()
  test("item, recipe and entity sprites", function()
    H.eq(api.target_from_sprite_path("item/iron-plate"), {item = "iron-plate"})
    H.eq(api.target_from_sprite_path("recipe/iron-gear-wheel"), {recipe = "iron-gear-wheel"})
    H.eq(api.target_from_sprite_path("entity/stone-furnace"), {item = "stone-furnace"})
  end)
  test("anything else gives nil", function()
    H.eq(api.target_from_sprite_path("utility/close"), nil)
    H.eq(api.target_from_sprite_path("item/hsl-no-such-item"), nil)
    H.eq(api.target_from_sprite_path(nil), nil)
  end)
end)

describe("entities in the world", function()
  test("a building gives the item that places it", function()
    local furnace = H.create_entity{name = "stone-furnace"}
    H.eq(api.target_from_entity(furnace), {item = "stone-furnace"})
  end)

  test("a ghost gives the item of the ghosted building", function()
    local ghost = H.create_entity{name = "entity-ghost", inner_name = "assembling-machine-1"}
    H.eq(api.target_from_entity(ghost), {item = "assembling-machine-1"})
  end)

  test("map view: the building at the cursor position is found", function()
    local furnace = H.create_entity{name = "stone-furnace", position = {x = -30, y = -30}}
    local player = H.mock_player()
    H.eq(api.target_from_world_position(player, {cursor_position = furnace.position}), {item = "stone-furnace"})
    H.eq(api.target_from_world_position(player, {cursor_position = furnace.position, in_gui = true}), nil, "in_gui")
  end)
end)

describe("toggle_entry_mode", function()
  test("recipe entry -> collect entry -> recipe entry, keeping count and place", function()
    local player = H.mock_player()
    local list = lists.of(player)
    local entries = list.entries
    lists.add(list, "iron-gear-wheel", "iron-gear-wheel", 1)
    lists.add(list, "plastic-bar", "plastic-bar", 4)
    lists.add(list, "iron-plate", nil, 1)
    H.truthy(api.toggle_entry_mode(player, "plastic-bar"))
    H.eq(entries[2], {item = "plastic-bar", count = 4})
    H.truthy(api.toggle_entry_mode(player, "@plastic-bar"))
    H.eq(entries[2], {item = "plastic-bar", recipe = "plastic-bar", count = 4})
  end)

  test("merges into an existing entry", function()
    local player = H.mock_player()
    local list = lists.of(player)
    lists.add(list, "plastic-bar", "plastic-bar", 4)
    lists.add(list, "plastic-bar", nil, 3)
    H.truthy(api.toggle_entry_mode(player, "plastic-bar"))
    H.eq(list.entries, {{item = "plastic-bar", count = 7}})
  end)

  test("collect entries without a recipe stay as they are", function()
    local player = H.mock_player()
    local list = lists.of(player)
    lists.add(list, "iron-ore", nil, 2)
    H.falsy(api.toggle_entry_mode(player, "@iron-ore"))
    H.eq(list.entries[1], {item = "iron-ore", count = 2})
  end)
end)

describe("pin_target removing (-1)", function()
  test("reduces the entry and removes it at zero", function()
    local player = H.mock_player()
    local list = lists.of(player)
    lists.add(list, "iron-gear-wheel", "iron-gear-wheel", 2)
    api.pin_target(player, {item = "iron-gear-wheel"}, -1)
    H.eq(list.entries[1].count, 1)
    api.pin_target(player, {item = "iron-gear-wheel"}, -1)
    H.eq(#list.entries, 0)
  end)

  test("also finds collect entries", function()
    local player = H.mock_player()
    local list = lists.of(player)
    lists.add(list, "iron-plate", nil, 3)
    api.pin_target(player, {item = "iron-plate"}, -1)
    H.eq(list.entries[1].count, 2)
  end)

  test("reports items that are not on the list", function()
    local player = H.mock_player()
    api.pin_target(player, {item = "iron-gear-wheel"}, -1)
    local message = api.pdata(player.index).message
    H.truthy(message and message.error, "error message")
    H.eq(message.text[1], "hsl.not-on-list")
  end)

  test("reports when nothing is under the cursor", function()
    local player = H.mock_player()
    api.pin_target(player, nil, 1)
    H.eq(api.pdata(player.index).message.text[1], "hsl.nothing-under-cursor")
  end)
end)
