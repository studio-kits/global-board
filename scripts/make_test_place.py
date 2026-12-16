"""Builds a Roblox place that tests your ModuleScripts. Standard library only.

    python make_test_place.py --src src --tests tests --out dist/TestPlace.rbxlx
    python make_test_place.py --src src --tests tests --client         for UI, camera and input code

Open the file in Studio and press Play. Results appear in the Output window.

A test file is named Something.spec.luau and returns function(t, modules, files). Other .luau and .txt files in the
tests folder reach it as text in `files`.
"""
import argparse
import sys
from pathlib import Path
from xml.sax.saxutils import escape

RUNNER = r'''
local folder = script.Parent
for _, name in { "Modules", "Specs", "Files" } do
	folder:WaitForChild(name)
end
local modules, files = {}, {}
for _, child in folder.Modules:GetChildren() do
	modules[child.Name] = require(child)
end
for _, child in folder.Files:GetChildren() do
	files[child.Name] = child.Value
end

local expect = {}
function expect.equal(got, want)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end
function expect.truthy(value)
	if not value then
		error("expected a true value, got " .. tostring(value), 2)
	end
end
function expect.falsy(value)
	if value then
		error("expected nil or false, got " .. tostring(value), 2)
	end
end
function expect.near(got, want, tolerance)
	if type(got) ~= "number" or math.abs(got - want) > (tolerance or 1e-3) then
		error(string.format("expected about %s, got %s", tostring(want), tostring(got)), 2)
	end
end
function expect.throws(fn)
	local ok, err = pcall(fn)
	if ok then
		error("expected an error", 2)
	end
	return tostring(err)
end
local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not same(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end
function expect.deepEqual(got, want)
	if not same(got, want) then
		error("the tables are different", 2)
	end
end

local passed, failed = 0, 0
local t = { expect = expect }
function t.test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("[PASS] " .. name)
	else
		failed += 1
		warn("[FAIL] " .. name .. ": " .. tostring(err))
	end
end
for _, spec in folder.Specs:GetChildren() do
	local ok, err = pcall(function()
		require(spec)(t, modules, files)
	end)
	if not ok then
		failed += 1
		warn("[FAIL] " .. spec.Name .. " stopped: " .. tostring(err))
	end
end
print(string.format("[SUMMARY] %d passed, %d failed", passed, failed))
'''

count = 0


def item(class_name, name, properties="", children=""):
    global count
    count += 1
    return (f'<Item class="{class_name}" referent="R{count}"><Properties><string name="Name">{escape(name)}</string>'
            f"{properties}</Properties>{children}</Item>")


def module(path, name):
    source = escape(path.read_text(encoding="utf-8"))
    return item("ModuleScript", name, f'<ProtectedString name="Source">{source}</ProtectedString>')


def build(sources, tests, client=False):
    found = sorted(p for folder in sources for p in Path(folder).rglob("*.luau")
                   if not p.name.endswith((".server.luau", ".client.luau", ".spec.luau")))
    names = [p.stem for p in found]
    twice = sorted({n for n in names if names.count(n) > 1})
    if twice:
        raise ValueError(f"two modules have the same name: {', '.join(twice)}")
    specs = sorted(Path(tests).glob("*.spec.luau"))
    if not specs:
        raise ValueError(f"no .spec.luau files in {tests}")
    files = [p for p in sorted(Path(tests).iterdir()) if p.suffix in (".luau", ".txt") and p not in specs]
    folder = item("Folder", "Tests", children="".join((
        item("Folder", "Modules", children="".join(module(p, p.stem) for p in found)),
        item("Folder", "Specs", children="".join(module(p, p.stem) for p in specs)),
        item("Folder", "Files", children="".join(
            item("StringValue", p.name, f'<string name="Value">{escape(p.read_text(encoding="utf-8"))}</string>') for p in files)),
        item("LocalScript" if client else "Script", "RunTests",
             f'<ProtectedString name="Source">{escape(RUNNER)}</ProtectedString>'))))
    if client:
        place = item("StarterPlayer", "StarterPlayer", children=item("StarterPlayerScripts", "StarterPlayerScripts", children=folder))
    else:
        place = item("ServerScriptService", "ServerScriptService", children=folder)
    return f'<roblox version="4">{place}</roblox>\n'


def main(argv=None):
    parser = argparse.ArgumentParser(description="Build a Roblox place that tests your ModuleScripts.")
    parser.add_argument("--src", action="append", help="folder with your modules, can be given more than once (default: src)")
    parser.add_argument("--tests", default="tests", help="folder with *.spec.luau files (default: tests)")
    parser.add_argument("--out", type=Path, default=Path("dist/TestPlace.rbxlx"))
    parser.add_argument("--client", action="store_true", help="run on the player's side, for UI, camera and input code")
    args = parser.parse_args(argv)
    try:
        place = build(args.src or ["src"], args.tests, args.client)
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(place, encoding="utf-8", newline="\n")
    except (OSError, ValueError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 2
    print(f"Built {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
