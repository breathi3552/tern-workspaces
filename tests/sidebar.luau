-- Model the desktop canvas list and the widget bar dispatching a click.
local now, nextPane = 0, 100
tern.now=function() return now end
cx.canvas.open=function(_,opts)
 nextPane+=1
 panes[nextPane]={pane=nextPane,tab=panes[opts.target].tab,kind='canvas',title=opts.title}
 canvases[nextPane]={pane=nextPane,owner='tern-workspaces'}
 return nextPane
end
cx.layout.close=function(_,id)
 panes[id],canvases[id]=nil,nil
 events.pane_closed({pane=id},cx)
end
local function sidebar()
 for id in canvases do
  if panes[id].tab==panes[focused].tab and panes[id].title=='Projects' then return id end
 end
end
local function clickWidget()
 local command=widget.render().command:match('^plugin%.tern%-workspaces%.(.+)$')
 commands[command](cx)
 tick()
end

events.window_start(cx) tick()
assert(sidebar(),'first launch suppressed the default sidebar')
now=1000
cx.layout:close(sidebar())
events.focus({pane=focused,tab=1},cx) tick()
assert(not sidebar(),'Projects reopened after native close')
events.window_start(cx) tick()
assert(not sidebar(),'startup ignored the hidden preference')
clickWidget()
assert(sidebar(),'first widget click did not reopen Projects')
clickWidget()
assert(not sidebar(),'second widget click did not hide Projects')
clickWidget()
assert(sidebar(),'rapid reopen was suppressed')

-- Tern reports a closed tab before its panes. This isn't a sidebar dismissal.
local first=sidebar()
create(nil,{name='next',cwd='C:/next'})
events.tab_created({tab=2},cx) tick()
local second=sidebar()
assert(second and second~=first,'new tab missing sidebar')
events.tab_closed({tab=1},cx)
tabs[1]=nil
cx.layout:close(first)
cx.layout:close(1)
tick()
assert(sidebar()==second,'closing a tab hid Projects in the remaining tab')
