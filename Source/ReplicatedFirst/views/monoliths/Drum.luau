--!strict

--[[
	Drum

	Where things go round a monolith's drum (an upright cylinder: its
	height is its X). Its sides are `slots` evenly spaced slots, slot 1 out
	of the drum's front (its look vector), the rest round from there. The
	drum may be turning (Monoliths spins it): these follow it.

	  axisOf(drum)                 on the axis, level, looking out of the front
	  slotTurn(slot, slots)        a slot's turn from the front (about the axis)
	  slotFrame(drum, slot, slots) on the axis, looking out of the slot
]]

local Drum = {}

function Drum.axisOf(drum: BasePart): CFrame
	return CFrame.lookAt(drum.Position, drum.Position + drum.CFrame.LookVector)
end

function Drum.slotTurn(slot: number, slots: number): CFrame
	return CFrame.Angles(0, (slot - 1) * 2 * math.pi / slots, 0)
end

function Drum.slotFrame(drum: BasePart, slot: number, slots: number): CFrame
	return Drum.axisOf(drum) * Drum.slotTurn(slot, slots)
end

return Drum
