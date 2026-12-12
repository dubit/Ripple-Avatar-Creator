--!strict

--[[
	MonolithWindow

	The window a monolith's prompt opens (history, bidding, the link to
	copy), drawn over the HUD in its glass style. Closes on the close
	button or a tap outside (Monoliths also closes it on Back and when the
	player walks away).

	Props: title, onClose, size? (Vector2, design px; default WIDTH x
	HEIGHT); children: the content.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local views = script.Parent.Parent
local Tokens = require(views:WaitForChild("Tokens"))
local Press = require(views:WaitForChild("Press"))
local Sounds = require(views:WaitForChild("Sounds"))
local useSkin = require(views:WaitForChild("hooks"):WaitForChild("useSkin"))
local GlassPanel = require(views:WaitForChild("components"):WaitForChild("GlassPanel"))
local ShadowText = require(views:WaitForChild("components"):WaitForChild("ShadowText"))
local Icon = require(views:WaitForChild("components"):WaitForChild("Icon"))

local e = React.createElement

local WIDTH, HEIGHT = 460, 420

local function MonolithWindow(props: { title: string, onClose: () -> (), size: Vector2?, children: any })
	local skin = useSkin()
	local size = props.size or Vector2.new(WIDTH, HEIGHT)
	return e("TextButton", {
		Name = "MonolithWindow",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Tokens.color.black,
		BackgroundTransparency = 0.5,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 40,
		[React.Event.InputBegan] = Press.began(function() -- tap outside to close
			Sounds.play("back")
			props.onClose()
		end),
	}, {
		Dialog = e("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(skin.px(size.X), skin.px(size.Y)),
			BackgroundTransparency = 1,
			ZIndex = 41,
		}, {
			-- Swallow taps on the window so they don't close it.
			Block = e("TextButton", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Text = "",
				AutoButtonColor = false,
				ZIndex = 0,
			}),
			Panel = e(GlassPanel, {
				variant = "bar",
				cornerRadius = Tokens.radius.sidePanel,
				shadow = true,
			}, {
				Padding = e("UIPadding", {
					PaddingTop = UDim.new(0, skin.px(18)),
					PaddingBottom = UDim.new(0, skin.px(18)),
					PaddingLeft = UDim.new(0, skin.px(20)),
					PaddingRight = UDim.new(0, skin.px(20)),
				}),
				Title = e(ShadowText, { text = props.title, style = { size = 20, weight = 900 } }),
				Close = e("TextButton", {
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, 0, 0, -skin.px(4)),
					Size = UDim2.fromOffset(skin.px(32), skin.px(32)),
					BackgroundTransparency = 1,
					Text = "",
					[React.Event.Activated] = function()
						Sounds.play("back")
						props.onClose()
					end,
				}, {
					Icon = e(Icon, { name = "close", size = 22, anchorPoint = Vector2.new(0.5, 0.5), position = UDim2.fromScale(0.5, 0.5) }),
				}),
				Content = e("Frame", {
					Position = UDim2.fromOffset(0, skin.px(40)),
					Size = UDim2.new(1, 0, 1, -skin.px(40)),
					BackgroundTransparency = 1,
				}, props.children),
			}),
		}),
	})
end

return MonolithWindow
