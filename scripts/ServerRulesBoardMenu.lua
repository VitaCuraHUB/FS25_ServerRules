-- FS25_ServerRules - "Unser Hof": page in the game menu (client only).
-- Entries and rows are plain data (testable without GUI); the frame only shows them.

ServerRulesBoardMenu = { installed = false, MOD_DIR = g_currentModDirectory }
local U = ServerRulesBoardMenu
local B = ServerRulesBoard
local F = ServerRulesBoardFields
local TABS = { "todo", "fields", "stables", "factories", "extra", "help", "server" }
local EXTRA = 5             -- the tab another mod may fill (hidden without one)
local SERVER = 7            -- admins only
local ROW_TYPES = { text = true, header = true, row = true, three = true }

local COLORS = {
    good = { 0.22323, 0.40724, 0.00368, 1 }, warn = { 0.91, 0.45, 0.02, 1 }, bad = { 0.8, 0.06, 0.04, 1 },
    white = { 1, 1, 1, 1 }, grey = { 0.62, 0.62, 0.62, 1 }, black = { 0, 0, 0, 1 }, blue = { 0.15, 0.45, 0.85, 1 },
}

local function T(key, ...) return ServerRulesBoardData.text(key, ...) end
local function D_fill(ft) return ServerRulesBoardData.fillName(ft) end

---------------------------------------------------------------------------------------------------
-- records -> model

