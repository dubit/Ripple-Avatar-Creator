--!strict
-- REFERENCE COPY. The live module is Studio-authored at
-- ServerScriptService.Config.NotificationsConfig (configs aren't Rojo-synced
-- in this template — see docs/CONFIG_GUIDE.md). Keep the two in step.
-- Server-only.
local ServerScriptService = game:GetService("ServerScriptService")
local ConfigTypes = ServerScriptService:WaitForChild("Config"):WaitForChild("ConfigTypes")
local NotificationsConfigTypes = require(ConfigTypes:WaitForChild("NotificationsConfigTypes"))

type NotificationsConfig = NotificationsConfigTypes.NotificationsConfig

-- Notification strings (#17), by experience (universe id). Each string is
-- made in that experience's Creator Dashboard; its asset id goes here.
-- Parameters: {itemName}; "opened" also {points}.
local config: NotificationsConfig = {
	templates = {
		[10775887853] = { -- production
			won = "6f4cec1a-2d90-1a42-97da-923a591a5da8", -- "You won the {itemName} auction! Come and get it; it's yours!"
			outbid = "995a8531-3a9a-014a-a0c5-f49154841cd4", -- "Someone outbid you on {itemName}. Jump back in to raise your bid!"
			opened = "45d43fa6-0988-aa4d-80e0-5e4638b8df84", -- "A new auction opened on {itemName}! You've got {points} RAW Points to bid."
		},
		-- [10769735482] = { won = "<asset id>", outbid = "<asset id>" }, -- EDGE
	},
}

return config
