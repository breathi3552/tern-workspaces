buttons['pin-folder']({root='C:/a/app'},cx)
buttons['pin-folder']({root='C:/b/app'},cx)
local a,b=reg.projects[1],reg.projects[2]
click('open='..a.id) tick()
local first=current
click('open='..b.id) tick()
assert(first~=current,'same-name projects share a session')
current.name='renamed'
events.focus({pane=focused},cx) tick()
assert(overrides.new_tab(cx) and lastLaunch.cwd=='C:/b/app','native rename lost project root')
