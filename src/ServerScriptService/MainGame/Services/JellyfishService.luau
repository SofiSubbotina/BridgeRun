--!nonstrict
-- JellyfishService.luau
-- Shared pool of jellyfish drifting on the water. They are placed near players,
-- explode on touch and reappear elsewhere. Started from MainGame, not from
-- InteractablesManager: the objects are cloned into a pool at runtime instead of
-- being tagged instances that already exist in the workspace.
--
-- ReplicatedStorage.Clones.Jellyfish   one MeshPart per type; its attributes define the type
-- ServerStorage.Configs.Jellyfish      Configuration with the rules shared by all types
-- Swim height is the Y of the template: it is never scripted.

local CollectionService = game:GetService("CollectionService")
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage     = game:GetService("ServerStorage")

local Knockback    = require(script.Parent.Knockback)
local PlankPenalty = require(script.Parent.PlankPenalty)
local PlankService = require(script.Parent.PlankService)
local PlayerStatus = require(script.Parent.PlayerStatus)

local remotes     = ReplicatedStorage:WaitForChild("Remotes")
local evUpdate    = remotes:WaitForChild("PlankUpdate")
local bonusEffect = remotes:WaitForChild("BonusEffect")

local NAME            = "Jellyfish" -- templates folder, Configuration and live-pool folder
local SAFE_GROUND_TAG = "SafeGround"

local MOVE_TICK       = 1 / 20 -- drift is slow, no need for per-frame updates
local MANAGE_INTERVAL = 1      -- sec between spawn / despawn checks
local SPAWN_ATTEMPTS  = 10     -- random spots tried per placement
local TARGET_ATTEMPTS = 5      -- random spots tried per drift leg
local ARRIVE_DISTANCE = 0.5    -- studs
local KNOCKBACK_TIME  = 0.2    -- sec

local rng = Random.new()

local pool = {}
local settings
local waterCFrame, waterHalfSize

-- ── Helpers ───────────────────────────────────────────────────────────────────

-- Attributes have no schema, so a missing or mistyped one fails loudly at startup.
-- A default is passed only for genuinely optional ones (an absent effect is off).
local function number(instance: Instance, name: string, default: number?): number
	local value = instance:GetAttribute(name)
	if value == nil then
		value = default
	end
	assert(typeof(value) == "number", `{instance:GetFullName()}: attribute '{name}' must be a Number`)
	return value
end

-- Is a point (XZ only) inside the water area, at least `margin` from its edge?
local function isInWater(point: Vector3, margin: number): boolean
	local relative = waterCFrame:PointToObjectSpace(point)
	return math.abs(relative.X) <= waterHalfSize.X - margin
		and math.abs(relative.Z) <= waterHalfSize.Z - margin
end

-- Is the box swept by a jellyfish from `from` to `to` free of SafeGround?
-- (from == to checks a single spot.) One oriented-box query covers the whole leg.
local function isPathClear(from: Vector3, to: Vector3, size: Vector3): boolean
	local safeGround = CollectionService:GetTagged(SAFE_GROUND_TAG)
	if #safeGround == 0 then
		return true
	end

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = safeGround

	local length = (to - from).Magnitude
	local center = from:Lerp(to, 0.5)
	local box    = if length > 0.01 then CFrame.lookAt(center, to) else CFrame.new(center)
	local width  = math.max(size.X, size.Z)

	return #workspace:GetPartBoundsInBox(box, Vector3.new(width, size.Y, length + width), params) == 0
end

-- Roots of every living character: jellyfish are placed around these.
local function getAnchors(): { BasePart }
	local anchors = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid  = character and character:FindFirstChildOfClass("Humanoid")
		local root      = character and character:FindFirstChild("HumanoidRootPart")
		if root and humanoid and humanoid.Health > 0 then
			table.insert(anchors, root)
		end
	end
	return anchors
end

-- ── Jellyfish ─────────────────────────────────────────────────────────────────

local Jellyfish = {}
Jellyfish.__index = Jellyfish

