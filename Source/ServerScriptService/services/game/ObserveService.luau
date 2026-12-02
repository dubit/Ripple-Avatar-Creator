--!strict

--[[
	ObserveService

	Tells the recommendation engine what players wear (POST /v1/observe on
	the engine's baseUrl, same key as /v1/recommend; the engine developer's
	endpoint, 2026-12-02), so it learns from real outfits. Kinds:

	  joined      the player's Roblox avatar when they join (AvatarService)
	  saved       an outfit saved here (OutfitsController Save / Overwrite)
	  published   an outfit shared or listed on Community (OutfitsController)
	  roblox      a look saved to the player's Roblox account (Save to Roblox
	              or Create avatar), sent once they confirm Roblox's prompt

	Fire and forget: one request per observation in its own thread, never
	waited on and never retried. The engine keeps the same outfit once per
	day, so repeats need no tracking here. A 400 is warned with the engine's
	reason (something we sent is wrong); other failures are warned too.
	With RecommendationEngineConfig.debug, each request and answer is
	printed. Off when the engine is (config.enabled false / no baseUrl).

	API:
		send(player, kind, items)   items: { { targetId, kind = "Asset" | "Bundle" } }
]]

local HttpService = game:GetService("HttpService")
local ServerScriptService = game:GetService("ServerScriptService")

local ObserveService = {}

export type Kind = "joined" | "saved" | "published" | "roblox"

local MAX_IDS = 100 -- per list, the engine's limit

-- The engine's config (Studio-authored, like RecommendationsController's).
local engineConfig: any = nil
local function engine(): any
	if engineConfig == nil then
		local module = ServerScriptService:WaitForChild("Config"):WaitForChild("RecommendationEngineConfig", 10)
		engineConfig = if module then require(module :: ModuleScript) else { enabled = false }
	end
	return engineConfig
end

local function post(config: any, body: string, label: string)
	local ok, response = pcall(function()
		local auth = HttpService:GetSecret(config.secretName):AddPrefix("Bearer ")
		return HttpService:RequestAsync({
			Url = config.baseUrl .. "/v1/observe",
			Method = "POST",
			Headers = { ["Content-Type"] = "application/json", Authorization = auth },
			Body = body,
		})
	end)
	if not ok then
		warn(`[ObserveService] {label} not sent: {response}`)
		return
	end
	if config.debug then
		print(`[ObserveService] {label}: {response.StatusCode} {response.Body}\nREQUEST {body}`)
	end
	if response.StatusCode == 400 then
		warn(`[ObserveService] engine refused {label} (400): {string.sub(response.Body or "", 1, 300)}\nREQUEST {body}`)
	elseif not response.Success then
		warn(`[ObserveService] {label}: engine answered {response.StatusCode} {string.sub(response.Body or "", 1, 200)}`)
	end
end

function ObserveService.send(player: Player, kind: Kind, items: { any })
	local userId = player.UserId
	if userId <= 0 then
		return -- Studio's test players
	end
	local assetIds, bundleIds, seen = {}, {}, {}
	for _, item in items do
		local id = item.targetId
		if type(id) ~= "number" or id <= 0 or id % 1 ~= 0 then
			continue
		end
		local key = `{item.kind}:{id}`
		if seen[key] then
			continue
		end
		seen[key] = true
		if item.kind == "Bundle" and #bundleIds < MAX_IDS then
			table.insert(bundleIds, id)
		elseif item.kind == "Asset" and #assetIds < MAX_IDS then
			table.insert(assetIds, id)
		end
	end
	if #assetIds + #bundleIds == 0 then
		return -- the engine needs at least one id
	end
	task.spawn(function()
		local config = engine()
		if not config.enabled or type(config.baseUrl) ~= "string" or config.baseUrl == "" then
			return
		end
		local body = HttpService:JSONEncode({
			observations = {
				{ userId = userId, kind = kind, assetIds = assetIds, bundleIds = bundleIds },
			},
		})
		post(config, body, `{kind} for {player.Name}`)
	end)
end

return ObserveService
