-- Mitspieler ohne Admin auf der Seite "Unser Hof": Knopf, Hinweis und der Satz unter den Regeln
local B, U, D = ServerRulesBoard, ServerRulesBoardMenu, ServerRulesBoardData
local function check(name, cond)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; table.insert(FAILS, "Mitglieder: " .. name) end
end
local oldMembers, oldRules, oldCarry = ServerRulesMembers, ServerRules, ServerRulesHandCarry
ServerRulesHandCarry = ServerRulesHandCarry or { DEFAULT_MAX_MASS = 5 }
local hofless, asked = true, 0
ServerRulesMembers = { canOfferFound = function() return hofless end, confirmFound = function() asked = asked + 1 end }

local model = U.model({})
local buttons = U.buttons("todo", nil, false, model)
check("Knopf fuer Hoflose, keine eigene Aufgabe", #buttons == 1 and buttons[1].id == "found")
buttons[1].run()
check("Knopf fragt nach", asked == 1)
check("Knopf auch auf anderen Reitern", U.buttons("stables", nil, false, model)[1].id == "found")
check("Knopf auch bei abgeschalteter Tafel", U.buttons("todo", nil, false, U.model({ { "X" } }))[1].id == "found")
local entries = U.entries("todo", model)
check("Hinweis fuer Hoflose", #entries == 1 and entries[1].title == D.text("sr_board_noFarm") and entries[1].rows[1][2] == D.text("sr_board_noFarm_text"))
hofless = false
buttons = U.buttons("todo", nil, false, model)
check("mit Hof wie bisher", #buttons == 1 and buttons[1].id == "add")
check("mit Hof kein Hinweis", #U.entries("todo", model) == 1 and U.entries("todo", model)[1].title ~= entries[1].title)

local function sentence(mem)
    ServerRules = { settings = { members = mem, board = { enabled = true } } }
    local found = {}
    for _, line in ipairs(B.serverRuleLines()) do
        if string.find(line[1], "members", 1, true) then found[#found + 1] = line[1] end
    end
    return table.concat(found, ",")
end
check("Satz alles an", sentence({ manager = true, rights = true, found = true }) == "sr_board_rule_members_mrf")
check("Satz nur Rechte", sentence({ rights = true }) == "sr_board_rule_members_r")
check("kein Satz wenn aus", sentence({}) == "" and sentence(nil) == "")

ServerRulesMembers, ServerRules, ServerRulesHandCarry = oldMembers, oldRules, oldCarry
