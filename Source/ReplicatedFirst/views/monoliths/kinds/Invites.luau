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
			size = 160,
			weight = 900,
			position = UDim2.fromOffset(0, 60),
			height = 190,
			align = "center",
		}),
		Label = e(MonolithText, {
			text = if count == 1 then "new player brought" else "new players brought",
			size = 34,
			weight = 800,
			position = UDim2.fromOffset(0, 250),
			align = "center",
		}),
		Earned = e(MonolithText, {
			text = `+{Tokens.grouped(earned)} {PointsConfig.name}`,
			size = 40,
			weight = 900,
			position = UDim2.fromOffset(0, 340),
			align = "center",
			color = Color3.fromRGB(30, 140, 90),
		}),
		Rule = e(MonolithText, {
			text = `Each new player your link or invite brings earns you {source and source.amount or 0}. Accounts under {PointsConfig.referralMinAccountAge} days old don't count.`,
			size = 24,
			weight = 700,
			position = UDim2.fromOffset(0, 480),
			height = 140,
			wrap = true,
			align = "center",
			transparency = 0.3,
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
