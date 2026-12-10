--!strict

--[[
	FloatingItem (renders nothing in the React tree)

	A catalogue item's 3D model hovering over a monolith (this player's
	copy, made with ItemModel), bobbing and swaying a little, facing the
	way the slab faces (so it turns with a monolith that turns to the
	player). Items with no 3D view (ItemModel.supports) show nothing; the
	model is scaled to fit SIZE studs.

	Props:
	  slab       the monolith's slab: the item faces the way it faces
	  over?      the part it floats over (default the slab): its top,
	             at its centre (an upright cylinder: its drum)
	  assetId    the item
	  typeName   its asset type ("Hat", "ShirtAccessory", …)
	  height?    studs from the slab's top to the item's centre (default 4)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local views = script.Parent.Parent
local ItemModel = require(views:WaitForChild("catalogue"):WaitForChild("ItemModel"))

local SIZE = 13.5 -- studs: the model's longest side (user, 2026-12-09: big)
local BOB = 0.35 -- studs up and down
local BOB_PERIOD = 3 -- seconds
local SWAY = math.rad(18) -- either side of facing the front
local SWAY_PERIOD = 7 -- seconds

-- The top centre of a part standing upright (a cylinder lies along its X
-- axis, so an upright one's top is along X).
local function topOf(part: BasePart): Vector3
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
		local axis = part.CFrame.RightVector
		local up = if axis.Y >= 0 then axis else -axis
		return part.Position + up * part.Size.X / 2
	end
	return part.Position + part.CFrame.UpVector * part.Size.Y / 2
end

local function FloatingItem(props: { slab: BasePart, over: BasePart?, assetId: number, typeName: string, height: number? })
	React.useEffect(function()
		local item = {
			id = props.assetId,
			targetId = props.assetId,
			kind = "Asset",
			typeName = props.typeName,
			name = `Item {props.assetId}`,
			thumbnail = "rbxthumb",
		}
		if not ItemModel.supports(item) then
			return nil
		end
		local alive = true
		local model: Model? = nil
		local connection: RBXScriptConnection? = nil
		task.spawn(function()
			local built = ItemModel.build(item)
			if not alive or not built then
				return
			end
			local copy = built:Clone()
			-- Layered clothing: a part with a WrapLayer won't resize (so
			-- ScaleTo left it avatar-sized), and with no body to wrap onto
			-- it does nothing here.
			for _, wrap in copy:GetDescendants() do
				if wrap:IsA("WrapLayer") then
					wrap:Destroy()
				end
			end
			local centre, size = copy:GetBoundingBox()
			copy.WorldPivot = centre -- bob and sway about its middle
			local longest = math.max(size.X, size.Y, size.Z)
			if longest > 0 then
				copy:ScaleTo(copy:GetScale() * SIZE / longest)
			end
			ItemModel.place(copy, workspace)
			model = copy
			local clock = math.random() * BOB_PERIOD
			connection = RunService.RenderStepped:Connect(function(dt: number)
				clock += dt
				local slab = props.slab
				local top = CFrame.new(topOf(props.over or slab) + Vector3.new(0, props.height or 4, 0))
				local bob = math.sin(clock / BOB_PERIOD * 2 * math.pi) * BOB
				local sway = math.sin(clock / SWAY_PERIOD * 2 * math.pi) * SWAY
				-- Facing out of the slab's front (its look vector: an item's
				-- front is its model's look vector), turned a little.
				local facing = CFrame.lookAt(top.Position, top.Position + slab.CFrame.LookVector)
				copy:PivotTo(facing * CFrame.new(0, bob, 0) * CFrame.Angles(0, sway, 0))
			end)
		end)
		return function()
			alive = false
			if connection then
				connection:Disconnect()
			end
			if model then
				model:Destroy()
			end
		end
	end, { props.slab, props.over, props.assetId, props.typeName } :: { any })
	return nil
end

return FloatingItem
