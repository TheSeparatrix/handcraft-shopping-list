-- Handcraft Shopping List (Factorio 2.1)
--
-- Pin items/buildings. The window shows ONE combined list of the materials you have to
-- collect, following the same rules the game uses for hand-crafting:
--   * only recipes in the character's crafting categories (no hardcoded categories),
--   * no recipes with fluids, no hidden / hide_from_player_crafting recipes,
--   * intermediates only via recipes with allow_as_intermediate, and only below recipes
--     with allow_intermediates,
--   * recipes with allow_decomposition = false are not broken down (their product is listed
--     as a material to collect, like the game's "Total raw" tooltip does),
--   * intermediates you already carry are used first,
--   * whole crafts per intermediate (rounded up per item, across the whole list).
--
-- "If I see a thing, P adds its inputs": items that cannot be hand-crafted are pinned with their
-- machine recipe, and that recipe's inputs are collected like a hand-craft's (fluids are only
-- listed, never checked against the inventory). Items without a recipe, or rows switched with
-- the mode button, are "collect" entries: the item itself is fetched. Every item with a recipe
-- gets a machine (or hand) button that folds out the recipe's direct inputs, recursively.
-- Unfolding is purely informational: the Collect totals never change because of it.

local mod_gui_ok, mod_gui = pcall(require, "mod-gui")
if not mod_gui_ok then mod_gui = nil end

local WINDOW = "hsl_window"
local TOP_BUTTON = "hsl_top_button"
local REFRESH_INTERVAL = 10 -- ticks between throttled refreshes
local MESSAGE_TICKS = 300   -- how long a status message stays in the window
local MAX_TREE_DEPTH = 12
local TREE_INDENT = 20
local NAME_WIDTH = 230
local EPS = 1e-6
local EMPTY = {}

local COLOR_MISSING = {r = 1, g = 0.45, b = 0.45}
local COLOR_DONE = {r = 0.55, g = 1, b = 0.55}
local COLOR_WARN = {r = 1, g = 0.75, b = 0.3}
local COLOR_DIM = {r = 0.7, g = 0.7, b = 0.7}

-- Forward declarations (GUI functions used by earlier sections).
local refresh, show_window

--------------------------------------------------------------------------------------------
-- Storage
--------------------------------------------------------------------------------------------
-- storage.lists[key] = {
--   entries = {{item = string, recipe = string|nil, count = int}, ...},
--       recipe set   -> hand-craft entry (crafted with that recipe)
--       recipe nil   -> collect entry (cannot be hand-crafted; fetch it from the base)
--   unfolded = {[item] = true},          -- items whose recipe inputs are folded out (view only)
--   recipe_choice = {[item] = recipe},   -- recipe picked with right-click for unfolding
-- }
--   key is "player-<index>" (personal list, default) or "force-<index>" (shared list, when the
--   map setting hsl-share-list is on).
-- storage.players[idx] = {visible, dirty, location, show_intermediates, open = {[entry_id] = true},
--                         message = {text, tick, error}, tracked = {[recipe] = {...}}}

local function init_storage()
  storage.lists = storage.lists or {}
  storage.players = storage.players or {}
end

local function pdata(player_index)
  init_storage()
  local d = storage.players[player_index]
  if not d then
    d = {visible = false, dirty = true, show_intermediates = false}
    storage.players[player_index] = d
  end
  d.tracked = d.tracked or {}
  d.open = d.open or {}
  return d
end

local function shared_lists()
  local setting = settings.global["hsl-share-list"]
  return setting ~= nil and setting.value == true
end

local function list_key(player)
  if shared_lists() then return "force-" .. player.force.index end
  return "player-" .. player.index
end

local function get_list(key)
  init_storage()
  local list = storage.lists[key]
  if not list then
    list = {entries = {}}
    storage.lists[key] = list
  end
  list.entries = list.entries or {}
  list.unfolded = list.unfolded or {}
  list.recipe_choice = list.recipe_choice or {}
  return list
end

local function get_player_list(player)
  return get_list(list_key(player))
end

local function get_entries(player)
  return get_player_list(player).entries
end

local function user_setting(player, name, default)
  local ok, value = pcall(function() return settings.get_player_settings(player)[name].value end)
  if ok and value ~= nil then return value end
  return default
end

local function mark_dirty(player)
  pdata(player.index).dirty = true
end

local function mark_key_dirty(key)
  for _, player in pairs(game.players) do
    if list_key(player) == key then mark_dirty(player) end
  end
end

local function mark_force_dirty(force)
  if not (force and force.valid) then return end
  for _, player in pairs(force.players) do mark_dirty(player) end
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

local function first_placeable_item(items_to_place)
  if not items_to_place then return nil end
  for _, item in pairs(items_to_place) do
    local name = item.name
    if type(name) ~= "string" and name then name = name.name end
    if type(name) == "string" and prototypes.item[name] then return name end
  end
  return nil
end

local function product_amount(product)
  local amount = product.amount
  if not amount then
    local min = product.amount_min or 0
    local max = product.amount_max or min
    amount = (min + max) / 2
  end
  local probability = product.independent_probability or product.probability or 1
  return amount * probability + (product.extra_count_fraction or 0)
end

-- Candidates with this priority only make the item as a byproduct (e.g. Py's recycling or
-- "-with-dirt" recipes). They are never picked automatically.
local BYPRODUCT_PRIORITY = 3

-- One candidate per (recipe, item product). Shared by the hand index and the machine index.
-- with_types = true keeps fluid ingredients (machine recipes); false expects items only.
local function make_candidates(recipe_name, recipe, with_types)
  local products = recipe.products or EMPTY
  local gross, distinct = {}, 0
  for _, product in pairs(products) do
    if product.type == "item" then
      if not gross[product.name] then distinct = distinct + 1 end
      gross[product.name] = (gross[product.name] or 0) + product_amount(product)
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
        ingredients[#ingredients + 1] = {
          name = ingredient.name, amount = ingredient.amount,
          type = with_types and ingredient.type or nil,
        }
      end
    end
    if yield > EPS then
      local priority = 3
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

local function sort_candidates(by_item)
  for _, candidates in pairs(by_item) do
    table.sort(candidates, function(a, b)
      if a.priority ~= b.priority then return a.priority < b.priority end
      if a.order ~= b.order then return a.order < b.order end
      return a.name < b.name
    end)
  end
end

--------------------------------------------------------------------------------------------
-- Static hand-craft index
--------------------------------------------------------------------------------------------
-- Both indexes depend ONLY on prototypes (and the character prototype's crafting
-- categories). Prototypes cannot change while the game runs, so these caches are identical
-- on every peer and after save/load (no desync, no stale data). Force-specific state
-- (recipe enabled/hidden) is always checked live.

local index_cache = {}

local function character_prototype(player)
  local character = player.character
  if character and character.valid then return character.prototype end
  return prototypes.entity["character"]
end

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
  -- Recipes with fluids (or non-item results) can never be hand-crafted.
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

local function build_index(categories)
  local index = {by_item = {}, by_recipe = {}, produced = {}}
  for recipe_name, recipe in pairs(prototypes.recipe) do
    for _, product in pairs(recipe.products or EMPTY) do
      if product.type == "item" then index.produced[product.name] = true end
    end
    if is_handcraftable_prototype(recipe, categories) then
      for _, candidate in ipairs(make_candidates(recipe_name, recipe, false)) do
        index.by_item[candidate.item] = index.by_item[candidate.item] or {}
        table.insert(index.by_item[candidate.item], candidate)
        index.by_recipe[recipe_name] = index.by_recipe[recipe_name] or {}
        index.by_recipe[recipe_name][candidate.item] = candidate
      end
    end
  end
  sort_candidates(index.by_item)
  return index
end

local function get_index_for_prototype(proto)
  local key = proto and proto.name or "<none>"
  local index = index_cache[key]
  if not index then
    index = build_index(proto and proto.crafting_categories or EMPTY)
    index_cache[key] = index
  end
  return index
end

local function get_index(player)
  return get_index_for_prototype(character_prototype(player))
end

local function recipe_usable(force, recipe_name)
  local force_recipe = force.recipes[recipe_name]
  return force_recipe ~= nil and force_recipe.enabled and not force_recipe.hidden
end

-- Best usable hand-craft recipe for an item. Returns candidate or nil, reason.
-- For intermediates, recipes with allow_decomposition = false are skipped: the item is then a
-- leaf of the list, the same place where the game's "Total raw" tooltip stops (Pyanodons uses
-- this e.g. on sand-brick, so stone bricks are listed instead of sand + rich clay).
local function find_recipe_for_item(force, index, item_name, for_intermediate)
  local candidates = index.by_item[item_name]
  if not candidates then
    if index.produced[item_name] then return nil, "machine" end
    return nil, "no-recipe"
  end
  local only_byproduct = true
  for _, candidate in ipairs(candidates) do
    if candidate.priority < BYPRODUCT_PRIORITY then
      only_byproduct = false
      if (not for_intermediate or (candidate.allow_as_intermediate and candidate.allow_decomposition))
          and recipe_usable(force, candidate.name) then
        return candidate
      end
    end
  end
  if only_byproduct then return nil, "byproduct" end
  return nil, "locked"
