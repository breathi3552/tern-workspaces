local function project(name,sessionName,id)
 local cwd='C:/work/'..name
 local p={id=name,key=cwd:lower(),cwd=cwd,name=name,session_name=sessionName,session_id=id,host=1}
 table.insert(reg.projects,p)
 return p
end
local app=project('app','custom',41)
local lost=project('lost','',nil)
local copied=project('copied','copied-2',5)
local conflict=project('other','',nil)
-- 旧项目重名时保留各自的目录、绑定和已有的唯一名称。
local legacy=project('second','secondary',42)
legacy.name=' APP '
local reserved=project('app (2)','',nil)
canvases[1]={pane=99,owner='tern-workspaces'}
panes[99]={pane=99,tab=1,kind='canvas'}
events.window_start(cx) tick()
assert(find(view,'p-app').role=='ps.proj-dormant')
assert(legacy.name:match('^%S.*%S$') and legacy.name:lower()~='app' and legacy.name:lower()~='app (2)','legacy name still conflicts')
assert(app.name=='app' and reserved.name=='app (2)','migration displaced an existing project')
local migrated=legacy.name

-- 第一次快照只有启动会话；恢复后 ID 改变，部分旧记录已丢失绑定。
local custom=create(nil,{name='custom',cwd=app.cwd})
local restored=create(nil,{name='lost',cwd=lost.cwd})
local original=create(nil,{name='copied',cwd=copied.cwd})
local duplicate=create(nil,{name='copied-2',cwd=copied.cwd})
local other=create(nil,{name='other',cwd='C:/unrelated'})
events.tab_created({},cx) tick()
assert(find(view,'p-app').role=='ps.proj','startup lost the custom session name')
assert(find(view,'p-lost').role=='ps.proj','empty legacy binding was not recovered')
assert(find(view,'p-other').role=='ps.proj-dormant','unrelated session hijacked the project')
click('open=lost')
assert(current==restored,'opening a restored project created '..current.name)
click('open=app')
assert(current==custom and widget.render().text=='app','custom session not recovered')
click('open=copied')
assert(current==original and sessions[5]==duplicate,'original session not restored safely')
problem=nil
click('open=other')
assert(problem and current==original and sessions[6]==other and #sessions==6,'name conflict created a suffixed session')

-- 真正关闭后仍可重建，第二次点击复用。
sessions[6]=nil
events.session_ended({session=other.id},cx) tick()
click('open=other')
local reopened=current
click('open=other')
assert(current==reopened and current~=other and current.name=='other' and panes[focused].cwd==conflict.cwd)
local secondary=create(nil,{name='secondary',cwd=legacy.cwd})
click('open=second')
assert(current==secondary and legacy.name==migrated and overrides.new_tab(cx) and lastLaunch.cwd=='C:/work/second')
click('open=app')
assert(current==custom and overrides.new_tab(cx) and lastLaunch.cwd=='C:/work/app')
