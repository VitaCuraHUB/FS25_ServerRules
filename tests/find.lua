-- Search and names in the build menu (ServerRulesFind)
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local S = ServerRulesFind
local alt = {store = g_storeManager, brand = g_brandManager, i18n = g_i18n, ft = g_fillTypeManager, mods = g_modManager, screen = ConstructionScreen,
    gui = GuiUtils, server = g_server, dedi = g_dedicatedServer, mission = g_currentMission, info = InfoDialog, input = TextInputDialog,
    binding = g_inputBinding, action = InputAction, recipes = ServerRulesBoardRecipes and ServerRulesBoardRecipes.allRecipes, board = ServerRulesBoardRecipes}
if ServerRulesBoardRecipes == nil then
    ServerRulesBoardRecipes = {fold = function(t) return (string.gsub(string.lower(t), "\195[\132\150\156]", {["\195\132"] = "\195\164", ["\195\150"] = "\195\182", ["\195\156"] = "\195\188"})) end}
end
g_dedicatedServer = nil
g_i18n = {getText = function(_, k) return ({sr_find_tab = "Suche", sr_find_none = "nichts: %s"})[k] or k end}
g_brandManager = {getBrandByIndex = function(_, i) return ({[3] = {name = "FLIEGL", title = "Fliegl"}})[i] end}
g_modManager = {getModByName = function(_, n) return n == "FS25_AddableTriggers" and {title = "Hinzufügbare Trigger"} or nil end}
g_fillTypeManager = {getFillTypeByName = function(_, n) return ({WOOL = {title = "Wolle"}, FABRIC = {title = "Stoff"}, WHEAT = {title = "Weizen"}})[n] end}
g_currentMission = {getFarmId = function() return 1 end}
GuiUtils = {getUVs = function(uvs) return uvs end}
local function item(file, name, price, brand, env) return {xmlFilename = file, name = name, price = price, brandIndex = brand, customEnvironment = env, showInStore = true} end
local cloth = item("C:\\mods\\FS25_AddableTriggers\\factories\\production_AllCloth.xml", "Wollprodukte Produktion (mittel)", 78000, nil, "FS25_AddableTriggers")
local spin = item("data/spinnery.xml", "Spinnerei (klein)", 30000)
local mill = item("data/mill.xml", "Mühle", 78000)
local barn = item("data/barn.xml", "Ölscheune", 50000, 3)
local secret = item("data/secret.xml", "Wollgeheimnis", 1)
ServerRulesBoardRecipes.allRecipes = function() return {
    {item = cloth, inputs = {"WOOL"}, outputs = {"FABRIC"}}, {item = spin, inputs = {"WOOL"}, outputs = {"FABRIC"}},
    {file = "data/mill.xml", inputs = {"WHEAT"}, outputs = {"UNBEKANNT"}, name = "Mehl vom Hof"}} end
