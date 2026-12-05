-- Shopping lists: the entries players pin, plus the per-list view state (unfolded items and
-- right-click recipe choices). Owns storage.lists; nothing else writes to it.
--
-- storage.lists[key] = {
--   entries = {{item = string, recipe = string|nil, count = int}, ...},
--       recipe set   -> its inputs are collected (hand-crafted, or made in a machine)
--       recipe nil   -> collect entry: the item itself is fetched
--   unfolded = {[item] = true},          -- items whose recipe inputs are folded out (view only)
--   recipe_choice = {[item] = recipe},   -- recipe picked with right-click for unfolding
--   version = int,                       -- bumped by every change (the GUI re-renders on change)
--   distributed = true|nil,              -- see sync_mode
-- }
-- key is "player-<index>" (personal list, default) or "force-<index>" (shared list, when the
-- map setting hsl-share-list is on).
--
-- Read `list.entries`, `list.unfolded` and `list.recipe_choice` freely, but change them only
-- through this module, so `version` stays right.

local catalog = require("scripts.catalog")

local lists = {}

local EMPTY = {}

local function all()
  storage.lists = storage.lists or {}
  return storage.lists
end

local function changed(list)
  list.version = (list.version or 0) + 1
end

function lists.shared()
  local setting = settings.global["hsl-share-list"]
  return setting ~= nil and setting.value == true
end

function lists.key(player)
  if lists.shared() then return "force-" .. player.force.index end
  return "player-" .. player.index
end

function lists.get(key)
  local stored = all()
  local list = stored[key]
  if not list then
    list = {}
    stored[key] = list
  end
  list.entries = list.entries or {}
  list.unfolded = list.unfolded or {}
  list.recipe_choice = list.recipe_choice or {}
  return list
end

-- The list the player currently works on (personal or shared).
function lists.of(player)
  return lists.get(lists.key(player))
end

--------------------------------------------------------------------------------------------
-- Entries
--------------------------------------------------------------------------------------------
-- An entry id is unique within a list: the recipe name, or "@<item>" for a collect entry. GUI
-- elements carry it in their tags.

local function id_of(item_name, recipe_name)
  return recipe_name or ("@" .. item_name)
end

function lists.entry_id(entry)
  return id_of(entry.item, entry.recipe)
end

local function find(entries, id)
  for i, entry in ipairs(entries) do
    if lists.entry_id(entry) == id then return i, entry end
  end
  return nil
end

function lists.find(list, id)
  local _, entry = find(list.entries, id)
  return entry
end

-- The entry for (item, recipe) (recipe nil = collect entry), else any entry for the item.
function lists.find_item(list, item_name, recipe_name)
  local entry = lists.find(list, id_of(item_name, recipe_name))
  if entry then return entry end
  for _, other in ipairs(list.entries) do
    if other.item == item_name then return other end
  end
  return nil
end

