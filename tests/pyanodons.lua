-- Pyanodons-specific behaviour. Only registered when pycoalprocessing is active.

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

H.isolate()

describe("sand-brick (allow_decomposition = false)", function()
  test("stone bricks are not broken down into sand and rich clay", function()
    local recipe = prototypes.recipe["sand-brick"]
    if not recipe then
      print("skipped: no sand-brick recipe in this Py version")
      return
    end
    H.falsy(recipe.allow_decomposition, "sand-brick still has allow_decomposition = false")
    local index = api.get_index(H.mock_player())
    local force = H.force()
    for _, product in pairs(recipe.products) do
      if product.type == "item" then
        local candidate = api.find_recipe_for_item(force, index, product.name, true)
        H.truthy(not candidate or candidate.name ~= "sand-brick", "intermediate " .. product.name)
      end
    end
  end)

  test("a pinned sand-brick recipe is still crafted itself", function()
    if not prototypes.recipe["sand-brick"] then return end
    local index = api.get_index(H.mock_player())
    local by_recipe = index.by_recipe["sand-brick"]
    if not by_recipe then
      print("skipped: sand-brick is not hand-craftable in this Py version")
      return
    end
    local item_name = next(by_recipe)
    H.truthy(api.check_recipe(H.force(), index, "sand-brick", item_name), "check_recipe")
  end)
end)
