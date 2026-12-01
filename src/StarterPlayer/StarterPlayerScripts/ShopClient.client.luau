--!strict
-- StarterPlayer/StarterPlayerScripts/ShopClient.client.luau
-- Builds the Shop & Inventory UI programmatically and syncs state with the server.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local ShopConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("ShopConfig"))
local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local shopActionRemote = remotesFolder:WaitForChild("ShopAction") :: RemoteFunction
local syncDataRemote = remotesFolder:WaitForChild("SyncPlayerData") :: RemoteEvent

type PlayerState = {
	Coins: number,
	OwnedItems: { [string]: boolean },
	EquippedItem: string?,
}

local currentState: PlayerState = {
	Coins = 0,
	OwnedItems = {},
	EquippedItem = nil,
}

local isRequestPending = false
local isShopOpen = false
local itemButtons: { [string]: TextButton } = {}
local itemCards: { [string]: Frame } = {}

-- Build ScreenGui
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "ShopInventoryUI"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

-- Top-left Coin HUD + Toggle Button
local hudContainer = Instance.new("Frame")
hudContainer.Name = "HudContainer"
hudContainer.Size = UDim2.fromOffset(290, 48)
hudContainer.Position = UDim2.new(0, 20, 0.5, -24)
hudContainer.BackgroundTransparency = 1
hudContainer.Parent = screenGui

local hudLayout = Instance.new("UIListLayout")
hudLayout.FillDirection = Enum.FillDirection.Horizontal
hudLayout.Padding = UDim.new(0, 10)
hudLayout.VerticalAlignment = Enum.VerticalAlignment.Center
hudLayout.Parent = hudContainer

local coinPill = Instance.new("Frame")
coinPill.Size = UDim2.fromOffset(145, 44)
coinPill.BackgroundColor3 = Color3.fromRGB(24, 24, 32)
coinPill.Parent = hudContainer

local coinCorner = Instance.new("UICorner")
coinCorner.CornerRadius = UDim.new(0, 10)
coinCorner.Parent = coinPill

local coinStroke = Instance.new("UIStroke")
coinStroke.Color = Color3.fromRGB(250, 204, 21)
coinStroke.Thickness = 1.5
coinStroke.Parent = coinPill

local coinLabel = Instance.new("TextLabel")
coinLabel.Size = UDim2.fromScale(1, 1)
coinLabel.BackgroundTransparency = 1
coinLabel.Font = Enum.Font.GothamBold
coinLabel.TextSize = 16
coinLabel.TextColor3 = Color3.fromRGB(254, 240, 138)
coinLabel.Text = "Coins: 0"
coinLabel.Parent = coinPill

local toggleButton = Instance.new("TextButton")
toggleButton.Size = UDim2.fromOffset(130, 44)
toggleButton.BackgroundColor3 = Color3.fromRGB(59, 130, 246)
toggleButton.Font = Enum.Font.GothamBold
toggleButton.TextSize = 15
toggleButton.TextColor3 = Color3.fromRGB(255, 255, 255)
toggleButton.Text = "Shop [B]"
toggleButton.AutoButtonColor = true
toggleButton.Parent = hudContainer

local toggleCorner = Instance.new("UICorner")
toggleCorner.CornerRadius = UDim.new(0, 10)
toggleCorner.Parent = toggleButton

-- Main Shop Window
local shopFrame = Instance.new("Frame")
shopFrame.Name = "ShopWindow"
shopFrame.AnchorPoint = Vector2.new(0.5, 0.5)
shopFrame.Size = UDim2.fromOffset(560, 420)
shopFrame.Position = UDim2.fromScale(0.5, 0.54)
shopFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
shopFrame.ClipsDescendants = true
shopFrame.Visible = false
shopFrame.Parent = screenGui

local shopCorner = Instance.new("UICorner")
shopCorner.CornerRadius = UDim.new(0, 14)
shopCorner.Parent = shopFrame

local shopStroke = Instance.new("UIStroke")
shopStroke.Color = Color3.fromRGB(63, 68, 88)
shopStroke.Thickness = 1.5
shopStroke.Parent = shopFrame

