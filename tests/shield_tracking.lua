-- Run from the Bashing repository. No connection or Mudlet runtime required.
local sent, events = {}, {}
function send(command) sent[#sent+1]=command end
function sendGMCP() end
local fadePattern, fadeCallback
function tempRegexTrigger(pattern, callback) fadePattern,fadeCallback=pattern,callback; return 7 end
function tempTimer() return 1 end
function killTimer(id) assert(id == 1) end
function raiseEvent(...) events[#events+1]={...} end
function disableTrigger() end
function enableTrigger() end
function echo() end
function cecho() end
function getMudletHomeDir() return '/nonexistent-mudlet-test' end
io.exists=function() return false end
dofile('script.lua')
local b=keneanung.bashing
assert(b.shieldFadeTrigger==7 and fadePattern==[[^The magical shield surrounding (.+) fades away\.$]])
b.configuration.system='testqueue'
b.configuration['Silver Dragon']={attackStrat='adaptive',attackcommand='gut',razecommand='touch hammer',autoraze=false,autorageraze=false}
-- Set the core's class upvalue, as Char.Status would, without unrelated login work.
for i=1,30 do
 local name=debug.getupvalue(b.setAlias,i)
 if name=='class' then debug.setupvalue(b.setAlias,i,'Silver Dragon'); break end
end
local calls=0
b.attacksystem.adaptive=function(command,target)
 assert(command=='attackcommand','raze must not run the damage strategy')
 calls=calls+1
 return (b.shield and 'blast ' or 'gut ')..target.id
end
local handling=0
b.systems.testqueue={handleShield=function() handling=handling+1; b.setShield(true) end}
b.targetList={{id='123',name='a spectre',affs={}}, {id='456',name='a thug',affs={}}}; b.attacking=1
b.refreshAttackAliases(); assert(sent[1]=='setalias keneanungki gut 123')
assert(sent[2]=='setalias keneanungra touch hammer')
local prior=#sent; local priorEvents=#events
b.shielded('someone else'); assert(#sent==prior and #events==priorEvents and handling==0)
b.shielded('a spectre'); assert(b.shield and b.targetList[1].shield and handling==1)
assert(sent[#sent]=='setalias keneanungki blast 123')
assert(events[#events][1]=='keneanung.bashing.shield.changed' and events[#events][2]=='123' and events[#events][3]==true)
prior=#sent; priorEvents=#events; b.shielded('a spectre'); assert(#sent==prior and #events==priorEvents)
matches={'','a spectre'}; fadeCallback(); assert(not b.shield)
b.setShield(true,'123')
local changed,relevant=b.unshielded('123'); assert(changed and relevant and not b.shield)
assert(sent[#sent]=='setalias keneanungki gut 123')
changed,relevant=b.unshielded('456'); assert(not changed and not relevant)
-- A bypassing damage attack must not clear tracked shielding.
b.configuration.enabled=true; b.usedBalanceAttack=false
b.evaluateFlee=function() return false end
b.setShield(true,'123'); b.nextAttack()
assert(b.shield and sent[#sent]=='blast 123')
b.usedBalanceAttack=false
-- Selecting a different target must not carry its predecessor's shield state.
b.setShield(true,'123'); table.remove(b.targetList,1); b.attacking=0
gmcp={IRE={Target={Info={id='123'}}}}
b.setTarget()
assert(not b.shield and sent[#sent]=='setalias keneanungki gut 456')
b.attacking=0; changed,relevant=b.setShield(false,'123'); assert(not changed and not relevant)
b.refreshAttackAliases()
assert(sent[#sent]=='setalias keneanungra echo Bashing idle')
assert(sent[#sent-1]=='setalias keneanungki echo Bashing idle')
-- A transition without a target is safe during class/configuration startup.
b.shield=true; b.configuration['Silver Dragon']=nil; b.setShield(false)
assert(b.supportsDynamicAliases and calls>0)

local classConfig = {
  attackStrat = 'conditional', attackcommand = 'gut', razecommand = 'touch hammer', autoraze = true,
}
b.configuration['Silver Dragon'] = classConfig
local target = b.getTargetObject('789')
b.targetList = {target}
b.attacking = 1
b.attacksystem.conditional = function(command, selected)
  if command == 'attackcommand' and selected.affs.stun then return 'gut ' .. selected.id end
  return false
end
b.addDenizenAffliction(target.id, 'stun', false)
assert(sent[#sent-1] == 'setalias keneanungki gut 789')
b.removeDenizenAffliction(target.id, 'stun', true)
assert(sent[#sent] == 'setalias keneanungki echo Bashing idle')
assert(events[#events][1] == 'keneanung.bashing.afflictionLost')
local previousEvents = #events
b.removeDenizenAffliction(target.id, 'stun', true)
assert(#events == previousEvents)

b.attacking = 0
b.addDenizenAffliction(target.id, 'stun', false)
assert(target.affs.stun)
b.removeDenizenAffliction(target.id, 'stun', false)
assert(not target.affs.stun)

b.attacking = 1
b.setShield(true)
b.usedBalanceAttack = false
local previousSends = #sent
assert(b.nextAttack() == false)
assert(b.shield and target.shield and not b.usedBalanceAttack)
assert(#sent == previousSends)
print('PASS: full core load, non-none strategy aliases, configured raze, shield/fade events, duplicate/unrelated observations, target reset, startup safety')
print('PASS: declined queued attacks, affliction expiry, declined direct raze')

local delay, expiry
function tempTimer(seconds, callback)
  delay, expiry = seconds, callback
  return 1
end
b.addDenizenAffliction(target.id, 'charm', false)
assert(delay == 7 and target.affs.charm)
assert(loadstring(expiry))()
assert(not target.affs.charm)

classConfig.autorageraze = false
assert(not b.rageRaze() and b.shield)
classConfig.autorageraze = true
for i=1,20 do
  local name, skills = debug.getupvalue(b.rageRaze, i)
  if name == 'battlerageSkills' then skills[3] = {command='break %s'}; break end
end
b.rageAvailable = function(index) return index == 3 end
local broken = 0
b.systems.testqueue.brokeShield = function() broken = broken + 1 end
previousSends = #sent
assert(b.rageRaze() and sent[previousSends+1]=='break 789')
assert(not b.shield and not target.shield and broken==1 and not b.rageRaze())
b.sendRageAttack('strike %s')
assert(sent[#sent]=='strike 789' and b.usedRageAttack and delay==1)
assert(loadstring(expiry))()
assert(not b.usedRageAttack)
print('PASS: charm duration, Battlerage shieldbreaker and attack helpers')
