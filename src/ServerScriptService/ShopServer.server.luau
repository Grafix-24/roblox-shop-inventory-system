-- Connected Discord-GitHub | Discord: 12samax | Roblox: Grafix_240
--!strict
-- ServerScriptService/ShopServer.server.luau
-- Server-authoritative Shop, Inventory, Character Effect, and CFrame/Metatable Coin Pickup system.

local Players = game:GetService("Players") -- Service managing player connections and character lifecycles
local ReplicatedStorage = game:GetService("ReplicatedStorage") -- Shared container accessible by both server and clients
local RunService = game:GetService("RunService") -- Service providing frame-stepped Heartbeat events for CFrame animation
local ServerScriptService = game:GetService("ServerScriptService") -- Server-only container protecting game logic from client access
local Workspace = game:GetService("Workspace") -- 3D world container holding physical parts and player characters

local ShopConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("ShopConfig")) -- Shared ModuleScript holding item prices and stats
local DataManager = require(ServerScriptService:WaitForChild("Modules"):WaitForChild("DataManager")) -- Server ModuleScript handling DataStore persistence

local BASE_WALK_SPEED = 16 -- Default Roblox Humanoid WalkSpeed baseline
local REQUEST_COOLDOWN_SECONDS = 0.25 -- Minimum delay between RemoteFunction calls per player to stop spam
local EFFECT_TAG_NAME = "ShopEquippedEffect" -- Custom Attribute tag used to cleanly identify and remove equipped effect instances
local COIN_COUNT = 6 -- Number of coin pickups arranged in a circle around spawn
local COIN_RADIUS = 14 -- Distance in studs from SpawnLocation to each coin pickup

type ShopActionResponse = {
	success: boolean,
	message: string?,
	data: DataManager.PlayerSaveData?,
}

type CoinNodeData = {
	Part: Part,
	Billboard: BillboardGui,
	BasePosition: Vector3,
	PhaseOffset: number,
	IsReady: boolean,
	TouchConnection: RBXScriptConnection?,
}

local CoinNode = {}
CoinNode.__index = CoinNode -- Metatable index lookup enabling OOP method calls on CoinNode instances

export type CoinNode = typeof(setmetatable({} :: CoinNodeData, CoinNode))

local activeCoins: { CoinNode } = {} -- Registry of active CoinNode instances updated by RunService.Heartbeat
local lastRequestTime: { [Player]: number } = {} -- Per-player timestamp map for server-side Remote rate-limiting

local function getOrCreateFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name) -- Look up existing child by name without yielding
	if existing and existing:IsA("Folder") then -- Runtime class check narrows Instance? safely to Folder
		return existing
	end

	local folder = Instance.new("Folder") -- Instantiate new Folder container when missing
	folder.Name = name -- Assign requested folder identifier
	folder.Parent = parent -- Parent after configuring properties to avoid unnecessary replication overhead
	return folder
end

local remotesFolder = getOrCreateFolder(ReplicatedStorage, "Remotes") -- Ensure Remotes container exists before clients wait on it

local shopActionRemote = Instance.new("RemoteFunction") -- Two-way remote for validated Buy/Equip/Sync requests
shopActionRemote.Name = "ShopAction" -- Name expected by ShopClient
shopActionRemote.Parent = remotesFolder -- Expose under ReplicatedStorage.Remotes

local syncDataRemote = Instance.new("RemoteEvent") -- One-way server-to-client remote for pushing updated player state
syncDataRemote.Name = "SyncPlayerData" -- Name expected by ShopClient
syncDataRemote.Parent = remotesFolder -- Expose under ReplicatedStorage.Remotes

local function syncClient(player: Player): ()
	local payload = DataManager.SerializeForClient(player) -- Clone session cache into a safe client-facing table
	if payload then -- Guard against players disconnecting before data finishes loading
		syncDataRemote:FireClient(player, payload) -- Push updated Coins, OwnedItems, and EquippedItem to that player only
	end
end

