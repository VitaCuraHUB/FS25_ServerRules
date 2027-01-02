-- FS25_ServerRules - "Hof, Heute": one list for what must be done, what earns money and what is a bonus.
-- Player PC only. Other mods add their lines through g_currentMission.hofMenu (api 1, see README). Nothing is sent or
-- saved here; the old lists hofOffen and hofTun of mods without hofMenu are still shown (block "lohnt").

ServerRulesToday = {}
local Y = ServerRulesToday
local B = ServerRulesBoard
local D = ServerRulesBoardData
local F = ServerRulesBoardFields
local function T(key, ...) return D.text(key, ...) end

Y.BLOCKS = { "muss", "lohnt", "dorf", "lang" }
Y.COLOR = { muss = "warn", lohnt = "good", dorf = "blue", lang = "grey", post = "grey" }
Y.MAX = { lohnt = 6 } -- the village board is never cut: every note with its button has to be reachable
Y.ORDER = { "sr", "ak", "hw", "hwBrett" }
-- the old lists of the same mods: not read again for a mod that uses hofMenu
Y.OLD = { serverRules = "sr", auftragsketten = "ak", hofwirtschaft = "hw" }
Y.POST_MAX = 60
Y.JOIN_MIN_MS, Y.JOIN_MAX_MS = 8000, 60000      -- the one message after joining
Y.MONTH_WAIT_MS, Y.MONTH_SETTLE_MS = 40000, 5000 -- the one message of a new month (the server looks every 30 s)
Y.MONTH_LINES_MS, Y.MONTH_MAX_MS = 35000, 60000  -- with hofMenu.monat: earliest without new goals, latest at all

local REVIER = { feld = true, tiere = true, beide = true }
local ROW_TYPES = { text = true, header = true, row = true, three = true }

function Y.reset()
    Y.post = {}          -- messages of this session, newest first: { text, unread }
    Y.joined, Y.joinTime, Y.joinLook = false, 0, 0
    Y.month, Y.window = nil, nil
    Y.failed = {}        -- provider id -> logged
    Y.busy = false
    Y.seen = 0           -- new mail of another mod that it was already told about
end
Y.reset()