-- States: "swimming", or "waiting" (hidden until RespawnDelay passes and a spot is found).
function Jellyfish.new(template: BasePart, container: Instance)
	assert(template:IsA("BasePart"), `{template:GetFullName()} must be a MeshPart or Part`)

	local part = template:Clone()
	part.Parent = container

	local sound = part:FindFirstChild("ExplodeSound")
	assert(sound, `{part:GetFullName()} needs an 'ExplodeSound' child`)

	local emitters = {}
	for _, child in part:GetChildren() do
		if child:IsA("ParticleEmitter") then
			table.insert(emitters, { emitter = child, count = number(child, "EmitCount") })
		end
	end

	local self = setmetatable({
		_part             = part,
		_sound            = sound,
		_emitters         = emitters,
		_baseTransparency = part.Transparency,
		_rotation         = part.CFrame.Rotation,
		_fixedY           = part.Position.Y,
		_position         = part.Position,

		_speed          = number(part, "Speed"),        -- studs/s
		_respawnDelay   = number(part, "RespawnDelay"), -- sec: explosion -> next placement
		_plankReward    = math.floor(number(part, "PlankReward", 0)),
		_stealAmount    = math.floor(number(part, "StealAmount", 0)),
		_stealChance    = math.clamp(number(part, "StealChance", 1), 0, 1),
		_knockbackSpeed = number(part, "KnockbackSpeed", 0), -- studs/s, horizontal
		_knockbackUp    = number(part, "KnockbackUp", 0),    -- studs/s, vertical

		_state     = "waiting",
		_respawnAt = 0,
	}, Jellyfish)

	self:_setActive(false)
	part.Touched:Connect(function(hit)
		self:_onTouch(hit)
	end)

	return self
end

-- Body and touch trigger switch together, so a hidden jellyfish can never be hit.
-- These are the only properties changed at runtime; the rest is set on the template.
function Jellyfish:_setActive(active: boolean)
	self._part.Transparency = if active then self._baseTransparency else 1
	self._part.CanTouch     = active
end

function Jellyfish:_moveTo(position: Vector3)
	self._position    = position
	self._part.CFrame = CFrame.new(position) * self._rotation
end

function Jellyfish:_distanceToNearest(anchors: { BasePart }): number
	local nearest = math.huge
	for _, anchor in anchors do
		local p = anchor.Position
		nearest = math.min(nearest, Vector2.new(p.X - self._position.X, p.Z - self._position.Z).Magnitude)
	end
	return nearest
end

