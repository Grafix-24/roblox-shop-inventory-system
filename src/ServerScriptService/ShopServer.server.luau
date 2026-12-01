--!strict
-- ServerScriptService/ShopServer.server.luau
-- Server-authoritative controller for shop purchases, equipping, character effects, and coin pickups.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local ShopConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("ShopConfig"))
local DataManager = require(ServerScriptService:WaitForChild("Modules"):WaitForChild("DataManager"))

local BASE_WALK_SPEED = 16
local REQUEST_COOLDOWN_SECONDS = 0.25
local EFFECT_TAG_NAME = "ShopEquippedEffect"

type ShopActionResponse = {
	success: boolean,
	message: string?,
	data: DataManager.PlayerSaveData?,
}

local function getOrCreateFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

-- Create Remotes folder at runtime so setup requires no manual Remote instances.
local remotesFolder = getOrCreateFolder(ReplicatedStorage, "Remotes")

local shopActionRemote = Instance.new("RemoteFunction")
shopActionRemote.Name = "ShopAction"
shopActionRemote.Parent = remotesFolder

local syncDataRemote = Instance.new("RemoteEvent")
syncDataRemote.Name = "SyncPlayerData"
syncDataRemote.Parent = remotesFolder

local lastRequestTime: { [Player]: number } = {}

local function syncClient(player: Player)
	local payload = DataManager.SerializeForClient(player)
	if payload then
		syncDataRemote:FireClient(player, payload)
	end
end

local function clearEquippedEffects(character: Model)
	for _, descendant in ipairs(character:GetDescendants()) do
		if descendant:GetAttribute(EFFECT_TAG_NAME) == true then
			descendant:Destroy()
		end
	end
end

local function applyEquippedEffect(player: Player)
	local character = player.Character
	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not rootPart or not rootPart:IsA("BasePart") then
		return
	end

	clearEquippedEffects(character)

	local data = DataManager.GetData(player)
	if not data or not data.EquippedItem then
		humanoid.WalkSpeed = BASE_WALK_SPEED
		return
	end

	local item = ShopConfig.GetItem(data.EquippedItem)
	if not item then
		humanoid.WalkSpeed = BASE_WALK_SPEED
		return
	end

	humanoid.WalkSpeed = BASE_WALK_SPEED + item.WalkSpeedBonus

	-- Create visual attachment effects on HumanoidRootPart
	local topAttachment = Instance.new("Attachment")
	topAttachment.Name = "ShopEffectTop"
	topAttachment.Position = Vector3.new(0, 1, 0)
	topAttachment:SetAttribute(EFFECT_TAG_NAME, true)
	topAttachment.Parent = rootPart

	local bottomAttachment = Instance.new("Attachment")
	bottomAttachment.Name = "ShopEffectBottom"
	bottomAttachment.Position = Vector3.new(0, -1, 0)
	bottomAttachment:SetAttribute(EFFECT_TAG_NAME, true)
	bottomAttachment.Parent = rootPart

	local trail = Instance.new("Trail")
	trail.Name = "ShopTrail"
	trail.Attachment0 = topAttachment
	trail.Attachment1 = bottomAttachment
	trail.Color = ColorSequence.new(item.Color)
	trail.Lifetime = 0.45
	trail.LightEmission = 0.8
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail:SetAttribute(EFFECT_TAG_NAME, true)
	trail.Parent = rootPart

	local light = Instance.new("PointLight")
	light.Name = "ShopGlow"
	light.Color = item.Color
	light.Range = 12
	light.Brightness = 1.6
	light:SetAttribute(EFFECT_TAG_NAME, true)
	light.Parent = rootPart

	local particles = Instance.new("ParticleEmitter")
	particles.Name = "ShopParticles"
	particles.Color = ColorSequence.new(item.Color)
	particles.Rate = 18
	particles.Lifetime = NumberRange.new(0.5, 0.9)
	particles.Speed = NumberRange.new(1.5, 3)
	particles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 0),
	})
	particles.LightEmission = 0.9
	particles:SetAttribute(EFFECT_TAG_NAME, true)
	particles.Parent = rootPart
end

local function isRateLimited(player: Player): boolean
	local now = os.clock()
	local previous = lastRequestTime[player]
	if previous and (now - previous) < REQUEST_COOLDOWN_SECONDS then
		return true
	end
	lastRequestTime[player] = now
	return false
end

