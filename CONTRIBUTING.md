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
| `control.lua` | runtime | All logic: indexes, calculation, hover resolution, GUI, events. |
| `locale/en`, `locale/de` | – | All UI text. `[hsl]` holds the GUI strings, plus `[controls]` and `[mod-setting-*]`. |
| `thumbnail.png` | – | 144×144 PNG shown on the Mod Portal and in the in-game mod browser. |
| `changelog.txt` | – | Factorio changelog format (a line of exactly 99 dashes before each version). |
| `tests/`, `factorio-test.json`, `package.json` | – | Test suite and dev tooling (see Tests). Not part of the release zip. |

`control.lua` is split into sections marked by comment banners, in this order: Storage →
Prototype helpers → Static hand-craft index → Static machine index → Calculation → Helpers →
Resolving what is under the cursor → List manipulation → GUI → Crafting →
Migration/maintenance → Events.

### Persistent state (`storage`)

```lua
storage.lists[key] = {
  entries = {
    {item = "assembling-machine-2", recipe = "assembling-machine-2", count = 3}, -- hand-craft entry
    {item = "cdna", count = 2},                                                -- collect entry (recipe = nil)
  },
  unfolded = { ["cdna"] = true, ... },               -- items whose inputs are folded out (view only)
  recipe_choice = { ["electronic-circuit"] = "...", ... },  -- right-click recipe choice for unfolding
}
--   key = "player-<player_index>" by default
--         "force-<force_index>"   if hsl-share-list is on    -> see list_key(player)
--   sync_list_mode() (on_configuration_changed and when the setting changes) converts between
--   the two without deleting anything: in personal mode a force list is copied ONCE to members
--   with an empty list (list.distributed = true afterwards); in shared mode an empty force list
--   starts as the union of the members' lists (and distributed is reset).
storage.players[player_index] = {
  visible = bool,              -- window shown?
  dirty = bool,                -- needs re-render (handled by the throttled on_nth_tick)
  location = GuiLocation,      -- window position, kept across rebuilds
  show_intermediates = bool,
  open = { [entry_id] = true },          -- hand entries whose component fold-out is open
  message = {text, tick, error},         -- status line shown at the top of the window
  tracked = { [recipe] = {item, count, yield} },  -- crafts auto-removed from the list, for cancel-restore
}
```

* An entry's id (`entry_id`) is its recipe name for hand entries and `"@" .. item` for collect
  entries. The GUI buttons carry this id in `tags.id`.
* Hand entries store the **recipe** as well as the item, because the same item can have several
  hand-craft recipes. If you pin a recipe in the crafting menu, exactly that recipe is used.
* Collect entries are created when the hovered item (or recipe) can't be hand-crafted. A hovered
  machine recipe is stored as that item's `recipe_choice`.

### Hand-craft index (deterministic cache)

`build_index(categories)` scans `prototypes.recipe` once and keeps the recipes the character can
hand-craft:

