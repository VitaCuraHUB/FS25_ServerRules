-- FS25_ServerRules - "Unser Hof": the farm's own fields. Server: what is on them and what is next
-- (measured at a grid of points on each field, read only). Client: texts, sowing calendar, map mark.

ServerRulesBoardFields = {
    GRID = 2,        -- points per side of the middle: 2 = 5 x 5 points
    MAX_TODO = 8,    -- fields listed on "To do", the rest is on the page "Fields"
    MAX_CROPS = 16,  -- lines of the sowing calendar
}
local F = ServerRulesBoardFields
local D = ServerRulesBoardData

-- order of urgency; fertilizing never appears on "To do" (it is a bonus, not a must)
F.PRIO = { harvest = 1, haulm = 2, weed = 3, sow = 4, stones = 5, lime = 6, plow = 7, till = 8, fert = 9 }

---------------------------------------------------------------------------------------------------
-- server

---State of one point: ready | prep | withered | cut | catch | grow | empty
function F.classify(desc, growth)
    if desc == nil or growth == nil or growth <= 0 then return "empty" end
    if desc.getIsCatchCrop ~= nil and desc:getIsCatchCrop() == true then
        return desc:getIsGrowing(growth) and "grow" or "catch"
    end
    if desc:getIsPreparable(growth) then return "prep" end
    if desc:getIsHarvestReady(growth) then return "ready" end
    if desc:getIsWithered(growth) then return "withered" end
    if desc:getIsCut(growth) then return "cut" end
    if desc:getIsGrowing(growth) then return "grow" end
    return "cut" -- mulched, destroyed: nothing to harvest any more
end

local function info(name)
    local mi = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    return mi ~= nil and mi[name] == true
end

local function maxSpray()
    local system = g_currentMission.fieldGroundSystem
    local v = system ~= nil and FieldDensityMap ~= nil and system:getMaxValue(FieldDensityMap.SPRAY_LEVEL) or 2
    return tonumber(v) or 2
end

---Is there any crop that can be sown this month?
function F.canSow()
    return #F.crops() > 0
end

---Crops that can be sown in the running month (same result on server and client)
function F.crops()
    local list = {}
    local m = g_currentMission
    if m == nil or m.environment == nil or g_fruitTypeManager == nil then return list end
    for _, desc in ipairs(g_fruitTypeManager:getFruitTypes()) do
        if desc.allowsSeeding then
            local ok, can = pcall(desc.getIsPlantableInPeriod, desc, m.missionInfo.growthMode, m.environment.currentPeriod)
            if ok and can then list[#list + 1] = desc end
        end
    end
    return list
end

---Measures a field; nil if nothing could be read
function F.measure(field, state)
    local half = math.sqrt(math.max(field:getAreaHa() or 0, 0.05) * 10000) * 0.45
    local n = F.GRID
    local count, points = {}, 0
    local sum = { spray = 0, lime = 0, plow = 0, weed = 0, stones = 0, forage = 0, stubble = 0 }
    for ix = -n, n do
        for iz = -n, n do
            local x, z = field.posX + ix / n * half, field.posZ + iz / n * half
            if g_farmlandManager:getFarmlandIdAtWorldPosition(x, z) == field.farmland.id then
                state:update(x, z)
                if state.isValid ~= false and state.groundType ~= FieldGroundType.NONE then
                    local desc = g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex)
                    local class = F.classify(desc, state.growthState)
                    local key = class .. ":" .. (class == "empty" and 0 or state.fruitTypeIndex)
                    count[key] = (count[key] or 0) + 1
                    points = points + 1
                    sum.spray = sum.spray + (state.sprayLevel or 0)
                    if (state.limeLevel or 1) == 0 then sum.lime = sum.lime + 1 end
                    if (state.plowLevel or 1) == 0 then sum.plow = sum.plow + 1 end
                    if (state.weedState or 0) >= 3 and state.weedState <= 6 then sum.weed = sum.weed + 1 end
                    -- 1..3 = small to big; hidden stones read as 0 (checked in the game, the map holds values one higher)
                    if (state.stoneLevel or 0) >= 1 then sum.stones = sum.stones + 1 end
                    if class == "grow" and desc:getIsHarvestable(state.growthState) then sum.forage = sum.forage + 1 end
                    if state.groundType == FieldGroundType.STUBBLE_TILLAGE then sum.stubble = sum.stubble + 1 end
                end
            end
        end
    end
    if points == 0 then return nil end
    -- a rest that is still ripe counts (half harvested field), otherwise the most frequent state
    local best, bestN = nil, 0
    for key, c in pairs(count) do
        local class = string.match(key, "^[^:]+")
        local weight = ((class == "ready" or class == "prep") and c / points >= 0.08) and c + 1000 or c
        if weight > bestN or (weight == bestN and key < best) then best, bestN = key, weight end
    end
    local class, fruit = string.match(best, "^([^:]+):(%d+)$")
    local maximum = maxSpray()
    return {
        state = class, fruit = tonumber(fruit) or 0, percent = math.floor(count[best] / points * 100 + 0.5),
        spray = math.min(maximum, math.floor(sum.spray / points + 0.5)), sprayMax = maximum,
        lime = info("limeRequired") and sum.lime / points >= 0.5,
        plow = info("plowingRequiredEnabled") and sum.plow / points >= 0.5,
        weed = info("weedsEnabled") and sum.weed / points >= 0.2,
        stones = info("stonesEnabled") and sum.stones / points >= 0.2,
        forage = sum.forage / points >= 0.5,
        stubble = sum.stubble / points >= 0.5,
    }
