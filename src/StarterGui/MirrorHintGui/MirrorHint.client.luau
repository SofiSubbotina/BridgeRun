--!nonstrict
-- MirrorHint.client.luau
-- Banner and sound for mirror zones, client-side (same MirrorZone tag as AutoRun):
-- when the character enters a zone the sound plays once and the banner blinks
-- until the character leaves it.

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")

local player      = Players.LocalPlayer
local MirrorZones = require(player:WaitForChild("PlayerScripts"):WaitForChild("Modules"):WaitForChild("MirrorZones"))

local banner = script.Parent:WaitForChild("Banner")
local label  = banner:WaitForChild("Label")
local sound  = workspace:WaitForChild("Sounds"):WaitForChild("MirrorZoneSound")

local BLINK_SPEED = 10  -- blink rate, radians per second
local BLINK_DEPTH = 0.6 -- how transparent the text gets at its dimmest (0..1)

local inside = false

RunService.RenderStepped:Connect(function()
	local character = player.Character
	local root      = character and character:FindFirstChild("HumanoidRootPart")
	local nowInside = root ~= nil and MirrorZones.IsMirrored(root.Position)

	if nowInside ~= inside then
		inside         = nowInside
		banner.Visible = inside
		if inside then
			sound:Play()
		end
	end

	if inside then
		label.TextTransparency = BLINK_DEPTH * 0.5 * (1 + math.sin(os.clock() * BLINK_SPEED))
	end
end)