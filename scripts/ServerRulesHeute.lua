-- FS25_ServerRules - "You can also": what a farm can do but does not lose (g_currentMission.hofTun, display only).
-- Shown by other mods next to their own deadlines: the goals of the month first, then field work and stable hints
-- as listed on "Hof, Heute". Read from the state the server last sent; nothing is sent or saved.

ServerRulesHeute = {}
local H = ServerRulesHeute

local function T(key, ...) return ServerRulesBoardData.text(key, ...) end

local STABLE = { food = true, water = true, straw = true, pickup = true }
H.MAX_FIELDS = 8

---Rows { text, stand, ort } of one farm
function H.list(farmId)
    local state = ServerRulesBoard.clientState
    if state == nil or farmId == nil or farmId == 0 or state.farmId ~= farmId then return {} end
    local U, out = ServerRulesBoardMenu, {}
    local model = U.model(state.records)
    if model.disabled then return out end
    local ort = T("sr_board_name") .. ", " .. T("sr_board_tab_todo")
    local function add(title, stand) out[#out + 1] = { text = title, stand = stand, ort = ort } end
    local function goal(g, module)
        if g == nil or g.done then return end
        local e = module.entry(g)
        add(e.title, e.status)
    end
    goal(model.goal, ServerRulesBoardGoal)
    for _, side in ipairs(model.sideGoals or {}) do goal(side, ServerRulesBoardGoal) end
    goal(model.common, ServerRulesBoardCommon)
    -- a lacking stable is already in the list "before sleeping" (U.offen): not a second time
    local lacking = {}
    for _, s in ipairs(model.stables) do
        for what in string.gmatch(s.missing or "", "%a+") do lacking[s.name .. "\0" .. what] = true end
    end
    local function status(t) return t.claimedBy ~= "" and T("sr_board_does", t.claimedBy) or T("sr_board_open") end
    local fields, stables = {}, {}
    for i, t in ipairs(model.tasks) do
        if t.key == "field" and t.args[2] ~= "fert" then
            fields[#fields + 1] = { t = t, order = (ServerRulesBoardFields.PRIO[t.args[2]] or 9) * 1000 + i }
        elseif STABLE[t.key] and not lacking[tostring(t.args[1]) .. "\0" .. t.key] then
            stables[#stables + 1] = t
        end
    end
    table.sort(fields, function(a, b) return a.order < b.order end)
    for i = 1, math.min(#fields, H.MAX_FIELDS) do add(U.taskTitle(fields[i].t), status(fields[i].t)) end
    for _, t in ipairs(stables) do add(U.taskTitle(t), status(t)) end
    return out
end
