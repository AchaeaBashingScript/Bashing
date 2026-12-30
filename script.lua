local debugEnabled = false
local send = send
local directTargetAccess = {}
local ownAfflictions = {}
local afflictions = {
  weakness = {
    colour = "pale_green",
    timer = 7
  },
  sensitivity = {
    colour = "orange_red",
    timer = 8
  },
  recklessness = {
    colour = "yellow",
    timer = 15
  },
  aeon = {
    colour = "purple",
    timer = 6
  },
  fear = {
    colour = "orange",
    timer = 8
  },
  clumsiness = {
    colour = "forest_green",
    timer = 7
  },
  inhibit = {
    colour = "light_coral",
    timer = 9
  },
  charm = {
    colour = "magenta",
    timer = 7
  },
  stun = {
    colour = "black:yellow",
    timer = 4
  },
  amnesia = {
    colour = "LightGrey",
    timer = 5
  },
}

local nonBattlerageAttainmentSkills = {
  "Prevail",
  "Portals",
  "Battlerage",
  "Market",
  "Battle",
  "Limitedportals",
  "Independence",
  "Embrace",
  "Tradeskills",
  "Theft",
  "Craftsmanship",
  "Multiclass",
  "Sustenance",
  "Dragonhood",
  "Polymath",
}
local sessionGains = { }
local tripGains = { gold = 0, experience = 0 }

local requestSkillDetails = {}
local battlerageSkills = {}
local rage = 0

local race = ""
local class = ""
local lastGoldChange
local lastGold
local lastXp

local roomTargetStore = {}
local denizenCache = {}

local waitingForManualTargetTimer
local waitingForManualTarget = false
local EXPECTED_BATTLERAGE_COUNT = 7
local BALANCE_ATTACK_RESET_DELAYS = { 0, 0.1, 0.2, 0.5 }

---@diagnostic disable-next-line: lowercase-global
keneanung = keneanung or {}
if keneanung.bashing and keneanung.bashing.shieldFadeTrigger then
  killTrigger(keneanung.bashing.shieldFadeTrigger)
end
keneanung.bashing = {}
keneanung.bashing.availableTargets = {}
keneanung.bashing.configuration = {}
keneanung.bashing.configuration.priorities = {}
keneanung.bashing.targetList = {}
keneanung.bashing.systems = {}
keneanung.bashing.attacksystem = {}
keneanung.bashing.fleeStrategies = {
  default = function()
    return keneanung.bashing.fleeDirection
  end,
}
keneanung.bashing.battlerage = {}
keneanung.bashing.room = {}
keneanung.bashing.trackih = false

keneanung.bashing.attacking = 0
keneanung.bashing.damage = 0
keneanung.bashing.attacks = 0
keneanung.bashing.healing = 0
keneanung.bashing.lastHealth = 0
keneanung.bashing.usedRageAttack = false
keneanung.bashing.usedBalanceAttack = false
keneanung.bashing.balanceAttackRetryAttempt = 0
keneanung.bashing.balanceAttackResetTimer = nil
keneanung.bashing.balanceAttackRetryTimer = nil
keneanung.bashing.attackCommandTimes = {}

keneanung.bashing.configuration.enabled = false
keneanung.bashing.configuration.warning = 500
keneanung.bashing.configuration.fleeing = 300
keneanung.bashing.configuration.autoflee = true
keneanung.bashing.configuration.fleeStrategy = "default"
keneanung.bashing.configuration.system = "auto"
keneanung.bashing.configuration.filesToLoad = {}
keneanung.bashing.configuration.targetLoyals = false
keneanung.bashing.configuration.lifetimeGains = { gold = 0, experience = 0 }
keneanung.bashing.configuration.manualTargetting = false
keneanung.bashing.configuration.waitForManualTarget = 2

local debugMessage = function(message, content)
  if not debugEnabled then return end
  echo(string.format("[%s]: %s", (debug.getinfo(2).name or "unknown"), message))
  if content then
    display(content)
  end
end

local normalizeAreaName = function(area)
  if area == "" then
    return "Mnemosyne"
  end

  return area
end

local cancelBalanceAttackReset
local cancelBalanceAttackRetry
local markBalanceAttackUsed
local noteBalanceAttackRetry
local getAttackCommand
local recordAttackCommand

cancelBalanceAttackRetry = function()
  if keneanung.bashing.balanceAttackRetryTimer then
    killTimer(keneanung.bashing.balanceAttackRetryTimer)
    keneanung.bashing.balanceAttackRetryTimer = nil
  end
end

cancelBalanceAttackReset = function()
  if keneanung.bashing.balanceAttackResetTimer then
    killTimer(keneanung.bashing.balanceAttackResetTimer)
    keneanung.bashing.balanceAttackResetTimer = nil
  end
  cancelBalanceAttackRetry()
  keneanung.bashing.usedBalanceAttack = false
  keneanung.bashing.balanceAttackRetryAttempt = 0
end

