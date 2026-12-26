-- FS25_ServerRules - "You can also": what a farm can do but does not lose (g_currentMission.hofTun, display only).
-- Shown by other mods next to their own deadlines: the goals of the month first, then field work and stable hints
-- as listed under "Unser Hof, Zu tun". Read from the state the server last sent; nothing is sent or saved.

ServerRulesHeute = {}
local H = ServerRulesHeute

local function T(key, ...) return ServerRulesBoardData.text(key, ...) end

local STABLE = { food = true, water = true, straw = true, pickup = true }

---Rows { text, stand, ort } of one farm
function H.list(farmId)
    local state = ServerRulesBoard.clientState
    if state == nil or farmId == nil or farmId == 0 or state.farmId ~= farmId then return {} end
    local U, out = ServerRulesBoardMenu, {}
    local model = U.model(state.records)
    if model.disabled then return out end
    local ort = T("sr_board_title") .. ", " .. T("sr_board_tab_todo")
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
    local stables = {}
    for _, e in ipairs(U.entries("todo", model, true)) do
        local t = e.task
        if t ~= nil and t.key == "field" and not t.own then
            add(e.title, e.status)
        elseif t ~= nil and STABLE[t.key] and not lacking[tostring(t.args[1]) .. "\0" .. t.key] then
            stables[#stables + 1] = e
        end
    end
    for _, e in ipairs(stables) do add(e.title, e.status) end
    return out
end
