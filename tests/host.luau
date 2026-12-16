local reg = {projects={}}
local sidebarState
local sessions, panes, tabs, agents, canvases = {}, {}, {}, {}, {}
local current, focused, view, widget, lastLaunch, problem
local events, commands, overrides, buttons, timers = {}, {}, {}, {}, {}
local function noop() end
local function create(_,opts)
 local id=#sessions+1
 if current then current.current=false end
 current={id=id,name=opts.name,host=1,current=true,tabs=1}
 sessions[id]=current
 tabs[id]={id=id,session=id}
 panes[id]={pane=id,tab=id,kind='terminal',program='bash',title='Shell',cwd=opts.cwd,at_prompt=true}
 focused=id
 return current
end
local cx={sessions={list=function() return sessions end,current=function() return current end,create=create,switch=function(_,id) current.current=false current=sessions[id] current.current=true focused=id end},
 session={panes=function() return panes end,tabs=function() return tabs end,focused=function() return focused end,tab_of=function(_,id) return panes[id] and panes[id].tab end,pane=function(_,id) return panes[id] end},
 layout={new_tab=function(_,opts) lastLaunch=opts return 90 end,split=function(_,id,dir,opts) lastLaunch=opts return 90 end,focus=noop,close=function(_,id) panes[id]=nil end},
 canvas={list=function() return canvases end,open=function(_,opts) view=opts.view return 99 end,set=function(_,id,opts) view=opts.view end},
 agents={list=function() return agents end},toast=function(_,level,title) if level=='error' then problem=title end end}
local function node(kind,opts,children) opts.children=children opts.kind=kind return opts end
local tern={runtime={os='windows'},plugin={dir='.',data='.'},getenv=function() return 'C:/home' end,now=function() return 5000 end,
 kv={get=function(k) if k=='registry:v1' then return reg elseif k=='sidebar:v1' then return sidebarState end end,
 set=function(k,v) if k=='registry:v1' then reg=v elseif k=='sidebar:v1' then sidebarState=v end end},
 ui={node=node,button=node,text=function() return {} end,span=noop},chrome={widget=function(_,w) widget=w end,window_title=noop,refresh=noop},files={button=function(b) buttons[b.id]=b.run end},log={warn=noop},css=noop,
 on=function(k,f) events[k]=f end,override=function(k,f) overrides[k]=f end,command=function(c) commands[c.id]=c.run end,
 timer=function(_,f) local t={run=f,cancel=function(self) self.run=noop end} table.insert(timers,t) return t end,
 process={run=function(_,_,cb) cb({status=0,stdout="{}"},cx) end},json={decode=function() return {byCwd={}} end}}
local function tick() local batch=timers timers={} for _,t in batch do t.run(cx) end end
local function click(action,nodeId,value) return events.canvas_action({owner='tern-workspaces',act=action,node=nodeId,value=value},cx) end
local function find(n,key) if n.key==key then return n end for _,v in n.children or {} do local hit=find(v,key) if hit then return hit end end end
create(nil,{name='start',cwd='C:/'})
