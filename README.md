# FS25_ServerRules – Server Rules: Balance and Roles (Farming Simulator 25)

Admin tool for **dedicated multiplayer servers**. The server reads all values from a settings file
and sends them to every player on join. Players cannot change them, and you can change values
without releasing a new mod version.

> Status: **work in progress** – stages 1 and 2 tested on a dedicated server, not yet with
> clients. Use at your own risk; back up your savegame.

## Stages

| Stage | Content | Status |
|---|---|---|
| 1 | Shop prices and daily upkeep of all store items (vehicles, tools, buildings, hand tools) | server-tested |
| 2 | Productions: recipes, cycles per hour, operating costs, storage; selling prices of goods | server-tested |
| 3 | Roles per farm: allowed purchases, contracts, loans, selling points; role menu in game | planned |

## Installation

**Players (one line):** open PowerShell and paste

```powershell
irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_ServerRules/main/install.ps1 | iex
```

It downloads the newest release, checks its SHA-256 and copies it into your mods folder (also if
you use a mods folder override). Nothing else is changed.

**Manually:**

- Put `FS25_ServerRules.zip` into the mods folder of the **server and every player** (same file for
  all – multiplayer requires identical mods).
- Activate it for the savegame (dedicated server: web interface).
- On first start the server creates `modSettings/FS25_ServerRules/serverRules.xml` in its profile
  folder (e.g. `Documents/My Games/FarmingSimulator2025/`). Edit it there.

## Settings file

```xml
<serverRules version="1">
    <!-- reloadInterval: seconds between checks for changes (0 = only at server start)
         writeCheckFile: write serverRules-check.xml with the values really in effect -->
    <general reloadInterval="60" writeCheckFile="false"/>
    <prices>
        <!-- no criteria = every item -->
        <rule priceFactor="1.0"/>
        <!-- all buildings with productions from mods: 5x price -->
        <rule source="mod" category="productionPoints" priceFactor="5" upkeepFactor="3"/>
        <!-- one whole mod -->
        <rule mod="FS25_SomeFactoryPack" priceFactor="10"/>
        <!-- one brand of vehicles -->
        <rule brand="FENDT" species="vehicle" upkeepFactor="1.5"/>
        <!-- one item: mod name + path inside the zip, or data/... for base game items -->
        <rule item="FS25_SomeFactoryPack/xml/bakery.xml" price="250000" dailyUpkeep="120"/>
        <rule item="data/placeables/brandless/productionPointsGeneric/bakery/bakery.xml" price="175000"/>
    </prices>
</serverRules>
```

**Criteria** (every given criterion must match): `item`, `mod`, `category` (shop category name,
e.g. `tractorsL`, `productionPoints`), `brand` (e.g. `FENDT`), `species` (`vehicle`, `placeable`,
`handTool`), `source` (`mod`, `base`, `dlc`). Case does not matter.

**Values:** `price` or `priceFactor`; `dailyUpkeep` or `upkeepFactor`. Shop name: `name` (replaces it) or
`nameSuffix` (appended, e.g. `nameSuffix=" (large)"`). Configuration surcharges
(engine, tyres …) scale with the price factor.

**Which rule wins:** the most specific matching rule (item > mod > category/brand > species >
source > no criteria); on a tie the later one in the file. Price and upkeep are decided
separately, so one rule can set the price and another one the upkeep.

**Not for sale:** `hidden="true"` on a price rule takes the matching items off the shop, the search, the build menu, the
used market and the machine lists of contracts, for every player. The server refuses every purchase of them (buying,
leasing, building, buying stations, an existing building of the map), also by the admin. What a farm already owns stays
usable and can be sold. `hidden="false"` in `serverRules.xml` brings an item back that a generated rule hides.
(0.18.0)

**Already bought items** keep their purchase value (it is stored in the savegame). Daily upkeep
changes apply to them too.

### Productions (stage 2)

