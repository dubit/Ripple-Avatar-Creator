--!strict
--[[
    TestModeConfigTypes
    Type definitions for test mode (Utils/TestMode): QA's long-running test
    of the points economy, with fake purchases and claims.
]]

export type TestModeConfig = {
    enabled: boolean, -- asks for test mode; it only turns on in a test place (TestMode.TEST_PLACES)
}

return nil