local tabs = {{name = "FACTORIES", index = 1}, {name = "SRHOFMARKE", index = 2}}
local category = {index = 2}
local function tabByName(n) for _, t in ipairs(tabs) do if t.name == string.upper(n) then return t end end end
g_storeManager = {getConstructionCategoryByName = function(_, n) return string.lower(n) == "production" and category or nil end,
    getConstructionTabByName = function(_, n) return tabByName(n) end,
    addConstructionTab = function(_, _, name, title, icon) tabs[#tabs + 1] = {name = string.upper(name), title = title, icon = icon, index = #tabs + 1} end}
local T1, T2, T3, T4, T5 = {storeItem = cloth}, {storeItem = spin}, {storeItem = mill}, {storeItem = barn}, {storeItem = secret}
local built, opened, closed, shownAt, filled = 0, 0, 0, nil, 0
ConstructionScreen = {
    rebuildData = function(self) built = built + 1; self.items = {{{T4, {brush = "no store item"}}}, {{T1, T2, T3, T5}, {T2}}} end,
    onOpen = function(self) opened = opened + 1; self.isOpen = true; self:rebuildData() end, onClose = function(self) closed = closed + 1; self.isOpen = false end,
    populateCellForItemInSection = function() filled = filled + 1 end,
    -- like the game: within the same category the tab is ignored
    setCurrentCategory = function(self, c, t) if self.currentCategory ~= c then self.currentCategory, self.currentTab = c, t; shownAt = c .. "/" .. t end end}
ServerRulesHidden.items[secret] = {shown = true}
InputAction = {SERVERRULES_FIND = "find"}
GS_PRIO_VERY_HIGH = GS_PRIO_VERY_HIGH or 1
local events = {}
g_inputBinding = {registerActionEvent = function(_, a, target, fn) events[#events + 1] = fn; return true, "e" .. #events end, setActionEventText = function() end,
    setActionEventTextPriority = function() end, setActionEventTextVisibility = function() end, removeActionEvent = function(_, id) events.removed = id end}
local info, ask
InfoDialog = {show = function(t) info = t end}
TextInputDialog = {show = function(fn) ask = fn end}
local installed = S.installed
local textElement = TextElement
TextElement = {LAYOUT_MODE = {TRUNCATE = "cut"}, VERTICAL_ALIGNMENT = {TOP = "top"}}
S.installed = nil
-- like the game: the screen was loaded before the mods, its root element keeps the functions of that time
local openScreen, closeScreen = ConstructionScreen.onOpen, ConstructionScreen.onClose
S.installHooks(); S.installHooks()
local list = {reloadData = function(self) self.loaded = true end, setSelectedIndex = function(self, i) self.at = i end}
local screen = setmetatable({itemList = list}, {__index = ConstructionScreen})
local row = {elements = {}, invalidateLayout = function(self) self.fresh = (self.fresh or 0) + 1 end}
screen.buttonBack = {parent = row, inputActionName = "MENU_BACK", onClickCallback = function() error("back") end, clone = function(self, parent)
    local c = {parent = parent, inputActionName = self.inputActionName, onClickCallback = self.onClickCallback, setText = function(x, v) x.text = v end,
        setDisabled = function(x, v) x.disabled = v end, setVisible = function(x, v) x.visible = v end}
    parent.elements[#parent.elements + 1] = c return c end}
screen:rebuildData()
check(#events == 0 and #row.elements == 0, "a closed menu gets no key and no button")
built, screen.items = 0, nil
openScreen(screen)
check(#events == 1 and events.removed == nil, "opened: the key is registered although the hook on onOpen would never run")
local button = row.elements[1]
check(#row.elements == 1 and button.text == "input_SERVERRULES_FIND" and button.inputActionName == "SERVERRULES_FIND" and button.disabled == false and button.visible and row.fresh == 1,
    "button at the bottom, not with the key of back")
screen:setCurrentCategory(2, 1)
shownAt = nil
local function names(t) local o = {} for i, x in ipairs(t or {}) do o[i] = x.storeItem.name end return table.concat(o, ",") end
local function hits(q) return names(S.search(screen.items, q, 1)) end
check(built == 1 and opened == 1 and #tabs == 3 and tabs[3].title == "Suche" and tabs[3].icon == "gui/tabSuche.dds", "one extra tab")
check(names(screen.items[2][3]) == "Mühle,Spinnerei (klein),Wollgeheimnis,Wollprodukte Produktion (mittel)", "without a search: factories by name: " .. names(screen.items[2][3]))
check(hits("wollprodukte") == "Wollprodukte Produktion (mittel)", "by name: " .. hits("wollprodukte"))
check(hits("  MITTEL produktion ") == "Wollprodukte Produktion (mittel)", "words in any order")
check(hits("Wolle") == "Spinnerei (klein),Wollprodukte Produktion (mittel)", "by goods, each building once: " .. hits("Wolle"))
check(hits("78.000") == "Mühle,Wollprodukte Produktion (mittel)" and hits("78000 €") == hits("78.000") and hits("7800") == "", "by price")
check(hits("mühle") == "Mühle" and hits("MÜHLE") == "Mühle" and hits("ölsch") == "Ölscheune", "umlauts")
check(hits("mehl") == "Mühle" and hits("fliegl") == "Ölscheune" and hits("trigger stoff") == "Wollprodukte Produktion (mittel)", "recipe, maker, mod")
check(hits("geheimnis") == "" and hits("   ") == "" and hits("(") ~= nil, "hidden ones never, odd characters do no harm")
check(hits("spinnerei (klein)") == "Spinnerei (klein)", "full name")

events[1]()
ask("wolle", false)
check(shownAt == nil, "cancelled: nothing changes")
events[1](); ask("wolle", true)
check(shownAt == "2/3" and names(screen.items[2][3]) == "Spinnerei (klein),Wollprodukte Produktion (mittel)" and list.loaded and list.at == 1, "hits are shown")
check(#screen.items[2][1] == 4 and #screen.items[1][1] == 2 and built == 1, "the game's tabs are unchanged")
events[1](); ask("gibtsnicht", true)
check(info == "nichts: gibtsnicht" and shownAt == "2/3", "nothing found: says so")

shownAt = nil
events[1](); ask("mehl", true)
check(shownAt == nil and screen.currentTab == 3 and names(screen.items[2][3]) == "Mühle", "second search in the tab: new hits")

-- names on the tiles
screen.currentCategory = nil
local function cellOf()
    local price = {textSize = 20, defaultTextSize = 20, position = {0, 0}}
    price.setText = function(self, t) self.text = t end
    price.clone = function() local c = {textSize = 20, defaultTextSize = 20, setText = price.setText,
        setSize = function(self, w, h) self.size = {w, h} end, setPosition = function(self, x, y) self.position = {x, y} end} return c end
    return {absSize = {100, 100}, getAttribute = function(_, n) return n == "price" and price or nil end}, price
end
local cell, price = cellOf()
screen:setCurrentCategory(2, 1)
screen:populateCellForItemInSection(list, 1, 1, cell)
check(filled == 1 and cell.srNameLine.text == "Wollprodukte Produktion (mittel)" and price.text == nil, "name on the tile")
local line = cell.srNameLine
screen:setCurrentCategory(1, 1)
screen:populateCellForItemInSection(list, 1, 2, cell)
check(cell.srNameLine == line and line.text == "", "tile without a building: empty, the line is made once")
screen:populateCellForItemInSection({}, 1, 1, cell)
check(line.text == "", "other lists are left alone")
screen:populateCellForItemInSection(list, 1, 1, {getAttribute = function() end})
check(line.textMaxNumLines == 3 and line.textLayoutMode == "cut" and line.size[1] < 100 and line.position[2] < 0 and line.anchors[3] == 1, "small, three lines, top of the tile")

ask = nil; button.onClickCallback()
check(ask ~= nil, "the button asks as well")
closeScreen(screen); shownAt = nil; screen.currentCategory = 1
ask("wolle", true)
check(closed == 1 and shownAt == nil, "answer after closing: ignored")
ask = nil; events[1](); check(ask == nil, "closed: the key does nothing")
openScreen(screen)
check(#row.elements == 1 and #events == 2 and events.removed == "e1", "opened again: one button, one key")
g_dedicatedServer = {}; S.installed = nil; local r = ConstructionScreen.rebuildData; S.installHooks()
check(S.installed == nil and ConstructionScreen.rebuildData == r, "not on the dedicated server")

ServerRulesHidden.items[secret] = nil
S.installed = installed
TextElement = textElement
g_storeManager, g_brandManager, g_i18n, g_fillTypeManager, g_modManager, ConstructionScreen = alt.store, alt.brand, alt.i18n, alt.ft, alt.mods, alt.screen
GuiUtils, g_server, g_dedicatedServer, g_currentMission, InfoDialog, TextInputDialog = alt.gui, alt.server, alt.dedi, alt.mission, alt.info, alt.input
g_inputBinding, InputAction = alt.binding, alt.action
if alt.board == nil then ServerRulesBoardRecipes = nil else ServerRulesBoardRecipes.allRecipes = alt.recipes end
