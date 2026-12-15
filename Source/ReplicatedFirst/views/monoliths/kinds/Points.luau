--!strict

--[[
	Points monolith: the player's RAW Points: balance, what's held by their
	bids, and totals by source. The prompt opens the full history, newest
	first: the recent entries, then older pages as they ask for more
	("PointsHistory").
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Bolt = require(ReplicatedStorage:WaitForChild("Bolt"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local monoliths = script.Parent.Parent
local views = monoliths.Parent
local MonolithText = require(monoliths:WaitForChild("MonolithText"))
local WindowText = require(monoliths:WaitForChild("WindowText"))
local Tokens = require(views:WaitForChild("Tokens"))
local useSkin = require(views:WaitForChild("hooks"):WaitForChild("useSkin"))
local PillButton = require(views:WaitForChild("components"):WaitForChild("PillButton"))

local e = React.createElement

local historyRemote = Bolt.RemoteFunction("PointsHistory")

local GREEN = Color3.fromRGB(30, 140, 90)
local RED = Color3.fromRGB(180, 40, 60)

local Points = {}

local function signed(amount: number): string
	return (if amount >= 0 then "+" else "−") .. Tokens.grouped(math.abs(amount))
end

local function labelOf(source: string): string
	local entry = PointsConfig.sources[source]
	return if entry then entry.label else source
end

function Points.title(props: any): string
	return `{props.name}'s {PointsConfig.name}`
end

function Points.face(props: any): any
	local points = props.points
	local rows = {}
	local y = 330
	local sources = {}
	for id in points.totals do
		table.insert(sources, id)
	end
	table.sort(sources, function(a, b)
		return labelOf(a) < labelOf(b)
	end)
	for _, id in sources do
		local total = points.totals[id]
		rows[id] = e(React.Fragment, nil, {
			Label = e(MonolithText, { text = labelOf(id), size = 30, weight = 800, position = UDim2.fromOffset(0, y), width = UDim.new(1, -160) }),
			Amount = e(MonolithText, {
				text = signed(total),
				size = 30,
				weight = 900,
				position = UDim2.new(1, -160, 0, y),
				width = UDim.new(0, 160),
				align = "right",
				color = if total >= 0 then GREEN else RED,
			}),
		})
		y += 48
	end
	return e(React.Fragment, nil, {
		Balance = e(MonolithText, {
			text = if points.ready then Tokens.grouped(points.balance) else "…",
			size = 140,
			weight = 900,
			position = UDim2.fromOffset(0, 30),
			height = 170,
			align = "center",
		}),
		Detail = e(MonolithText, {
			text = if points.held > 0
				then `{Tokens.grouped(points.available)} to spend · {Tokens.grouped(points.held)} held in bids`
				else `{Tokens.grouped(points.available)} to spend`,
			size = 28,
			weight = 800,
			position = UDim2.fromOffset(0, 210),
			height = 70,
			wrap = true,
			align = "center",
			transparency = 0.25,
		}),
		Rows = e(React.Fragment, nil, rows),
		Footer = e(MonolithText, {
			text = "Spend them at the auctions",
			size = 24,
			weight = 700,
			position = UDim2.new(0, 0, 1, -40),
			align = "center",
			transparency = 0.35,
		}),
	})
end

function Points.prompt(props: any): any
	return {
		text = "History",
		run = function()
			props.openWindow()
		end,
	}
end

local function HistoryWindow(props: any)
	local skin = useSkin()
	local older, setOlder = React.useState({} :: { any })
	local nextPage, setNextPage = React.useState(nil :: number?)
	local loading, setLoading = React.useState(false)
	local failed, setFailed = React.useState(false)
	local pages = props.points.pages

	local function loadOlder()
		if loading then
			return
		end
		local page = nextPage or pages
		if page < 1 then
			return
		end
		setLoading(true)
		task.spawn(function()
			local ok, answer = pcall(function()
				return historyRemote:InvokeServer(page)
			end)
			setLoading(false)
			if ok and type(answer) == "table" and answer.ok and type(answer.entries) == "table" then
				setOlder(function(current)
					local merged = table.clone(current)
					for _, entry in answer.entries do
						table.insert(merged, entry)
					end
					return merged
				end)
				setNextPage(page - 1)
			else
				setFailed(true)
			end
		end)
	end

	local entries = table.clone(props.points.recent)
	for _, entry in older do
		table.insert(entries, entry)
	end
	local rows = {}
	for index, entry in entries do
		rows[`Row{index}`] = e("Frame", {
			Size = UDim2.new(1, 0, 0, skin.px(40)),
			BackgroundTransparency = 1,
			LayoutOrder = index,
		}, {
			When = e(WindowText, {
				text = os.date("%d %b %Y", entry.at) :: string,
				style = Tokens.type.hint,
				transparency = Tokens.alpha.textQuiet,
				width = UDim.new(0, skin.px(90)),
			}),
			What = e(WindowText, {
				text = labelOf(entry.source) .. (if entry.ref and (entry.source == "staff" or entry.source == "auction") then ` · {entry.ref}` else ""),
				style = Tokens.type.meta,
				position = UDim2.fromOffset(skin.px(96), 0),
				width = UDim.new(1, -skin.px(96 + 80)),
			}),
			Amount = e(WindowText, {
				text = signed(entry.amount),
				style = Tokens.type.bodyStrong,
				position = UDim2.new(1, -skin.px(80), 0, 0),
				width = UDim.new(0, skin.px(80)),
				align = "right",
				color = if entry.amount >= 0 then Color3.fromRGB(110, 220, 160) else Color3.fromRGB(255, 120, 130),
			}),
		})
	end
	local hasMore = (nextPage or pages) >= 1
	return e("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = skin.px(4),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		[React.Change.CanvasPosition] = function(frame: ScrollingFrame)
			-- Near the bottom: load the next older page.
			if hasMore and not loading and frame.CanvasPosition.Y + frame.AbsoluteWindowSize.Y >= frame.AbsoluteCanvasSize.Y - skin.px(80) then
				loadOlder()
			end
		end,
	}, {
		List = e("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, skin.px(2)) }),
		Rows = e(React.Fragment, nil, rows),
		Empty = if #entries == 0
			then e(WindowText, { text = `No {PointsConfig.name} yet.`, style = Tokens.type.meta, transparency = Tokens.alpha.textSoft, layoutOrder = 1 })
			else nil,
		More = if hasMore
			then e("Frame", { Size = UDim2.new(1, 0, 0, skin.px(48)), BackgroundTransparency = 1, LayoutOrder = #entries + 1 }, {
				Button = e(PillButton, {
					variant = "pill",
					size = 40,
					width = 160,
					label = if failed then "Try again" else "Older",
					loading = loading,
					onActivated = function()
						setFailed(false)
						loadOlder()
					end,
				}),
			})
			else nil,
	})
end

function Points.window(props: any): any
	return e(HistoryWindow, props)
end

return Points