function CoinNode.new(origin: Vector3, index: number, totalCount: number, parentFolder: Folder): CoinNode
	local angle = (index - 1) * (math.pi * 2 / totalCount) -- Evenly space coins around a 360-degree (2*pi radians) circle
	local offset = Vector3.new(math.cos(angle) * COIN_RADIUS, 3, math.sin(angle) * COIN_RADIUS) -- Polar-to-Cartesian XZ offset at height 3
	local basePosition = origin + offset -- World-space center position for this coin's vertical bobbing

	local coinPart = Instance.new("Part") -- Create physical coin mesh primitive
	coinPart.Name = "CoinPickup_" .. tostring(index) -- Unique name for debugging in Workspace
	coinPart.Shape = Enum.PartType.Cylinder -- Cylinder primitive rotated sideways resembles a coin
	coinPart.Size = Vector3.new(0.6, 3, 3) -- Thin width on X-axis since Roblox cylinders align along X
	coinPart.Material = Enum.Material.Neon -- Neon material gives high visual contrast near spawn
	coinPart.Color = Color3.fromRGB(250, 204, 21) -- Gold RGB color matching the Coin HUD
	coinPart.Anchored = true -- Anchored so gravity does not drop the floating coin
	coinPart.CanCollide = false -- Non-collidable so players walk smoothly through the pickup trigger
	coinPart.CFrame = CFrame.new(basePosition) * CFrame.Angles(0, 0, math.rad(90)) -- Rotate 90 deg on Z so cylinder stands upright
	coinPart.Parent = parentFolder -- Place inside Workspace.CoinPickups

	local billboard = Instance.new("BillboardGui") -- World-space UI container always facing the player camera
	billboard.Size = UDim2.fromOffset(100, 32) -- Fixed pixel dimensions on screen
	billboard.StudsOffset = Vector3.new(0, 2.5, 0) -- Float label 2.5 studs above the coin center
	billboard.AlwaysOnTop = true -- Keep reward label legible even behind parts
	billboard.Parent = coinPart -- Attach BillboardGui to the coin Part

	local label = Instance.new("TextLabel") -- Text display inside the BillboardGui
	label.Size = UDim2.fromScale(1, 1) -- Fill the entire BillboardGui bounds
	label.BackgroundTransparency = 1 -- Transparent background so only text renders
	label.Font = Enum.Font.GothamBold -- Bold sans-serif font matching ShopClient UI
	label.Text = string.format("+%d Coins", ShopConfig.CoinPickupReward) -- Format reward amount from shared ShopConfig
	label.TextColor3 = Color3.fromRGB(254, 240, 138) -- Soft gold text color
	label.TextStrokeTransparency = 0.2 -- Dark outline improves readability against bright skyboxes
	label.TextScaled = true -- Scale text cleanly inside the BillboardGui
	label.Parent = billboard -- Parent into BillboardGui

	local selfData: CoinNodeData = {
		Part = coinPart,
		Billboard = billboard,
		BasePosition = basePosition,
		PhaseOffset = index * 0.8, -- Stagger sine wave phase per coin so they bob in a wave pattern
		IsReady = true,
		TouchConnection = nil,
	}

	local self = setmetatable(selfData, CoinNode) -- Bind CoinNode methods via __index metamethod
	self.TouchConnection = coinPart.Touched:Connect(function(hit: BasePart) -- Listen for character parts intersecting the coin
		self:HandleTouch(hit) -- Delegate touch validation and reward granting to instance method
	end)

	return self
end

function CoinNode.UpdateAnimation(self: CoinNode, elapsedTime: number): ()
	if not self.Part.Parent then -- Skip update if the coin was removed from Workspace
		return
	end

	local bobHeight = math.sin(elapsedTime * 2.5 + self.PhaseOffset) * 0.45 -- Sine wave vertical offset between -0.45 and +0.45 studs
	local spinAngle = (elapsedTime * 1.8 + self.PhaseOffset) % (math.pi * 2) -- Continuous Y-axis spin angle wrapped to 2*pi
	local targetPos = self.BasePosition + Vector3.new(0, bobHeight, 0) -- Apply vertical bobbing to base position
	self.Part.CFrame = CFrame.new(targetPos) * CFrame.Angles(0, spinAngle, math.rad(90)) -- Compose translation, Y-spin, and upright Z-tilt
