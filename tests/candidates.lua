-- Pure functions: recipe candidates, product amounts, rounding, formatting.
-- These use hand-written recipe tables, so they do not depend on any mod's prototypes.

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api
local catalog = H.catalog

local function recipe(spec)
  spec.ingredients = spec.ingredients or {}
  spec.products = spec.products or {}
  spec.categories = spec.categories or {"crafting"}
  return spec
end

local function item(name, amount, extra)
  local product = {type = "item", name = name, amount = amount}
  for k, v in pairs(extra or {}) do product[k] = v end
  return product
end

describe("product_amount", function()
  test("plain amount", function()
    H.eq(catalog.product_amount{amount = 3}, 3)
  end)
  test("average of amount_min and amount_max", function()
    H.eq(catalog.product_amount{amount_min = 1, amount_max = 4}, 2.5)
  end)
  test("probability and extra_count_fraction", function()
    H.eq(catalog.product_amount{amount = 2, probability = 0.5, extra_count_fraction = 0.25}, 1.25)
  end)
  test("independent_probability wins over probability", function()
    H.eq(catalog.product_amount{amount = 4, independent_probability = 0.25, probability = 1}, 1)
  end)
end)

describe("make_candidates", function()
  test("one candidate per item product, fluids are ignored", function()
    local candidates = catalog.make_candidates("r", recipe{
      ingredients = {item("a", 1)},
      products = {item("x", 1), item("y", 2), {type = "fluid", name = "water", amount = 10}},
    })
    H.eq(#candidates, 2, "candidate count")
  end)

  test("priority: own name 0, main product 1, single product 2, byproduct 3", function()
    local own = catalog.make_candidates("x", recipe{products = {item("x", 1), item("y", 1)}})
    local by_item = H.by_name((function()
      local rows = {}
      for _, c in ipairs(own) do rows[#rows + 1] = {name = c.item, priority = c.priority} end
      return rows
    end)())
    H.eq(by_item.x.priority, 0, "recipe named after the item")
    H.eq(by_item.y.priority, 3, "byproduct")

    local main = catalog.make_candidates("r", recipe{
      products = {item("x", 1), item("y", 1)}, main_product = {type = "item", name = "y"},
    })
    for _, c in ipairs(main) do
      if c.item == "y" then H.eq(c.priority, 1, "main product") end
    end

    local single = catalog.make_candidates("r", recipe{products = {item("x", 1)}})
    H.eq(single[1].priority, 2, "single product")
  end)

  test("catalysts: only the net gain counts and the item is not an ingredient", function()
    local candidates = catalog.make_candidates("kovarex", recipe{
      ingredients = {item("u235", 40), item("u238", 5)},
      products = {item("u235", 41), item("u238", 2)},
    })
    local u235
    for _, c in ipairs(candidates) do if c.item == "u235" then u235 = c end end
    H.truthy(u235, "u235 candidate")
    H.eq(u235.yield, 1, "net yield")
    H.eq(u235.ingredients, {{name = "u238", amount = 5, type = "item"}}, "ingredients")
    -- u238 is consumed more than produced: no candidate.
    H.eq(#candidates, 1, "candidate count")
  end)

  test("same product listed twice is added up", function()
    local candidates = catalog.make_candidates("r", recipe{products = {item("x", 1), item("x", 2)}})
    H.eq(#candidates, 1)
    H.eq(candidates[1].yield, 3)
  end)

  test("ingredient types are kept (fluids for machine recipes)", function()
    local candidates = catalog.make_candidates("r", recipe{
      ingredients = {item("a", 1), {type = "fluid", name = "water", amount = 10}},
      products = {item("x", 1)},
    })
    H.eq(candidates[1].ingredients[2], {name = "water", amount = 10, type = "fluid"})
  end)

  test("recipe flags default to true and are copied", function()
    local plain = catalog.make_candidates("r", recipe{products = {item("x", 1)}})[1]
    H.truthy(plain.allow_as_intermediate and plain.allow_intermediates and plain.allow_decomposition)
    local flagged = catalog.make_candidates("r", recipe{
      products = {item("x", 1)},
      allow_as_intermediate = false, allow_intermediates = false, allow_decomposition = false,
    })[1]
    H.falsy(flagged.allow_as_intermediate or flagged.allow_intermediates or flagged.allow_decomposition)
  end)
end)

describe("rounding and formatting", function()
  test("ceil_crafts rounds up whole crafts", function()
    H.eq(api.ceil_crafts(9, 2), 5)
    H.eq(api.ceil_crafts(4, 2), 2)
    H.eq(api.ceil_crafts(1, 3), 1)
  end)
  test("ceil_crafts tolerates float noise", function()
    H.eq(api.ceil_crafts(0.3 * 3, 0.3), 3)
  end)
  test("format_amount", function()
    H.eq(api.format_amount(2), "2")
    H.eq(api.format_amount(2.00001), "2")
    H.eq(api.format_amount(2.5), "2.50")
  end)
end)
