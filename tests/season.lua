-- Seasonal curves: only flat goods, mean 1, stored line follows, everything back on delete
local function check(cond, what)
    if cond then RESULT_OK = RESULT_OK + 1 else RESULT_FAILED = RESULT_FAILED + 1; print("FAILED: " .. what) end
end
local S = ServerRulesSeason
local count = 0
for curve, list in pairs(S.CURVES) do
    local sum, low, high = 0, 9, 0
    for i = 1, 12 do sum, low, high = sum + list[i], math.min(low, list[i]), math.max(high, list[i]) end
    check(#list == 12 and math.abs(sum - 12) < 1e-6, "mean of " .. curve .. " is 1, sum " .. sum)
    check(high / low < 1.68 and high - low > 0.1, "range of " .. curve)
    check(S.GOODS[curve] ~= nil, "goods for " .. curve)
end
local seen = {}
for curve, names in pairs(S.GOODS) do
    check(S.CURVES[curve] ~= nil, "curve " .. curve)
    for name in string.gmatch(names, "%S+") do check(not seen[name], name .. " only once"); seen[name] = true; count = count + 1 end
end
check(count == 100, "100 goods, found " .. count)
local function good(name, price, factors, stored)
    local ft = {name = name, pricePerLiter = price, economy = {factors = {}, history = {}}}
    for i = 1, 12 do ft.economy.factors[i] = factors and factors[i] or 1; ft.economy.history[i] = (stored or factors and factors[i] or 1) * price end
    return ft
end
local curved = {1, 1.1, 1, 1, 0.9, 1, 1, 1, 1, 1, 1, 1}
local salad, barrel, cement, other = good("SALAD_2", 2.28), good("BARREL", 1.78, curved), good("CEMENT", 1.05), good("WHEATBAG", 1)
local cheese = good("HM_CELLARCHEESE", 3.65, curved, 1)
local broken = {name = "PAPERROLL", pricePerLiter = 3.2, economy = {factors = {1, 1}, history = {}}}
local tea = good("TEA_WINTERFRUITS", 4.67, {0.0001, 0.0001, 0.0001, 0.0001, 0.0001, 0.0001, 0.0001, 0.0001, 0.0001, 0.0001, 1.0001, 0.0001})
local list = {salad, barrel, cement, other, cheese, broken, tea}
local old = g_fillTypeManager
g_fillTypeManager = {getFillTypeByName = function(_, n) for _, f in ipairs(list) do if f.name == n then return f end end end, getFillTypes = function() return list end}
check(S.apply() == 3, "salad, cement and the tea get a curve")
check(tea.economy.factors[7] > 0.9 and tea.economy.factors[7] < 1.1, "the tea is worth something in september")
check(salad.economy.factors[5] == 1.12 and math.abs(salad.economy.history[5] - 1.12 * 2.28) < 1e-9, "salad is dear in summer, line included")
check(barrel.economy.factors[5] == 0.9 and other.economy.factors[5] == 1, "own curve and foreign goods untouched")
check(S.apply() == 0, "second call changes nothing")
for i = 1, 12 do salad.economy.history[i] = 2.28 end          -- the savegame brings the flat line back
check(S.repair() == 2, "salad and the cheese of the farm brand are repaired")
check(math.abs(salad.economy.history[1] - 0.92 * 2.28) < 1e-9 and math.abs(cheese.economy.history[2] - 1.1 * 3.65) < 1e-9, "lines on the curve")
check(S.repair() == 0, "nothing left to repair")
salad.economy.history[7] = salad.economy.history[7] * 1.01
check(S.repair() == 0, "real prices of a month stay")
local chaff = {name = "CHAFF", showOnPriceTable = false}
table.insert(list, chaff)
check(S.show() == 1 and chaff.showOnPriceTable == true and S.show() == 0, "chaff is in the price list now")
S.reset()
check(chaff.showOnPriceTable == false, "and out again")
check(tea.economy.factors[7] == 0.0001, "tea as its mod had it")
check(salad.economy.factors[5] == 1 and salad.economy.history[5] == 2.28, "back to the old values")
g_fillTypeManager = nil
check(S.apply() == 0 and S.repair() == 0, "without fill types")
g_fillTypeManager = old