end

function CoinNode.HandleTouch(self: CoinNode, hit: BasePart): ()
	if not self.IsReady then -- Debounce guard prevents multiple Touched events firing in one frame
		return
	end

	local character = hit.Parent -- Expect touched BasePart to belong to a character Model
	if not character or not character:IsA("Model") then -- Ignore non-Model hits such as terrain or loose parts
		return
	end

	local player = Players:GetPlayerFromCharacter(character) -- Resolve owning Player from the character Model
	if not player or not DataManager.GetData(player) then -- Ignore NPCs or players whose data is not loaded yet
		return
	end

	self.IsReady = false -- Lock coin during cooldown before modifying state
	self.Part.Transparency = 0.75 -- Dim coin visually to indicate cooldown state
	self.Billboard.Enabled = false -- Hide reward label while recharging

	DataManager.AddCoins(player, ShopConfig.CoinPickupReward) -- Credit coins in server-side DataManager
	syncClient(player) -- Push updated coin balance to client HUD immediately

	task.delay(ShopConfig.CoinRespawnSeconds, function(): () -- Non-blocking timer re-enables coin after respawn duration
		if self.Part.Parent then -- Verify coin still exists before restoring properties
			self.Part.Transparency = 0 -- Restore full visibility
			self.Billboard.Enabled = true -- Re-enable reward label
			self.IsReady = true -- Unlock coin for next collection
		end
	end)
end

local function clearEquippedEffects(character: Model): ()
	for _, descendant in ipairs(character:GetDescendants()) do -- Traverse all attachments, emitters, lights, and physics orbs
		if descendant:GetAttribute(EFFECT_TAG_NAME) == true then -- Only remove instances tagged by this system
			descendant:Destroy() -- Clean up old trails, constraints, and parts to prevent memory leaks
		end
	end
end

local function createFloatingOrb(character: Model, rootPart: BasePart, player: Player, color: Color3): ()
	local targetAttachment = Instance.new("Attachment") -- Target point mounted on HumanoidRootPart for physics constraints
	targetAttachment.Name = "ShopOrbTarget" -- Identifier for debugging
	targetAttachment.Position = Vector3.new(2.2, 1.8, 1.2) -- Offset above the player's right shoulder
	targetAttachment:SetAttribute(EFFECT_TAG_NAME, true) -- Tag so clearEquippedEffects cleans it up automatically
	targetAttachment.Parent = rootPart -- Parent to rootPart so it moves with the character

	local orb = Instance.new("Part") -- Floating physics-driven companion orb representing equipped item
	orb.Name = "ShopAuraOrb" -- Identifier for debugging
	orb.Shape = Enum.PartType.Ball -- Spherical primitive
	orb.Size = Vector3.new(0.9, 0.9, 0.9) -- Compact shoulder-companion size
	orb.Material = Enum.Material.Neon -- Glowing neon finish matching item color
	orb.Color = color -- Apply configured ShopConfig color
	orb.CanCollide = false -- Prevent physics collisions with walls or the player character
	orb.Massless = true -- Zero mass so the orb never pulls or slows down the player's physics
	orb.CFrame = rootPart.CFrame * CFrame.new(2.2, 1.8, 1.2) -- Spawn directly at initial shoulder offset in world space
	orb:SetAttribute(EFFECT_TAG_NAME, true) -- Tag for cleanup on unequip or switch

	local orbAttachment = Instance.new("Attachment") -- Source attachment centered inside the orb
	orbAttachment.Parent = orb -- Mount onto orb before wiring physics constraints

	local alignPos = Instance.new("AlignPosition") -- Physics constraint smoothly pulling orb toward targetAttachment
	alignPos.Attachment0 = orbAttachment -- Constrained attachment on the orb
	alignPos.Attachment1 = targetAttachment -- Goal attachment on HumanoidRootPart
	alignPos.MaxForce = 5000 -- Force cap keeping movement responsive
	alignPos.Responsiveness = 18 -- Smooth spring-like follow lag when sprinting or jumping
	alignPos.Parent = orb -- Store inside orb

	local alignOri = Instance.new("AlignOrientation") -- Physics constraint matching orb orientation to character
	alignOri.Attachment0 = orbAttachment -- Source orientation on orb
	alignOri.Attachment1 = targetAttachment -- Target orientation on rootPart
	alignOri.MaxTorque = 2000 -- Torque limit for smooth rotation
	alignOri.Responsiveness = 15 -- Smooth rotational damping
	alignOri.Parent = orb -- Store inside orb

	orb.Parent = character -- Parent into character Model inside Workspace

	if orb:IsDescendantOf(Workspace) and player:IsDescendantOf(Players) then -- Verify Workspace ancestry before assigning network ownership
		pcall(function(): () -- Guard against edge-case character despawn during ownership transfer
			orb:SetNetworkOwner(player) -- Delegate physics simulation to owning client for lag-free visual motion
		end)
	end
