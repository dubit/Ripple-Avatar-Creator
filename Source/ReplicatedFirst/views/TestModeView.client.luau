--!strict

--[[
	TestModeView

	In test mode (ServerScriptService's services/framework/TestMode) only,
	which the server says with ReplicatedStorage's "TestMode" attribute: a
	badge always on screen, bottom centre, over everything else, so nobody
	mistakes a test server for the
	real game and QA can note which server they were on:

	  TEST MODE · fake purchases · server 3f9a1c · 78 RAW Points (12 held)

	The server is the first 6 characters of its JobId ("studio" in Studio).
	Its own ScreenGui (never the HUD's root: React clears its container).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- The server sets the attribute as it starts, before anyone joins; wait for
-- the game to load so it has replicated.
if not game:IsLoaded() then
	game.Loaded:Wait()
end
if ReplicatedStorage:GetAttribute("TestMode") == nil then
	return
end

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local ReactRoblox = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("ReactRoblox"))
local Network = require(ReplicatedStorage:WaitForChild("Network"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local views = script.Parent
local Tokens = require(views:WaitForChild("Tokens"))
local useBoltState = require(views:WaitForChild("hooks"):WaitForChild("useBoltState"))

local e = React.createElement

local YELLOW = Color3.fromRGB(255, 214, 10)
local SERVER = if RunService:IsStudio() then "studio" else string.sub(game.JobId, 1, 6)

local function Badge()
	local points = useBoltState(Network.State.Points, { ready = false, balance = 0, held = 0 } :: any)
	local text = `TEST MODE · fake purchases · server {SERVER}`
	if points.ready then
		text ..= ` · {Tokens.grouped(points.balance)} {PointsConfig.name}`
		if points.held > 0 then
			text ..= ` ({Tokens.grouped(points.held)} held)`
		end
	end
	return e("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = YELLOW,
		BorderSizePixel = 0,
		Text = text,
		TextSize = 15,
		FontFace = Tokens.font(800),
		TextColor3 = Color3.new(0, 0, 0),
	}, {
		Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		Padding = e("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }),
		Stroke = e("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
	})
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TestModeView"
screenGui.DisplayOrder = 1000
screenGui.IgnoreGuiInset = true
screenGui.ResetOnSpawn = false
screenGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

ReactRoblox.createRoot(screenGui):render(e(Badge))
