--!strict

--[[
	NotificationsService (#17)

	Experience notifications to players who've turned them on
	(NotificationsPrompt asks them): when someone outbids them, and when
	they win an auction. Sent with Roblox's Open Cloud package
	(ServerScriptService.OpenCloud, Creator Store > Packages > "Open Cloud":
	Studio-authored, like the configs), which needs no API key.

	The text is a notification string made in the experience's Creator
	Dashboard (Engagement > Notifications), its asset id in
	ServerScriptService.Config.NotificationsConfig per experience; the
	parameter is {itemName}. An experience without one for a kind sends
	nothing for it, and says so (a warning, and notification_failed).

	Who gets one:
	  · outbid: the bidder pushed out of the winners by a bid
	    (AuctionService.bid), once per lot a day at most
	  · won: each winner when the lot settles, once per lot
	  · opened: players with points to spend when a lot opens
	    (AuctionService's announceOpening, #19), once per lot; parameter
	    {points}, their available RAW Points
	  · neither for a player on this server (they see it on the drum)
	Roblox delivers at most one a day per player per experience, only to
	opted-in players aged 13+; we don't add a cap of our own beyond the
	once per lot (MemoryStore "NotificationsSent", across servers).

	The notification's Join opens the experience with launchData
	"a:<lotId>|c:notify-<kind>": the player is put at that lot's drum
	(notification_join), and analytics records the join as campaign
	"notify-<kind>".

	Studio sends nothing (it prints what it would send) unless Workspace
	has TestNotifications = true, which also sends to players on this
	server, so a developer can test on themselves.

	A send Roblox fails on its side (HTTP 5xx, UNEXPECTED_ERROR, or the
	call erroring) is tried once more after a short pause; if that fails
	too, the claim is released so a later run (/auctionsmodel notify or
	announce) can send it (#23: about 9-35% of an opening sweep failed
	this way and stayed claimed for 45 days). Not opted in
	(FAILED_PRECONDITION) and Roblox's daily limit (RESOURCE_EXHAUSTED)
	keep their claim: retrying those can't help.

	Analytics: notification_sent { kind, lot_id, retried? },
	notification_failed { kind, lot_id, reason, status?, retried?,
	released? }, notification_join { lot_id, kind }.

	API:
		notify(userId, kind, lotId, itemName, points?)   fire and forget
		hasTemplate(kind) -> boolean   this experience has a string for it
]]

local CollectionService = game:GetService("CollectionService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local LaunchData = require(ReplicatedStorage:WaitForChild("Utils"):WaitForChild("LaunchData"))
local TestMode = require(ServerScriptService.services.framework.TestMode)
local NotificationsConfig = require(ServerScriptService:WaitForChild("Config"):WaitForChild("NotificationsConfig"))

local STUDIO = RunService:IsStudio()
local PACKAGE_WAIT = 10 -- seconds to wait for the Open Cloud package the first time
-- How long a sent notification blocks the same one (kind, lot, player).
local KEEP: { [string]: number } = {
	outbid = 20 * 3600, -- about a day: one outbid per lot a day
	won = 3888000, -- MemoryStore's longest (45 days): once
	opened = 3888000, -- once per lot
}
local ARRIVE_OFFSET = 16 -- studs in front of the drum a notification's join lands
local RETRY_DELAY = 5 -- seconds before the one retry of a Roblox-side failure (plus up to as much again, jittered)

export type Kind = "won" | "outbid" | "opened"

local NotificationsService = {}

local sent = MemoryStoreService:GetHashMap(TestMode.memoryPrefix .. "NotificationsSent")
local warned: { [string]: boolean } = {}

-- Lazy, like AbstractController (avoids a load-order dependency). For the
-- user whether or not they're on this server.
local analytics: any = nil
local function track(userId: number, eventName: string, params: { [string]: any })
	if analytics == nil then
		local ok, service = pcall(function()
			return require(ServerScriptService.services.framework.AnalyticsService)
		end)
		analytics = if ok then service else false
	end
	if analytics and analytics.isEnabled then
		analytics:trackUserEvent(userId, eventName, params)
	end
end

local function warnOnce(key: string, text: string)
	if not warned[key] then
		warned[key] = true
		warn(`[NotificationsService] {text}`)
	end
end

local package: any = nil -- the package's UserNotification module, or false if it isn't here
local function userNotifications(): any?
	if package == nil then
		local openCloud = ServerScriptService:WaitForChild("OpenCloud", PACKAGE_WAIT)
		local v2 = openCloud and openCloud:FindFirstChild("V2")
		local module = v2 and v2:FindFirstChild("UserNotification")
		if module and module:IsA("ModuleScript") then
			local ok, loaded = pcall(require, module)
			package = if ok then loaded else false
			if not ok then
				warn(`[NotificationsService] couldn't load the Open Cloud package: {loaded}`)
			end
		else
			package = false
		end
	end
	return if package then package else nil
end

-- Claims (kind, lot, player) across servers; false if it was already sent
-- (or MemoryStore couldn't say: better one too few than a duplicate).
local function claim(kind: Kind, lotId: string, userId: number): boolean
	local claimed = false
	local ok = pcall(function()
		sent:UpdateAsync(`{kind}:{lotId}:{userId}`, function(old: any)
			if old ~= nil then
				return nil
			end
			claimed = true
			return os.time()
		end, KEEP[kind])
	end)
	return ok and claimed
end

-- Gives a claim back, so the notification can be sent by a later run.
local function release(kind: Kind, lotId: string, userId: number): boolean
	local ok = pcall(function()
		sent:RemoveAsync(`{kind}:{lotId}:{userId}`)
	end)
	return ok
end

-- Roblox failed on its side (worth one more try, and worth releasing the
-- claim if that fails too), as opposed to an answer about the player.
local function transient(ok: boolean, status: number?, code: string?): boolean
	if not ok then
		return true -- the call itself errored
	end
	if code == "FAILED_PRECONDITION" or code == "RESOURCE_EXHAUSTED" then
		return false
	end
	return code == "UNEXPECTED_ERROR" or code == "INTERNAL" or code == "UNAVAILABLE" or (status ~= nil and status >= 500)
end

local function templateOf(kind: Kind): string?
	local templates = NotificationsConfig.templates[game.GameId]
	local messageId = templates and (templates :: any)[kind]
	return if type(messageId) == "string" and messageId ~= "" then messageId else nil
end

function NotificationsService.hasTemplate(kind: Kind): boolean
	return templateOf(kind) ~= nil
end

local function send(userId: number, kind: Kind, lotId: string, itemName: string, points: number?)
	local testing = STUDIO and workspace:GetAttribute("TestNotifications") == true
	local messageId = templateOf(kind)
	if not messageId then
		warnOnce(`template:{kind}`, `no "{kind}" notification string for experience {game.GameId} (NotificationsConfig): not sending`)
		track(userId, "notification_failed", { kind = kind, lot_id = lotId, reason = "no template" })
		return
	end
	if STUDIO and not testing then
		print(`[NotificationsService] Studio: would send "{kind}" to {userId} for {itemName} (set Workspace TestNotifications to send)`)
		return
	end
	if Players:GetPlayerByUserId(userId) and not testing then
		return -- here: the drum shows them
	end
	if not claim(kind, lotId, userId) then
		return
	end
	local notifications = userNotifications()
	if not notifications then
		warnOnce("package", "the Open Cloud package isn't in ServerScriptService (Creator Store > Packages > Open Cloud): not sending")
		track(userId, "notification_failed", { kind = kind, lot_id = lotId, reason = "no package" })
		return
	end
	local function attempt(): (boolean, number?, string?, any)
		local ok, result = pcall(function()
			return notifications.createUserNotification(userId, {
				payload = {
					messageId = messageId,
					type = "MOMENT",
					parameters = {
						itemName = { stringValue = itemName },
						points = if points then { stringValue = tostring(points) } else nil,
					},
					joinExperience = { launchData = `a:{lotId}|c:notify-{kind}` },
					analyticsData = { category = `auction-{kind}` },
				},
			})
		end)
		local status = if ok and type(result) == "table" then result.statusCode else nil
		local code = if ok and type(result) == "table" and type(result.error) == "table" then result.error.code else nil
		return ok, status, code, result
	end

	local ok, status, code, result = attempt()
	local retried = false
	if not (ok and status == 200) and transient(ok, status, code) then
		task.wait(RETRY_DELAY + math.random() * RETRY_DELAY)
		retried = true
		ok, status, code, result = attempt()
	end
	if ok and status == 200 then
		track(userId, "notification_sent", { kind = kind, lot_id = lotId, retried = if retried then true else nil })
		return
	end
	local released = transient(ok, status, code) and release(kind, lotId, userId)
	warn(`[NotificationsService] "{kind}" to {userId} for lot {lotId} failed{if retried then " twice" else ""}: {if ok then `{status} {code}` else result}{if released then " (claim released: a later run can send it)" else ""}`)
	track(userId, "notification_failed", {
		kind = kind,
		lot_id = lotId,
		reason = if ok then tostring(code or "http") else "error",
		status = status,
		retried = if retried then true else nil,
		released = if released then true else nil,
	})
end

function NotificationsService.notify(userId: number, kind: Kind, lotId: string, itemName: string, points: number?)
	task.spawn(send, userId, kind, lotId, itemName, points)
end

-- A join from a notification: put them at the lot's drum.
local function arrive(player: Player, lotId: string, kind: string?)
	local character = player.Character or player.CharacterAdded:Wait()
	character:WaitForChild("HumanoidRootPart")
	for _, monolith in CollectionService:GetTagged("Monolith") do
		if monolith:GetAttribute("LotId") == lotId and monolith:IsA("Model") and monolith:IsDescendantOf(workspace) then
			local at = monolith:GetPivot().Position
			character:PivotTo(CFrame.lookAt(at + Vector3.new(0, 0, -ARRIVE_OFFSET), at))
			break
		end
	end
	track(player.UserId, "notification_join", { lot_id = lotId, kind = kind })
end

function NotificationsService.init()
	Players.PlayerAdded:Connect(function(player: Player)
		local fields = LaunchData.parse(LaunchData.read(player))
		local lotId = fields.a
		if type(lotId) == "string" and string.match(lotId, "^[%w]+$") and #lotId <= 16 then
			local kind = if fields.c then string.match(fields.c, "^notify%-(%a+)$") else nil
			task.spawn(arrive, player, lotId, kind)
		end
	end)
end

-- Exposed for testing from a Server execute_luau.
NotificationsService._test = { transient = transient, claim = claim, release = release }

return NotificationsService
