-- Recipe catalog: hand-craftability and recipe selection, against the base game's prototypes.
-- (Only registered when Pyanodons is not active.)

local H = require("__handcraft-shopping-list__/tests/helpers")
local catalog = H.catalog

H.isolate()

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

describe("hand_craftable", function()
  test("uses the character's crafting categories only", function()
    local player = H.mock_player()
    H.truthy(catalog.hand_craftable(player, "iron-gear-wheel"), "crafting recipe is hand-craftable")
    H.falsy(catalog.hand_craftable(player, "iron-plate"), "smelting is not")
    H.falsy(catalog.hand_craftable(player, "engine-unit"), "advanced-crafting is not")
  end)

  test("fluid recipes (chemistry) are not hand-craftable", function()
    H.falsy(catalog.hand_craftable(H.mock_player(), "plastic-bar"), "plastic-bar")
    H.falsy(catalog.hand_craftable(H.mock_player(), "sulfur"), "sulfur")
  end)

  test("without a character the 'character' prototype is used", function()
    H.truthy(catalog.hand_craftable(H.mock_player(nil), "iron-gear-wheel"))
  end)
end)

describe("hand_recipe", function()
  test("hand-craftable item", function()
    local candidate = catalog.hand_recipe(H.mock_player(), "iron-gear-wheel", true)
    H.eq(candidate and candidate.name, "iron-gear-wheel")
    H.eq(candidate.yield, 1)
  end)

  test("reason 'machine' for items made only in machines", function()
    local candidate, reason = catalog.hand_recipe(H.mock_player(), "iron-plate", true)
    H.eq(candidate, nil)
    H.eq(reason, "machine")
    H.eq(select(2, catalog.hand_recipe(H.mock_player(), "engine-unit", false)), "machine")
  end)

  test("reason 'no-recipe' for raw resources", function()
    if script.active_mods["quality"] then
      -- Quality adds recycling recipes that give back ores, so ores count as "machine" there.
      print("skipped: quality mod adds recycling recipes")
      return
    end
    H.eq(select(2, catalog.hand_recipe(H.mock_player(), "iron-ore", true)), "no-recipe")
  end)

  test("reason 'locked' when the recipe is not unlocked", function()
    local force = H.force()
    force.recipes["iron-gear-wheel"].enabled = false
    local candidate, reason = catalog.hand_recipe(H.mock_player(), "iron-gear-wheel", true)
    force.recipes["iron-gear-wheel"].enabled = true
    H.eq(candidate, nil)
    H.eq(reason, "locked")
  end)
end)

describe("check_hand_recipe", function()
  test("accepts a hand recipe for its item", function()
    H.truthy(catalog.check_hand_recipe(H.mock_player(), "iron-gear-wheel", "iron-gear-wheel"))
  end)
  test("reports removed prototypes", function()
    H.eq(select(2, catalog.check_hand_recipe(H.mock_player(), "hsl-no-such-recipe", "iron-plate")), "removed")
    H.eq(select(2, catalog.check_hand_recipe(H.mock_player(), "iron-gear-wheel", "hsl-no-such-item")), "removed")
  end)
  test("reports machine recipes", function()
    H.eq(select(2, catalog.check_hand_recipe(H.mock_player(), "iron-plate", "iron-plate")), "machine")
  end)
end)

describe("recipe_item", function()
  test("main product, or nil without item products", function()
    H.eq(catalog.recipe_item("iron-gear-wheel"), "iron-gear-wheel")
    H.eq(catalog.recipe_item("basic-oil-processing"), nil)
    H.eq(catalog.recipe_item("hsl-no-such-recipe"), nil)
  end)
end)

-- Which recipe each purpose picks. pin_recipe returns (candidate, by_hand); nil = collect it.
describe("pin_recipe", function()
  for _, case in ipairs({
    -- item,             hovered recipe, choice,                       expected recipe, by hand
    {"iron-gear-wheel",  nil,            nil,                          "iron-gear-wheel", true},
    {"iron-plate",       nil,            nil,                          "iron-plate",      false},
    {"plastic-bar",      nil,            nil,                          "plastic-bar",     false},
    {"iron-plate",       "iron-plate",   nil,                          "iron-plate",      false},
    -- the right-click choice is what the unfold button shows, so a pin uses it too
    {"solid-fuel",       nil,            "solid-fuel-from-heavy-oil",  "solid-fuel-from-heavy-oil", false},
    -- a hovered recipe wins over the choice
    {"solid-fuel",       "solid-fuel-from-light-oil", "solid-fuel-from-heavy-oil", "solid-fuel-from-light-oil", false},
  }) do
    local item, hovered, choice, expected, by_hand = case[1], case[2], case[3], case[4], case[5]
    test(item .. (hovered and (" hovering " .. hovered) or "") .. (choice and (" choice " .. choice) or ""), function()
      local candidate, hand = catalog.pin_recipe(H.mock_player(), item, hovered, choice)
      H.eq(candidate and candidate.name, expected, "recipe")
      H.eq(hand, by_hand, "by hand")
    end)
  end

  test("items without a recipe give nil (collect them)", function()
    if script.active_mods["quality"] then
      print("skipped: quality mod adds recycling recipes for ores")
      return
    end
    H.eq(catalog.pin_recipe(H.mock_player(), "iron-ore"), nil)
  end)

  test("a locked hand recipe gives a machine entry (Space Age: an unlocked casting recipe)", function()
    local force = H.force()
    force.recipes["iron-gear-wheel"].enabled = false
    local ok, candidate, by_hand = pcall(catalog.pin_recipe, H.mock_player(), "iron-gear-wheel")
    force.recipes["iron-gear-wheel"].enabled = true
    assert(ok, candidate)
    H.eq(candidate and candidate.item, "iron-gear-wheel")
    H.eq(by_hand, false)
  end)
end)

describe("default_recipe", function()
  test("hand recipe, else main machine recipe, else nil", function()
    H.eq(catalog.default_recipe("iron-gear-wheel"), "iron-gear-wheel")
    H.eq(catalog.default_recipe("iron-plate"), "iron-plate")
    if not script.active_mods["quality"] then H.eq(catalog.default_recipe("iron-ore"), nil) end
  end)
end)
