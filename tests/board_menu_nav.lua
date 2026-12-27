-- "Unser Hof" ohne Maus und mit langen Texten
local U = ServerRulesBoardMenu
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, name) end
end
local old = {g_gui = g_gui, g_inGameMenu = g_inGameMenu, g_dedicatedServer = g_dedicatedServer, TabbedMenuFrameElement = TabbedMenuFrameElement,
    GuiUtils = GuiUtils, getFilename = Utils.getFilename, FocusManager = FocusManager}
g_dedicatedServer = nil
local oldLog = ServerRules.log
ServerRules.log = function() end
local links = {}
local oldInput = InputAction
InputAction = {MENU_BACK = 1, MENU_ACTIVATE = 2, MENU_EXTRA_1 = 3, MENU_EXTRA_2 = 4, MENU_CANCEL = 5}
FocusManager = {TOP = "top", BOTTOM = "bottom", setFocus = function() end,
    linkElements = function(_, a, d, b) links[#links + 1] = {a, d, b} end}
TabbedMenuFrameElement = {new = function(_, mt) return setmetatable({}, mt) end, onGuiSetupFinished = function() end,
    onFrameOpen = function() end, onFrameClose = function() end}
GuiUtils = {getUVs = function() return {} end}
Utils.getFilename = function(f, d) return f end
g_gui = {loadProfiles = function() end, loadGui = function() end}
g_inGameMenu = {controlIDs = {}, pageSettings = {}, pageFrames = {}, exposeControlsAsFields = function() end, registerPage = function() end,
    addPageTab = function() end, rebuildTabList = function() end,
    pagingElement = {elements = {}, pages = {}, addElement = function() end, updateAbsolutePosition = function() end, updatePageMapping = function() end}}

check("page installed", U.install() == true)
local frame = g_inGameMenu.srBoardFrame
do -- looking at the mail tells the mod that keeps it, once
    local Y, m = ServerRulesToday, g_currentMission
    local oldMenu, oldFarm = m.hofMenu, m.getFarmId
    m.hofMenu, m.getFarmId = nil, function() return 1 end
    Y.reset()
    local h = Y.menu()
    local neu, told = 2, 0
    h.heute.hw = function() return { { key = "hof:hw:post", block = "lang", text = "Post", neu = neu, blatt = { { "Mai", "Brief" } } } } end
    h.ziel.hwPostGelesen = function() told = told + 1 end
    local function post()
        for _, e in ipairs(Y.page(1)) do if e.post then return e end end
    end
    frame.srDetailList = {reloadData = function() end}
    frame.setMenuButtonInfoDirty = function() end
    frame.srEntries, frame.srSelected = {post()}, 1
    check("not told before it is looked at", told == 0)
    frame:srShowDetail()
    frame.srEntries = {post()}
    frame:srShowDetail()
    check("mail seen: told once", told == 1)
    neu = 0
    check("read: no new mail", post().title == Y.page(1)[#Y.page(1)].title and post().unseen == 0)
    neu = 2
    frame.srEntries = {post()}
    frame:srShowDetail()
    check("new mail later: told again", told == 2)
    Y.reset()
    m.hofMenu, m.getFarmId = oldMenu, oldFarm
end
local sel, original = nil, 0
frame.srList = {setSelectedIndex = function(_, i) sel = i end, reloadData = function() end, shouldFocusChange = function() original = original + 1; return false end}
frame.srDetailList = {reloadData = function() end}
frame.subCategoryPaging = {getState = function() return 1 end, setTexts = function() end, setSize = function() end}
frame.srShowDetail = function() end
frame.srEntries = {{header = true, title = "A"}, {title = "eins"}, {title = "zwei"}, {header = true, title = "B"}, {title = "drei"}}

-- moving down onto a header: next entry below
frame.srSelected = 3
frame:onListSelectionChanged(frame.srList, 1, 4)
check("down over a header", sel == 5 and frame.srSelected == 5)
-- moving up onto the same header: next entry above (was: thrown back down)
sel = nil
frame:onListSelectionChanged(frame.srList, 1, 4)
check("up over a header", sel == 3 and frame.srSelected == 3)
-- up onto the first header: stays on the first entry
frame.srSelected = 2
frame:onListSelectionChanged(frame.srList, 1, 1)
check("top header keeps the first entry", sel == 2 and frame.srSelected == 2)

-- leaving the list upwards to the tabs
frame:onFrameOpen()
frame.srEntries = {{header = true, title = "A"}, {title = "eins"}, {title = "zwei"}}
frame.srSelected = 2
check("first entry + up leaves the list", frame.srList:shouldFocusChange("top") == true)
check("down stays with the list", frame.srList:shouldFocusChange("bottom") == false)
frame.srSelected = 3
check("further down + up stays in the list", frame.srList:shouldFocusChange("top") == false)
local linked = false
for _, l in ipairs(links) do if l[1] == frame.srList and l[2] == "top" and l[3] == frame.subCategoryPaging then linked = true end end
check("up leads to the tabs", linked)
original = 0
frame:onFrameOpen()
frame.srSelected = 3
frame.srList:shouldFocusChange("top")
check("opening twice does not nest", original == 1)
frame:onFrameClose()

-- long texts in table rows are wrapped instead of being cut off with "..."
local function len(s) return #(tostring(s):gsub("[\128-\191]", "")) end
local long = "Getreidem\195\188hle, B\195\164ckerei, Brauerei, Zuckerfabrik, \195\150lm\195\188hle, Molkerei, S\195\164gewerk, Spinnerei, Schneiderei, Fabrik"
local rows = {{"row", "Wo man es bekommt", long, "", "good"}, {"three", long, long, "Ernte: M\195\164rz, April, Mai, Juni, Juli, August"},
    {"header", "Was jetzt ges\195\164t werden kann", ""}, {"row", "kurz", "kurz", ""}}
local out = U.wrap(rows, 80)
local LIMIT = {row = {405, 515}, three = {365, 335, 215}, header = {710, 205}}
local fits, words = true, {}
for _, r in ipairs(out) do
    for c, w in ipairs(LIMIT[r[1]] or {}) do
        if len(r[c + 1] or "") * 17 * 0.55 > w then fits = false end
    end
    for word in string.gmatch((r[2] or "") .. " " .. (r[3] or "") .. " " .. (r[4] or ""), "%S+") do words[word] = (words[word] or 0) + 1 end
end
check("every table cell fits its column", fits)
check("no word lost", words["Schneiderei,"] == 3 and words["August"] == 1 and words["kurz"] == 2)
check("short row unchanged", out[#out] == rows[4])
check("colour kept on every part", out[1][5] == "good" and out[2][1] == "row" and out[2][5] == "good")
check("line only under the last part", out[1][6] == true and out[#out][6] == nil)

g_gui, g_inGameMenu, g_dedicatedServer, TabbedMenuFrameElement = old.g_gui, old.g_inGameMenu, old.g_dedicatedServer, old.TabbedMenuFrameElement
GuiUtils, Utils.getFilename, FocusManager = old.GuiUtils, old.getFilename, old.FocusManager
InputAction = oldInput
ServerRules.log = oldLog
