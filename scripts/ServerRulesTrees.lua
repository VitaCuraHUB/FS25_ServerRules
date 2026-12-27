-- FS25_ServerRules - planted trees grow faster (0.26.0)
--
-- The game gives every tree species a number of hours per growth stage (maps_treeTypes.xml#growthTimeHours, 208 to 576).
-- With one day per month a sapling needs four to ten years. This switch divides the hours, on the server only: the
-- server lets the trees grow and sends every new stage to the players. The number of stages and the wood stay the same.
--
-- <trees growthFactor="3" minHours="432"/>
--   growthFactor = so many times faster (1 to 20, default 1 = as in the game)
--   minHours     = no species is grown up in fewer hours in total (432 = 18 months with one day per month), so that quick
--                  species do not become a money machine. Species that are quicker in the game keep their own time.
-- Trees that are already growing when the savegame is loaded wait at most one new stage time for their next stage.

ServerRulesTrees = {}
ServerRulesTrees.original = setmetatable({}, {__mode = "k"})   -- tree type -> hours per stage as in the game
ServerRulesTrees.lastFactor = nil

---Reads <trees .../> (called from ServerRulesSettings.load). nil if not set.
function ServerRulesTrees.readSettings(xml, key)
    local factor = getXMLFloat(xml, key .. "#growthFactor")
    if factor == nil then
        return nil
    end
    return {factor = math.max(1, math.min(20, factor)), minHours = math.max(0, getXMLFloat(xml, key .. "#minHours") or 0)}
end

---Hours per stage: hours = as in the game, steps = number of growth steps until the tree is grown up
function ServerRulesTrees.hours(hours, steps, factor, minHours)
    if steps <= 0 then
        return hours
    end
    local total = hours * steps
    return math.max(total / factor, math.min(total, minHours or 0)) / steps
end

local function treeTypes()
    local m = g_treePlantManager
    return m ~= nil and (m.indexToTreeType or m.treeTypes) or nil
end

---Server: sets the hours of all species, shortens the wait of trees that are growing. Returns species, trees.
function ServerRulesTrees.apply()
    if g_server == nil then
        return 0, 0
    end
    local s = ServerRules.settings ~= nil and ServerRules.settings.trees or nil
    local factor, minHours = s ~= nil and s.factor or 1, s ~= nil and s.minHours or 0
    if factor == 1 and ServerRulesTrees.lastFactor == nil then
        return 0, 0                                    -- never switched on: nothing is touched
    end
    local species, trees = 0, 0
    for _, t in pairs(treeTypes() or {}) do
        local hours = ServerRulesTrees.original[t] or tonumber(t.growthTimeHours)
        if hours ~= nil and hours > 0 and type(t.stages) == "table" and #t.stages > 1 then
            ServerRulesTrees.original[t] = hours
            t.growthTimeHours = ServerRulesTrees.hours(hours, #t.stages - 1, factor, minHours)
            species = species + 1
        end
    end
    local data = g_treePlantManager ~= nil and g_treePlantManager.treesData or nil
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    if data ~= nil and type(data.growingTrees) == "table" and env ~= nil and env.getMonotonicHour ~= nil then
        local now = env:getMonotonicHour()
        for _, tree in ipairs(data.growingTrees) do
            local t = (treeTypes() or {})[tree.treeType]
            local hours = t ~= nil and tonumber(t.growthTimeHours) or nil
            if hours ~= nil and tree.nextGrowthTargetHour ~= nil and tree.nextGrowthTargetHour > now + hours then
                tree.nextGrowthTargetHour = now + hours
                trees = trees + 1
            end
        end
    end
    if ServerRulesTrees.lastFactor ~= factor then
        ServerRulesTrees.lastFactor = factor
        ServerRules.log("Baumwachstum: Faktor %s, mindestens %d Stunden bis ausgewachsen (%d Arten, %d wachsende Baeume angepasst)",
            tostring(factor), minHours, species, trees)
    end
    return species, trees
end

---Map unloaded: hours as in the game again
function ServerRulesTrees.reset()
    for t, hours in pairs(ServerRulesTrees.original) do
        t.growthTimeHours = hours
    end
    ServerRulesTrees.original = setmetatable({}, {__mode = "k"})
    ServerRulesTrees.lastFactor = nil
end
