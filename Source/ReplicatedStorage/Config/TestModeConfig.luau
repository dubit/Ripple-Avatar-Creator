--!strict
-- REFERENCE COPY. The live module is Studio-authored at
-- ReplicatedStorage.Config.TestModeConfig (configs aren't Rojo-synced in
-- this template — see docs/CONFIG_GUIDE.md). Keep the two in step.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ConfigTypes = ReplicatedStorage:WaitForChild("Config"):WaitForChild("ConfigTypes")
local TestModeConfigTypes = require(ConfigTypes:WaitForChild("TestModeConfigTypes"))

type TestModeConfig = TestModeConfigTypes.TestModeConfig

-- Test mode (user, 2026-12-10): QA's prolonged test on EDGE. Only takes
-- effect in a place listed in Utils/TestMode's TEST_PLACES, so publishing
-- this place to production with it on does nothing there.
local config: TestModeConfig = {
	enabled = true,
}

return config
