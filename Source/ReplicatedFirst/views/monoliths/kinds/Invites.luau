--!strict

--[[
	Invites monolith (#2 in Mall R&D's sequence): how many new players the
	player's links and invites have brought, and the RAW Points they've
	earned. The prompt opens Roblox's invite prompt.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local monoliths = script.Parent.Parent
local MonolithText = require(monoliths:WaitForChild("MonolithText"))
local Tokens = require(monoliths.Parent:WaitForChild("Tokens"))
local Palette = require(monoliths:WaitForChild("Palette"))
local ShareLink = require(script.Parent:WaitForChild("ShareLink"))

local e = React.createElement

local Invites = {}

function Invites.title(props: any): string
	return `{props.name}'s invites`
end

function Invites.face(props: any): any
	local count = props.points.counts.referral or 0
	local earned = props.points.totals.referral or 0
	local source = PointsConfig.sources.referral
	return e(React.Fragment, nil, {
		Count = e(MonolithText, {
			text = Tokens.grouped(count),
			size = 230,
			weight = 900,
			position = UDim2.fromOffset(0, 20),
			height = 260,
			align = "center",
		}),
		Label = e(MonolithText, {
			text = if count == 1 then "new player brought" else "new players brought",
			size = 46,
			weight = 800,
			position = UDim2.fromOffset(0, 285),
			height = 60,
			align = "center",
		}),
		Earned = e(MonolithText, {
			text = `+{Tokens.grouped(earned)} {PointsConfig.name}`,
			size = 58,
			weight = 900,
			position = UDim2.fromOffset(0, 380),
			height = 76,
			align = "center",
			color = Palette.GAIN,
		}),
		Rule = e(MonolithText, {
			text = `Each new player your link or invite brings earns you {source and source.amount or 0}. Accounts under {PointsConfig.referralMinAccountAge} days old don't count.`,
			size = 34,
			weight = 800,
			position = UDim2.fromOffset(0, 520),
			height = 210,
			wrap = true,
			align = "center",
		}),
	})
end

function Invites.prompt(props: any): any
	return {
		text = "Invite friends",
		run = function()
			ShareLink.invite(props.userId)
		end,
	}
end

return Invites
