-- Smoke tests over every prototype of the loaded mod set. These do not know any recipe, so
-- they run with any mods (base, Space Age, Pyanodons, ...).

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

H.isolate()

describe("whole mod set", function()
  test("compute_plan handles every hand-craftable item at once", function()
    local index = api.get_index(H.mock_player())
    local force = H.force()
    local entries, count = {}, 0
    for item_name in pairs(index.by_item) do
      local candidate = api.find_recipe_for_item(force, index, item_name, false)
      if candidate then
        entries[#entries + 1] = {item = item_name, recipe = candidate.name, count = 3}
        count = count + 1
      end
    end
    H.truthy(count > 0, "some hand-craftable items")
    local plan = api.compute_plan(H.mock_player(H.character()), entries)
    H.eq(#plan.statuses, count, "one status per entry")
    for _, row in ipairs(plan.raws) do
      H.truthy(row.need > 0 and row.need == math.floor(row.need), "whole positive need for " .. row.name)
    end
    print("smoke: planned " .. count .. " items, " .. #plan.raws .. " raw materials")
  end)

  test("byproduct recipes are never picked automatically", function()
    local index = api.get_index(H.mock_player())
    local force = H.force()
    for item_name in pairs(index.by_item) do
      for _, intermediate in ipairs({true, false}) do
        local candidate = api.find_recipe_for_item(force, index, item_name, intermediate)
        if candidate then
          H.truthy(candidate.priority < api.BYPRODUCT_PRIORITY, item_name .. " via " .. candidate.name)
        end
      end
    end
  end)

  test("recipes with allow_decomposition = false are never used for intermediates", function()
    local index = api.get_index(H.mock_player())
    local force = H.force()
    for item_name in pairs(index.by_item) do
      local candidate = api.find_recipe_for_item(force, index, item_name, true)
      if candidate then
        H.truthy(candidate.allow_decomposition and candidate.allow_as_intermediate, item_name .. " via " .. candidate.name)
      end
    end
  end)

  test("a hand index can be built for every character prototype", function()
    local characters = prototypes.get_entity_filtered{{filter = "type", type = "character"}}
    local built = 0
    for _, proto in pairs(characters) do
      local index = api.get_index_for_prototype(proto)
      H.truthy(index and index.by_item, proto.name)
      built = built + 1
    end
    H.truthy(built >= 1, "at least the default character")
  end)

  test("every machine-index candidate can be unfolded without errors", function()
    local player = H.mock_player()
    local c = api.make_view_ctx(player, api.get_player_list(player))
    local count = 0
    for item_name in pairs(api.get_machine_index().by_item) do
      local candidate = api.unfold_candidate(c, item_name)
      if candidate then
        api.pick_machine(c, candidate)
        api.tree_children(candidate, 1)
        count = count + 1
      end
    end
    H.truthy(count > 0, "some unfoldable items")
  end)
end)
