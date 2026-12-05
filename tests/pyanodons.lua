-- Pyanodons-specific behaviour. Only registered when pycoalprocessing is active.

local H = require("__handcraft-shopping-list__/tests/helpers")
local catalog = H.catalog

H.isolate()

describe("sand-brick (allow_decomposition = false)", function()
  test("stone bricks are not broken down into sand and rich clay", function()
    local recipe = prototypes.recipe["sand-brick"]
    if not recipe then
      print("skipped: no sand-brick recipe in this Py version")
      return
    end
    H.falsy(recipe.allow_decomposition, "sand-brick still has allow_decomposition = false")
    local player = H.mock_player()
    for _, product in pairs(recipe.products) do
      if product.type == "item" then
        local candidate = catalog.hand_recipe(player, product.name, true)
        H.truthy(not candidate or candidate.name ~= "sand-brick", "intermediate " .. product.name)
      end
    end
  end)

  test("a pinned sand-brick recipe is still crafted itself", function()
    if not prototypes.recipe["sand-brick"] then return end
    local player = H.mock_player()
    if not catalog.hand_craftable(player, "sand-brick") then
      print("skipped: sand-brick is not hand-craftable in this Py version")
      return
    end
    local item_name = catalog.recipe_item("sand-brick")
    H.truthy(catalog.check_hand_recipe(player, "sand-brick", item_name), "check_hand_recipe")
  end)
end)
