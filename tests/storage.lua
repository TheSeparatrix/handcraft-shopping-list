-- Persistent state: list keys and the share setting, merging, pruning after mod changes,
-- migration from 0.5.x.

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api
local lists = H.lists

H.isolate()

describe("lists.key", function()
  test("personal list by default, force list when hsl-share-list is on", function()
    local player = H.mock_player()
    settings.global["hsl-share-list"] = {value = false}
    H.eq(lists.key(player), "player-" .. H.MOCK_INDEX)
    settings.global["hsl-share-list"] = {value = true}
    H.eq(lists.key(player), "force-" .. player.force.index)
  end)

  test("lists.get creates a list with all fields", function()
    local list = lists.get("hsl-test-key")
    H.eq(list, {entries = {}, unfolded = {}, recipe_choice = {}})
    H.truthy(storage.lists["hsl-test-key"] == list, "stored")
  end)
end)

describe("lists.merge", function()
  test("adds counts, unions unfolded items and keeps the target's recipe choice", function()
    local source = {
      entries = {{item = "iron-gear-wheel", recipe = "iron-gear-wheel", count = 2}, {item = "iron-plate", count = 5}},
      unfolded = {["iron-plate"] = true},
      recipe_choice = {["iron-plate"] = "a", ["copper-plate"] = "b"},
    }
    local target = lists.get("hsl-test-target")
    target.entries = {{item = "iron-gear-wheel", recipe = "iron-gear-wheel", count = 1}}
    target.recipe_choice = {["iron-plate"] = "keep"}
    lists.merge(source, target)
    H.eq(target.entries, {
      {item = "iron-gear-wheel", recipe = "iron-gear-wheel", count = 3},
      {item = "iron-plate", count = 5},
    }, "entries")
    H.eq(target.unfolded, {["iron-plate"] = true}, "unfolded")
    H.eq(target.recipe_choice, {["iron-plate"] = "keep", ["copper-plate"] = "b"}, "recipe_choice")
  end)
end)

describe("lists.prune", function()
  test("drops vanished items and empty counts, replaces vanished recipes, merges duplicates", function()
    local list = lists.get("hsl-test-prune")
    list.entries = {
      {item = "hsl-no-such-item", count = 3},
      {item = "iron-plate", count = 0},
      {item = "iron-plate", count = 2},
      {item = "iron-plate", count = 4},
      {item = "iron-gear-wheel", recipe = "hsl-no-such-recipe", count = 1},
    }
    list.unfolded = {["iron-plate"] = true, ["hsl-no-such-item"] = true}
    list.recipe_choice = {["iron-plate"] = "hsl-no-such-recipe", ["hsl-no-such-item"] = "iron-plate"}

    lists.prune()

    local by_item = {}
    for _, entry in ipairs(list.entries) do by_item[entry.item] = entry end
    H.eq(#list.entries, 2, "entry count")
    H.eq(by_item["iron-plate"].count, 6, "duplicates merged")
    local gear = by_item["iron-gear-wheel"]
    H.truthy(gear, "gear entry kept")
    H.truthy(gear.recipe == nil or prototypes.recipe[gear.recipe] ~= nil, "gear recipe replaced or turned into collect")
    H.eq(list.unfolded, {["iron-plate"] = true}, "unfolded")
    H.eq(list.recipe_choice, {}, "recipe_choice")
  end)
end)

describe("lists.prune replacement recipes", function()
  test("an item without a hand recipe gets its machine recipe", function()
    if script.active_mods["pycoalprocessing"] then return end -- base-game recipe names
    local list = lists.get("hsl-test-prune-machine")
    list.entries = {{item = "iron-plate", recipe = "hsl-no-such-recipe", count = 2}}
    lists.prune()
    H.eq(list.entries, {{item = "iron-plate", recipe = "iron-plate", count = 2}})
  end)
end)

describe("sync_list_mode", function()
  test("switching sharing on creates a (possibly empty) force list for every force", function()
    settings.global["hsl-share-list"] = {value = true}
    api.sync_list_mode()
    for _, force in pairs(game.forces) do
      H.truthy(storage.lists["force-" .. force.index], "list for force " .. force.name)
    end
  end)

  test("switching sharing off hands a force list out once", function()
    local force = H.force()
    local shared = lists.get("force-" .. force.index)
    shared.entries = {{item = "iron-plate", count = 1}}
    settings.global["hsl-share-list"] = {value = false}
    api.sync_list_mode()
    H.truthy(shared.distributed, "marked as distributed")
    H.eq(#shared.entries, 1, "shared list itself is kept")
  end)
end)

describe("migrate_old_storage (0.5.x)", function()
  test("converts storage.hsl pins into list entries and removes storage.hsl", function()
    local player = game.get_player(1)
    settings.global["hsl-share-list"] = {value = false}
    storage.hsl = {[1] = {pinned = {
      {name = "iron-gear-wheel", amount = 3},
      {name = "hsl-no-such-item", amount = 1},
    }}}
    if player then storage.lists["player-1"] = {entries = {}} end

    api.migrate_old_storage()

    H.eq(storage.hsl, nil, "storage.hsl")
    if player then
      local entries = storage.lists["player-1"].entries
      H.eq(#entries, 1, "entry count")
      H.eq(entries[1].item, "iron-gear-wheel")
      H.eq(entries[1].count, 3)
    else
      print("migrate_old_storage: no player 1 in this save, only the cleanup was checked")
    end
  end)
end)