```xml
<productions>
    <!-- one recipe of one building: absolute values; input/output amounts per fill type -->
    <production item="FS25_SomeMap/maps/placeables/bakery/bakery.xml" id="cake" cyclesPerHour="0.5" costsPerHour="10">
        <output fillType="CAKE" amount="25"/>
    </production>
    <!-- every recipe of a mod (incl. map productions of a map mod): factors -->
    <production mod="FS25_SomeFactoryPack" cyclesFactor="0.1" costsFactor="5" inputFactor="1" outputFactor="0.5"/>
    <!-- storage: one fill type, or all (without fillType = also the total capacity) -->
    <storage item="FS25_SomeMap/maps/placeables/bakery/bakery.xml" fillType="CAKE" capacity="3000"/>
    <storage mod="FS25_SomeFactoryPack" capacityFactor="2"/>
    <!-- all recipes of a building share its capacity instead of running side by side (0.18.2) -->
    <point item="FS25_SomeFactoryPack/xml/factory.xml" sharedThroughput="true"/>
</productions>
<fillTypes>
    <!-- selling price factor at all selling points -->
    <fillType name="CAKE" priceFactor="0.8"/>
    <!-- always "sell directly" (e.g. a substitute currency): the building pays euro, the output mode cannot be changed -->
    <fillType name="SOMECOIN" forceDirectSell="true"/>
</fillTypes>
```

Works for bought buildings, map productions and greenhouses. Only **one** rule applies per recipe
(the most specific: item > mod, with `id` > without); it is not merged with less specific rules.
Rules are applied while the building loads, before the savegame fill levels – a larger storage
keeps its contents across restarts. Production runs on the server; clients get the rules for the
display. Selling price factors are applied by the server (the price clients see comes from the
server – to be confirmed in a client test).

### Extra recipes for existing buildings (0.19.0)

The mod brings 41 recipes of its own for factories of the game and of other mods, for example cardboard from straw, soy sauce from
wooden barrels or bricks from clay and straw. They show up in the production menu of the building next to its own recipes.

- Nothing to install and no new building: buy the factory as always, switch the recipe on, deliver the goods. New goods are unloaded
  at the places the building already has, and get their own storage.
- No file of the game or of another mod is changed or copied; the recipes are added in memory while the map loads. Authors of the
  buildings: [CREDITS.md](CREDITS.md). If a building is not installed, its recipe simply does not exist.
- The list is part of the mod (`scripts/ServerRulesRecipeList.lua`), so server and players always have the same one. Names are
  German or English.
- General `<production>` rules (without `id`) do not touch these recipes. A rule with the id (`srx_...`) does.
- If a building cannot take or hand out one of the goods, the recipe is left out and the log says why.

Two more things changed for all factories:

- Recipes that **share the capacity** of a building now share its running costs as well. The game charges the full costs of every
  active recipe, although each one only runs at a part of its speed.
- A **smaller storage** from new rules never cuts off goods that are already in it.
- Goods that a building **only passes on** (a distributor: output = input of the same recipe) cannot be sold directly from it. Otherwise
  cheap goods from the shop would turn into money without any work. Spreading them to other buildings works as before.

### Members without an admin (0.20.0)

The game only lets an admin create a farm, and whoever joins a farm has no rights until a farm manager grants them. On a
small server that means somebody always has to log in as admin. Three switches (all off by default) change that:

```xml
<members manager="true" rights="true" found="true" maxFarms="6"/>
```

- `manager`: a farm that has **no saved manager at all** gets one - the connected member who has been on it the longest.
  A manager who is offline or helping on another farm stays the manager; nobody is appointed in the meantime. This also
  holds for an admin (the game makes an admin manager of every farm he joins). The founder of a farm is always its
  manager when he joins it, and until he has been there once nobody else is appointed.
