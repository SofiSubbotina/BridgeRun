--!strict
-- ChargeService.luau
-- Per-player jump charge: pickups fill it, a full charge buys a timed jump boost.
-- Server-authoritative: the client only displays ChargeUpdate and requests
-- ChargeActivate. Tuning lives in ServerStorage.Configs.JumpBoost.
-- The boost goes through SpeedEffect, so it stacks with jump zones.
-- Charge resets on every spawn, like planks (see MainGame).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage     = game:GetService("ServerStorage")

local PlayerStatus = require(script.Parent.PlayerStatus)
local SpeedEffect  = require(script.Parent.SpeedEffect)

local remotes    = ReplicatedStorage:WaitForChild("Remotes")
local evUpdate   = remotes:WaitForChild("ChargeUpdate")
local evActivate = remotes:WaitForChild("ChargeActivate")

local configs = ServerStorage:FindFirstChild("Configs")
local config  = assert(configs and configs:FindFirstChild("JumpBoost"), "ServerStorage.Configs.JumpBoost not found")

local SOURCE = "JumpBoost" -- SpeedEffect source key

local ChargeService = {}

type State = { charge: number, activeUntil: number }

-- states[userId] = { charge, activeUntil (os.clock time, 0 = not active) }
local states: { [number]: State } = {}

-- A missing or mistyped attribute fails loudly instead of silently breaking the boost.
local function setting(name: string): number
	local value = config:GetAttribute(name)
	assert(typeof(value) == "number", `{config:GetFullName()}: attribute '{name}' must be a Number`)
	return value
end

-- Tells the owner's client what to display. boostSeconds > 0 only in the update
-- that starts a boost, so the client can animate the drain without more traffic.
local function sendState(player: Player, boostSeconds: number)
	local state = states[player.UserId]
	evUpdate:FireClient(player, state and state.charge or 0, setting("ChargeMax"), boostSeconds)
end

-- Fresh state for a new character: no charge, no boost.
function ChargeService.Init(player: Player)
	states[player.UserId] = { charge = 0, activeUntil = 0 }
	sendState(player, 0)
end

function ChargeService.Cleanup(player: Player)
	states[player.UserId] = nil
end

function ChargeService.Get(player: Player): number
	local state = states[player.UserId]
	return state and state.charge or 0
end

function ChargeService.IsActive(player: Player): boolean
	local state = states[player.UserId]
	return state ~= nil and os.clock() < state.activeUntil
end

-- Adds charge, clamped to ChargeMax. Returns the new total.
function ChargeService.Add(player: Player, amount: number): number
	local state = states[player.UserId]
	if not state then return 0 end

	state.charge = math.clamp(state.charge + amount, 0, setting("ChargeMax"))
	sendState(player, 0)
	return state.charge
end

-- Spends a full charge and starts the boost. Returns its duration in seconds,
-- or nil if activation isn't allowed right now (not full, already active,
-- frozen at spawn, or dead). Only a successful activation consumes the charge.
function ChargeService.TryActivate(player: Player): number?
	local state = states[player.UserId]
	if not state then return nil end
	if PlayerStatus.Get(player) ~= "alive" then return nil end

	local character = player.Character
	local humanoid  = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then return nil end

	if os.clock() < state.activeUntil then return nil end
	if state.charge < setting("ChargeMax") then return nil end

	local duration = setting("Duration")
	state.charge      = 0
	state.activeUntil = os.clock() + duration

	-- Designer-facing value is an absolute jump power; SpeedEffect stacks multipliers.
	local multiplier = setting("BoostedJumpPower") / SpeedEffect.GetBaseJumpPower()
	SpeedEffect.ApplyJump(player, SOURCE, multiplier, duration)
	sendState(player, duration)

	return duration
end

-- Clients may spam this: TryActivate rejects everything except a legitimate
-- activation (full charge, alive, not already boosting).
evActivate.OnServerEvent:Connect(function(player: Player)
	ChargeService.TryActivate(player)
end)

return ChargeService