shopActionRemote.OnServerInvoke = function(player: Player, action: unknown, itemId: unknown): ShopActionResponse
	if typeof(action) ~= "string" or typeof(itemId) ~= "string" then
		return { success = false, message = "Invalid request format." }
	end

	if action == "Sync" then
		while DataManager.IsLoading(player) and player.Parent do
			task.wait(0.1)
		end
		return {
			success = true,
			data = DataManager.SerializeForClient(player),
		}
	end

	if isRateLimited(player) then
		return { success = false, message = "Slow down! Please wait a moment." }
	end

	if DataManager.IsLoading(player) then
		return { success = false, message = "Data is still loading." }
	end

	local data = DataManager.GetData(player)
	if not data then
		return { success = false, message = "Player data unavailable." }
	end

	local item = ShopConfig.GetItem(itemId)
	if not item then
		return { success = false, message = "Item does not exist." }
	end

	if action == "Buy" then
		if DataManager.OwnsItem(player, itemId) then
			return { success = false, message = "You already own this item." }
		end

		if data.Coins < item.Price then
			return { success = false, message = "Not enough Coins!" }
		end

		if not DataManager.SpendCoins(player, item.Price) then
			return { success = false, message = "Transaction failed." }
		end

		DataManager.GrantItem(player, itemId)
		syncClient(player)
		return { success = true, message = "Purchased " .. item.Name .. "!" }
	elseif action == "Equip" then
		if not DataManager.OwnsItem(player, itemId) then
			return { success = false, message = "You do not own this item." }
		end

		if data.EquippedItem == itemId then
			DataManager.SetEquippedItem(player, nil)
			applyEquippedEffect(player)
			syncClient(player)
			return { success = true, message = "Unequipped " .. item.Name .. "." }
		else
			DataManager.SetEquippedItem(player, itemId)
			applyEquippedEffect(player)
			syncClient(player)
			return { success = true, message = "Equipped " .. item.Name .. "!" }
		end
	end

	return { success = false, message = "Unknown action." }
end

local function createCoinPickups()
	local pickupsFolder = getOrCreateFolder(Workspace, "CoinPickups")

	if #pickupsFolder:GetChildren() > 0 then
		return
	end

	local spawnLocation = Workspace:FindFirstChildOfClass("SpawnLocation")
	local baseOrigin = if spawnLocation then spawnLocation.Position else Vector3.new(0, 0, 0)

	for index = 1, 6 do
		local coin = Instance.new("Part")
		coin.Name = "CoinPickup_" .. tostring(index)
		coin.Shape = Enum.PartType.Cylinder
		coin.Size = Vector3.new(0.6, 3, 3)
		coin.Material = Enum.Material.Neon
		coin.Color = Color3.fromRGB(250, 204, 21)
		coin.Anchored = true
		coin.CanCollide = false

		local angle = (index - 1) * (math.pi * 2 / 6)
		local offset = Vector3.new(math.cos(angle) * 14, 3, math.sin(angle) * 14)
		coin.CFrame = CFrame.new(baseOrigin + offset) * CFrame.Angles(0, 0, math.rad(90))
		coin.Parent = pickupsFolder

		local billboard = Instance.new("BillboardGui")
		billboard.Size = UDim2.fromOffset(100, 32)
		billboard.StudsOffset = Vector3.new(0, 2.5, 0)
		billboard.AlwaysOnTop = true
		billboard.Parent = coin

		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBold
		label.Text = string.format("+%d Coins", ShopConfig.CoinPickupReward)
		label.TextColor3 = Color3.fromRGB(254, 240, 138)
		label.TextStrokeTransparency = 0.2
		label.TextScaled = true
		label.Parent = billboard

		local isReady = true
		coin.Touched:Connect(function(hit: BasePart)
			if not isReady then
				return
			end

			local character = hit.Parent
			if not character or not character:IsA("Model") then
				return
			end

			local player = Players:GetPlayerFromCharacter(character)
			if not player or not DataManager.GetData(player) then
				return
			end

			isReady = false
			coin.Transparency = 0.75
			billboard.Enabled = false

			DataManager.AddCoins(player, ShopConfig.CoinPickupReward)
			syncClient(player)

			task.delay(ShopConfig.CoinRespawnSeconds, function()
				if coin.Parent then
					coin.Transparency = 0
					billboard.Enabled = true
					isReady = true
				end
			end)
		end)
	end
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function()
		task.defer(function()
			applyEquippedEffect(player)
		end)
	end)

	local data = DataManager.LoadPlayerData(player)
	if not data then
		return
	end

	syncClient(player)
	if player.Character then
		applyEquippedEffect(player)
	end
end

local function onPlayerRemoving(player: Player)
	lastRequestTime[player] = nil
	DataManager.UnloadPlayerData(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
DataManager.BindShutdownSave()
createCoinPickups()

-- Handle players who joined before this script finished initializing
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end