end

---What comes next on the field (key of F.PRIO) or nil
function F.job(f, regrows, canSow)
    if f.state == "ready" then return "harvest" end
    if f.state == "prep" then return "haulm" end
    if f.state == "grow" or (f.state == "cut" and regrows) then
        if f.weed and f.state == "grow" then return "weed" end
        if f.spray < f.sprayMax then return "fert" end
        return nil
    end
    if f.plow then return "plow" end
    if f.state ~= "empty" then return f.lime and "lime" or "till" end
    if f.stones then return "stones" end
    if f.lime then return "lime" end
    return canSow and "sow" or nil
end

---All fields of a farm, sorted by number
function F.collect(farmId)
    local list = {}
    if g_fieldManager == nil or g_farmlandManager == nil or FieldState == nil then return list end
    local state, canSow = FieldState.new(), F.canSow()
    for _, field in pairs(g_fieldManager.fields or {}) do
        pcall(function()
            if field.farmland == nil or g_farmlandManager:getFarmlandOwner(field.farmland.id) ~= farmId then return end
            local f = F.measure(field, state)
            if f == nil then return end
            f.id, f.name, f.area = field:getId(), tostring(field:getName()), field:getAreaHa() or 0
            local desc = f.fruit > 0 and g_fruitTypeManager:getFruitTypeByIndex(f.fruit) or nil
            f.job = F.job(f, desc ~= nil and desc.regrows == true, canSow)
            f.pos = { x = math.floor(field.posX / 10 + 0.5) * 10, z = math.floor(field.posZ / 10 + 0.5) * 10 }
            list[#list + 1] = f
        end)
    end
    table.sort(list, function(a, b)
        local x, y = tonumber(a.name) or a.id, tonumber(b.name) or b.id
        if x ~= y then return x < y end
        return a.id < b.id
    end)
    return list
end

function F.taskId(f) return "a:f:" .. tostring(f.id) .. ":" .. f.job end

---Fields that turned ripe since the last look: "42, 43" or nil. known = { [field id] = state }
function F.newlyReady(list, known)
    local names = {}
    for _, f in ipairs(list) do
        local before = known[f.id]
        if f.state == "ready" and before ~= nil and before ~= "ready" then names[#names + 1] = f.name end
        known[f.id] = f.state
    end
    if #names == 0 then return nil end
    local more = #names > 8
    while #names > 8 do table.remove(names) end
    return table.concat(names, ", ") .. (more and ", ..." or "")
end

---------------------------------------------------------------------------------------------------
-- client

local function T(key, ...) return D.text(key, ...) end

function F.fruitName(index)
    index = tonumber(index) or 0
    if index <= 0 or g_fruitTypeManager == nil then return "" end
    local ft = g_fruitTypeManager:getFillTypeByFruitTypeIndex(index)
    if ft ~= nil then return tostring(ft.title or ft.name) end
    local desc = g_fruitTypeManager:getFruitTypeByIndex(index)
    return desc ~= nil and tostring(desc.name) or ""
end

local GRASS = { GRASS = true, MEADOW = true }

---"harvest" is "mow" for grass
function F.jobKey(job, fruit)
    if job == "harvest" and g_fruitTypeManager ~= nil then
        local desc = g_fruitTypeManager:getFruitTypeByIndex(tonumber(fruit) or 0)
        if desc ~= nil and GRASS[desc.name] then return "mow" end
    end
    return job
end

function F.jobText(job, fruit)
    if job == nil or job == "" then return T("sr_board_job_none") end
    return T("sr_board_job_" .. F.jobKey(job, fruit))
end

---Months in which a crop is harvested, the next ones first: "Jul, Aug"
function F.harvestMonths(desc)
    local m = g_currentMission
    if desc == nil or m == nil or m.environment == nil or g_i18n == nil or g_i18n.formatPeriod == nil then return "" end
    local names = {}
    for i = 0, 11 do
        local period = (m.environment.currentPeriod - 1 + i) % 12 + 1
        local ok, can = pcall(desc.getIsHarvestableInPeriod, desc, m.missionInfo.growthMode, period)
        if ok and can then
            names[#names + 1] = g_i18n:formatPeriod(period, true)
            if #names == 3 then break end
        elseif #names > 0 then
            break
        end
    end
    return table.concat(names, ", ")
end

---Who on the farm uses the crop: names of the factories, short
function F.usedBy(fruitIndex, model)
    local ft = tostring(g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitIndex) or "-")
    local names, seen = {}, {}
    for _, p in ipairs(model.productions or {}) do
        for _, r in ipairs(p.recipes) do
            for _, i in ipairs(r.inputs) do
                if tostring(i.ft) == ft and not seen[p.name] then
                    seen[p.name] = true
                    names[#names + 1] = p.name
                end
            end
        end
    end
    return table.concat(names, ", ")
end

---Rows "what can be sown now", crops for the own factories first
function F.sowRows(model)
    if model.sowRows ~= nil then return model.sowRows end -- the same for every field of the page
    local list = {}
    for _, desc in ipairs(F.crops()) do
        list[#list + 1] = { name = F.fruitName(desc.index), used = F.usedBy(desc.index, model), 
            months = F.harvestMonths(desc), catch = desc.getIsCatchCrop ~= nil and desc:getIsCatchCrop() == true }
    end
    table.sort(list, function(a, b)
        if (a.used ~= "") ~= (b.used ~= "") then return a.used ~= "" end
        return a.name < b.name
    end)
    local rows = { { "header", T("sr_board_sowNow"), "", "" } }
    for i, c in ipairs(list) do
        if i > F.MAX_CROPS then
            rows[#rows + 1] = { "text", T("sr_board_sowMore", #list - F.MAX_CROPS) }
            break
        end
        rows[#rows + 1] = { "three", c.name, c.used ~= "" and T("sr_board_sowFor", c.used) or "", 
            c.catch and T("sr_board_catch") or c.months ~= "" and T("sr_board_harvestIn", c.months) or "",
            c.used ~= "" and "good" or nil }
    end
    if #list == 0 then rows[#rows + 1] = { "text", T("sr_board_sowNothing") } end
    model.sowRows = rows
    return rows
end

---Where the farm gets a good from: { name, text, amount } - own factories, silos and fields
function F.sources(ft, model, exceptName)
    ft = tostring(ft)
    local list, seen = {}, {}
    for _, p in ipairs(model.productions or {}) do
        if p.name ~= exceptName and not seen[p.name] then
            for _, r in ipairs(p.recipes) do
                for _, o in ipairs(r.outputs) do
                    if tostring(o.ft) == ft and not seen[p.name] then
                        seen[p.name] = true
                        local amount = tonumber(o.level) or 0
                        list[#list + 1] = { name = p.name, amount = amount,
                            text = amount > 0 and D.thousands(amount) .. " l" or T("sr_board_makesIt", T("sr_board_state_" .. p.state)) }
                    end
                end
            end
        end
    end
    for _, g in ipairs(model.silos or {}) do
        if tostring(g.ft) == ft then list[#list + 1] = { name = g.name, amount = g.level, text = D.thousands(g.level) .. " l" } end
    end
    for _, f in ipairs(model.fields or {}) do
        if f.fruit > 0 and (f.state == "ready" or f.state == "prep" or f.state == "grow")
            and tostring(g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(f.fruit) or "-") == ft then
            list[#list + 1] = { name = T("sr_board_fieldName", f.name), amount = 0, text = T("sr_board_fstate_" .. f.state) }
        end
    end
    return list
end

---Is the good a crop from a field?
function F.isCrop(ft)
    if g_fruitTypeManager == nil then return false end
    for _, desc in ipairs(g_fruitTypeManager:getFruitTypes()) do
        if desc.allowsSeeding and tostring(g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(desc.index) or "-") == tostring(ft) then return true end
    end
    return false
end

function F.sourceRows(ft, model, exceptName)
    local rows = { { "header", T("sr_board_whereFrom", D.fillName(ft)), "", "" } }
    for _, s in ipairs(F.sources(ft, model, exceptName)) do
        rows[#rows + 1] = { "row", s.name, s.text, nil, s.amount > 0 and "good" or nil }
    end
    if #rows == 1 then rows[2] = { "text", T(F.isCrop(ft) and "sr_board_sourceField" or "sr_board_sourceNone") } end
    return rows
end

function F.sourceText(ft, model, exceptName)
    local parts = {}
    for i, s in ipairs(F.sources(ft, model, exceptName)) do
        if i <= 3 then parts[i] = s.name .. " (" .. s.text .. ")" end
    end
    return table.concat(parts, ", ")
end

F.STATE_COLOR = { ready = "good", prep = "good", withered = "bad" }

---Detail rows of a field; task = the job on it (or nil)
function F.rows(f, task, model)
    local rows = {}
    local function row(key, text, c) rows[#rows + 1] = { "row", T(key), text, nil, c } end
    local state = T("sr_board_fstate_" .. f.state)
    if (f.state == "ready" or f.state == "prep") and f.percent < 95 then state = T("sr_board_restOf", state, f.percent) end
    row("sr_board_state", state, F.STATE_COLOR[f.state])
    row("sr_board_next", F.jobText(f.job, f.fruit))
    if task ~= nil and task.claimedBy ~= "" then row("sr_board_doneBy", task.claimedBy, "good") end
    row("sr_board_area", (string.gsub(string.format("%.2f ha", f.area), "%.", T("sr_board_comma"))))
    if f.state == "grow" or f.state == "ready" or f.state == "prep" then
        row("sr_board_spray", T("sr_board_sprayOf", f.spray, f.sprayMax))
    end
    if f.weed then row("sr_board_weed", T("sr_board_yes"), "warn") end
    if f.lime then row("sr_board_lime", T("sr_board_needed"), "warn") end
    if f.plow then row("sr_board_plow", T("sr_board_needed"), "warn") end
    if f.stones then row("sr_board_stones", T("sr_board_yes"), "warn") end
    if f.state == "grow" then
        local desc = g_fruitTypeManager ~= nil and g_fruitTypeManager:getFruitTypeByIndex(f.fruit) or nil
        local months = F.harvestMonths(desc)
        if months ~= "" then row("sr_board_harvestTime", months) end
        if f.forage then row("sr_board_forage", T("sr_board_yes")) end
    end
    if f.job ~= nil and f.job ~= "" then
        rows[#rows + 1] = { "text", "" }
        rows[#rows + 1] = { "text", T("sr_board_fhelp_" .. (f.state == "catch" and "catch" or F.jobKey(f.job, f.fruit))) }
    end
    if f.state == "empty" or f.state == "withered" or f.state == "catch" or (f.state == "cut" and f.job ~= "fert" and f.job ~= "") then
        for _, r in ipairs(F.sowRows(model)) do rows[#rows + 1] = r end
    end
    return rows
end

---The game's own symbol for a field (used by it for field contracts). One at a time.
-- @return hotspot (or nil), field (or nil)
function F.hotspot(fieldName)
    if g_fieldManager == nil then return nil end
    for _, field in pairs(g_fieldManager.fields or {}) do
        if tostring(field:getName()) == fieldName then
            if AbstractFieldMissionHotspot == nil then return nil, field end
            local hotspot = AbstractFieldMissionHotspot.new()
            hotspot:setField(field)
            hotspot.srField = fieldName
            return hotspot, field
        end
    end
    return nil
end

function F.removeMark()
    local m, h = g_currentMission, F.mark
    F.mark = nil
    if h == nil then return end
    if m ~= nil then
        if m.currentMapTargetHotspot == h then m:setMapTargetHotspot(nil) end
        m:removeMapHotspot(h)
    end
    if h.delete ~= nil then h:delete() end
end

function F.isMarked(fieldName)
    return F.mark ~= nil and F.mark.srField == fieldName and g_currentMission.currentMapTargetHotspot == F.mark
end

---Marks a field. @return hotspot (or nil), x, z of the field (or nil)
function F.setMark(fieldName)
    local m = g_currentMission
    if not F.isMarked(fieldName) then
        F.removeMark()
        local h, field = F.hotspot(fieldName)
        if h == nil then return nil, field ~= nil and field.posX or nil, field ~= nil and field.posZ or nil end
        h.srX, h.srZ = field.posX, field.posZ
        F.mark = h
        m:addMapHotspot(h)
        m:setMapTargetHotspot(h)
    end
    local x, z = F.mark.srX, F.mark.srZ
    if type(x) ~= "number" or type(z) ~= "number" then x, z = F.mark:getWorldPosition() end
    return F.mark, x, z
end
