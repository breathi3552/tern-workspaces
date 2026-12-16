buttons['pin-folder']({root='C:/a/app'},cx)
local a=reg.projects[1]
buttons['pin-folder']({root='C:/b/APP'},cx)
assert(problem and #reg.projects==1,'duplicate project name accepted')
local function rename(p,name)
 problem=nil
 cx.prompt=function() return {next=function(_,cb) cb(name,nil,cx) end} end
 click('rename='..p.id)
end
rename(a,'  client  ')
buttons['pin-folder']({root='C:/b/app'},cx)
local b=reg.projects[2]
buttons['pin-folder']({root='c:\\A\\app\\'},cx)
assert(#reg.projects==2 and a.name=='client','adding the same path reset its name')
rename(b,' CLIENT ')
assert(problem and b.name=='app','rename overwrote an existing project name')
rename(b,'   ')
assert(problem and b.name=='app','blank project name accepted')
problem=nil
click('open='..a.id) tick()
local first=current
click('open='..b.id) tick()
assert(first~=current,'different projects share a session')
current.name='renamed'
events.focus({pane=focused},cx) tick()
assert(overrides.new_tab(cx) and lastLaunch.cwd=='C:/b/app','native rename lost project root')
local pane=panes[focused]
pane.kind='agent'
pane.busy=true
pane.running={ms=2000}
agents[1]={pane=focused,state='working'}
events.agent_state({pane=focused,new='working'},cx) tick()
assert(widget.render().tone=='accent')
agents[1].state='idle'
events.agent_finished({pane=focused,result='done'},cx) tick()
assert(widget.render().tone=='ok','completed agent still spinning')
lastLaunch=nil
click('new-term='..a.id)
assert(current==first and lastLaunch and lastLaunch.cwd=='C:/a/app','launch missed revealed session')
local shell=panes[focused]
click('resume-omp='..a.id..':abc-123')
assert(panes[focused]==shell and lastLaunch.command=='omp --resume abc-123','resume replaced shell')
panes[88]={pane=88,tab=focused,block='tern.canvas',title='Projects'}
canvases[1]={pane=88,owner='other'}
click('refresh-all')
assert(panes[88],'closed another plugin canvas')
tern.process.run=function(_,_,cb) cb({status=1,stderr='missing Node'},cx) end
events.pane_closed({pane=777},cx) tick()
assert(problem,'scan failure not reported on close')
tern.process.run=function(_,_,cb) cb({status=0,stdout='{}'},cx) end
tern.json.decode=function() return {byCwd={['c:/b/app']={{id='distinct',title='Same title'}}}} end
pane.title='Same title'
canvases[2]={pane=99,owner='tern-workspaces'}
panes[99]={pane=99,tab=focused,kind='canvas'}
click('refresh-all')
assert(find(view,'h-'..b.id..'-distinct'),'same title hid distinct session')
local get,set=tern.kv.get,tern.kv.set
tern.kv.get=function() error('read error') end
local previous=reg
local ok=pcall(buttons['pin-folder'],{root='C:/lost'},cx)
assert(not ok and reg==previous,'failed read overwrote projects')
tern.kv.get=get
tern.kv.set=function() error('write error') end
assert(not pcall(click,'toggle='..a.id),'failed save reported success')
tern.kv.set=set
click('click','main.projects.prow-'..b.id..'.pl-'..b.id..'.p-'..b.id)
assert(current.name=='renamed','node-only tap failed')
click('click','main.menu','open='..a.id)
assert(current==first,'value-only tap failed')
cx.pick=function(_,opts) return {next=function(_,cb) cb({id='__manual__'},nil,cx) end} end
cx.prompt=function() return {next=function(_,cb) cb('C:/remote',nil,cx) end} end
click('add-project')
assert(reg.projects[3] and reg.projects[3].cwd=='C:/remote','remote path not added')
agents[2]={pane=first.id,state='waiting_input'}
agents[1].state='working'
events.agent_state({pane=pane.pane,new='working'},cx) tick()
local summary=widget.render().text
assert(summary:find('!1') and summary:find('●1'),'widget hid concurrent activity')
cx.pick=function(_,opts) return {next=function(_,cb) cb({id=b.id},nil,cx) end} end
commands.switch_project(cx)
assert(current.name=='renamed','switch picker did not activate selected project')
cx.pick=function(_,opts) return {next=function(_,cb) cb(opts.items[1],nil,cx) end} end
buttons.history({root='C:/b/app'},cx)
assert(lastLaunch.command=='omp --resume distinct','Files history used wrong folder')
agents[2]=nil
if a.expanded==false then click('toggle='..a.id) end
panes[99].tab=focused
shell.kind='terminal'
shell.program='bash'
events.focus({pane=focused},cx) tick()
local row=find(view,'pane-'..first.id)
assert(row and row.icon=='terminal','terminal omitted from live tree')
local normalRun=tern.process.run
tern.kv.get=function() error('temporary KV failure') end
pcall(events.pane_closed,{pane=222},cx)
tern.kv.get=get
problem=nil
tern.process.run=function() error('launch failed') end
pcall(events.pane_closed,{pane=222},cx)
tern.process.run=function(_,_,cb) cb({status=1,stderr='retry failed'},cx) end
events.pane_closed({pane=222},cx)
assert(problem=='History scan failed','scanner stayed locked')
tern.process.run=normalRun
lastLaunch=nil
buttons.history({root='C:/other'},cx)
assert(lastLaunch==nil,'Files resumed an unrelated project')
local records={{id='live',title='Open'}}
for i=1,25 do table.insert(records,{id='s'..i,title='topic'}) end
reg.pinned_ids={'s25'}
agents[1].command='omp --resume live'
tern.json.decode=function() return {byCwd={['c:/b/app']=records}} end
click('refresh-all')
local picked
cx.pick=function(_,opts) picked=opts.items return {next=noop} end
buttons.history({root=b.cwd},cx)
assert(picked[1].id=='s25' and picked[2].id=='s1','picker ignored pins or included live sessions')
local native=create(nil,{name='native',cwd='C:/native'})
buttons['pin-folder']({root='C:/native'},cx)
assert(overrides.new_tab(cx) and lastLaunch.cwd=='C:/native','current folder not bound')
click('open='..reg.projects[4].id)
assert(current==native,'opening added folder duplicated session')
click('new-agent='..reg.projects[4].id)
local id=lastLaunch.command:match('^omp %-%-session%-id ([%x%-]+)$')
assert(id and #id==36,'new agent lacks an explicit identity')
agents[1].command=lastLaunch.command
records[1].id=id
buttons.history({root=b.cwd},cx)
assert(picked[2].id=='s1','new agent appeared in closed history')
problem=nil
tern.json.decode=function() return {byCwd={},skipped=1} end
click('refresh-all')
assert(problem=='Incomplete OMP history','partial scan hidden')