markBalanceAttackUsed = function()
  local delayIndex = math.min(keneanung.bashing.balanceAttackRetryAttempt + 1, #BALANCE_ATTACK_RESET_DELAYS)
  local delay = BALANCE_ATTACK_RESET_DELAYS[delayIndex]

  if keneanung.bashing.balanceAttackResetTimer then
    killTimer(keneanung.bashing.balanceAttackResetTimer)
  end

  keneanung.bashing.usedBalanceAttack = true
  keneanung.bashing.balanceAttackResetTimer = tempTimer(delay, function()
    keneanung.bashing.balanceAttackResetTimer = nil
    keneanung.bashing.usedBalanceAttack = false
    keneanung.bashing.balanceAttackRetryAttempt = 0
  end)
end

noteBalanceAttackRetry = function()
  if not keneanung.bashing.usedBalanceAttack then
    return false
  end

  keneanung.bashing.balanceAttackRetryAttempt = math.min(
    keneanung.bashing.balanceAttackRetryAttempt + 1,
    #BALANCE_ATTACK_RESET_DELAYS - 1
  )
  markBalanceAttackUsed()
  return true
end

local scheduleBalanceAttackRetry = function(callback)
  if not callback then
    return false
  end

  local delayIndex = math.min(keneanung.bashing.balanceAttackRetryAttempt + 1, #BALANCE_ATTACK_RESET_DELAYS)
  local delay = BALANCE_ATTACK_RESET_DELAYS[delayIndex]

  cancelBalanceAttackRetry()
  keneanung.bashing.balanceAttackRetryTimer = tempTimer(delay, function()
    keneanung.bashing.balanceAttackRetryTimer = nil

    if keneanung.bashing.attacking == 0 or not keneanung.bashing.configuration.enabled then
      return
    end

    callback()
  end)

  return true
end

local function nowSeconds()
  if getEpoch then
    return getEpoch()
  end

  return os.clock()
end

recordAttackCommand = function()
  local now = nowSeconds()
  local recentAttacks = {}

  for _, attackTime in ipairs(keneanung.bashing.attackCommandTimes or {}) do
    if now - attackTime < 1 then
      recentAttacks[#recentAttacks + 1] = attackTime
    end
  end

  recentAttacks[#recentAttacks + 1] = now
  keneanung.bashing.attackCommandTimes = recentAttacks

  if #recentAttacks >= 3 then
    debugMessage("attack runaway detected", recentAttacks)
    keneanung.bashing.attackCommandTimes = {}
    sendGMCP("Char.Items.Room")
    return true
  end

  return false
end
keneanung.bashing.recordAttackCommand = recordAttackCommand

local globalPriorityArea = "*"

local function getTargetPrio(name, area)
  if not area then
    area = gmcp.Room.Info.area
  end
  local priorities = keneanung.bashing.configuration.priorities
  local global = priorities[globalPriorityArea] or {}
  local globalPrio = table.index_of(global, name)
  if globalPrio then
    return globalPrio
  end

  local localPrio = table.index_of(priorities[normalizeAreaName(area)] or {}, name)
  if localPrio then
    return #global + localPrio
  end
end

local function isAttackableRoomItem(item)
  if not item or not item.id or not item.name then
    return false
  end

  if item.attrib ~= nil and (not item.attrib:find("m") or item.attrib:find("d")) then
    return false
  end

  return true
end

local function isFallbackCandidate(item)
  return isAttackableRoomItem(item) and item.attrib ~= nil
    and (keneanung.bashing.configuration.targetLoyals or not item.attrib:find("x"))
end

local kecho = function(what, command, popup)

  what = "\n<green>keneanung<reset>: " .. what
  if command then
    cechoLink(what, command, popup or "", true)
  else
    cecho(what)
  end

end

local knownBattlerageSkillList = function()
  if #requestSkillDetails == 0 then
    local names = {}
    for i, skill in ipairs(battlerageSkills) do
      names[#names+1] = skill.name
    end
    return table.concat(names, " ")
  end

  return("processing... try doing some things!")
end

keneanung.bashing.configuration.requestBattlerageSkills = function()
  kecho("Requesting battlerage skills...\n")
  sendGMCP([[Char.Skills.Get {"group":"attainment"}]])
  send(" ")
end

local sortDepthswalkerBattlerage = function()

  debugMessage("sorting brage for walkers", {battlerageSkills = battlerageSkills})

  if class ~= "Depthswalker" or #battlerageSkills ~= EXPECTED_BATTLERAGE_COUNT then return end
  battlerageSkills[2], battlerageSkills[3], battlerageSkills[4] = battlerageSkills["curse"], battlerageSkills["nakail"], battlerageSkills["lash"]

  battlerageSkills["curse"].affliction = "aeon"
  battlerageSkills["boinad"].affliction = "charm"

  battlerageSkills["erasure"].affsUsed = {
    "amnesia",
    "weakness"
  }

  debugMessage("sorted brage for walkers", {battlerageSkills = battlerageSkills})
end

local sortPariahBattlerage = function()

  debugMessage("sorting brage for pariah", {battlerageSkills = battlerageSkills})

  if class ~= "Pariah" or #battlerageSkills ~= EXPECTED_BATTLERAGE_COUNT then return end
  battlerageSkills[2], battlerageSkills[3], battlerageSkills[4] = battlerageSkills["symphony"], battlerageSkills["scour"], battlerageSkills["feast"]

  battlerageSkills["symphony"].affliction = "fear"
  battlerageSkills["wail"].affliction = "clumsiness"

  battlerageSkills["spider"].affsUsed = {
    "inhibit",
    "sensitivity"
  }

  battlerageSkills["scour"].command = "ACCURSED SCOUR %s"
  battlerageSkills["scour"].rage = 17

  debugMessage("sorted brage for pariah", {battlerageSkills = battlerageSkills})
end

local sortPsionBattlerage = function()

  debugMessage("sorting brage for psion", {battlerageSkills = battlerageSkills})

  if class ~= "Psion" or #battlerageSkills ~= EXPECTED_BATTLERAGE_COUNT then return end
  battlerageSkills[2], battlerageSkills[3], battlerageSkills[4] = battlerageSkills["regrowth"], battlerageSkills["pulverise"], battlerageSkills["devastate"]

  battlerageSkills["terror"].affliction = "fear"


  debugMessage("sorted brage for psion", {battlerageSkills = battlerageSkills})
end

local sortUnnamableBattlerage = function()

  debugMessage("sorting brage for unnamable", {battlerageSkills = battlerageSkills})

  if class ~= "Unnamable" or #battlerageSkills ~= EXPECTED_BATTLERAGE_COUNT then return end
  battlerageSkills[2], battlerageSkills[3], battlerageSkills[4] = battlerageSkills["dread"], battlerageSkills["sunder"], battlerageSkills["destroy"]

  battlerageSkills["dread"].affliction = "fear"
  battlerageSkills["entropy"].affliction = "aeon"

  battlerageSkills["onslaught"].affsUsed = {
    "stun",
    "sensitivity"
  }

  debugMessage("sorted brage for unnamable", {battlerageSkills = battlerageSkills})
end

local sortProvokeBattlerage = function()
  if battlerageSkills[1] and battlerageSkills[1].name:lower() == "provoke" then
    local provoke = table.remove(battlerageSkills, 1)
    table.insert(battlerageSkills, provoke)
    debugMessage("Moved provoke to end of battlerageSkills", battlerageSkills)
  end
end

local function normalizeAttackCommand(command)
  if not command or command == "" or command == "none" then return false end
  -- Achaea uses the server target when omitted. Preserve explicit placeholders
  -- for commands which require the target between other arguments.
  return command
end

local function getConfiguredAttackCommand(commandName)
  return normalizeAttackCommand(keneanung.bashing.configuration[class][commandName])
end

local function formatAttackCommand(command)
  if not command then return false end
  if keneanung.bashing.attacking > 0 then
    return command:gsub("&tar", keneanung.bashing.targetList[keneanung.bashing.attacking].id)
  end

  return command
end

local function getAttackStrategyName()
  return keneanung.bashing.configuration[class].attackStrat or "command"
end

local function normalizeOwnAffliction(affliction)
  if type(affliction) == "table" then
    affliction = affliction.name
  end

  if not affliction then
    return nil
  end

  return tostring(affliction):lower()
end

local function getOwnAfflictionFromPayload(payload)
  if type(payload) ~= "table" then
    return normalizeOwnAffliction(payload)
  end

  return normalizeOwnAffliction(payload.affliction or payload.name or payload.id or payload[1])
end

local function setOwnAffliction(affliction, active)
  affliction = normalizeOwnAffliction(affliction)
  if not affliction or affliction == "" then
    return false
  end

  local changed = active and not ownAfflictions[affliction] or not active and ownAfflictions[affliction] ~= nil
  if not changed then
    return false
  end

  ownAfflictions[affliction] = active and true or nil
  return true
end

local function updateOwnAfflictionsFromPayload(payload, active)
  if type(payload) ~= "table" or payload.name then
    return setOwnAffliction(getOwnAfflictionFromPayload(payload), active)
  end

  local changed = false
  for _, affliction in pairs(payload) do
    changed = setOwnAffliction(affliction, active) or changed
  end

  return changed
end

local function replaceOwnAfflictions(afflictionList)
  local previousAfflictions = ownAfflictions
  local nextAfflictions = {}

  for key, affliction in pairs(afflictionList or {}) do

    affliction = normalizeOwnAffliction(affliction)
    if affliction and affliction ~= "" then
      nextAfflictions[affliction] = true
    end
  end

  ownAfflictions = nextAfflictions
  for affliction, _ in pairs(previousAfflictions) do
    if not nextAfflictions[affliction] then
      return true
    end
  end
  for affliction, _ in pairs(nextAfflictions) do
    if not previousAfflictions[affliction] then
      return true
    end
  end

  return false
end

local function getAliasCommand(commandName)
  if not keneanung.bashing.targetList[keneanung.bashing.attacking] then
    return "echo Bashing idle"
  end
  if
    commandName == "attackcommand" and
    getAttackStrategyName() ~= "command" and
    keneanung.bashing.attacking > 0 and
    keneanung.bashing.targetList[keneanung.bashing.attacking]
  then
    return getAttackCommand(commandName) or "echo Bashing idle"
  end

  return getConfiguredAttackCommand(commandName) or "echo Bashing shield breaker disabled"
end

local function refreshAttackAliases()
  keneanung.bashing.setAlias("attackcommand")
  keneanung.bashing.setAlias("razecommand")
end

-- Queue adapters may use the same server aliases; strategy resolution is not
-- restricted to the built-in none queue.
keneanung.bashing.refreshAttackAliases = function()
  refreshAttackAliases()
  return true
end
keneanung.bashing.supportsDynamicAliases = true

-- One shield-state transition path for text triggers, adapters and target changes.
-- The second return value indicates whether the observation belongs to our target.
keneanung.bashing.setShield = function(present, denizen)
  local bashing = keneanung.bashing
  local target = bashing.targetList[bashing.attacking]
  if denizen ~= nil then
    local name = tostring(denizen):gsub("^%s+", ""):gsub("%s+$", ""):lower()
    if not target or (name ~= tostring(target.id):lower() and name ~= tostring(target.name):lower()) then
      return false, false
    end
  end
  present = not not present
  local changed = (not not bashing.shield) ~= present
  bashing.shield = present
  if target then target.shield = present end
  if changed then
    -- Refresh synchronously: do not wait for a later vitals packet or timer.
    bashing.refreshAttackAliases()
    raiseEvent("keneanung.bashing.shield.changed", target and target.id or "", present)
  end
  return changed, true
end

local function migrateAttackStrategyConfig(classConfig)
  if not classConfig then
    return
  end

  if classConfig.attackStrat == nil then
    classConfig.attackStrat = "command"
  end

  classConfig.attackStrategies = classConfig.attackStrategies or {}

  if classConfig.attackcommand and classConfig.attackcommand ~= "" then
    classConfig.attackStrategies.command = classConfig.attackcommand
  elseif classConfig.attackStrategies.command then
    classConfig.attackcommand = classConfig.attackStrategies.command
  end
end

local function isClassConfiguration(configName, config)
  if type(config) ~= "table" then
    return false
  end

  local nonClassConfig = {
    attackStrategies = true,
    filesToLoad = true,
    lifetimeGains = true,
    priorities = true,
  }

  return not nonClassConfig[configName]
end

local function migrateMisplacedAttackStrategyConfig(classConfig)
  local priorities = keneanung.bashing.configuration.priorities
  if type(priorities) ~= "table" then
    return
  end

  if priorities.attackStrat == nil and priorities.attackStrategies == nil then
    return
  end

  if type(classConfig) ~= "table" then
    return
  end

  if priorities.attackStrat ~= nil and classConfig.attackStrat == nil then
    classConfig.attackStrat = priorities.attackStrat
  end

  if priorities.attackStrategies ~= nil and classConfig.attackStrategies == nil then
    classConfig.attackStrategies = priorities.attackStrategies
  end

  priorities.attackStrat = nil
  priorities.attackStrategies = nil
  raiseEvent("keneanung.bashing.settings.changed")
end

local requestAllSkillDetails = function()
  while #requestSkillDetails > 0 do
    sendGMCP(string.format([[Char.Skills.Get {"group": "attainment", "name": "%s"}]], requestSkillDetails[1]))
    table.remove(requestSkillDetails,1)
  end
  send(" ",false)
end

local migrateTo1Point8 = function()

  migrateMisplacedAttackStrategyConfig(keneanung.bashing.configuration[class])

  for configName, classConfig in pairs(keneanung.bashing.configuration) do
    if isClassConfiguration(configName, classConfig) then
      migrateAttackStrategyConfig(classConfig)
    end
  end
end

local startAttack = function()
  local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
        system.startAttack()
  gmod.enableModule("keneanung.bashing", "IRE.Display")
  sendGMCP([[Core.Supports.Add ["IRE.Display 3"] ]])   -- register the GMCP module independently from gmod.
end

local stopAttack = function()
  cancelBalanceAttackReset()
  local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
        system.stopAttack()
  gmod.disableModule("keneanung.bashing", "IRE.Display")
  sendGMCP([[Core.Supports.Remove ["IRE.Display"] ]])   -- unregister the GMCP module independently from gmod.
end

keneanung.bashing.systems.svo = {

  startAttack = function()
    svo.addbalanceful("do next attack", keneanung.bashing.nextAttack)
    svo.donext()
  end,

  stopAttack = function()
    svo.removebalanceful("do next attack")
  end,

  flee = function(command)
    raiseEvent("keneanung.bashing.fleeing")
    keneanung.bashing.systems.svo.stopAttack()
    svo.dofreefirst(command or keneanung.bashing.fleeDirection)
  end,

  warnFlee = function(avg)
    svo.boxDisplay("Better run or get ready to die!", "orange")
  end,

  notifyFlee = function(avg)
    svo.boxDisplay("Running as you have not enough health left.", "red")
  end,

  handleShield = function()
    keneanung.bashing.setShield(true)
  end,

  setup = function()
    send = function(command, echoback)
      debugMessage("send got called", {command = command, echoback = echoback })
      local useAlias = false
      if command == "keneanungki" then
        command = keneanung.bashing.configuration[class].attackcommand
        useAlias = true
      elseif command == "keneanungra" then
        command = keneanung.bashing.configuration[class].razecommand
        useAlias = true
      end
      if keneanung.bashing.attacking > 0 and useAlias then
        command = command:gsub("&tar", keneanung.bashing.targetList[keneanung.bashing.attacking].id)
      end

      local commands = command:split("/")
      for _, part in ipairs(commands) do
        svo.sendc(part, echoback)
      end
    end
  end,

  teardown = function()
    send = _G.send
  end,

  unpause = function()
    svo.donext()
  end

}

keneanung.bashing.systems.wundersys = {

  startAttack = function()
    if keneanung.bashing.attacking > 0 then
      enableTrigger(keneanung.bashing.systems.wundersys.queueTrigger)
      local command = getAttackCommand("attackcommand")
      if not command then
        return false
      end
      wsys.doradd(command)
    end
  end,

  stopAttack = function()
    disableTrigger(keneanung.bashing.systems.wundersys.queueTrigger)
    wsys.dorclear()
  end,

  flee = function(command)
    raiseEvent("keneanung.bashing.fleeing")
    keneanung.bashing.systems.wundersys.stopAttack()
    wsys.dofreeadd(command or keneanung.bashing.fleeDirection)
  end,

  warnFlee = function(avg)
    wsys.boxDisplay("Better run or get ready to die!", "orange")
  end,

  notifyFlee = function(avg)
    wsys.boxDisplay("Running as you have not enough health left.", "red")
  end,

  handleShield = function()
    if keneanung.bashing.configuration[class].autoraze then
      local command = getAttackCommand("razecommand")
      if command then
        wsys.dofirst(command, 1)
      end
    end
    keneanung.bashing.setShield(true)
  end,

  brokeShield = function()
    wsys.undo(true, 1)
  end,

  setup = function()
    keneanung.bashing.systems.wundersys.queueTrigger = tempTrigger("[System]: Running queued eb command: DOR",
      [[
      local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
      keneanung.bashing.recordAttackCommand()
      keneanung.bashing.attacks = keneanung.bashing.attacks + 1
      -- If GMCP HP is missing (e.g. blackout), add a "neutral" damage
      -- equal to the previous average so the average remains stable.
      if not (gmcp and gmcp.Char and gmcp.Char.Vitals and gmcp.Char.Vitals.hp) then
        local prevAttacks = math.max(keneanung.bashing.attacks - 1, 0)
        if prevAttacks > 0 then
          local prevAvg = keneanung.bashing.damage / prevAttacks
          keneanung.bashing.damage = keneanung.bashing.damage + prevAvg
        end
      end
      local avgDmg = keneanung.bashing.damage / keneanung.bashing.attacks
      local avgHeal = keneanung.bashing.healing / keneanung.bashing.attacks

      local estimatedDmg = avgDmg * 2 - avgHeal

      local fleeat = keneanung.bashing.calcFleeValue(keneanung.bashing.configuration.fleeing)

      local warnat = keneanung.bashing.calcFleeValue(keneanung.bashing.configuration.warning)

      local fled = keneanung.bashing.evaluateFlee(estimatedDmg, system)
      ]])
    disableTrigger(keneanung.bashing.systems.wundersys.queueTrigger)
    registerAnonymousEventHandler("do action run", "keneanung.bashing.systems.wundersys.doActionRun")
  end,

  teardown = function()
    if keneanung.bashing.systems.wundersys.queueTrigger then
      killTrigger(keneanung.bashing.systems.wundersys.queueTrigger)
    end
  end,

  doActionRun = function(_, command)
    local razecommand = getAttackCommand("razecommand")
    if command == razecommand then
      keneanung.bashing.setShield(false)
    end
  end,

  pause = function()
    keneanung.bashing.systems.wundersys.stopAttack()
  end,

  unpause = function()
    keneanung.bashing.systems.wundersys.startAttack()
  end
}

keneanung.bashing.systems.none = {

  firstAttack = false,

  startAttack = function()
    timeframe("keneanung.bashing.systems.none.firstAttack", {0, true}, {1, false})
    keneanung.bashing.systems.none.doAttack()
  end,

  doAttack = function()
    if keneanung.bashing.attacking > 0 then

      if keneanung.bashing.usedBalanceAttack and not keneanung.bashing.systems.none.firstAttack then
        recordAttackCommand()
        noteBalanceAttackRetry()
        scheduleBalanceAttackRetry(keneanung.bashing.systems.none.doAttack)
        return true
      end

      cancelBalanceAttackRetry()
      enableTrigger(keneanung.bashing.systems.none.queueTrigger)
      refreshAttackAliases()
      send("queue add freestand keneanungki", false)

      keneanung.bashing.balanceAttackRetryAttempt = 0
      markBalanceAttackUsed()
    end
  end,

  stopAttack = function()
    disableTrigger(keneanung.bashing.systems.none.queueTrigger)
    send("cq all")
  end,

  flee = function(command)
    raiseEvent("keneanung.bashing.fleeing")
    keneanung.bashing.systems.none.stopAttack()
    send("queue prepend freestand " .. (command or keneanung.bashing.fleeDirection))
  end,

  warnFlee = function(avg)
    echo("Better run or get ready to die!")
  end,

  notifyFlee = function(avg)
    echo("Running as you have not enough health left.")
  end,

  handleShield = function()
    keneanung.bashing.setShield(true)
    if keneanung.bashing.configuration[class].autoraze then
      refreshAttackAliases()
      send("queue prepend freestand keneanungra", false)
    end
  end,

  brokeShield = function()
    send("cq all")
    refreshAttackAliases()
    send("queue add freestand keneanungki", false)
  end,

  setup = function()
    keneanung.bashing.systems.none.queueTrigger = tempRegexTrigger("^\\[System\\]: Running queued freestand command: (KENEANUNGKI|KENEANUNGRA)$",
      [[
      local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
      if matches[2] == "KENEANUNGKI" then
        keneanung.bashing.recordAttackCommand()
      end
      keneanung.bashing.attacks = keneanung.bashing.attacks + 1
      -- Neutralize attack when HP is unavailable to avoid lowering the average
      if not (gmcp and gmcp.Char and gmcp.Char.Vitals and gmcp.Char.Vitals.hp) then
        local prevAttacks = math.max(keneanung.bashing.attacks - 1, 0)
        if prevAttacks > 0 then
          local prevAvg = keneanung.bashing.damage / prevAttacks
          keneanung.bashing.damage = keneanung.bashing.damage + prevAvg
        end
      end
      local avgDmg = keneanung.bashing.damage / keneanung.bashing.attacks
      local avgHeal = keneanung.bashing.healing / keneanung.bashing.attacks

      local estimatedDmg = avgDmg * 2 - avgHeal

      local fleeat = keneanung.bashing.calcFleeValue(keneanung.bashing.configuration.fleeing)

      local warnat = keneanung.bashing.calcFleeValue(keneanung.bashing.configuration.warning)
      local fled = keneanung.bashing.evaluateFlee(estimatedDmg, system)
      if not fled then
        if matches[2] == "KENEANUNGKI" then
          keneanung.bashing.systems.none.doAttack()
        else
          keneanung.bashing.setShield(false)
        end
      end
      ]])
    disableTrigger(keneanung.bashing.systems.none.queueTrigger)
  end,

  teardown = function()
    if keneanung.bashing.systems.none.queueTrigger then
      killTrigger(keneanung.bashing.systems.none.queueTrigger)
    end
  end,

  pause = function()
    disableTrigger(keneanung.bashing.systems.none.queueTrigger)
  end,

  unpause = function()
    keneanung.bashing.systems.none.startAttack()
  end

}

local function sendRageAttack(attack)
  debugMessage("sending rage attack", attack)
  send(attack:format(keneanung.bashing.targetList[keneanung.bashing.attacking].id), false)
  keneanung.bashing.usedRageAttack = true
  raiseEvent("keneanung.bashing.settings.changed")
  tempTimer(1, "keneanung.bashing.usedRageAttack = false")
end

local function rageRazeFunction()
  if keneanung.bashing.shield then
    if keneanung.bashing.configuration[class].autorageraze and keneanung.bashing.rageAvailable(3) then
      send(battlerageSkills[3].command:format(keneanung.bashing.targetList[keneanung.bashing.attacking].id), false)
      keneanung.bashing.setShield(false)
      local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
      if system.brokeShield then
        system.brokeShield()
      end
      return true
    else
      return false
    end
  end
end

keneanung.bashing.sendRageAttack = sendRageAttack
keneanung.bashing.rageRaze = rageRazeFunction

keneanung.bashing.battlerage.none = function(rage)
end

keneanung.bashing.battlerage.simple = function(rage)
  if keneanung.bashing.attacking == 0 then return end

  debugMessage("running 'simple' rage strategy",
    {
      rage = rage,
      shield = keneanung.bashing.shield,
      rageraze = keneanung.bashing.configuration[class].autorageraze,
      rageSkills = battlerageSkills
    }
  )

  if not rageRazeFunction() then
    if keneanung.bashing.rageAvailable(4) then
      sendRageAttack(battlerageSkills[4].command)
    elseif
      keneanung.bashing.rageAvailable(1) and
        ((not battlerageSkills[4].skillKnown) or
        rage >= (battlerageSkills[1].rage + battlerageSkills[4].rage))
    then
      sendRageAttack(battlerageSkills[1].command)
    end
  end
end

keneanung.bashing.battlerage.simplereverse = function(rage)
  if keneanung.bashing.attacking == 0 then return end

  debugMessage("running 'simplereverse' rage strategy",
    {
      rage = rage,
      shield = keneanung.bashing.shield,
      rageraze = keneanung.bashing.configuration[class].autorageraze,
      rageSkills = battlerageSkills
    }
  )

  if not rageRazeFunction() then
    if keneanung.bashing.rageAvailable(1) then
      sendRageAttack(battlerageSkills[1].command)
    elseif keneanung.bashing.rageAvailable(4) then
      sendRageAttack(battlerageSkills[4].command)
    end
  end
end

keneanung.bashing.attacksystem.none = function(commandName, target)
  return false
end

keneanung.bashing.attacksystem.command = function(commandName, target)
  return formatAttackCommand(getConfiguredAttackCommand(commandName))
end

getAttackCommand = function(commandName)
  local classConfig = keneanung.bashing.configuration[class]
  local strategyName = classConfig.attackStrat or "command"
  local strategy = keneanung.bashing.attacksystem[strategyName]

  if not strategy then
    kecho("<orange>Unknown attack strategy '" .. strategyName .. "'. Falling back to command.")
    classConfig.attackStrat = "command"
    keneanung.bashing.save()
    raiseEvent("keneanung.bashing.settings.changed")
    strategy = keneanung.bashing.attacksystem.command
  end

  return strategy(commandName, keneanung.bashing.targetList[keneanung.bashing.attacking])
end

local function performAttack(commandName)
  local command = getAttackCommand(commandName)
  if not command then
    return false
  end

  if commandName == "attackcommand" then
    recordAttackCommand()
  end
  send(command, false)
  return true
end

local aliases = {
  ["razecommand"]   = "keneanungra",
  ["attackcommand"] = "keneanungki",
}
local currentAliasCommands = {}

local getSystem = function(tbl, index)
  local systemName
  if index == "auto" then
    if svo then
      return keneanung.bashing.systems.svo
    elseif wsys and wsys.myVersion then
      return keneanung.bashing.systems.wundersys
    else
      return keneanung.bashing.systems.none
    end
  end
  kecho("<orange>Something went completely wrong: You are using an unknown system ('"..index.."'). Please use 'kconfig bashing system <name>' to correct this.")
  return nil
end

setmetatable(keneanung.bashing.systems, { __index = getSystem } )

keneanung.bashing.isPossibleTarget = function(targetName, area)
  return getTargetPrio(targetName, area) ~= nil
end

keneanung.bashing.isAreaTarget = function(targetName, area)
  local priorities = keneanung.bashing.configuration.priorities[normalizeAreaName(area)]
  return priorities ~= nil and table.contains(priorities, targetName)
end

local function sortRoomTargets(preserveActiveOrder)
  local b = keneanung.bashing
  local selected = b.targetList[b.attacking]
  local positions = {}
  for i, target in ipairs(b.targetList) do positions[target] = i end
  local fixedThrough = preserveActiveOrder and b.attacking or 0
  table.sort(b.targetList, function(left, right)
    -- Keep the active target and any preceding entries in place during priority edits.
    if positions[left] <= fixedThrough or positions[right] <= fixedThrough then
      return positions[left] < positions[right]
    end
    local lp = getTargetPrio(left.name) or math.huge
    local rp = getTargetPrio(right.name) or math.huge
    if lp == rp then return positions[left] < positions[right] end
    return lp < rp
  end)
  if selected then
    b.attacking = table.index_of(b.targetList, selected)
    b.refreshAttackAliases()
  end
end

local function refreshTargetsAfterPriorityEdit(area)
  local b = keneanung.bashing
  if b.configuration.manualTargetting or #b.room == 0 then return end
  if area ~= globalPriorityArea and area ~= normalizeAreaName(gmcp.Room.Info.area) then return end

  local before = b.idOnly(b.targetList)
  for i = #b.targetList, 1, -1 do
    local target = b.targetList[i]
    if not target.fallback and not getTargetPrio(target.name) then
      b.removeTarget(target)
    end
  end
  for _, item in ipairs(b.room) do b.addTarget(item) end
  sortRoomTargets(true)
  b.emitEventsIfChanged(before, b.idOnly(b.targetList))
end

keneanung.bashing.addPossibleTarget = function(targetName, area)

  local prios = keneanung.bashing.configuration.priorities
  area = normalizeAreaName(area or gmcp.Room.Info.area)

  if prios[area] == nil then
    prios[area] = {}
    kecho("Added the new area <red>" .. area .. "<reset> to the configuration.")
  end

  if not table.contains(prios[area], targetName) then

    table.insert(prios[area], targetName)
    kecho("Added the new possible target <red>" .. targetName .. "<reset> to the end of the priority list.")
    keneanung.bashing.configuration.priorities = prios
    raiseEvent("keneanung.bashing.settings.changed")
    keneanung.bashing.save()

    refreshTargetsAfterPriorityEdit(area)
  end
end

keneanung.bashing.addGlobalTarget = function(targetName)
  keneanung.bashing.addPossibleTarget(targetName, globalPriorityArea)
end

keneanung.bashing.showAreas = function()
  keneanung.bashing.showAreasFiltered(keneanung.bashing.configuration.priorities)
end

keneanung.bashing.showAreasFiltered = function(filtered)

  kecho("Which area would you like to configure:\n")
  for area, _ in pairs(filtered) do
    cechoLink("   (<orange>" .. area .. "<reset>)\n",[[keneanung.bashing.managePrios("]]..area..[[")]],"Show priority list for '" .. area .."",true)
  end
end

keneanung.bashing.managePrios = function(area)
  area = normalizeAreaName(area)

  local possibleMatches = {}
  local exactMatch
  for areaName, _ in pairs(keneanung.bashing.configuration.priorities) do
    if areaName:lower() == area:lower() then
      exactMatch = areaName
      break
    end
  end

  if exactMatch then
    possibleMatches[exactMatch] = true
  else
    for areaName, _ in pairs(keneanung.bashing.configuration.priorities) do
      if areaName:lower():find(area:lower(), 1, true) then
        possibleMatches[areaName] = true
      end
    end
  end

  if table.is_empty(possibleMatches) then
    kecho("No targets for <red>" .. area .. "<reset> found yet!\n")
    return
  elseif table.size(possibleMatches) == 1 then
    for areaName, _ in pairs(possibleMatches) do
      area = areaName
    end
  else
    keneanung.bashing.showAreasFiltered(possibleMatches)
    return
  end

  local prios = keneanung.bashing.configuration.priorities[area]

  kecho("Possible targets for <red>" .. area .. "<reset>:\n")
  for num, item in ipairs(prios) do
    echo("     ")
    cechoLink("<antique_white>(<light_blue>^^<antique_white>)", [[keneanung.bashing.shuffleUp("]]..area..[[", ]] .. num .. [[)]], "Shuffle " .. item .. " one step up.", true)
    echo(" ")
    cechoLink("<antique_white>(<red>vv<antique_white>)", [[keneanung.bashing.shuffleDown("]]..area..[[", ]] .. num .. [[)]], "Shuffle " .. item .. " one step down.", true)
    echo(" ")
    cechoLink("<antique_white>(<gold>DD<antique_white>)", [[keneanung.bashing.delete("]]..area..[[", ]] .. num .. [[)]], "Delete " .. item .. " from list.", true)
    resetFormat()
    echo(" " .. item .. "\n")
  end
end

keneanung.bashing.shuffleDown = function(area, num)
  area = normalizeAreaName(area)

  local prios = keneanung.bashing.configuration.priorities[area]

  if num < #prios then
    prios[num], prios[num+1] = prios[num+1], prios[num]
  end
  refreshTargetsAfterPriorityEdit(area)
  keneanung.bashing.save()

  keneanung.bashing.managePrios(area)

  raiseEvent("keneanung.bashing.settings.changed")
end

keneanung.bashing.shuffleUp = function(area, num)
  area = normalizeAreaName(area)

  local prios = keneanung.bashing.configuration.priorities[area]

  if num > 1 then
    prios[num], prios[num-1] = prios[num-1], prios[num]
  end
  refreshTargetsAfterPriorityEdit(area)
  keneanung.bashing.save()

  keneanung.bashing.managePrios(area)

  raiseEvent("keneanung.bashing.settings.changed")
end

keneanung.bashing.delete = function(area, num)
  area = normalizeAreaName(area)

  local prios = keneanung.bashing.configuration.priorities[area]

  table.remove(prios, num)

  refreshTargetsAfterPriorityEdit(area)
  keneanung.bashing.save()

  keneanung.bashing.managePrios(area)

  raiseEvent("keneanung.bashing.settings.changed")
end

keneanung.bashing.deleteByName = function(area, name)
  area = normalizeAreaName(area)

  local prios = keneanung.bashing.configuration.priorities[area]

  for num, prioName in ipairs(prios) do
    if name == prioName then
      keneanung.bashing.delete(area, num)
      return
    end
  end
end

keneanung.bashing.save = function()
  local _sep
  local mudletHomeDir = getMudletHomeDir()
  if string.char(mudletHomeDir:byte()) == "/" then
    _sep = "/"
  else
    _sep = "\\"
  end -- if
  local savePath = mudletHomeDir .. _sep .. "keneanung_bashing.lua"
  table.save(savePath, keneanung.bashing.configuration)

end -- func

keneanung.bashing.load = function()
  local _sep
  local mudletHomeDir = getMudletHomeDir()
  if string.char(mudletHomeDir:byte()) == "/" then
    _sep = "/"
  else
    _sep = "\\"
  end -- if
  local savePath = mudletHomeDir .. _sep .. "keneanung_bashing.lua"
  if (io.exists(savePath)) then
   table.load(savePath, keneanung.bashing.configuration)
  end -- if

end -- func

keneanung.bashing.migrateEmptyAreaPriorities = function()
  keneanung.bashing.configuration.priorities = keneanung.bashing.configuration.priorities or {}

  local priorities = keneanung.bashing.configuration.priorities
  local emptyAreaPriorities = priorities[""]
  if not emptyAreaPriorities then
    return false
  end

  local mnemosyne = normalizeAreaName("")
  priorities[mnemosyne] = priorities[mnemosyne] or {}

  for _, targetName in ipairs(emptyAreaPriorities) do
    if not table.contains(priorities[mnemosyne], targetName) then
      table.insert(priorities[mnemosyne], targetName)
    end
  end

  priorities[""] = nil
  keneanung.bashing.save()
  raiseEvent("keneanung.bashing.settings.changed")

  return true
end

keneanung.bashing.getFleeStrategy = function()
  local bashing = keneanung.bashing
  local name = bashing.configuration.fleeStrategy
  if type(bashing.fleeStrategies[name]) == "function" then return name end
  return "default"
end

keneanung.bashing.showConfig = function()
  kecho(
    string.format(
      "Bashing is <red>%s<reset>",
      keneanung.bashing.configuration.enabled and "on" or "off"
    ),
    "keneanung.bashing.toggle('enabled', 'Bashing')",
    string.format(
      "Turn bashing %s",
      keneanung.bashing.configuration.enabled and "off" or "on"
    )
  )

  kecho(
    string.format(
      "Automatic fleeing is <red>%s<reset>",
      keneanung.bashing.configuration.autoflee and "on" or "off"
    ),
    "keneanung.bashing.toggle('autoflee', 'Fleeing')",
    string.format(
      "Turn fleeing %s",
      keneanung.bashing.configuration.autoflee and "off" or "on"
    )
  )

  kecho(
    string.format(
      "Warning at a security threshhold of <red>%s<reset> health",
      keneanung.bashing.configuration.warning
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing warnat ')",
    "Set warn threshold."
  )

  kecho(
    string.format(
      "Fleeing at a security threshhold of <red>%s<reset> health",
      keneanung.bashing.configuration.fleeing
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing fleeat ')",
    "Set flee threshold."
  )

  kecho(
    "Flee strategy is <red>" .. keneanung.bashing.getFleeStrategy() .. "<reset>",
    "keneanung.bashing.setFleeStrategy()",
    "List flee strategies."
  )

  kecho(
    string.format(
      "Attack is set to <red>%s<reset> using strategy <red>%s<reset>",
      keneanung.bashing.configuration[class].attackcommand,
      keneanung.bashing.configuration[class].attackStrat
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing attackcommand ')",
    "Set attack."
  )

  kecho(
    string.format(
      "Currently using this attack strategy: <red>%s<reset>",
      keneanung.bashing.configuration[class].attackStrat
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing attackstrat ')",
    "Set attack strategy to use."
  )

  kecho(
    string.format(
      "Autoraze is <red>%s<reset>",
      keneanung.bashing.configuration[class].autoraze and "on" or "off"
    ),
    "keneanung.bashing.toggle('autoraze', 'Autorazing')",
    string.format(
      "Turn autorazing %s",
      keneanung.bashing.configuration[class].autoraze and "off" or "on"
    )
  )

  kecho(
    string.format(
      "Special attack on shielding is set to <red>%s<reset>",
      keneanung.bashing.configuration[class].razecommand
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing razecommand ')",
    "Set attack to raze shields."
  )

  kecho(
    string.format(
      "Razing shields with rage is <red>%s<reset>",
      keneanung.bashing.configuration[class].autorageraze and "on" or "off"
    ),
    "keneanung.bashing.toggle('autorageraze', 'Autorazing with rage')",
    string.format(
      "Turn autorazing with rage %s",
      keneanung.bashing.configuration[class].autorageraze and "off" or "on"
    )
  )

  kecho(
    string.format(
      "Currently using this battlerage strategy: <red>%s<reset>",
      keneanung.bashing.configuration[class].rageStrat
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing ragestrat ')",
    "Set battlerage strategy to use."
  )

  kecho(
    string.format(
      "Currently using this system: <red>%s<reset>",
      keneanung.bashing.configuration.system
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing system ')",
    "Set system to use."
  )

  kecho(
    string.format(
      "Considering loyals for fallback targets is <red>%s<reset>",
      keneanung.bashing.configuration.targetLoyals and "on" or "off"
    ),
    "keneanung.bashing.toggle('targetLoyals', 'Falling back to loyal targets')",
    string.format(
      "Turn considering loyals for fallback targets %s",
      keneanung.bashing.configuration.targetLoyals and "off" or "on"
    )
  )

  kecho(
    string.format(
      "Manual targetting is <red>%s<reset>",
      keneanung.bashing.configuration.manualTargetting and "on" or "off"
    ),
    "keneanung.bashing.toggle('manualTargetting', 'Manual targetting')",
    string.format(
      "Turn manual targetting %s",
      keneanung.bashing.configuration.manualTargetting and "off" or "on"
    )
  )

  kecho(
    string.format(
      "Waiting for <red>%s<reset> seconds for a new target before stopping, if attacking manually",
      keneanung.bashing.configuration.waitForManualTarget
    ),
    "clearCmdLine() appendCmdLine('kconfig bashing waitfortarget ')",
    "Set time to wait for a target."
  )

  kecho(
    string.format(
      "Battlerage skills identified (<red>reset<reset>): " .. knownBattlerageSkillList()
    ),
    "keneanung.bashing.configuration.requestBattlerageSkills()",
    "Request and parse battlerage skills again."
  )

  echo("\n")

  kecho("Loading these additional files on startup:    ")
  cechoLink("(<yellow>Add new file<reset>)", "keneanung.bashing.addFile()", "Add a new file to load on startup", true)
  for num, path in ipairs(keneanung.bashing.configuration.filesToLoad) do
    echo("\n             " .. path .. " (")
    cechoLink("(<red>Delete<reset>)", "keneanung.bashing.deleteFile(" .. num .. ")", "Don't load this file anymore", true)
  end
  echo("\n")

  kecho("Version: <red>" .. keneanung.bashing.version .. "<reset>")
end

keneanung.bashing.toggle = function(what, print)
  local toPrint
  if what == "autoraze" or what == "autorageraze" then
    keneanung.bashing.configuration[class][what] = not keneanung.bashing.configuration[class][what]
    toPrint = keneanung.bashing.configuration[class][what] and "enabled" or "disabled"
  else
    keneanung.bashing.configuration[what] = not keneanung.bashing.configuration[what]
    toPrint = keneanung.bashing.configuration[what] and "enabled" or "disabled"
  end
  kecho(print .. " <red>" .. toPrint .. "\n" )
  raiseEvent("keneanung.bashing.settings.changed")
  keneanung.bashing.save()
end

keneanung.bashing.shielded = function(what)
  local _, relevant = keneanung.bashing.setShield(true, what)
  if relevant then
    local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
    system.handleShield()
  end
end

keneanung.bashing.unshielded = function(what)
  return keneanung.bashing.setShield(false, what)
end

local function runFleeStrategy(system, estimatedDamage, continuing)
  local bashing = keneanung.bashing
  local strategy = bashing.fleeStrategies[bashing.getFleeStrategy()]
  local command, options = strategy(estimatedDamage, continuing)
  if (command or options) and system.flee then
    system.flee(command, options, continuing)
  end
  if estimatedDamage and options and options.clearTarget then
    bashing.clearTarget()
  end
end

keneanung.bashing.continueFlee = function()
  local bashing = keneanung.bashing
  local system = bashing.systems[bashing.configuration.system]
  runFleeStrategy(system, nil, true)
end

keneanung.bashing.flee = function()
  local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
  runFleeStrategy(system)
  keneanung.bashing.clearTarget()
  kecho("New order. Tactical retreat.\n")
end

keneanung.bashing.attackButton = function(toggle, echoback)
  if echoback == nil then echoback = true end
  if (keneanung.bashing.attacking == 0 and toggle ~= false) or toggle then
    if keneanung.bashing.setTarget() then
      if keneanung.bashing.attacking == 0 then
        return
      end

      startAttack()
      if echoback then kecho("Nothing will stand in our way.\n") end
    else
      if echoback then kecho("Nothing to target, boss.\n") end
    end
  else
    keneanung.bashing.clearTarget()
    stopAttack()
    if echoback then kecho("Lets save them for later.\n") end
  end
end

keneanung.bashing.setFlee = function(where)
  keneanung.bashing.fleeDirection = where
  raiseEvent("keneanung.bashing.settings.changed")
  kecho("Fleeing to the <red>" .. keneanung.bashing.fleeDirection .. "\n" )
end

keneanung.bashing.setThreshold = function(newValue, what)
  keneanung.bashing.configuration[what] = matches[2]
  raiseEvent("keneanung.bashing.settings.changed")
  kecho(what:title().." with a security threshhold of <red>" .. keneanung.bashing.configuration[what] .. "<reset> health\n" )
  keneanung.bashing.save()
end

keneanung.bashing.setWaitForTarget = function(amount)
  keneanung.bashing.configuration.waitForManualTarget = tonumber(amount) or 2
  raiseEvent("keneanung.bashing.settings.changed")
  kecho("Waiting <red>" .. keneanung.bashing.configuration.waitForManualTarget .. "<reset> seconds for a new target\n" )
  keneanung.bashing.save()
end

keneanung.bashing.nextAttack = function()
  if keneanung.bashing.configuration.enabled == false then
    return false
  end

  if keneanung.bashing.usedBalanceAttack then
    recordAttackCommand()
    noteBalanceAttackRetry()
    return true
  end

  local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]

  keneanung.bashing.attacks = keneanung.bashing.attacks + 1
  -- If HP is missing (blackout) make this attack neutral so average doesn't drop.
  if not (gmcp and gmcp.Char and gmcp.Char.Vitals and gmcp.Char.Vitals.hp) then
    local prevAttacks = math.max(keneanung.bashing.attacks - 1, 0)
    if prevAttacks > 0 then
      local prevAvg = keneanung.bashing.damage / prevAttacks
      keneanung.bashing.damage = keneanung.bashing.damage + prevAvg
    end
  end

  if #keneanung.bashing.targetList > 0 then
    local avg = keneanung.bashing.damage / keneanung.bashing.attacks

    if keneanung.bashing.evaluateFlee(avg, system) then
      return false
    end

    local attack = (keneanung.bashing.shield and keneanung.bashing.configuration[class].autoraze) and "razecommand" or "attackcommand"
    if not performAttack(attack) then return false end
    -- Ordinary damage (including shield-bypassing attacks) does not remove a shield.
    if attack == "razecommand" then keneanung.bashing.setShield(false) end
    keneanung.bashing.balanceAttackRetryAttempt = 0
    markBalanceAttackUsed()
    return true

  end

  keneanung.bashing.clearTarget()
  stopAttack()
  return false

end

-- Full lists have no room ID. Keep a private snapshot until Room.Info or the prompt.
local pendingRoomItems
local function copyItem(item)
  local copy = {}
  for key, value in pairs(item) do copy[key] = value end
  return copy
end
local function mergeRoomItem(snapshot, event, item)
  local id = type(item) == 'table' and item.id or item
  if id == nil then return end
  id = tostring(id)
  local old = snapshot.byId[id]
  if event == 'gmcp.Char.Items.Remove' then
    if old then
      for i, value in ipairs(snapshot.items) do
        if tostring(value.id) == id then table.remove(snapshot.items, i); break end
      end
      snapshot.byId[id] = nil
    end
    return
  end
  if type(item) ~= 'table' then return end
  local merged = event == 'gmcp.Char.Items.Update' and copyItem(old or {}) or {}
  for key, value in pairs(item) do merged[key] = value end
  -- IRE omits attrib when an Update has no flags; do not retain stale mobile/dead flags.
  if event == 'gmcp.Char.Items.Update' then merged.attrib = item.attrib or '' end
  snapshot.byId[id] = merged
  if old then
    for i, value in ipairs(snapshot.items) do
      if tostring(value.id) == id then snapshot.items[i] = merged; break end
    end
  else snapshot.items[#snapshot.items + 1] = merged end
end
local function copyRoomItems(payload)
  local snapshot = {location = 'room', items = {}, byId = {}}
  for _, item in ipairs(payload.items or {}) do mergeRoomItem(snapshot, 'gmcp.Char.Items.Add', item) end
  return snapshot
end
local function updatePendingRoomItems(event, payload)
  if pendingRoomItems then mergeRoomItem(pendingRoomItems, event, payload.item) end
end
local roomItemCallbackWorker = function(event, payload, changedRoom)
  if not (gmcp.Room and gmcp.Room.Info and gmcp.Room.Info.num) then return end
  payload = payload or gmcp.Char.Items[event:match("%w+$")]
  if not payload or payload.location ~= 'room' or not keneanung.bashing.configuration.enabled then return end
  local b = keneanung.bashing
  local before = b.idOnly(b.targetList)
  local metadataChanged = false
  local restoredTargets = false
  local snapshot
  if event == 'gmcp.Char.Items.List' then
    snapshot = copyRoomItems(payload)
    if changedRoom and not b.configuration.manualTargetting then
      local stored = roomTargetStore[gmcp.Room.Info.num]
      if stored then
        b.targetList = stored.targetList
        restoredTargets = true
      end
    end
  else
    -- Preserve the public array API while indexing confirmed items by normalized ID.
    snapshot = {items = b.room, byId = b.roomById}
    if not snapshot.byId then snapshot = copyRoomItems({items = b.room}) end
    mergeRoomItem(snapshot, event, payload.item)
  end
  b.room, b.roomById = snapshot.items, snapshot.byId
  local targets = {}
  for i, target in ipairs(b.targetList) do targets[i] = target end
  b.targetList = targets

  -- Invalidated targets must use the ordinary removal path, including stopping an attack.
  for i = #b.targetList, 1, -1 do
    local target = b.targetList[i]
    local item = snapshot.byId[tostring(target.id)]
    -- Only retain an explicit match for the same denizen in this room.
    local fallback = target.fallback and not changedRoom and isFallbackCandidate(item) and target.name == item.name
    if not fallback and not (isAttackableRoomItem(item) and getTargetPrio(item.name)) then
      b.removeTarget({id = target.id})
    elseif target.name ~= item.name then
      target.name = item.name
      metadataChanged = true
    end
  end
  b.availableTargets = {}
  for _, item in ipairs(snapshot.items) do
    if isAttackableRoomItem(item) and getTargetPrio(item.name) then
      b.availableTargets[item.name] = true
      local delta = payload.item
      local deltaId = type(delta) == 'table' and delta.id or delta
      if event == 'gmcp.Char.Items.List' or tostring(item.id) == tostring(deltaId) then
        b.seenDenizen(item.id, item.name)
      end
      if not b.configuration.manualTargetting then b.addTarget(item) end
    end
  end
  if metadataChanged or restoredTargets then sortRoomTargets() end
  local after = b.idOnly(b.targetList)
  b.emitEventsIfChanged(before, after)
  if metadataChanged and not b.difference(before, after) then
    raiseEvent('keneanung.bashing.targetList.changed')
  end
end

local function commitRoomItems(changedRoom)
  local snapshot = pendingRoomItems
  pendingRoomItems = nil
  if snapshot or changedRoom then
    roomItemCallbackWorker('gmcp.Char.Items.List', snapshot or {location='room', items={}}, changedRoom)
  end
end

do
  local prompt
  keneanung.bashing.roomItemCallback = function(event)
    if event ~= 'gmcp.Char.Items.List' and event ~= 'gmcp.Char.Items.Add'
      and event ~= 'gmcp.Char.Items.Remove' and event ~= 'gmcp.Char.Items.Update' then return end
    local payload = gmcp.Char.Items[event:match('%w+$')]
    if not payload or payload.location ~= 'room' then return end
    if event == 'gmcp.Char.Items.List' then
      pendingRoomItems = copyRoomItems(payload)
      -- Room.Info consumes movement lists first. A stationary refresh may
      -- have no Room.Info, so apply the latest remaining list at the prompt.
      if not prompt then
        prompt = tempPromptTrigger(function()
          killTrigger(prompt)
          prompt = nil
          if gmcp.Room and gmcp.Room.Info and gmcp.Room.Info.num then commitRoomItems(false) end
        end)
      end
      return
    end
    updatePendingRoomItems(event, payload)
    roomItemCallbackWorker(event, payload)
  end
end

keneanung.bashing.sysDataSendRequestCallback = function(_, data)
  debugMessage("data gets sent", {data = data})
  local lowerData = data:lower()

  if
    lowerData:starts("class switch") or -- class switch
    lowerData:starts("dragonform") or   -- dragon
    lowerData:starts("lesserform") or   -- from dragon to normal
    lowerData:starts("prevail") or      -- elemental lord
    lowerData:starts("forsake")         -- from elemental to normal
  then
    sendGMCP('Core.Supports.Add ["IRE.Display 3"]')
  end

  if (lowerData == "ih" or lowerData:starts("ih ")) and keneanung.bashing.configuration.enabled then
    keneanung.bashing.trackih = true
  end
end

keneanung.bashing.emitEventsIfChanged = function( before, after)
  if keneanung.bashing.difference(before, after) then
    raiseEvent("keneanung.bashing.targetList.changed")
    if before[1] ~= after[1] then
      raiseEvent("keneanung.bashing.targetList.firstChanged", after[1])
    end
  end
end

keneanung.bashing.difference = function( list1, list2 )

  if #list1 ~= #list2 then
    return true
  end

  for num, value in ipairs(list1) do
    if value ~= list2[num] then return true end
  end

  return false

end

keneanung.bashing.idOnly = function( list )

  local ret = {}

  for _, value in ipairs(list) do

    table.insert(ret, value.id)

  end

  return ret

end

keneanung.bashing.addTarget = function(item)

  local targets = keneanung.bashing.targetList
  local insertAt

        debugMessage("addTarget", item)

  if not isAttackableRoomItem(item) then
    return
  end

  local targetPrio = getTargetPrio(item.name)

  if not targetPrio then
    return
  end

  local itemId = tostring(item.id)
  local targetObject = { id = itemId, name = item.name, affs = {} }

  if #targets == 0 then
    table.insert(targets, targetObject)
  else

    -- Small safeguard against adding something twice
    for _, tar in ipairs(targets) do
      if tostring(tar.id) == itemId then
        return
      end
    end

    -- Search only the waiting queue, which is ordered independently of the active fight.
    local iStart = math.min(keneanung.bashing.attacking, #targets) + 1
    local iEnd, iMid = #targets, 0
    local found = false
    -- Binary Search
    while iStart <= iEnd do
      -- calculate middle
      iMid = math.floor( (iStart+iEnd)/2 )
      -- get compare value
      local existingPrio = getTargetPrio(targets[iMid].name)
      -- get all values that match
      if targetPrio == existingPrio then
        insertAt = iMid
        found = true
        break
      elseif existingPrio == nil or targetPrio < existingPrio then
        iEnd = iMid - 1
      else
        iStart = iMid + 1
      end

    end

    if not found then
      insertAt = iStart
    end

    table.insert(targets, insertAt, targetObject)

  end

  if directTargetAccess[itemId] then
    for aff, timer in pairs(directTargetAccess[itemId].affs) do
      targetObject.affs[aff] = timer
    end
  end

  directTargetAccess[itemId] = targetObject

  keneanung.bashing.targetList = targets

end

keneanung.bashing.removeTarget = function(item)

  local targets = keneanung.bashing.targetList
  local number

  for num, itemTarget in ipairs(targets) do
    if (itemTarget.id * 1) == (item.id * 1) then
      number = num
      break
    end
  end

  if number then
    local itemId = tostring(item.id)
    table.remove(targets, number)
    if number <= keneanung.bashing.attacking then
      keneanung.bashing.attacking = keneanung.bashing.attacking - 1
      keneanung.bashing.setTarget()
    end
    if directTargetAccess[itemId] then
      for _, timer in pairs(directTargetAccess[itemId].affs) do
        killTimer(timer)
      end
    end
    directTargetAccess[itemId] = nil
    if keneanung.bashing.attacking == 0 and keneanung.bashing.configuration.manualTargetting then
      waitingForManualTarget = true
      waitingForManualTargetTimer = tempTimer(keneanung.bashing.configuration.waitForManualTarget, function() waitingForManualTarget = false end)
    end
  end

  keneanung.bashing.targetList = targets

end

keneanung.bashing.prioListChangedCallback = function()
  kecho("Priority list changed to:\n")
  for _, tar in ipairs(keneanung.bashing.targetList) do
    cecho(" <red>" .. tar.name .. "<reset>\n")
  end
end

keneanung.bashing.roomMessageCallback = function()
  if keneanung.bashing.lastRoom == nil then
    keneanung.bashing.lastRoom = gmcp.Room.Info.num
    keneanung.bashing.fleeDirection = "north"
  end

  if keneanung.bashing.lastRoom == gmcp.Room.Info.num then
    commitRoomItems(false)
    return
  end

  if not keneanung.bashing.configuration.manualTargetting then
    roomTargetStore[keneanung.bashing.lastRoom] = {
      targetList = keneanung.bashing.targetList,
    }
  end

  keneanung.bashing.damage = 0
  keneanung.bashing.healing = 0
  keneanung.bashing.attacks = 0

  if gmcp.Char.Vitals.hp then
    keneanung.bashing.lastHealth = gmcp.Char.Vitals.hp * 1
  end

  keneanung.bashing.setShield(false)
  if keneanung.bashing.attacking > 0 then
    keneanung.bashing.clearTarget()
    stopAttack()
  end
  local exits = getRoomExits(gmcp.Room.Info.num) or gmcp.Room.Info.exits
  local found = false

  if exits ~= {} then
    for direction, num in pairs(exits) do
      if num == keneanung.bashing.lastRoom then
        keneanung.bashing.fleeDirection = direction
        found = true
        break
      end
    end
  end

  if not found and not gmcp.Room.Info.ohmap then
    kecho("<red>WARNING:<reset> No exit to flee found, reusing <red>" .. keneanung.bashing.fleeDirection .. "<reset>.\n")
  end

  keneanung.bashing.lastRoom = gmcp.Room.Info.num

  commitRoomItems(true)
end

keneanung.bashing.vitalsChangeRecord = function()

  if keneanung.bashing.attacking == 0 then return end

  if gmcp.Char.Vitals.hp then

    local difference = keneanung.bashing.lastHealth - gmcp.Char.Vitals.hp

    if difference > 0 then
      keneanung.bashing.damage = keneanung.bashing.damage + difference
    elseif difference < 0 then
      keneanung.bashing.healing = keneanung.bashing.healing + math.abs(difference)
    end

    keneanung.bashing.lastHealth = gmcp.Char.Vitals.hp * 1
  end

  if keneanung.bashing.configuration.system == "none" and keneanung.bashing.attacking > 0 then
    refreshAttackAliases()
  end

  for _, stat in ipairs(gmcp.Char.Vitals.charstats) do
    local rageAmount = stat:match("^Rage: (%d+)$")
    if rageAmount then
---@diagnostic disable-next-line: cast-local-type rageAmount must be an integer due to the pattern above
      rage = tonumber(rageAmount)
      break
    end
  end

  keneanung.bashing.battlerage[keneanung.bashing.configuration[class].rageStrat](rage, battlerageSkills)

end

keneanung.bashing.buttonActionsCallback = function()
  if keneanung.bashing.configuration.system == "none" and keneanung.bashing.attacking > 0 then
    refreshAttackAliases()
  end
  keneanung.bashing.battlerage[keneanung.bashing.configuration[class].rageStrat](rage, battlerageSkills)
end

keneanung.bashing.charStatusCallback = function()
  local somethingChanged = false
  if race ~= gmcp.Char.Status.race then
    debugMessage("Race changed")
    somethingChanged = true
    race = gmcp.Char.Status.race
  end

  if class ~= gmcp.Char.Status.class then
    debugMessage("Class changed")
    somethingChanged = true
    class = gmcp.Char.Status.class
  end

  if somethingChanged then
    keneanung.bashing.configuration.requestBattlerageSkills() -- rerequest attainment abilities
    migrateTo1Point8()
    if not keneanung.bashing.configuration[class] then
      local newClassConfig = {}
      newClassConfig.autoraze = false
      newClassConfig.razecommand = "none"
      newClassConfig.attackcommand = "kill"
      newClassConfig.attackStrategies = { command = "kill" }
      newClassConfig.attackStrat = "command"
      newClassConfig.rageStrat = "simple"
      keneanung.bashing.configuration[class] = newClassConfig
      kecho("Seen new class " .. class .. ". Default config set.")
    end
    migrateMisplacedAttackStrategyConfig(keneanung.bashing.configuration[class])
    migrateAttackStrategyConfig(keneanung.bashing.configuration[class])
    keneanung.bashing.setAlias("attackcommand")
    keneanung.bashing.setAlias("razecommand")
    sendGMCP([[Core.Supports.Remove ["IRE.Display"] ]])
  end

  debugMessage("Going to calculate gold gains", { lastGoldChange = lastGoldChange, lastGold = lastGold } )

  local goldNumber = tonumber(gmcp.Char.Status.gold)
  local goldChange = goldNumber - (lastGold or 0)

  debugMessage("Got new gold numbers", { goldChange = goldChange, goldNumber = goldNumber } )

  local lifetimeGains = keneanung.bashing.configuration.lifetimeGains

  if lastGoldChange ~= nil then -- On login, skip this

    if goldChange + lastGoldChange ~= 0 and goldChange > 0 then -- We only want to count
                    -- real changes (not
      sessionGains.gold = sessionGains.gold + goldChange  -- taking from pack) and
      tripGains.gold = tripGains.gold + goldChange    -- gold gains.
      lifetimeGains.gold = lifetimeGains.gold + goldChange

    end

  end

  lastGoldChange = goldChange
  lastGold = goldNumber

  local newXp = gmcp.Char.Status.level:match("^(%d+)") * 100 + gmcp.Char.Status.xp:match("(.+)%%")

  debugMessage("Calculating experience gain", { lastXp = lastXp, newXp = newXp })

  if lastXp ~= nil then

    sessionGains.experience = sessionGains.experience + newXp - lastXp
    tripGains.experience = tripGains.experience + newXp - lastXp
    lifetimeGains.experience = lifetimeGains.experience + newXp - lastXp

  end

  lastXp = newXp
end

keneanung.bashing.setCommand = function(command, what)
  keneanung.bashing.configuration[class][command] = what
  if command == "attackcommand" then
    migrateAttackStrategyConfig(keneanung.bashing.configuration[class])
    keneanung.bashing.configuration[class].attackStrategies.command = what
  end
  kecho(command .. " is now <red>" .. keneanung.bashing.configuration[class][command] .. "<reset>\n" )
  refreshAttackAliases()
  keneanung.bashing.save()
  raiseEvent("keneanung.bashing.settings.changed")
end

keneanung.bashing.setTarget = function()
  if #keneanung.bashing.targetList == 0 then
    local tar
    local targetSet = false

    if target ~= nil and target ~='' and target:lower() ~= "none" then
      tar = target
    elseif gmcp.Char.Status.target ~= "None" then
      tar = gmcp.Char.Status.target
    end

    debugMessage("set tar", tar)

    if tar and tar ~= "" and tar:lower() ~= "none" then

      for _, item in ipairs(keneanung.bashing.room) do
        if isFallbackCandidate(item) and item.name:lower():find(tar:lower(), 1, true) then
          keneanung.bashing.targetList[#keneanung.bashing.targetList + 1] = {
            id = tostring(item.id),
            name = item.name,
            fallback = true,
            affs = {}
          }
          targetSet = true
        end
      end
    end
    if not targetSet then
      keneanung.bashing.clearTarget()
      stopAttack()
      return
    end
  end
  if keneanung.bashing.attacking == 0 or keneanung.bashing.targetList[keneanung.bashing.attacking].id ~= gmcp.IRE.Target.Info.id then
    -- Modulo wraps the target index from the last entry back to 1.
    keneanung.bashing.attacking = keneanung.bashing.attacking % #keneanung.bashing.targetList + 1
  end
  local selected = keneanung.bashing.targetList[keneanung.bashing.attacking]
  keneanung.bashing.setShield(selected and selected.shield or false)
  refreshAttackAliases()
  debugMessage("setting target", keneanung.bashing.targetList[keneanung.bashing.attacking])
  sendGMCP('IRE.Target.Set "' .. keneanung.bashing.targetList[keneanung.bashing.attacking].id .. '"')
  raiseEvent("keneanung.bashing.target.changed", keneanung.bashing.attacking)
        return keneanung.bashing.attacking ~= 0
end

keneanung.bashing.clearTarget = function()
  if gmcp.IRE.Target and gmcp.IRE.Target.Set ~= "" then
    debugMessage("clearing target")
    sendGMCP('IRE.Target.Set "0"')
  end
  keneanung.bashing.attacking = 0
  keneanung.bashing.setShield(false)
  refreshAttackAliases()
  raiseEvent("keneanung.bashing.target.changed", 0)
end

keneanung.bashing.login = function()
  gmod.enableModule("keneanung.bashing", "IRE.Target")
  sendGMCP([[Core.Supports.Add ["IRE.Target 1"] ]])   -- register the GMCP module independently from gmod.
  sendGMCP("Char.Items.Inv")
  sendGMCP([[Char.Skills.Get {"group":"attainment"}]])
  local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
  system.setup()
  sessionGains.gold = 0
  sessionGains.experience = 0
  lastGoldChange = nil
  lastGold = nil
end

keneanung.bashing.setAlias = function(command)
  -- Configuration may not exist yet during profile startup or class changes.
  if not keneanung.bashing.configuration[class] then return false end
  local attackCommand = getAliasCommand(command)
  if not attackCommand then
    return false
  end
  if currentAliasCommands[command] == attackCommand then
    return false
  end

  send(string.format("setalias %s %s", aliases[command], attackCommand), false)
  currentAliasCommands[command] = attackCommand
  return true
end

keneanung.bashing.setSystem = function(systemName)

  if not systemName then
    kecho("The following systems are known:")
    for name, _ in pairs(keneanung.bashing.systems) do
      kecho("   " .. name, "keneanung.bashing.setSystem('" .. name .. "')", "Set '" .. name .. "' as queueing system")
    end
    kecho("   auto", "keneanung.bashing.setSystem('auto')", "Set 'auto' as queueing system")
    echo("\n")
    return
  end

  if not rawget(keneanung.bashing.systems, systemName) and systemName ~= "auto" then
    kecho("<orange>System not changed as '" .. systemName .. "' is unknown.")
    return
  end
  local system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
  if system then
    system.teardown()
  end
  keneanung.bashing.configuration.system = systemName
  kecho("Using <red>" .. keneanung.bashing.configuration.system .. "<reset> as queuing system.\n" )
  raiseEvent("keneanung.bashing.settings.changed")
  keneanung.bashing.save()
  system = keneanung.bashing.systems[keneanung.bashing.configuration.system]
  system.setup()
end

keneanung.bashing.setRageStrat = function(strategyName)

  if not strategyName then
    kecho("The following rage strategies are known:")
    for name, _ in pairs(keneanung.bashing.battlerage) do
      kecho("   " .. name, "keneanung.bashing.setRageStrat('" .. name .. "')", "Set '" .. name .. "' as battlerage strategy")
    end
    echo("\n")
    return
  end

  if not keneanung.bashing.battlerage[strategyName] then
    kecho("<orange>Battlerage strategy not changed as '" .. strategyName .. "' is unknown.")
    return
  end
  keneanung.bashing.configuration[class].rageStrat = strategyName
  keneanung.bashing.save()
  raiseEvent("keneanung.bashing.settings.changed")
  kecho("Using <red>" .. strategyName .. "<reset> as battlerage strategy.\n" )
end

keneanung.bashing.setAttackStrat = function(strategyName)

  if not strategyName then
    kecho("The following attack strategies are known:")
    for name, _ in pairs(keneanung.bashing.attacksystem) do
      kecho("   " .. name, "keneanung.bashing.setAttackStrat('" .. name .. "')", "Set '" .. name .. "' as attack strategy")
    end
    echo("\n")
    return
  end

  if not keneanung.bashing.attacksystem[strategyName] then
    kecho("<orange>Attack strategy not changed as '" .. strategyName .. "' is unknown.")
    return
  end

  keneanung.bashing.configuration[class].attackStrat = strategyName
  refreshAttackAliases()
  keneanung.bashing.save()
  raiseEvent("keneanung.bashing.settings.changed")
  kecho("Using <red>" .. strategyName .. "<reset> as attack strategy.\n" )
end

keneanung.bashing.setFleeStrategy = function(name)
  local bashing = keneanung.bashing
  if not name or name == "" then
    local names = {}
    for strategyName in pairs(bashing.fleeStrategies) do
      names[#names + 1] = strategyName
    end
    table.sort(names)
    local current = bashing.getFleeStrategy()
    kecho("Flee strategy: " .. current .. ". Available: " .. table.concat(names, ", ") .. ".")
    return
  end

  if type(bashing.fleeStrategies[name]) ~= "function" then
    kecho("<orange>Flee strategy not changed as '" .. name .. "' is unknown.")
    return false
  end

  bashing.configuration.fleeStrategy = name
  bashing.save()
  raiseEvent("keneanung.bashing.settings.changed")
  kecho("Using <red>" .. name .. "<reset> as flee strategy.\n")
  return true
end

keneanung.bashing.calcFleeValue = function(configValue)
  local isString = type(configValue) == "string"
  if isString and configValue:ends("%") then
    local pct = tonumber(configValue:match("%d+")) or 0
    local maxhp = (gmcp and gmcp.Char and gmcp.Char.Vitals and gmcp.Char.Vitals.maxhp) and gmcp.Char.Vitals.maxhp or keneanung.bashing.lastHealth or 100
    return pct * maxhp / 100
  elseif isString and configValue:ends("d") then
    local d = tonumber(configValue:match("(.-)d")) or 0
    if keneanung.bashing.attacks == 0 then return 0 end
    return d * keneanung.bashing.damage / keneanung.bashing.attacks
  else
    return configValue * 1
  end
end


-- Centralized evaluation for flee/warn decisions.
-- `estimatedDmg` is the projected damage to compare against thresholds.
-- Returns true if the system decided to flee (and executed flee), false otherwise.
keneanung.bashing.evaluateFlee = function(estimatedDmg, system)
  local fleeat = keneanung.bashing.calcFleeValue(keneanung.bashing.configuration.fleeing)
  local warnat = keneanung.bashing.calcFleeValue(keneanung.bashing.configuration.warning)

  local currentHp = (gmcp and gmcp.Char and gmcp.Char.Vitals and gmcp.Char.Vitals.hp) and gmcp.Char.Vitals.hp or keneanung.bashing.lastHealth or 0

  if estimatedDmg > currentHp - fleeat and keneanung.bashing.configuration.autoflee then
    if system.notifyFlee then system.notifyFlee(estimatedDmg) end
    runFleeStrategy(system, estimatedDmg)
    return true
  else
    if estimatedDmg > currentHp - warnat then
      if system.warnFlee then system.warnFlee(estimatedDmg) end
    end
    return false
  end
end

keneanung.bashing.addFile = function()
  local path = invokeFileDialog(true, "Which file do you want to add?")
  if path ~= "" then
    keneanung.bashing.configuration.filesToLoad[#keneanung.bashing.configuration.filesToLoad + 1] = path
    raiseEvent("keneanung.bashing.settings.changed")
  end
  keneanung.bashing.save()
end

keneanung.bashing.deleteFile = function(num)
  table.remove(keneanung.bashing.configuration.filesToLoad, num)
  keneanung.bashing.save()

  raiseEvent("keneanung.bashing.settings.changed")
end

keneanung.bashing.toggleDebug = function()
  debugEnabled = not debugEnabled
  kecho("Debug " .. (debugEnabled and "enabled" or "disabled"))
end

keneanung.bashing.addDenizenAffliction = function(denizen, affliction, own)
  debugMessage("New denizen affliction.", { denizen = denizen, affliction = affliction, own = own })

  local affObject = afflictions[affliction]
  debugMessage("associated affliction object", affObject)
  if not affObject then
    kecho("Affliction '<red>" .. affliction .. "<reset>' is not a known denizen affliction.")
    return
  end

  local denizenObject = keneanung.bashing.getTargetObject(denizen)
  debugMessage("associated denizen object from direct access", denizenObject)
  if not denizenObject then
    kecho("Denizen '<red>" .. denizen .. "<reset>' not in list of targets. Fallback is not yet implemented.")
    return
  end

  local target = keneanung.bashing.targetList[keneanung.bashing.attacking]
  local isTarget = target and target.id == denizenObject.id

  denizenObject.affs[affliction] = tempTimer(affObject.timer,
    string.format("keneanung.bashing.removeDenizenAffliction('%s', '%s', %s)", denizenObject.id, affliction, own and "true" or "false"))

  kecho(string.format("<%s>%s%s<reset> <green>gained<reset> <%s>%s<reset>", isTarget and "OrangeRed" or "yellow",
    denizenObject.name, isTarget and " (your target)" or "", affObject.colour, affliction))
  if isTarget then
    keneanung.bashing.refreshAttackAliases()
  end
  if own then
    raiseEvent("keneanung.bashing.afflictionGained", denizenObject.id, affliction)
  end
end

keneanung.bashing.removeDenizenAffliction = function(denizen, affliction, own)
  debugMessage("Remove denizen affliction.", { denizen = denizen, affliction = affliction, own = own })

  local affObject = afflictions[affliction]
  debugMessage("associated affliction object", affObject)
  if not affObject then
    kecho("Affliction '<red>" .. affliction .. "<reset>' is not a known denizen affliction.")
    return
  end

  local denizenObject = directTargetAccess[denizen]
  debugMessage("associated denizen object from direct access", denizenObject)
  if not denizenObject then
    return
  end

  local target = keneanung.bashing.targetList[keneanung.bashing.attacking]
  local isTarget = target and target.id == denizenObject.id

  local timer = denizenObject.affs[affliction]
  if not timer then return end
  denizenObject.affs[affliction] = nil
  killTimer(timer)
  kecho(string.format("<%s>%s%s<reset> <red>lost<reset> <%s>%s<reset>",
    isTarget and "OrangeRed" or "yellow", denizenObject.name, isTarget and " (your target)" or "", affObject.colour, affliction))
  if isTarget then
    keneanung.bashing.refreshAttackAliases()
  end
  if own then
    raiseEvent("keneanung.bashing.afflictionLost", denizenObject.id, affliction)
  end
end

keneanung.bashing.getAfflictions = function(denizen)
  debugMessage("Returnung denizen affliction.", { denizen = denizen })

  local denizenObject = directTargetAccess[denizen]
  debugMessage("associated denizen object from direct access", denizenObject)
  if not denizenObject then
    return {}
  end

  local ret = {}
  for aff, _ in pairs(denizenObject.affs) do
    ret[#ret + 1] = aff
  end

  return ret
end

keneanung.bashing.hasAffliction = function(denizen, affliction)
  debugMessage("Checking for denizen affliction.", { denizen = denizen, affliction = affliction })

  local denizenObject = directTargetAccess[denizen]
  debugMessage("associated denizen object from direct access", denizenObject)
  if not denizenObject then
    return false
  end

  return denizenObject.affs[affliction] ~= nil
end

keneanung.bashing.getOwnAfflictions = function()
  local ret = {}
  for affliction, _ in pairs(ownAfflictions) do
    ret[#ret + 1] = affliction
  end

  return ret
end

keneanung.bashing.hasOwnAffliction = function(affliction)
  affliction = normalizeOwnAffliction(affliction)
  return affliction and ownAfflictions[affliction] ~= nil or false
end

keneanung.bashing.ownAfflictionsCallback = function(event)
  if not (gmcp and gmcp.Char and gmcp.Char.Afflictions) then
    return false
  end

  local afflictionsPayload = gmcp.Char.Afflictions[event:match("%w+$")]
  local changed = false

  if event == "gmcp.Char.Afflictions.List" then
    changed = replaceOwnAfflictions(afflictionsPayload or {})
  elseif event == "gmcp.Char.Afflictions.Add" then
    changed = updateOwnAfflictionsFromPayload(afflictionsPayload, true)
  elseif event == "gmcp.Char.Afflictions.Remove" then
    changed = updateOwnAfflictionsFromPayload(afflictionsPayload, false)
  end

  if changed then
    keneanung.bashing.refreshAttackAliases()
  end
end

keneanung.bashing.handleSkillList = function()
  local skillList = gmcp.Char.Skills.List
  if skillList.group ~= "attainment" then return end

  for _, skill in ipairs(skillList.list) do
    if not table.contains(nonBattlerageAttainmentSkills, skill) then
      requestSkillDetails[#requestSkillDetails + 1] = skill
    end
  end
  battlerageSkills = {}
  requestAllSkillDetails()
end

keneanung.bashing.handleSkillInfo = function()
  local skillInfo = gmcp.Char.Skills.Info
  if skillInfo.group ~= "attainment" then return end

  local cooldown = tonumber(skillInfo.info:match("(%d+%.%d+) seconds"))
  local rage = tonumber(skillInfo.info:match("(%d+) rage"))
  local command = skillInfo.info:match("Syntax:\n(.-)\n"):gsub("<target>", "%%s")
  local affliction = skillInfo.info:match("Gives denizen affliction: (%w+)")
  local affsUsed = {skillInfo.info:match("Uses denizen afflictions: (%w+) or (%w+)")}
  for ind, aff in ipairs(affsUsed) do
    affsUsed[ind] = aff:lower()
  end
  local skillKnown = skillInfo.info:find("*** You have not yet learned this ability ***", 1, true) == nil

  local rageObject = {
    cooldown = cooldown,
    rage = rage,
    command = command,
    affliction = affliction and affliction:lower(),
    affsUsed = affsUsed,
    name = skillInfo.skill:lower(),
    skillKnown = skillKnown
  }

  if #battlerageSkills == 0 or skillInfo.skill:lower() ~= battlerageSkills[#battlerageSkills].name then
    if battlerageSkills[skillInfo.skill] then
      battlerageSkills[skillInfo.skill] = rageObject
      for index, oldObject in ipairs(battlerageSkills) do
        if oldObject.name == rageObject.name then
          battlerageSkills[index] = rageObject
          break
        end
      end
      debugMessage("Updated skill " .. skillInfo.skill .. ", complete list is here ", battlerageSkills)
    else
      battlerageSkills[skillInfo.skill] = rageObject
      battlerageSkills[#battlerageSkills + 1] = rageObject
      debugMessage("added new battlerage skill complete list is here ", battlerageSkills)
		 if #battlerageSkills >= EXPECTED_BATTLERAGE_COUNT then
		  sortProvokeBattlerage() -- Must go first to fix ordering
		  sortDepthswalkerBattlerage()
		  sortPariahBattlerage()
		  sortPsionBattlerage()
		  sortUnnamableBattlerage()
		  kecho("Finished parsing battlerage skills.\n")
		end
    end
  else
    debugMessage("got double battlerage skill")
  end
end

keneanung.bashing.rageAvailable = function(ability)
  if keneanung.bashing.usedRageAttack then return false end
  if type(ability) == "number" then
    ability = battlerageSkills[ability].name
  end

  if not gmcp.IRE.Display then
    return false
  end

  for _, button in pairs(gmcp.IRE.Display.ButtonActions) do
    if button.text:lower() == ability:lower() then
      return button.highlight == 1
    end
  end
  return false
end

keneanung.bashing.printGains = function(which)
  local gainsTable
  if which == "lifetime" then
    gainsTable = keneanung.bashing.configuration.lifetimeGains
  elseif which == "session" then
    gainsTable = sessionGains
  elseif which == "trip" then
    gainsTable = tripGains
  else
    kecho(string.format("Gains for the timespan '<red>%s<reset>' are not tracked.", which))
    return
  end

  local levels, percent = math.modf(gainsTable.experience / 100)
  percent = percent * 100
  kecho(string.format("You gained <red>%d<reset> levels, <red>%.1f%%<reset> towards the next level and <red>%d<reset> gold during the period '<red>%s<reset>'.", levels, percent, gainsTable.gold, which))
  if gainsTable.stopwatch then
    local time = getStopWatchTime(gainsTable.stopwatch)
---@diagnostic disable-next-line: undefined-field math.mod does exist
    kecho(string.format("The period was <red>%d<reset>h <red>%d<reset>min and <red>%.3f<reset> sec long.", math.floor(time / 3600), math.floor( math.mod(time, 3600) / 60), math.mod(time, 60)))
  end
end

keneanung.bashing.startHuntingTrip = function()
  if not tripGains.stopwatch then
    tripGains = { gold = 0, experience = 0, stopwatch = createStopWatch() }
    startStopWatch(tripGains.stopwatch)
    kecho("Started new hunting trip. Enjoy and be careful.")
  else
    kecho("Ugh- Finish the running trip before starting a new one?")
  end
end

keneanung.bashing.stopHuntingTrip = function()
  if tripGains.stopwatch then
    kecho("Stopped hunting trip. I hope you had fun.")
    keneanung.bashing.printGains("trip")
    stopStopWatch(tripGains.stopwatch)
    tripGains.stopwatch = nil
  else
    kecho("You are not hunting or didn't tell me you did. Can't stop anything.")
  end
end

keneanung.bashing.seenDenizen = function(id, name)
  keneanung.bashing.availableTargets[name] = true
  if denizenCache[id] then
    local timer = denizenCache[id].expireTimer
    killTimer(timer)
    timer = tempTimer(10 * 60, "keneanung.bashing.unseenDenizen('" .. id .. "')")
    denizenCache[id].expireTimer = timer
  else
    local cacheObject = { name = name }
    cacheObject.expireTimer = tempTimer(10 * 60, "keneanung.bashing.unseenDenizen('" .. id .. "')")
    denizenCache[id] = cacheObject
  end
end

keneanung.bashing.unseenDenizen = function(id)
  if denizenCache[id] then
    killTimer(denizenCache[id].expireTimer)
    denizenCache[id] = nil
  end
  if directTargetAccess[id] then
    directTargetAccess[id] = nil
  end
end

keneanung.bashing.getDenizenName = function(id)
  return denizenCache[id] and denizenCache[id].name or "unknown"
end

keneanung.bashing.getTargetObject = function(id)
  if not tonumber(id) then
    kecho("You are trying to access the denizen with ID <red>" .. id .. "<reset> which is not a numerical ID.")
    return
  end
  local result = directTargetAccess[tostring(id)]
  if not result then
    result = { id = id, name = keneanung.bashing.getDenizenName(id), affs = {} }
    directTargetAccess[tostring(id)] = result
  end
  return result
end

local doImport = function(importTable)
  --Allow us to strip a full config file down to just the priorities
  importTable = importTable.priorities or importTable

  local somethingChanged = false


  --do the import
  for area,_ in pairs(importTable) do
    local normalizedArea = normalizeAreaName(area)
    if #importTable[area] > 0 then
      keneanung.bashing.configuration.priorities[normalizedArea] = keneanung.bashing.configuration.priorities[normalizedArea] or {}
      somethingChanged = true
    end
    for _, denizenString in pairs(importTable[area]) do
      if not table.contains(keneanung.bashing.configuration.priorities[normalizedArea],denizenString) then
        table.insert(keneanung.bashing.configuration.priorities[normalizedArea], denizenString)
      somethingChanged = true
      end
    end
  end

  if somethingChanged then
    raiseEvent("keneanung.bashing.settings.changed")
  end
end

keneanung.bashing.guhemImport = function()
  doImport(huntVar.userAreaList)
end

keneanung.bashing.export = function()
  local directory = invokeFileDialog(false, "Which file do you want to export your priorities to?")
  if directory ~= "" then -- If a folder was provided
    table.save(directory .. "/Bashing-Export.lua", keneanung.bashing.configuration.priorities) -- Exporting to folder specified
    kecho("Have exported priorities to <red>" .. directory .. "/Bashing-Export.lua<reset>") -- Messaging user
  end
end

keneanung.bashing.import = function()
  local path = invokeFileDialog(true, "Which file do you want to add?") -- Requesting the specific file to be imported
  if path ~= "" then -- Making sure that the file was specified
    local importTable = {}
    table.load(path, importTable)
    doImport(importTable)
    kecho("Import Completed")
  end --if
end

keneanung.bashing.manuallyTarget = function(what)
  if not keneanung.bashing.configuration.manualTargetting then return end
  local item = keneanung.bashing.getTargetObject(what)
  if not item then return end
  keneanung.bashing.targetList = { item }
  sendGMCP('IRE.Target.Set "' .. item.id .. '"')
  raiseEvent("keneanung.bashing.targetList.changed")
  raiseEvent("keneanung.bashing.targetList.firstChanged", keneanung.bashing.targetList[1].id)
  if waitingForManualTargetTimer then killTimer(waitingForManualTargetTimer) end
  if waitingForManualTarget then
    keneanung.bashing.setTarget()
    startAttack()
  end
end

keneanung.bashing.load()
keneanung.bashing.migrateEmptyAreaPriorities()
for _, file in ipairs(keneanung.bashing.configuration.filesToLoad) do
  dofile(file)
end
-- Keep the fade listener in core Lua so module exports cannot drop it.
keneanung.bashing.shieldFadeTrigger = tempRegexTrigger(
  [[^The magical shield surrounding (.+) fades away\.$]],
  function() keneanung.bashing.unshielded(matches[2]) end
)
tempTimer(0, [[raiseEvent("keneanung.bashing.loaded")]])
