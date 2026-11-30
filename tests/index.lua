-- Hand-craft index and recipe choice, against the base game's prototypes.
-- (Only registered when Pyanodons is not active.)

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

H.isolate()

local function index()
  return api.get_index(H.mock_player())
end

describe("base recipes the other tests rely on", function()
  local function ingredients(name)
    local map = {}
    for _, ingredient in pairs(prototypes.recipe[name].ingredients) do map[ingredient.name] = ingredient.amount end
    return map
  end
  test("assembling-machine-1, electronic-circuit, copper-cable, iron-gear-wheel, transport-belt", function()
    H.eq(ingredients("assembling-machine-1"), {["electronic-circuit"] = 3, ["iron-gear-wheel"] = 5, ["iron-plate"] = 9})
    H.eq(ingredients("electronic-circuit"), {["iron-plate"] = 1, ["copper-cable"] = 3})
    H.eq(ingredients("copper-cable"), {["copper-plate"] = 1})
    H.eq(prototypes.recipe["copper-cable"].products[1].amount, 2)
    H.eq(ingredients("iron-gear-wheel"), {["iron-plate"] = 2})
    H.eq(ingredients("transport-belt"), {["iron-plate"] = 1, ["iron-gear-wheel"] = 1})
    H.eq(prototypes.recipe["transport-belt"].products[1].amount, 2)
    H.eq(ingredients("inserter"), {["electronic-circuit"] = 1, ["iron-gear-wheel"] = 1, ["iron-plate"] = 1})
    H.eq(ingredients("stone-furnace"), {["stone"] = 5})
  end)
end)

describe("hand-craft index", function()
  test("uses the character's crafting categories only", function()
    local idx = index()
    H.truthy(idx.by_recipe["iron-gear-wheel"], "crafting recipe is hand-craftable")
    H.falsy(idx.by_recipe["iron-plate"], "smelting is not")
    H.falsy(idx.by_recipe["engine-unit"], "advanced-crafting is not")
  end)

  test("fluid recipes (chemistry) are not hand-craftable", function()
    H.falsy(index().by_recipe["plastic-bar"], "plastic-bar")
    H.falsy(index().by_recipe["sulfur"], "sulfur")
  end)

  test("records every item some recipe produces", function()
    local idx = index()
    H.truthy(idx.produced["iron-plate"], "iron-plate")
    H.truthy(idx.produced["engine-unit"], "engine-unit")
  end)

  test("is cached per character prototype", function()
    H.truthy(index() == index(), "same table")
  end)

  test("without a character the 'character' prototype is used", function()
    H.truthy(api.get_index(H.mock_player(nil)) == api.get_index_for_prototype(prototypes.entity["character"]))
  end)
end)

describe("find_recipe_for_item", function()
  test("hand-craftable item", function()
    local candidate = api.find_recipe_for_item(H.force(), index(), "iron-gear-wheel", true)
    H.eq(candidate and candidate.name, "iron-gear-wheel")
    H.eq(candidate.yield, 1)
  end)

  test("reason 'machine' for items made only in machines", function()
    local candidate, reason = api.find_recipe_for_item(H.force(), index(), "iron-plate", true)
    H.eq(candidate, nil)
    H.eq(reason, "machine")
    H.eq(select(2, api.find_recipe_for_item(H.force(), index(), "engine-unit", false)), "machine")
  end)

  test("reason 'no-recipe' for raw resources", function()
    if script.active_mods["quality"] then
      -- Quality adds recycling recipes that give back ores, so ores count as "machine" there.
      print("skipped: quality mod adds recycling recipes")
      return
    end
    H.eq(select(2, api.find_recipe_for_item(H.force(), index(), "iron-ore", true)), "no-recipe")
  end)

  test("reason 'locked' when the recipe is not unlocked", function()
    local force = H.force()
    force.recipes["iron-gear-wheel"].enabled = false
    local candidate, reason = api.find_recipe_for_item(force, index(), "iron-gear-wheel", true)
    force.recipes["iron-gear-wheel"].enabled = true
    H.eq(candidate, nil)
    H.eq(reason, "locked")
  end)
end)

describe("check_recipe", function()
  test("accepts a hand recipe for its item", function()
    H.truthy(api.check_recipe(H.force(), index(), "iron-gear-wheel", "iron-gear-wheel"))
  end)
  test("reports removed prototypes", function()
    H.eq(select(2, api.check_recipe(H.force(), index(), "hsl-no-such-recipe", "iron-plate")), "removed")
    H.eq(select(2, api.check_recipe(H.force(), index(), "iron-gear-wheel", "hsl-no-such-item")), "removed")
  end)
  test("reports machine recipes", function()
    H.eq(select(2, api.check_recipe(H.force(), index(), "iron-plate", "iron-plate")), "machine")
  end)
end)
