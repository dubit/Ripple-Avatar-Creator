--!strict

--[[
	Tasks monolith: the one-off ways to earn RAW Points (PointsConfig
	sources with `once`), done or not. The prompt does the first one left
	that the game can start: joining the group (Roblox's join prompt, then
	the server checks and pays), turning on notifications (Roblox's opt-in
	prompt; see features/points-auctions Task 7).
]]

local GroupService = game:GetService("GroupService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Network = require(ReplicatedStorage:WaitForChild("Network"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local monoliths = script.Parent.Parent
local MonolithText = require(monoliths:WaitForChild("MonolithText"))
local Palette = require(monoliths:WaitForChild("Palette"))
local NotificationsPrompt = require(monoliths.Parent:WaitForChild("NotificationsPrompt"))

local e = React.createElement

local Tasks = {}

-- The order they're listed in, and what doing one means.
local ORDER = { "group", "notifications" }
local ACTIONS: { [string]: { label: string, run: () -> () }? } = {
	group = {
		label = "Join the group",
		run = function()
			task.spawn(function()
				pcall(function()
					GroupService:PromptJoinAsync(PointsConfig.groupId)
				end)
				Network.Intent.Points:FireServer(Network.Actions.Points.CheckGroup)
			end)
		end,
	},
	notifications = {
		label = "Turn on notifications",
		run = function()
			task.spawn(NotificationsPrompt.ask)
		end,
	},
}

local function isDone(props: any, id: string): boolean
	return (props.points.totals[id] or 0) > 0
end

function Tasks.title(props: any): string
	return `{props.name}'s tasks`
end

function Tasks.face(props: any): any
	local rows = {}
	local y = 50
	for _, id in ORDER do
		local source = PointsConfig.sources[id]
		if not source then
			continue
		end
		local done = isDone(props, id)
		-- The task on its own line(s), what it pays underneath.
		rows[id] = e(React.Fragment, nil, {
			Label = e(MonolithText, {
				text = (if done then "✓ " else "") .. source.label,
				size = 46,
				weight = 800,
				position = UDim2.fromOffset(0, y),
				height = 60,
				wrap = true,
				transparency = if done then 0.15 else 0,
			}),
			Points = e(MonolithText, {
				text = `+{source.amount or 0} {PointsConfig.name}`,
				size = 40,
				weight = 900,
				position = UDim2.fromOffset(0, y + 60),
				height = 52,
				color = Palette.GAIN,
				transparency = if done then 0.15 else 0,
			}),
		})
		y += 160
	end
	rows.Footer = e(MonolithText, {
		text = `Each pays once. More ways to earn {PointsConfig.name} are coming.`,
		size = 34,
		weight = 800,
		position = UDim2.fromOffset(0, y + 40),
		height = 150,
		wrap = true,
	})
	return e(React.Fragment, nil, rows)
end

function Tasks.prompt(props: any): any
	for _, id in ORDER do
		local action = ACTIONS[id]
		if action and not isDone(props, id) then
			return { text = action.label, run = action.run }
		end
	end
	return nil
end

return Tasks
