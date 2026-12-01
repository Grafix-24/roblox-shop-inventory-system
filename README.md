# Roblox Shop, Inventory & Data Saving System (Luau)

A clean, modular, server-authoritative **Shop, Inventory, and DataStore** system built in typed **Luau** for Roblox Studio.

## Features
- **Server-Authoritative Security:** All prices, ownership checks, currency deductions, and cooldowns are validated on the server (`ShopServer.server.luau`). The client only requests actions (`Buy` / `Equip`).
- **Modular Architecture:** Shared item configuration (`ShopConfig.luau`), dedicated DataStore persistence (`DataManager.luau`), server controller (`ShopServer.server.luau`), and programmatic UI client (`ShopClient.client.luau`).
- **Safe DataStore Persistence:** Includes `pcall` retry logic, in-memory session caching, `leaderstats` syncing, and `BindToClose` shutdown protection.
- **Live Visual Gameplay:** Includes auto-generated Coin Pickups in Workspace and equippable character effects (custom `WalkSpeed` bonus, `Trail`, `ParticleEmitter`, and `PointLight`).
- **Polished Responsive UI:** Built cleanly in Luau with `TweenService` animations, grid cards, live coin counter, and status notifications (`B` key or HUD button to toggle).

---

## Roblox Studio Hierarchy

Place each script in the following Roblox Studio services:

```text
ReplicatedStorage
└── Modules
    └── ShopConfig          (ModuleScript) -> src/ReplicatedStorage/Modules/ShopConfig.luau

ServerScriptService
├── Modules
│   └── DataManager         (ModuleScript) -> src/ServerScriptService/Modules/DataManager.luau
└── ShopServer              (Script)       -> src/ServerScriptService/ShopServer.server.luau

StarterPlayer
└── StarterPlayerScripts
    └── ShopClient          (LocalScript)  -> src/StarterPlayer/StarterPlayerScripts/ShopClient.client.luau
```

> **Note:** Enable **Allow HTTP Requests** / **Enable Studio Access to API Services** in `Game Settings > Security` to test DataStore saving inside Roblox Studio.

---

## Links
- **Playable Roblox Test Place:** *(Add your Roblox game link here)*
- **Video Showcase:** *(Add your unlisted YouTube link here)*
