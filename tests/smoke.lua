-- Smoke tests over every prototype of the loaded mod set. These do not know any recipe, so
-- they run with any mods (base, Space Age, Pyanodons, ...).

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api
local catalog = H.catalog

H.isolate()

describe("whole mod set", function()
  test("compute_plan handles every hand-craftable item at once", function()
    local player = H.mock_player()
    local entries, count = {}, 0
    for item_name in pairs(prototypes.item) do
      local candidate = catalog.hand_recipe(player, item_name, false)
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
    local player = H.mock_player()
    for item_name in pairs(prototypes.item) do
      for _, intermediate in ipairs({true, false}) do
        local candidate = catalog.hand_recipe(player, item_name, intermediate)
        if candidate then
          H.truthy(candidate.priority < catalog.BYPRODUCT_PRIORITY, item_name .. " via " .. candidate.name)
        end
      end
    end
  end)

  test("recipes with allow_decomposition = false are never used for intermediates", function()
    local player = H.mock_player()
    for item_name in pairs(prototypes.item) do
      local candidate = catalog.hand_recipe(player, item_name, true)
      if candidate then
        H.truthy(candidate.allow_decomposition and candidate.allow_as_intermediate, item_name .. " via " .. candidate.name)
      end
    end
  end)

  test("hand recipes can be looked up for every character prototype", function()
    local characters = prototypes.get_entity_filtered{{filter = "type", type = "character"}}
    local built = 0
    for _, proto in pairs(characters) do
      local player = H.mock_player({valid = true, prototype = proto})
      catalog.hand_recipe(player, "hsl-no-such-item", false)
      built = built + 1
    end
    H.truthy(built >= 1, "at least the default character")
  end)

  test("every item can be unfolded without errors", function()
    local player = H.mock_player()
    local cache = {}
    local count = 0
    for item_name in pairs(prototypes.item) do
      local candidate = catalog.unfold_recipe(player, item_name)
      if candidate then
        catalog.machine_for(player, candidate, cache)
        api.tree_children(candidate, 1)
        count = count + 1
      end
    end
    H.truthy(count > 0, "some unfoldable items")
  end)
end)
