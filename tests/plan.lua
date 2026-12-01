-- compute_plan: the combined Collect list, against the base game's recipes.
-- (Only registered when Pyanodons is not active.)
--
-- Base recipes used (checked in tests/index.lua):
--   assembling-machine-1 = 3 electronic-circuit + 5 iron-gear-wheel + 9 iron-plate
--   electronic-circuit   = 1 iron-plate + 3 copper-cable
--   copper-cable (x2)    = 1 copper-plate
--   iron-gear-wheel      = 2 iron-plate
--   transport-belt (x2)  = 1 iron-plate + 1 iron-gear-wheel
-- So one assembling-machine-1 needs 9 + 10 + 3 = 22 iron plates and ceil(9 / 2) = 5 copper plates.

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

H.isolate()

local function plan(entries, inventory, character)
  local body = character or H.character()
  if inventory then H.give(body, inventory) end
  local result = api.compute_plan(H.mock_player(body), H.entries(entries))
  result.raw = H.by_name(result.raws)
  result.mid = H.by_name(result.intermediates)
  return result
end

describe("raw materials", function()
  test("one assembling-machine-1 from an empty inventory", function()
    local p = plan{{"assembling-machine-1", 1}}
    H.eq(p.raw["iron-plate"].need, 22, "iron")
    H.eq(p.raw["copper-plate"].need, 5, "copper")
    H.eq(#p.raws, 2, "raw count")
    H.eq(p.missing_count, 2, "missing_count")
    H.eq(p.raw["iron-plate"].missing, 22, "iron missing")
  end)

  test("crafts are rounded up per item across the whole list", function()
    -- 9 + 3 = 12 cables -> 6 crafts -> 6 copper (not 5 + 2 = 7)
    local p = plan{{"assembling-machine-1", 1}, {"electronic-circuit", 1}}
    H.eq(p.raw["copper-plate"].need, 6, "copper")
    H.eq(p.raw["iron-plate"].need, 23, "iron")
  end)

  test("multi-output recipes: 3 belts need 2 crafts", function()
    local p = plan{{"transport-belt", 3}}
    H.eq(p.raw["iron-plate"].need, 2 + 2 * 2, "iron")
  end)

  test("count 0 entries add nothing", function()
    local p = plan{{"assembling-machine-1", 0}}
    H.eq(#p.raws, 0)
  end)

  test("statuses: one per entry, hand entries carry their candidate", function()
    local p = plan{{"assembling-machine-1", 1}, {"iron-plate", 10, collect = true}}
    H.eq(#p.statuses, 2)
    H.eq(p.statuses[1].kind, "hand")
    H.eq(p.statuses[1].candidate.name, "assembling-machine-1")
    H.eq(p.statuses[2].kind, "collect")
  end)
end)

describe("inventory", function()
  test("intermediates in the inventory are used first", function()
    local p = plan({{"assembling-machine-1", 1}}, {["iron-gear-wheel"] = 5})
    H.eq(p.raw["iron-plate"].need, 12, "iron")
    H.eq(p.mid["iron-gear-wheel"].from_inventory, 5, "gears from inventory")
    H.eq(p.mid["iron-gear-wheel"].crafted, 0, "gears crafted")
  end)

  test("have / missing for raw materials", function()
    local p = plan({{"assembling-machine-1", 1}}, {["iron-plate"] = 30, ["copper-plate"] = 2})
    H.eq(p.raw["iron-plate"].have, 30)
    H.eq(p.raw["iron-plate"].missing, 0)
    H.eq(p.raw["copper-plate"].missing, 3)
    H.eq(p.missing_count, 1)
  end)

  test("inventory is shared across entries, not counted twice", function()
    local p = plan({{"assembling-machine-1", 1}, {"inserter", 1}}, {["iron-gear-wheel"] = 5})
    -- 6 gears needed, 5 in the inventory: 1 crafted
    H.eq(p.mid["iron-gear-wheel"].from_inventory, 5)
    H.eq(p.mid["iron-gear-wheel"].crafted, 1)
  end)

  test("without a character nothing is in the inventory", function()
    local result = api.compute_plan(H.mock_player(nil), H.entries{{"iron-gear-wheel", 1}})
    H.eq(H.by_name(result.raws)["iron-plate"].have, 0)
  end)
end)

describe("collect entries and locked recipes", function()
  test("a collect entry is needed as-is when it has no hand recipe", function()
    local p = plan{{"iron-plate", 10, collect = true}}
    H.eq(p.raw["iron-plate"].need, 10)
  end)

  test("a collect entry for a hand-craftable item is collected as-is, not broken down", function()
    local p = plan{{"iron-gear-wheel", 3, collect = true}}
    H.eq(p.raw["iron-gear-wheel"].need, 3)
    H.eq(p.raw["iron-plate"], nil)
  end)

  test("an intermediate whose recipe is locked becomes raw", function()
    local force = H.force()
    force.recipes["iron-gear-wheel"].enabled = false
    local ok, result = pcall(plan, {{"assembling-machine-1", 1}})
    force.recipes["iron-gear-wheel"].enabled = true
    assert(ok, result)
    H.eq(result.raw["iron-gear-wheel"].need, 5, "gears")
    H.eq(result.raw["iron-plate"].need, 12, "iron")
  end)

  test("a locked pinned recipe reports 'locked' but still lists its inputs", function()
    local force = H.force()
    force.recipes["assembling-machine-1"].enabled = false
    local ok, result = pcall(plan, {{"assembling-machine-1", 1}})
    force.recipes["assembling-machine-1"].enabled = true
    assert(ok, result)
    H.eq(result.statuses[1].kind, "machine")
    H.eq(result.statuses[1].reason, "locked")
    H.eq(result.raw["iron-plate"].need, 22, "iron")
  end)

  test("a removed recipe adds nothing", function()
    local p = plan{{"iron-gear-wheel", 1, recipe = "hsl-no-such-recipe"}}
    H.eq(p.statuses[1].kind, "removed")
    H.eq(#p.raws, 0)
  end)
end)

-- Machine recipes (vanilla):
--   plastic-bar (x2)   = 20 petroleum-gas + 1 coal                       (chemical plant)
--   processing-unit    = 20 electronic-circuit + 2 advanced-circuit + 5 sulfuric-acid
--   advanced-circuit   = 2 plastic-bar + 4 copper-cable + 2 electronic-circuit (hand-craftable)
describe("machine entries", function()
  local function ingredient(recipe, name)
    for _, i in pairs(prototypes.recipe[recipe].ingredients) do
      if i.name == name then return i.amount end
    end
  end

  test("inputs go to Collect, fluids are listed separately", function()
    local p = plan{{"plastic-bar", 4}}
    p.fluid = H.by_name(p.fluids)
    H.eq(p.statuses[1].kind, "machine")
    H.eq(p.statuses[1].reason, "machine")
    H.eq(p.raw["coal"].need, 2 * ingredient("plastic-bar", "coal"), "coal")
    H.eq(p.fluid["petroleum-gas"].need, 2 * ingredient("plastic-bar", "petroleum-gas"), "gas")
    H.eq(p.raw["petroleum-gas"], nil, "fluids are not raws")
    H.eq(p.missing_count, 1, "only coal is missing")
  end)

  test("hand-craftable inputs are broken down; inventory is used first", function()
    local circuits = ingredient("processing-unit", "electronic-circuit")
    local p = plan({{"processing-unit", 1}}, {["electronic-circuit"] = circuits})
    p.fluid = H.by_name(p.fluids)
    H.eq(p.mid["electronic-circuit"].from_inventory, circuits, "circuits from inventory")
    H.truthy(p.mid["advanced-circuit"], "advanced circuits are hand-crafted")
    H.truthy(p.raw["plastic-bar"], "plastic is collected")
    H.truthy(p.fluid["sulfuric-acid"], "sulfuric acid listed")
    H.eq(p.raw["sulfuric-acid"], nil)
  end)
end)

describe("sorting", function()
  test("rows are sorted by item group, subgroup and order, not by name", function()
    local p = plan{{"assembling-machine-1", 2}, {"stone-furnace", 1}}
    local function key(name)
      local proto = prototypes.item[name]
      return {proto.group.order, proto.subgroup.order, proto.order, name}
    end
    local function before_or_equal(a, b)
      for i = 1, 4 do
        if a[i] ~= b[i] then return a[i] < b[i] end
      end
      return true
    end
    H.truthy(#p.raws >= 3, "enough rows to compare")
    for i = 2, #p.raws do
      H.truthy(before_or_equal(key(p.raws[i - 1].name), key(p.raws[i].name)), "order at row " .. i)
    end
  end)
end)
