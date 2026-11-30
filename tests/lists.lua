-- List entries: ids, adding, merging counts, removing at zero.

local H = require("__handcraft-shopping-list__/tests/helpers")
local api = H.api

describe("entry ids", function()
  test("hand entries use the recipe, collect entries '@item'", function()
    H.eq(api.entry_id{item = "x", recipe = "r", count = 1}, "r")
    H.eq(api.entry_id{item = "x", count = 1}, "@x")
  end)
end)

describe("add_to_entries", function()
  test("adds new entries and merges counts of the same id", function()
    local entries = {}
    api.add_to_entries(entries, "gear", "gear", 2)
    api.add_to_entries(entries, "gear", "gear", 3)
    api.add_to_entries(entries, "gear", nil, 1) -- collect entry: separate id
    H.eq(#entries, 2, "entry count")
    H.eq(entries[1].count, 5, "merged count")
    H.eq(entries[2], {item = "gear", count = 1}, "collect entry")
  end)
end)

describe("change_entry_count", function()
  test("changes the count and returns it", function()
    local entries = {{item = "x", recipe = "x", count = 5}}
    H.eq(api.change_entry_count(entries, "x", -2), 3)
    H.eq(entries[1].count, 3)
  end)
  test("removes the entry at zero or below", function()
    local entries = {{item = "x", recipe = "x", count = 2}, {item = "y", count = 1}}
    H.eq(api.change_entry_count(entries, "x", -5), 0)
    H.eq(#entries, 1)
    H.eq(entries[1].item, "y")
  end)
  test("unknown id returns nil and changes nothing", function()
    local entries = {{item = "x", recipe = "x", count = 2}}
    H.eq(api.change_entry_count(entries, "nope", 1), nil)
    H.eq(entries[1].count, 2)
  end)
end)
