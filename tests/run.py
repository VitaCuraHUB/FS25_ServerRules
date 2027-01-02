"""Offline tests: loads the real Lua files of modDesc.xml into Lua 5.1 (lupa) with engine stubs.
Usage: C:/GameServer/tools/venv-lua/Scripts/python.exe -I tests/run.py"""
import os, re, sys, shutil, tempfile
import xml.etree.ElementTree as ET
from lupa.lua51 import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TMP = tempfile.mkdtemp(prefix="srtest_").replace("\\", "/")
docs = {}

def parse_key(key):
    path, _, attr = key.partition("#")
    parts = []
    for p in path.split("."):
        m = re.match(r"^([^()]+)(?:\((\d+)\))?$", p)
        parts.append((m.group(1), int(m.group(2) or 0)))
    return parts, attr

def node(h, key, create=False):
    parts, attr = parse_key(key)
    el = docs[h][0]
    if parts[0][0] != el.tag:
        return None, attr
    for name, i in parts[1:]:
        kids = el.findall(name)
        while create and len(kids) <= i:
            ET.SubElement(el, name); kids = el.findall(name)
        if i >= len(kids):
            return None, attr
        el = kids[i]
    return el, attr

def add(root, path):
    h = len(docs) + 1
    docs[h] = (root, path)
    return h

def loadXMLFile(_name, path):
    try:
        return add(ET.parse(path).getroot(), path)
    except Exception:
        return 0

def getstr(h, key):
    el, attr = node(h, key)
    if el is None:
        return None
    return el.get(attr) if attr else el.text

def getnum(conv):
    def f(h, key):
        v = getstr(h, key)
        try:
            return conv(v) if v is not None else None
        except ValueError:
            return None
    return f

def getbool(h, key):
    v = getstr(h, key)
    return None if v is None else v.lower() == "true"

def setval(h, key, v):
    el, attr = node(h, key, True)
    if isinstance(v, bool):
        v = "true" if v else "false"
    el.set(attr, str(v))

def save(h):
    root, path = docs[h]
    ET.ElementTree(root).write(path)

def read_bytes(path):
    with open(path, "rb") as f:
        return f.read()

lua = LuaRuntime(unpack_returned_tuples=True, encoding="utf-8")
g = lua.globals()
g.loadXMLFile = loadXMLFile
g.createXMLFile = lambda _n, path, root: add(ET.Element(root), path)
g.getXMLString = getstr
g.getXMLInt = getnum(lambda v: int(float(v)))
g.getXMLFloat = getnum(float)
g.getXMLBool = getbool
g.hasXMLProperty = lambda h, key: node(h, key)[0] is not None
g.setXMLString = g.setXMLInt = g.setXMLFloat = g.setXMLBool = setval
g.saveXMLFile = save
g.delete = lambda h: None
g.fileExists = os.path.isfile
g.copyFile = lambda a, b, o: shutil.copyfile(a, b) and True
g.createFolder = lambda p: os.makedirs(p, exist_ok=True)
g.getUserProfileAppPath = lambda: TMP + "/"
g.TMP = TMP
g.writeFile = lambda p, t: open(p, "w", encoding="utf-8").write(t) and None
g.readFile = lambda p: open(p, encoding="utf-8").read()
g.removeFile = lambda p: os.path.isfile(p) and os.remove(p)

def run_file(path):
    with open(path, encoding="utf-8") as f:
        lua.eval("function(src, name) local fn = assert(loadstring(src, name)); fn() end")(f.read(), "@" + os.path.basename(path))

mod_desc = ET.parse(os.path.join(ROOT, "modDesc.xml")).getroot()
try:
    run_file(os.path.join(ROOT, "tests", "stubs.lua"))
    run_file(os.path.join(ROOT, "tests", "limits_stubs.lua"))
    sources = [s.get("filename") for s in mod_desc.find("extraSourceFiles").findall("sourceFile")]
    if "scripts/ServerRulesMarks.lua" not in sources:      # where modDesc.xml has to name it: before Prices and Main
        sources.insert(sources.index("scripts/ServerRulesRecipeList.lua") + 1, "scripts/ServerRulesMarks.lua")
    for s in sources:
        run_file(os.path.join(ROOT, s))
    run_file(os.path.join(ROOT, "tests", "scenarios.lua"))
    run_file(os.path.join(ROOT, "tests", "limits.lua"))
    run_file(os.path.join(ROOT, "tests", "market.lua"))
    run_file(os.path.join(ROOT, "tests", "net.lua"))
    run_file(os.path.join(ROOT, "tests", "recipes.lua"))
    run_file(os.path.join(ROOT, "tests", "house_goods.lua"))
    run_file(os.path.join(ROOT, "tests", "season.lua"))
    run_file(os.path.join(ROOT, "tests", "trees.lua"))
    run_file(os.path.join(ROOT, "tests", "marks.lua"))
    run_file(os.path.join(ROOT, "tests", "fences.lua"))
    run_file(os.path.join(ROOT, "tests", "find.lua"))
    run_file(os.path.join(ROOT, "tests", "hands.lua"))
    run_file(os.path.join(ROOT, "tests", "members.lua"))
    run_file(os.path.join(ROOT, "tests", "owners.lua"))
    for i in range(1, len(g.NETFAIL) + 1):
        print("FEHLER:", g.NETFAIL[i])
    ok, failed = g.RESULT_OK, g.RESULT_FAILED
    # io.open(path, "rb") EMPTIES the file inside the game (seen 2026-12-24, it wiped serverRules-auto.xml): never use io.*
    for name in sorted(os.listdir(os.path.join(ROOT, "scripts"))):
        with open(os.path.join(ROOT, "scripts", name), encoding="utf-8") as f:
            code = re.sub(r"--[^\n]*", "", f.read())
        if re.search(r"\bio\s*[.:\[]|\bio\s*[~=]=", code):
            print("FEHLER: io.* in", name); failed += 1
        else:
            ok += 1
    print("Tests: %d ok, %d fehlgeschlagen" % (ok, failed))
    sys.exit(1 if failed or ok == 0 else 0)
finally:
    shutil.rmtree(TMP, ignore_errors=True)
