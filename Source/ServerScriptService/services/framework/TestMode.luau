--!strict

--[[
	TestMode (server)

	QA's long-running test of the points economy (user, 2026-12-10). On:
	  · purchases are fake: no Roblox prompt, every item counts as bought
	    for the session and earns its RAW Points (PurchaseController)
	  · auction claims are fake: every check runs, then the claim is
	    recorded with no Roblox prompt (AuctionsController), so a lot of an
	    on-sale public item can't take real Robux
	  · points and auctions use their own stores ("Points_Test",
	    "Auctions_Test", MemoryStore prefix "Test_"), so the test's ledger
	    never mixes with real ones, and turning it off leaves them clean
	  · every analytics event carries test_mode = true (AnalyticsService)
	  · /pointsmodel ledger prints a player's whole ledger (PointsModel)
	  · every screen shows a TEST MODE badge with the server's id
	    (TestModeView)

	It runs in the places ServerScriptService.Config.TestModeConfig.places
	lists by place id, and nowhere else, so the same config published to
	production does nothing there. The config is server-only: clients learn
	only whether it's on, from ReplicatedStorage's "TestMode" attribute (the
	place's name, set here; absent when off), which is just for the badge.
	Studio counts as its place (Studio runs keep their own "_Studio" stores
	either way).

	  TestMode.on          boolean
	  TestMode.place       the test place's name when on, else nil
	  TestMode.storeName(base) -> base, base .. "_Studio" or base .. "_Test"
	  TestMode.memoryPrefix -> "", "Studio_" or "Test_"
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local TestModeConfig = require(ServerScriptService:WaitForChild("Config"):WaitForChild("TestModeConfig"))

local STUDIO = RunService:IsStudio()

local TestMode = {}

TestMode.place = TestModeConfig.places[game.PlaceId]
TestMode.on = TestMode.place ~= nil

if TestMode.on then
	ReplicatedStorage:SetAttribute("TestMode", TestMode.place)
	print(`[TestMode] ON in {TestMode.place}: purchases and claims are fake; points and auctions use the test stores`)
end

function TestMode.storeName(base: string): string
	if STUDIO then
		return base .. "_Studio"
	end
	return if TestMode.on then base .. "_Test" else base
end

TestMode.memoryPrefix = if STUDIO then "Studio_" elseif TestMode.on then "Test_" else ""

return TestMode
