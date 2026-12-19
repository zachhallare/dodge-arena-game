--!strict
-- Remote names and lookup. The server creates them; clients wait for them.
--   StartRun  (client -> server): intent only, no arguments trusted
--   RunEnded  (server -> client): survivalSeconds, bestSeconds, wave, isNewBest, reason
--   Knockback (server -> client): direction (Vector3), horizontal speed, upward speed

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local NAMES = { "StartRun", "RunEnded", "Knockback" }
local FOLDER = "Remotes"

local Remotes = {}

function Remotes.get(name: string): RemoteEvent
	assert(table.find(NAMES, name), `unknown remote {name}`)
	local folder: Instance
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER)
		if existing then
			folder = existing
		else
			local f = Instance.new("Folder")
			f.Name = FOLDER
			f.Parent = ReplicatedStorage
			folder = f
		end
		local remote = folder:FindFirstChild(name)
		if remote and remote:IsA("RemoteEvent") then
			return remote
		end
		local created = Instance.new("RemoteEvent")
		created.Name = name
		created.Parent = folder
		return created
	end
	folder = ReplicatedStorage:WaitForChild(FOLDER)
	return folder:WaitForChild(name) :: RemoteEvent
end

return Remotes
