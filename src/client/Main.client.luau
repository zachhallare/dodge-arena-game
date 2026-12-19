--!strict
-- Client entry point. Register each controller with one line.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Loader = require(ReplicatedStorage.Shared.Loader)
local Controllers = script.Parent.Controllers

Loader.register(require(Controllers.HudController))
Loader.register(require(Controllers.HazardView))
Loader.register(require(Controllers.ArenaFx))
Loader.register(require(Controllers.LobbyController))
Loader.register(require(Controllers.ResultsScreen))
Loader.register(require(Controllers.DeathMoment))
Loader.register(require(Controllers.TransitionController))
-- Phase 4: ShopController, CosmeticsController

Loader.start()
