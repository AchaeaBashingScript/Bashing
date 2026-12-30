-- Reuse the full-core transport-blocked harness and its room-ordering checks.
dofile('tests/room_sync.lua')
local b=keneanung.bashing
local function event(kind,item)
 gmcp.Char.Items[kind]={location='room',item=item}
 b.roomItemCallback('gmcp.Char.Items.'..kind)
end
local function snapshot(items)
 gmcp.Char.Items.List={location='room',items=items}
 b.roomItemCallback('gmcp.Char.Items.List')
end
local function commit()
 b.roomMessageCallback()
end
b.configuration.priorities.a={'preferred target','a target','other target'}
gmcp.Room.Info={num=1,area='a',exits={},ohmap=true}
snapshot({{id=10,name='a target',attrib='m'},{id='10',name='a target',attrib='m'}});commit()
assert(#b.room==1 and #b.targetList==1 and b.roomById['10'].name=='a target')
event('Add',{id='10',name='a target',attrib='m',icon='changed'})
assert(#b.room==1 and #b.targetList==1 and b.roomById['10'].icon=='changed')
event('Update',{id=10,attrib='md'})
assert(#b.targetList==0 and b.roomById['10'].name=='a target', 'Death flag removes target, partial update retains name')
event('Update',{id='10',attrib='m'})
assert(#b.targetList==1, 'A live prioritized item becomes a target immediately')
event('Update',{id=10,icon='no flags'})
assert(#b.targetList==0 and b.roomById['10'].attrib=='', 'Omitted flags must clear stale mobile state')
event('Update',{id=10,name='a target',attrib='m'})
event('Add',{id=11,name='other target',attrib='m'})
b.attacking=1
local selected=b.targetList[1].id
local originalRefresh=b.refreshAttackAliases
local refreshes=0
b.refreshAttackAliases=function() refreshes=refreshes+1 end
event('Update',{id=11,name='preferred target',attrib='m'})
assert(b.targetList[1].id=='11' and b.targetList[b.attacking].id==selected)
assert(b.targetList[1].name=='preferred target' and refreshes==1)
-- Rename the selected target without changing its ID: preserve its selection.
event('Update',{id=10,name='other target',attrib='m'})
assert(b.targetList[b.attacking].id==selected and b.targetList[b.attacking].name=='other target')
b.refreshAttackAliases=originalRefresh
-- Invalidating the selected target takes the standard removal/retarget path.
local originalSet=b.setTarget
local retargeted=0
b.setTarget=function() retargeted=retargeted+1;b.attacking=0 end
event('Update',{id=10,attrib='d'})
assert(retargeted==1 and #b.targetList==1 and b.targetList[1].id=='11')
b.setTarget=originalSet
-- Both confirmed contents and a pending stationary snapshot receive deltas.
snapshot({{id=11,name='preferred target',attrib='m'}})
event('Update',{id=11,attrib='md'})
assert(#b.targetList==0)
commit();assert(#b.targetList==0 and b.roomById['11'].attrib=='md')
snapshot({{id=11,name='preferred target',attrib='m'}})
event('Add',{id=12,name='a target',attrib='m'})
event('Remove',11)
commit();assert(#b.room==1 and b.roomById['12'] and not b.roomById['11'])
event('Remove',{id='12'})
event('Remove','12')
assert(#b.room==0 and #b.targetList==0, 'Duplicate removal is harmless')
-- Manual mode must remove invalid targets without adding new ones automatically.
b.configuration.manualTargetting=true
event('Add',{id=13,name='a target',attrib='m'})
assert(#b.targetList==0)
b.targetList={{id='13',name='a target',affs={}}}; b.attacking=0
event('Update',{id=13,attrib='md'})
assert(#b.targetList==0)
print('PASS: ID upserts; partial/flag-less updates; target invalidation/reactivation; renamed priorities; selected target preservation; pending snapshots; manual mode')

-- Global priorities use exact names across areas and share the ordinary room filters.
function table.contains(t, value) return table.index_of(t, value) ~= nil end
function table.is_empty(t) return next(t) == nil end
function table.size(t)
  local count = 0
  for _ in pairs(t) do count = count + 1 end
  return count
end
function cechoLink() end
function resetFormat() end
local saves = 0
b.save = function() saves = saves + 1 end

b.configuration.manualTargetting = false
local roaming = {id='20', name='a roaming denizen', attrib='m'}
local localMob = {id='21', name='a target', attrib='m'}
snapshot({localMob, roaming}); commit()
assert(#b.targetList == 1 and b.targetList[1].id == localMob.id)
b.addGlobalTarget(roaming.name)
b.addGlobalTarget(roaming.name)
assert(saves == 1 and #b.targetList == 2 and b.targetList[1].id == roaming.id)
assert(b.isPossibleTarget(roaming.name, 'unknown area'))
assert(not b.isPossibleTarget('roaming denizen', 'unknown area'))

b.configuration.priorities.a[4] = roaming.name
snapshot({localMob, roaming}); commit()
assert(#b.targetList == 2 and b.targetList[1].id == roaming.id)
b.delete('*', 1)
assert(#b.targetList == 2 and b.targetList[1].id == localMob.id)
b.addGlobalTarget(roaming.name)
gmcp.Room.Info = {num=2, area='unknown area', exits={}, ohmap=true}
snapshot({localMob, roaming}); commit()
assert(#b.targetList == 1 and b.targetList[1].id == roaming.id)
event('Update', {id=roaming.id, attrib='md'})
assert(#b.targetList == 0)
event('Update', {id=roaming.id, attrib='m'})
assert(#b.targetList == 1)
b.delete('*', 1)
assert(#b.targetList == 0 and not b.isPossibleTarget(roaming.name))
print('PASS: saved global priorities, exact names, local overlap, unknown areas, room deltas, and removal')

-- Run the packaged IH link code with captured callbacks, without sending IH.
local xml = assert(io.open('Bashing.xml'))
local trigger = assert(xml:read('*a'):match('<name>Parse Entity</name>%s*<script>(.-)</script>'))
xml:close()
local parseEntity = assert((loadstring or load)(trigger:gsub('&lt;', '<'):gsub('&gt;', '>')))
local function ihLink(name)
  local label, click
  local originalLink = cechoLink
  cechoLink = function(text, callback) label, click = text, callback end
  matches = {nil, name}
  parseEntity()
  assert(type(click) == 'function')
  cechoLink = originalLink
  return label, click
end

b.addGlobalTarget(roaming.name)
for _, area in ipairs({'unconfigured IH area', 'configured IH area'}) do
  gmcp.Room.Info = {num=2, area=area, exits={}, ohmap=true}
  if area == 'configured IH area' then
    b.configuration.priorities[area] = {localMob.name}
  end
  local label, click = ihLink(roaming.name)
  assert(label:find('+', 1, true), 'IH can add a global target to the area')
  click()
  assert(b.isAreaTarget(roaming.name, area))
  label, click = ihLink(roaming.name)
  assert(label:find('-', 1, true), 'IH shows removal for the area entry')
  click()
  assert(not b.isAreaTarget(roaming.name, area) and b.isPossibleTarget(roaming.name, area))
end
b.delete('*', 1)

local function visit(num, area, items)
  gmcp.Room.Info = {num=num, area=area, exits={}, ohmap=true}
  snapshot(items)
  commit()
end

-- Promote a denizen already cached at a lower area priority while away.
visit(30, 'a', {localMob, roaming})
assert(b.targetList[1].id == localMob.id)
visit(31, 'empty area', {})
b.addGlobalTarget(roaming.name)
visit(30, 'a', {localMob, roaming})
assert(b.targetList[1].id == roaming.id, 'Revisiting a room applies current global priority')

local second = {id='22', name='another roaming denizen', attrib='m'}
local third = {id='23', name='a third roaming denizen', attrib='m'}
b.addGlobalTarget(second.name)
b.addGlobalTarget(third.name)
event('Add', second)
event('Add', third)
assert(b.targetList[1].id == roaming.id and b.targetList[2].id == second.id)

b.attacking = 1
b.shuffleDown('*', 2)
assert(b.targetList[2].id == third.id and b.targetList[3].id == second.id)
b.shuffleUp('*', 3)
assert(b.targetList[2].id == second.id and b.targetList[3].id == third.id)

-- Raising a waiting target above the active one changes its configured priority,
-- but keeps it queued behind the active fight.
b.shuffleUp('*', 2)
assert(b.configuration.priorities['*'][1] == second.name)
assert(b.attacking == 1 and b.targetList[1].id == roaming.id)
assert(b.targetList[2].id == second.id)

gmcp.IRE = {Target = {Info = {id = roaming.id}}}
local oldSendGMCP = sendGMCP
local selectedCommand
sendGMCP = function(command) selectedCommand = command end
event('Remove', roaming.id)
sendGMCP = oldSendGMCP
assert(b.targetList[b.attacking].id == second.id)
assert(selectedCommand == 'IRE.Target.Set "' .. second.id .. '"')
print('PASS: area-only IH links, cached priorities, and global reorder and handoff during combat')

local localSecond = {id='24', name='another area denizen', attrib='m'}
local localThird = {id='25', name='a third area denizen', attrib='m'}
b.attacking = 0
b.configuration.priorities.a = {localMob.name, localSecond.name, localThird.name}
b.configuration.priorities.b = {localMob.name, localSecond.name, localThird.name}
visit(40, 'a', {localMob, localSecond, localThird})
b.attacking = 1

b.shuffleUp('b', 3)
assert(b.targetList[2].id == localSecond.id, 'Editing another area leaves the current queue intact')
b.shuffleUp('a', 3)
assert(b.targetList[2].id == localThird.id and b.targetList[3].id == localSecond.id)
b.shuffleUp('a', 2)
assert(b.configuration.priorities.a[1] == localThird.name)
assert(b.attacking == 1 and b.targetList[1].id == localMob.id)
assert(b.targetList[2].id == localThird.id)

gmcp.IRE.Target.Info.id = localMob.id
sendGMCP = function(command) selectedCommand = command end
event('Remove', localMob.id)
sendGMCP = oldSendGMCP
assert(b.targetList[b.attacking].id == localThird.id)
assert(selectedCommand == 'IRE.Target.Set "' .. localThird.id .. '"')
print('PASS: area reorder and handoff during combat')

local active = {id='26', name='active area denizen', attrib='m'}
local promoted = {id='27', name='promoted area denizen', attrib='m'}
local arrival = {id='28', name='arriving area denizen', attrib='m'}
b.attacking = 0
b.configuration.priorities.a = {arrival.name, active.name, promoted.name}
visit(50, 'a', {active, promoted})
b.attacking = 1
gmcp.IRE.Target.Info.id = active.id

b.addGlobalTarget(promoted.name)
assert(b.targetList[b.attacking].id == active.id and b.targetList[2].id == promoted.id)
event('Add', arrival)
assert(b.targetList[b.attacking].id == active.id, 'Arrival preserves the active fight')
assert(b.targetList[2].id == promoted.id and b.targetList[3].id == arrival.id,
  'Arrival must be ranked against the waiting queue')

sendGMCP = function(command) selectedCommand = command end
event('Remove', active.id)
sendGMCP = oldSendGMCP
assert(b.targetList[b.attacking].id == promoted.id)
assert(selectedCommand == 'IRE.Target.Set "' .. promoted.id .. '"')
print('PASS: promoted waiting target precedes a later arrival at handoff')
