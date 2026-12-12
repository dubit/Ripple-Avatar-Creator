--!strict
-- REFERENCE COPY. The live module is Studio-authored at
-- ServerScriptService.Config.TestModeConfig (configs aren't Rojo-synced in
-- this template — see docs/CONFIG_GUIDE.md). Keep the two in step.
-- Server-only, so clients never see which places are test places.
local ServerScriptService = game:GetService("ServerScriptService")
local ConfigTypes = ServerScriptService:WaitForChild("Config"):WaitForChild("ConfigTypes")
local TestModeConfigTypes = require(ConfigTypes:WaitForChild("TestModeConfigTypes"))

type TestModeConfig = TestModeConfigTypes.TestModeConfig

-- Test mode (services/framework/TestMode): fake purchases and claims, test
-- stores, the TEST MODE badge. It runs only in the places listed here, by
-- place id, so publishing this to production changes nothing there. Never
-- list the production place. Remove a place (or empty the list) to end its
-- test.
local config: TestModeConfig = {
	places = {
		[99434926596580] = "EDGE Ripple Avatar Creator", -- QA's prolonged test, from 2026-12-10
	},
}

return config
