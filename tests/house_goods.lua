-- Goods a building makes and uses itself stay inside until only the recipe that makes them is on
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local H = ServerRulesHouseGoods
local FLOUR, WHEAT, BREAD, CAKE = 1, 2, 3, 4
local function line(id, inputs, outputs, direct)
    local l = {id = id, inputs = {}, outputs = {}}
    for _, ft in ipairs(inputs) do table.insert(l.inputs, {type = ft, amount = 1}) end
    for _, ft in ipairs(outputs) do table.insert(l.outputs, {type = ft, amount = 1, sellDirectly = direct}) end
    return l
end
local function building(isServer, millId, direct)
    local mill, bread, cake = line(millId or "srx_hm_mill", {WHEAT}, {FLOUR}, direct), line("bread", {FLOUR}, {BREAD}), line("cake", {FLOUR}, {CAKE})
    local pp = {isServer = isServer, productions = {mill, bread, cake}, activeProductions = {},
        outputFillTypeIdsToPallets = {[FLOUR] = {capacity = 1000}, [BREAD] = {capacity = 1000}, [CAKE] = {capacity = 1000}}}
    return pp, mill, bread, cake
end
local pp, mill, bread = building(true)
local flour = pp.outputFillTypeIdsToPallets[FLOUR]
H.update(pp)
check(pp.outputFillTypeIdsToPallets[FLOUR] == nil, "delivered flour stays while nothing is on")
check(pp.outputFillTypeIdsToPallets[BREAD] ~= nil and pp.outputFillTypeIdsToPallets[CAKE] ~= nil, "bread and cake come out as ever")
pp.activeProductions = {mill}; H.update(pp)
check(pp.outputFillTypeIdsToPallets[FLOUR] == flour, "only the mill is on: flour comes out, same pallet as before")
pp.activeProductions = {mill, bread}; H.update(pp); H.update(pp)
check(pp.outputFillTypeIdsToPallets[FLOUR] == nil, "bread needs the flour: it stays")
pp.activeProductions = {bread}; H.update(pp)
check(pp.outputFillTypeIdsToPallets[FLOUR] == nil, "only bread: flour stays")
pp.activeProductions = {mill}; H.update(pp)
check(pp.outputFillTypeIdsToPallets[FLOUR] == flour, "and out again")
local client = building(false); H.update(client)
check(client.outputFillTypeIdsToPallets[FLOUR] ~= nil, "players' computers change nothing")
local plain = building(true, "mill"); H.update(plain)
check(plain.outputFillTypeIdsToPallets[FLOUR] ~= nil, "buildings without extra recipes stay as they are")
local sold = building(true, nil, true); H.update(sold)
check(sold.outputFillTypeIdsToPallets[FLOUR] ~= nil, "goods sold directly are not held back")
local none = {isServer = true, productions = {}, activeProductions = {}}
check(pcall(H.update, none), "building without pallets")