end

-- Check that a specific recipe can produce a specific item by hand right now.
local function check_recipe(force, index, recipe_name, item_name)
  if not prototypes.recipe[recipe_name] or not prototypes.item[item_name] then return nil, "removed" end
  local by_recipe = index.by_recipe[recipe_name]
  local candidate = by_recipe and by_recipe[item_name]
  if not candidate then return nil, "machine" end
  if not recipe_usable(force, recipe_name) then return nil, "locked" end
  return candidate
end

--------------------------------------------------------------------------------------------
-- Static machine index (all recipes + crafting machines) for unfolding
--------------------------------------------------------------------------------------------

local machine_index = nil

local function get_machine_index()
  if machine_index then return machine_index end
  local index = {by_item = {}, by_recipe = {}, machines_by_category = {}}

  -- Buildable crafting machines (the character has crafting categories but no energy usage).
  for name, proto in pairs(prototypes.get_entity_filtered{{filter = "hidden", invert = true}}) do
    if proto.crafting_categories and proto.energy_usage ~= nil then
      local item = first_placeable_item(proto.items_to_place_this)
      if item then
        local fixed = proto.fixed_recipe
        local fixed_name = fixed and (type(fixed) == "string" and fixed or fixed.name) or nil
        local machine = {name = name, item = item, order = proto.order or "", fixed = fixed_name}
        for category in pairs(proto.crafting_categories) do
          index.machines_by_category[category] = index.machines_by_category[category] or {}
          table.insert(index.machines_by_category[category], machine)
        end
      end
    end
  end
  for _, machines in pairs(index.machines_by_category) do
    table.sort(machines, function(a, b)
      if a.order ~= b.order then return a.order < b.order end
      return a.name < b.name
    end)
  end

  for recipe_name, recipe in pairs(prototypes.recipe) do
    if not recipe.hidden then
      for _, candidate in ipairs(make_candidates(recipe_name, recipe, true)) do
        index.by_item[candidate.item] = index.by_item[candidate.item] or {}
        table.insert(index.by_item[candidate.item], candidate)
        index.by_recipe[recipe_name] = index.by_recipe[recipe_name] or {}
        index.by_recipe[recipe_name][candidate.item] = candidate
      end
    end
  end
  sort_candidates(index.by_item)

  machine_index = index
  return index
end

local function unfold_options(item_name)
  return get_machine_index().by_item[item_name] or EMPTY
end

-- View context: everything the GUI needs to decide how an item is unfolded.
local function make_view_ctx(player, list)
  return {
    force = player.force,
    index = get_index(player),
    unfolded = list.unfolded,
    choice = list.recipe_choice,
    buildable_cache = {},
  }
end

-- Recipe used to unfold an item: the right-click choice, else the hand recipe the planner uses,
-- else the best unlocked main-product recipe, else any main-product recipe.
local function unfold_candidate(ctx, item_name)
  local options = unfold_options(item_name)
  if #options == 0 then return nil end
  local choice = ctx.choice[item_name]
  if choice then
    for _, candidate in ipairs(options) do
      if candidate.name == choice then return candidate end
    end
  end
  local hand = find_recipe_for_item(ctx.force, ctx.index, item_name, false)
  if hand then
    for _, candidate in ipairs(options) do
      if candidate.name == hand.name then return candidate end
    end
  end
  local fallback
  for _, candidate in ipairs(options) do
    if candidate.priority < BYPRODUCT_PRIORITY then
      if recipe_usable(ctx.force, candidate.name) then return candidate end
      fallback = fallback or candidate
    end
  end
  return fallback or options[1]
end

local function machine_buildable(ctx, machine)
  local cached = ctx.buildable_cache[machine.name]
  if cached ~= nil then return cached end
  local result = false
  for _, candidate in ipairs(unfold_options(machine.item)) do
    if recipe_usable(ctx.force, candidate.name) then
      result = true
      break
    end
  end
  ctx.buildable_cache[machine.name] = result
  return result
end

-- Returns "hand" for hand-craftable recipes, else the preferred machine (one you can already
-- build, then by order) and the number of other machines that could make it.
local function pick_machine(ctx, candidate)
  if ctx.index.by_recipe[candidate.name] then return "hand", 0 end
  local seen, list = {}, {}
  local machines_by_category = get_machine_index().machines_by_category
  for _, category in pairs(candidate.categories or EMPTY) do
    for _, machine in ipairs(machines_by_category[category] or EMPTY) do
      if not seen[machine.name] and (not machine.fixed or machine.fixed == candidate.name) then
        seen[machine.name] = true
        list[#list + 1] = machine
      end
    end
  end
  if #list == 0 then return nil, 0 end
  local best
  for _, machine in ipairs(list) do
    if machine_buildable(ctx, machine) then
      best = machine
      break
    end
  end
  return best or list[1], #list - 1
end

--------------------------------------------------------------------------------------------
-- Calculation
--------------------------------------------------------------------------------------------

-- The player's own body. In map/remote view the player-level calls (get_main_inventory,
-- get_craftable_count, ...) act on the remote controller, which has no inventory, so always
-- go through the character entity when there is one.
local function physical_control(player)
  local character = player.character
  if character and character.valid then return character end
  return player
end

local function make_inventory_counter(player)
  local body = physical_control(player)
  local inventory = body.get_main_inventory()
  local cursor = body.cursor_stack
  if not (cursor and cursor.valid_for_read) then cursor = player.cursor_stack end
  local cache = {}
  return function(name)
    local count = cache[name]
    if count == nil then
      count = 0
      if inventory and inventory.valid then
        count = inventory.get_item_count(name) -- normal quality, like hand-crafting
      end
      if cursor and cursor.valid_for_read and cursor.name == name then
        local quality = cursor.quality
        if not quality or quality.name == "normal" then count = count + cursor.count end
      end
      cache[name] = count
    end
    return count
  end
end

local function ceil_crafts(amount, yield)
  return math.ceil(amount / yield - EPS)
end

local function item_sort_key(name)
  local proto = prototypes.item[name]
  if not proto then return {"~", "~", "~", name} end
  local group = proto.group
  local subgroup = proto.subgroup
  return {group and group.order or "", subgroup and subgroup.order or "", proto.order or "", name}
end

local function fluid_sort_key(name)
  local proto = prototypes.fluid[name]
  if not proto then return {"~", "~", "~", name} end
  local group = proto.group
  local subgroup = proto.subgroup
  return {group and group.order or "", subgroup and subgroup.order or "", proto.order or "", name}
end

local function sort_by_item_order(rows, key_fn)
  key_fn = key_fn or item_sort_key
  for _, row in pairs(rows) do row.sort_key = key_fn(row.name) end
  table.sort(rows, function(a, b)
    local ka, kb = a.sort_key, b.sort_key
    for i = 1, 4 do
      if ka[i] ~= kb[i] then return ka[i] < kb[i] end
    end
    return false
  end)
end

local function entry_id(entry)
  if entry.recipe then return entry.recipe end
  return "@" .. entry.item
end

-- Decides how a recipe entry is handled right now:
--   hand    - usable hand recipe: craft it, its inputs are collected
--   machine - needs a machine (or is not unlocked yet): its inputs are still collected
--   removed - the recipe (or item) no longer exists
local function classify_entry(force, index, entry)
  local candidate, reason = check_recipe(force, index, entry.recipe, entry.item)
  if candidate then return {entry = entry, kind = "hand", candidate = candidate} end
  if reason == "removed" then return {entry = entry, kind = "removed", reason = reason} end
  local by_recipe = get_machine_index().by_recipe[entry.recipe]
  candidate = by_recipe and by_recipe[entry.item]
  if not candidate then
    local hand = index.by_recipe[entry.recipe]
    candidate = hand and hand[entry.item]
  end
  if not candidate then return {entry = entry, kind = "removed", reason = "removed"} end
  if not recipe_usable(force, entry.recipe) then reason = "locked" else reason = "machine" end
  return {entry = entry, kind = "machine", candidate = candidate, reason = reason}
end

