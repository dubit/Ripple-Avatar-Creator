--!strict

--[[
	NotificationsPrompt

	Asks the player to turn on experience notifications (Roblox's own
	opt-in prompt), so we can tell them when they're outbid or win an
	auction after they've left (features/points-auctions, user 2026-12-02:
	important). Asked at onboarding (OnboardingHint: a while after their
	first ring), on the Tasks monolith, and after a bid.

	Roblox decides whether the prompt can show (not under 13, not already
	on, not seen in the last 30 days) and only says when it closes, not what
	they chose. Its closing tells the server (Points "NotificationsPrompted"),
	which pays the "notifications" source once ever: the reward is for being
	asked, since the answer can't be checked (PLAN Q4).

	API:
		ask() -> boolean    (yields) true if the prompt was shown
]]

local ExperienceNotificationService = game:GetService("ExperienceNotificationService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("Network"))

local NotificationsPrompt = {}

local asking = false

ExperienceNotificationService.OptInPromptClosed:Connect(function()
	asking = false
	Network.Intent.Points:FireServer(Network.Actions.Points.NotificationsPrompted)
end)

function NotificationsPrompt.ask(): boolean
	if asking then
		return false
	end
	local ok, can = pcall(function()
		return ExperienceNotificationService:CanPromptOptInAsync()
	end)
	if not ok or not can then
		return false
	end
	asking = true
	local shown = pcall(function()
		ExperienceNotificationService:PromptOptIn()
	end)
	if not shown then
		asking = false
	end
	return shown
end

return NotificationsPrompt
