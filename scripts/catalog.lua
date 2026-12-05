-- Recipe catalog: every recipe as "candidates", the crafting machines, and which recipes a
-- character can hand-craft. The "Recipe selection" section at the end is the ONE place that
-- decides which recipe makes an item, for every purpose (planning, pinning, unfolding, mode
-- toggle, replacing vanished recipes).
--
-- A candidate is one (recipe, item product) pair:
--   {name = recipe, item, yield, ingredients = {{name, amount, type}}, priority, order,
--    categories, allow_as_intermediate, allow_intermediates, allow_decomposition}
-- Candidates are shared, read-only tables: never modify one.
--
-- Everything cached here depends ONLY on prototypes, which cannot change while a game runs, so
-- the caches are identical on every peer and after save/load (no desync, no stale data).
-- Force state (recipe enabled/hidden) is always checked live.

local catalog = {}

local EPS = 1e-6
local EMPTY = {}

-- Candidates with this priority only make the item as a byproduct (e.g. Py's recycling or
-- "-with-dirt" recipes). They are never picked automatically.
local BYPRODUCT_PRIORITY = 3
catalog.BYPRODUCT_PRIORITY = BYPRODUCT_PRIORITY

local function is_main(candidate)
  return candidate.priority < BYPRODUCT_PRIORITY
end

--------------------------------------------------------------------------------------------
-- Prototype helpers
--------------------------------------------------------------------------------------------

local function recipe_categories(recipe)
  local ok, cats = pcall(function() return recipe.categories end)
  if ok and type(cats) == "table" then return cats end
  local ok2, cat = pcall(function() return recipe.category end) -- Factorio 2.0 fallback
  if ok2 and type(cat) == "string" then return {cat} end
  return EMPTY
end

function catalog.first_placeable_item(items_to_place)
  if not items_to_place then return nil end
  for _, item in pairs(items_to_place) do
    local name = item.name
    if type(name) ~= "string" and name then name = name.name end
    if type(name) == "string" and prototypes.item[name] then return name end
  end
  return nil
end

function catalog.product_amount(product)
  local amount = product.amount
  if not amount then
    local min = product.amount_min or 0
    local max = product.amount_max or min
    amount = (min + max) / 2
  end
  local probability = product.independent_probability or product.probability or 1
  return amount * probability + (product.extra_count_fraction or 0)
end

