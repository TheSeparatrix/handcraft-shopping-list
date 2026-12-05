-- Shared helpers for the FactorioTest suite. Only plain Lua `assert` is used (no luassert), so
-- the tests run with FactorioTest's default config.
--
-- Most tests use a *mock player*: a plain table with the fields the mod reads, a test force
-- with every recipe enabled, and a real character entity for the inventory. This works in the
-- headless CLI run, where no player is connected. Tests that need a real, connected player
-- (GUI, crafting) live in tests/player.lua.

local H = {}

H.api = HSL_TEST
H.catalog = HSL_TEST.catalog
H.lists = HSL_TEST.lists
H.MOCK_INDEX = 65000
H.TEST_FORCE = "hsl-test"

local function deep_copy(value)
  if type(value) ~= "table" then return value end
  local copy = {}
  for k, v in pairs(value) do copy[k] = deep_copy(v) end
  return copy
end
H.deep_copy = deep_copy

-- Structural equality for tables of plain values.
local function same(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end
H.same = same

local function show(value)
  return serpent and serpent.line(value, {comment = false, sortkeys = true}) or tostring(value)
end
H.show = show

function H.eq(actual, expected, what)
  if not same(actual, expected) then
    error((what or "value") .. ": expected " .. show(expected) .. ", got " .. show(actual), 2)
  end
end

function H.truthy(value, what)
  if not value then error((what or "value") .. " should be truthy, got " .. show(value), 2) end
end

function H.falsy(value, what)
  if value then error((what or "value") .. " should be falsy, got " .. show(value), 2) end
end

-- Rows of a plan section ({name = ...}) as a name -> row map.
function H.by_name(rows)
  local map = {}
  for _, row in ipairs(rows) do map[row.name] = row end
  return map
end

--------------------------------------------------------------------------------------------
-- World
--------------------------------------------------------------------------------------------

function H.surface()
  return game.surfaces[1]
end

-- A force with every recipe unlocked, so results do not depend on research. Recipes are only
-- enabled when the force is created: tests that disable a recipe must re-enable it themselves,
-- and calling H.force() in between (e.g. via H.mock_player) must not undo their change.
function H.force()
  local force = game.forces[H.TEST_FORCE]
  if not force then
    force = game.create_force(H.TEST_FORCE)
    force.enable_all_recipes()
  end
  return force
end

local created = {}

local function free_position(name, near)
  local surface = H.surface()
  surface.request_to_generate_chunks(near, 2)
  surface.force_generate_chunk_requests()
  return surface.find_non_colliding_position(name, near, 64, 0.5) or near
end

-- Creates an entity that is destroyed again by H.cleanup().
function H.create_entity(spec)
  spec.position = free_position(spec.inner_name or spec.name, spec.position or {x = 0, y = 0})
  spec.force = spec.force or H.force()
  local entity = H.surface().create_entity(spec)
  assert(entity, "could not create " .. spec.name)
  created[#created + 1] = entity
  return entity
end

function H.character()
  return H.create_entity{name = "character", position = {x = 20, y = 20}}
end

--------------------------------------------------------------------------------------------
-- Mock player
--------------------------------------------------------------------------------------------

-- A table that stands in for a LuaPlayer. `character` may be nil (god/editor mode).
function H.mock_player(character)
  return {
    valid = true,
    index = H.MOCK_INDEX,
    name = "hsl-mock",
    connected = false,
    force = H.force(),
    surface = H.surface(),
    character = character,
    cursor_stack = nil,
    cursor_ghost = nil,
    permission_group = nil,
    display_scale = 1,
    gui = {screen = {}, left = {}},
    -- Without a character a real LuaPlayer still has these (god/spectator controller); a
    -- spectator has no inventory at all.
    get_main_inventory = function() return nil end,
    get_craftable_count = function() return 0 end,
    create_local_flying_text = function() end,
    play_sound = function() end,
  }
end

function H.give(control, items)
  local inventory = control.get_main_inventory()
  for name, count in pairs(items) do
    inventory.insert{name = name, count = count}
  end
end

-- Entries for compute_plan: {{"assembling-machine-1", 2}, {"iron-plate", 10, collect = true}}
-- The recipe of a hand entry defaults to the item name.
function H.entries(list)
  local entries = {}
  for _, spec in ipairs(list) do
    entries[#entries + 1] = {
      item = spec[1],
      recipe = (not spec.collect) and (spec.recipe or spec[1]) or nil,
      count = spec[2] or 1,
    }
  end
  return entries
end

--------------------------------------------------------------------------------------------
-- Storage snapshot (tests must not leave anything behind in the save)
--------------------------------------------------------------------------------------------

local snapshot

function H.save_state()
  snapshot = {
    lists = deep_copy(storage.lists),
    players = deep_copy(storage.players),
    hsl = deep_copy(storage.hsl),
    share = settings.global["hsl-share-list"].value,
  }
end

function H.restore_state()
  for _, entity in ipairs(created) do
    if entity.valid then entity.destroy() end
  end
  created = {}
  if not snapshot then return end
  if settings.global["hsl-share-list"].value ~= snapshot.share then
    settings.global["hsl-share-list"] = {value = snapshot.share}
  end
  storage.lists = snapshot.lists
  storage.players = snapshot.players
  storage.hsl = snapshot.hsl
  snapshot = nil
end

-- Call at the top of a test file.
function H.isolate()
  before_each(H.save_state)
  after_each(H.restore_state)
end

return H