- `rights`: whoever joins a farm **for the first time** gets all farm rights except manager. Only once per farm and
  player: rights the manager takes away later stay away, also if the member leaves the farm right afterwards. Someone who
  comes back to a farm gets the rights he had there. Someone whom **another person removed** from the farm comes back
  with no rights. Farms with a password work the same way.
  Limit: the mod only knows what it has seen. When the switch is turned on in an existing savegame (or after a phase
  without the mod), a member who has no rights at that moment counts as new and gets the rights once - even if a manager
  had taken them away before. While the switch is off, changes of already known members are still recorded.
- `found`: a player without a farm is asked once after loading whether to found an own farm ("Hof <player name>"), and
  finds the same as a button on the page *Farm*. One farm per person, at most `maxFarms` farms on the server.

Everything is decided on the server from the player's connection; the player's game can only ask or request. Who has
already joined (with which rights) and who founded which farm is saved with the savegame
(`serverRules-members.xml`). Players need the same mod version as the server.

### Storage limits and income of buildings (0.18.0)

```xml
<silos>
    <silo item="FS25_SomeSilos/bigSilo.xml" maxCapacity="500000"/>
</silos>
<incomes>
    <income item="FS25_SomeSolar/solar.xml" factor="0.5"/>
</incomes>
```

- `silos`: most litres that **each storage** of the building takes, per good (goods that share the room share the limit).
  For silos, silo extensions, manure heaps, stables and the storage of productions (there on top of
  `<productions><storage>`). A rule never makes a storage bigger. **Goods are never lost:** if more is stored than allowed,
  the amount in the storage is the limit until it has been emptied. Bale and pallet storages (counted in pieces) and
  bunker silos are not covered.
- `incomes`: factor for the income per hour (fixed income, solar panels, wind turbines).

Both apply to buildings that already stand, too; the shop shows the values of the server. Changes take effect while the
server runs and always start from the original values. `serverRules-check.xml` lists hidden items, storages (limit,
size now, original size, fill level) and incomes (now, original).

### Roles (stage 3, untested)

```xml
<roles mode="block">   <!-- block = forbid; warn = only a message and a log line -->
    <role id="contractor" name="Contractor" description="Transport and contracts, no harvesting">
        <buy default="allow">           <!-- allow|deny, then exceptions; same criteria as price rules -->
            <rule action="deny" category="harvesters"/>
            <rule action="deny" category="productionPoints"/>
        </buy>
        <missions default="allow">
            <rule action="deny" type="harvest"/>   <!-- part of the mission type name -->
        </missions>
        <loan max="200000"/>           <!-- more is paid back automatically -->
        <sell default="allow">          <!-- unloading/selling at selling points the farm does not own -->
            <rule action="deny" fillType="WHEAT"/>
        </sell>
    </role>
</roles>
```

Which farm has which role is set **in game**: press **Ctrl+R**. Players see their role, their rules
and all farms. The admin (logged in as admin in the game's multiplayer menu) chooses a farm and its
role, or reloads the settings. The assignment is stored in the savegame
(`serverRules-roles.xml`). Role rules apply to everybody (also the admin); only buying "free of
charge" is reserved for the admin. Purchases, contracts and selling are checked by the server.

The loan limit only checks the game's own loan. With other bank mods (e.g. BankCredit,
FS25_Hofwirtschaft) it has no effect.

### Used vehicle market

```xml
<usedMarket enabled="true" damageMax="0.80" wearMax="0.85" ageMinMonths="3" ageMaxMonths="240"
            hoursMin="10" hoursMax="6000" spread="0.15" margin="0.15" minDiscount="0.05" maxDiscount="0.80"
            monthlyOffers="10" minValue="4000" exclude=""/>
```

Default: off. Server only. All attributes except `enabled` are optional (defaults shown).

- **Monthly change:** at every month change all generated offers are removed and `monthlyOffers`
  new ones appear (0 = off), picked by the game's own generator from the whole store including
  mod vehicles. ServerRules drops goods (pallets, big bags, bales, objects), offers that are hidden in the shop, cost less than `minValue`
  new, contain a word of `exclude` in their xml file name, or that no role may buy. Between month
  changes the game makes no further offers and the offers do not expire. When the market is
  almost empty at server start (e.g. right after switching on), it is filled once. Offers from
  players (`isGenerated = false`) are never touched.
