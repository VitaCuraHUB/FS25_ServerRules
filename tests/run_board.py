"""Board tests (same engine stubs as tests/run.py plus tests/board_stubs.lua).
Usage: C:/GameServer/tools/venv-lua/Scripts/python.exe -I tests/run_board.py"""
import os, shutil, sys

here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "run.py"), encoding="utf-8").read()
exec(src.split("mod_desc = ")[0], globals())
files = ["tests/stubs.lua", "tests/board_stubs.lua", "scripts/ServerRulesBoard.lua", "scripts/ServerRulesBoardData.lua", "scripts/ServerRulesBoardFields.lua",
         "scripts/ServerRulesBoardGoal.lua", "scripts/ServerRulesBoardEvents.lua", "scripts/ServerRulesBoardMenu.lua", "tests/board.lua", "tests/board_fields.lua", "tests/board_goal.lua"]
try:
    for f in files:
        run_file(os.path.join(ROOT, f))
    for i in range(1, len(g.FAILS) + 1):
        print("FEHLER:", g.FAILS[i])
    print("Board-Tests: %d ok, %d fehlgeschlagen" % (g.RESULT_OK, g.RESULT_FAILED))
    sys.exit(1 if g.RESULT_FAILED or g.RESULT_OK == 0 else 0)
finally:
    shutil.rmtree(TMP, ignore_errors=True)
