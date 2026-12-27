-- the tab another mod fills ("Markt"): hidden without one, its errors never break the page
local U = ServerRulesBoardMenu
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, name) end
end
local old = {g_gui = g_gui, g_inGameMenu = g_inGameMenu, g_dedicatedServer = g_dedicatedServer, TabbedMenuFrameElement = TabbedMenuFrameElement,
    GuiUtils = GuiUtils, getFilename = Utils.getFilename, FocusManager = FocusManager, InputAction = InputAction, log = ServerRules.log,
    pixel = g_pixelSizeScaledX, farm = g_currentMission.getFarmId}
g_dedicatedServer, g_pixelSizeScaledX, FocusManager = nil, 1, nil
g_currentMission.getFarmId = function() return 1 end
local logs = 0
ServerRules.log = function() logs = logs + 1 end
InputAction = {MENU_BACK = 1, MENU_ACTIVATE = 2, MENU_EXTRA_1 = 3, MENU_EXTRA_2 = 4, MENU_CANCEL = 5}
TabbedMenuFrameElement = {new = function(_, mt) return setmetatable({}, mt) end, onGuiSetupFinished = function() end,
    onFrameOpen = function() end, onFrameClose = function() end}
GuiUtils = {getUVs = function() return {} end}
Utils.getFilename = function(f) return f end
g_gui = {loadProfiles = function() end, loadGui = function() end}
g_inGameMenu = {controlIDs = {}, pageSettings = {}, pageFrames = {}, exposeControlsAsFields = function() end, registerPage = function() end,
    addPageTab = function() end, rebuildTabList = function() end,
    pagingElement = {elements = {}, pages = {}, addElement = function() end, updateAbsolutePosition = function() end, updatePageMapping = function() end}}

g_currentMission.isMasterUser = true
check("page installed", U.install() == true)
local frame = g_inGameMenu.srBoardFrame
check("the page says it takes a tab of another mod", frame.srExtraApi == 1)
frame.srList = {setSelectedIndex = function() end, reloadData = function() end}
frame.srDetailList = {reloadData = function() end}
local state, count = 1, 0
frame.subCategoryPaging = {getState = function() return state end, setState = function(_, s) state = s end,
    setTexts = function(_, t) count = #t end, setSize = function() end}
frame.subCategoryBox = {invalidateLayout = function() end, maxFlowSize = 100}
frame.subCategoryTabs = {}
for i = 1, 7 do
    frame.subCategoryTabs[i] = {visible = true, setVisible = function(t, v) t.visible = v end, setText = function(t, s) t.text = s end,
        getDescendantByName = function() return {} end}
end
frame.setMenuButtonInfoDirty = function() end
local titleText
frame.srDetailTitle = {setText = function(_, s) titleText = s end}

-- without another mod
g_currentMission.srBoardTabs = nil
frame:onFrameOpen()
check("no provider: tab hidden", frame.subCategoryTabs[5].visible == false and frame.subCategoryTabs[6].visible == true and count == 6)
state = 5
frame:updateSubCategoryPages(state)
check("no provider: the fifth arrow position is the help tab", frame.srTab == 6)
frame:srSetTab(1)

-- a mod registers after the page was built
local ran, list = 0, {
    {header = true, title = "Festpreis annehmen"},
    {key = "c1", title = "Festpreis: Gerste", status = "Nur einen", color = "warn", rows = {{"text", "Kein Risiko."}, {"kaputt"}, {"row", "Menge", 5}},
        buttons = {{id = "accept", text = "Annehmen", disabled = true, run = function() ran = ran + 1 end}}}}
g_currentMission.srBoardTabs = {ak = {title = "Markt", entries = function(farmId) return farmId == 1 and list or {} end}}
frame:srExtraChanged()
check("tab appears with its title", frame.subCategoryTabs[5].visible == true and frame.subCategoryTabs[5].text == "Markt" and count == 7)
frame:srSetTab(5)
check("tab chosen", frame.srTab == 5 and state == 5 and frame:srExtraShown() and frame.subCategoryTabs[5].getIsSelected())
check("entries of the other mod", #frame.srEntries == 2 and titleText == "Festpreis: Gerste" and frame.srSelected == 2)
check("unknown row types are dropped, numbers become text", #frame.srEntries[2].rows == 2 and frame.srEntries[2].rows[2][3] == "5")
local button = frame:getMenuButtonInfo()[2]
check("its button, grey", button ~= nil and button.text == "Annehmen" and button.disabled == true)
list[2].buttons[1].disabled = false
list[2].buttons[1].run = function() error("fremder Fehler") end
frame:srExtraChanged()
logs = 0
check("an error in the button does not reach the page", pcall(frame:getMenuButtonInfo()[2].callback) and logs == 1)
-- a disabled board does not hide the other mod's content
check("board switched off: the market stays", #U.entries("extra", {disabled = true, tasks = {}}) == 2)

-- the server tab still works behind it
frame:srSetTab(7)
check("server tab", frame.srTab == 7 and state == 7 and not frame:srExtraShown())
g_currentMission.isMasterUser = false
frame:srSetupTabs()
check("server tab for admins only", frame.subCategoryTabs[7].visible == false and frame.srTab == 1)
g_currentMission.isMasterUser = true

-- broken provider: tab gone, page fine, one log line
frame:srSetTab(5)
logs = 0
g_currentMission.srBoardTabs.ak.entries = function() error("kaputt") end
frame:srExtraChanged()
frame:srExtraChanged()
check("broken mod: tab hidden, first tab shown", frame.subCategoryTabs[5].visible == false and frame.srTab == 1 and #frame.srEntries > 0)
check("broken mod: logged once", logs == 1)
g_currentMission.srBoardTabs.ak.entries = function() return "Unsinn" end
check("nonsense instead of a list", pcall(frame.onFrameOpen, frame) and frame.subCategoryTabs[5].visible == false)
frame:onFrameClose()
check("closed page: nothing to show", not frame:srExtraShown() and pcall(frame.srExtraChanged, frame))

g_currentMission.srBoardTabs, g_currentMission.getFarmId, g_currentMission.isMasterUser = nil, old.farm, nil
g_gui, g_inGameMenu, g_dedicatedServer, TabbedMenuFrameElement = old.g_gui, old.g_inGameMenu, old.g_dedicatedServer, old.TabbedMenuFrameElement
GuiUtils, Utils.getFilename, FocusManager, InputAction = old.GuiUtils, old.getFilename, old.FocusManager, old.InputAction
ServerRules.log, g_pixelSizeScaledX = old.log, old.pixel