- **Condition:** the price comes first (a discount between `minDiscount` and `maxDiscount`; with
  FS25_CustomUsedMarket its price stays), then the machine gets the damage, wear, age and hours at which
  the game itself would pay that price less the dealer's `margin` (0.18.1). A cheap machine is worn, a
  dear one well kept, and a purchase never costs half the money on resale. `spread` varies the four values
- **FS25_CustomUsedMarket** steers the same thing: if it is loaded, the monthly change stays off
  and the condition follows its discount (its price stays unchanged). Recommended: do not use it
  together with this feature.

Operating hours are additionally limited by the lifetime of the item (about 360 h for a tractor,
about 90 h for an implement), otherwise the game's resale value drops to its 3 % minimum.

### Map icons for vehicles (untested in a running game)

```xml
<mapIcons vehicles="true"/>
```

Default: off. Runs on each player's game (the setting is sent to the players). The game gives every
vehicle a map icon; its kind comes from `<mapHotspot type="..."/>` in the vehicle xml, and without
that entry the kind is "other". ServerRules changes only that kind to one that fits (cutter,
harvester, tractor, trailer, trailed tool, tool). The icon itself stays the game's own (clickable,
hidden while attached, owner as usual). Pallets, big bags and vehicles whose xml switches the icon
off (`available="false"`) are left alone.

### Carry pallets, big bags and bales by hand (untested in a running game)

```xml
<handCarry enabled="true" maxMass="5"/>
```

Default: off. `maxMass` in tonnes (default 5, at most 100). The game lets a player lift an object
only if the object allows it (`<supportsPickUp>` in the vehicle xml – no base game pallet or big
bag has it) and if it is lighter than the limit of the player's hands (checked by the server).
With this switch the server and every player's game allow pick up for all pallets, big bags and
sapling pallets (base game and mods), and the server raises the limit of every player's hands to
`maxMass` – that covers bales too. Pallets already on a trailer (fastened) stay as they are. The
values exist only in the running game; switching off puts the original ones back. The setting is
sent to the players, so everybody needs this version.

### Landscaping next to buildings (untested in a running game)

```xml
<build landscapeBuildingAreas="true"/>
```

Default: off. Every building blocks terraforming and painting in its placement area, which is
often several metres larger than its floor – a step between floor and ground cannot be smoothed.
With this switch the server and every player's game treat that area as free (land ownership,
money and objects standing in the brush are still checked by the game). Map zones that block
placement are lifted too. Buildings also write their area into the blocked area map of the
terrain engine, which leaves that ground untouched even when every check says yes; with the switch
that map (and the placement collision map) is not used while a player sculpts or paints
(placing buildings still uses it). (0.10.5 to 0.13.0 also cleared the blocked area of every farm
building after each server start; that also smoothed the ground around the buildings and undid
hand-made ground after every restart, so 0.13.1 no longer does it.) While a player sculpts, the game also limits the change next to objects
(buildings, vehicles – landscaping collision mask) to 3 cm and in blocked areas to 1 cm; with the switch
these limits are lifted too. Changing the ground under a building can leave it floating or sunk, and
vehicles or objects standing in the brush can be lifted or fall when the ground under them moves.
The server log shows a summary "Diagnose Landschaftsbau (10 s): …" of the landscaping checks.

### Match the ground to a building (tested on a dedicated server, not yet by a player)

```xml
<build levelToBuilding="true" rampWidth="6" rampSlope="25" apron="1"/>
```

Default: off. Server only, admin only. When a building is placed, the game levels the ground to its
leveling area, which is often larger than the floor slab, and with free placement the ground can stay
well below the slab (a step at the entrance). This function makes the ground flush with the floor:

