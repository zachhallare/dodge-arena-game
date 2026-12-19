--!strict
-- One-command check: format, lint, tests, rojo build, type check.
-- Usage: lune run verify            (all steps)
--        lune run verify --quick    (skip the type check)
--        lune run verify --fix      (format files instead of only checking)
local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")

local DEFS_URL = "https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/main/scripts/globalTypes.d.luau"
local DEFS = ".cache/globalTypes.d.luau"

local quick = table.find(process.args, "--quick") ~= nil
local fix = table.find(process.args, "--fix") ~= nil

local failures = 0

local function run(program: string, args: { string }): (boolean, string)
	local ok, result = pcall(process.exec, program, args)
	if not ok then
		return false, `could not run {program}: {result}`
	end
	return result.ok, result.stdout .. result.stderr
end

local function step(name: string, fn: () -> (boolean, string))
	local start = os.clock()
	local ok, output = fn()
	local ms = math.floor((os.clock() - start) * 1000)
	if ok then
		print(`  ok    {name} ({ms} ms)`)
	else
		failures += 1
		print(`  FAIL  {name} ({ms} ms)`)
		for line in string.gmatch(output, "[^\n]+") do
			print(`        {line}`)
		end
	end
end

if not fs.isDir(".cache") then
	fs.writeDir(".cache")
end

step(if fix then "format (fix)" else "format", function()
	if fix then
		return run("stylua", { "src", ".lune" })
	end
	return run("stylua", { "--check", "src", ".lune" })
end)

step("lint", function()
	return run("selene", { "src" })
end)

step("tests", function()
	return run("lune", { "run", "test" })
end)

step("rojo build", function()
	return run("rojo", { "build", "default.project.json", "-o", ".cache/build.rbxl" })
end)

if quick then
	print("  skip  type check (--quick)")
else
	step("type check", function()
		if not fs.isFile(DEFS) then
			local ok, res = pcall(net.request, DEFS_URL)
			if not ok or not res.ok then
				return false, "could not download Roblox type definitions"
			end
			fs.writeFile(DEFS, res.body)
		end
		local okMap, mapOut = run("rojo", { "sourcemap", "default.project.json", "-o", "sourcemap.json" })
		if not okMap then
			return false, mapOut
		end
		return run("luau-lsp", {
			"analyze",
			`--definitions={DEFS}`,
			"--sourcemap=sourcemap.json",
			"--base-luaurc=.luaurc",
			"src",
		})
	end)
end

if failures > 0 then
	print(`verify: {failures} step(s) failed`)
	process.exit(1)
end
print("verify: all green")
