"""Board tests (same engine stubs as tests/run.py plus tests/board_stubs.lua).
Usage: C:/GameServer/tools/venv-lua/Scripts/python.exe -I tests/run_board.py"""
import os, shutil, sys

here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "run.py"), encoding="utf-8").read()
exec(src.split("mod_desc = ")[0], globals())
files = ["tests/stubs.lua", "tests/board_stubs.lua", "scripts/ServerRulesBoard.lua", "scripts/ServerRulesBoardData.lua", "scripts/ServerRulesBoardFields.lua",
         "scripts/ServerRulesBoardGoal.lua", "scripts/ServerRulesBoardCommon.lua", "scripts/ServerRulesBoardEvents.lua", "scripts/ServerRulesRecipes.lua", "scripts/ServerRulesBoardRecipes.lua", "scripts/ServerRulesBoardChains.lua", "scripts/ServerRulesGuide.lua", "scripts/ServerRulesToday.lua", "scripts/ServerRulesBoardMenu.lua", "scripts/ServerRulesHeute.lua", "tests/board.lua", "tests/board_fields.lua", "tests/board_goal.lua", "tests/board_common.lua", "tests/board_players.lua", "tests/board_menu_nav.lua", "tests/board_extra.lua", "tests/board_members.lua", "tests/board_offen.lua", "tests/board_recipes.lua", "tests/board_chains.lua", "tests/board_load.lua", "tests/board_guide.lua", "tests/board_heute.lua", "tests/board_hofmenu.lua", "tests/board_brett.lua"]

def texts(lang):
    root = ET.parse(os.path.join(ROOT, "l10n", "translation_%s.xml" % lang)).getroot()
    return {t.get("name"): t.get("text") for t in root.iter("text")}

def check_texts():
    """every sr_ text of the scripts exists in both languages with the same placeholders"""
    de, en, bad = texts("de"), texts("en"), []
    for name in sorted(set(de) | set(en)):
        a, b = de.get(name), en.get(name)
        if a is None or b is None or re.findall(r"%[sd]", a) != re.findall(r"%[sd]", b):
            bad.append(name)
    for f in sorted(os.listdir(os.path.join(ROOT, "scripts"))):
        code = open(os.path.join(ROOT, "scripts", f), encoding="utf-8").read()
        for name in re.findall(r"\"(sr_[A-Za-z0-9_]*[A-Za-z0-9])\"(?!\s*\.\.)", code):
            if name not in de:
                bad.append(f + ": " + name)
    return bad

try:
    g.L10N = lua.table_from({lang: lua.table_from(texts(lang)) for lang in ("de", "en")})
    for f in files:
        run_file(os.path.join(ROOT, f))
    for i in range(1, len(g.FAILS) + 1):
        print("FEHLER:", g.FAILS[i])
    missing = check_texts()
    # the sentence about members is chosen by name at run time: every combination needs its text
    missing += [n for n in ("sr_board_rule_members_" + f for f in ("m", "r", "f", "mr", "mf", "rf", "mrf"))
                if n not in texts("de") or n not in texts("en")]
    for name in missing:
        print("FEHLER: Text", name)
    g.RESULT_OK, g.RESULT_FAILED = g.RESULT_OK + (0 if missing else 1), g.RESULT_FAILED + len(missing)
    # ServerRules.VERSION belongs to the version of modDesc.xml
    desc = re.search(r"<version>([0-9.]+)</version>", open(os.path.join(ROOT, "modDesc.xml"), encoding="utf-8").read()).group(1)
    lua_version = re.search(r'ServerRules\.VERSION\s*=\s*"([0-9.]+)"',
                            open(os.path.join(ROOT, "scripts", "ServerRules.lua"), encoding="utf-8").read()).group(1)
    if lua_version + ".0" == desc:
        g.RESULT_OK += 1
    else:
        print("FEHLER: ServerRules.VERSION %s, modDesc %s" % (lua_version, desc))
        g.RESULT_FAILED += 1
    print("Board-Tests: %d ok, %d fehlgeschlagen" % (g.RESULT_OK, g.RESULT_FAILED))
    sys.exit(1 if g.RESULT_FAILED or g.RESULT_OK == 0 else 0)
finally:
    shutil.rmtree(TMP, ignore_errors=True)