1. Look at the building (or stand in it), press **Ctrl+R**, choose "Gelaende an Gebaeude angleichen".
2. The server finds the floor top (raycasts onto the building) and the slab outline (0.5 m raster),
   then sets every terrain vertex: under the slab edge 4 cm below the floor (hidden), `apron` metres
   around the slab flush (1 cm below the floor), then a smooth ramp into the existing ground. The ramp
   is at least `rampWidth` m long and long enough for at most `rampSlope` percent (up to 25 m). The
   ground is raised or lowered as needed.
3. Left as they are: ground under other buildings, roads, fences and map objects (their collision,
   not their virtual leveling area) and under vehicles, pallets and tools - the ramp runs out towards
   them. Move vehicles away first if the ground under them should change too.
4. The result is reported (accuracy at the edge, steepest point, points left as they were). "Letztes
   Angleichen rueckgaengig machen" in the same menu restores the previous heights (only the last run,
   until the server restarts).

Buildings without a recognisable floor (tents, houses) use their leveling area as the floor. The
change goes through the game's terrain deformation queue, like placing a building; the game sends the
result to all players.

### Hide map NPCs (untested in a running game)

```xml
<npcs hide="GRANDPA"/>
```

Default: none hidden. Names as in the map's `maps_npcs.xml` (e.g. `GRANDPA`, `FARMER`, `FORESTER`,
`HELPER`, `ANIMAL_DEALER`), separated by spaces or commas. On the server and on every player's game the
listed NPCs are moved 10 m below their spot (no figure, too far away for the "talk to" prompt) and
their map icon is hidden. The NPC itself stays: land, contracts and the savegame are unchanged, and no
base game file is touched. The server writes `NPC ausgeblendet: <name>` to the log. Removing a name
shows the NPC again after the next restart.

### Planted trees grow faster

```xml
<trees growthFactor="3" minHours="432"/>
```

Default: as in the game. With one day per month a sapling needs four to ten years until it is a big tree. The factor divides
the hours per growth stage, on the server only. `minHours` is the shortest total time of any species (432 hours are 18 months
with one day per month); species that are quicker in the game keep their time. Growth stages and wood stay the same. Trees that
are already growing wait at most one new stage time.

### Move the pallet place of a building (tested on a dedicated server, not yet by a player)

```xml
<pallets>
    <move building="sheepGoatBarn.xml" near="-209.86 7.83" x="8" z="-15.3" turn="90"/>
</pallets>
```

Default: nothing moved. For buildings that spawn pallets (wool, eggs, honey, production goods) whose
pallet place is blocked, e.g. by another building. `building` is the end of the building's xml file
name; `near` (optional) is the world x z of the building, then only the building within 3 m is changed.
`x`/`z` are the new centre of all pallet rows in the building's own coordinates (metres, as in its
i3d), `turn` an extra rotation of the rows in degrees. After loading, the server moves the spawn places
(if they share a parent node, that node, so the pallet trigger moves along), puts them on the ground
and recalculates the place data the game uses for spawning. Mod files and savegame stay unchanged;
pallets already standing somewhere are not moved. The server writes `Palettenplatz verlegt: ...` with
the old and new position to the log. Changes take effect after a restart; removing the entry restores
the original place after the next restart. The new place must be free: the game itself only checks
for other pallets and vehicles there, not for walls or fences.

### Buying stations never cheaper than selling (0.18.1)

`marketMax="1.15"` (0.19.0) counts a good market year in: field crops may be worth 15 % more in a year with the market report of
FS25_Auftragsketten. Example: `<buying minFactor="1.1" marketMax="1.15"/>`.

```xml
<buying minFactor="1.1"/>
```

Default: off. Many buying stations of mods sell goods at their basic price while a selling station next door pays 1.8
times as much: a money machine. With the setting a litre (or a full pallet) costs at least `minFactor` times what the best
selling station of the map can pay for it - now, or in the best month of the year. One good can get its own factor, for
example bought processed ingredients (0.24.0, also without a general `minFactor`):

```xml
<buying minFactor="1.1">
    <good fillType="FLOUR" minFactor="1.3"/>
</buying>
```

