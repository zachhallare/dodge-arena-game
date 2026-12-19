--!strict
-- Tiny service/controller loader. Register each system with one line, then start:
--   Loader.register(require(script.Services.SoloRunService))
--   Loader.start()
-- Each module is a table with a unique `Name` and optional `Init()` / `Start()`.
-- All Init() calls finish before any Start() runs, so Start() may use Loader.get().

export type System = {
	Name: string,
	Init: ((self: any) -> ())?,
	Start: ((self: any) -> ())?,
}

local Loader = {}

local systems: { System } = {}
local byName: { [string]: System } = {}
local started = false

function Loader.register(system: any)
	assert(not started, "Loader.register called after start")
	local s = system :: System
	assert(type(s.Name) == "string", "system needs a Name")
	assert(byName[s.Name] == nil, `duplicate system {s.Name}`)
	table.insert(systems, s)
	byName[s.Name] = s
end

function Loader.get(name: string): any
	local s = byName[name]
	assert(s, `unknown system {name}`)
	return s
end

function Loader.start()
	assert(not started, "Loader already started")
	started = true
	for _, s in systems do
		local init = s.Init
		if init then
			local ok, err = pcall(init, s)
			if not ok then
				warn(`[Loader] {s.Name}.Init failed: {err}`)
			end
		end
	end
	for _, s in systems do
		local start = s.Start
		if start then
			task.spawn(function()
				local ok, err = pcall(start, s)
				if not ok then
					warn(`[Loader] {s.Name}.Start failed: {err}`)
				end
			end)
		end
	end
end

return Loader
