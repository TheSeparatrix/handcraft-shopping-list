-- Optional logistic requests: the mod keeps its own section on the character's requester point
-- in line with the Collect list (vanilla numbers: 1 iron gear wheel = 2 iron plates).

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

H.isolate()

local function setup(enabled)
  local force = H.force()
  local previous = force.character_logistic_requests
  force.character_logistic_requests = true
  after_test(function() force.character_logistic_requests = previous end)
  local player = H.mock_player(H.character())
  api.pdata(player.index).request_logistics = enabled
  after_test(function() api.remove_requests(player) end)
  return player
end

local function requests(player)
  local section = api.find_request_section(player)
  if not section then return nil end
  local map = {}
  for _, filter in pairs(section.filters) do
    if filter.value then map[filter.value.name] = filter.min end
  end
  return map
end

local function plan(player, list)
  return api.compute_plan(player, H.entries(list))
end

describe("logistic requests", function()
  test("request the Collect list with min = need", function()
    local player = setup(true)
    H.give(player.character, {["iron-plate"] = 1})
    api.sync_requests(player, plan(player, {{"iron-gear-wheel", 3}, {"copper-plate", 5, collect = true}}))
    H.eq(requests(player), {["iron-plate"] = 6, ["copper-plate"] = 5})
  end)

  test("follow list changes and empty out with the list", function()
    local player = setup(true)
    api.sync_requests(player, plan(player, {{"iron-gear-wheel", 1}}))
    api.sync_requests(player, plan(player, {{"iron-gear-wheel", 2}}))
    H.eq(requests(player), {["iron-plate"] = 4})
    api.sync_requests(player, nil)
    H.eq(requests(player), {}, "section kept but empty")
  end)

  test("nothing happens while the toggle is off", function()
    local player = setup(false)
    api.sync_requests(player, plan(player, {{"iron-gear-wheel", 1}}))
    H.eq(requests(player), nil)
  end)

  test("removing the requests leaves other sections alone", function()
    local player = setup(true)
    local point = player.character.get_requester_point()
    local own = point.add_section()
    own.set_slot(1, {value = {type = "item", name = "wood", quality = "normal", comparator = "="}, min = 7})
    api.sync_requests(player, plan(player, {{"iron-gear-wheel", 1}}))
    H.truthy(api.find_request_section(player), "mod section created")

    api.remove_requests(player)

    H.eq(requests(player), nil, "mod section gone")
    H.falsy(player.force.get_logistic_group("Shopping list - hsl-mock"), "group deleted")
    H.truthy(own.valid, "player's own section still there")
    H.eq(own.get_slot(1).min, 7)
  end)
end)