Only goods that some selling station
on the map takes are touched; seeds, lime or diesel keep their price unless somebody builds a station that buys them.

Since 0.18.2 the shop follows the same rule for goods it sells by the piece (big bags, pallets, bales of the game and of mods),
and every further piece costs as much as the first one. The game has fixed prices there: one big bag of pig feed costs
1,000, but is worth 2,400 as soon as a mod adds a station that buys it.

### Courseplay's info window (0.18.0)

Courseplay shows its messages at the top right, where they cover the messages of the game. If Courseplay is active and the
player has not moved the window himself, his game moves it once to the free place next to the help window at the top left.
Courseplay's files stay untouched; it saves the new place like a place chosen by the player. Switch it off with
`<courseplay moveInfoWindow="false"/>`.

### Menu page "Farm" (0.18.0, reworked in 0.27.0)

A page in the game menu for the whole farm, for every player:

- **Today:** one list in blocks: *must do before sleeping* (stables that lack something, contracts that end today),
  *worth it* (goods missing or store full in a production, products to collect, vehicles with little fuel or damage,
  ripe fields, accepted contracts), *bonus* (goals of the month), *in the long run* and *mail* (the messages of this
  session). "I'll do it" shows the others who takes care of it, until the month changes. Own tasks are no longer shown;
  old ones stay in the savegame file.
- **Fields:** state, next step (harvest, plow, lime, sow, weeds, stones ...), usual harvest time and which crops can
  be sown this month, with a hint which of your factories needs them. A message tells you when a field is ripe.
- **Factories** and **Animals:** state, stock, how long the goods last and what a building can make. If something
  is missing, the page says where the farm gets it: own factory, silo or field. If a factory takes goods from a silo next
  to it (only buildings that the game connects with silo extensions do), the page shows its own storage, each silo and the
  sum, and how long the sum lasts.
- **Help:** first steps, "Where do I find what?", who is online and what the server changes.
- **Server** (admins only): roles, reload the rules, level ground.
- "Show on map" opens the map page of the menu at the place and marks it (fields, buildings, animals, vehicles, contracts);
  "Remove marker" takes the mark away.
- **Goal of the month:** one small goal for each farm, picked by the server (finish contracts, sell goods, have factories
  running). All members of the farm count, other farms have their own goal. Reaching it pays a small bonus once, missing
  it costs nothing. With a village board on the server the goals run out (see below).
- **Goal of all farms together:** only if at least two farms had a player online in this or the last month. Every farm
  adds what it sells or the contracts it finishes; when the goal is reached, every farm that helped gets a part of a small
  bonus by its share (at least 500). Missing it costs nothing.

Tasks and goals are saved in the savegame (`serverRules-board.xml`). Switches in the settings file:
`<board enabled="true" warnings="true" goals="true"/>` (`goals` switches both goals).

### One list "Today" for all mods (0.27.0)

The tab "To do" is now "Today". After joining and at the start of a month one short message sums it up; single
messages are collected in the mail. Other mods add their lines through `g_currentMission.hofMenu` (api 1, player PC):

```lua
g_currentMission.hofMenu = g_currentMission.hofMenu or { api = 1, heute = {}, ziel = {}, feld = {}, hoerer = {} }
local h = g_currentMission.hofMenu
h.heute = h.heute or {} -- same for ziel, feld, hoerer
h.heute.mymod = function(farmId)   -- nil = not ready yet, {} = nothing
    return { { key = "hof:mymod:1", block = "lohnt",   -- "muss", "lohnt", "dorf", "lang", "post"
        revier = "feld",           -- "feld", "tiere", "beide"
        text = "...", rechts = "2 000", ort = "Page, tab",
        blatt = { { "What", "..." } }, x = 0, z = 0, ziel = "mymodPage", wer = nil,
        aktion = { text = "...", disabled = false, run = function() end } } }
end
h.ziel.mymodPage = function() end                -- "Go there"
h.feld.mymod = function(farmId, field) return {} end  -- extra lines under a field
if h.neu then h.neu("mymod") end                  -- new data: draw again
```