---The row is already labelled "Sonst": "sonst verfaellt ..." drops its first word there (also sheets of other mods)
local function withoutElse(text)
    local t = tostring(text)
    for _, word in ipairs({ "sonst ", "otherwise ", "or else " }) do
        if string.lower(string.sub(t, 1, #word)) == word then return string.sub(t, #word + 1) end
    end
    return t
end

---------------------------------------------------------------------------------------------------
-- the shared table of the mods: whoever comes first creates it, everybody only adds

function Y.menu()
    local m = g_currentMission
    if m == nil then return nil end
    m.hofMenu = m.hofMenu or {}
    local h = m.hofMenu
    h.api = h.api or 1
    h.heute, h.ziel, h.feld, h.hoerer = h.heute or {}, h.ziel or {}, h.feld or {}, h.hoerer or {}
    h.monat = h.monat or {}
    return h
end

---a mod has new data: every listener draws again
function Y.neu(id)
    local h = Y.menu()
    if h == nil or Y.busy then return end
    Y.busy = true
    for _, listener in ipairs(h.hoerer) do pcall(listener, id) end
    Y.busy = false
end

-- own data already redraws the page (B.onClientState)
local function onNews(id)
    if id ~= "sr" and B.onClientState ~= nil then pcall(B.onClientState) end
end

function Y.register()
    local h = Y.menu()
    if h == nil then return end
    h.heute.sr = Y.provider
    h.neu = Y.neu
    if Y.hooked ~= h then
        h.hoerer[#h.hoerer + 1] = onNews
        Y.hooked = h
    end
    for name, tab in pairs({ srFields = 2, srStables = 3, srFactories = 4, srHelp = 6 }) do
        h.ziel[name] = function() Y.goTo(tab) end
    end
end

---jump to a tab of the page "Hof"
function Y.goTo(tab)
    local menu = g_inGameMenu
    local frame = menu ~= nil and menu.srBoardFrame or nil
    if frame == nil then return end
    if menu.currentPage ~= frame and menu.goToPage ~= nil then menu:goToPage(frame) end
    frame:srSetTab(tab)
end

---------------------------------------------------------------------------------------------------
-- the rows of this mod

local STAND = { pickup = "%s %%", repair = "sr_today_damage", fuel = "sr_today_tank" }
local HARVEST = { harvest = true, mow = true, haulm = true }

local function copy(rows)
    local out = {}
    for _, r in ipairs(rows or {}) do out[#out + 1] = r end
    return out
end

local function claimAction(t)
    if t.claimedBy == "" then
        return { text = T("sr_board_btn_claim"), run = function() B.send("claim", t.id) end }
    elseif t.mine then
        return { text = T("sr_board_btn_release"), run = function() B.send("release", t.id) end }
    end
    return nil
end

local function place(tab) return T("sr_board_name") .. ", " .. T(tab) end

local function goalSide(kind)
    if kind == "wood" or kind == "forest" or kind == "winterwood" or kind == "stone" or kind == "garden" then return "feld" end
    if kind == "animals" or kind == "fish" or kind == "honey" or kind == "products" then return "tiere" end
    return "beide"
end

local NEXT = { ["next:acker"] = "feld", ["next:stall"] = "tiere" }

---Rows of hofMenu out of one model (records of the own farm)
function Y.rows(model)
    local out = {}
    if model.disabled then return out end
    local U = ServerRulesBoardMenu
    local function add(r) out[#out + 1] = r return r end
    local function sheet(what, ...)
        local rows = { { T("sr_today_what"), what } }
        local more = { ... }
        for i = 1, #more, 2 do
            local value = more[i + 1]
            if value ~= nil and more[i] == "sr_today_else" then value = withoutElse(value) end
            if value ~= nil then rows[#rows + 1] = { T(more[i]), value } end
        end
        return rows
    end
    local byStable = {}
    for _, t in ipairs(model.tasks) do
        if t.key == "food" or t.key == "water" or t.key == "straw" then byStable[t.id] = t end
    end
    -- stables that lack something (only what the stable knows is ever reported)
    for _, s in ipairs(model.stables) do
        local words, hungry, task = {}, false, nil
        for what in string.gmatch(s.missing or "", "%a+") do
            words[#words + 1] = T("sr_board_offen_" .. what)
            hungry = hungry or what ~= "straw"
            task = task or byStable["a:st:" .. tostring(s.id) .. ":" .. what]
        end
        if #words > 0 then
            local lacking = table.concat(words, ", ")
            local folge = T(hungry and "sr_board_offen_animals" or "sr_board_offen_manure")
            local more = {}
            for what in string.gmatch(s.missing or "", "%a+") do more[#more + 1] = { "text", T("sr_board_help_" .. what) } end
            add({ key = "hof:sr:stall:" .. tostring(s.id) .. ":" .. s.name, block = "muss", revier = "tiere", text = T("sr_today_stall", s.name, lacking),
                rechts = T("sr_today_beforeSleep"), folge = folge, x = s.x, z = s.z, ziel = "srStables", mehr = more, task = task,
                wer = task ~= nil and task.claimedBy ~= "" and task.claimedBy or nil, aktion = task ~= nil and claimAction(task) or nil,
                ort = place("sr_board_tab_stables"),
                blatt = sheet(T("sr_today_fill", lacking), "sr_today_until", T("sr_today_beforeSleep"), "sr_today_else", folge) })
        end
    end
    local fieldByName = {}
    for _, f in ipairs(model.fields) do fieldByName[f.name] = f end
    local hints = {}
    local chains = g_currentMission ~= nil and g_currentMission.hofMenu ~= nil and g_currentMission.hofMenu.heute ~= nil
        and g_currentMission.hofMenu.heute.ak ~= nil
    for _, t in ipairs(model.tasks) do
        local a = t.args
        local title = U.taskTitle(t)
        local r = { key = "hof:sr:" .. tostring(t.id), block = "lohnt", text = title, x = t.x, z = t.z, task = t,
            wer = t.claimedBy ~= "" and t.claimedBy or nil, aktion = claimAction(t) }
        if t.own or t.key == "food" or t.key == "water" or t.key == "straw" then
            r = nil -- own tasks are gone from the page; stables are above
        elseif t.key == "field" then
            if a[2] == "fert" then
                r = nil
            elseif HARVEST[a[2]] then
                local f = fieldByName[a[1]]
                r.revier, r.field, r.ziel, r.ort = "feld", a[1], "srFields", place("sr_board_tab_fields")
                r.rechts = F.jobText(a[2], a[3])
                r.blatt = sheet(title)
                r.mehr = f ~= nil and F.rows(f, t, model) or { { "text", T("sr_board_fhelp_" .. tostring(a[2])) } }
            else
                hints[#hints + 1] = { "text", title }
                r = nil
            end
        elseif t.key == "mission" then
            -- contracts of the chain mod are reported by that mod itself
            if a[5] == "1" and chains then
                r = nil
            else
                r.revier = (a[2] or "") ~= "" and "feld" or "beide"
                r.ort = T(a[5] == "1" and "sr_today_ortRunningAk" or "sr_board_offen_ort_missions")
                if a[4] == "1" then
                    r.block, r.rechts, r.folge = "muss", T("sr_today_today"), T("sr_board_offen_nopay")
                    r.blatt = sheet(title, "sr_today_until", r.rechts, "sr_today_else", r.folge)
                else
                    r.rechts = (a[3] or "0") .. " %"
                    r.blatt = sheet(title, "sr_today_state", r.rechts)
                end
                r.mehr = { { "text", T("sr_board_help_mission") } }
            end
        else
            local more = { { "text", T("sr_board_help_" .. t.key) } }
            if t.key == "input" then
                -- processing belongs to the animals side; wood comes from the field side (as in goalSide)
                local isWood = g_fillTypeManager ~= nil and g_fillTypeManager.getFillTypeNameByIndex ~= nil
                    and g_fillTypeManager:getFillTypeNameByIndex(tonumber(a[1]) or 0) == "WOOD"
                r.revier = isWood and "feld" or "tiere"
                r.ziel, r.ort, r.rechts = "srFactories", place("sr_board_tab_factories"), T("sr_today_missing")
                for _, row in ipairs(F.sourceRows(a[1], model, a[2])) do more[#more + 1] = row end
            elseif t.key == "full" then
                r.revier, r.ziel, r.ort, r.rechts = "tiere", "srFactories", place("sr_board_tab_factories"), T("sr_today_full")
            elseif t.key == "pickup" then
                r.revier, r.ziel, r.ort, r.rechts = "tiere", "srStables", place("sr_board_tab_stables"), (a[3] or "0") .. " %"
            else
                r.revier, r.rechts = "beide", T(STAND[t.key] or "sr_today_damage", a[2] or "0")
            end
            r.blatt = sheet(title, "sr_today_state", r.rechts)
            r.mehr = more
        end
        if r ~= nil then add(r) end
    end
    -- field care without damage: one grey line
    if #hints > 0 then
        local text = #hints == 1 and T("sr_today_hintOne") or T("sr_today_hints", #hints)
        add({ key = "hof:sr:hinweis:felder", block = "lang", revier = "feld", text = text, ziel = "srFields", ort = place("sr_board_tab_fields"),
            blatt = sheet(text), mehr = hints })
    end
    -- where the farm could grow next (field, animals). Work, needs and goals have their own line already
    local start = { [T("sr_next_field")] = true, [T("sr_next_animals")] = true }
    local own = B.clientState ~= nil and B.clientState.farmId or nil
    if own == nil and g_currentMission ~= nil and g_currentMission.getFarmId ~= nil then own = g_currentMission:getFarmId() end
    local chains = ServerRulesBoardChains
    for _, e in ipairs(chains ~= nil and chains.nextLines(model, own) or {}) do
        local side = NEXT[e.key]
        if side ~= nil and (e.status or "") ~= "" and (#(e.rows or {}) > 0 or start[e.status]) then
            add({ key = "hof:sr:" .. e.key, block = "lang", revier = side, text = e.status, x = e.x, z = e.z, mehr = copy(e.rows),
                blatt = sheet(e.status, "sr_today_else", T("sr_today_nothingHappens")) })
        end
    end
    -- the goals of the month, counted and paid as before
    local last = model.guide ~= nil and model.guide.brett == true -- with the village board no goal follows
    local function goal(g, module, key, revier, money)
        local e = module.entry(g, last)
        add({ key = key, block = "dorf", revier = revier, text = e.title, rechts = g.done and T("sr_goal_reached") or money,
            ort = place("sr_board_tab_todo"), mehr = copy(e.rows),
            blatt = sheet(e.title, "sr_today_state", e.status, "sr_today_until", not g.done and T("sr_today_monthEnd") or nil,
                "sr_today_else", not g.done and T("sr_today_nothingHappens") or nil) })
    end
    if model.goal ~= nil then
        goal(model.goal, ServerRulesBoardGoal, "hof:sr:ziel:1", goalSide(model.goal.kind), T("sr_goal_money", D.thousands(model.goal.reward)))
    end
    for i, side in ipairs(model.sideGoals or {}) do
        goal(side, ServerRulesBoardGoal, "hof:sr:ziel:" .. (i + 1) .. ":" .. side.kind, goalSide(side.kind), T("sr_goal_money", D.thousands(side.reward)))
    end
    if model.common ~= nil then
        goal(model.common, ServerRulesBoardCommon, "hof:sr:ziel:alle", "beide", T("sr_goal_money", D.thousands(model.common.pot)))
    end
    return out
end

---hofMenu provider of this mod. nil = no state of the server yet for this farm
function Y.provider(farmId)
    if farmId == nil or farmId == 0 then return {} end
    local state = B.clientState
    if state == nil or state.farmId ~= farmId then return nil end
    return Y.rows(ServerRulesBoardMenu.model(state.records))
end

---------------------------------------------------------------------------------------------------
-- collect all providers

local function str(v) if v == nil then return nil end return tostring(v) end

-- only known fields are read: a provider may be older or newer
local function clean(r, id)
    if type(r) ~= "table" or r.text == nil or tostring(r.text) == "" then return nil end
    local out = { text = tostring(r.text), key = str(r.key) or ("hof:" .. id .. ":" .. tostring(r.text)),
        block = str(r.block), revier = REVIER[r.revier] and r.revier or nil, rechts = str(r.rechts), ort = str(r.ort),
        ziel = str(r.ziel), wer = str(r.wer), folge = str(r.folge), kurz = str(r.kurz), x = tonumber(r.x), z = tonumber(r.z), field = str(r.field),
        task = type(r.task) == "table" and r.task or nil, neu = r.neu, besonders = r.besonders == true, from = id,
        blatt = {}, mehr = {} }
    if out.block ~= "post" then
        local known = false
        for _, block in ipairs(Y.BLOCKS) do known = known or out.block == block end
        if not known then out.block = "lohnt" end
    end
    if out.key == "hof:hw:post" then out.block = "post" end
    for _, pair in ipairs(type(r.blatt) == "table" and r.blatt or {}) do
        if type(pair) == "table" then out.blatt[#out.blatt + 1] = { tostring(pair[1] or ""), tostring(pair[2] or "") } end
    end
    for _, row in ipairs(type(r.mehr) == "table" and r.mehr or {}) do
        if type(row) == "table" and ROW_TYPES[row[1]] then
            out.mehr[#out.mehr + 1] = { row[1], tostring(row[2] or ""), tostring(row[3] or ""), tostring(row[4] or ""), row[5] }
        end
    end
    local a = r.aktion
    if type(a) == "table" and type(a.run) == "function" then
        out.aktion = { text = tostring(a.text or ""), disabled = a.disabled == true, run = a.run }
    end
    return out
end

local function sortedIds(list, first)
    local ids, seen = {}, {}
    for _, id in ipairs(first or {}) do
        if list[id] ~= nil then ids[#ids + 1], seen[id] = id, true end
    end
    local rest = {}
    for id in pairs(list) do
        if not seen[id] then rest[#rest + 1] = tostring(id) end
    end
    table.sort(rest)
    for _, id in ipairs(rest) do ids[#ids + 1] = id end
    return ids
end

-- the mods take turns, so that none fills all places of a block; collective lines ("9 offers") come last
local function merge(mods, out)
    local own, last, more = {}, {}, true
    for m, rows in ipairs(mods) do
        own[m] = {}
        for _, r in ipairs(rows) do
            local list = r.key:sub(-9) == ":angebote" and last or own[m]
            list[#list + 1] = r
        end
    end
    local i = 0
    while more do
        i, more = i + 1, false
        for _, rows in ipairs(own) do
            if rows[i] ~= nil then more, out[#out + 1] = true, rows[i] end
        end
    end
    for _, r in ipairs(last) do out[#out + 1] = r end
end

---All rows of a farm: { blocks = { muss, lohnt, dorf, lang }, post = {}, ready, brett }
-- @param model records of the page itself instead of asking the provider of this mod (nil = ask it)
function Y.collect(farmId, model)
    local out = { blocks = { muss = {}, lohnt = {}, dorf = {}, lang = {} }, post = {}, ready = true, brett = false }
    local h = Y.menu()
    if h == nil then return out end
    h.heute.sr = h.heute.sr or Y.provider
    out.brett = h.heute.hwBrett ~= nil
    local seen, sources = {}, {}
    for _, block in ipairs(Y.BLOCKS) do sources[block] = { of = {} } end
    local function take(rows, id)
        for _, raw in ipairs(rows) do
            local ok, r = pcall(clean, raw, id)
            if ok and r ~= nil and not seen[r.key] then
                seen[r.key] = true
                if r.block == "post" then
                    out.post[#out.post + 1] = r
                else -- the order of each mod stays
                    local mods = sources[r.block]
                    if mods.of[id] == nil then
                        mods.of[id] = {}
                        mods[#mods + 1] = mods.of[id]
                    end
                    table.insert(mods.of[id], r)
                end
            end
        end
    end
    local function broken(id, err)
        out.ready = false
        if not Y.failed[id] then
            Y.failed[id] = true
            ServerRules.log("Unser Hof: Heute, %s: %s", id, tostring(err))
        end
    end
    local function ask(id, fn)
        local ok, rows = pcall(fn, farmId)
        if not ok then broken(id, rows)
        elseif rows == nil then out.ready = false
        elseif type(rows) ~= "table" then broken(id, "keine Liste")
        else return rows end
        return nil
    end
    for _, id in ipairs(sortedIds(h.heute, Y.ORDER)) do
        local rows
        if id == "sr" and model ~= nil then rows = Y.rows(model) else rows = ask(id, h.heute[id]) end
        if rows ~= nil then
            take(rows, id)
            if id == "hwBrett" then
                out.frei = tonumber(rows.frei)
                out.kopf = str(rows.kopf)
            end
        end
    end
    local m = g_currentMission
    for _, source in ipairs({ { m.hofOffen, "folge" }, { m.hofTun, "stand" } }) do
        local list = type(source[1]) == "table" and source[1] or {}
        for _, id in ipairs(sortedIds(list)) do
            if h.heute[Y.OLD[id] or id] == nil then
                local rows = ask(id, list[id])
                local made = {}
                for _, r in ipairs(rows or {}) do
                    if type(r) == "table" and r.text ~= nil then
                        local extra = str(r[source[2]])
                        local blatt = { { T("sr_today_what"), tostring(r.text) } }
                        if extra ~= nil and extra ~= "" then
                            blatt[2] = { T(source[2] == "folge" and "sr_today_else" or "sr_today_state"),
                                source[2] == "folge" and withoutElse(extra) or extra }
                        end
                        local due = source[2] == "folge" -- hofOffen: deadlines of this month
                        made[#made + 1] = { key = "hof:alt:" .. id .. ":" .. tostring(r.text), block = due and "muss" or "lohnt",
                            text = r.text, ort = r.ort, blatt = blatt, folge = due and extra or nil,
                            rechts = not due and extra or nil }
                    end
                end
                take(made, id)
            end
        end
    end
    for _, block in ipairs(Y.BLOCKS) do merge(sources[block], out.blocks[block]) end
    -- village board block: the special note first, then the notes, then everything else; no taking turns here
    local first, notes, rest = {}, {}, {}
    for _, r in ipairs(out.blocks.dorf) do
        local list = r.besonders and first or r.from == "hwBrett" and notes or rest
        list[#list + 1] = r
    end
    for _, r in ipairs(notes) do first[#first + 1] = r end
    for _, r in ipairs(rest) do first[#first + 1] = r end
    out.blocks.dorf = first
    return out
end

---------------------------------------------------------------------------------------------------
-- entries of the left list

local function detail(r, claim)
    local rows, has = {}, {}
    for _, pair in ipairs(r.blatt) do
        rows[#rows + 1] = { "row", pair[1], pair[2] }
        has[pair[1]] = true
    end
    -- what the row says about itself right now ("done, thanks tomorrow"), unless the sheet already has the sentence
    local said = r.folge == nil or r.folge == ""
    for _, pair in ipairs(r.blatt) do said = said or pair[2] == r.folge or pair[2] == withoutElse(r.folge) end
    if not said then rows[#rows + 1] = { "row", T("sr_today_now"), r.folge } end
    local who = claim ~= nil and claim.name or r.wer
    if who ~= nil and not has[T("sr_today_who")] then rows[#rows + 1] = { "row", T("sr_today_who"), who, nil, "good" } end
    if r.ort ~= nil and r.ort ~= "" and not has[T("sr_today_where")] then rows[#rows + 1] = { "row", T("sr_today_where"), r.ort } end
    if #r.mehr > 0 then
        rows[#rows + 1] = { "text", "" }
        for _, row in ipairs(r.mehr) do rows[#rows + 1] = row end
    end
    return rows
end

-- what a note of the village board says in its line, without opening it: how far it is (taken: it names who does it)
-- or how it ended (finished or failed: no button left). A short form of the provider (kurz) goes first
local function outcome(r)
    if r.from ~= "hwBrett" then return nil end
    if r.kurz ~= nil and r.kurz ~= "" then return r.kurz end
    if (r.aktion == nil or r.wer ~= nil) and r.folge ~= "" then return r.folge end
    return nil
end

local function line(r, block, claims)
    local claim = claims[r.key]
    local who = claim ~= nil and claim.name or r.wer
    local prefix = r.revier ~= nil and T("sr_today_revier_" .. r.revier) .. " " or ""
    local title = prefix .. r.text
    if block == "dorf" and r.besonders then title = T("sr_today_besonders", title) end
    return { key = r.key, title = title, status = outcome(r) or who ~= nil and T("sr_board_does", who) or "", right = r.rechts or "",
        color = Y.COLOR[block], rows = detail(r, claim), today = r, block = block, claim = claim, x = r.x, z = r.z, field = r.field, task = r.task }
end

-- the newest messages: what a mod keeps for the farm, then what this PC has shown
local function postEntry(provided)
    local rows, new, unseen = {}, 0, 0
    for _, r in ipairs(provided) do
        if #r.blatt > 0 then
            for _, pair in ipairs(r.blatt) do rows[#rows + 1] = { "text", pair[2] ~= "" and pair[1] .. "  " .. pair[2] or pair[1] } end
        else
            rows[#rows + 1] = { "text", r.text .. (r.rechts ~= nil and "  " .. r.rechts or "") }
        end
        unseen = unseen + (tonumber(r.neu) or r.neu == true and 1 or 0)
    end
    if unseen == 0 then Y.seen = 0 end
    new = unseen
    for _, p in ipairs(Y.post) do
        rows[#rows + 1] = { "text", p.text }
        if p.unread then new = new + 1 end
    end
    if #rows == 0 then return nil, 0 end
    local title = new > 0 and T("sr_today_postNew", new) or T("sr_today_post")
    return { key = "today:post", title = title, status = "", color = "grey", rows = rows, post = true, unseen = unseen }, new
end

-- is a note of the village board still on offer with a button that works? (a taken one names who does it)
function Y.canTake(rows)
    for _, r in ipairs(rows) do
        if r.from == "hwBrett" and r.wer == nil and r.aktion ~= nil and not r.aktion.disabled then return true end
    end
    return false
end

---The list "Heute" of a farm
function Y.page(farmId, model)
    local m = g_currentMission
    if farmId == nil then
        farmId = m ~= nil and m.getFarmId ~= nil and m:getFarmId() or (model ~= nil and 1 or 0)
    end
    local list = {}
    local function group(key, block) list[#list + 1] = { header = true, title = T(key), color = Y.COLOR[block] } end
    local own = model
    if own == nil and B.clientState ~= nil and B.clientState.farmId == farmId then own = ServerRulesBoardMenu.model(B.clientState.records) end
    local real = B.isRealFarm(farmId)
    if ServerRulesBoardMenu.canFound() then
        list[#list + 1] = { key = "today:noFarm", title = T("sr_today_noFarm"), status = "", rows = { { "text", T("sr_board_noFarm_text") } } }
    elseif not real then
        list[#list + 1] = { key = "today:noFarm", title = T("sr_today_noFarmOnly"), status = "", rows = { { "text", T("sr_board_noFarm_text") } } }
    end
    if own ~= nil and own.disabled then
        list[#list + 1] = { key = "today:off", title = T("sr_board_disabled"), status = "", rows = { { "text", T("sr_board_disabled") } } }
    end
    if not real then return list end
    local all = Y.collect(farmId, model)
    local claims = own ~= nil and own.claims or {}
    -- "In the village: ... - next month: ..." of the village board: one line on top, two halves
    if all.kopf ~= nil and all.kopf ~= "" then
        local head, tail = all.kopf, ""
        local at, to = all.kopf:find(" \194\183 ", 1, true)
        if at ~= nil then head, tail = all.kopf:sub(1, at - 1), all.kopf:sub(to + 1) end
        list[#list + 1] = { key = "today:kopf", title = head, status = tail, color = "grey", rows = { { "text", T("sr_today_kopf") } }, intro = true }
    end
    group("sr_today_muss", "muss")
    for _, r in ipairs(all.blocks.muss) do list[#list + 1] = line(r, "muss", claims) end
    if not all.ready then
        list[#list + 1] = { key = "today:loading", title = T("sr_today_loading"), status = "", color = "grey", rows = { { "text", T("sr_today_loading") } } }
    elseif #all.blocks.muss == 0 then
        list[#list + 1] = { key = "today:nothing", title = T("sr_today_nothing"), status = "", color = "good", rows = { { "text", T("sr_today_nothing") } } }
    end
    for _, block in ipairs({ "lohnt", "dorf", "lang" }) do
        local rows = all.blocks[block]
        if #rows > 0 then
            if block == "dorf" and all.brett and all.frei ~= nil then
                local title = all.frei > 0 and T("sr_today_dorfFrei", all.frei)
                    or T(Y.canTake(rows) and "sr_today_dorf" or "sr_today_dorfVoll")
                list[#list + 1] = { header = true, title = title, color = Y.COLOR.dorf }
            else
                group(block == "lohnt" and "sr_today_lohnt" or block == "lang" and "sr_today_lang" or all.brett and "sr_today_dorf" or "sr_today_bonus", block)
            end
            local max = Y.MAX[block]
            local shown = max ~= nil and #rows > max and max - 1 or #rows
            for i = 1, shown do list[#list + 1] = line(rows[i], block, claims) end
            if shown < #rows then -- nothing is lost: the rest in one line
                local rest = {}
                for i = shown + 1, #rows do
                    rest[#rest + 1] = { "row", rows[i].text, rows[i].rechts or "" }
                    local told = outcome(rows[i])
                    if told ~= nil then rest[#rest + 1] = { "text", told } end
                end
                list[#list + 1] = { key = "today:more:" .. block, title = T("sr_today_more", #rest), status = "", color = Y.COLOR[block], rows = rest }
            end
        end
    end
    local post = postEntry(all.post)
    if post ~= nil then
        group("sr_today_post", "post")
        list[#list + 1] = post
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- messages

function Y.addPost(text)
    table.insert(Y.post, 1, { text = tostring(text), unread = true })
    while #Y.post > Y.POST_MAX do
        -- read ones go first, the oldest of them
        local at = #Y.post
        for i = #Y.post, 1, -1 do
            if not Y.post[i].unread then at = i break end
        end
        table.remove(Y.post, at)
    end
end

function Y.markRead()
    for _, p in ipairs(Y.post) do p.unread = false end
end

---The player looks at the mail: this list and the mod that keeps the mail of the farm
function Y.seeMail(entry)
    Y.markRead()
    local h, unseen = Y.menu(), entry.unseen or 0
    if h == nil or unseen == 0 or unseen == Y.seen or type(h.ziel.hwPostGelesen) ~= "function" then return end
    Y.seen = unseen -- before the call: it may draw the page again at once
    local ok, err = pcall(h.ziel.hwPostGelesen)
    if not ok then ServerRules.log("Unser Hof: Heute, Post: %s", tostring(err)) end
end

-- never on the screen by themselves
local QUIET = { sr_board_note_claim = true, sr_board_note_done = true, sr_board_warn_prod = true, sr_board_warn_ready = true,
    sr_common_doneOthers = true }

local function number(v) return tonumber((tostring(v or ""):gsub("%.", ""))) or 0 end

local function openWindow()
    Y.window = Y.window or { time = 0, quiet = 0, got = false, money = 0, goals = 0 }
    return Y.window
end

---A message of the server arrived. It goes to the post; @return true = also show it now
function Y.notice(message, text)
    local key = tostring(message[1])
    Y.addPost(text)
    local newGoal = key:find("^sr_goal_new") ~= nil or key:find("^sr_common_new") ~= nil
    local paid = key == "sr_goal_done" or key == "sr_common_done"
    if newGoal or paid and Y.window ~= nil then
        -- before the message after joining, new goals are only in the post
        if Y.joined then
            local w = openWindow()
            w.got, w.quiet = true, 0
            if paid then w.money = w.money + number(message[2])
            else w.goals = w.goals + (key == "sr_goal_newAll" and #message - 1 or 1) end
        end
        return false
    end
    return not QUIET[key]
end

local function show(text)
    local m = g_currentMission
    if m == nil or m.addIngameNotification == nil then return end
    m:addIngameNotification(FSBaseMission ~= nil and FSBaseMission.INGAME_NOTIFICATION_INFO or 1, text)
end

local function count(parts, n, one, many)
    if n > 0 then parts[#parts + 1] = T(n == 1 and one or many, n) end
end

---Looks at the farm for a message only. Nobody waits for the recipes then: otherwise all building files of the shop were
-- read at full speed right after joining, and the game jerked.
local function collectQuiet(farmId)
    local R = ServerRulesBoardRecipes
    if R ~= nil then R.quiet = true end
    local ok, all = pcall(Y.collect, farmId)
    if R ~= nil then R.quiet = nil end
    if not ok then error(all, 0) end
    return all
end

local function counts(farmId)
    local all, parts = collectQuiet(farmId), {}
    count(parts, #all.blocks.muss, "sr_today_mussOne", "sr_today_mussMany")
    count(parts, #all.blocks.lohnt, "sr_today_lohntOne", "sr_today_lohntMany")
    local _, new = postEntry(all.post)
    count(parts, new, "sr_today_newOne", "sr_today_newMany")
    local notes = 0 -- notes of the village board nobody has taken yet and that can still be taken
    for _, r in ipairs(all.blocks.dorf) do
        if r.from == "hwBrett" and r.wer == nil and r.aktion ~= nil and not r.aktion.disabled then notes = notes + 1 end
    end
    count(parts, notes, "sr_today_zettelOne", "sr_today_zettelMany")
    return parts
end

function Y.joinMessage(farmId)
    local parts = counts(farmId)
    if #parts > 0 then show(T("sr_today_join", table.concat(parts, ", "))) end
end

---Short sentences of all mods for the new month (hofMenu.monat); ready = false while one has no data yet
function Y.monthLines(farmId)
    local h, lines, ready = Y.menu(), {}, true
    if h == nil then return lines, ready end
    for _, id in ipairs(sortedIds(h.monat, Y.ORDER)) do
        local ok, list = pcall(h.monat[id], farmId)
        if not ok then
            if not Y.failed["monat:" .. id] then
                Y.failed["monat:" .. id] = true
                ServerRules.log("Unser Hof: Monatsmeldung, %s: %s", id, tostring(list))
            end
        elseif list == nil then
            ready = false
        else
            for _, line in ipairs(type(list) == "table" and list or {}) do
                local text = tostring(line):gsub("[%.%s]+$", "")
                if text ~= "" then lines[#lines + 1] = text end
            end
        end
    end
    return lines, ready
end

function Y.monthMessage(farmId, lines)
    local w, parts = Y.window, {}
    Y.window = nil
    if w == nil then return end
    for _, line in ipairs(lines or {}) do parts[#parts + 1] = line end
    if w.money > 0 then parts[#parts + 1] = T("sr_today_monthMoney", D.thousands(w.money)) end
    count(parts, w.goals, "sr_today_goalsOne", "sr_today_goalsMany")
    local between = ". "
    if #parts == 0 then parts, between = counts(farmId), ", " end
    if #parts == 0 then return end
    local period = g_currentMission.environment ~= nil and g_currentMission.environment.currentPeriod or nil
    local name = period ~= nil and T("sr_today_month_" .. ((period + 1) % 12 + 1)) or T("sr_today_newMonth")
    local lines, all = Y.twoLines(name, parts, between)
    if not all then Y.addPost(T("sr_today_monthMessage", name, table.concat(parts, between))) end
    for _, line in ipairs(lines) do show(line) end
end

---The one message of a month as at most two lines (the game shows a notification without a break).
-- @return lines, true if every sentence is in them
function Y.twoLines(name, parts, between)
    local function join(from, to) return table.concat(parts, between, from, to) end
    local whole = T("sr_today_monthMessage", name, join(1, #parts))
    if B.textLength(whole) <= B.NOTICE_MAX or #parts == 1 then return { whole }, true end
    -- first line: as many sentences as fit, at least one
    local n = 1
    while n < #parts - 1 and B.textLength(T("sr_today_monthFirst", name, join(1, n + 1))) <= B.NOTICE_MAX do n = n + 1 end
    -- second line: what still fits, the rest only in the post
    local second, all = {}, true
    for i = n + 1, #parts do
        second[#second + 1] = parts[i]
        if #second > 1 and B.textLength(T("sr_today_monthSecond", table.concat(second, between))) > B.NOTICE_MAX then
            second[#second], all = nil, false
        end
    end
    return { T("sr_today_monthFirst", name, join(1, n)), T("sr_today_monthSecond", table.concat(second, between)) }, all
end

---Player PC, every frame: one message after joining, one for each new month
function Y.update(dt)
    local m = g_currentMission
    if m == nil or m.getFarmId == nil or ServerRulesBoardGoal == nil then return end
    -- the other mods add their pages whenever they are ready: look once a second whether all stand side by side
    Y.pageLook = (Y.pageLook or 0) + dt
    if Y.pageLook >= 1000 and ServerRulesBoardMenu ~= nil then
        Y.pageLook = 0
        local ok, err = pcall(ServerRulesBoardMenu.orderPages)
        if not ok and not Y.failed.pages then
            Y.failed.pages = true
            ServerRules.log("Unser Hof: Seitenfolge: %s", tostring(err))
        end
    end
    local farmId = m:getFarmId()
    local month = ServerRulesBoardGoal.month()
    if month ~= nil and month ~= Y.month then
        if Y.month ~= nil and Y.joined then openWindow() end
        Y.month = month
    end
    if not B.isRealFarm(farmId) then return end
    if not Y.joined then
        Y.joinTime, Y.joinLook = Y.joinTime + dt, Y.joinLook + dt
        if Y.joinTime >= Y.JOIN_MIN_MS and Y.joinLook >= 1000 then
            Y.joinLook = 0
            if Y.joinTime >= Y.JOIN_MAX_MS or collectQuiet(farmId).ready then
                Y.joined = true
                Y.joinMessage(farmId)
            end
        end
    elseif Y.window ~= nil then
        local w = Y.window
        w.time, w.quiet, w.look = w.time + dt, w.quiet + dt, (w.look or 0) + dt
        local settled = w.got and w.quiet >= Y.MONTH_SETTLE_MS
        local h = Y.menu()
        if h == nil or next(h.monat) == nil then
            if settled or w.time >= Y.MONTH_WAIT_MS then Y.monthMessage(farmId) end
        elseif w.look >= 1000 then
            w.look = 0
            local lines, ready = Y.monthLines(farmId)
            if ready and (settled or w.time >= Y.MONTH_LINES_MS) or w.time >= Y.MONTH_MAX_MS then Y.monthMessage(farmId, lines) end
        end
    end
end