-- A free spot on the water in a ring around a random player, biased towards
-- where that player faces: the run is one-way, so behind them is wasted.
function Jellyfish:_findSpawnPosition(anchors: { BasePart }): Vector3?
	for _ = 1, SPAWN_ATTEMPTS do
		local anchor = anchors[rng:NextInteger(1, #anchors)]
		local look   = anchor.CFrame.LookVector
		local facing = Vector3.new(look.X, 0, look.Z)
		facing = if facing.Magnitude > 0.01 then facing.Unit else Vector3.zAxis

		local halfArc   = math.rad(settings.spawnArc) / 2
		local direction = CFrame.Angles(0, rng:NextNumber(-halfArc, halfArc), 0):VectorToWorldSpace(facing)
		local distance  = rng:NextNumber(settings.minSpawnDistance, settings.maxSpawnDistance)

		local origin = anchor.Position
		local spot   = Vector3.new(origin.X, self._fixedY, origin.Z) + direction * distance

		if isInWater(spot, self._part.Size.X / 2) and isPathClear(spot, spot, self._part.Size) then
			return spot
		end
	end
	return nil
end

-- Moves the jellyfish next to a player. When no free spot is found it stays
-- where it is and is retried on the next manage tick.
function Jellyfish:_place(anchors: { BasePart })
	local spot = self:_findSpawnPosition(anchors)
	if not spot then return end

	self:_moveTo(spot)
	self:_setActive(true)
	self._target = nil
	self._state  = "swimming"
end

function Jellyfish:_pickTarget(): Vector3?
	local size = self._part.Size
	for _ = 1, TARGET_ATTEMPTS do
		local angle  = rng:NextNumber(0, math.pi * 2)
		local length = rng:NextNumber(settings.wanderRadius * 0.4, settings.wanderRadius)
		local target = self._position + Vector3.new(math.cos(angle), 0, math.sin(angle)) * length

		if isInWater(target, size.X / 2) and isPathClear(self._position, target, size) then
			return target
		end
	end
	return nil
end

function Jellyfish:_applyEffects(player: Player, playerRoot: BasePart)
	if self._knockbackSpeed > 0 then
		local away = Vector3.new(
			playerRoot.Position.X - self._position.X,
			0,
			playerRoot.Position.Z - self._position.Z
		)
		local direction = if away.Magnitude > 0.01 then away.Unit else -playerRoot.CFrame.LookVector
		Knockback.Apply(playerRoot, direction * self._knockbackSpeed + Vector3.new(0, self._knockbackUp, 0), KNOCKBACK_TIME)
	end

	if self._plankReward > 0 then
		PlankService.Add(player, self._plankReward)
		evUpdate:FireAllClients(player.UserId, PlankService.Get(player))
		bonusEffect:FireClient(player, "bonus", string.format("+%d 🪵", self._plankReward))
	end

	if self._stealAmount > 0 and rng:NextNumber() < self._stealChance then
		local stolen = PlankPenalty.Steal(player, self._stealAmount)
		if stolen > 0 then
			bonusEffect:FireClient(player, "penalty", string.format("-%d 🪵", stolen))
		end
	end
end

function Jellyfish:_explode(player: Player, playerRoot: BasePart)
	-- State first: Touched fires several times per contact (one per body part).
	self._state     = "waiting"
	self._respawnAt = os.clock() + self._respawnDelay
	self:_setActive(false)

	self:_applyEffects(player, playerRoot)

	-- Played on the server, so everyone nearby sees and hears it (same as Geyser).
	-- The body is hidden but stays put until the next placement, so the slime can finish.
	self._sound:Play()
	for _, entry in self._emitters do
		entry.emitter:Emit(entry.count)
	end
end

function Jellyfish:_onTouch(hit: BasePart)
	if self._state ~= "swimming" then return end

	local character = hit:FindFirstAncestorOfClass("Model")
	local player    = character and Players:GetPlayerFromCharacter(character)
	if not player or PlayerStatus.Get(player) ~= "alive" then return end

	local humanoid   = character:FindFirstChildOfClass("Humanoid")
	local playerRoot = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not playerRoot or humanoid.Health <= 0 then return end

	self:_explode(player, playerRoot)
end

-- Called every MOVE_TICK.
function Jellyfish:Step(dt: number)
	if self._state ~= "swimming" then return end

	self._target = self._target or self:_pickTarget()
	if not self._target then return end -- boxed in, retried next tick

	local toTarget = self._target - self._position
	local step     = self._speed * dt

	if toTarget.Magnitude <= math.max(step, ARRIVE_DISTANCE) then
		self:_moveTo(self._target)
		self._target = nil
	else
		self:_moveTo(self._position + toTarget.Unit * step)
	end
end

-- Called every MANAGE_INTERVAL.
function Jellyfish:Manage(anchors: { BasePart }, now: number)
	if #anchors == 0 then return end

	if self._state == "waiting" then
		if now >= self._respawnAt then
			self:_place(anchors)
		end
	elseif self:_distanceToNearest(anchors) > settings.despawnDistance then
		self:_place(anchors) -- left behind: re-place near a player
	end
end

-- ── Service ───────────────────────────────────────────────────────────────────

local JellyfishService = {}

function JellyfishService.Start()
	local clones    = ReplicatedStorage:WaitForChild("Clones")
	local templates = clones:FindFirstChild(NAME)
	local configs   = ServerStorage:FindFirstChild("Configs")
	local config    = configs and configs:FindFirstChild(NAME)
	assert(templates, "ReplicatedStorage.Clones.Jellyfish not found")
	assert(config, "ServerStorage.Configs.Jellyfish not found")

	local water = clones:WaitForChild("WaterCollider")
	waterCFrame, waterHalfSize = water.CFrame, water.Size / 2

	settings = {
		minSpawnDistance = number(config, "MinSpawnDistance"), -- studs: ring around a player
		maxSpawnDistance = number(config, "MaxSpawnDistance"),
		despawnDistance  = number(config, "DespawnDistance"),  -- studs: farther than this from everyone => re-placed
		spawnArc         = number(config, "SpawnArc"),         -- degrees around the player's facing (360 = all around)
		wanderRadius     = number(config, "WanderRadius"),     -- studs: max length of one drift leg
	}

	local container = Instance.new("Folder")
	container.Name   = NAME
	container.Parent = workspace

	for _, template in templates:GetChildren() do
		for _ = 1, number(template, "PoolSize") do
			table.insert(pool, Jellyfish.new(template, container))
		end
	end

	task.spawn(function()
		local sinceManage = MANAGE_INTERVAL -- manage on the first tick
		while true do
			local dt = task.wait(MOVE_TICK)

			for _, jellyfish in pool do
				jellyfish:Step(dt)
			end

			sinceManage += dt
			if sinceManage >= MANAGE_INTERVAL then
				sinceManage = 0
				local anchors, now = getAnchors(), os.clock()
				for _, jellyfish in pool do
					jellyfish:Manage(anchors, now)
				end
			end
		end
	end)
end

return JellyfishService