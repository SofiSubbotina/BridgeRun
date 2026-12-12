--!nonstrict
-- SpeedEffect.luau
-- Single source of a character's run speed and jump power. The base comes from
-- ServerStorage.Configs.Player (WalkSpeed; JumpPower); temporary effects (boost,
-- slow, stun, jump zones) are multipliers keyed by source. A source refreshes its
-- own effect, different sources multiply: a stun (0) during a boost gives 0, then
-- the boost resumes. Speed and jump are independent: Apply touches only speed,
-- ApplyJump only jump.
-- Effects belong to one character and are dropped with it on respawn.
-- SpawnGate / CharacterLock still write WalkSpeed/JumpPower directly to freeze (0) and unfreeze (base).

local Players       = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")

local configs = ServerStorage:FindFirstChild("Configs")
local config  = configs and configs:FindFirstChild("Player")
assert(config, "ServerStorage.Configs.Player not found")

local SpeedEffect = {}

-- states[player] = { humanoid = Humanoid, effects = { [source] = { speed, jump } } }
local states = {}

-- Read on every call, so a value changed in Studio applies from the next spawn.
function SpeedEffect.GetBaseSpeed(): number
	local speed = config:GetAttribute("WalkSpeed")
	assert(typeof(speed) == "number", `{config:GetFullName()}: attribute 'WalkSpeed' must be a Number`)
	return speed
end

function SpeedEffect.GetBaseJumpPower(): number
	local power = config:GetAttribute("JumpPower")
	assert(typeof(power) == "number", `{config:GetFullName()}: attribute 'JumpPower' must be a Number`)
	return power
end

local function recompute(state)
	local speed, jump = 1, 1
	for _, effect in state.effects do
		speed *= effect.speed
		jump  *= effect.jump
	end
	state.humanoid.WalkSpeed = SpeedEffect.GetBaseSpeed() * speed
	state.humanoid.JumpPower = SpeedEffect.GetBaseJumpPower() * jump
end

local function applyEffect(player: Player, source: string, speed: number, jump: number, duration: number)
	local character = player.Character
	local humanoid  = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then return end

	local state = states[player]
	if not state or state.humanoid ~= humanoid then
		state = { humanoid = humanoid, effects = {} } -- new character: old effects don't carry over
		states[player] = state
	end

	local effect = { speed = speed, jump = jump }
	state.effects[source] = effect
	recompute(state)

	task.delay(duration, function()
		if state.effects[source] ~= effect then return end -- refreshed by a newer apply
		state.effects[source] = nil
		if state.humanoid.Parent then
			recompute(state)
		end
	end)
end

-- Scales the player's run speed by `multiplier` for `duration` seconds
-- (> 1 boosts, < 1 slows, 0 stuns).
function SpeedEffect.Apply(player: Player, source: string, multiplier: number, duration: number)
	applyEffect(player, source, multiplier, 1, duration)
	end

-- Scales the player's jump power by `multiplier` for `duration` seconds
-- (> 1 boosts, < 1 weakens, 0 disables jumping).
function SpeedEffect.ApplyJump(player: Player, source: string, multiplier: number, duration: number)
	applyEffect(player, source, 1, multiplier, duration)
end

-- Removes a source's effect early (e.g. the player left a zone).
-- Safe to call when the source isn't active.
function SpeedEffect.Clear(player: Player, source: string)
	local state = states[player]
	if not state or not state.effects[source] then return end

		state.effects[source] = nil
		if state.humanoid.Parent then
			recompute(state)
		end
	end

Players.PlayerRemoving:Connect(function(player)
	states[player] = nil
end)

return SpeedEffect