-- Header
local header = Instance.new("Frame")
header.Size = UDim2.new(1, 0, 0, 56)
header.BackgroundColor3 = Color3.fromRGB(28, 31, 42)
header.BorderSizePixel = 0
header.Parent = shopFrame

local headerCorner = Instance.new("UICorner")
headerCorner.CornerRadius = UDim.new(0, 14)
headerCorner.Parent = header

local titleLabel = Instance.new("TextLabel")
titleLabel.Size = UDim2.new(1, -70, 1, 0)
titleLabel.Position = UDim2.fromOffset(20, 0)
titleLabel.BackgroundTransparency = 1
titleLabel.Font = Enum.Font.GothamBold
titleLabel.TextSize = 20
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
titleLabel.TextColor3 = Color3.fromRGB(241, 245, 249)
titleLabel.Text = "Item Shop & Inventory"
titleLabel.Parent = header

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.fromOffset(34, 34)
closeButton.Position = UDim2.new(1, -46, 0.5, -17)
closeButton.BackgroundColor3 = Color3.fromRGB(239, 68, 68)
closeButton.Font = Enum.Font.GothamBold
closeButton.TextSize = 16
closeButton.TextColor3 = Color3.fromRGB(255, 255, 255)
closeButton.Text = "X"
closeButton.Parent = header

local closeCorner = Instance.new("UICorner")
closeCorner.CornerRadius = UDim.new(0, 8)
closeCorner.Parent = closeButton

-- Status Toast Banner
local statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -40, 0, 26)
statusLabel.Position = UDim2.fromOffset(20, 62)
statusLabel.BackgroundTransparency = 1
statusLabel.Font = Enum.Font.GothamMedium
statusLabel.TextSize = 14
statusLabel.TextColor3 = Color3.fromRGB(148, 163, 184)
statusLabel.Text = "Walk over golden coin pads to earn more Coins!"
statusLabel.Parent = shopFrame

-- Scrolling Item Grid
local scrollFrame = Instance.new("ScrollingFrame")
scrollFrame.Size = UDim2.new(1, -32, 1, -104)
scrollFrame.Position = UDim2.fromOffset(16, 92)
scrollFrame.BackgroundTransparency = 1
scrollFrame.BorderSizePixel = 0
scrollFrame.ScrollBarThickness = 6
scrollFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
scrollFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
scrollFrame.Parent = shopFrame

local gridLayout = Instance.new("UIGridLayout")
gridLayout.CellSize = UDim2.fromOffset(252, 146)
gridLayout.CellPadding = UDim2.fromOffset(14, 14)
gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
gridLayout.Parent = scrollFrame

local function showStatus(message: string, isSuccess: boolean)
	statusLabel.Text = message
	statusLabel.TextColor3 = if isSuccess
		then Color3.fromRGB(74, 222, 128)
		else Color3.fromRGB(248, 113, 113)
end

local function refreshUI()
	coinLabel.Text = string.format("Coins: %d", currentState.Coins)

	for _, item in ipairs(ShopConfig.Items) do
		local button = itemButtons[item.Id]
		local card = itemCards[item.Id]
		if not button or not card then
			continue
		end

		local cardStroke = card:FindFirstChildOfClass("UIStroke")
		local isOwned = currentState.OwnedItems[item.Id] == true
		local isEquipped = currentState.EquippedItem == item.Id

		if isEquipped then
			button.Text = "Equipped (Click to Unequip)"
			button.BackgroundColor3 = Color3.fromRGB(34, 197, 94)
			if cardStroke then
				cardStroke.Color = Color3.fromRGB(34, 197, 94)
			end
		elseif isOwned then
			button.Text = "Equip"
			button.BackgroundColor3 = Color3.fromRGB(59, 130, 246)
			if cardStroke then
				cardStroke.Color = Color3.fromRGB(59, 130, 246)
			end
		else
			button.Text = string.format("Buy (%d Coins)", item.Price)
			local canAfford = currentState.Coins >= item.Price
			button.BackgroundColor3 = if canAfford
				then Color3.fromRGB(234, 179, 8)
				else Color3.fromRGB(71, 85, 105)
			if cardStroke then
				cardStroke.Color = Color3.fromRGB(51, 58, 77)
			end
		end
	end
end