* at least one of `recipe.categories` (2.1 API; falls back to 2.0's `category`) is in the
  character prototype's `crafting_categories`
* not `hidden_from_player_crafting`
* only item ingredients and item products (recipes with fluids can't be hand-crafted)

`make_candidates()` creates one *candidate* per (recipe, item product) with:

* `yield`: expected amount, i.e. the average of `amount_min`/`amount_max`, times
  `independent_probability`, plus `extra_count_fraction`, minus any of the same item consumed
  as an ingredient
* the ingredients (excluding the item itself). Machine candidates also keep each ingredient's
  `type`, so fluids are included.
* the flags `allow_as_intermediate`, `allow_intermediates` and `allow_decomposition`, plus the
  recipe `categories`
* `priority`: 0 = recipe has the item's name, 1 = the item is `main_product`,
  2 = single-product recipe, 3 = byproduct

Candidates are sorted by priority, then recipe `order`, then name.

The index is a **file-level local** (`index_cache`), keyed by character prototype name. Pyanodons
lets you play as Ulric, a different character prototype. If there's no character (god or editor
mode), the `character` prototype is used. This is safe in multiplayer because the index depends
**only on prototypes**, which can't change while a game runs. Every peer, and every reload,
builds an identical index. Anything force-specific (`LuaRecipe.enabled` and `.hidden`) is checked
live through `recipe_usable()`. **Don't put force or player state into these caches**, or peers
can desync.

`find_recipe_for_item()` never picks byproduct candidates (priority 3) on its own. This keeps out
Pyanodons' recycling and "-with-dirt" recipes, which otherwise turn titanium plates or sand into
enormous trees. For intermediates it also skips candidates with `allow_decomposition = false`. In
Pyanodons 3.1 the only hand-craftable recipe with this flag is `sand-brick`, so stone bricks are
listed instead of sand and rich clay (players asked for this). A pinned top-level recipe is
always crafted, whatever its flag says.

### Machine index and unfolding

`get_machine_index()` is a second prototype-only cache, built lazily on the first render (about
120 ms with Pyanodons, 6000+ recipes):

* `by_item[item]` / `by_recipe[recipe][item]`: candidates for **every** non-hidden recipe,
  including fluid ingredients.
* `machines_by_category[category]`: buildable crafting machines, i.e. non-hidden entities with
  `crafting_categories`, a non-nil `energy_usage` (this excludes the character) and a placing
  item. Machines with `fixed_recipe` only count for that recipe.

Unfolding is **view-only**: `compute_plan` never looks at it.

* `unfold_candidate(ctx, item)` picks the recipe used to unfold an item. In order: the
  right-click `recipe_choice`; else the hand recipe the planner would use; else the first
  unlocked non-byproduct recipe; else the first non-byproduct; else anything.
* `pick_machine(ctx, candidate)` returns `"hand"` if the recipe is hand-craftable. Otherwise it
  returns the first machine whose own item you can already craft (`machine_buildable`), else the
  first by entity `order`, plus how many other machines could make it.
* `tree_children(candidate, amount)` returns the candidate's direct inputs for whole crafts
  (`ceil(amount / yield)`).
* `render_tree()` draws those rows indented and recurses into rows whose item is in
  `list.unfolded`. A `path` set stops cycles, and `MAX_TREE_DEPTH` (12) caps the depth. The
  amounts in the tree are pure requirements, with no inventory credit.
* A tree is shown under a hand entry when its arrow is open (`pdata.open`), under a collect entry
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

`resolve_target()` returns `candidate, reason, item_name, display_name`. Without a hand
candidate, `pin_target()` adds a collect entry for `item_name`. If the target makes no item at
all (for example a fluid-only recipe), it reports `hsl.cannot-not-item`.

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

Changes are batched: events only set `storage.players[i].dirty = true`. Then
`on_nth_tick(10)` re-renders dirty players whose window is visible and who are connected.
Actions the player triggers (pin, button clicks, unfolding) refresh that player right away and
mark the other players sharing the list as dirty (`mark_key_dirty`).

### Events

| Event | Handling |
| --- | --- |
| `on_init` / `on_configuration_changed` | Init storage, migrate 0.5.x data (`storage.hsl`), prune entries/unfold state whose prototypes vanished, `sync_list_mode()` (shared ↔ personal lists), rebuild every GUI |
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
  hand-craft and machine indexes (see above).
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
At the end of `control.lua`, and **only** when the `factorio-test` mod is active, the file-level
locals are exported as the global `HSL_TEST` and the test files are registered. Normal games
never reach that code.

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
| `tests/lists.lua` | `entry_id`, `add_to_entries`, `change_entry_count` |
| `tests/storage.lua` | list keys and sharing, merging, pruning, migration |
| `tests/smoke.lua` | `compute_plan` and unfolding over **every** item, for any mod set |
| `tests/index.lua` | hand index, `find_recipe_for_item` reasons, `check_recipe` (not with Py) |
| `tests/plan.lua` | `compute_plan` numbers, inventory credit, locked recipes, sorting (not with Py) |
| `tests/hover.lua` | hover resolution and pinning (not with Py) |
| `tests/unfold.lua` | machine index, unfolding, right-click recipe cycling (not with Py) |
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

* Which recipe gets picked for a hand-crafted intermediate is a heuristic (see the hand-craft
  index). Right-click switching only affects unfolding, not the hand-craft calculation.
* Unfolding never changes the Collect totals (by design). To collect an input instead of the
  finished item, pin the input with `P`.
* Fluids in unfolded recipes are shown with their amounts but can't be unfolded further.
* Ingredients that a recipe gives back are only netted for the item being crafted. Other
  catalysts are counted in full, which is conservative.
* Crafts already in the crafting queue aren't counted as "have".
* Not yet tested in a real multiplayer session (only on a copy of an MP save loaded locally).
