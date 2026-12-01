--!strict
-- ReplicatedStorage/Modules/ShopConfig.luau
-- Single source of truth for shop items and currency configuration.

export type ItemCategory = "Boost" | "Effect"

export type ItemConfig = {
	Id: string,
	Name: string,
	Description: string,
	Price: number,
	Category: ItemCategory,
	WalkSpeedBonus: number,
	Color: Color3,
}

local ShopConfig = {}

ShopConfig.StartingCoins = 50
ShopConfig.CoinPickupReward = 25
ShopConfig.CoinRespawnSeconds = 5

ShopConfig.Items = {
	{
		Id = "velocity_spark",
		Name = "Velocity Spark",
		Description = "+8 WalkSpeed with a cyan energy trail.",
		Price = 50,
		Category = "Boost",
		WalkSpeedBonus = 8,
		Color = Color3.fromRGB(56, 189, 248),
	},
	{
		Id = "golden_aura",
		Name = "Golden Aura",
		Description = "+4 WalkSpeed with a warm golden glow.",
		Price = 120,
		Category = "Effect",
		WalkSpeedBonus = 4,
		Color = Color3.fromRGB(250, 204, 21),
	},
	{
		Id = "crimson_surge",
		Name = "Crimson Surge",
		Description = "+14 WalkSpeed with crimson particles.",
		Price = 200,
		Category = "Boost",
		WalkSpeedBonus = 14,
		Color = Color3.fromRGB(248, 113, 113),
	},
	{
		Id = "emerald_relic",
		Name = "Emerald Relic",
		Description = "+10 WalkSpeed with an emerald aura.",
		Price = 350,
		Category = "Effect",
		WalkSpeedBonus = 10,
		Color = Color3.fromRGB(52, 211, 153),
	},
} :: { ItemConfig }

local itemsById: { [string]: ItemConfig } = {}
for _, item in ipairs(ShopConfig.Items) do
	itemsById[item.Id] = item
end

function ShopConfig.GetItem(itemId: string): ItemConfig?
	return itemsById[itemId]
end

return ShopConfig
