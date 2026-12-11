# Contributing to Handcraft Shopping List


This document is for whoever works on the mod next. The player-facing description is in [README.md](README.md). The Factorio Lua API reference is at
<https://lua-api.factorio.com/latest/>. The mod targets **Factorio 2.1** and was tested on
**2.1.24/2.1.25**, both with the base game and with the Pyanodons modpack (pymodpack 3.1.0, with
pyalienlife 3.1.9 and pycoalprocessing 3.1.9). The 0.7.1 Mod Portal release was also tested
by hand on Windows with Space Age, including a character on a space platform.

Useful API pages:

* [Data lifecycle](https://lua-api.factorio.com/latest/auxiliary/data-lifecycle.html) and
  [storage](https://lua-api.factorio.com/latest/auxiliary/storage.html): what persists and what desyncs
* [Events](https://lua-api.factorio.com/latest/events.html), including `CustomInputEvent`
  (`selected_prototype`, `element`, `cursor_position`, `in_gui`)
* [LuaRecipePrototype](https://lua-api.factorio.com/latest/classes/LuaRecipePrototype.html):
  `categories`, `allow_as_intermediate`, `allow_intermediates`, `allow_decomposition`,
  `hidden_from_player_crafting`, `main_product`
* [LuaEntityPrototype](https://lua-api.factorio.com/latest/classes/LuaEntityPrototype.html):
  `crafting_categories`, `energy_usage`, `fixed_recipe`, `items_to_place_this`
* [LuaControl](https://lua-api.factorio.com/latest/classes/LuaControl.html): `get_craftable_count`,
  `begin_crafting`, `crafting_queue`
* [LuaSurface.find_entities_filtered](https://lua-api.factorio.com/latest/classes/LuaSurface.html)
  (map-view fallback)
* [LuaGuiElement](https://lua-api.factorio.com/latest/classes/LuaGuiElement.html) and
  [LuaStyle](https://lua-api.factorio.com/latest/classes/LuaStyle.html)
* [CustomInputPrototype](https://lua-api.factorio.com/latest/prototypes/CustomInputPrototype.html)
  and [SelectedPrototypeData](https://lua-api.factorio.com/latest/concepts/SelectedPrototypeData.html)

### Files

| File | Stage | Purpose |
| --- | --- | --- |
| `info.json` | – | Mod metadata. `version` must match the zip/folder name suffix. |
| `settings.lua` | settings | The three mod settings (`hsl-share-list`, `hsl-auto-remove`, `hsl-show-button`). `hsl-share-list` replaced `hsl-shared-list` (default on) in 0.7.1, so old saves fall back to personal lists. |
| `data.lua` | data | Four `custom-input` hotkeys. The pin inputs set `include_selected_prototype = true`. |
| `control.lua` | runtime | Calculation, hover resolution, pinning, GUI, events. |
| `scripts/catalog.lua` | runtime | Recipe catalog: candidates, machines, hand-craftability, and **every rule for which recipe makes an item**. |
| `scripts/lists.lua` | runtime | The shopping lists (`storage.lists`): entries, entry ids, view state, merge/prune/share sync. |
| `locale/en`, `locale/de` | – | All UI text. `[hsl]` holds the GUI strings, plus `[controls]` and `[mod-setting-*]`. |
| `thumbnail.png` | – | 144×144 PNG shown on the Mod Portal and in the in-game mod browser. |
| `changelog.txt` | – | Factorio changelog format (a line of exactly 99 dashes before each version). |
| `tests/`, `factorio-test.json`, `package.json` | – | Test suite and dev tooling (see Tests). Not part of the release zip. |

`control.lua` is split into sections marked by comment banners, in this order: Player state →
Calculation → Helpers → Resolving what is under the cursor → Pinning and the mode toggle → GUI →
Crafting → Migration/maintenance → Events → Tests.

Where to look:

* "Why did it pick *that* recipe?" → `scripts/catalog.lua`, section *Recipe selection*. Nothing
  else decides which recipe makes an item.
* "How is a list stored / changed?" → `scripts/lists.lua`. Nothing else writes `storage.lists`.

### Persistent state (`storage`)

```lua
storage.lists[key] = {
  entries = {
    {item = "assembling-machine-2", recipe = "assembling-machine-2", count = 3}, -- hand-craft entry
    {item = "cdna", count = 2},                                                -- collect entry (recipe = nil)
  },
  unfolded = { ["cdna"] = true, ... },               -- items whose inputs are folded out (view only)
  recipe_choice = { ["electronic-circuit"] = "...", ... },  -- right-click recipe choice for unfolding
  version = int,                                     -- bumped by every change (see Refresh model)
}
--   key = "player-<player_index>" by default
--         "force-<force_index>"   if hsl-share-list is on    -> see lists.key(player)
--   lists.sync_mode() (on_configuration_changed and when the setting changes) converts between
--   the two without deleting anything: in personal mode a force list is copied ONCE to members
--   with an empty list (list.distributed = true afterwards); in shared mode an empty force list
--   starts as the union of the members' lists (and distributed is reset).
storage.players[player_index] = {
  visible = bool,              -- window shown?
  dirty = bool,                -- needs re-render (handled by the throttled on_nth_tick)
  list_version = int,          -- version of the list the window last showed
  location = GuiLocation,      -- window position, kept across rebuilds
  show_intermediates = bool,
  open = { [entry_id] = true },          -- hand entries whose component fold-out is open
  message = {text, tick, error},         -- status line shown at the top of the window
  tracked = { [recipe] = {item, count, yield} },  -- crafts auto-removed from the list, for cancel-restore
}
```

* Only `scripts/lists.lua` changes `storage.lists`. Other code reads `list.entries`,
  `list.unfolded` and `list.recipe_choice` and calls `lists.add`, `lists.change_count`,
  `lists.set_recipe`, `lists.set_unfolded`, ... so `version` stays right.
* An entry's id (`lists.entry_id`) is its recipe name for recipe entries and `"@" .. item` for
  collect entries. The GUI buttons carry this id in `tags.id`. Only `lists.lua` builds ids.
* Recipe entries store the **recipe** as well as the item, because the same item can have several
  recipes. If you pin a recipe in the crafting menu, exactly that recipe is used.
* Collect entries are created when nothing makes the hovered item (ores, wood, ...), or with the
  mode button.

### Recipe catalog (`scripts/catalog.lua`)

`make_candidates()` creates one *candidate* per (recipe, item product) with:

* `yield`: expected amount, i.e. the average of `amount_min`/`amount_max`, times
  `independent_probability`, plus `extra_count_fraction`, minus any of the same item consumed
  as an ingredient
* the ingredients (excluding the item itself), each with its `type`, so fluids are included
* the flags `allow_as_intermediate`, `allow_intermediates` and `allow_decomposition`, plus the
  recipe `categories`
* `priority`: 0 = recipe has the item's name, 1 = the item is `main_product`,
  2 = single-product recipe, 3 = byproduct (`BYPRODUCT_PRIORITY`)

Candidates are sorted by priority, then recipe `order`, then name. They are shared, read-only
tables.

Two caches, both built lazily (the recipe table takes about 120 ms with Pyanodons, 6000+ recipes):

* **Recipes** (one, global): candidates for every recipe (`catalog.candidate(recipe, item)`),
  the non-hidden ones per item for unfolding (`catalog.options(item)`), and the buildable
  crafting machines per category: non-hidden entities with `crafting_categories`, a non-nil
  `energy_usage` (this excludes the character) and a placing item. Machines with `fixed_recipe`
  only count for that recipe.
* **Hand-craft recipes**, per character prototype: the recipes the character can hand-craft
  (`catalog.hand_craftable(player, recipe)`):
  * at least one of `recipe.categories` (2.1 API; falls back to 2.0's `category`) is in the
    character prototype's `crafting_categories`
  * not `hidden_from_player_crafting`
  * only item ingredients and item products (recipes with fluids can't be hand-crafted)

  Pyanodons lets you play as Ulric, a different character prototype. If there's no character
  (god or editor mode), the `character` prototype is used.

Both caches are **file-level locals** that depend **only on prototypes**, which can't change while
a game runs, so every peer and every reload builds identical ones. Anything force-specific
(`LuaRecipe.enabled` and `.hidden`) is checked live through `catalog.usable()`. **Don't put force
or player state into these caches**, or peers can desync.

`catalog.machine_for(player, candidate, cache)` returns `"hand"` if the recipe is
hand-craftable. Otherwise it returns the first machine whose own item you can already craft, else
the first by entity `order`, plus how many other machines could make it.

### Recipe selection

The end of `scripts/catalog.lua` is the only place that decides which recipe makes an item.
Byproduct candidates (priority 3) are never picked automatically. This keeps out Pyanodons'
recycling and "-with-dirt" recipes, which otherwise turn titanium plates or sand into enormous
trees. Only `unfold_recipe` may show one, as a last resort.

| Function | Used for | Picks |
| --- | --- | --- |
| `hand_recipe(player, item, for_intermediate)` | the planner, pinning | best usable hand recipe, or nil and a reason (`machine`, `no-recipe`, `byproduct`, `locked`). For intermediates it skips `allow_decomposition = false` (Py's `sand-brick`, so stone bricks are listed instead of sand and rich clay). |
| `check_hand_recipe(player, recipe, item)` | entry status, crafting | that recipe if it can be hand-crafted now, else nil and `removed`, `machine` or `locked` |
| `unfold_recipe(player, item, choice)` | unfold buttons and trees | the right-click `choice`; else the hand recipe the planner uses; else the first unlocked main recipe; else the first main recipe; else anything |
| `inputs_recipe(player, item, choice)` | mode toggle "collect its inputs" | `unfold_recipe`, unless that is a byproduct recipe |
| `pin_recipe(player, item, hovered, choice)` | pinning | a hovered recipe that makes the item; else the hand recipe; else `inputs_recipe`; else nil (collect the item) |
| `default_recipe(item)` | vanished recipes (`lists.prune`), 0.5.x migration | the default character's best hand recipe, else the best main machine recipe, else nil |

Pinning deliberately uses the recipe the unfold button shows (including a right-click choice):
"if I see a thing, P adds its inputs". The **Collect totals** never depend on unfold state, only on
the entries.

### Unfolding

Unfolding is **view-only**: `compute_plan` never looks at it.

* `tree_children(candidate, amount)` returns the candidate's direct inputs for whole crafts
  (`ceil(amount / yield)`).
* `render_tree()` draws those rows indented and recurses into rows whose item is in
  `list.unfolded`. A `path` set stops cycles, and `MAX_TREE_DEPTH` (12) caps the depth. The
  amounts in the tree are pure requirements, with no inventory credit.
* A tree is shown under a recipe entry when its arrow is open (`pdata.open`), under a collect entry
  when its item is unfolded, and under Collect rows whose item is unfolded.
* Right-click is detected through `event.button == defines.mouse_button_type.right`. The unfold
  buttons are created with `mouse_button_filter = {"left", "right"}`.

### Calculation (`compute_plan`)

This models what the game does when you hand-craft:

1. **Seeds.** Each hand entry crafts `ceil(count / yield)` times through its own recipe. The
   top-level recipe doesn't need `allow_as_intermediate`. Its ingredients become demand. Each
   collect entry adds demand for its item itself.
2. **Graph.** A depth-first walk (`visit`) picks one recipe per intermediate item, using only
   candidates with `allow_as_intermediate` and `allow_decomposition` that are currently
   unlocked. An edge is treated as *raw* (not crafted) if the parent recipe has
   `allow_intermediates = false`, or if it would close a cycle (the target is on the DFS stack).
   Removing those edges leaves a DAG.
3. **Propagation.** Items are processed in reverse post-order, which is a topological order, so
   all demand for an item is known before it's processed. For each intermediate:
   * take as many as possible from the inventory (`take_available`, shared across the whole
     list), then
   * craft the rest with `ceil(remaining / yield)` crafts, pushing ingredient demand down.

   Items with no usable hand recipe become raw requirements.
4. **Output.**
   * `raws`: `{name, need, have, missing}`, where `have` is what's left after intermediates were
     taken from the inventory.
   * `intermediates`: `{name, needed, from_inventory, crafted, recipe}`.
   * `statuses`: one per entry, with `kind = "hand"` (plus the candidate or the reason it
     failed) or `kind = "collect"`.

   Rows are sorted by item group, subgroup and item `order`, never by translated name, which
   would differ between clients.

Inventory counts come from the character's main inventory, `get_item_count(name)` (normal quality,
the only quality hand-crafting uses), plus the cursor stack.

**Always go through the character** (`physical_control(player)` returns `player.character`,
falling back to the player only without one, e.g. in the editor). In map/remote view the player is
on the *remote* controller, and the player-level `get_main_inventory()`, `get_craftable_count()`,
`begin_crafting()` act on that controller, which has no inventory. 0.7.0 called them on the player,
so in map view every material showed as missing until `on_player_controller_changed` fired on
the way back to the character.

The real game doesn't expose which recipe it would choose for an intermediate. The "Ready to
craft / x/y crafts possible" column uses `player.get_craftable_count(recipe)` as a ground-truth
check (called on the character, see above): if it disagrees with the material list, the recipe
choice differs.

### Hover resolution (`target_under_cursor`)

These are tried in order. Each returns `{item = name}` or `{recipe = name}`.

1. `event.selected_prototype`, matched on **`base_type`** (`"item"`, `"recipe"`, `"entity"`
   via `items_to_place_this`, `"tile"`). Note that `derived_type` is the concrete type, such as
   `"assembling-machine"`.
2. `event.element`, a mod GUI element under the cursor. It checks:
   * a `tags.hsl_item` tag (this mod's own rows and tree rows)
   * the `item/`, `recipe/` and `entity/` sprite paths of sprites and sprite-buttons
   * `choose-elem-button` values
3. `player.selected`, which also handles entity and tile ghosts through `ghost_prototype`.
4. **Map-view fallback** (`target_from_world_position`): if the cursor isn't over a GUI
   (`event.in_gui`), search `player.surface.find_entities_filtered` at `event.cursor_position`
   (then within a 0.75 tile radius). This was the cause of the "P does nothing in map view" bug.
   A real key-press test showed that zoomed out to the map (zoom 0.08), the game passes **no**
   `selected_prototype` and `player.selected` is nil, while `cursor_position` is still correct.
   `player.surface` is the surface being viewed in remote view.
5. `player.cursor_stack`, then `player.cursor_ghost`.

`pin_target()` turns the target into an item (`catalog.recipe_item()` for a hovered recipe) and
adds the recipe `catalog.pin_recipe()` picks, or a collect entry when it picks none. If the target
makes no item at all (for example a fluid-only recipe), it reports `hsl.cannot-not-item`.

### GUI

* The window is a `screen` frame named `hsl_window`. The titlebar has a drag handle and a close
  button, inside it sits a scroll pane (`hsl_inner.hsl_scroll.hsl_body`), and below that the
  footer (`hsl_footer`).
* Hiding sets `visible = false` instead of destroying the window, so it keeps its position. The
  window is only destroyed by `rebuild_gui()` on configuration changes. That also removes the old
  0.5.x `hsl_panel`.
* `refresh()` only clears and refills `hsl_body`, so the scroll position survives. Rows are
  horizontal flows with fixed label widths (not tables), so tree rows can be indented with
  `left_padding`.
* **Click dispatch is tag-based:** each button has `tags.hsl_action` and, where needed,
  `tags.id` (entry id) or `tags.item` (unfold). The actions are `toggle`, `close`, `inc`, `dec`,
  `remove`, `open`, `unfold`, `craft`, `craft_all`, `clear` and `show_intermediates`. One
  `on_gui_click` handler switches on the action. Use tags rather than element names so other
  mods' clicks are ignored and list indices never go stale.
* **Alt+click → Factoriopedia:** before the action dispatch, `on_gui_click` checks `event.alt` and
  opens `player.open_factoriopedia_gui(prototype)` for the first of `tags.hsl_entity` (machine
  buttons), `tags.hsl_recipe` (hand/recipe buttons), `tags.hsl_item` (item buttons and labels) or
  `tags.hsl_fluid` (fluid labels). Returning early means Alt+click on an item button doesn't craft it.
* `notify(player, text, is_error)` shows flying text and stores `pdata.message`. `refresh()`
  draws the message at the top of the window for `MESSAGE_TICKS` (300 ticks), and the nth-tick
  handler clears it afterwards.
* Machine buttons use `entity/<machine>` sprites, the hand uses `utility/hand`, and the fold
  arrows use `utility/expand` and `utility/collapse` (checked with `helpers.is_valid_sprite_path`,
  with text fallbacks). Unfolded buttons are shown with `toggled = true`.
* The top-left toggle button uses core's `mod-gui` lualib.
* `add()` wraps `LuaGuiElement.add` and retries without the style if a style name doesn't exist.
  Every style used exists in 2.1 core: `frame_title`, `draggable_space_header`,
  `frame_action_button`, `inside_shallow_frame_with_padding`, `caption_label`, `slot_button`,
  `tool_button`, `tool_button_red`, `green_button`, `red_button`.
* All text uses localised strings. Hotkeys appear in text as `__CONTROL__<input-name>__`, so the
  player's real binding is shown in their language.

### Refresh model

Changes are batched. `on_nth_tick(10)` re-renders connected players with a visible window when
either:

* `storage.players[i].dirty` is set (inventory, research, force or share-mode changes), or
* their list's `version` differs from the `list_version` their window last showed. Every list
  change bumps `version`, so everyone sharing a list sees changes without anybody marking them.

Actions the player triggers (pin, button clicks, unfolding) also refresh that player right away.

### Events

| Event | Handling |
| --- | --- |
| `on_init` / `on_configuration_changed` | Init storage, migrate 0.5.x data (`storage.hsl`), `lists.prune()` (entries/unfold state whose prototypes vanished), `sync_list_mode()` (shared ↔ personal lists), rebuild every GUI |
| custom inputs `hsl-pin-under-cursor` / `hsl-pin-five` / `hsl-unpin-under-cursor` | `pin_target(player, target, +1 / +5 / −1)` |
| custom input `hsl-toggle-window` | `toggle_window` |
| `on_gui_click`, `on_gui_checked_state_changed`, `on_gui_location_changed` | Tag-based dispatch; remember the window position |
| `on_pre_player_crafted_item` | Auto-remove: subtract `queued_count × yield` from the matching hand entry and remember it in `tracked` |
| `on_player_cancelled_crafting` | Put back up to the tracked amount |
| `on_player_crafted_item` | Reduce `tracked` (finished crafts can't be cancelled any more) |
| inventory, cursor, controller, respawn | Mark dirty |
| `on_research_finished`, `on_research_reversed`, `on_technology_effects_reset`, `on_force_reset` | Mark the force dirty (recipes unlocked or locked) |
| `on_forces_merged` | Merge the force lists, including unfold state |
| `on_player_created`, `on_player_joined_game`, `on_player_changed_force`, `on_player_removed` | Top button, dirty flag, clean up player data |
| `on_runtime_mod_setting_changed` | Update the top button; `hsl-share-list` runs `sync_list_mode()` |

Optional events are registered through `on(name, handler)`, which skips events that don't exist
in `defines.events`.

### Multiplayer and desync rules

* All persistent state lives in `storage`. The only file-level caches are the prototype-only
  caches in `scripts/catalog.lua` (see above).
* Nothing depends on translated text or on table addresses. Sorting uses prototype `order`
  strings and names.
* GUI is part of the game state, so it's only built from deterministic data.

### Localisation

Only `locale/en` is edited in this repo. Every other language is translated on the
[Factorio Mods Localization](https://crowdin.com/project/factorio-mods-localization) Crowdin
project: the [helper app](https://github.com/apps/factorio-mods-localization-helper) uploads
`locale/en` and commits the translations back once a week. Edits to other languages made in the
repo get overwritten by the next sync, so make them on Crowdin.

When editing `locale/en/locale.cfg`, save it as UTF-8 **without** a BOM, keep the `__1__`
placeholders, and use `\n` for line breaks. Every key used in `control.lua` must exist in `en`,
which is the fallback language.

### Tests (FactorioTest)

The tests use [FactorioTest](https://github.com/GlassBricks/FactorioTest) and live in `tests/`.
At the end of `control.lua`, and **only** when the `factorio-test` mod is active, the global
`HSL_TEST` is set and the test files are registered. Normal games never reach that code.
`HSL_TEST` holds the `catalog` and `lists` modules (`H.catalog`, `H.lists` in the tests) and the
`control.lua` locals the tests need. Test through the modules' functions rather than their
internal tables.

```sh
npm install
npm test                    # base game, headless
npm run test:space-age      # with Space Age, Quality and Elevated Rails
npx factorio-test run --mods space-age -- "plan"   # only tests matching a Lua pattern
```

The CLI finds a Steam or standalone install of Factorio 2.1.24+ by itself; otherwise pass
`--factorio-path`. It downloads the `factorio-test` mod with your Factorio login (a logged-in
`player-data.json`, or `FACTORIO_USERNAME`/`FACTORIO_TOKEN`; a mod portal API key does not work).
Results go to the console and `factorio-test-data-dir/test-results.json`.

| File | Covers |
| --- | --- |
| `tests/helpers.lua` | plain-`assert` helpers, a test force with all recipes unlocked, a mock player, `H.isolate()` (snapshots `storage` and the share setting around every test) |
| `tests/candidates.lua` | `product_amount`, `make_candidates`, `ceil_crafts`, `format_amount` |
| `tests/lists.lua` | entry ids, adding, counts, `set_recipe`, `version` bumps |
| `tests/storage.lua` | list keys and sharing, merging, pruning, migration |
| `tests/smoke.lua` | `compute_plan` and unfolding over **every** item, for any mod set |
| `tests/index.lua` | hand-craftability and recipe selection: `hand_recipe` reasons, `check_hand_recipe`, `pin_recipe` cases, `default_recipe` (not with Py) |
| `tests/plan.lua` | `compute_plan` numbers, inventory credit, locked recipes, sorting (not with Py) |
| `tests/hover.lua` | hover resolution and pinning (not with Py) |
| `tests/unfold.lua` | machines, unfolding, right-click recipe cycling (not with Py) |
| `tests/requests.lua` | logistic request section: amounts, updates, toggle off, other sections untouched (not with Py) |
| `tests/pyanodons.lua` | `allow_decomposition = false` (Py only) |
| `tests/player.lua` | window and crafting with a real player |

When `pycoalprocessing` is active, `tests/pyanodons` runs instead of the files that check
base-game numbers.

**Player/GUI tests.** `tests/player.lua` needs a connected player with a character. In a
headless run its tests return early and only print and log "skipped". Run them with graphics:

```sh
npx factorio-test run --graphics --factorio-path /path/to/factorio.app/Contents/MacOS/factorio
```

This needs a **standalone** Factorio (the download from factorio.com). The Steam build does not
work: Steam relaunches the game without the test arguments. In graphics mode the game stays open
after the run so you can look at the results; close it to end the command. Alternatively run
them in a normal game: install `factorio-test` from the mod portal, load a single-player save,
click **Tests** → "Reload mods and run tests". FactorioTest refuses to run in multiplayer.

**CI.** `.github/workflows/test.yml` runs the suite on every push, for the base game and for
Space Age, with the latest stable headless server. It needs the repository secrets
`FACTORIO_USERNAME` and `FACTORIO_TOKEN`.


### Known limitations / ideas

* Which recipe gets picked for a hand-crafted intermediate is a heuristic (see Recipe
  selection). Right-click switching never changes the hand-craft calculation, but the next pin of
  a machine-made item uses the chosen recipe.
* Unfolding never changes the Collect totals (by design). To collect an input instead of the
  finished item, pin the input with `P`.
* Fluids in unfolded recipes are shown with their amounts but can't be unfolded further.
* Ingredients that a recipe gives back are only netted for the item being crafted. Other
  catalysts are counted in full, which is conservative.
* Crafts already in the crafting queue aren't counted as "have".
* Not yet tested in a real multiplayer session (only on a copy of an MP save loaded locally).
