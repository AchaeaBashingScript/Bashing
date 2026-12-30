dofile('tests/room_sync.lua')
local b = keneanung.bashing
local requests = {}
function sendGMCP(message) requests[#requests + 1] = message end
b.setAlias = function() end
gmcp.IRE = {Target={Info={id='10'}}}
gmcp.Char.Status = {target='None'}

local function snapshot(items)
  gmcp.Char.Items.List = {location='room', items=items}
  b.roomItemCallback('gmcp.Char.Items.List')
  b.roomMessageCallback()
end
local function delta(kind, item)
  gmcp.Char.Items[kind] = {location='room', item=item}
  b.roomItemCallback('gmcp.Char.Items.' .. kind)
end

local wolf = {id=10, name='a grey wolf', attrib='m'}
local loyal = {id=11, name='a loyal wolf', attrib='mx'}
local items = {loyal, {id=12,name='a dead wolf',attrib='md'},
  {id=13,name='a wolf statue'}, {id=14,name='a wolf pelt',attrib='t'}, wolf}
b.configuration.priorities.a = nil
snapshot(items)
assert(#b.targetList == 0)
target = 'WoLf'
assert(b.setTarget() and requests[1] == 'IRE.Target.Set "10"')
assert(#b.targetList == 1 and not b.configuration.priorities.a)
delta('Add', {id=15,name='a fox',attrib='m'})
snapshot(items)
assert(#requests == 1 and b.targetList[b.attacking].id == '10')

b.configuration.priorities.a = {'a fox','a hare'}
delta('Add', {id=15,name='a fox',attrib='m'})
delta('Update', {id=15,name='a hare',attrib='m'})
assert(#b.targetList == 2 and b.targetList[b.attacking].id == '10')
delta('Update', {id=10,attrib='md'})
assert(b.targetList[b.attacking].id == "15" and requests[#requests] == 'IRE.Target.Set "15"')
b.clearTarget()
delta('Remove', 15)
assert(#b.targetList == 0)
target = nil
gmcp.Char.Status.target = 'wolf'
b.configuration.targetLoyals = true
assert(b.setTarget() and b.targetList[1].id == '11')
b.clearTarget()
b.save = function() end
table.contains = table.index_of
b.addPossibleTarget(loyal.name)
assert(b.configuration.priorities.a[3] == loyal.name and #b.targetList == 1)
print('PASS: fallback selection, room updates, loyal filtering and priority learning')

-- A cached fallback must not become an automatic target on a return visit.
snapshot({wolf})
target = 'grey'
assert(b.setTarget())
b.clearTarget()
gmcp.Room.Info.num = 2
snapshot({})
gmcp.Room.Info.num = 1
snapshot({wolf})
assert(#b.targetList == 0)
b.systems.none.stopAttack = function() end
gmod = {disableModule=function() end}
gmcp.Char.Status.target = ''
target = nil
assert(not b.setTarget() and #b.targetList == 0)
target = '.'
assert(not b.setTarget() and #b.targetList == 0)
print('PASS: cached fallback expiry and literal matching')
