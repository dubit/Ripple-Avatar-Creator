--!strict

--[[
	TestMode

	QA's long-running test of the points economy (user, 2026-12-10). On:
	  · purchases are fake: no Roblox prompt, every item counts as bought
	    for the session and earns its RAW Points (PurchaseController)
	  · auction claims are fake: every check runs, then the claim is
	    recorded with no Roblox prompt (AuctionsController), so a lot of an
	    on-sale public item can't take real Robux
	  · points and auctions use their own stores ("Points_Test",
	    "Auctions_Test", MemoryStore prefix "Test_"), so the test's ledger
	    never mixes with real ones, and turning it off leaves them clean
	  · every screen shows a TEST MODE badge with the server's id
	    (TestModeView)

	It's asked for by ReplicatedStorage.Config.TestModeConfig.enabled, and
	only takes effect in a place listed in TEST_PLACES. The list is code, not
	config, so a place file published to production with the flag on stays
	off there (and says so in the log). Studio counts as its place (Studio
	runs keep their own "_Studio" stores either way).

	  TestMode.on          boolean
	  TestMode.place       the test place's name when on, else nil
	  TestMode.storeName(base) -> base, base .. "_Studio" or base .. "_Test"
	  TestMode.memoryPrefix -> "", "Studio_" or "Test_"
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local TestModeConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("TestModeConfig"))

-- Places test mode may run in.
local TEST_PLACES: { [number]: string } = {
	[99434926596580] = "EDGE Ripple Avatar Creator",
}

local STUDIO = RunService:IsStudio()

local TestMode = {}

TestMode.place = if TestModeConfig.enabled then TEST_PLACES[game.PlaceId] else nil
TestMode.on = TestMode.place ~= nil

if TestModeConfig.enabled and not TestMode.on then
	warn(`[TestMode] TestModeConfig.enabled is set, but place {game.PlaceId} isn't a test place: test mode is OFF`)
elseif TestMode.on and RunService:IsServer() then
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