end

local function applyEquippedEffect(player: Player): ()
	local character = player.Character -- Fetch active character Model if spawned
	if not character then -- Exit early when character has not spawned yet
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid") -- Locate Humanoid controlling WalkSpeed
	local rootPart = character:FindFirstChild("HumanoidRootPart") -- Locate central physics root part
	if not humanoid or not rootPart or not rootPart:IsA("BasePart") then -- Verify both required character components exist
		return
	end

	clearEquippedEffects(character) -- Remove any previous item's trail, light, particles, and physics orb

	local data = DataManager.GetData(player) -- Read authoritative equipped item from server cache
	if not data or not data.EquippedItem then -- Reset to base speed when nothing is equipped
		humanoid.WalkSpeed = BASE_WALK_SPEED
		return
	end

	local item = ShopConfig.GetItem(data.EquippedItem) -- Look up item stats from shared config
	if not item then -- Fallback to base speed if config entry was removed
		humanoid.WalkSpeed = BASE_WALK_SPEED
		return
	end

	humanoid.WalkSpeed = BASE_WALK_SPEED + item.WalkSpeedBonus -- Apply server-authoritative movement speed bonus

	local topAttachment = Instance.new("Attachment") -- Upper attachment point for character Trail
	topAttachment.Name = "ShopEffectTop" -- Identifier for debugging
	topAttachment.Position = Vector3.new(0, 1, 0) -- 1 stud above rootPart center
	topAttachment:SetAttribute(EFFECT_TAG_NAME, true) -- Tag for cleanup
	topAttachment.Parent = rootPart -- Mount on rootPart

	local bottomAttachment = Instance.new("Attachment") -- Lower attachment point for character Trail
	bottomAttachment.Name = "ShopEffectBottom" -- Identifier for debugging
	bottomAttachment.Position = Vector3.new(0, -1, 0) -- 1 stud below rootPart center
	bottomAttachment:SetAttribute(EFFECT_TAG_NAME, true) -- Tag for cleanup
	bottomAttachment.Parent = rootPart -- Mount on rootPart

	local trail = Instance.new("Trail") -- Ribbon trail rendered behind moving character
	trail.Name = "ShopTrail" -- Identifier for debugging
	trail.Attachment0 = topAttachment -- Top edge of ribbon
	trail.Attachment1 = bottomAttachment -- Bottom edge of ribbon
	trail.Color = ColorSequence.new(item.Color) -- Match item accent color
	trail.Lifetime = 0.45 -- Duration trail segments stay visible
	trail.LightEmission = 0.8 -- Self-illumination for neon appearance
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2), -- Slightly translucent at character
		NumberSequenceKeypoint.new(1, 1), -- Fade smoothly to invisible at tail
	})
	trail:SetAttribute(EFFECT_TAG_NAME, true) -- Tag for cleanup
	trail.Parent = rootPart -- Attach to rootPart

	local light = Instance.new("PointLight") -- Dynamic local illumination around character
	light.Name = "ShopGlow" -- Identifier for debugging
	light.Color = item.Color -- Match item accent color
	light.Range = 12 -- Illumination radius in studs
	light.Brightness = 1.6 -- Moderate glow intensity
	light:SetAttribute(EFFECT_TAG_NAME, true) -- Tag for cleanup
	light.Parent = rootPart -- Attach to rootPart

	local particles = Instance.new("ParticleEmitter") -- Ambient particle aura around character
	particles.Name = "ShopParticles" -- Identifier for debugging
	particles.Color = ColorSequence.new(item.Color) -- Match item accent color
	particles.Rate = 18 -- Emit 18 particles per second
	particles.Lifetime = NumberRange.new(0.5, 0.9) -- Randomized lifespan per particle
	particles.Speed = NumberRange.new(1.5, 3) -- Gentle outward drift speed
	particles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35), -- Initial particle size
		NumberSequenceKeypoint.new(1, 0), -- Shrink to zero at end of life
	})
	particles.LightEmission = 0.9 -- Bright additive glow
	particles:SetAttribute(EFFECT_TAG_NAME, true) -- Tag for cleanup
	particles.Parent = rootPart -- Attach to rootPart

	createFloatingOrb(character, rootPart, player, item.Color) -- Spawn physics-driven floating shoulder orb
