--!strict
-- MirrorZones.luau
-- Client-side lookup of parts tagged "MirrorZone": tells AutoRun whether a
-- world position lies inside a zone where left/right steering is swapped.
-- Steering is decided on the client (AutoRun), so a zone needs no server code.

local CollectionService = game:GetService("CollectionService")

local TAG = "MirrorZone"

local MirrorZones = {}

local zones: { BasePart } = {}

-- Rebuilt from the tag on every change; zones are few and change rarely
-- (they stream in and out with the map).
local function refresh()
	zones = {}
	for _, instance in CollectionService:GetTagged(TAG) do
		if instance:IsA("BasePart") then
			table.insert(zones, instance)
		end
	end
end

refresh()
CollectionService:GetInstanceAddedSignal(TAG):Connect(refresh)
CollectionService:GetInstanceRemovedSignal(TAG):Connect(refresh)

-- X/Z check in the zone part's own space, height is ignored on purpose
-- (a zone is a stretch of the route, not a 3D box), same as CurrentZones.
function MirrorZones.IsMirrored(position: Vector3): boolean
	for _, part in zones do
		if part.Parent then
			local relative = part.CFrame:PointToObjectSpace(position)
			local half     = part.Size * 0.5
			if math.abs(relative.X) <= half.X and math.abs(relative.Z) <= half.Z then
				return true
			end
		end
	end
	return false
end

return MirrorZones