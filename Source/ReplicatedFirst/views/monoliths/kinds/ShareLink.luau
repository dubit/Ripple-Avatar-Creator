--!strict

--[[
	ShareLink monolith: the player's own referral link and its QR code.
	Every new player it brings earns them RAW Points (ReferralService). The
	prompt opens a window with the QR code again (to scan off the screen),
	the link to copy, and Roblox's invite prompt.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local LaunchData = require(ReplicatedStorage:WaitForChild("Utils"):WaitForChild("LaunchData"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local monoliths = script.Parent.Parent
local views = monoliths.Parent
local MonolithText = require(monoliths:WaitForChild("MonolithText"))
local QrTile = require(views:WaitForChild("components"):WaitForChild("QrTile"))
local PillButton = require(views:WaitForChild("components"):WaitForChild("PillButton"))
local WindowText = require(monoliths:WaitForChild("WindowText"))
local Tokens = require(views:WaitForChild("Tokens"))
local useSkin = require(views:WaitForChild("hooks"):WaitForChild("useSkin"))

local e = React.createElement

local ShareLink = {}

local function perInvite(): number
	local source = PointsConfig.sources.referral
	return source and source.amount or 0
end

-- Roblox's own invite prompt, carrying the referral too.
function ShareLink.invite(userId: number)
	local ok, err = pcall(function()
		local options = Instance.new("ExperienceInviteOptions")
		options.LaunchData = `r:{userId}`
		if SocialService:CanSendGameInviteAsync(Players.LocalPlayer) then
			SocialService:PromptGameInvite(Players.LocalPlayer, options)
		end
	end)
	if not ok then
		warn("[ShareLink] invite prompt failed:", err)
	end
end

function ShareLink.title(props: any): string
	return `{props.name}'s share link`
end

function ShareLink.face(props: any): any
	return e(React.Fragment, nil, {
		Qr = e(QrTile, {
			text = LaunchData.referralLink(props.userId),
			size = 380,
			position = UDim2.new(0.5, -190, 0, 20),
		}),
		Rule = e(MonolithText, {
			text = `Every new player your link brings: +{perInvite()} {PointsConfig.name}`,
			size = 30,
			weight = 800,
			position = UDim2.fromOffset(0, 430),
			height = 120,
			wrap = true,
			align = "center",
		}),
		Link = e(MonolithText, {
			text = LaunchData.referralLink(props.userId),
			size = 18,
			weight = 600,
			position = UDim2.fromOffset(0, 560),
			height = 80,
			wrap = true,
			align = "center",
			transparency = 0.35,
		}),
	})
end

function ShareLink.prompt(props: any): any
	return {
		text = "Copy link",
		run = function()
			props.openWindow()
		end,
	}
end

local function LinkWindow(props: any)
	local skin = useSkin()
	local link = LaunchData.referralLink(props.userId)
	return e(React.Fragment, nil, {
		Hint = e(WindowText, {
			text = `Scan it, or select the link below and copy it. New players it brings earn you {perInvite()} {PointsConfig.name} each.`,
			style = Tokens.type.meta,
			transparency = Tokens.alpha.textSoft,
			height = 40,
		}),
		Qr = e(QrTile, {
			text = link,
			size = skin.px(150),
			anchorPoint = Vector2.new(0.5, 0),
			position = UDim2.new(0.5, 0, 0, skin.px(46)),
		}),
		Box = e("Frame", {
			Position = UDim2.fromOffset(0, skin.px(204)),
			Size = UDim2.new(1, 0, 0, skin.px(64)),
			BackgroundColor3 = Tokens.color.inputWell,
			BorderSizePixel = 0,
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0, skin.px(14)) }),
			Text = e("TextBox", {
				Size = UDim2.new(1, -skin.px(24), 1, 0),
				Position = UDim2.fromOffset(skin.px(12), 0),
				BackgroundTransparency = 1,
				ClearTextOnFocus = false,
				TextEditable = false,
				TextWrapped = true,
				Text = link,
				TextSize = skin.px(14),
				FontFace = Tokens.font(700),
				TextColor3 = Tokens.color.white,
			}),
		}),
		Invite = e(PillButton, {
			variant = "pill",
			size = 44,
			width = 200,
			icon = "person_add",
			label = "Invite friends",
			position = UDim2.new(0, 0, 1, -skin.px(44)),
			onActivated = function()
				ShareLink.invite(props.userId)
			end,
		}),
	})
end

function ShareLink.window(props: any): any
	return e(LinkWindow, props)
end

return ShareLink