end

local function isRateLimited(player: Player): boolean
	local now = os.clock() -- High-resolution monotonic clock for cooldown measurement
	local previous = lastRequestTime[player] -- Read player's last accepted request timestamp
	if previous and (now - previous) < REQUEST_COOLDOWN_SECONDS then -- Reject calls faster than cooldown threshold
		return true
	end
	lastRequestTime[player] = now -- Record current timestamp on accepted request
	return false
end

shopActionRemote.OnServerInvoke = function(player: Player, action: unknown, itemId: unknown): ShopActionResponse
	if typeof(action) ~= "string" or typeof(itemId) ~= "string" then -- Validate incoming Remote arguments against exploit payloads
		return { success = false, message = "Invalid request format." }
	end

	if action == "Sync" then -- Initial state handshake invoked by ShopClient after connecting OnClientEvent
		while DataManager.IsLoading(player) and player.Parent do -- Yield cleanly until DataStore load finishes or player leaves
			task.wait(0.1)
		end
		return {
			success = true,
			data = DataManager.SerializeForClient(player),
		}
	end

	if isRateLimited(player) then -- Enforce cooldown on Buy/Equip mutations
		return { success = false, message = "Slow down! Please wait a moment." }
	end

	if DataManager.IsLoading(player) then -- Block purchases while DataStore read is still pending
		return { success = false, message = "Data is still loading." }
	end

	local data = DataManager.GetData(player) -- Retrieve cached player save table
	if not data then -- Guard against missing session data
		return { success = false, message = "Player data unavailable." }
	end

	local item = ShopConfig.GetItem(itemId) -- Verify requested itemId exists in authoritative ShopConfig
	if not item then -- Reject fabricated item IDs sent by exploiters
		return { success = false, message = "Item does not exist." }
	end

	if action == "Buy" then
		if DataManager.OwnsItem(player, itemId) then -- Prevent duplicate purchases
			return { success = false, message = "You already own this item." }
		end

		if data.Coins < item.Price then -- Verify server-side balance covers item price
			return { success = false, message = "Not enough Coins!" }
		end

		if not DataManager.SpendCoins(player, item.Price) then -- Deduct coins atomically and update leaderstats
			return { success = false, message = "Transaction failed." }
		end

		DataManager.GrantItem(player, itemId) -- Record ownership in session cache
		syncClient(player) -- Push updated balance and ownership to client UI
		return { success = true, message = "Purchased " .. item.Name .. "!" }
	elseif action == "Equip" then
		if not DataManager.OwnsItem(player, itemId) then -- Ensure player actually owns item before equipping
			return { success = false, message = "You do not own this item." }
		end

		if data.EquippedItem == itemId then -- Toggle off when clicking the currently equipped item
			DataManager.SetEquippedItem(player, nil) -- Clear equipped slot in session cache
			applyEquippedEffect(player) -- Remove visual effects and reset WalkSpeed
			syncClient(player) -- Refresh client button states
			return { success = true, message = "Unequipped " .. item.Name .. "." }
		else
			DataManager.SetEquippedItem(player, itemId) -- Store newly equipped item ID in session cache
			applyEquippedEffect(player) -- Apply speed boost, trail, particles, and physics orb
			syncClient(player) -- Refresh client button states
			return { success = true, message = "Equipped " .. item.Name .. "!" }
		end
	end

	return { success = false, message = "Unknown action." }
