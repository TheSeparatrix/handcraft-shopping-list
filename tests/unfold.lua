-- Machine index and unfolding (view only), against the base game's prototypes.
-- (Only registered when Pyanodons is not active.)

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

H.isolate()

local function ctx(player)
  player = player or H.mock_player()
  return api.make_view_ctx(player, api.get_player_list(player)), player
end

describe("machine index", function()
  test("knows machine recipes, including fluid ingredients", function()
    local mi = api.get_machine_index()
    H.truthy(mi.by_recipe["iron-plate"], "smelting recipe")
    local plastic = mi.by_recipe["plastic-bar"] and mi.by_recipe["plastic-bar"]["plastic-bar"]
    H.truthy(plastic, "plastic-bar")
    local has_fluid = false
    for _, ingredient in ipairs(plastic.ingredients) do
      if ingredient.type == "fluid" then has_fluid = true end
    end
    H.truthy(has_fluid, "fluid ingredient kept")
  end)

  test("lists buildable machines per crafting category, but not the character", function()
    local smelting = api.get_machine_index().machines_by_category["smelting"]
    local names = {}
    for _, machine in ipairs(smelting) do names[machine.name] = true end
    H.truthy(names["stone-furnace"], "stone-furnace")
    local crafting = api.get_machine_index().machines_by_category["crafting"]
    for _, machine in ipairs(crafting) do
      H.truthy(machine.name ~= "character", "character is not a machine")
    end
  end)
end)

describe("unfold_candidate and pick_machine", function()
  test("hand-craftable items unfold with their hand recipe", function()
    local c = ctx()
    local candidate = api.unfold_candidate(c, "electronic-circuit")
    H.eq(candidate.name, "electronic-circuit")
    H.eq(api.pick_machine(c, candidate), "hand")
  end)

  test("machine items get a machine that can make them, plus the number of alternatives", function()
    local c = ctx()
    local candidate = api.unfold_candidate(c, "iron-plate")
    H.eq(candidate.name, "iron-plate")
    local machine, others = api.pick_machine(c, candidate)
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
    H.eq(api.unfold_candidate(ctx(), "iron-ore"), nil)
  end)

  test("the right-click recipe choice is used", function()
    local c, player = ctx()
    api.get_player_list(player).recipe_choice["solid-fuel"] = "solid-fuel-from-heavy-oil"
    H.eq(api.unfold_candidate(c, "solid-fuel").name, "solid-fuel-from-heavy-oil")
  end)
end)

describe("handle_unfold_click", function()
  test("left click toggles the unfolded state", function()
    local player = H.mock_player()
    local list = api.get_player_list(player)
    api.handle_unfold_click(player, "iron-plate", false)
    H.eq(list.unfolded["iron-plate"], true)
    api.handle_unfold_click(player, "iron-plate", false)
    H.eq(list.unfolded["iron-plate"], nil)
  end)

  test("right click cycles through all recipes and unfolds", function()
    local player = H.mock_player()
    local list = api.get_player_list(player)
    local options = api.unfold_options("solid-fuel")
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
    local candidate = api.get_machine_index().by_recipe["transport-belt"]["transport-belt"]
    local rows, crafts = api.tree_children(candidate, 3)
    H.eq(crafts, 2)
    local amounts = {}
    for _, row in ipairs(rows) do amounts[row.name] = row.amount end
    H.eq(amounts, {["iron-plate"] = 2, ["iron-gear-wheel"] = 2})
  end)
end)