local function compute_plan(player, entries)
  local force = player.force
  local index = get_index(player)
  local inventory_count = make_inventory_counter(player)

  local nodes, order, state = {}, {}, {}
  local raw_need, demand, fluid_need = {}, {}, {}

  -- Depth-first walk that fixes one recipe per intermediate item. Edges that would close a
  -- cycle, or that sit below a recipe with allow_intermediates = false, are treated as raw.
  local function visit(item_name)
    state[item_name] = "active"
    local candidate = find_recipe_for_item(force, index, item_name, true)
    local edges = {}
    if candidate then
      for _, ingredient in ipairs(candidate.ingredients) do
        local as_raw = (not candidate.allow_intermediates) or state[ingredient.name] == "active"
        edges[#edges + 1] = {name = ingredient.name, amount = ingredient.amount, as_raw = as_raw}
        if not as_raw and state[ingredient.name] == nil then visit(ingredient.name) end
      end
    end
    nodes[item_name] = {candidate = candidate, edges = edges}
    state[item_name] = "done"
    order[#order + 1] = item_name
  end

  -- Inputs of a pinned recipe entry. Fluids (machine recipes only) are listed, never counted
  -- against the inventory; items go through the planner like any hand-craft input.
  local function add_inputs(item_name, candidate, crafts)
    local previous_state = state[item_name]
    if previous_state == nil then state[item_name] = "active" end
    for _, ingredient in ipairs(candidate.ingredients) do
      local amount = ingredient.amount * crafts
      if ingredient.type and ingredient.type ~= "item" then
        fluid_need[ingredient.name] = (fluid_need[ingredient.name] or 0) + amount
      else
        local as_raw = (not candidate.allow_intermediates) or state[ingredient.name] == "active"
        if as_raw then
          raw_need[ingredient.name] = (raw_need[ingredient.name] or 0) + amount
        else
          if state[ingredient.name] == nil then visit(ingredient.name) end
          demand[ingredient.name] = (demand[ingredient.name] or 0) + amount
        end
      end
    end
    if previous_state == nil then state[item_name] = nil end
  end

  local statuses = {}
  for _, entry in ipairs(entries) do
    if entry.recipe then
      local status = classify_entry(force, index, entry)
      statuses[#statuses + 1] = status
      if status.candidate and status.kind ~= "removed" and entry.count > 0 then
        add_inputs(entry.item, status.candidate, ceil_crafts(entry.count, status.candidate.yield))
      end
    else
      -- Collect entry: the item itself is needed (from the inventory or the base).
      statuses[#statuses + 1] = {entry = entry, kind = "collect"}
      if entry.count > 0 and prototypes.item[entry.item] then
        raw_need[entry.item] = (raw_need[entry.item] or 0) + entry.count
      end
    end
  end

  -- Reverse post-order is a topological order: all demand for an item is known before we
  -- decide how many times to craft it, so rounding happens once per item.
  local available = {}
  local function take_available(name, wanted)
    local have = available[name]
    if have == nil then have = inventory_count(name) end
    local taken = math.min(have, wanted)
    available[name] = have - taken
    return taken
  end

  local intermediates = {}
  for i = #order, 1, -1 do
    local item_name = order[i]
    local needed = demand[item_name]
    if needed and needed > 0 then
      local node = nodes[item_name]
      if node.candidate then
        local from_inventory = take_available(item_name, needed)
        local remaining = needed - from_inventory
        local crafted = 0
        if remaining > 0 then
          local crafts = ceil_crafts(remaining, node.candidate.yield)
          crafted = crafts * node.candidate.yield
          for _, edge in ipairs(node.edges) do
            local amount = edge.amount * crafts
            if edge.as_raw then
              raw_need[edge.name] = (raw_need[edge.name] or 0) + amount
            else
              demand[edge.name] = (demand[edge.name] or 0) + amount
            end
          end
        end
        intermediates[#intermediates + 1] = {
          name = item_name, needed = needed, from_inventory = from_inventory,
          crafted = crafted, recipe = node.candidate.name
        }
      else
        raw_need[item_name] = (raw_need[item_name] or 0) + needed
      end
    end
  end

  local raws = {}
  local missing_count = 0
  for name, need in pairs(raw_need) do
    need = math.ceil(need - EPS)
    if need > 0 then
      local have = available[name]
      if have == nil then have = inventory_count(name) end
      local missing = math.max(0, need - have)
      if missing > 0 then missing_count = missing_count + 1 end
      raws[#raws + 1] = {name = name, need = need, have = have, missing = missing}
    end
  end
  local fluids = {}
  for name, need in pairs(fluid_need) do
    if need > EPS then fluids[#fluids + 1] = {name = name, need = need} end
  end
  sort_by_item_order(raws)
  sort_by_item_order(intermediates)
  sort_by_item_order(fluids, fluid_sort_key)

  return {statuses = statuses, raws = raws, intermediates = intermediates, fluids = fluids,
    missing_count = missing_count}
end

-- Direct inputs of a recipe candidate for `amount` of its item (whole crafts).
local function tree_children(candidate, amount)
  local crafts = ceil_crafts(amount, candidate.yield)
  local rows = {}
  for _, ingredient in ipairs(candidate.ingredients) do
    rows[#rows + 1] = {name = ingredient.name, type = ingredient.type or "item", amount = ingredient.amount * crafts}
  end
  return rows, crafts
end

--------------------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------------------

local function item_localised_name(name)
  local proto = prototypes.item[name]
  return proto and proto.localised_name or name
end

local function fluid_localised_name(name)
  local proto = prototypes.fluid[name]
  return proto and proto.localised_name or name
end

local function recipe_localised_name(name)
  local proto = prototypes.recipe[name]
  return proto and proto.localised_name or name
end

local function entity_localised_name(name)
  local proto = prototypes.entity[name]
  return proto and proto.localised_name or name
end

local function format_amount(amount)
  if math.abs(amount - math.floor(amount + 0.5)) < 0.0001 then
    return tostring(math.floor(amount + 0.5))
  end
  return string.format("%.2f", amount)
end

local function flying_text(player, text, is_error)
  player.create_local_flying_text{text = text, create_at_cursor = true}
  if is_error and helpers.is_valid_sound_path("utility/cannot_build") then
    player.play_sound{path = "utility/cannot_build"}
  end
end

-- Feedback shown both as flying text and as a line in the window. Flying text is easy to
-- miss (e.g. in map view), the window line is not.
local function notify(player, text, is_error)
  flying_text(player, text, is_error)
  local d = pdata(player.index)
  d.message = {text = text, tick = game.tick, error = is_error == true}
  d.dirty = true
end

local function has_character(player)
  return player.character ~= nil and player.character.valid
end

local function craftable_count(player, recipe_name)
  if not has_character(player) then return nil end
  local ok, count = pcall(function() return physical_control(player).get_craftable_count(recipe_name) end)
  if ok then return count end
  return nil
end

local function crafting_allowed(player)
  local group = player.permission_group
  return not (group and not group.allows_action(defines.input_action.craft))
end

--------------------------------------------------------------------------------------------
-- Resolving what is under the cursor
--------------------------------------------------------------------------------------------
-- A target is {item = name} or {recipe = name}.

local function target_from_prototype_data(selected)
  if type(selected) ~= "table" or type(selected.name) ~= "string" then return nil end
  local base_type, name = selected.base_type, selected.name
  if base_type == "item" then
    if prototypes.item[name] then return {item = name} end
  elseif base_type == "recipe" then
    if prototypes.recipe[name] then return {recipe = name} end
  elseif base_type == "entity" then
    local entity = prototypes.entity[name]
    local item = entity and first_placeable_item(entity.items_to_place_this)
    if item then return {item = item} end
  elseif base_type == "tile" then
    local tile = prototypes.tile[name]
    local item = tile and first_placeable_item(tile.items_to_place_this)
    if item then return {item = item} end
  end
  return nil
end

local function target_from_sprite_path(sprite)
  if type(sprite) ~= "string" then return nil end
  local kind, name = sprite:match("^([%w%-]+)/(.+)$")
  if kind == "item" and prototypes.item[name] then return {item = name} end
  if kind == "recipe" and prototypes.recipe[name] then return {recipe = name} end
  if kind == "entity" and prototypes.entity[name] then
    local item = first_placeable_item(prototypes.entity[name].items_to_place_this)
    if item then return {item = item} end
  end
  return nil
end

local function target_from_element(element)
  if not (element and element.valid) then return nil end
  local tags = element.tags
  if tags and type(tags.hsl_item) == "string" and prototypes.item[tags.hsl_item] then
    return {item = tags.hsl_item}
  end
  local element_type = element.type
  if element_type == "sprite" or element_type == "sprite-button" then
    local target = target_from_sprite_path(element.sprite)
    if target then return target end
  end
  if element_type == "choose-elem-button" then
    local value = element.elem_value
    if type(value) == "table" then value = value.name end
    if type(value) == "string" then
      local elem_type = element.elem_type
      if (elem_type == "item" or elem_type == "item-with-quality") and prototypes.item[value] then
        return {item = value}
      elseif (elem_type == "recipe" or elem_type == "recipe-with-quality") and prototypes.recipe[value] then
        return {recipe = value}
      elseif (elem_type == "entity" or elem_type == "entity-with-quality") and prototypes.entity[value] then
        local item = first_placeable_item(prototypes.entity[value].items_to_place_this)
        if item then return {item = item} end
      end
    end
  end
  return nil
end

local function target_from_entity(entity)
  if not (entity and entity.valid) then return nil end
  local proto = entity.prototype
  if entity.type == "entity-ghost" or entity.type == "tile-ghost" then proto = entity.ghost_prototype end
  local item = proto and first_placeable_item(proto.items_to_place_this)
  if item then return {item = item} end
  return nil
end

local function target_from_selected_entity(player)
  return target_from_entity(player.selected)
end

-- Map view / remote view: zoomed out, buildings are often not "selected", so look up what
-- stands at the cursor position on the surface the player is looking at.
local function target_from_world_position(player, event)
  if event.in_gui then return nil end
  local position = event.cursor_position
  if not position then return nil end
  local surface = player.surface
  if not (surface and surface.valid) then return nil end
  for _, search in ipairs({{position = position}, {position = position, radius = 0.75}}) do
    local ok, entities = pcall(function() return surface.find_entities_filtered(search) end)
    if ok and entities then
      for _, entity in pairs(entities) do
        local target = target_from_entity(entity)
        if target then return target end
      end
    end
  end
  return nil
end

local function target_from_cursor(player)
  local stack = player.cursor_stack
  if stack and stack.valid_for_read and prototypes.item[stack.name] then return {item = stack.name} end
  local ghost = player.cursor_ghost
  if ghost then
    local name = ghost.name
    if type(name) ~= "string" and name then name = name.name end
    if type(name) == "string" and prototypes.item[name] then return {item = name} end
  end
  return nil
end

local function target_under_cursor(player, event)
  return target_from_prototype_data(event.selected_prototype)
    or target_from_element(event.element)
    or target_from_selected_entity(player)
    or target_from_world_position(player, event)
    or target_from_cursor(player)
end

-- Turns a target into a hand-craft candidate.
-- Returns candidate (or nil), reason, item name (or nil), display name.
local function resolve_target(player, target)
  local force = player.force
  local index = get_index(player)

  if target.recipe then
    local recipe = prototypes.recipe[target.recipe]
    if not recipe then return nil, "no-recipe", nil, target.recipe end
    local by_recipe = index.by_recipe[target.recipe]
    local main = recipe.main_product
    local item_name = main and main.type == "item" and main.name or nil
    local pool = by_recipe or (get_machine_index().by_recipe[target.recipe])
    if pool and not (item_name and pool[item_name]) then
      local names = {}
      for name in pairs(pool) do names[#names + 1] = name end
      table.sort(names)
      item_name = names[1] or item_name
    end
    local display = item_name and item_localised_name(item_name) or recipe.localised_name
    if not by_recipe then return nil, "machine", item_name, display end
    local candidate, reason = check_recipe(force, index, target.recipe, item_name)
    return candidate, reason, item_name, display
  end

  local item_name = target.item
  local candidate, reason = find_recipe_for_item(force, index, item_name, false)
  return candidate, reason, item_name, item_localised_name(item_name)
end

-- Recipe whose inputs are collected for an item that cannot be hand-crafted right now: the
-- hovered recipe if it makes the item, else the recipe the unfold button would show (the
-- right-click choice, else the best unlocked main-product recipe). Byproduct-only recipes are
-- never picked; nil means "collect the item itself" (ores, wood, ...).
local function machine_candidate_for(player, item_name, recipe_name)
  local mi = get_machine_index()
  if recipe_name then
    local by_recipe = mi.by_recipe[recipe_name]
    if by_recipe and by_recipe[item_name] then return by_recipe[item_name] end
  end
  local ctx = make_view_ctx(player, get_player_list(player))
  local candidate = unfold_candidate(ctx, item_name)
  if candidate and candidate.priority < BYPRODUCT_PRIORITY then return candidate end
  return nil
end

--------------------------------------------------------------------------------------------
-- List manipulation
--------------------------------------------------------------------------------------------

local function find_entry(entries, id)
  for i, entry in ipairs(entries) do
    if entry_id(entry) == id then return i, entry end
  end
  return nil
end

-- recipe = nil adds a collect entry.
local function add_to_entries(entries, item_name, recipe_name, count)
  local id = recipe_name or ("@" .. item_name)
  local _, entry = find_entry(entries, id)
  if entry then
    entry.count = entry.count + count
  else
    entry = {item = item_name, recipe = recipe_name, count = count}
    entries[#entries + 1] = entry
  end
  return entry
end

-- Changes the count of an entry; removes it when it reaches zero. Returns new count.
local function change_entry_count(entries, id, delta)
  local i, entry = find_entry(entries, id)
  if not entry then return nil end
  entry.count = entry.count + delta
  if entry.count <= 0 then
    table.remove(entries, i)
    return 0
  end
  return entry.count
end

local function after_list_change(player)
  mark_key_dirty(list_key(player))
  refresh(player)
end

local function pin_target(player, target, delta)
  if not target then
    notify(player, {"hsl.nothing-under-cursor"}, true)
    refresh(player)
    return
  end

  local candidate, _, item_name, display = resolve_target(player, target)
  local list = get_player_list(player)
  local entries = list.entries
  local machine_candidate
  if not candidate and item_name and prototypes.item[item_name] then
    machine_candidate = machine_candidate_for(player, item_name, target.recipe)
  end

  if delta < 0 then
    local id = (candidate and candidate.name) or (machine_candidate and machine_candidate.name)
      or (item_name and ("@" .. item_name)) or target.recipe
    if not (id and find_entry(entries, id)) then
      id = nil
      for _, entry in ipairs(entries) do
        if item_name and entry.item == item_name then id = entry_id(entry) break end
      end
    end
    local new_count = id and change_entry_count(entries, id, delta)
    if not new_count then
      notify(player, {"hsl.not-on-list", display}, true)
      refresh(player)
      return
    end
    if new_count == 0 then
      notify(player, {"hsl.removed", display})
    else
      notify(player, {"hsl.reduced", -delta, display, new_count})
    end
    after_list_change(player)
    return
  end

  local entry
  if candidate then
    entry = add_to_entries(entries, candidate.item, candidate.name, delta)
    notify(player, {"hsl.added", delta, display, entry.count})
  elseif machine_candidate then
    -- Not hand-craftable: pin its machine recipe, so its inputs are collected.
    entry = add_to_entries(entries, item_name, machine_candidate.name, delta)
    local machine = pick_machine(make_view_ctx(player, list), machine_candidate)
    local where = (machine == "hand" or not machine) and {"hsl.status-machine"}
      or {"hsl.made-in", entity_localised_name(machine.name)}
    notify(player, {"hsl.added-machine", delta, display, entry.count, where})
  elseif item_name and prototypes.item[item_name] then
    -- No recipe to make it from (ores, ...): pin it as something to collect. A hovered
    -- recipe becomes the recipe shown when the item is unfolded.
    entry = add_to_entries(entries, item_name, nil, delta)
    if target.recipe and get_machine_index().by_recipe[target.recipe]
        and get_machine_index().by_recipe[target.recipe][item_name] then
      list.recipe_choice[item_name] = target.recipe
    end
    notify(player, {"hsl.added-collect", delta, display, entry.count})
  else
    notify(player, {"hsl.cannot-not-item"}, true)
    refresh(player)
    return
  end
  show_window(player, true) -- after_list_change refreshes it
  after_list_change(player)
end

-- Recipe a collect entry would switch to ("collect its inputs"), or nil.
local function inputs_candidate(ctx, item_name)
  local candidate = unfold_candidate(ctx, item_name)
  if candidate and candidate.priority < BYPRODUCT_PRIORITY then return candidate end
  return nil
end

-- Switches an entry between "collect its inputs" (recipe entry) and "collect the item itself"
-- (collect entry), keeping the count. Returns true if it changed.
local function toggle_entry_mode(player, id)
  local list = get_player_list(player)
  local entries = list.entries
  local i, entry = find_entry(entries, id)
  if not entry then return false end
  local new_recipe = nil
  if entry.recipe then
    list.recipe_choice[entry.item] = entry.recipe
  else
    local candidate = inputs_candidate(make_view_ctx(player, list), entry.item)
    if not candidate then return false end
    new_recipe = candidate.name
  end
  local _, existing = find_entry(entries, new_recipe or ("@" .. entry.item))
  if existing then
    existing.count = existing.count + entry.count
    table.remove(entries, i)
  else
    entry.recipe = new_recipe -- keeps its place in the list
  end
  return true
end

--------------------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------------------

-- Adds an element; if the requested style does not exist, retries without it.
local function add(parent, spec)
  local ok, element = pcall(function() return parent.add(spec) end)
  if ok then return element end
  if spec.style then
    spec.style = nil
    return parent.add(spec)
  end
  error(element)
end

local function valid_sprite(...)
  for _, path in ipairs({...}) do
    if helpers.is_valid_sprite_path(path) then return path end
  end
  return nil
end

local function set_size(element, width, height)
  element.style.width = width
  element.style.height = height or width
  element.style.padding = 0
end

local function small_button(parent, caption, tooltip, tags)
  local button = add(parent, {type = "button", caption = caption, tooltip = tooltip, tags = tags, style = "tool_button"})
  set_size(button, 28)
  return button
end

local function spacer(parent, width)
  local widget = parent.add{type = "empty-widget"}
  widget.style.width = width
  return widget
end

local function update_top_button(player)
  if not mod_gui then return end
  local flow = mod_gui.get_button_flow(player)
  local existing = flow[TOP_BUTTON]
  local wanted = user_setting(player, "hsl-show-button", true)
  if not wanted then
    if existing then existing.destroy() end
    return
  end
  if existing then return end
  local sprite = valid_sprite("utility/list_view", "item/wooden-chest")
  local spec = {type = "sprite-button", name = TOP_BUTTON, tooltip = {"hsl.toggle-tooltip"},
    tags = {hsl_action = "toggle"}, style = mod_gui.button_style}
  if sprite then spec.sprite = sprite else spec.type = "button"; spec.caption = "SL" end
  add(flow, spec)
end

local function destroy_window(player)
  local frame = player.gui.screen[WINDOW]
  if frame and frame.valid then
    pdata(player.index).location = frame.location
    frame.destroy()
  end
  -- Windows from versions <= 0.5.x
  for _, root in pairs({player.gui.screen, player.gui.left}) do
    local old = root["hsl_panel"]
    if old and old.valid then old.destroy() end
  end
end

local function create_window(player)
  local d = pdata(player.index)
  local frame = player.gui.screen.add{type = "frame", name = WINDOW, direction = "vertical"}
  if d.location then
    frame.location = d.location
  else
    frame.location = {20, math.floor(120 * player.display_scale)}
  end

  local titlebar = frame.add{type = "flow", name = "hsl_titlebar", direction = "horizontal"}
  titlebar.drag_target = frame
  add(titlebar, {type = "label", caption = {"hsl.title"}, style = "frame_title", ignored_by_interaction = true})
  local drag = add(titlebar, {type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true})
  drag.style.horizontally_stretchable = true
  drag.style.height = 24
  drag.style.right_margin = 4
  add(titlebar, {type = "sprite-button", sprite = "utility/close", style = "frame_action_button",
    tooltip = {"hsl.close"}, tags = {hsl_action = "close"}})

  local inner = add(frame, {type = "frame", name = "hsl_inner", direction = "vertical",
    style = "inside_shallow_frame_with_padding"})
  local scroll = inner.add{type = "scroll-pane", name = "hsl_scroll", direction = "vertical",
    horizontal_scroll_policy = "never"}
  scroll.style.maximal_height = 650
  scroll.style.minimal_width = 500
  scroll.add{type = "flow", name = "hsl_body", direction = "vertical"}

  local footer = frame.add{type = "flow", name = "hsl_footer", direction = "horizontal"}
  footer.style.top_margin = 4
  footer.style.vertical_align = "center"
  add(footer, {type = "button", name = "hsl_craft_all", caption = {"hsl.craft-all"},
    tooltip = {"hsl.craft-all-tooltip"}, tags = {hsl_action = "craft_all"}, style = "green_button"})
  add(footer, {type = "button", name = "hsl_clear", caption = {"hsl.clear"},
    tooltip = {"hsl.clear-tooltip"}, tags = {hsl_action = "clear"}, style = "red_button"})
  local pusher = footer.add{type = "empty-widget"}
  pusher.style.horizontally_stretchable = true
  footer.add{type = "checkbox", name = "hsl_show_intermediates", caption = {"hsl.show-intermediates"},
    state = d.show_intermediates == true, tags = {hsl_action = "show_intermediates"}}
  return frame
end

local function get_window(player)
  local frame = player.gui.screen[WINDOW]
  if frame and frame.valid then return frame end
  return nil
end

local function colored_label(parent, caption, color, tooltip, tags)
  local label = parent.add{type = "label", caption = caption, tooltip = tooltip, tags = tags}
  if color then label.style.font_color = color end
  return label
end

local function section_heading(parent, caption)
  local label = add(parent, {type = "label", caption = caption, style = "caption_label"})
  label.style.top_margin = 6
  return label
end

local function row_flow(parent, depth)
  local line = parent.add{type = "flow", direction = "horizontal"}
  line.style.vertical_align = "center"
  line.style.horizontal_spacing = 6
  if depth and depth > 0 then line.style.left_padding = depth * TREE_INDENT end
  return line
end

local function name_label(parent, kind, name, width, extra_tags)
  local caption
  if kind == "fluid" then
    caption = {"", "[fluid=" .. name .. "] ", fluid_localised_name(name)}
  else
    caption = {"", "[item=" .. name .. "] ", item_localised_name(name)}
  end
  local tags = kind == "item" and {hsl_item = name} or {hsl_fluid = name}
  if extra_tags then for k, v in pairs(extra_tags) do tags[k] = v end end
  local label = parent.add{type = "label", caption = caption, tags = tags}
  label.style.minimal_width = width
  label.style.maximal_width = width
  return label
end

local STATUS_CAPTIONS = {
  ["no-recipe"] = "hsl.status-no-recipe",
  ["locked"] = "hsl.status-locked",
  ["machine"] = "hsl.status-machine",
  ["removed"] = "hsl.status-removed",
}

local HAND_SPRITE = nil
local function hand_sprite()
  HAND_SPRITE = HAND_SPRITE or valid_sprite("utility/hand", "entity/character") or "utility/close"
  return HAND_SPRITE
end

local function unfold_tooltip(ctx, item_name, candidate, machine, others)
  local options = unfold_options(item_name)
  local position = 1
  for i, option in ipairs(options) do
    if option.name == candidate.name then position = i break end
  end
  local made_in
  if machine == "hand" then
    made_in = {"hsl.tt-made-by-hand"}
  elseif machine then
    if others > 0 then
      made_in = {"hsl.tt-made-in-more", entity_localised_name(machine.name), others}
    else
      made_in = {"hsl.tt-made-in", entity_localised_name(machine.name)}
    end
  else
    made_in = {"hsl.tt-no-machine"}
  end
  local locked = recipe_usable(ctx.force, candidate.name) and "" or {"", "\n", {"hsl.tt-locked"}}
  local help = #options > 1 and {"hsl.tt-unfold-help-switch"} or {"hsl.tt-unfold-help"}
  return {"", {"hsl.tt-recipe", recipe_localised_name(candidate.name), position, #options}, "\n",
    made_in, locked, "\n", help}
end

-- Machine (or hand) button that folds the recipe inputs of an item in or out.
local function unfold_button(ctx, parent, item_name, candidate, size)
  local machine, others = pick_machine(ctx, candidate)
  local sprite
  -- Alt+click opens the machine (or, without one, the recipe) in Factoriopedia.
  local tags = {hsl_action = "unfold", item = item_name}
  if machine == "hand" then
    sprite = hand_sprite()
    tags.hsl_recipe = candidate.name
  elseif machine then
    sprite = "entity/" .. machine.name
    tags.hsl_entity = machine.name
  else
    sprite = "recipe/" .. candidate.name
    tags.hsl_recipe = candidate.name
  end
  local button = add(parent, {
    type = "sprite-button", sprite = sprite, style = "tool_button",
    tooltip = unfold_tooltip(ctx, item_name, candidate, machine, others),
    tags = tags,
    mouse_button_filter = {"left", "right"},
  })
  set_size(button, size)
  if ctx.unfolded[item_name] then pcall(function() button.toggled = true end) end
  return button, machine
end

-- Renders rows (direct recipe inputs) and, for unfolded items, their inputs recursively.
local function render_tree(ctx, parent, rows, depth, path)
  for _, row in ipairs(rows) do
    local line = row_flow(parent, depth)
    local candidate = row.type == "item" and unfold_candidate(ctx, row.name) or nil
    if candidate then unfold_button(ctx, line, row.name, candidate, 24) else spacer(line, 24) end
    name_label(line, row.type, row.name, math.max(100, NAME_WIDTH - depth * TREE_INDENT))
    local amount = colored_label(line, {"hsl.tree-amount", format_amount(row.amount)}, COLOR_DIM)
    if candidate and ctx.unfolded[row.name] then
      if path[row.name] or depth >= MAX_TREE_DEPTH then
        colored_label(line, {"hsl.tree-cycle"}, COLOR_DIM)
      else
        local children, crafts = tree_children(candidate, row.amount)
        amount.caption = {"hsl.tree-amount-crafts", format_amount(row.amount), crafts}
        path[row.name] = true
        render_tree(ctx, parent, children, depth + 1, path)
        path[row.name] = nil
      end
    end
  end
end

local function render_targets(player, ctx, body, plan)
  section_heading(body, {"hsl.targets"})
  local d = pdata(player.index)
  local count_tip = {"hsl.count-tooltip"}
  local mi = get_machine_index()
  local expand_sprite = valid_sprite("utility/expand")
  local collapse_sprite = valid_sprite("utility/collapse")

  for _, status in ipairs(plan.statuses) do
    local entry = status.entry
    local id = entry_id(entry)
    local line = row_flow(body, 0)
    local tree_candidate, tree_open

    local is_recipe = status.kind ~= "collect"
    if is_recipe then
      -- Fold-out arrow showing the recipe's components.
      local open = d.open[id] == true
      local spec = {type = "sprite-button", style = "tool_button", tooltip = {"hsl.expand-tooltip"},
        tags = {hsl_action = "open", id = id}}
      local sprite = open and collapse_sprite or expand_sprite
      if sprite then spec.sprite = sprite else spec.type = "button"; spec.caption = open and "v" or ">" end
      set_size(add(line, spec), 28)
      local by_recipe = mi.by_recipe[entry.recipe]
      tree_candidate = (by_recipe and by_recipe[entry.item]) or status.candidate
      tree_open = open
    else
      tree_candidate = unfold_candidate(ctx, entry.item)
      if tree_candidate then
        unfold_button(ctx, line, entry.item, tree_candidate, 28)
        tree_open = ctx.unfolded[entry.item] == true
      else
        spacer(line, 28)
      end
    end

    local recipe_name = entry.recipe and recipe_localised_name(entry.recipe) or nil
    local item_tooltip
    if status.kind == "hand" then
      item_tooltip = {"hsl.craft-tooltip", recipe_name}
    elseif is_recipe then
      item_tooltip = {"hsl.machine-entry-tooltip", recipe_name}
    else
      item_tooltip = {"hsl.collect-entry-tooltip"}
    end
    add(line, {
      type = "sprite-button",
      sprite = "item/" .. entry.item,
      number = entry.count,
      style = "slot_button",
      tooltip = item_tooltip,
      tags = status.kind == "hand" and {hsl_action = "craft", id = id, hsl_item = entry.item} or {hsl_item = entry.item},
    })

    local label = line.add{type = "label", caption = item_localised_name(entry.item), tags = {hsl_item = entry.item}}
    label.style.minimal_width = 160
    label.style.maximal_width = 160

    local status_label
    if status.kind == "removed" then
      status_label = colored_label(line, {STATUS_CAPTIONS[status.reason] or "hsl.status-removed"}, COLOR_MISSING)
    elseif status.kind == "machine" then
      if status.reason == "locked" then
        status_label = colored_label(line, {"hsl.status-locked"}, COLOR_WARN)
      else
        local machine = pick_machine(ctx, status.candidate)
        if machine and machine ~= "hand" then
          status_label = colored_label(line, {"hsl.made-in", entity_localised_name(machine.name)}, COLOR_WARN)
        else
          status_label = colored_label(line, {"hsl.status-machine"}, COLOR_WARN)
        end
      end
    elseif status.kind == "hand" then
      local craftable = craftable_count(player, entry.recipe)
      if craftable == nil then
        status_label = line.add{type = "label", caption = ""}
      elseif craftable * status.candidate.yield >= entry.count - EPS then
        status_label = colored_label(line, {"hsl.ready"}, COLOR_DONE)
      else
        local crafts_needed = ceil_crafts(entry.count, status.candidate.yield)
        status_label = colored_label(line, {"hsl.craftable", craftable, crafts_needed}, craftable > 0 and COLOR_WARN or nil)
      end
    else
      if tree_candidate then
        local machine = pick_machine(ctx, tree_candidate)
        if machine == "hand" then
          status_label = colored_label(line, {"hsl.made-by-hand"}, COLOR_WARN)
        elseif machine then
          status_label = colored_label(line, {"hsl.made-in", entity_localised_name(machine.name)}, COLOR_WARN)
        else
          status_label = colored_label(line, {"hsl.status-machine"}, COLOR_WARN)
        end
      else
        status_label = colored_label(line, {"hsl.status-raw"}, COLOR_WARN)
      end
    end
    status_label.style.minimal_width = 200
    status_label.style.maximal_width = 200
    status_label.tooltip = status_label.caption -- full text if it gets cut off

    -- Switch between "collect its inputs" and "collect the item itself".
    if is_recipe or inputs_candidate(ctx, entry.item) then
      local spec = {type = "sprite-button", style = "tool_button",
        tooltip = is_recipe and {"hsl.mode-to-collect"} or {"hsl.mode-to-inputs"},
        tags = {hsl_action = "mode", id = id}}
      local sprite = valid_sprite("utility/refresh", "utility/reset")
      if sprite then spec.sprite = sprite else spec.type = "button"; spec.caption = "⇄" end
      local mode_button = add(line, spec)
      set_size(mode_button, 28)
      mode_button.style.padding = 2
    else
      spacer(line, 28)
    end

    small_button(line, "-", count_tip, {hsl_action = "dec", id = id})
    small_button(line, "+", count_tip, {hsl_action = "inc", id = id})
    local remove = add(line, {type = "sprite-button", sprite = "utility/close",
      tooltip = {"hsl.remove-tooltip"}, tags = {hsl_action = "remove", id = id}, style = "tool_button_red"})
    set_size(remove, 28)
    remove.style.padding = 2

    if tree_candidate and tree_open then
      local children = tree_children(tree_candidate, entry.count)
      render_tree(ctx, body, children, 1, {[entry.item] = true})
    end
  end
end

local function render_raws(ctx, body, plan)
  section_heading(body, {"hsl.collect"})
  if #plan.raws == 0 and #plan.fluids == 0 then
    body.add{type = "label", caption = {"hsl.nothing-to-collect"}}
    return
  end
  for _, row in ipairs(plan.raws) do
    local line = row_flow(body, 0)
    local candidate = unfold_candidate(ctx, row.name)
    if candidate then unfold_button(ctx, line, row.name, candidate, 24) else spacer(line, 24) end
    name_label(line, "item", row.name, NAME_WIDTH)
    local tags = {hsl_item = row.name}
    if row.missing > 0 then
      colored_label(line, {"hsl.have-need-missing", row.have, row.need, row.missing}, COLOR_MISSING, nil, tags)
    else
      colored_label(line, {"hsl.have-need", row.have, row.need}, COLOR_DONE, nil, tags)
    end
    if candidate and ctx.unfolded[row.name] then
      local children = tree_children(candidate, row.need)
      render_tree(ctx, body, children, 1, {[row.name] = true})
    end
  end
  -- Fluids and gases cannot be carried: listed with their amount, never checked.
  for _, row in ipairs(plan.fluids) do
    local line = row_flow(body, 0)
    spacer(line, 24)
    name_label(line, "fluid", row.name, NAME_WIDTH)
    colored_label(line, {"hsl.fluid-amount", format_amount(row.need)}, COLOR_DIM, {"hsl.fluid-tooltip"},
      {hsl_fluid = row.name})
  end
  if plan.missing_count == 0 then
    colored_label(body, {"hsl.all-collected"}, COLOR_DONE).style.top_margin = 6
  else
    colored_label(body, {"hsl.missing-summary", plan.missing_count}, COLOR_MISSING).style.top_margin = 6
  end
end

local function render_intermediates(body, plan)
  if #plan.intermediates == 0 then return end
  section_heading(body, {"hsl.intermediates"})
  for _, row in ipairs(plan.intermediates) do
    local line = row_flow(body, 0)
    spacer(line, 24)
    local label = name_label(line, "item", row.name, NAME_WIDTH)
    label.tooltip = {"hsl.via-recipe", recipe_localised_name(row.recipe)}
    line.add{type = "label", caption = {"hsl.intermediate-row", format_amount(row.crafted), row.from_inventory},
      tags = {hsl_item = row.name}}
  end
end

local function render_message(player, body)
  local d = pdata(player.index)
  local message = d.message
  if not message then return end
  if game.tick - message.tick > MESSAGE_TICKS then
    d.message = nil
    return
  end
  local label = colored_label(body, message.text, message.error and COLOR_MISSING or COLOR_DONE)
  label.style.single_line = false
  label.style.maximal_width = 450
  label.style.bottom_margin = 4
end

refresh = function(player)
  local d = pdata(player.index)
  local frame = get_window(player)
  if not frame or not d.visible then return end
  d.dirty = false

  local body = frame.hsl_inner.hsl_scroll.hsl_body
  body.clear()
  local list = get_player_list(player)
  local entries = list.entries
  local footer = frame.hsl_footer
  footer.hsl_craft_all.enabled = #entries > 0
  footer.hsl_clear.enabled = #entries > 0
  footer.hsl_show_intermediates.state = d.show_intermediates == true

  render_message(player, body)

  if #entries == 0 then
    local label = body.add{type = "label", caption = {"hsl.empty"}}
    label.style.single_line = false
    label.style.maximal_width = 450
    return
  end

  local ctx = make_view_ctx(player, list)
  local plan = compute_plan(player, entries)
  render_targets(player, ctx, body, plan)
  body.add{type = "line"}.style.top_margin = 4
  render_raws(ctx, body, plan)
  if d.show_intermediates then render_intermediates(body, plan) end
end

show_window = function(player, skip_refresh)
  local d = pdata(player.index)
  d.visible = true
  local frame = get_window(player) or create_window(player)
  frame.visible = true
  if not skip_refresh then refresh(player) end
end

local function hide_window(player)
  local d = pdata(player.index)
  d.visible = false
  local frame = get_window(player)
  if frame then frame.visible = false end
end

local function toggle_window(player)
  if pdata(player.index).visible and get_window(player) then
    hide_window(player)
  else
    show_window(player)
  end
end

local function rebuild_gui(player)
  destroy_window(player)
  update_top_button(player)
  if pdata(player.index).visible then show_window(player) end
end

-- Left click: fold in/out (for every occurrence). Right click: next recipe.
local function handle_unfold_click(player, item_name, right_click)
  if type(item_name) ~= "string" then return end
  local list = get_player_list(player)
  if right_click then
    local options = unfold_options(item_name)
    if #options == 0 then return end
    local ctx = make_view_ctx(player, list)
    local current = unfold_candidate(ctx, item_name)
    local position = 1
    for i, option in ipairs(options) do
      if current and option.name == current.name then position = i break end
    end
    local next_option = options[position % #options + 1]
    list.recipe_choice[item_name] = next_option.name
    list.unfolded[item_name] = true
    notify(player, {"hsl.recipe-switched", item_localised_name(item_name),
      recipe_localised_name(next_option.name), position % #options + 1, #options})
  else
    list.unfolded[item_name] = (not list.unfolded[item_name]) or nil
  end
  after_list_change(player)
end

--------------------------------------------------------------------------------------------
-- Crafting
--------------------------------------------------------------------------------------------

local function craft_entry(player, id, quiet)
  local _, entry = find_entry(get_entries(player), id)
  if not entry or not entry.recipe then return 0 end
  if not has_character(player) then
    if not quiet then notify(player, {"hsl.no-character"}, true) end
    return 0
  end
  if not crafting_allowed(player) then
    if not quiet then notify(player, {"hsl.no-permission"}, true) end
    return 0
  end
  local candidate = check_recipe(player.force, get_index(player), entry.recipe, entry.item)
  if not candidate then
    if not quiet then notify(player, {"hsl.cannot-machine", item_localised_name(entry.item)}, true) end
    return 0
  end
  local wanted = ceil_crafts(entry.count, candidate.yield)
  local possible = craftable_count(player, entry.recipe) or 0
  local count = math.min(wanted, possible)
  if count <= 0 then
    if not quiet then notify(player, {"hsl.nothing-craftable", item_localised_name(entry.item)}, true) end
    return 0
  end
  return physical_control(player).begin_crafting{recipe = entry.recipe, count = count, silent = quiet == true}
end

local function craft_all(player)
  local ids = {}
  for _, entry in ipairs(get_entries(player)) do
    if entry.recipe then ids[#ids + 1] = entry.recipe end
  end
  local started = 0
  for _, id in ipairs(ids) do
    started = started + craft_entry(player, id, true)
  end
  if started == 0 then
    if not has_character(player) then
      notify(player, {"hsl.no-character"}, true)
    else
      notify(player, {"hsl.nothing-craftable-all"}, true)
    end
  end
end

--------------------------------------------------------------------------------------------
-- Migration / maintenance
--------------------------------------------------------------------------------------------

local function migrate_old_storage()
  if type(storage.hsl) ~= "table" then return end
  local index = get_index_for_prototype(prototypes.entity["character"])
  for player_index, state in pairs(storage.hsl) do
    local player = game.get_player(player_index)
    if player and type(state) == "table" and type(state.pinned) == "table" then
      local entries = get_entries(player)
      for _, old in ipairs(state.pinned) do
        if type(old.name) == "string" and prototypes.item[old.name] then
          local candidates = index.by_item[old.name]
          local amount = math.max(1, math.floor(tonumber(old.amount) or 1))
          local best = candidates and candidates[1]
          local recipe = best and best.priority < BYPRODUCT_PRIORITY and best.name or nil
          add_to_entries(entries, old.name, recipe, amount)
        end
      end
      -- The old version always showed its window; keep it visible for players who used it.
      if #state.pinned > 0 then pdata(player_index).visible = true end
    end
  end
  storage.hsl = nil
end

local function prune_lists()
  local index = get_index_for_prototype(prototypes.entity["character"])
  for key in pairs(storage.lists) do
    local list = get_list(key)
    local kept = {}
    for _, entry in ipairs(list.entries) do
      if type(entry.item) == "string" and prototypes.item[entry.item] and (tonumber(entry.count) or 0) > 0 then
        if entry.recipe and not prototypes.recipe[entry.recipe] then
          -- Recipe vanished (mod update): find a replacement hand recipe, else a machine
          -- recipe (main product), else collect it.
          local candidates = index.by_item[entry.item]
          local best = candidates and candidates[1]
          if not (best and best.priority < BYPRODUCT_PRIORITY) then
            local machine = get_machine_index().by_item[entry.item]
            best = machine and machine[1]
          end
          entry.recipe = best and best.priority < BYPRODUCT_PRIORITY and best.name or nil
        end
        local _, existing = find_entry(kept, entry_id(entry))
        if existing then
          existing.count = existing.count + entry.count
        else
          kept[#kept + 1] = entry
        end
      end
    end
    list.entries = kept
    for item_name in pairs(list.unfolded) do
      if not prototypes.item[item_name] then list.unfolded[item_name] = nil end
    end
    for item_name, recipe_name in pairs(list.recipe_choice) do
      if not prototypes.item[item_name] or not prototypes.recipe[recipe_name] then
        list.recipe_choice[item_name] = nil
      end
    end
  end
end

-- Copies entries and view state from one list into another (merging counts).
local function merge_list_into(source, target)
  for _, entry in ipairs(source.entries or EMPTY) do
    add_to_entries(target.entries, entry.item, entry.recipe, entry.count)
  end
  for item_name in pairs(source.unfolded or EMPTY) do target.unfolded[item_name] = true end
  for item_name, recipe_name in pairs(source.recipe_choice or EMPTY) do
    target.recipe_choice[item_name] = target.recipe_choice[item_name] or recipe_name
  end
end

-- Keeps the lists in line with the hsl-share-list setting. Nothing is ever deleted: the shared
-- list stays stored (dormant) in personal mode and the personal lists stay in shared mode.
--   personal mode: a shared list that has not been handed out yet is copied ONCE to every member
--                  whose own list is empty (each player then removes what isn't theirs). The
--                  "distributed" flag stops it from coming back after a player empties their list.
--   shared mode:   an empty shared list starts as the union of the members' personal lists; the
--                  flag is reset so later changes are handed out again when sharing is switched off.
local function sync_list_mode()
  init_storage()
  local shared = shared_lists()
  for _, force in pairs(game.forces) do
    local force_key = "force-" .. force.index
    if shared then
      local list = get_list(force_key)
      list.distributed = nil
      if #list.entries == 0 then
        for _, player in pairs(force.players) do
          local own = storage.lists["player-" .. player.index]
          if own then merge_list_into(own, list) end
        end
      end
    else
      local list = storage.lists[force_key]
      if list and not list.distributed and #(list.entries or EMPTY) > 0 then
        for _, player in pairs(force.players) do
          local own = get_list("player-" .. player.index)
          if #own.entries == 0 then merge_list_into(list, own) end
        end
        list.distributed = true
      end
    end
  end
  for _, player in pairs(game.players) do mark_dirty(player) end
end

--------------------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------------------

local function on(event_name, handler)
  local id = defines.events[event_name]
  if id then script.on_event(id, handler) end
end

script.on_init(function()
  init_storage()
  for _, player in pairs(game.players) do update_top_button(player) end
end)

script.on_configuration_changed(function()
  init_storage()
  migrate_old_storage()
  prune_lists()
  sync_list_mode()
  for _, player in pairs(game.players) do
    local d = pdata(player.index)
    d.dirty = true
    if d.visible == nil then d.visible = false end
    rebuild_gui(player)
  end
end)

local function handle_pin_input(delta)
  return function(event)
    local player = game.get_player(event.player_index)
    if not player then return end
    pin_target(player, target_under_cursor(player, event), delta)
  end
end

script.on_event("hsl-pin-under-cursor", handle_pin_input(1))
script.on_event("hsl-pin-five", handle_pin_input(5))
script.on_event("hsl-unpin-under-cursor", handle_pin_input(-1))
script.on_event("hsl-toggle-window", function(event)
  local player = game.get_player(event.player_index)
  if player then toggle_window(player) end
end)

local function click_step(event)
  if event.control then return 10 end
  if event.shift then return 5 end
  return 1
end

-- Prototype to show in Factoriopedia for an element of our window (Alt+click), or nil.
local function factoriopedia_prototype(tags)
  if type(tags.hsl_entity) == "string" and prototypes.entity[tags.hsl_entity] then
    return prototypes.entity[tags.hsl_entity]
  end
  if type(tags.hsl_recipe) == "string" and prototypes.recipe[tags.hsl_recipe] then
    return prototypes.recipe[tags.hsl_recipe]
  end
  if type(tags.hsl_item) == "string" and prototypes.item[tags.hsl_item] then
    return prototypes.item[tags.hsl_item]
  end
  if type(tags.hsl_fluid) == "string" and prototypes.fluid[tags.hsl_fluid] then
    return prototypes.fluid[tags.hsl_fluid]
  end
  return nil
end

script.on_event(defines.events.on_gui_click, function(event)
  local element = event.element
  if not (element and element.valid) then return end
  local tags = element.tags
  if not tags then return end
  local player = game.get_player(event.player_index)
  if not player then return end

  -- Alt+click: open in Factoriopedia, like the game's own windows. Checked before the
  -- button's action so Alt+click on the item button does not craft it.
  if event.alt then
    local proto = factoriopedia_prototype(tags)
    if proto then
      pcall(function() player.open_factoriopedia_gui(proto) end)
      return
    end
  end

  local action = tags.hsl_action
  if not action then return end

  if action == "toggle" then
    toggle_window(player)
  elseif action == "close" then
    hide_window(player)
  elseif action == "inc" or action == "dec" then
    local step = click_step(event)
    if action == "dec" then step = -step end
    if change_entry_count(get_entries(player), tags.id, step) then after_list_change(player) end
  elseif action == "remove" then
    local entries = get_entries(player)
    local i = find_entry(entries, tags.id)
    if i then
      table.remove(entries, i)
      after_list_change(player)
    end
  elseif action == "open" then
    local d = pdata(player.index)
    d.open[tags.id] = (not d.open[tags.id]) or nil
    refresh(player)
  elseif action == "mode" then
    if toggle_entry_mode(player, tags.id) then after_list_change(player) end
  elseif action == "unfold" then
    handle_unfold_click(player, tags.item, event.button == defines.mouse_button_type.right)
  elseif action == "craft" then
    craft_entry(player, tags.id, false)
    after_list_change(player)
  elseif action == "craft_all" then
    craft_all(player)
    after_list_change(player)
  elseif action == "clear" then
    if not event.control then
      notify(player, {"hsl.clear-confirm"})
      refresh(player)
      return
    end
    get_player_list(player).entries = {}
    after_list_change(player)
  end
end)

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.hsl_action == "show_intermediates") then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  pdata(player.index).show_intermediates = element.state
  refresh(player)
end)

script.on_event(defines.events.on_gui_location_changed, function(event)
  local element = event.element
  if element and element.valid and element.name == WINDOW then
    pdata(event.player_index).location = element.location
  end
end)

-- Auto-remove: queuing a craft consumes the materials, so the entry leaves the list then.
on("on_pre_player_crafted_item", function(event)
  local player = game.get_player(event.player_index)
  if not (player and event.recipe and event.recipe.valid) then return end
  if not user_setting(player, "hsl-auto-remove", true) then return end
  local entries = get_entries(player)
  local _, entry = find_entry(entries, event.recipe.name)
  if not entry then return end
  local candidate = get_index(player).by_recipe[entry.recipe]
  candidate = candidate and candidate[entry.item]
  local yield = candidate and candidate.yield or 1
  local before = entry.count
  local removed = math.min(before, math.floor((event.queued_count or 0) * yield + EPS))
  if removed <= 0 then return end
  change_entry_count(entries, entry.recipe, -removed)
  local d = pdata(player.index)
  d.tracked[entry.recipe] = {item = entry.item, count = ((d.tracked[entry.recipe] or EMPTY).count or 0) + removed, yield = yield}
  mark_key_dirty(list_key(player))
end)

-- Cancelling a craft that was taken from the list puts it back.
on("on_player_cancelled_crafting", function(event)
  local player = game.get_player(event.player_index)
  if not (player and event.recipe and event.recipe.valid) then return end
  local d = pdata(player.index)
  local tracked = d.tracked[event.recipe.name]
  if not tracked or tracked.count <= 0 then return end
  local restore = math.min(tracked.count, math.floor((event.cancel_count or 0) * (tracked.yield or 1) + EPS))
  if restore <= 0 then return end
  tracked.count = tracked.count - restore
  if tracked.count <= 0 then d.tracked[event.recipe.name] = nil end
  add_to_entries(get_entries(player), tracked.item, event.recipe.name, restore)
  mark_key_dirty(list_key(player))
end)

-- Once a tracked craft finishes it can no longer be cancelled.
on("on_player_crafted_item", function(event)
  local d = pdata(event.player_index)
  if not (event.recipe and event.recipe.valid) then return end
  local tracked = d.tracked[event.recipe.name]
  if not tracked then return end
  tracked.count = tracked.count - (tracked.yield or 1)
  if tracked.count <= EPS then d.tracked[event.recipe.name] = nil end
end)

local function dirty_player(event)
  local player = game.get_player(event.player_index)
  if player then mark_dirty(player) end
end

on("on_player_main_inventory_changed", dirty_player)
on("on_player_cursor_stack_changed", dirty_player)
on("on_player_controller_changed", dirty_player)
on("on_player_respawned", dirty_player)

on("on_research_finished", function(event) mark_force_dirty(event.research and event.research.force) end)
on("on_research_reversed", function(event) mark_force_dirty(event.research and event.research.force) end)
on("on_technology_effects_reset", function(event) mark_force_dirty(event.force) end)
on("on_force_reset", function(event) mark_force_dirty(event.force) end)

on("on_forces_merged", function(event)
  init_storage()
  local source = storage.lists["force-" .. tostring(event.source_index)]
  if not source then return end
  storage.lists["force-" .. tostring(event.source_index)] = nil
  if not (event.destination and event.destination.valid) then return end
  merge_list_into(source, get_list("force-" .. event.destination.index))
  mark_force_dirty(event.destination)
end)

on("on_player_changed_force", dirty_player)

on("on_player_created", function(event)
  local player = game.get_player(event.player_index)
  if player then update_top_button(player) end
end)

on("on_player_joined_game", function(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  update_top_button(player)
  mark_dirty(player)
end)

on("on_player_removed", function(event)
  init_storage()
  storage.players[event.player_index] = nil
  storage.lists["player-" .. event.player_index] = nil
end)

on("on_runtime_mod_setting_changed", function(event)
  if event.setting == "hsl-show-button" and event.player_index then
    local player = game.get_player(event.player_index)
    if player then update_top_button(player) end
  elseif event.setting == "hsl-share-list" then
    sync_list_mode()
  end
end)

-- Throttled refresh: inventory changes can fire many times per second while mining.
-- Also removes expired status messages from the window.
script.on_nth_tick(REFRESH_INTERVAL, function(event)
  if not storage.players then return end
  for player_index, d in pairs(storage.players) do
    if d.message and event.tick - d.message.tick > MESSAGE_TICKS then
      d.message = nil
      d.dirty = true
    end
    if d.dirty and d.visible then
      local player = game.get_player(player_index)
      if player and player.connected then refresh(player) end
    end
  end
end)

--------------------------------------------------------------------------------------------
-- Tests
--------------------------------------------------------------------------------------------
-- Only when the FactorioTest mod is active (https://github.com/GlassBricks/FactorioTest).
-- Normal games never get here. The test files under tests/ reach the file-level locals above
-- through the HSL_TEST global, which exists only in test runs.

if script.active_mods["factorio-test"] then
  HSL_TEST = {
    -- prototype helpers / indexes
    make_candidates = make_candidates,
    product_amount = product_amount,
    recipe_categories = recipe_categories,
    first_placeable_item = first_placeable_item,
    get_index = get_index,
    get_index_for_prototype = get_index_for_prototype,
    get_machine_index = get_machine_index,
    find_recipe_for_item = find_recipe_for_item,
    check_recipe = check_recipe,
    recipe_usable = recipe_usable,
    BYPRODUCT_PRIORITY = BYPRODUCT_PRIORITY,
    -- unfolding
    make_view_ctx = make_view_ctx,
    unfold_options = unfold_options,
    unfold_candidate = unfold_candidate,
    pick_machine = pick_machine,
    tree_children = tree_children,
    handle_unfold_click = handle_unfold_click,
    -- calculation
    compute_plan = compute_plan,
    ceil_crafts = ceil_crafts,
    format_amount = format_amount,
    make_inventory_counter = make_inventory_counter,
    -- hover resolution
    target_from_prototype_data = target_from_prototype_data,
    target_from_sprite_path = target_from_sprite_path,
    target_from_entity = target_from_entity,
    target_from_world_position = target_from_world_position,
    resolve_target = resolve_target,
    machine_candidate_for = machine_candidate_for,
    -- list manipulation / storage
    entry_id = entry_id,
    find_entry = find_entry,
    add_to_entries = add_to_entries,
    change_entry_count = change_entry_count,
    pin_target = pin_target,
    toggle_entry_mode = toggle_entry_mode,
    classify_entry = classify_entry,
    pdata = pdata,
    list_key = list_key,
    get_list = get_list,
    get_player_list = get_player_list,
    get_entries = get_entries,
    merge_list_into = merge_list_into,
    prune_lists = prune_lists,
    sync_list_mode = sync_list_mode,
    migrate_old_storage = migrate_old_storage,
    -- GUI / crafting
    WINDOW = WINDOW,
    refresh = refresh,
    show_window = show_window,
    hide_window = hide_window,
    get_window = get_window,
    craft_entry = craft_entry,
    craft_all = craft_all,
  }

  local files = {
    "tests/candidates",
    "tests/lists",
    "tests/storage",
    "tests/smoke",
  }
  if script.active_mods["pycoalprocessing"] then
    -- Pyanodons rewrites the base recipes, so the vanilla numbers below do not apply.
    files[#files + 1] = "tests/pyanodons"
  else
    files[#files + 1] = "tests/index"
    files[#files + 1] = "tests/hover"
    files[#files + 1] = "tests/plan"
    files[#files + 1] = "tests/unfold"
  end
  -- Needs a connected player; skips itself in headless runs.
  files[#files + 1] = "tests/player"

  require("__factorio-test__/init")(files, {})
end
