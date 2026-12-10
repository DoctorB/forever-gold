-- Package and source rules: TOC completeness, forbidden calls, no spending
-- path, no accidental globals (bytecode listing from luac), versions agree.
local entries, fields = T.TocEntries()

local function listLua()
  local files = {}
  local windows = package.config:sub(1, 1) == "\\"
  local command = windows and ('dir /s /b "' .. T.ADDON_DIR:gsub("/", "\\") .. '\\*.lua" 2>nul')
    or ('find "' .. T.ADDON_DIR .. '" -name "*.lua" -type f')
  local pipe = io.popen(command)
  for line in pipe:lines() do
    local relative = line:gsub("\\", "/"):match("ForeverGold/(.+)$")
    if relative then files[#files + 1] = relative end
  end
  pipe:close()
  table.sort(files)
  return files
end

local tocSet = {}
for _, entry in ipairs(entries) do tocSet[(entry:gsub("\\", "/"))] = true end

T.Case("TOC metadata", function()
  T.Eq(fields.Interface, "16001")
  T.Eq(fields.Title, "Forever Gold")
  T.Eq(fields.IconTexture, "Interface\\AddOns\\ForeverGold\\Media\\ForeverGold")
  T.Eq(fields.SavedVariables, "ForeverGoldDB")
  T.Ok(fields["Notes-itIT"] ~= nil)
  T.Eq(entries[1], "Bootstrap.lua")
  T.Eq(entries[#entries], "Core\\Init.lua")
end)

T.Case("the TOC icon is a 64x64 32-bit TGA with top-left origin", function()
  local data = T.ReadFile(T.ADDON_DIR .. "/Media/ForeverGold.tga")
  T.Eq(#data, 18 + 64 * 64 * 4 + 26)
  T.Eq(data:byte(3), 2, "uncompressed true-colour")
  T.Eq(data:byte(13) + data:byte(14) * 256, 64)
  T.Eq(data:byte(15) + data:byte(16) * 256, 64)
  T.Eq(data:byte(17), 32)
  T.Eq(data:byte(18), 0x28, "8 alpha bits, top-left origin")
  T.Eq(data:sub(-18), "TRUEVISION-XFILE.\0")
end)

T.Case("every Lua file is listed in the TOC exactly once, and exists with that case", function()
  local files = listLua()
  T.Ok(#files > 10, "found files")
  local onDisk = {}
  for _, file in ipairs(files) do
    onDisk[file] = true
    T.Ok(tocSet[file], "not in TOC: " .. file)
  end
  local seen = {}
  for _, entry in ipairs(entries) do
    local path = entry:gsub("\\", "/")
    T.NotOk(seen[path], "duplicate " .. path)
    seen[path] = true
    T.Ok(onDisk[path], "TOC entry missing or case differs: " .. path)
  end
end)

local sources = {}
for _, entry in ipairs(entries) do
  local path = entry:gsub("\\", "/")
  sources[path] = T.ReadFile(T.ADDON_DIR .. "/" .. path)
end

-- Comments are stripped so documentation may name what code must not do.
local function code(source)
  return (source:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", ""))
end

T.Case("no dynamic code, system libraries or file access", function()
  local forbidden = { "loadstring", "RunScript", "require%s*%(", "dofile", "loadfile", "setfenv", "getfenv",
    "[^%w_]io%.", "[^%w_]os%.", "[^%w_]debug%." }
  for path, source in pairs(sources) do
    local body = code(source)
    for _, pattern in ipairs(forbidden) do
      T.NotOk(body:find(pattern), path .. " uses " .. pattern)
    end
  end
end)

-- Assisted buying may use exactly these, and only in Compat/Purchase.lua.
local PURCHASE_NAMES = { StartCommoditiesPurchase = true, ConfirmCommoditiesPurchase = true, CancelCommoditiesPurchase = true,
  PlaceBid = true }

local POST_NAMES = { PostItem = true, PostCommodity = true }

T.Case("spending calls live only in Compat/Purchase.lua, posting only in Compat/Post.lua, cancelling nowhere", function()
  local names = { "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "PostItem", "PostCommodity",
    "ConfirmPostItem", "ConfirmPostCommodity", "CancelAuction", "CancelSell", "CancelCommoditiesPurchase",
    "UseContainerItem", "PickupContainerItem" }
  for path, source in pairs(sources) do
    local body = code(source)
    for _, name in ipairs(names) do
      for position in body:gmatch("()" .. name) do
        -- Allowed only as a row of the diagnostics presence table.
        local lineStart = body:sub(1, position):match(".*()\n") or 1
        local line = body:sub(lineStart, (body:find("\n", position, true) or #body + 1) - 1)
        local presenceRow = path == "Compat/ClientAdapter.lua"
          and line:match('^%s*{ "[%w_.]+", "C_AuctionHouse", "[%w_]+" },%s*$') ~= nil
        local purchaseAdapter = path == "Compat/Purchase.lua" and PURCHASE_NAMES[name]
        local postAdapter = path == "Compat/Post.lua" and POST_NAMES[name]
        T.Ok(presenceRow or purchaseAdapter or postAdapter, path .. " mentions " .. name .. " outside the allowed places")
      end
    end
  end
end)

T.Case("no crafting, learning, profession-window or merchant buy/sell calls anywhere", function()
  local names = { "CraftRecipe", "CraftEnchant", "CraftSalvage", "RecraftRecipe", "DoTradeSkill", "DoCraft",
    "OpenTradeSkill", "CloseTradeSkill", "OpenRecipe", "SetRecipeTracked", "ConfirmProfessionRespec",
    "AbandonSkill", "CastSpell", "SetShowLearned", "SetShowUnlearned", "SetSourceTypeFilter",
    "BuyMerchantItem", "BuybackItem", "RepairAllItems", "PickupMerchantItem", "SellAllJunkItems", "CloseMerchant",
    "BuyTrainerService", "CloseTrainer" }
  for path, source in pairs(sources) do
    local body = code(source)
    for _, name in ipairs(names) do
      T.NotOk(body:find("[^%w_]" .. name .. "[^%w_]"), path .. " mentions " .. name)
    end
  end
end)

-- Globals read by the addon: Lua base library plus client symbols. Client
-- APIs are otherwise reached through the adapter's env table.
local ALLOWED_GETS = {
  _G = true, pairs = true, ipairs = true, type = true, tostring = true, tonumber = true, select = true,
  setmetatable = true, pcall = true, error = true, next = true, rawget = true, print = true, unpack = true,
  string = true, table = true, math = true,
  CreateFrame = true, UIParent = true, UISpecialFrames = true, DEFAULT_CHAT_FRAME = true, GetLocale = true,
  GameTooltip = true,
}

T.Case("bytecode lint: no global writes, only allowed global reads", function()
  local luac = os.getenv("LUAC") or "luac5.1"
  for _, entry in ipairs(entries) do
    local path = entry:gsub("\\", "/")
    local pipe = io.popen(luac .. ' -l -p "' .. T.ADDON_DIR .. "/" .. path .. '" 2>&1')
    local listing = pipe:read("*a")
    pipe:close()
    T.Ok(listing:find("GETGLOBAL", 1, true) or listing:find("main <", 1, true), "luac output for " .. path .. ": " .. listing:sub(1, 200))
    for name in listing:gmatch("SETGLOBAL[^;]*;%s*([%w_]+)") do
      T.Ok(false, path .. " writes global " .. name)
    end
    for name in listing:gmatch("GETGLOBAL[^;]*;%s*([%w_]+)") do
      T.Ok(ALLOWED_GETS[name], path .. " reads global " .. name)
    end
  end
end)

T.Case("versions agree: TOC, runtime, changelog", function()
  local ns = T.LoadAddon()
  T.Eq(ns.VERSION, fields.Version)
  local changelog = T.ReadFile(T.ROOT .. "/CHANGELOG.md")
  -- Keep a Changelog: an [Unreleased] section may sit above the latest version.
  local top
  for heading in changelog:gmatch("\n## %[?([%w%.%-]+)%]?") do
    if heading ~= "Unreleased" then
      top = heading
      break
    end
  end
  T.Eq(top, fields.Version)
end)

T.Case("verified flags match docs/API-AUDIT.md", function()
  local ns = T.LoadAddon()
  local audit = T.ReadFile(T.ROOT .. "/docs/API-AUDIT.md")
  local marker = audit:match("<!%-%- verified: (.-) %-%->")
  T.Ok(marker, "marker present")
  local documented = {}
  for flag, value in marker:gmatch("([%w_]+)=(%a+)") do documented[flag] = value == "true" end
  for flag, value in pairs(ns.Core.Capabilities.VERIFIED) do
    T.Eq(documented[flag], value, "flag " .. flag)
  end
  for flag in pairs(documented) do T.Ok(ns.Core.Capabilities.VERIFIED[flag] ~= nil, "unknown flag " .. flag) end
end)

T.Case("the spending step is reached only from a button click", function()
  for path, source in pairs(sources) do
    local body = code(source)
    if path ~= "Compat/Purchase.lua" and path ~= "Services/Purchases.lua" then
      T.NotOk(body:find("ConfirmCommodity", 1, true), path .. " reaches ConfirmCommodity")
      T.NotOk(body:find(":Buyout(", 1, true), path .. " reaches Buyout")
    end
    for line in (body .. "\n"):gmatch("([^\n]*)\n") do
      if line:find("purchases:Confirm(", 1, true) then
        if path == "UI/Home.lua" then
          -- Inside an action's run, which only the row button calls (below).
          T.Ok(line:match("^%s*app%.purchases:Confirm%(%)%s*$"), "Home: " .. line)
        elseif path == "UI/Recipe.lua" then
          -- The recipe page's buy button (materials of a recipe, D73).
          T.Ok(line:find("W.FlatButton(", 1, true), "Recipe: Confirm only inside a button OnClick: " .. line)
        else
          T.Eq(path, "UI/PurchasePanel.lua", "Confirm called outside the purchase panel")
          T.Ok(line:find("W.Button(", 1, true), "Confirm only inside a button OnClick: " .. line)
        end
      end
    end
  end
  -- "To do" screen: an action's run is called only by its row button.
  local home = code(sources["UI/Home.lua"])
  local runs = 0
  for _ in home:gmatch("%.run%(") do runs = runs + 1 end
  T.Eq(runs, 1, "one call of run")
  T.Ok(home:find('W.Button(row, "", 130, function() if row.action then row.action.run()', 1, true), "run only from the row button")
  local scanner = code(sources["Services/Scanner.lua"])
  T.NotOk(scanner:find("purchase", 1, true), "scanner never touches purchases")
end)

T.Case("every window, button, check box and text box is drawn flat (no other Blizzard template)", function()
  for path, source in pairs(sources) do
    if path:match("^UI/") then
      -- One exception: the flat buttons sit on UIPanelButtonTemplate (its
      -- textures hidden), the button kind the game accepted purchases from.
      local body = code(source):gsub('W%.BUTTON_TEMPLATE = "UIPanelButtonTemplate"', "")
      T.NotOk(body:find("Template\"", 1, true), path .. " creates a frame from a template")
    end
  end
end)

T.Case("transaction controller has no path to a client call", function()
  local body = code(sources["Services/Transactions.lua"])
  T.NotOk(body:find("client", 1, true), "no adapter access")
  T.NotOk(body:find("C_AuctionHouse", 1, true))
end)

T.Case("auctions are created only from the Sell button's click", function()
  for path, source in pairs(sources) do
    local body = code(source)
    for position in body:gmatch("()PostNext%s*%(") do
      local allowed = path == "Services/Selling.lua" or (path == "UI/Panels.lua" and body:find("function Sell.Click", 1, true))
        or path == "UI/Home.lua"
      T.Ok(allowed, path .. " calls PostNext")
    end
    for _, name in ipairs({ "post:Commodity", "post:Item" }) do
      if body:find(name, 1, true) then T.Eq(path, "Services/Selling.lua", path .. " calls " .. name) end
    end
  end
  local panels = code(sources["UI/Panels.lua"])
  local calls = 0
  for _ in panels:gmatch("PostNext%s*%(") do calls = calls + 1 end
  T.Eq(calls, 1, "one call, in Sell.Click (the button's OnClick)")
  -- Actions screen and main page: one call, in Home.SellRun, the run of a sell
  -- action (a row button's OnClick).
  local home = code(sources["UI/Home.lua"])
  calls = 0
  for _ in home:gmatch("PostNext%s*%(") do calls = calls + 1 end
  T.Eq(calls, 1)
  T.Ok(home:find("function Home.SellRun%(selling, lot%)%s*return function%(%)%s*local ok, reason = selling:PostNext"),
    "only inside an action's run (button click)")
end)
