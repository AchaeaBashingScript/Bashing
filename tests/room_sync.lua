-- Full core, all transport mocked.
local events = {}
local promptCallback
function send() error('Unexpected game command') end
function sendGMCP() error('Unexpected GMCP request') end
function tempRegexTrigger() return 1 end
function tempTimer() return 1 end
function tempPromptTrigger(callback)
 assert(not promptCallback)
 promptCallback=callback
 return 1
end
function killTrigger() promptCallback=nil end
function raiseEvent(...) events[#events+1]={...} end
function echo() end
function cecho() end
function getMudletHomeDir() return '/nonexistent-mudlet-test' end
function getRoomExits() return {} end
io.exists=function() return false end
function table.index_of(t,v) for i,x in ipairs(t) do if x==v then return i end end end
function table.n_intersection(a,b)
 local out={};for _,v in ipairs(a) do for _,w in ipairs(b) do if v==w then out[#out+1]=v;break end end end;return out
end
gmcp={Room={},Char={Items={},Vitals={hp='100'}}}
dofile('script.lua')
local b=keneanung.bashing
b.configuration.enabled=true
b.configuration.priorities={a={'a target'},b={'b target'},c={'c target'}}
b.seenDenizen=function() end
local function list(items,location)
 gmcp.Char.Items.List={location=location or 'room',items=items}
 b.roomItemCallback('gmcp.Char.Items.List')
end
local function room(id,area)
 gmcp.Room.Info={num=id,area=area,exits={},ohmap=true}
 b.roomMessageCallback()
end
local a={id='1',name='a target',attrib='m'}
local bb={id='2',name='b target',attrib='m'}
local c={id='3',name='c target',attrib='m'}
list({a}); assert(#b.room==0 and #events==0)
room(1,'a'); assert(b.targetList[1].id=='1')
local oldList=b.targetList; local n=#events
list({bb}); assert(b.targetList==oldList and #events==n)
-- An inventory List cannot overwrite the pending room snapshot.
list({{id='99',name='inventory item'}},'inv')
room(2,'b'); assert(b.targetList[1].id=='2')
-- Verify the old room's cache retained its actual targets.
local store
for i=1,15 do local name,v=debug.getupvalue(b.roomMessageCallback,i);if name=='roomTargetStore' then store=v end end
assert(store[1].targetList==oldList and store[1].targetList[1].id=='1')
list({c}); room(3,'c')
list({a}); room(1,'a')
assert(b.targetList[1].id=='1', 'Consecutive movement pairs need no timer')
-- A prompt after movement must not replay the consumed snapshot.
n=#events
promptCallback()
assert(not promptCallback and #events==n and b.targetList[1].id=='1')
-- A stationary list can still be consumed by same-room Info before the prompt.
oldList=b.targetList;n=#events
list({}); assert(b.targetList==oldList and #events==n)
room(1,'a'); assert(#b.targetList==0)
-- A changed location without a fresh room list cannot reuse an old list.
list({bb});room(2,'b');room(3,'c')
assert(#b.room==0 and #b.targetList==0)
-- Same-room Info without a new list does not erase known contents.
list({a});room(1,'a');room(1,'a');assert(b.targetList[1].id=='1')
-- Accumulate room deltas in a pending stationary snapshot as well.
list({a})
gmcp.Char.Items.Remove={location='room',item={id='1'}}
b.roomItemCallback('gmcp.Char.Items.Remove')
room(1,'a');assert(#b.room==0)
-- The room stays the same when a passive kill removes one of two namesakes.
local namesake={id='4',name=a.name,attrib='m'}
list({a,namesake});room(1,'a')
assert(#b.targetList==2)
promptCallback()
list({a,namesake})
list({namesake});promptCallback()
assert(#b.targetList==1 and b.targetList[1].id=='4' and not b.roomById['1'])
assert(not promptCallback)
list({});promptCallback()
assert(not promptCallback and #b.targetList==0)
print('PASS: deferred lists; old-room cache; area priorities; inventory interleaving; rapid movement; standalone refresh; missing list; deltas')