function U.model(records)
    local m = { tasks = {}, productions = {}, stables = {}, fields = {}, silos = {}, rules = {}, claims = {}, disabled = false }
    local p, r, last = nil, nil, nil
    for _, x in ipairs(records or {}) do
        local k = x[1]
        if k == "X" then m.disabled = true
        elseif k == "Z" then m.goal = ServerRulesBoardGoal.fromRecord(x)
        elseif k == "N" then
            local side = ServerRulesBoardGoal.sideFromRecord(x)
            if side ~= nil then
                m.sideGoals = m.sideGoals or {}
                m.sideGoals[#m.sideGoals + 1] = side
            end
        elseif k == "H" then m.guide = ServerRulesGuide.fromRecord(x)
        elseif k == "Y" then m.common = ServerRulesBoardCommon.fromRecord(x)
        elseif k == "A" then m.claims[x[2]] = { name = x[3], mine = x[4] == "1" }
        elseif k == "W" and last ~= nil then
            last.x, last.z = tonumber(x[2]), tonumber(x[3])
        elseif k == "T" then
            local args = {}
            for i = 8, #x do args[#args + 1] = x[i] end
            m.tasks[#m.tasks + 1] = { id = x[2], key = x[3], claimedBy = x[4], mine = x[5] == "1", edit = x[6] == "1",
                creator = x[7], args = args, own = x[3] == "own" }
            last = m.tasks[#m.tasks]
        elseif k == "P" then
            p = { name = x[2], state = x[3], costs = tonumber(x[4]) or 0, id = x[5], recipes = {} }
            m.productions[#m.productions + 1] = p
            last = p
        elseif k == "R" and p ~= nil then
            r = { state = x[2], outputName = x[3], inputs = {}, outputs = {} }
            p.recipes[#p.recipes + 1] = r
        elseif k == "I" and r ~= nil then
            local percent = tonumber(x[4]) or -1
            r.inputs[#r.inputs + 1] = { ft = x[2], level = x[3], percent = percent, hours = tonumber(x[5]) or -1, total = tonumber(x[6]) or tonumber(x[3]) or 0,
                low = x[7] == "1" or x[7] == nil and percent >= 0 and percent < 15, silos = {} }
        elseif k == "J" and r ~= nil and #r.inputs > 0 then
            local silos = r.inputs[#r.inputs].silos
            silos[#silos + 1] = { name = x[2] or "", level = tonumber(x[3]) or 0 }
        elseif k == "O" and r ~= nil then
            r.outputs[#r.outputs + 1] = { ft = x[2], level = x[3], percent = tonumber(x[4]) or -1 }
        elseif k == "S" then
            m.stables[#m.stables + 1] = { name = x[2], count = tonumber(x[3]) or 0, max = tonumber(x[4]) or 0,
                food = tonumber(x[5]) or -1, water = tonumber(x[6]) or -1, straw = tonumber(x[7]) or -1, missing = x[8] or "", id = x[9], infos = {} }
            last = m.stables[#m.stables]
        elseif k == "C" and #m.stables > 0 then
            local infos = m.stables[#m.stables].infos
            infos[#infos + 1] = { title = x[2], text = x[3], percent = tonumber(x[4]) or 0, out = x[5] == "1" }
        elseif k == "F" then
            local flags = x[10] or ""
            local function has(c) return string.find(flags, c, 1, true) ~= nil end
            m.fields[#m.fields + 1] = { id = x[2], name = x[3], area = tonumber(x[4]) or 0, fruit = tonumber(x[5]) or 0, state = x[6],
                percent = tonumber(x[7]) or 100, spray = tonumber(x[8]) or 0, sprayMax = tonumber(x[9]) or 2, job = x[11] or "",
                lime = has("l"), plow = has("p"), weed = has("w"), stones = has("s"), forage = has("g") }
            last = nil
        elseif k == "G" then
            m.silos[#m.silos + 1] = { name = x[2], ft = x[3], level = tonumber(x[4]) or 0 }
        elseif k == "L" then
            local line = {}
            for i = 2, #x do line[#line + 1] = x[i] end
            m.rules[#m.rules + 1] = line
        end
    end
    return m
end

----------------------------------------------------------------------------------------------------
-- "still open before sleeping" (g_currentMission.hofOffen), from the state the server last sent

function U.offen(farmId)
    local state = ServerRulesBoard.clientState
    if state == nil or farmId == nil or farmId == 0 or state.farmId ~= farmId then return {} end
    local m, list = U.model(state.records), {}
    if m.disabled then return list end
    for _, s in ipairs(m.stables) do
        local words, hungry = {}, false
        for what in string.gmatch(s.missing or "", "%a+") do
            words[#words + 1] = T("sr_board_offen_" .. what)
            hungry = hungry or what ~= "straw"
        end
        if #words > 0 then
            local text = words[#words]
            if #words > 1 then text = table.concat(words, ", ", 1, #words - 1) .. T("sr_board_offen_and") .. text end
            list[#list + 1] = { text = T("sr_board_offen_stall", s.name, text),
                folge = T(hungry and "sr_board_offen_animals" or "sr_board_offen_manure"), ort = T("sr_board_offen_ort_stalls") }
        end
    end
    for _, t in ipairs(m.tasks) do
        local a = t.args
        if t.key == "mission" and a[4] == "1" then
            local name = a[1] or ""
            if a[2] ~= nil and a[2] ~= "" then name = T("sr_board_offen_field", name, a[2]) end
            list[#list + 1] = { text = T("sr_board_offen_mission", name, a[3] or "0"),
                folge = T("sr_board_offen_nopay"), ort = T("sr_board_offen_ort_missions") }
        end
    end
    return list
end

function U.taskTitle(t)
    local a = t.args
    if t.own then return a[1] or "" end
    if t.key == "input" then return T("sr_board_task_input", D_fill(a[1]), a[2] or "") end
    if t.key == "full" then return T("sr_board_task_full", a[1] or "") end
    if t.key == "food" or t.key == "water" or t.key == "straw" then return T("sr_board_task_" .. t.key, a[1] or "") end
    if t.key == "fuel" then return T("sr_board_task_fuel", a[1] or "") end
    if t.key == "field" then
        local text, extra = T("sr_board_task_field", a[1] or "", F.jobText(a[2], a[3])), F.fruitName(a[3])
        if a[4] == "withered" then extra = T("sr_board_fstate_withered") end
        return extra ~= "" and text .. " (" .. extra .. ")" or text
    end
    if t.key == "pickup" then return T("sr_board_task_pickup", a[1] or "", a[2] or "") end
    if t.key == "repair" then return T("sr_board_task_repair", a[1] or "") end
    local text = T("sr_board_task_mission", a[1] or "")
    return (a[2] or "") ~= "" and text .. " (" .. T("sr_board_fieldName", a[2]) .. ")" or text
end

local function detailRows(t)
    local a, rows = t.args, {}
    if t.key == "food" or t.key == "water" or t.key == "straw" then
        rows[#rows + 1] = { "row", T("sr_board_level"), (a[2] or "0") .. " %" }
    elseif t.key == "fuel" then
        rows[#rows + 1] = { "row", T("sr_board_tank"), (a[2] or "0") .. " %" }
    elseif t.key == "pickup" then
        rows[#rows + 1] = { "row", T("sr_board_level"), (a[3] or "0") .. " %", nil, "warn" }
    elseif t.key == "repair" then
        rows[#rows + 1] = { "row", T("sr_board_damage"), (a[2] or "0") .. " %", nil, "bad" }
    elseif t.key == "mission" then
        if a[2] ~= nil and a[2] ~= "" then rows[#rows + 1] = { "row", T("sr_board_field"), a[2] } end
        rows[#rows + 1] = { "row", T("sr_board_progress"), (a[3] or "0") .. " %" }
    end
    return rows
end

local function color(percent)
    if percent >= 0 and percent < 15 then return "bad" end
    return nil
end

local STATE_COLOR = { running = "good", missing = "bad", full = "warn", off = "grey" }

local function farmName(farmId)
    local farm = g_farmManager ~= nil and g_farmManager:getFarmById(farmId) or nil
    return farm ~= nil and tostring(farm.name) or "-"
end

---Who is online: { name, farm, me }
function U.players()
    local list = {}
    local m = g_currentMission
    if m == nil or m.userManager == nil then return list end
    local serverUserId = m.getServerUserId ~= nil and m:getServerUserId() or nil
    for _, user in pairs(m.userManager:getUsers()) do
        local id = user:getId()
        if id ~= serverUserId or g_dedicatedServer == nil and m.playerUserId == id then
            local farm = g_farmManager ~= nil and g_farmManager:getFarmByUserId(id) or nil
            list[#list + 1] = { name = tostring(user:getNickname()), farm = farm ~= nil and farmName(farm.farmId) or "-" }
        end
    end
    return list
end

local function litres(v) return ServerRulesBoardData.thousands(tonumber(v) or 0) .. " l" end

---Rows for one raw material: own storage, silos the factory really takes from, both together and how long that lasts
function U.inputRows(rows, i)
    local reach = i.hours >= 0 and T("sr_board_hours", i.hours) or ""
    local own = litres(i.level) .. (i.percent >= 0 and " (" .. i.percent .. " %)" or "")
    local c = i.low and "bad" or nil
    if #i.silos == 0 then
        rows[#rows + 1] = { "three", T("sr_board_in", D_fill(i.ft)), own, reach, c }
        return
    end
    rows[#rows + 1] = { "three", T("sr_board_in", D_fill(i.ft)), litres(i.total), reach, c or "good" }
    rows[#rows + 1] = { "three", T("sr_board_inOwn"), own, "" }
    for _, s in ipairs(i.silos) do
        rows[#rows + 1] = { "three", T("sr_board_inSilo", s.name ~= "" and s.name or T("sr_board_silo")), litres(s.level), "" }
    end
end

---------------------------------------------------------------------------------------------------
-- tab of another mod
--
-- A mod puts g_currentMission.srBoardTabs[id] = { title = "...", entries = function(farmId) ... end }; the load order of the mods
-- does not matter, the tables are only read while the page is open. entries returns a list like U.entries:
--   { header = true, title }  or  { key, title, status, color, rows = { {type, c1, c2, c3, color} }, buttons = { {id, text, disabled, run} } }
-- Without entries the tab is hidden. Errors of the other mod never reach the page. The frame tells what it can with srExtraApi,
-- srExtraChanged() redraws it, srExtraShown() says whether the tab is on screen.

local function cleanEntry(e)
    if e.header then return { header = true, title = tostring(e.title or "") } end
    local out = { key = tostring(e.key or e.title or ""), title = tostring(e.title or ""), status = tostring(e.status or ""),
        color = e.color, rows = {}, buttons = {} }
    for _, r in ipairs(type(e.rows) == "table" and e.rows or {}) do
        if ROW_TYPES[r[1]] then
            out.rows[#out.rows + 1] = { r[1], tostring(r[2] or ""), tostring(r[3] or ""), tostring(r[4] or ""), r[5] }
        end
    end
    for _, b in ipairs(type(e.buttons) == "table" and e.buttons or {}) do
        if type(b.run) == "function" then
            out.buttons[#out.buttons + 1] = { id = tostring(b.id), text = tostring(b.text or ""), disabled = b.disabled == true, run = b.run }
        end
    end
    return out
end

---The first tab of another mod that has something to show. @return title, entries (nil = none)
function U.extraTab(farmId)
    local tabs = g_currentMission ~= nil and g_currentMission.srBoardTabs or nil
    if type(tabs) ~= "table" then return nil end
    local ids = {}
    for id in pairs(tabs) do ids[#ids + 1] = tostring(id) end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local ok, title, list = pcall(function()
            local list = {}
            for _, e in ipairs(tabs[id].entries(farmId)) do list[#list + 1] = cleanEntry(e) end
            return tostring(tabs[id].title), list
        end)
        if ok then
            if #list > 0 then return title, list end
        elseif U.extraError ~= tostring(title) then
            U.extraError = tostring(title)
            ServerRules.log("Unser Hof: Reiter %s: %s", id, U.extraError)
        end
    end
    return nil
end

-- rows another mod adds to a field (hofMenu.feld)
local function fieldExtras(rows, name)
    local h = g_currentMission ~= nil and g_currentMission.hofMenu or nil
    local list = h ~= nil and h.feld or nil
    if type(list) ~= "table" then return rows end
    local farmId = g_currentMission.getFarmId ~= nil and g_currentMission:getFarmId() or nil
    local ids = {}
    for id in pairs(list) do ids[#ids + 1] = tostring(id) end
    table.sort(ids)
    for _, id in ipairs(ids) do
        pcall(function()
            for _, pair in ipairs(list[id](farmId, tonumber(name) or name) or {}) do
                rows[#rows + 1] = { "row", tostring(pair[1] or ""), tostring(pair[2] or "") }
            end
        end)
    end
    return rows
end

---Entries of the left list for a tab; each has title, status, color, rows = { {type, c1, c2, c3, color} }
function U.entries(tab, model)
    local list = {}
    local function group(title) list[#list + 1] = { header = true, title = title } end
    local function entry(e) e.rows = e.rows or {}; list[#list + 1] = e; return e end
    if tab == "extra" then
        local _, extra = U.extraTab(g_currentMission:getFarmId())
        return extra or {}
    end
    -- the help stays readable when the board is switched off on the server
    if tab == "help" then
        list = ServerRulesGuide.entries(model)
        group(T("sr_guide_group_server"))
        local online = {}
        for _, pl in ipairs(U.players()) do online[#online + 1] = { "row", pl.name, pl.farm } end
        entry({ key = "help:online", title = T("sr_board_online"), status = T("sr_board_players", #online), rows = online })
        local rules = {}
        for _, rule in ipairs(model.rules) do
            rules[#rules + 1] = { "text", T(rule[1], tonumber(rule[2]) or rule[2]) }
        end
        entry({ key = "help:rules", title = T("sr_board_rules"), status = "", rows = rules })
        return list
    end
    -- "Heute" shows the other mods too, also with the board switched off
    if tab == "todo" then return ServerRulesToday.page(nil, model) end
    if model.disabled then
        entry({ title = T("sr_board_disabled"), status = "", rows = { { "text", T("sr_board_disabled") } } })
        return list
    end
    if tab == "fields" then
        local byId = {}
        for _, t in ipairs(model.tasks) do byId[t.id] = t end
        for _, f in ipairs(model.fields) do
            local task = f.job ~= "" and byId["a:f:" .. f.id .. ":" .. f.job] or nil
            local fruit = F.fruitName(f.fruit)
            local status = f.job ~= "" and f.job ~= "fert" and F.jobText(f.job, f.fruit) or T("sr_board_fstate_" .. f.state)
            if f.state == "withered" then status = T("sr_board_fstate_withered") end
            local c = F.STATE_COLOR[f.state] or ((f.weed or f.plow) and "warn") or nil
            if task ~= nil and task.claimedBy ~= "" then status, c = T("sr_board_does", task.claimedBy), "good" end
            entry({ key = "f:" .. f.id, title = T("sr_board_fieldName", f.name) .. (fruit ~= "" and " - " .. fruit or ""), status = status, color = c,
                task = task, field = f.name, rows = fieldExtras(F.rows(f, task, model), f.name) })
        end
        if #list == 0 then entry({ title = T("sr_board_noField"), status = "", rows = { { "text", T("sr_board_noField_text") } } }) end
    elseif tab == "factories" then
        local farmId = g_currentMission ~= nil and g_currentMission.getFarmId ~= nil and g_currentMission:getFarmId() or nil
        local new = ServerRulesBoardRecipes ~= nil and ServerRulesBoardRecipes.entries(farmId) or {}
        for _, p in ipairs(model.productions) do
            local rows = { { "row", T("sr_board_state"), T("sr_board_state_" .. p.state), nil, STATE_COLOR[p.state] },
                { "row", T("sr_board_costs"), p.state == "off" and T("sr_board_noCosts") or T("sr_board_perHour", p.costs) } }
            local names = #new > 0 and ServerRulesBoardRecipes.namesFor(new, p.id) or nil
            if names ~= nil then rows[#rows + 1] = { "text", T("sr_recipe_line", names) } end
            for _, r in ipairs(p.recipes) do
                if r.state ~= "off" then
                    local first = r.outputs[1]
                    rows[#rows + 1] = { "header", first ~= nil and D_fill(first.ft) or r.outputName, "", T("sr_board_state_" .. r.state) }
                    for _, i in ipairs(r.inputs) do
                        U.inputRows(rows, i)
                        if i.low then
                            local from = F.sourceText(i.ft, model, p.name)
                            if from ~= "" then rows[#rows + 1] = { "text", T("sr_board_getFrom", D_fill(i.ft), from) } end
                        end
                    end
                    for _, o in ipairs(r.outputs) do
                        rows[#rows + 1] = { "three", T("sr_board_out", D_fill(o.ft)), litres(o.level) .. (o.percent >= 0 and (" (" .. o.percent .. " %)") or ""), "", o.percent >= 95 and "warn" or nil }
                    end
                end
            end
            -- what else the building can make: "Flour - from wheat"
            local head = false
            for _, r in ipairs(p.recipes) do
                if r.state == "off" and #r.outputs > 0 then
                    if not head then
                        head = true
                        rows[#rows + 1] = { "header", T("sr_board_canMake"), "", "" }
                    end
                    local ins, outs = {}, {}
                    for _, i in ipairs(r.inputs) do ins[#ins + 1] = D_fill(i.ft) end
                    for _, o in ipairs(r.outputs) do outs[#outs + 1] = D_fill(o.ft) end
                    rows[#rows + 1] = { "row", table.concat(outs, ", "), #ins > 0 and T("sr_board_from", table.concat(ins, " + ")) or "" }
                end
            end
            entry({ x = p.x, z = p.z, key = "p:" .. tostring(p.id) .. ":" .. p.name, title = p.name, status = T("sr_board_state_" .. p.state), color = STATE_COLOR[p.state], rows = rows })
        end
        if #list == 0 then entry({ title = T("sr_board_noFactory"), status = "", rows = { { "text", T("sr_board_noFactory") } } }) end
        local function addGroup(title, entries)
            if #entries == 0 then return end
            group(T(title))
            for _, e in ipairs(entries) do entry(e) end
        end
        if ServerRulesBoardChains ~= nil then addGroup("sr_chain_group", ServerRulesBoardChains.entries(farmId, model)) end
        if ServerRulesBoardRecipes ~= nil then addGroup("sr_where_group", ServerRulesBoardRecipes.whereEntries(farmId)) end
        local ready, rest = {}, new
        if #new > 0 then ready, rest = ServerRulesBoardRecipes.splitHave(new, ServerRulesBoardRecipes.has(farmId, model.fields)) end
        addGroup("sr_have_group", ready)
        addGroup(#ready > 0 and "sr_have_more" or "sr_recipe_group", rest)
    elseif tab == "stables" then
        for _, s in ipairs(model.stables) do
            local rows = { { "row", T("sr_board_animals"), s.count .. " / " .. s.max } }
            for _, what in ipairs({ "food", "water", "straw" }) do
                if s[what] >= 0 then rows[#rows + 1] = { "row", T("sr_board_" .. what), s[what] .. " %", nil, color(s[what]) } end
            end
            local full = {}
            for _, info in ipairs(s.infos) do
                local text = info.out and info.text .. " (" .. info.percent .. " %)" or info.text
                rows[#rows + 1] = { "row", info.out and T("sr_board_out", info.title) or info.title, text, nil, info.out and info.percent >= 80 and "warn" or nil }
                if info.out and info.percent >= 80 then full[#full + 1] = info.title end
            end
            local lacking = {}
            for what in string.gmatch(s.missing, "[^,]+") do lacking[#lacking + 1] = T("sr_board_" .. what) end
            local status = #lacking > 0 and T("sr_board_lacks", table.concat(lacking, ", ")) 
                or #full > 0 and T("sr_board_collect", table.concat(full, ", ")) or s.count == 0 and T("sr_board_noAnimals") or T("sr_board_allGood")
            local c = #lacking > 0 and "bad" or #full > 0 and "warn" or s.count == 0 and "grey" or "good"
            entry({ x = s.x, z = s.z, key = "s:" .. tostring(s.id) .. ":" .. s.name, title = s.name, status = status, color = c, rows = rows })
        end
        if #list == 0 then entry({ title = T("sr_board_noStable"), status = "", rows = { { "text", T("sr_board_noStable") } } }) end
    else
        entry({ key = "server", title = T("sr_board_server_admin"), status = "", rows = { { "text", T("sr_board_server_text") } } })
    end
    return list
end



-- break long texts into lines of the detail list (umlauts count as one)
function U.wrap(rows, width)
    local out = {}
    for _, row in ipairs(rows) do
        if row[1] ~= "text" then
            U.wrapCells(out, row)
        else
            local line, len = "", 0
            for word in string.gmatch(row[2], "%S+") do
                local n = #(word:gsub("[\128-\191]", ""))
                if line ~= "" and len + 1 + n > width then
                    out[#out + 1] = { "text", line }
                    line, len = word, n
                else
                    len = len + n + (line ~= "" and 1 or 0)
                    line = line == "" and word or line .. " " .. word
                end
            end
            out[#out + 1] = { "text", line }
        end
    end
    return out
end

-- columns of the table rows as in gui/ServerRulesBoardFrame.xml: { width, text size, bold, upper case }
U.CELLS = { row = { { 405, 17 }, { 515, 18 } }, three = { { 365, 17 }, { 335, 18 }, { 215, 18 } },
    header = { { 710, 17, true, true }, { 205, 18 } } }

---Text width in reference pixels (without the game's measuring: a careful estimate)
function U.textWidth(text, size, bold)
    if type(getTextWidth) == "function" and g_pixelSizeScaledX ~= nil and g_pixelSizeScaledY ~= nil then
        local ok, w = pcall(function()
            if setTextBold ~= nil then setTextBold(bold == true) end
            local res = getTextWidth(size * g_pixelSizeScaledY, text)
            if setTextBold ~= nil then setTextBold(false) end
            return res / g_pixelSizeScaledX
        end)
        if ok and type(w) == "number" and w > 0 then return w end
    end
    local _, chars = string.gsub(text, "[^\128-\191]", "")
    return chars * size * (bold and 0.64 or 0.55)
end

---Splits a text at blanks so that every line fits into the column (a single long word stays whole)
function U.cellLines(text, cell)
    local function fits(s)
        if cell[4] then s = utf8ToUpper ~= nil and utf8ToUpper(s) or string.upper(s) end
        return U.textWidth(s, cell[2], cell[3]) <= cell[1]
    end
    text = tostring(text or "")
    if text == "" or fits(text) then return { text } end
    local lines, line = {}, ""
    for word in string.gmatch(text, "%S+") do
        local probe = line == "" and word or line .. " " .. word
        if line == "" or fits(probe) then
            line = probe
        else
            lines[#lines + 1] = line
            line = word
        end
    end
    lines[#lines + 1] = line
    return lines
end

---Adds a table row; long cells continue in the rows below ([6] = no line under this part)
function U.wrapCells(out, row)
    local cells = U.CELLS[row[1]]
    if cells == nil then out[#out + 1] = row return end
    local parts, n = {}, 1
    for i, cell in ipairs(cells) do
        -- a header row has its second text in the third column
        local at = (row[1] == "header" and i == 2) and 4 or i + 1
        parts[at] = U.cellLines(row[at], cell)
        n = math.max(n, #parts[at])
    end
    if n == 1 then out[#out + 1] = row return end
    for k = 1, n do
        local function part(at) return parts[at] ~= nil and parts[at][k] or "" end
        out[#out + 1] = { row[1], part(2), part(3), part(4), row[5], k < n or nil }
    end
end

---Entry to select when the page opens: from index on, no header and not the introducing line ("In the village")
function U.firstChoice(entries, index)
    local i = index
    while entries[i] ~= nil and (entries[i].header or entries[i].intro) do i = i + 1 end
    return entries[i] ~= nil and i or U.nextEntry(entries, index, 1)
end

---Next entry that is not a header, from index in direction dir (else the other way)
function U.nextEntry(entries, index, dir)
    for _, d in ipairs({ dir, -dir }) do
        local i = index
        while entries[i] ~= nil do
            if not entries[i].header then return i end
            i = i + d
        end
    end
    return index
end

---Buttons of the selected entry: { id, text, run }
function U.buttons(tab, entry, isAdmin, model)
    local list = {}
    local function add(id, key, run) list[#list + 1] = { id = id, text = T(key), run = run } end
    local hofless = U.canFound()
    if hofless then add("found", "sr_board_btn_found", function() ServerRulesMembers.confirmFound() end) end
    if tab == "todo" then
        if hofless then list[1].input = "MENU_ACTIVATE" end
        U.todayButtons(list, entry)
        return list
    end
    if tab == "extra" then
        for _, b in ipairs(entry ~= nil and entry.buttons or {}) do list[#list + 1] = b end
        return list
    end
    if model.disabled then return list end
    if tab == "factories" then
        for _, b in ipairs(entry ~= nil and entry.buttons or {}) do list[#list + 1] = b end
    end
    if tab == "fields" then
        local t = entry ~= nil and entry.task or nil
        if t ~= nil then
            if t.claimedBy == "" then add("claim", "sr_board_btn_claim", function() B.send("claim", t.id) end)
            elseif t.mine then add("release", "sr_board_btn_release", function() B.send("release", t.id) end) end
        end
    elseif tab == "server" and isAdmin then
        if U.hasRoles() then add("role", "sr_board_btn_role", U.askRole) end
        add("reload", "sr_board_btn_reload", U.reload)
        add("level", "sr_board_btn_level", U.askLevel)
    end
    if entry ~= nil and (entry.field ~= nil or entry.x ~= nil and entry.z ~= nil) then
        add("map", "sr_board_btn_map", function() U.showOnMap(entry) end)
        if U.isMarked(entry) then add("unmark", "sr_board_btn_unmark", function() U.unmark(entry) end) end
    end
    return list
end

---"Heute": [C] map, [X] the action of the row, [SPACE] go there (keys of the game: EXTRA_2, EXTRA_1, ACTIVATE)
function U.todayButtons(list, entry)
    local r = entry ~= nil and entry.today or nil
    if r == nil then return end
    if r.field ~= nil or r.x ~= nil and r.z ~= nil then
        list[#list + 1] = { id = "map", text = T("sr_board_btn_map"), input = "MENU_EXTRA_2", run = function() U.showOnMap(entry) end }
        if U.isMarked(entry) then
            list[#list + 1] = { id = "unmark", text = T("sr_board_btn_unmark"), input = "MENU_CANCEL", run = function() U.unmark(entry) end }
        end
    end
    local claim = entry.claim
    if r.aktion ~= nil then
        list[#list + 1] = { id = "action", text = r.aktion.text, disabled = r.aktion.disabled, input = "MENU_EXTRA_1", run = r.aktion.run }
    elseif (entry.block == "muss" or entry.block == "lohnt") and r.key:sub(1, 4) == "hof:" and r.task == nil then
        if claim == nil then
            list[#list + 1] = { id = "claim", text = T("sr_board_btn_claim"), input = "MENU_EXTRA_1",
                run = function() B.send("claim", r.key, r.text) end }
        elseif claim.mine then
            list[#list + 1] = { id = "release", text = T("sr_board_btn_release"), input = "MENU_EXTRA_1",
                run = function() B.send("release", r.key) end }
        end
    end
    local h = g_currentMission ~= nil and g_currentMission.hofMenu or nil
    local go = h ~= nil and r.ziel ~= nil and h.ziel ~= nil and h.ziel[r.ziel] or nil
    if type(go) == "function" then
        list[#list + 1] = { id = "go", text = T("sr_today_go"), input = "MENU_ACTIVATE", run = go }
    end
end

---A player without a farm may found one (switch of the server)
function U.canFound()
    return ServerRulesMembers ~= nil and ServerRulesMembers.canOfferFound()
end

function U.hasRoles()
    local rules = ServerRulesRoles ~= nil and ServerRulesRoles.getRules ~= nil and ServerRulesRoles.getRules() or nil
    return rules ~= nil and rules.roles ~= nil and #rules.roles > 0
end

local function vehicleName(vehicle)
    local ok, name = pcall(function() return vehicle.getFullName ~= nil and vehicle:getFullName() or vehicle:getName() end)
    return ok and tostring(name) or nil
end

---map symbol of the game next to a place. Only symbols that are already on the map: own ones without a building
-- broke the drawing of the whole map once (29.11.2026).
-- @param kind "vehicle", "mission", "building" or nil (everything)
-- @param name name of the vehicle: it may have moved since the server looked
function U.hotspotAt(x, z, kind, name)
    local m = g_currentMission
    local best, bestDistance = nil, nil
    local function try(hotspot, radius)
        if type(hotspot) ~= "table" or hotspot.getWorldPosition == nil then return end
        local ok, hx, hz = pcall(hotspot.getWorldPosition, hotspot)
        if not ok or type(hx) ~= "number" or type(hz) ~= "number" then return end
        local d = (hx - x) * (hx - x) + (hz - z) * (hz - z)
        if d < radius * radius and (bestDistance == nil or d < bestDistance) then best, bestDistance = hotspot, d end
    end
    local vehicles = m.vehicleSystem ~= nil and m.vehicleSystem.vehicles or {}
    if kind == "vehicle" and name ~= nil then
        for _, vehicle in pairs(vehicles) do
            if vehicle.getMapHotspot ~= nil and vehicleName(vehicle) == name then try(vehicle:getMapHotspot(), 1000) end
        end
        if best ~= nil then return best end
    end
    if kind == nil or kind == "building" then
        -- a person or a drop-off point of Hofwirtschaft with its own symbol is meant before the building behind it
        if type(m.hofSymbol) == "function" then
            local ok, own = pcall(m.hofSymbol, x, z)
            if ok and type(own) == "table" and own.getWorldPosition ~= nil then return own end
        end
        for _, placeable in pairs(m.placeableSystem ~= nil and m.placeableSystem.placeables or {}) do
            local spec = placeable.spec_hotspots
            for _, hotspot in pairs(spec ~= nil and spec.mapHotspots or {}) do try(hotspot, 80) end
        end
    end
    if kind == nil or kind == "vehicle" then
        for _, vehicle in pairs(vehicles) do
            if vehicle.getMapHotspot ~= nil then try(vehicle:getMapHotspot(), 80) end
        end
    end
    if kind == nil or kind == "mission" then
        for _, mission in pairs(g_missionManager ~= nil and g_missionManager.missions or {}) do
            try(mission.mapHotspot, 80)
            for _, hotspot in pairs(type(mission.mapHotspots) == "table" and mission.mapHotspots or {}) do try(hotspot, 80) end
        end
    end
    return best
end

local TASK_KIND = { repair = "vehicle", fuel = "vehicle", mission = "mission" }

---Is this entry the marked place of the map?
function U.isMarked(entry)
    if entry.field ~= nil then return F.isMarked(entry.field) end
    local mark = U.marked
    return mark ~= nil and mark.key == U.key(entry) and g_currentMission.currentMapTargetHotspot == mark.hotspot
end

function U.unmark(entry)
    if entry.field ~= nil then F.removeMark() else g_currentMission:setMapTargetHotspot(nil) end
    U.marked = nil
    if B.onClientState ~= nil then B.onClientState() end -- the button goes away
end

---Marks the place of an entry. @return x, z, hotspot (all nil = no such place)
function U.mark(entry)
    local m = g_currentMission
    if entry.field ~= nil then
        if m.setMapTargetHotspot == nil then return nil end
        U.marked = nil
        local hotspot, x, z = F.setMark(entry.field)
        return x, z, hotspot
    end
    if entry.x == nil or entry.z == nil then return nil end
    local t = entry.task
    local kind = t ~= nil and TASK_KIND[t.key] or "building"
    local hotspot = U.hotspotAt(entry.x, entry.z, kind, kind == "vehicle" and t.args[1] or nil)
    if hotspot == nil then return entry.x, entry.z, nil end
    F.removeMark()
    if m.setMapTargetHotspot ~= nil and m.currentMapTargetHotspot ~= hotspot then m:setMapTargetHotspot(hotspot) end
    U.marked = { key = U.key(entry), hotspot = hotspot }
    local x, z = hotspot:getWorldPosition()
    return x, z, hotspot
end

---Opens the map page of the game menu. @return the page or nil
function U.openMap()
    local menu = g_inGameMenu
    local page = menu ~= nil and menu.pageMapOverview or nil
    if page == nil or page.ingameMap == nil then return nil end
    if menu.currentPage ~= page and menu.goToPage ~= nil then menu:goToPage(page) end
    if menu.currentPage ~= page and menu.openMapOverview ~= nil then menu:openMapOverview() end
    return menu.currentPage == page and page or nil
end

U.MAP_ZOOM = 3

---Moves the map page to a place and shows what is there
function U.centerMap(page, x, z, hotspot)
    local map = page.ingameMap
    if map.zoom ~= nil then pcall(map.zoom, map, 0, U.MAP_ZOOM) end
    if hotspot ~= nil and hotspot.isa ~= nil and page.setMapSelectionItem ~= nil then
        for _, class in ipairs({ PlaceableHotspot or false, VehicleHotspot or false, NPCHotspot or false }) do
            if class and hotspot:isa(class) then pcall(page.setMapSelectionItem, page, hotspot) break end
        end
    end
    if hotspot == nil and page.aiTargetMapHotspot ~= nil then
        -- no symbol here: use the pin of the page itself (the page takes it away when it closes)
        local m, pin = g_currentMission, page.aiTargetMapHotspot
        pcall(function()
            m:removeMapHotspot(pin)
            pin:setWorldPosition(x, z)
            m:addMapHotspot(pin)
        end)
    end
    if map.setCenterToWorldPosition ~= nil then
        map:setCenterToWorldPosition(x, z)
    else
        map:panToHotspot({ getWorldPosition = function() return x, z end })
    end
end

-- a notification would be hidden behind the menu
local function say(key, ...)
    if InfoDialog ~= nil and InfoDialog.show ~= nil then InfoDialog.show(T(key, ...)) else B.showNotice({ key, ... }) end
end

---Opens the map at the place of the entry and marks it
function U.showOnMap(entry)
    local x, z, hotspot = U.mark(entry)
    if type(x) ~= "number" or type(z) ~= "number" then return say("sr_board_map_none") end
    local ok, page = pcall(U.openMap)
    local done = false
    if ok and page ~= nil then
        local err
        done, err = pcall(U.centerMap, page, x, z, hotspot)
        if not done then ServerRules.log("Unser Hof: Karte: %s", tostring(err)) end
    end
    if not done then say(hotspot ~= nil and "sr_board_map_on" or "sr_board_map_none", entry.title) end
end

function U.askRole()
    local farms, names = {}, {}
    for _, farm in pairs(g_farmManager:getFarms()) do
        if B.isRealFarm(farm.farmId) then
            farms[#farms + 1] = farm
            names[#names + 1] = tostring(farm.name)
        end
    end
    OptionDialog.show(function(i)
        if i ~= nil and farms[i] ~= nil then ServerRulesMenu.chooseRole(farms[i]) end
    end, T("sr_board_title"), T("sr_board_btn_role"), names)
end

function U.reload()
    if g_server ~= nil then
        ServerRulesRoles.runAdminAction("reload", 0, "", nil)
    elseif g_client ~= nil then
        g_client:getServerConnection():sendEvent(ServerRulesAdminEvent.new("reload", 0, ""))
    end
end

function U.askLevel()
    OptionDialog.show(function(i)
        if i == 1 then ServerRulesMenu.levelBuilding() elseif i == 2 then ServerRulesMenu.levelUndo() end
    end, T("sr_board_title"), T("sr_board_btn_level"), { T("sr_board_level_do"), T("sr_board_level_undo") })
end

---------------------------------------------------------------------------------------------------
-- frame

local function setText(e, text) if e ~= nil then e:setText(tostring(text or "")) end end

local function paint(e, c)
    if e == nil or e.setTextColor == nil then return end
    e:setTextColor(c[1], c[2], c[3], c[4])
    e.textSelectedColor, e.textFocusedSelectedColor, e.textHighlightedSelectedColor = c, c, c
    e.textHighlightedColor, e.textFocusedColor = c, c
end

local function createFrame()
    local cls = {}
    local mt = Class(cls, TabbedMenuFrameElement)
    local frame = TabbedMenuFrameElement.new(nil, mt)
    frame.name = "srBoardFrame"
    frame.srTab, frame.srEntries, frame.srRows, frame.srSelected = 1, {}, {}, 1
    frame.srButtons = { { inputAction = InputAction.MENU_BACK } }
    frame.srVisible = { 1, 2, 3, 4, 6 }        -- tabs shown, in the order of the paging arrows
    frame.srExtraApi = 1

    local function farmId()
        return g_currentMission:getFarmId()
    end

    function cls:getNumberOfSections() return 1 end
    function cls:getTitleForSectionHeader() return "" end
    function cls:getNumberOfItemsInSection(list)
        if list == self.srDetailList then return #self.srRows end
        return #self.srEntries
    end
    function cls:getCellTypeForItemInSection(list, section, index)
        if list == self.srDetailList then
            local row = self.srRows[index]
            return row ~= nil and row[1] or "text"
        end
        local e = self.srEntries[index]
        if e ~= nil and e.header then return "group" end
        return "entry"
    end

    function cls:populateCellForItemInSection(list, section, index, cell)
        if list == self.srDetailList then
            local row = self.srRows[index] or { "text", "" }
            local c1, c2, c3 = cell:getAttribute("c1"), cell:getAttribute("c2"), cell:getAttribute("c3")
            local c = row[5] ~= nil and COLORS[row[5]] or nil
            setText(c1, row[2]); setText(c2, row[3]); setText(c3, row[4])
            local line = cell:getAttribute("line")
            if line ~= nil and line.setVisible ~= nil then line:setVisible(row[6] ~= true) end
            if row[1] == "text" then paint(c1, c or COLORS.grey)
            elseif row[1] == "header" then paint(c1, COLORS.good); paint(c3, COLORS.grey)
            else paint(c1, COLORS.grey); paint(c2, c or COLORS.white); paint(c3, c or COLORS.white) end
            return
        end
        local e = self.srEntries[index] or { title = "" }
        if e.header then
            local head = cell:getAttribute("group")
            setText(head, e.title)
            paint(head, e.color ~= nil and COLORS[e.color] or COLORS.good)
            return
        end
        setText(cell:getAttribute("title"), e.title)
        local status = cell:getAttribute("status")
        setText(status, e.status)
        if status ~= nil then
            local c = e.color ~= nil and COLORS[e.color] or COLORS.grey
            status:setTextColor(c[1], c[2], c[3], c[4])
            status.textSelectedColor, status.textFocusedSelectedColor = COLORS.black, COLORS.black
            status.textHighlightedSelectedColor = COLORS.black
        end
        -- "until when" or the amount, on the right of the same line
        local right = cell:getAttribute("right")
        setText(right, e.right)
        if right ~= nil then
            local c = e.color ~= nil and COLORS[e.color] or COLORS.grey
            right:setTextColor(c[1], c[2], c[3], c[4])
            right.textSelectedColor, right.textFocusedSelectedColor = COLORS.black, COLORS.black
            right.textHighlightedSelectedColor = COLORS.black
        end
    end

    function cls:onListSelectionChanged(list, section, index)
        if list == self.srDetailList then return end
        local e = self.srEntries[index]
        if e ~= nil and e.header then
            -- go on in the direction of the movement (up over a header must not throw back down)
            local nxt = U.nextEntry(self.srEntries, index, index >= self.srSelected and 1 or -1)
            pcall(function() self.srList:setSelectedIndex(nxt) end)
            index = nxt
        end
        if index ~= self.srSelected then
            self.srSelected = index
            self.srSelectedKey = U.key(self.srEntries[index])
            self:srShowDetail()
        end
    end

    function cls:srReload()
        local state = B.clientState
        -- never show the records of another farm (player changed the farm)
        local records = (state ~= nil and state.farmId == farmId()) and state.records or {}
        self.srModel = U.model(records)
        if TABS[self.srTab] == "todo" then
            self.srEntries = ServerRulesToday.page(farmId()) -- asks all mods, also this one
        else
            self.srEntries = U.entries(TABS[self.srTab], self.srModel)
        end
        local sel = nil
        for i, e in ipairs(self.srEntries) do
            if not e.header and U.key(e) == self.srSelectedKey then sel = i break end
        end
        sel = sel or U.firstChoice(self.srEntries, math.min(self.srSelected, math.max(1, #self.srEntries)))
        self.srSelected, self.srSelectedKey = sel, U.key(self.srEntries[sel])
        self.srList:reloadData(true)
        pcall(function() self.srList:setSelectedIndex(sel) end)
        self:srShowDetail()
    end

    function cls:srShowDetail()
        local e = self.srEntries[self.srSelected] or { title = "", status = "", rows = {} }
        setText(self.srDetailTitle, e.title)
        setText(self.srDetailStatus, (e.right or "") ~= "" and e.right or e.status)
        self.srRows = U.wrap(e.rows or {}, 80)
        self.srDetailList:reloadData(true)
        local buttons = { { inputAction = InputAction.MENU_BACK } }
        local inputs = { InputAction.MENU_ACTIVATE, InputAction.MENU_EXTRA_1, InputAction.MENU_EXTRA_2, InputAction.MENU_CANCEL }
        local isAdmin = g_currentMission.isMasterUser == true
        for i, b in ipairs(U.buttons(TABS[self.srTab], e, isAdmin, self.srModel or { disabled = false })) do
            local input = b.input ~= nil and InputAction[b.input] or inputs[i]
            if input ~= nil then
                buttons[#buttons + 1] = { inputAction = input, text = b.text, disabled = b.disabled, callback = function()
                    local ok, err = pcall(b.run)
                    if not ok then ServerRules.log("Unser Hof: Knopf %s: %s", b.id, tostring(err)) end
                end }
            end
        end
        self.srButtons = buttons
        self:setMenuButtonInfoDirty()
        if e.post then ServerRulesToday.seeMail(e) end -- last: the answer may draw the page again
    end

    function cls:getMenuButtonInfo() return self.srButtons end

    function cls:srChangeTab(i)
        if i < 1 or i > #TABS then i = 1 end
        if self.srTab ~= i then
            self.srTab, self.srSelected, self.srSelectedKey = i, 1, nil
            self:srReload()
        end
    end
    function cls:srSetTab(i)
        for position, tab in ipairs(self.srVisible) do
            if tab == i then pcall(function() self.subCategoryPaging:setState(position, true) end) end
        end
        self:srChangeTab(i)
    end
    function cls:onClickTab1() self:srSetTab(1) end
    function cls:onClickTab2() self:srSetTab(2) end
    function cls:onClickTab3() self:srSetTab(3) end
    function cls:onClickTab4() self:srSetTab(4) end
    function cls:onClickTab5() self:srSetTab(5) end
    function cls:onClickTab6() self:srSetTab(6) end
    function cls:onClickTab7() self:srSetTab(7) end
    function cls:updateSubCategoryPages(state)
        local i = tonumber(state) or 1
        if self.subCategoryPaging.getState ~= nil then i = self.subCategoryPaging:getState() or i end
        self:srChangeTab(self.srVisible[i] or 1)
    end

    function cls:srSetupTabs()
        local title = U.extraTab(farmId())
        local texts = {}
        self.srExtraTitle = title
        self.srVisible = {}
        for i = 1, #TABS do
            local tab = self.subCategoryTabs[i]
            local visible = tab ~= nil and (i ~= EXTRA or title ~= nil) and (i ~= SERVER or g_currentMission.isMasterUser == true)
            if tab ~= nil then
                local function selected() return self.srTab == i end
                local bg = tab:getDescendantByName("background")
                if bg ~= nil then bg.getIsSelected = selected end
                tab.getIsSelected = selected
                if i == EXTRA and title ~= nil and title ~= T("sr_board_tab_market") and tab.setText ~= nil then tab:setText(title) end
                if tab.setVisible ~= nil then tab:setVisible(visible) end
            end
            if visible then
                self.srVisible[#self.srVisible + 1] = i
                texts[#texts + 1] = tostring(#texts + 1)
            end
        end
        if title == nil and self.srTab == EXTRA or self.srTab == SERVER and g_currentMission.isMasterUser ~= true then self.srTab, self.srSelected, self.srSelectedKey = 1, 1, nil end
        self.subCategoryBox:invalidateLayout()
        self.subCategoryPaging:setTexts(texts)
        self.subCategoryPaging:setSize(self.subCategoryBox.maxFlowSize + 140 * g_pixelSizeScaledX)
        for position, tab in ipairs(self.srVisible) do
            if tab == self.srTab then pcall(function() self.subCategoryPaging:setState(position) end) end
        end
    end

    function cls:srExtraShown()
        return self.srOpen == true and self.srTab == EXTRA
    end

    ---the other mod has news: show or hide its tab and draw it again
    function cls:srExtraChanged()
        if not self.srOpen then return end
        local ok, err = pcall(function()
            local title = U.extraTab(farmId())
            local wasExtra = self.srTab == EXTRA
            if title ~= self.srExtraTitle then self:srSetupTabs() end
            if wasExtra or title ~= nil and self.srTab == EXTRA then self:srReload() end
        end)
        if not ok then ServerRules.log("Unser Hof: Anzeige: %s", tostring(err)) end
    end

    function cls:onGuiSetupFinished()
        TabbedMenuFrameElement.onGuiSetupFinished(self)
        for _, list in ipairs({ self.srList, self.srDetailList }) do
            list:setDataSource(self)
            list:setDelegate(self)
        end
    end

    function cls:onFrameOpen()
        TabbedMenuFrameElement.onFrameOpen(self)
        pcall(function() self:srSetupTabs() end)
        local function reload()
            local ok, err = pcall(self.srReload, self)
            if not ok then ServerRules.log("Unser Hof: Anzeige: %s", tostring(err)) end
        end
        self.srOpen = true
        B.onClientState = reload
        B.send("open")
        reload()
        pcall(function() self:srListExit() end)
        pcall(function() FocusManager:setFocus(self.srList) end)
    end

    -- d-pad "up" on the first entry leaves the list (to the tabs); otherwise the header above throws the
    -- selection straight back and the tabs cannot be reached without a mouse
    function cls:srListExit()
        local list = self.srList
        if list == nil or FocusManager == nil then return end
        if not list.srExit then
            list.srExit = true
            local original = list.shouldFocusChange
            list.shouldFocusChange = function(l, direction, ...)
                if direction == FocusManager.TOP and (self.srSelected or 1) <= U.nextEntry(self.srEntries, 1, 1) then return true end
                if original ~= nil then return original(l, direction, ...) end
                return true
            end
        end
        if FocusManager.linkElements ~= nil and self.subCategoryPaging ~= nil then
            FocusManager:linkElements(list, FocusManager.TOP, self.subCategoryPaging)
        end
    end

    function cls:onFrameClose()
        TabbedMenuFrameElement.onFrameClose(self)
        self.srOpen = false
        B.onClientState = nil
    end

    return frame
end

function U.key(e)
    if e == nil then return nil end
    return e.task ~= nil and e.task.id or e.key or e.title
end

-- the page goes in front of the settings (which stay last)
local function moveBefore(menu, frame, anchor)
    if anchor == nil then return end
    local function move(list, pick)
        local from, to = nil, nil
        for i, item in ipairs(list) do
            local el = pick(item)
            if el == frame then from = i end
            if el == anchor then to = i end
        end
        if from == nil or to == nil or from == to then return end
        local item = table.remove(list, from)
        if from < to then to = to - 1 end
        table.insert(list, to, item)
    end
    move(menu.pagingElement.elements, function(x) return x end)
    move(menu.pagingElement.pages, function(x) return x.element end)
    if menu.pageFrames ~= nil then move(menu.pageFrames, function(x) return x end) end
end

-- the pages Hof, Auftraege, Buero (and the funding page of an older Hofwirtschaft) side by side
U.PAGE_ORDER = { "srBoardFrame", "akbBookFrame", "hwMenuFrame", "hwFoerderFrame" }

---Moves the pages of the other mods behind "Hof". Never while a screen is open, never with updatePages().
-- @return true if something was moved
function U.orderPages()
    local menu = g_inGameMenu
    if g_dedicatedServer ~= nil or menu == nil or menu.srBoardFrame == nil then return false end
    if g_gui == nil or g_gui.currentGui ~= nil then return false end
    local paging = menu.pagingElement
    if paging == nil or menu.pageFrames == nil then return false end
    local current = paging.pages[paging.currentPageIndex or 0]
    local moved = false
    local function move(list, pick)
        local function at(frame)
            for i, item in ipairs(list) do
                if pick(item) == frame then return i end
            end
        end
        local anchor = menu.srBoardFrame
        for i = 2, #U.PAGE_ORDER do
            local frame = menu[U.PAGE_ORDER[i]]
            local from, to = frame ~= nil and at(frame) or nil, at(anchor)
            if from ~= nil and to ~= nil then
                if from ~= to + 1 then
                    local item = table.remove(list, from)
                    table.insert(list, at(anchor) + 1, item)
                    moved = true
                end
                anchor = frame
            end
        end
    end
    move(paging.elements, function(x) return x end)
    move(paging.pages, function(x) return x.element end)
    move(menu.pageFrames, function(x) return x end)
    if not moved then return false end
    -- the page that was open last stays the same one
    for i, page in ipairs(paging.pages) do
        if page == current then paging.currentPageIndex = i end
    end
    paging:updateAbsolutePosition()
    paging.neuterPageUpdates = true
    paging:updatePageMapping()
    paging.neuterPageUpdates = false
    menu:rebuildTabList()
    ServerRules.log("Menueseiten Hof, Auftraege, Buero nebeneinander")
    return true
end

function U.install()
    if g_dedicatedServer ~= nil or g_gui == nil then return false end
    local menu = g_inGameMenu
    if menu == nil or menu.srBoardFrame ~= nil then return menu ~= nil end
    local dir = U.MOD_DIR
    g_gui:loadProfiles(dir .. "gui/boardProfiles.xml")
    local frame = createFrame()
    g_gui:loadGui(dir .. "gui/ServerRulesBoardFrame.xml", "srBoardFrame", frame, true)
    if menu.controlIDs ~= nil then menu.controlIDs["srBoardFrame"] = nil end
    menu.srBoardFrame = frame
    menu.pagingElement:addElement(frame)
    menu:exposeControlsAsFields("srBoardFrame")
    pcall(moveBefore, menu, frame, menu.pageSettings)
    menu.pagingElement:updateAbsolutePosition()
    menu.pagingElement:updatePageMapping()
    menu:registerPage(frame, nil, function() return true end)
    menu:addPageTab(frame, Utils.getFilename("gui/boardIcon.dds", dir), GuiUtils.getUVs({ 0, 0, 1024, 1024 }))
    pcall(moveBefore, menu, frame, menu.pageSettings)
    menu:rebuildTabList()
    U.installed = true
    ServerRules.log("Menueseite Unser Hof eingehaengt")
    return true
end