In each block (except the village board, see below) the mods take turns and keep their own order; keys ending in `:angebote` come last. "I'll do it" on a
row of another mod lasts until the month changes, also while the player is away (saved in the savegame). Looking at the
mail calls `h.ziel.hwPostGelesen()` when there is new mail (0.27.1).

`h.wirt == 1` means the page "Today" exists. The older lists `hofOffen` and `hofTun` of mods without `hofMenu` are
still shown: `hofOffen` under *must do*, `hofTun` under *worth it*. The three "what next" lines of the old tab "To do" are gone; the ladders stay under *Factories*.

### Smoother, and hands that never get stuck (0.31.0)

- **Stuck hands:** in the base game the hands can stop working after getting into a vehicle while carrying something or
  while the hand symbol is shown; only reconnecting helped. The hands are now kept awake on the server and on every
  player's game. Whatever is carried is put down when the player gets into a vehicle.
- **Settings file** is only read again when its content changed. Before, the server stood still for 0.4 s every minute.
- **After the start** prices of pallets and the recipes of all buildings are worked out a little per frame (was one stop
  of 0.1 s).
- **Help:** how a task works, and where the animals of FS25_Hofkatzen are.

### Pasture fences and search in the build menu (0.30.0)

- **New pasture fence:** the mod FS25_RebuildPastureFence lets players draw the fence of a finished stable again. On a
  dedicated server the old pieces stayed next to the new ones, because only the game of the player who draws knew that
  they may go. This mod marks them in every game, takes away what is left when the new fence is finished and pays back
  what the old pieces cost (100 %). The fence that came with the stable is part of its price and is not paid back, fixed
  parts such as gates stay. Cancelled or no new piece: nothing happens. Animals are never touched. The other mod is not
  changed; without it nothing happens here.
- **Search in the build menu:** Ctrl+F asks for a word and shows the hits in an extra tab: the name, goods that are made
  or needed, the price, the maker or the mod. Without a search the tab lists all factories by name.
- **Names on the tiles** of the build menu.

### Where is what (0.29.0)

- Help and directions name the three pages *Farm*, *Contracts* and *Office* (the office page belongs to
  FS25_Hofwirtschaft), and the help has a new entry that says what each page is for.
- The three pages stand next to each other in the game menu.
- The village board block shows every note, and a taken note says in its line how far it is.
- The message after joining also names new notes; the message of a new month may use two lines.

### Village board and month change (0.28.0)

A village board is brought by another mod; this one only shows it. Nothing here depends on that mod: without it
everything stays as before.

**Server**