end

local function createCoinPickups(): ()
	local pickupsFolder = getOrCreateFolder(Workspace, "CoinPickups") -- Locate or create Workspace container for coins
	if #pickupsFolder:GetChildren() > 0 then -- Skip auto-generation if custom coins already exist
		return
	end

	local spawnLocation = Workspace:FindFirstChildOfClass("SpawnLocation") -- Center coin ring around SpawnLocation if present
	local baseOrigin = if spawnLocation then spawnLocation.Position else Vector3.new(0, 0, 0) -- Fallback to world origin

	for index = 1, COIN_COUNT do -- Instantiate COIN_COUNT metatable-backed CoinNode objects
		local node = CoinNode.new(baseOrigin, index, COIN_COUNT, pickupsFolder) -- Construct coin part, UI, and touch listener
		table.insert(activeCoins, node) -- Register in activeCoins for Heartbeat CFrame updates
	end

	local elapsedTime = 0 -- Accumulated server runtime in seconds for smooth periodic animation
	RunService.Heartbeat:Connect(function(deltaTime: number): () -- Update coin CFrames every physics frame
		elapsedTime += deltaTime -- Accumulate frame delta time
		for _, node in ipairs(activeCoins) do -- Iterate over all active CoinNode instances
			node:UpdateAnimation(elapsedTime) -- Update vertical sine bobbing and Y-axis rotation
		end
	end)
end

local function onPlayerAdded(player: Player): ()
	player.CharacterAdded:Connect(function(): () -- Re-apply equipped speed and aura whenever character respawns
		task.defer(function(): () -- Defer one tick so Humanoid and HumanoidRootPart finish parenting
			applyEquippedEffect(player)
		end)
	end)

	local data = DataManager.LoadPlayerData(player) -- Load saved DataStore profile into server session cache
	if not data then -- Stop if player left during DataStore yield
		return
	end

	syncClient(player) -- Push initial Coins, OwnedItems, and EquippedItem to client
	if player.Character then -- Handle edge case where character spawned before DataStore load finished
		applyEquippedEffect(player)
	end
end

local function onPlayerRemoving(player: Player): ()
	lastRequestTime[player] = nil -- Clean up rate-limit entry to prevent player reference memory leaks
	DataManager.UnloadPlayerData(player) -- Save DataStore profile and clear session cache
end

Players.PlayerAdded:Connect(onPlayerAdded) -- Handle new players joining the server
Players.PlayerRemoving:Connect(onPlayerRemoving) -- Save data and release references when players leave
DataManager.BindShutdownSave() -- Register BindToClose hook to flush all profiles on server shutdown
createCoinPickups() -- Spawn and animate interactive CoinNode ring near spawn

for _, player in ipairs(Players:GetPlayers()) do -- Catch players already present if script loaded after join
	task.spawn(onPlayerAdded, player) -- Initialize each existing player asynchronously
end
