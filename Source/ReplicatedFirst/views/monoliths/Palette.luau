--!strict

--[[
	Palette

	The colours the onboarding monoliths' faces share, picked to read on
	all four stones (granite, slate, limestone, marble): dark ink, teal for
	points gained and magenta for points lost (they bounce off each other;
	the user, 2026-12-16: the old green didn't read on the granite). The
	light pair is for the same meaning on a dark window.
]]

return {
	INK = Color3.fromRGB(26, 26, 30),
	GAIN = Color3.fromRGB(0, 94, 90),
	LOSS = Color3.fromRGB(170, 14, 98),
	GAIN_LIGHT = Color3.fromRGB(96, 222, 204),
	LOSS_LIGHT = Color3.fromRGB(255, 122, 196),
}