- `g_currentMission.hofBrettAktiv = true` (set by the board's engine, before the first farm is looked at): the goals
  of the month run out. No new ones are made, running ones are counted and paid until the month ends.
- `g_currentMission.hofZettelGeschafft(farmId)` (offered by this mod): the engine calls it when a farm has finished a
  note; it ticks the first step "Finished a note from the village board" in the help.

**Player PC**

- `h.heute.hwBrett(farmId)` returns the rows of the board with `block = "dorf"`. Two extra fields on the list itself:
  `frei` (number of notes the farm can still take, shown in the block title) and `kopf` (finished line shown on top of
  the page, two halves separated by `" · "`, a middle dot). A row with `besonders = true` comes first and
  is marked "Special". The block is never cut, so every note keeps its button; the rows of the board come before all
  others. A row of the board with `wer` (taken) shows `folge` under its title; an optional `kurz` is shown there
  instead, for a very short "how far is it". A row without `wer` and with an `aktion` counts as a new note in the
  message after joining.
- `folge` of any row is one sentence about how it stands right now. It is shown on the sheet unless `blatt` already has
  it. A row of the board without `aktion` (finished or failed) also shows it under its title.
- `h.feld.mymod(farmId, field) -> { { label, value }, ... }` adds lines to a field on the tab *Fields*.
- `h.monat.mymod = function(farmId) ... end` (optional): short finished sentences for the one message at a new month,
  for example money taken off the account or a thank-you. Return `nil` as long as the data of the new month has not
  arrived, `{}` for nothing to say. What is returned here should not pop up as a message of its own. The order is
  `hw`, then `hwBrett`; the message is at most two lines of the game, sentences beyond that go to the mail.

### Extra recipes are worth it (0.26.0)

The extra recipes were rebalanced as whole production chains, from raw material to finished product and with prices
month by month. Processing pays better than before, but not every recipe pays the same: finding out is part of the game.

### Winter fruit tea has a price all year (0.25.1)

Its mod makes it worthless in eleven months of the year. It now follows the winter curve like the soups.

### Seasonal prices for goods without a season (0.25.0)

Many processed goods of the game and of other mods cost the same all year, their line in the price list is flat. 99 such goods get
a yearly curve (list in `scripts/ServerRulesSeason.lua`): soups are dear in winter, salads in summer, tins before the harvest. The
mean of every curve is 1, so a whole year pays the same as before. Goods that already have a season, and things a farm only buys
(fertilizer, diesel, salt), stay as they are. The line in the price list is corrected when the savegame is loaded. Seven goods that somebody
buys but the price list left out (pig food, chaff, potato starch and others) are listed too.

### "Our farm": new recipes, search and next steps (0.24.0)

Works with the recipes of this mod and of FS25_Hofmarke (nothing else is needed). Only shown, never saved.

- **Build menu:** buildings with new recipes are marked (brand "Hofmarke", "+Recipes" behind the name, a first line with
  what is new, an extra tab "Hofmarke" under Production); the new recipes start with "+" in the building.
- **To do** starts with three lines: what to do next on the fields, with the animals and together.
- **Factories:** up to three ladders ("you have wheat > flour, next step: ..."), at least one for field, animals and wood if
  the farm has goods of it; the group **Where is it?** searches a good in both directions (what can it become, how do I get
  it) and shows up to six goods of the own store; the new recipes are split into "With what you have" and the rest.
- **Goals of the month:** four more small goals (stones, vegetables and berries, honey, fish), counted in litres sold at
  selling stations, drawn only if the farm has the good, a building that makes it, stones on a field or beehives.
- **Help:** what is new, where the new recipes are, the kiosk as the first shop and one entry per building of FS25_Hofmarke.

### All server mods in one step

`install-alle.ps1` installs every mod of `server-mods.json` in exactly the version the server uses
(SHA-256 checked, nothing is changed unless all downloads are fine); `uninstall-alle.ps1` removes them.

### Diagnosis lines

`<general debug="true"/>` writes the diagnosis lines to the log (default off).

### Generated rules

The server also reads `serverRules-auto.xml` from the same folder (e.g. written by a balancing
tool). Rules in `serverRules.xml` always win over generated ones where both match.

## How it works

- Server: reads the file at start and then every `reloadInterval` seconds; if a file changed and the result differs,
  it applies the new values and sends them to all players.
- A broken or half written file never drops rules while the game runs: the previous values stay.
  Until it is repaired, changes to the other settings file do not apply either. A file that was
  already broken at server start has no rules to keep: the other file still applies changes.
- Clients: get a snapshot on join (in chunks) and ask again every 10 s until it is complete.
- Purchases are always calculated by the server, so a client cannot buy at a different price.

## Building

`powershell -ExecutionPolicy Bypass -File tools\build.ps1` (runs `tests/run.py` first, skip with `-OhneTests`) → `dist\FS25_ServerRules.zip` (+ SHA-256).

Release steps: build, push, publish the release with `SHA-256: <hash>` in the notes, then test the
one-line installer online: `powershell -File tools\test-install.ps1 -Sha256 <hash> -Version <x.y.z>`.

## License

MIT – see `LICENSE`. No code from other mods is included.
