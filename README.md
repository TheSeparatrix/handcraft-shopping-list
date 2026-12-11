# Handcraft Shopping List

A Factorio 2.1 mod for hand-crafting lots of buildings, written with **Pyanodons** in mind.

## What it's for

In Pyanodons you hand-craft a huge number of different buildings, and each one needs a deep tree
of intermediates. This mod works like the To-Do list in Satisfactory:

1. Hover the buildings (or any items) you want and press `P` to pin them.
2. The window shows **one combined shopping list** of the materials you still need to carry,
   compared against your inventory (red = missing, green = enough).
3. Walk around the base and collect everything on the list.
4. Press **Craft all** and the game crafts every pinned item, intermediates included.

The list stops at the items you have to fetch. Things you can hand-craft from other materials
are broken down further, except where the mod author has marked a recipe as "don't break down"
(`allow_decomposition = false`, the same flag the game's "Total raw" tooltip uses). For example,
Pyanodons marks `sand-brick` that way, so the list asks for stone bricks rather than sand and
rich clay.

The rule is: **if you can see it, `P` adds its inputs to the list.** That also goes for **items
that need a machine** (for example Py's Basic circuit board or cDNA, or plastic in Factoriopedia):
the list asks for the machine recipe's inputs, checked against your inventory just like a
hand-crafted item. Fluids and gases you can't carry (petroleum gas, sulfuric acid, ...) are listed
with their amount but not checked. The **⇄ button** on a pinned row switches it to "collect the
item itself" (fetch the finished item from your base) and back.

Every recipe has a button showing the machine (or hand) that makes it. Clicking it **folds out the recipe's inputs**. Every input has its own
machine (or hand) button, so you can keep unfolding to plan things you want to make yourself
before automating them. Unfolding is only for planning: it never changes the Collect totals. To
actually collect an input, press `P` on its row in the tree.

The UI is available in **English and German**. Item names come from the game's own translations,
so they appear in whatever language each player uses, including in multiplayer games with mixed
languages.

---

## Usage

### Controls

| Key | Action |
| --- | --- |
| `P` | Add the hovered item, building, recipe or ghost (+1) |
| `Shift + P` | Add 5 |
| `Alt + P` | Remove 1 |
| `Ctrl + P` | Show/hide the window (the top-left button does the same) |

Hovering works in the crafting menu, Factoriopedia, the world (buildings and ghosts), the map
view (also fully zoomed out), on tiles, on whatever you hold in the cursor, and on every row of
the shopping list itself, including unfolded inputs. **Alt+click** an item, fluid or machine in the
window to open it in Factoriopedia, like in the game's own windows. All keys can be changed under Settings →
Controls. What happened (added, removed, nothing found) is shown as flying text and as a line at
the top of the window.

### The window

* **Pinned**: the pinned items.
  * *Hand-craftable items*: the item button crafts as many as possible right now. The status
    ("Ready to craft" / "x/y crafts possible") comes straight from the game. The arrow on the
    left folds out the recipe's components.
  * *Items that need a machine*: their inputs are on the Collect list; the status shows the
    machine. The arrow on the left folds out the recipe's components.
  * *Items to collect themselves* (ores and the like, or any row switched with ⇄): the button on
    the left shows the machine (hover it for the recipe, alternative machines and whether it's
    unlocked). **Click** it to fold the inputs in or out. **Right-click** it to switch to the next
    recipe when there are alternatives; ⇄ then pins that recipe's inputs.
  * **⇄** switches a row between "collect its inputs" and "collect the item itself".
  * **− / +** change the amount (Shift: 5, Ctrl: 10). **×** removes the entry.
* **Collect**: the combined materials, as "have / need (missing n)". Rows that have a recipe get
  the same machine/hand button and can be unfolded too. Fluids are listed last, with the amount only.
* Unfolding an item applies **everywhere** it appears in your window (and for the whole team if
  the list is shared).
* **Crafted along the way** (optional checkbox): the intermediates that get hand-crafted, and how
  many come from your inventory.
* **Request via logistics** (optional checkbox, per player, default off): keeps a personal
  logistic request for everything on the Collect list (the full amount, normal quality), so robots
  bring it to you. It lives in its own section, the logistic group "Shopping list - <your name>",
  and your other requests are left alone. It stays up to date while the window is closed. Untick
  it to remove the section. Needs a character and personal logistics.
* **Craft all** queues everything that is hand-craftable right now. **Clear** needs Ctrl+click.

### Settings

* **Share one shopping list per team** (map setting `hsl-share-list`, default **off**): by default
  every player has a personal list. When on, there is one list per force, including which items are
  unfolded; each player still sees their own inventory counts. Switching it on starts the shared
  list from everyone's personal lists; switching it off copies the shared list to every player whose
  own list is empty.
* **Remove items from the list when you craft them** (per player, default on): queuing a craft of
  a listed item takes it off the list. Cancelling the craft puts it back.
* **Show the shopping list button** (per player, default on).

### Installing / updating

Install it from the in-game mod browser (Main menu → Mods) or from the
[mod portal](https://mods.factorio.com/mod/handcraft-shopping-list). It needs Factorio 2.1 and
works with or without Space Age.

Existing lists are carried over automatically (from 0.5.x as well). Coming from 0.7.0 or older,
where lists were shared by default, everyone gets a copy of the old shared list and removes what
isn't theirs.

## Known limitations

* Which recipe gets picked for a hand-crafted intermediate is a heuristic. Right-click switching
  only affects unfolding, not the hand-craft calculation.
* Unfolding never changes the Collect totals (by design). To collect an input instead of the
  finished item, pin the input with `P`.
* Fluids in unfolded recipes are shown with their amounts but can't be unfolded further.
* Crafts already in the crafting queue aren't counted as "have".

## Contributing

Bug reports and pull requests are welcome on
[GitHub](https://github.com/TheSeparatrix/handcraft-shopping-list). Translations are done on
[Crowdin](https://crowdin.com/project/factorio-mods-localization). The technical documentation
and how to run the tests are in [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
