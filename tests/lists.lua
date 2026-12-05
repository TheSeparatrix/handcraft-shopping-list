-- List entries: ids, adding, merging counts, removing at zero, changing the recipe.

local H = require("__handcraft-shopping-list__/tests/helpers")
local lists = H.lists

local function list(entries)
  return {entries = entries or {}, unfolded = {}, recipe_choice = {}}
end

describe("entry ids", function()
  test("recipe entries use the recipe, collect entries '@item'", function()
    H.eq(lists.entry_id{item = "x", recipe = "r", count = 1}, "r")
    H.eq(lists.entry_id{item = "x", count = 1}, "@x")
  end)
end)

describe("add", function()
  test("adds new entries and merges counts of the same id", function()
    local l = list()
    lists.add(l, "gear", "gear", 2)
    lists.add(l, "gear", "gear", 3)
    lists.add(l, "gear", nil, 1) -- collect entry: separate id
    H.eq(#l.entries, 2, "entry count")
    H.eq(l.entries[1].count, 5, "merged count")
    H.eq(l.entries[2], {item = "gear", count = 1}, "collect entry")
  end)
end)

describe("change_count", function()
  test("changes the count and returns it", function()
    local l = list{{item = "x", recipe = "x", count = 5}}
    H.eq(lists.change_count(l, "x", -2), 3)
    H.eq(l.entries[1].count, 3)
  end)
  test("removes the entry at zero or below", function()
    local l = list{{item = "x", recipe = "x", count = 2}, {item = "y", count = 1}}
    H.eq(lists.change_count(l, "x", -5), 0)
    H.eq(#l.entries, 1)
    H.eq(l.entries[1].item, "y")
  end)
  test("unknown id returns nil and changes nothing", function()
    local l = list{{item = "x", recipe = "x", count = 2}}
    H.eq(lists.change_count(l, "nope", 1), nil)
    H.eq(l.entries[1].count, 2)
  end)
end)

describe("find_item", function()
  test("prefers the exact entry, else any entry for the item", function()
    local l = list{{item = "x", recipe = "a", count = 1}, {item = "x", recipe = "b", count = 2}}
    H.eq(lists.find_item(l, "x", "b").recipe, "b")
    H.eq(lists.find_item(l, "x", nil).recipe, "a")
    H.eq(lists.find_item(l, "y", nil), nil)
  end)
end)

describe("set_recipe", function()
  test("keeps count and place", function()
    local l = list{{item = "a", count = 1}, {item = "x", recipe = "r", count = 4}, {item = "b", count = 1}}
    H.truthy(lists.set_recipe(l, "r", nil))
    H.eq(l.entries[2], {item = "x", count = 4})
  end)
  test("merges into an existing entry with the new id", function()
    local l = list{{item = "x", recipe = "r", count = 4}, {item = "x", count = 3}}
    H.truthy(lists.set_recipe(l, "r", nil))
    H.eq(l.entries, {{item = "x", count = 7}})
  end)
end)

describe("version", function()
  test("every change bumps it, so the window re-renders", function()
    local l = list()
    local function bumps(what, fn)
      local before = l.version or 0
      fn()
      H.truthy((l.version or 0) > before, what)
    end
    bumps("add", function() lists.add(l, "x", "x", 1) end)
    bumps("change_count", function() lists.change_count(l, "x", 1) end)
    bumps("set_recipe", function() lists.set_recipe(l, "x", nil) end)
    bumps("remove", function() lists.remove(l, "@x") end)
    bumps("set_unfolded", function() lists.set_unfolded(l, "x", true) end)
    bumps("choose_recipe", function() lists.choose_recipe(l, "x", "r") end)
    bumps("clear", function() lists.clear(l) end)
  end)
end)
