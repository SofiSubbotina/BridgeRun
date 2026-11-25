--!strict
-- Knockback.luau
-- Single entry point for "shove this character with a velocity impulse" —
-- used by every trap that launches or knocks back a player
-- (SpinningLog, Trampoline, Geyser, ...).

local Debris = game:GetService("Debris")

local Knockback = {}

-- Overrides the root's velocity with `velocity` for `duration` seconds.
function Knockback.Apply(root: BasePart, velocity: Vector3, duration: number)
	local bv    = Instance.new("BodyVelocity")
	bv.Velocity = velocity
	bv.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
	bv.P        = math.huge
	bv.Parent   = root
	Debris:AddItem(bv, duration)
end

return Knockback