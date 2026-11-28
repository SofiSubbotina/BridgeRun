--!nonstrict
-- SpeedEffect.luau
-- Single source of a character's run speed. The base comes from
-- ServerStorage.Configs.Player (WalkSpeed); temporary effects (boost, slow, stun)
-- are multipliers keyed by source. A source refreshes its own effect, different
-- sources multiply: a stun (0) during a boost gives 0, then the boost resumes.
-- Effects belong to one character and are dropped with it on respawn.
-- SpawnGate / CharacterLock still write WalkSpeed directly to freeze (0) and unfreeze (base).

local Players       = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")

local configs = ServerStorage:FindFirstChild("Configs")
local config  = configs and configs:FindFirstChild("Player")
assert(config, "ServerStorage.Configs.Player not found")

local SpeedEffect = {}

-- states[player] = { humanoid = Humanoid, effects = { [source] = { multiplier } } }
local states = {}

-- Read on every call, so a value changed in Studio applies from the next spawn.
function SpeedEffect.GetBaseSpeed(): number
	local speed = config:GetAttribute("WalkSpeed")
	assert(typeof(speed) == "number", `{config:GetFullName()}: attribute 'WalkSpeed' must be a Number`)
	return speed
end

local function recompute(state)
	local multiplier = 1
	for _, effect in state.effects do
		multiplier *= effect.multiplier
	end
	state.humanoid.WalkSpeed = SpeedEffect.GetBaseSpeed() * multiplier
end

-- Scales the player's run speed by `multiplier` for `duration` seconds
-- (> 1 boosts, < 1 slows, 0 stuns).
function SpeedEffect.Apply(player: Player, source: string, multiplier: number, duration: number)
	local character = player.Character
	local humanoid  = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then return end

	local state = states[player]
	if not state or state.humanoid ~= humanoid then
		state = { humanoid = humanoid, effects = {} } -- new character: old effects don't carry over
		states[player] = state
	end

	local effect = { multiplier = multiplier }
	state.effects[source] = effect
	recompute(state)

	task.delay(duration, function()
		if state.effects[source] ~= effect then return end -- refreshed by a newer Apply
		state.effects[source] = nil
		if state.humanoid.Parent then
			recompute(state)
		end
	end)
end

Players.PlayerRemoving:Connect(function(player)
	states[player] = nil
end)

return SpeedEffect