local function setShopOpen(open: boolean)
	isShopOpen = open
	if open then
		shopFrame.Visible = true
		shopFrame.Position = UDim2.fromScale(0.5, 0.54)
		TweenService:Create(
			shopFrame,
			TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = UDim2.fromScale(0.5, 0.5) }
		):Play()
	else
		shopFrame.Visible = false
	end
end

local function requestItemAction(itemId: string)
	if isRequestPending then
		return
	end

	local action = if currentState.OwnedItems[itemId] then "Equip" else "Buy"
	isRequestPending = true

	local ok, response = pcall(function()
		return shopActionRemote:InvokeServer(action, itemId)
	end)

	isRequestPending = false

	if ok and typeof(response) == "table" then
		showStatus(tostring(response.message), response.success == true)
	else
		showStatus("Server request failed.", false)
	end
end

-- Populate item cards
for index, item in ipairs(ShopConfig.Items) do
	local card = Instance.new("Frame")
	card.Name = item.Id
	card.LayoutOrder = index
	card.BackgroundColor3 = Color3.fromRGB(30, 34, 46)
	card.ClipsDescendants = true
	card.Parent = scrollFrame

	local cardCorner = Instance.new("UICorner")
	cardCorner.CornerRadius = UDim.new(0, 10)
	cardCorner.Parent = card

	local cardStroke = Instance.new("UIStroke")
	cardStroke.Color = Color3.fromRGB(51, 58, 77)
	cardStroke.Thickness = 1.5
	cardStroke.Parent = card

	local colorBar = Instance.new("Frame")
	colorBar.Size = UDim2.new(1, 0, 0, 6)
	colorBar.BackgroundColor3 = item.Color
	colorBar.BorderSizePixel = 0
	colorBar.Parent = card

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Size = UDim2.new(1, -20, 0, 26)
	nameLabel.Position = UDim2.fromOffset(10, 14)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Font = Enum.Font.GothamBold
	nameLabel.TextSize = 16
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.TextColor3 = Color3.fromRGB(248, 250, 252)
	nameLabel.Text = item.Name
	nameLabel.Parent = card

	local descLabel = Instance.new("TextLabel")
	descLabel.Size = UDim2.new(1, -20, 0, 44)
	descLabel.Position = UDim2.fromOffset(10, 42)
	descLabel.BackgroundTransparency = 1
	descLabel.Font = Enum.Font.Gotham
	descLabel.TextSize = 13
	descLabel.TextWrapped = true
	descLabel.TextXAlignment = Enum.TextXAlignment.Left
	descLabel.TextYAlignment = Enum.TextYAlignment.Top
	descLabel.TextColor3 = Color3.fromRGB(148, 163, 184)
	descLabel.Text = item.Description
	descLabel.Parent = card

	local actionButton = Instance.new("TextButton")
	actionButton.Size = UDim2.new(1, -20, 0, 36)
	actionButton.Position = UDim2.new(0, 10, 1, -46)
	actionButton.BackgroundColor3 = Color3.fromRGB(234, 179, 8)
	actionButton.Font = Enum.Font.GothamBold
	actionButton.TextSize = 14
	actionButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	actionButton.Text = "Buy"
	actionButton.Parent = card

	local btnCorner = Instance.new("UICorner")
	btnCorner.CornerRadius = UDim.new(0, 8)
	btnCorner.Parent = actionButton

	actionButton.MouseButton1Click:Connect(function()
		requestItemAction(item.Id)
	end)

	itemCards[item.Id] = card
	itemButtons[item.Id] = actionButton
end

toggleButton.MouseButton1Click:Connect(function()
	setShopOpen(not isShopOpen)
end)

closeButton.MouseButton1Click:Connect(function()
	setShopOpen(false)
end)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.KeyCode == Enum.KeyCode.B then
		setShopOpen(not isShopOpen)
	end
end)

syncDataRemote.OnClientEvent:Connect(function(newState: PlayerState)
	if typeof(newState) ~= "table" then
		return
	end
	currentState = newState
	refreshUI()
end)

refreshUI()

task.spawn(function()
	local ok, response = pcall(function()
		return shopActionRemote:InvokeServer("Sync", "")
	end)
	if ok and typeof(response) == "table" and response.success == true and typeof(response.data) == "table" then
		currentState = response.data
		refreshUI()
	end
end)