local function add(entries, item_name, recipe_name, count)
  local _, entry = find(entries, id_of(item_name, recipe_name))
  if entry then
    entry.count = entry.count + count
  else
    entry = {item = item_name, recipe = recipe_name, count = count}
    entries[#entries + 1] = entry
  end
  return entry
end

-- Adds `count` to the (item, recipe) entry, creating it at the end. recipe nil = collect entry.
function lists.add(list, item_name, recipe_name, count)
  local entry = add(list.entries, item_name, recipe_name, count)
  changed(list)
  return entry
end

-- Changes an entry's count and removes it at zero. Returns the new count (0 if removed), or
-- nil if there is no such entry.
function lists.change_count(list, id, delta)
  local i, entry = find(list.entries, id)
  if not entry then return nil end
  changed(list)
  entry.count = entry.count + delta
  if entry.count <= 0 then
    table.remove(list.entries, i)
    return 0
  end
  return entry.count
end

function lists.remove(list, id)
  local i = find(list.entries, id)
  if not i then return false end
  table.remove(list.entries, i)
  changed(list)
  return true
end

function lists.clear(list)
  list.entries = {}
  changed(list)
end

-- Gives an entry another recipe (nil = collect entry), keeping its count and its place. If an
-- entry with the new id exists already, the counts are merged into that one.
function lists.set_recipe(list, id, recipe_name)
  local i, entry = find(list.entries, id)
  if not entry then return false end
  local _, existing = find(list.entries, id_of(entry.item, recipe_name))
  if existing and existing ~= entry then
    existing.count = existing.count + entry.count
    table.remove(list.entries, i)
  else
    entry.recipe = recipe_name
  end
  changed(list)
  return true
end

--------------------------------------------------------------------------------------------
-- View state
--------------------------------------------------------------------------------------------

function lists.set_unfolded(list, item_name, unfolded)
  list.unfolded[item_name] = unfolded or nil
  changed(list)
end

function lists.choose_recipe(list, item_name, recipe_name)
  list.recipe_choice[item_name] = recipe_name
  changed(list)
end

--------------------------------------------------------------------------------------------
-- Maintenance
--------------------------------------------------------------------------------------------

-- Copies entries and view state from one list into another (merging counts). The target keeps
-- its own recipe choices.
function lists.merge(source, target)
  for _, entry in ipairs(source.entries or EMPTY) do
    add(target.entries, entry.item, entry.recipe, entry.count)
  end
  for item_name in pairs(source.unfolded or EMPTY) do target.unfolded[item_name] = true end
  for item_name, recipe_name in pairs(source.recipe_choice or EMPTY) do
    target.recipe_choice[item_name] = target.recipe_choice[item_name] or recipe_name
  end
  changed(target)
end

-- After a mod change: drops entries and view state whose prototypes vanished, gives entries
-- whose recipe vanished a replacement (or turns them into collect entries), merges duplicates.
function lists.prune()
  for key in pairs(all()) do
    local list = lists.get(key)
    local kept = {}
    for _, entry in ipairs(list.entries) do
      if type(entry.item) == "string" and prototypes.item[entry.item] and (tonumber(entry.count) or 0) > 0 then
        local recipe = entry.recipe
        if recipe and not prototypes.recipe[recipe] then recipe = catalog.default_recipe(entry.item) end
        add(kept, entry.item, recipe, entry.count)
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
    changed(list)
  end
end

-- Keeps the lists in line with the hsl-share-list setting. Nothing is ever deleted: the shared
-- list stays stored (dormant) in personal mode and the personal lists stay in shared mode.
--   personal mode: a shared list that has not been handed out yet is copied ONCE to every member
--                  whose own list is empty (each player then removes what isn't theirs). The
--                  "distributed" flag stops it from coming back after a player empties their list.
--   shared mode:   an empty shared list starts as the union of the members' personal lists; the
--                  flag is reset so later changes are handed out again when sharing is switched off.
-- Callers must re-render every player: their list may have changed to another one.
function lists.sync_mode()
  local stored = all()
  local shared = lists.shared()
  for _, force in pairs(game.forces) do
    local force_key = "force-" .. force.index
    if shared then
      local list = lists.get(force_key)
      list.distributed = nil
      if #list.entries == 0 then
        for _, player in pairs(force.players) do
          local own = stored["player-" .. player.index]
          if own then lists.merge(own, list) end
        end
      end
    else
      local list = stored[force_key]
      if list and not list.distributed and #(list.entries or EMPTY) > 0 then
        for _, player in pairs(force.players) do
          local own = lists.get("player-" .. player.index)
          if #own.entries == 0 then lists.merge(list, own) end
        end
        list.distributed = true
      end
    end
  end
end

-- Two forces merged: the source force's shared list moves into the destination's.
function lists.forces_merged(source_index, destination_index)
  local stored = all()
  local source = stored["force-" .. tostring(source_index)]
  if not source then return end
  stored["force-" .. tostring(source_index)] = nil
  if destination_index then lists.merge(source, lists.get("force-" .. destination_index)) end
end

function lists.player_removed(player_index)
  all()["player-" .. player_index] = nil
end

return lists