-- One candidate per item product of a recipe (fluid products are ignored).
function catalog.make_candidates(recipe_name, recipe)
  local products = recipe.products or EMPTY
  local gross, distinct = {}, 0
  for _, product in pairs(products) do
    if product.type == "item" then
      if not gross[product.name] then distinct = distinct + 1 end
      gross[product.name] = (gross[product.name] or 0) + catalog.product_amount(product)
    end
  end
  local main = recipe.main_product
  local main_name = main and main.name or nil
  local result = {}
  for item_name, produced in pairs(gross) do
    local yield = produced
    local ingredients = {}
    for _, ingredient in pairs(recipe.ingredients or EMPTY) do
      if ingredient.type == "item" and ingredient.name == item_name then
        yield = yield - ingredient.amount -- consumed and returned: count only the net gain
      else
        ingredients[#ingredients + 1] = {name = ingredient.name, amount = ingredient.amount, type = ingredient.type}
      end
    end
    if yield > EPS then
      local priority = BYPRODUCT_PRIORITY
      if recipe_name == item_name then
        priority = 0
      elseif main_name == item_name then
        priority = 1
      elseif distinct == 1 then
        priority = 2
      end
      result[#result + 1] = {
        name = recipe_name,
        item = item_name,
        yield = yield,
        ingredients = ingredients,
        allow_as_intermediate = recipe.allow_as_intermediate ~= false,
        allow_intermediates = recipe.allow_intermediates ~= false,
        allow_decomposition = recipe.allow_decomposition ~= false,
        priority = priority,
        order = recipe.order or "",
        categories = recipe_categories(recipe),
      }
    end
  end
  return result
end

local function sort_candidates(candidates)
  table.sort(candidates, function(a, b)
    if a.priority ~= b.priority then return a.priority < b.priority end
    if a.order ~= b.order then return a.order < b.order end
    return a.name < b.name
  end)
end

--------------------------------------------------------------------------------------------
-- Caches
--------------------------------------------------------------------------------------------

-- by_recipe[recipe][item] = candidate     every recipe, hidden ones included
-- options[item] = {candidate, ...}        recipes shown for unfolding (not hidden), best first
-- produced[item] = true                   some recipe produces the item
-- machines_by_category[category] = {{name, item, order, fixed}, ...}
local recipes_cache = nil

local function recipes()
  if recipes_cache then return recipes_cache end
  local cache = {by_recipe = {}, options = {}, produced = {}, machines_by_category = {}}

  for recipe_name, recipe in pairs(prototypes.recipe) do
    for _, product in pairs(recipe.products or EMPTY) do
      if product.type == "item" then cache.produced[product.name] = true end
    end
    for _, candidate in ipairs(catalog.make_candidates(recipe_name, recipe)) do
      cache.by_recipe[recipe_name] = cache.by_recipe[recipe_name] or {}
      cache.by_recipe[recipe_name][candidate.item] = candidate
      if not recipe.hidden then
        cache.options[candidate.item] = cache.options[candidate.item] or {}
        table.insert(cache.options[candidate.item], candidate)
      end
    end
  end
  for _, candidates in pairs(cache.options) do sort_candidates(candidates) end

  -- Buildable crafting machines (the character has crafting categories but no energy usage).
  for name, proto in pairs(prototypes.get_entity_filtered{{filter = "hidden", invert = true}}) do
    if proto.crafting_categories and proto.energy_usage ~= nil then
      local item = catalog.first_placeable_item(proto.items_to_place_this)
      if item then
        local fixed = proto.fixed_recipe
        local fixed_name = fixed and (type(fixed) == "string" and fixed or fixed.name) or nil
        local machine = {name = name, item = item, order = proto.order or "", fixed = fixed_name}
        for category in pairs(proto.crafting_categories) do
          cache.machines_by_category[category] = cache.machines_by_category[category] or {}
          table.insert(cache.machines_by_category[category], machine)
        end
      end
    end
  end
  for _, machines in pairs(cache.machines_by_category) do
    table.sort(machines, function(a, b)
      if a.order ~= b.order then return a.order < b.order end
      return a.name < b.name
    end)
  end

  recipes_cache = cache
  return cache
end

-- The rules the game uses for hand-crafting: the character's crafting categories, not
-- hidden_from_player_crafting, and only items in and out (no fluids).
local function is_handcraftable_prototype(recipe, categories)
  if recipe.hidden_from_player_crafting then return false end
  local category_ok = false
  for _, category in pairs(recipe_categories(recipe)) do
    if categories[category] then
      category_ok = true
      break
    end
  end
  if not category_ok then return false end
  for _, ingredient in pairs(recipe.ingredients or EMPTY) do
    if ingredient.type ~= "item" then return false end
  end
  local has_item_product = false
  for _, product in pairs(recipe.products or EMPTY) do
    if product.type ~= "item" then return false end
    has_item_product = true
  end
  return has_item_product
end

-- Per character prototype: recipes[recipe] = true, by_item[item] = {candidate, ...} best first.
local hand_cache = {}

local function character_prototype(player)
  local character = player.character
  if character and character.valid then return character.prototype end
  return prototypes.entity["character"]
end

local function hand_index_for(proto)
  local key = proto and proto.name or "<none>"
  local index = hand_cache[key]
  if index then return index end
  index = {recipes = {}, by_item = {}}
  local categories = proto and proto.crafting_categories or EMPTY
  local by_recipe = recipes().by_recipe
  for recipe_name, recipe in pairs(prototypes.recipe) do
    if is_handcraftable_prototype(recipe, categories) then
      index.recipes[recipe_name] = true
      for item_name, candidate in pairs(by_recipe[recipe_name] or EMPTY) do
        index.by_item[item_name] = index.by_item[item_name] or {}
        table.insert(index.by_item[item_name], candidate)
      end
    end
  end
  for _, candidates in pairs(index.by_item) do sort_candidates(candidates) end
  hand_cache[key] = index
  return index
end

local function hand_index(player)
  return hand_index_for(character_prototype(player))
end

--------------------------------------------------------------------------------------------
-- Lookups
--------------------------------------------------------------------------------------------

-- The candidate of a recipe for one of its items, or nil.
function catalog.candidate(recipe_name, item_name)
  local by_recipe = recipe_name and recipes().by_recipe[recipe_name]
  return by_recipe and by_recipe[item_name] or nil
end

-- Recipes that make an item, best first (the right-click cycle when unfolding).
function catalog.options(item_name)
  return recipes().options[item_name] or EMPTY
end

-- The item a hovered recipe stands for: its main product if that is an item, else the first of
-- its item products by name. nil for recipes without item products.
function catalog.recipe_item(recipe_name)
  local recipe = prototypes.recipe[recipe_name]
  if not recipe then return nil end
  local main = recipe.main_product
  local main_item = main and main.type == "item" and main.name or nil
  local products = recipes().by_recipe[recipe_name]
  if not products or (main_item and products[main_item]) then return main_item end
  local names = {}
  for name in pairs(products) do names[#names + 1] = name end
  table.sort(names)
  return names[1]
end

function catalog.usable(force, recipe_name)
  local force_recipe = force.recipes[recipe_name]
  return force_recipe ~= nil and force_recipe.enabled and not force_recipe.hidden
end

-- Whether the player's character could hand-craft this recipe (ignoring research).
function catalog.hand_craftable(player, recipe_name)
  return hand_index(player).recipes[recipe_name] == true
end

local function machine_buildable(force, machine, cache)
  local cached = cache[machine.name]
  if cached ~= nil then return cached end
  local result = false
  for _, candidate in ipairs(catalog.options(machine.item)) do
    if catalog.usable(force, candidate.name) then
      result = true
      break
    end
  end
  cache[machine.name] = result
  return result
end

-- Where a candidate is made: "hand" for hand-craftable recipes, else the preferred machine (one
-- the force can already build, then by order) and the number of other machines that could
-- make it; nil, 0 when no machine can. `cache` (optional) remembers buildable machines across
-- calls; pass the same table for one window refresh.
function catalog.machine_for(player, candidate, cache)
  if catalog.hand_craftable(player, candidate.name) then return "hand", 0 end
  cache = cache or {}
  local seen, list = {}, {}
  local machines_by_category = recipes().machines_by_category
  for _, category in pairs(candidate.categories or EMPTY) do
    for _, machine in ipairs(machines_by_category[category] or EMPTY) do
      if not seen[machine.name] and (not machine.fixed or machine.fixed == candidate.name) then
        seen[machine.name] = true
        list[#list + 1] = machine
      end
    end
  end
  if #list == 0 then return nil, 0 end
  for _, machine in ipairs(list) do
    if machine_buildable(player.force, machine, cache) then return machine, #list - 1 end
  end
  return list[1], #list - 1
end

--------------------------------------------------------------------------------------------
-- Recipe selection: which recipe makes an item
--------------------------------------------------------------------------------------------
-- Byproduct-only recipes are never picked automatically. Only `unfold_recipe` may return one,
-- as a last resort, because the unfold view shows every recipe.

-- Best usable hand recipe for an item. Returns candidate, or nil and a reason:
-- "machine" (only machines make it), "no-recipe", "byproduct" or "locked".
-- For intermediates, recipes with allow_decomposition = false are skipped: the item is then a
-- leaf of the list, the same place where the game's "Total raw" tooltip stops (Pyanodons uses
-- this e.g. on sand-brick, so stone bricks are listed instead of sand + rich clay).
function catalog.hand_recipe(player, item_name, for_intermediate)
  local candidates = hand_index(player).by_item[item_name]
  if not candidates then
    if recipes().produced[item_name] then return nil, "machine" end
    return nil, "no-recipe"
  end
  local only_byproduct = true
  for _, candidate in ipairs(candidates) do
    if is_main(candidate) then
      only_byproduct = false
      if (not for_intermediate or (candidate.allow_as_intermediate and candidate.allow_decomposition))
          and catalog.usable(player.force, candidate.name) then
        return candidate
      end
    end
  end
  if only_byproduct then return nil, "byproduct" end
  return nil, "locked"
end

-- A specific recipe, if the player can hand-craft it for this item right now. Returns
-- candidate, or nil and a reason: "removed" (prototype gone), "machine" or "locked".
function catalog.check_hand_recipe(player, recipe_name, item_name)
  if not prototypes.recipe[recipe_name] or not prototypes.item[item_name] then return nil, "removed" end
  local candidate = catalog.candidate(recipe_name, item_name)
  if not (candidate and catalog.hand_craftable(player, recipe_name)) then return nil, "machine" end
  if not catalog.usable(player.force, recipe_name) then return nil, "locked" end
  return candidate
end

-- Recipe shown when an item is unfolded: the right-click `choice`, else the hand recipe the
-- planner uses, else the best unlocked main-product recipe, else any main-product recipe, else
-- any recipe at all. nil when nothing makes the item.
function catalog.unfold_recipe(player, item_name, choice)
  local options = catalog.options(item_name)
  if #options == 0 then return nil end
  if choice then
    for _, candidate in ipairs(options) do
      if candidate.name == choice then return candidate end
    end
  end
  local hand = catalog.hand_recipe(player, item_name, false)
  if hand then
    for _, candidate in ipairs(options) do
      if candidate.name == hand.name then return candidate end
    end
  end
  local fallback
  for _, candidate in ipairs(options) do
    if is_main(candidate) then
      if catalog.usable(player.force, candidate.name) then return candidate end
      fallback = fallback or candidate
    end
  end
  return fallback or options[1]
end

-- Recipe whose inputs are collected for an item ("collect its inputs"): the one the unfold
-- button shows, unless that is only a byproduct recipe. nil means "collect the item itself".
function catalog.inputs_recipe(player, item_name, choice)
  local candidate = catalog.unfold_recipe(player, item_name, choice)
  if candidate and is_main(candidate) then return candidate end
  return nil
end

-- Recipe a pin of `item_name` adds, and whether it is hand-crafted. "If I see a thing, P adds
-- its inputs":
--   1. a hovered recipe that makes the item (hand-crafted if possible, else as a machine entry),
--   2. the best usable hand recipe,
--   3. the recipe the unfold button shows (`choice` included), so pinning matches what is seen,
--   4. nil: collect the item itself (ores, wood, ...).
function catalog.pin_recipe(player, item_name, hovered_recipe, choice)
  if hovered_recipe then
    local hand = catalog.check_hand_recipe(player, hovered_recipe, item_name)
    if hand then return hand, true end
    local candidate = catalog.candidate(hovered_recipe, item_name)
    if candidate then return candidate, false end
  else
    local hand = catalog.hand_recipe(player, item_name, false)
    if hand then return hand, true end
  end
  return catalog.inputs_recipe(player, item_name, choice), false
end

-- Recipe name for an entry whose recipe vanished (mod update) or for migrated pins: the default
-- character's best hand recipe, else the best main-product machine recipe, else nil (collect).
-- Prototypes only: works without a player or force.
function catalog.default_recipe(item_name)
  local hand = hand_index_for(prototypes.entity["character"]).by_item[item_name]
  if hand and is_main(hand[1]) then return hand[1].name end
  local options = catalog.options(item_name)
  if options[1] and is_main(options[1]) then return options[1].name end
  return nil
end

return catalog
