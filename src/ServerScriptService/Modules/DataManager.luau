--!strict
-- ServerScriptService/Modules/DataManager.luau
-- Handles DataStore loading, session caching, retry logic, and safe saving.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ShopConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("ShopConfig"))

export type PlayerSaveData = {
	Coins: number,
	OwnedItems: { [string]: boolean },
	EquippedItem: string?,
}

local DATASTORE_NAME = "ShopInventoryShowcase_v1"
local MAX_RETRIES = 3
local RETRY_DELAY_SECONDS = 1

local playerStore = DataStoreService:GetDataStore(DATASTORE_NAME)
local sessionCache: { [Player]: PlayerSaveData } = {}
local loadingPlayers: { [Player]: boolean } = {}

local DataManager = {}

local function createDefaultData(): PlayerSaveData
	return {
		Coins = ShopConfig.StartingCoins,
		OwnedItems = {},
		EquippedItem = nil,
	}
end

local function reconcileData(rawData: any): PlayerSaveData
	local cleanData = createDefaultData()
	if typeof(rawData) ~= "table" then
		return cleanData
	end

	if typeof(rawData.Coins) == "number" and rawData.Coins >= 0 then
		cleanData.Coins = math.floor(rawData.Coins)
	end

	if typeof(rawData.OwnedItems) == "table" then
		for itemId, owned in pairs(rawData.OwnedItems) do
			if typeof(itemId) == "string" and owned == true and ShopConfig.GetItem(itemId) ~= nil then
				cleanData.OwnedItems[itemId] = true
			end
		end
	end

	if typeof(rawData.EquippedItem) == "string" and cleanData.OwnedItems[rawData.EquippedItem] then
		cleanData.EquippedItem = rawData.EquippedItem
	end

	return cleanData
end

local function getDataKey(player: Player): string
	return "Player_" .. tostring(player.UserId)
end

local function updateLeaderstats(player: Player, coins: number)
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		return
	end

	local coinsValue = leaderstats:FindFirstChild("Coins")
	if coinsValue and coinsValue:IsA("IntValue") then
		coinsValue.Value = coins
	end
end

local function setupLeaderstats(player: Player, initialCoins: number)
	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"

	local coinsValue = Instance.new("IntValue")
	coinsValue.Name = "Coins"
	coinsValue.Value = initialCoins
	coinsValue.Parent = leaderstats

	leaderstats.Parent = player
end

function DataManager.LoadPlayerData(player: Player): PlayerSaveData?
	if sessionCache[player] then
		return sessionCache[player]
	end

	loadingPlayers[player] = true
	local key = getDataKey(player)
	local loadedRaw: any = nil
	local loadSuccess = false

	for attempt = 1, MAX_RETRIES do
		local ok, result = pcall(function()
			return playerStore:GetAsync(key)
		end)

		if ok then
			loadedRaw = result
			loadSuccess = true
			break
		else
			warn(string.format("[DataManager] Load attempt %d failed for %s: %s", attempt, player.Name, tostring(result)))
			if attempt < MAX_RETRIES then
				task.wait(RETRY_DELAY_SECONDS * attempt)
			end
		end
	end

	loadingPlayers[player] = nil

	if not player:IsDescendantOf(Players) then
		return nil
	end

	if not loadSuccess then
		warn(string.format("[DataManager] Falling back to default session data for %s (check Studio API access).", player.Name))
	end

	local data = reconcileData(loadedRaw)
	sessionCache[player] = data
	setupLeaderstats(player, data.Coins)

	return data
end

function DataManager.SavePlayerData(player: Player): boolean
	local data = sessionCache[player]
	if not data then
		return false
	end

	local key = getDataKey(player)

	for attempt = 1, MAX_RETRIES do
		local ok, err = pcall(function()
			playerStore:UpdateAsync(key, function()
				return {
					Coins = data.Coins,
					OwnedItems = data.OwnedItems,
					EquippedItem = data.EquippedItem,
				}
			end)
		end)

		if ok then
			return true
		else
			warn(string.format("[DataManager] Save attempt %d failed for %s: %s", attempt, player.Name, tostring(err)))
			if attempt < MAX_RETRIES then
				task.wait(RETRY_DELAY_SECONDS * attempt)
			end
		end
	end

	return false
end

function DataManager.UnloadPlayerData(player: Player)
	DataManager.SavePlayerData(player)
	sessionCache[player] = nil
	loadingPlayers[player] = nil
end

function DataManager.GetData(player: Player): PlayerSaveData?
	return sessionCache[player]
end

function DataManager.IsLoading(player: Player): boolean
	return loadingPlayers[player] == true
end

function DataManager.AddCoins(player: Player, amount: number): number?
	local data = sessionCache[player]
	if not data or amount <= 0 then
		return nil
	end

	data.Coins += math.floor(amount)
	updateLeaderstats(player, data.Coins)
	return data.Coins
end

function DataManager.SpendCoins(player: Player, amount: number): boolean
	local data = sessionCache[player]
	if not data or amount < 0 then
		return false
	end

	if data.Coins < amount then
		return false
	end

	data.Coins -= math.floor(amount)
	updateLeaderstats(player, data.Coins)
	return true
end

function DataManager.OwnsItem(player: Player, itemId: string): boolean
	local data = sessionCache[player]
	if not data then
		return false
	end

	return data.OwnedItems[itemId] == true
end

function DataManager.GrantItem(player: Player, itemId: string): boolean
	local data = sessionCache[player]
	if not data or ShopConfig.GetItem(itemId) == nil then
		return false
	end

	data.OwnedItems[itemId] = true
	return true
end

function DataManager.SetEquippedItem(player: Player, itemId: string?): boolean
	local data = sessionCache[player]
	if not data then
		return false
	end

	if itemId ~= nil and not data.OwnedItems[itemId] then
		return false
	end

	data.EquippedItem = itemId
	return true
end

function DataManager.SerializeForClient(player: Player): PlayerSaveData?
	local data = sessionCache[player]
	if not data then
		return nil
	end

	local ownedCopy: { [string]: boolean } = {}
	for id, isOwned in pairs(data.OwnedItems) do
		ownedCopy[id] = isOwned
	end

	return {
		Coins = data.Coins,
		OwnedItems = ownedCopy,
		EquippedItem = data.EquippedItem,
	}
end

function DataManager.BindShutdownSave()
	game:BindToClose(function()
		if RunService:IsStudio() then
			-- Allow quick shutdown in Studio while still saving active sessions.
			for player in pairs(sessionCache) do
				DataManager.SavePlayerData(player)
			end
			return
		end

		local remaining = 0
		for player in pairs(sessionCache) do
			remaining += 1
			task.spawn(function()
				DataManager.SavePlayerData(player)
				remaining -= 1
			end)
		end

		local startTime = os.clock()
		while remaining > 0 and (os.clock() - startTime) < 10 do
			task.wait(0.1)
		end
	end)
end

return DataManager
