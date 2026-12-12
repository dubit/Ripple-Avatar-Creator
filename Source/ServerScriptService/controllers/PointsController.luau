--!strict

--[[
	PointsController

	The player's side of RAW Points (features/points-auctions). Points are
	only ever changed by the server (PointsService); clients ask it to
	check things they've done.

	Actions:
		CheckGroup()   after Roblox's join-group prompt (or any time): if
		               they're now in the Ripple group (PointsConfig.groupId,
		               asked afresh), the "group" source pays, once ever.
		               Also checked on every join.
		NotificationsPrompted()   Roblox's notifications opt-in prompt
		               closed (NotificationsPrompt): the "notifications"
		               source pays, once ever. Roblox doesn't say whether
		               they accepted, so being asked is what's rewarded
		               (PLAN Q4); a client could send this without the
		               prompt, which earns it the same once-only amount.

	"PointsHistory"(page?) (Bolt remote function): the player's own ledger,
	newest first: no page, the recent entries; 1..pages, older ones.
	-> { ok = true, entries, pages } or { ok = false, error = "busy" |
	"unavailable" }.

	Each player gets BUDGET requests per WINDOW seconds (actions and history
	together); past that, they're dropped (history says "busy").
]]

local GroupService = game:GetService("GroupService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local AbstractController = require(script.Parent.AbstractController)
local PointsService = require(ServerScriptService.services.game.PointsService)
local Network = require(ReplicatedStorage.Network)
local Bolt = require(ReplicatedStorage.Bolt)

local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local PointsController = {}
PointsController.__index = PointsController
setmetatable(PointsController, AbstractController)

export type PointsController = typeof(setmetatable({}, PointsController)) & AbstractController.AbstractController

local BUDGET = 10
local WINDOW = 10

local recent: { [Player]: { number } } = {}

local function allowed(player: Player): boolean
	local now = os.clock()
	local times = recent[player] or {}
	recent[player] = times
	while times[1] and now - times[1] > WINDOW do
		table.remove(times, 1)
	end
	if #times >= BUDGET then
		return false
	end
	table.insert(times, now)
	return true
end

-- In the group right now? (GetGroupsAsync, not IsInGroup: that's cached for
-- the session, so it would miss a join made a moment ago.) nil: couldn't say.
local function inGroup(userId: number): boolean?
	local ok, groups = pcall(function()
		return GroupService:GetGroupsAsync(userId)
	end)
	if not ok then
		warn(`[PointsController] couldn't read {userId}'s groups: {groups}`)
		return nil
	end
	for _, group in groups do
		if group.Id == PointsConfig.groupId then
			return true
		end
	end
	return false
end

local function checkGroup(player: Player)
	local source = PointsConfig.sources.group
	local amount = source and source.amount or 0
	if amount <= 0 or inGroup(player.UserId) ~= true then
		return
	end
	local ok, why = PointsService.credit(player.UserId, "group", amount, "group", tostring(PointsConfig.groupId))
	if not ok then
		warn(`[PointsController] group points for {player.Name}: {why}`)
	end
end

local function notificationsPrompted(player: Player)
	local source = PointsConfig.sources.notifications
	local amount = source and source.amount or 0
	if amount <= 0 then
		return
	end
	local ok, why = PointsService.credit(player.UserId, "notifications", amount, "notifications", nil)
	if not ok then
		warn(`[PointsController] notifications points for {player.Name}: {why}`)
	end
end

local ACTIONS = {
	[Network.Actions.Points.CheckGroup] = function(player: Player)
		checkGroup(player)
	end,
	[Network.Actions.Points.NotificationsPrompted] = function(player: Player)
		notificationsPrompted(player)
	end,
}

local function history(player: Player, page: any): any
	if not allowed(player) then
		return { ok = false, error = "busy" }
	end
	local entries, pages = PointsService.history(player.UserId, if type(page) == "number" then page else nil)
	if not entries then
		return { ok = false, error = "unavailable" }
	end
	return { ok = true, entries = entries, pages = pages }
end

function PointsController:executeAction(player: Player, action: Network.PointsAction, raw: any)
	if not allowed(player) then
		return
	end
	self:dispatchAction(ACTIONS, action, player, player, raw)
end

function PointsController.new(): PointsController
	local self = AbstractController.new("PointsController") :: any
	setmetatable(self, PointsController)

	self.intentEvent.OnServerEvent:Connect(function(player: Player, action: Network.PointsAction, raw: any)
		self:executeAction(player, action, raw)
	end)
	Bolt.RemoteFunction("PointsHistory").OnServerInvoke = history

	Players.PlayerAdded:Connect(function(player)
		checkGroup(player)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(checkGroup, player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		recent[player] = nil
	end)

	return self :: PointsController
end

return PointsController
