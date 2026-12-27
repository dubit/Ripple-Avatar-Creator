--!strict

-- The experience's notification strings (Creator Dashboard > Engagement >
-- Notifications; "Copy Asset ID"), per experience (universe id), since
-- each experience has its own. An experience with none sends nothing, and
-- says so (NotificationsService).
export type Templates = {
	-- "You won the {itemName} auction! Come back to claim it."
	won: string?,
	-- "Someone outbid you on {itemName}. Jump back in to raise your bid!"
	outbid: string?,
	-- "Bidding just opened on {itemName}! You've got {points} RAW Points to bid."
	opened: string?,
}

export type NotificationsConfig = {
	templates: { [number]: Templates },
}

return {}
