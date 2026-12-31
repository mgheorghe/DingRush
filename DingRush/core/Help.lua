local _, DR = ...
local format, tostring = string.format, tostring
-- /dr and /dr help: one line per area; /dr help <area>: its commands; /dr help <command>: one line. A new command
-- needs an area in DR.COMMAND_AREA (a test fails without one).
DR.HELP_AREAS = {
  { "route", "Route" }, { "maps", "Maps" }, { "dungeons", "Dungeons" }, { "gear", "Gear" }, { "professions", "Professions" },
  { "bags", "Bags and alts" }, { "window", "Window and alerts" }, { "data", "Data" },
}
local function area(key, words) for w in words:gmatch("%S+") do DR.COMMAND_AREA[w] = key end end
DR.COMMAND_AREA = {}
area("route", "route next back skip goto only rep sync reroute rebuild replan alt plan plans pace why leave router pin ledger "
  .. "splits audit advice swap mountswap dawnswap overrides setup class duo auto focus cleanup survey")
area("maps", "map arrow radar")
area("dungeons", "dungeon role")
area("gear", "gear itemscan ahscan")
area("professions", "prof profession gather skin")
area("bags", "bank account sell market")
area("window", "window settings lock here live useitem")
area("data", "data journey export import upload uploadnote stream share report wrong status version help ask mark selftest perf debug k")

local function helpLine(name)
  local h = DR.COMMAND_HELP[name]
  return "/dr " .. name .. (h and (" " .. h) or "")
end
local function isCommand(w) for _, n in ipairs(DR.CommandNames()) do if n == w then return true end end end
local function areaOf(w) for _, a in ipairs(DR.HELP_AREAS) do if a[1] == w then return a end end end

function DR.PrintHelp(only)
  local w = only and only ~= "" and only or nil
  local a = w and areaOf(w)
  if w and isCommand(w) then DR.Print(helpLine(w)) end
  local names = DR.CommandNames()
  if a then -- (an area word that is also a command, as gear: its own line above, then the area's others)
    DR.Print(a[2] .. (w and isCommand(w) and ", the area's other commands" or "") .. " (/dr <command>):")
    for _, n in ipairs(names) do if DR.COMMAND_AREA[n] == a[1] and n ~= w then DR.Print("  " .. helpLine(n)) end end
    return
  end
  if w and isCommand(w) then return end
  DR.Print("v" .. tostring(DR.version) .. " commands (/dr <command>):") -- DR.Print puts "DingRush" in front
  for _, ar in ipairs(DR.HELP_AREAS) do
    local words = {}
    for _, n in ipairs(names) do if DR.COMMAND_AREA[n] == ar[1] then words[#words + 1] = n end end
    DR.Print(format("  %s (/dr help %s): %s", ar[2], ar[1], table.concat(words, " ")))
  end
  DR.Print("/dr help <area> or /dr help <command> says more.")
end
DR.commands.help = function(rest) DR.PrintHelp((tostring(rest or ""):lower():match("^%S+"))) end
-- A command word that is not one: the closest ones, else all of them.
function DR.UnknownCommand(word)
  DR.Print(format("Unknown command '%s'.", tostring(word)))
  local w, close = tostring(word):lower(), {}
  local function dist(a, b)
    local prev = {}
    for j = 0, #b do prev[j] = j end
    for i = 1, #a do
      local cur = { [0] = i }
      for j = 1, #b do
        cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a:byte(i) == b:byte(j) and 0 or 1))
      end
      prev = cur
    end
    return prev[#b]
  end
  for _, n in ipairs(DR.CommandNames()) do
    if n:find(w, 1, true) or w:find(n, 1, true) or dist(w, n) <= 2 then close[#close + 1] = n end
  end
  if #close > 0 then
    for _, n in ipairs(close) do DR.Print("  " .. helpLine(n)) end
    DR.Print("/dr help lists all the commands.")
  else
    DR.PrintHelp()
  end
end
