--!strict
-- Server entry point. Register each service with one line.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Loader = require(ReplicatedStorage.Shared.Loader)
local Services = script.Parent.Services

Loader.register(require(Services.ArenaService))
Loader.register(require(Services.HazardService))
Loader.register(require(Services.DamageService))
Loader.register(require(Services.SoloRunService))
-- Phase 2+: RoundService, AntiCheatService, DataService, LeaderboardService, ShopService

Loader.start()
