-- Unfolding (view only) and machines, against the base game's prototypes.
-- (Only registered when Pyanodons is not active.)

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api
local catalog = H.catalog
local lists = H.lists

H.isolate()

describe("catalog", function()
  test("knows machine recipes, including fluid ingredients", function()
    H.truthy(catalog.candidate("iron-plate", "iron-plate"), "smelting recipe")
    local plastic = catalog.candidate("plastic-bar", "plastic-bar")
    H.truthy(plastic, "plastic-bar")
    local has_fluid = false
    for _, ingredient in ipairs(plastic.ingredients) do
      if ingredient.type == "fluid" then has_fluid = true end
    end
    H.truthy(has_fluid, "fluid ingredient kept")
  end)

  test("machine recipes get a machine, never the character", function()
    local machine = catalog.machine_for(H.mock_player(), catalog.candidate("engine-unit", "engine-unit"))
    H.truthy(type(machine) == "table", "machine")
    H.truthy(machine.name ~= "character", "character is not a machine")
  end)
end)

describe("unfold_recipe and machine_for", function()
  test("hand-craftable items unfold with their hand recipe", function()
    local player = H.mock_player()
    local candidate = catalog.unfold_recipe(player, "electronic-circuit")
    H.eq(candidate.name, "electronic-circuit")
    H.eq(catalog.machine_for(player, candidate), "hand")
  end)

  test("machine items get a machine that can make them, plus the number of alternatives", function()
    local player = H.mock_player()
    local candidate = catalog.unfold_recipe(player, "iron-plate")
    H.eq(candidate.name, "iron-plate")
    local machine, others = catalog.machine_for(player, candidate)
    H.truthy(type(machine) == "table", "machine")
    local furnaces = {["stone-furnace"] = true, ["steel-furnace"] = true, ["electric-furnace"] = true}
    H.truthy(furnaces[machine.name], "a furnace, got " .. tostring(machine.name))
    H.truthy(others >= 2, "other furnaces")
  end)

  test("items without any recipe cannot be unfolded", function()
    if script.active_mods["quality"] then
      print("skipped: quality mod adds recycling recipes for ores")
      return
    end
    H.eq(catalog.unfold_recipe(H.mock_player(), "iron-ore"), nil)
  end)

  test("the right-click recipe choice is used", function()
    H.eq(catalog.unfold_recipe(H.mock_player(), "solid-fuel", "solid-fuel-from-heavy-oil").name, "solid-fuel-from-heavy-oil")
  end)
end)

describe("handle_unfold_click", function()
  test("left click toggles the unfolded state", function()
    local player = H.mock_player()
    local list = lists.of(player)
    api.handle_unfold_click(player, "iron-plate", false)
    H.eq(list.unfolded["iron-plate"], true)
    api.handle_unfold_click(player, "iron-plate", false)
    H.eq(list.unfolded["iron-plate"], nil)
  end)

  test("right click cycles through all recipes and unfolds", function()
    local player = H.mock_player()
    local list = lists.of(player)
    local options = catalog.options("solid-fuel")
    H.truthy(#options >= 3, "solid fuel has 3 recipes")
    local seen = {}
    for _ = 1, #options do
      api.handle_unfold_click(player, "solid-fuel", true)
      seen[list.recipe_choice["solid-fuel"]] = true
    end
    for _, option in ipairs(options) do H.truthy(seen[option.name], "visited " .. option.name) end
    H.eq(list.unfolded["solid-fuel"], true)
  end)

  test("unfolding never changes the Collect totals", function()
    local player = H.mock_player(H.character())
    local entries = H.entries{{"assembling-machine-1", 1}}
    local before = api.compute_plan(player, entries)
    api.handle_unfold_click(player, "iron-plate", false)
    api.handle_unfold_click(player, "electronic-circuit", false)
    local after = api.compute_plan(player, entries)
    H.eq(after.raws, before.raws)
  end)
end)

describe("tree_children", function()
  test("direct inputs for whole crafts", function()
    local rows, crafts = api.tree_children(catalog.candidate("transport-belt", "transport-belt"), 3)
    H.eq(crafts, 2)
    local amounts = {}
    for _, row in ipairs(rows) do amounts[row.name] = row.amount end
    H.eq(amounts, {["iron-plate"] = 2, ["iron-gear-wheel"] = 2})
  end)
end)
