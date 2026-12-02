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
