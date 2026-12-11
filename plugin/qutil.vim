" vim: set sw=2 ts=2 sts=2 foldmethod=marker:

if exists(':Old')
  finish
endif

""""""""""""""""""""""""""""""""""""""Custom quickfix""""""""""""""""""""""""""""""""""""""" {{{
function! qutil#CreateCommandQuickfix(lines, name, cmd)
  if len(a:lines) <= 0
    echo "No entries"
    return -1
  endif
  call qutil#CloseQuickfix()

  " Keeps init#CustomBottomBuffer's bufhidden=wipe: closing the window wipes
  " the buffer, which frees the name for the next list built under it.
  let nr = init#CustomBottomBuffer(a:name, a:lines)
  " As tall as the native list copen makes
  resize 10
  call setbufvar(nr, '&modifiable', v:true)
  setlocal cursorline
  exe "nnoremap <silent> <buffer> <CR> :" .. a:cmd .. '<CR>'
  let b:custom_quickfix = 1
  let b:custom_quickfix_cmd = a:cmd
  return nr
endfunction

" Custom quickfixes do not survive being closed, so there is only the native
" list to reopen.
function! qutil#RestoreQuickfix()
  if empty(getqflist())
    echo "No quickfix"
    return
  endif
  copen
endfunction

function! qutil#CreateCustomQuickfix(lines, name, cb, ...)
  let Cb = function(a:cb, a:000)
  let cmd = "call " .. string(Cb) .. "()"
  return qutil#CreateCommandQuickfix(a:lines, a:name, cmd)
endfunction

" Per-entry payload, one element per line. Kept aligned with the buffer lines
" across quickfix filtering (see s:CustomQuickfixFilter).
function! qutil#SetLineData(nr, data)
  call setbufvar(a:nr, 'qutil_line_data', a:data)
endfunction

function! qutil#GetLineData()
  return getbufvar(bufnr(), 'qutil_line_data', [])[line('.') - 1]
endfunction

" Walking a custom list is free; activating what it lands on is not, so only
" that half waits for permission. Pass a command to activate with something
" cheaper than <CR> does.
function! qutil#AllowStep(nr, ...)
  call setbufvar(a:nr, 'custom_quickfix_step',
        \ get(a:000, 0, getbufvar(a:nr, 'custom_quickfix_cmd', '')))
endfunction

" The custom half of [c/]c. There is no native idx to advance, so land in the
" list and move the cursor, which is this kind of list's idea of an idx. Lists
" that asked for it also get their <CR> pressed on the way past. Returns whether
" the custom list took the motion, which a visible one always does: the native
" list underneath is not what they are looking at.
function! qutil#NextItem(dir)
  let winids = qutil#GetQuickfixWins()
  if empty(winids)
    return v:false
  endif
  let winid = winids[0]
  let bufnr = winbufnr(winid)
  if !getbufvar(bufnr, 'custom_quickfix', v:false)
    return v:false
  endif

  let last = line('$', winid)
  let lnum = line('.', winid)
  if a:dir == "next"
    let lnum += 1
  elseif a:dir == "prev"
    let lnum -= 1
  elseif a:dir == "first"
    let lnum = 1
  elseif a:dir == "last"
    let lnum = last
  endif
  " Like :cnext at the end of the list: stop, do not wrap.
  if lnum < 1 || lnum > last
    return v:true
  endif

  " Landing in the window makes the step below the exact <CR> they would have
  " pressed, so one doing 'wincmd p' returns them where they came from. Without
  " a step it leaves them in the list, with <CR> theirs to press.
  call win_gotoid(winid)
  exe lnum
  let step = getbufvar(bufnr, 'custom_quickfix_step', '')
  if !empty(step)
    exe step
  endif
  return v:true
endfunction

function! qutil#CreateOneShotQuickfix(lines, name, cb, ...)
  if len(a:lines) == 1
    let Cb = function(a:cb, a:000)
    call Cb(a:lines[0])
    return -1
  endif
  return qutil#CreateCustomQuickfix(a:lines, a:name, '<SID>OneShotQuickfix', a:cb, a:000)
endfunction

function s:OneShotQuickfix(cb, args)
  let entry = getline('.')
  quit
  let Partial = function(a:cb, a:args)
  call Partial(entry)
endfunction

""""""""""""""""""""""""""""""""""""""Custom quickfix""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Lazy quickfix""""""""""""""""""""""""""""""""""""""" {{{
" A native quickfix whose entries are scheme://key buffers, filled on the jump to
" them. Items are #{key: "SW-5310", text: "[Backlog] fix it", data: <anything>}.
" Render(name, data) returns the text as lines or as one string, and runs with the
" buffer current, so it can setlocal whatever it wants on top.
"
" The renderer goes in the list's context and every payload in its own entry, so
" nothing outlives the list.
function! qutil#SetLazyQuickfix(items, title, scheme, Render)
  if a:scheme !~# '^\a\w*$'
    throw "Bad lazy quickfix scheme: " .. a:scheme
  endif
  exe printf("augroup qutil_%s", a:scheme)
  autocmd!
  exe printf('autocmd BufReadCmd %s://* call s:ReadLazy()', a:scheme)
  exe printf('autocmd BufWriteCmd %s://* echo "%s are read only!"', a:scheme, a:title)
  augroup END

  let items = map(copy(a:items), printf('#{filename: "%s://" .. v:val.key, lnum: 1,
        \ text: get(v:val, "text", v:val.key), user_data: get(v:val, "data", #{})}', a:scheme))
  call qutil#SetQuickfix(items, a:title, #{context: #{render: a:Render}})
endfunction

" No buftype: a quickfix jump only reuses a window whose buffer has an empty one,
" anything else opens a split per jump.
function! s:ReadLazy()
  setlocal bufhidden=hide noswapfile modifiable
  let ctx = getqflist(#{context: 1})['context']
  let Render = type(ctx) == v:t_dict ? get(ctx, "render", v:null) : v:null
  let entries = filter(getqflist(), 'v:val.bufnr == bufnr()')
  if Render is v:null || empty(entries)
    call setline(1, printf("%s is not in the quickfix anymore.", expand("<afile>")))
  else
    let lines = Render(expand("<afile>"), get(entries[0], "user_data", #{}))
    " A line holding a newline would land in the buffer as a NUL.
    let lines = type(lines) == v:t_string ? [lines] : lines
    call setline(1, flattennew(map(copy(lines), 'split(v:val, "\n", v:true)')))
  endif
  setlocal nomodified nomodifiable readonly
endfunction
""""""""""""""""""""""""""""""""""""""Lazy quickfix""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Functions""""""""""""""""""""""""""""""""""""""" {{{
function! s:IsQuickfix(_, w)
  if a:w['tabnr'] != tabpagenr()
    return v:false
  endif
  if a:w['loclist']
    return v:false
  endif
  
  if a:w['quickfix']
    return v:true
  endif
  let bufnr = winbufnr(a:w['winid'])
  return getbufvar(bufnr, 'custom_quickfix', v:null)
endfunction

function! qutil#GetQuickfixWins()
  let wininfos = filter(getwininfo(), function('s:IsQuickfix'))
  return map(wininfos, 'v:val.winid')
endfunction

function! qutil#IsQuickfixOpen()
  return !empty(qutil#GetQuickfixWins())
endfunction

function! qutil#IsQuickfix()
  let matches = qutil#GetQuickfixWins()
  return !empty(filter(matches, 'v:val == win_getid()'))
endfunction

function! qutil#CloseQuickfix()
  for winid in qutil#GetQuickfixWins()
    call nvim_win_close(winid, v:false)
  endfor
endfunction

function! qutil#SetQuickfix(items, title, ...)
  if len(a:items) <= 0
    echo "No entries"
    return
  endif
  if type(a:items[0]) == type(#{})
    let items = a:items
  else
    let items = map(a:items, "#{filename: v:val}")
  endif
  " Close special quickfix windows
  call qutil#CloseQuickfix()

  let opts = get(a:000, 0, #{})
  if has_key(opts, 'oneshot') && len(items) == 1
    let item = items[0]
    if has_key(item, 'bufnr') && bufnr() != item.bufnr
      exe "buffer " . item.bufnr
    elseif has_key(item, 'filename') && bufnr() != bufnr(item.filename)
      exe "edit " . item.filename
    endif
    if has_key(item, 'lnum')
      exe item.lnum
    endif
    if has_key(item, 'col')
      exe printf("normal %d|", item.col)
    endif
  else
    if has_key(opts, 'dir')
      copen
      exe "lcd " .. opts['dir']
    endif
    const action = has_key(opts, 'replace') ? 'r' : ' '
    let props = #{title: a:title, items: items}
    if has_key(opts, 'context')
      let props['context'] = opts['context']
    endif
    call setqflist([], action, props)
    if has_key(opts, 'hide')
      cclose
      cc 1
    else
      copen
    endif
  endif
endfunction

function! qutil#MapQuickfix(Cb)
  let winids = qutil#GetQuickfixWins()
  if empty(winids)
    return []
  endif
  let bufnr = winbufnr(winids[0])
  let is_custom = getbufvar(bufnr, 'custom_quickfix', v:null)

  if is_custom
    return map(getbufline(a:bufnr, 1, '$'), 'a:Cb(#{text: v:val})')
  else
    return map(getqflist(), 'a:Cb(v:val)')
  endif
endfunction

function! qutil#FilterQuickfix(Cb)
  let winids = qutil#GetQuickfixWins()
  if empty(winids)
    return []
  endif
  let bufnr = winbufnr(winids[0])
  let is_custom = getbufvar(bufnr, 'custom_quickfix', v:null)

  if is_custom
    let lines = filter(getbufline(bufnr, 1, '$'), 'a:Cb(#{text: v:val})')
    call nvim_buf_set_lines(bufnr, 0, -1, v:false, lines)
  else
    let list = getqflist(#{items: 1, title: 1})
    let list = filter(list.items, 'a:Cb(v:val)')
    call setqflist([], ' ', list)
  endif
endfunction

function! qutil#DropInQuickfix(items, title)
  return qutil#SetQuickfix(a:items, a:title, #{oneshot: v:true})
endfunction

function! qutil#LoadQuickfix(items, title)
  return qutil#SetQuickfix(a:items, a:title, #{oneshot: v:true, hide: v:true})
endfunction

function! qutil#FileFilter(list, str, ...)
  let opts = get(a:000, 0, #{})
  let items = copy(a:list)

  if has_key(opts, 'basename')
    let items = map(items, 'fnamemodify(v:val, ":t")')
  endif
  if has_key(opts, 'component')
    let items = flatten(map(items, 'split(fnamemodify(v:val, ":p"), "/")'))
    let exclude = ["home", $USER]
    let items = filter(items, "index(exclude, v:val) < 0")
  endif
  if has_key(opts, 'unique')
    let items = uniq(sort(items))
  endif
  if has_key(opts, 'sort')
    let items = map(items, '[stridx(v:val, a:str), v:val]')
    call filter(items, 'v:val[0] >= 0')
    call sort(items)
    let items = map(items, 'v:val[1]')
  else
    let items = filter(items, "stridx(v:val, a:str) >= 0")
  endif
  return items
endfunction

function! qutil#BasenameFilter(list, str, ...)
  let opts = get(a:000, 0, #{})
  let ret = []
  for item in a:list
    let b = fnamemodify(item, ":t")
    if has_key(opts, 'oneshot') && b ==# a:str
      return [item]
    endif
    if stridx(b, a:str) >= 0
      call add(ret, item)
    endif
  endfor
  return ret
endfunction

function! qutil#FileCompletionPass(list, arg)
  return qutil#FileFilter(a:list, a:arg, #{basename: 1, sort: 1, unique: 1})
endfunction

function! qutil#ComponentCompletionPass(list, arg)
  return qutil#FileFilter(a:list, a:arg, #{component: 1, sort: 1, unique: 1})
endfunction

function! qutil#CommandPass(list, arg)
  return qutil#BasenameFilter(a:list, a:arg, #{oneshot: 1})
endfunction

function! qutil#AddLinePreview(list)
  for item in a:list
    if has_key(item, 'bufnr')
      let text = getbufline(item.bufnr, item.lnum)
      if !empty(text)
        let item['text'] = text[0]
      endif
    endif
  endfor
  return a:list
endfunction
""""""""""""""""""""""""""""""""""""""Functions""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Old""""""""""""""""""""""""""""""""""""""" {{{
function! s:GetOldFiles(bang)
  let files = filter(deepcopy(v:oldfiles), "filereadable(v:val)")
  if !empty(a:bang)
    let dir = getcwd()
    let ncmp = len(dir) - 1
    call filter(files, 'v:val[:ncmp] == dir')
  endif
  return files
endfunction

function! qutil#OldCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let idx = stridx(a:CmdLine, "!")
  let bang = idx > 0 && idx <= 3 ? "!" : ""
  return s:GetOldFiles(bang)->qutil#FileFilter(a:ArgLead, #{basename: 1})
endfunction

command -nargs=? -bang -complete=customlist,qutil#OldCompl Old call s:GetOldFiles("<bang>")->qutil#CommandPass(<q-args>)->qutil#DropInQuickfix("Old")
""""""""""""""""""""""""""""""""""""""Old""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Cdelete""""""""""""""""""""""""""""""""""""""" {{{
function! s:DeleteQfEntries(a, b)
  let view = winsaveview()
  let qflist = filter(getqflist(), {i, _ -> i+1 < a:a || i+1 > a:b})
  call qutil#SetQuickfix(qflist, 'Cdelete')
  call winrestview(view)
endfunction

autocmd FileType qf command! -buffer -range Cdelete call <SID>DeleteQfEntries(<line1>, <line2>)
""""""""""""""""""""""""""""""""""""""Cdelete""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""JumpList""""""""""""""""""""""""""""""""""""""" {{{
function! s:OpenJumpList()
  let jl = deepcopy(getjumplist())
  let entries = jl[0]
  let idx = jl[1]

  for i in range(len(entries))
    if !bufloaded(entries[i]['bufnr'])
      let entries[i] = #{text: "Not loaded", valid: 0}
    else
      let lines = getbufline(entries[i]['bufnr'], entries[i]['lnum'])
      if len(lines) > 0
        let entries[i]['text'] = lines[0]
      endif
    endif
  endfor

  call setqflist([], 'r', {'title': 'Jump', 'items': entries})
  " Open quickfix at the relevant position
  if idx < len(entries)
    exe "keepjumps crewind " . (idx + 1)
  endif
  " Keep the same window focused
  let nr = winnr()
  keepjumps copen
  exec "keepjumps " . nr . "wincmd w"
endfunction

function! s:Jump(scope)
  " Custom lists have no older/newer: their <C-o>/<C-i> walk the jumplist.
  if &buftype ==# 'quickfix'
    if a:scope == "i"
      try
        silent cnew
      catch
        echo "Hit newest list"
      endtry
    elseif a:scope == "o"
      try
        silent cold
      catch
        echo "Hit oldest list"
      endtry
    endif
    return
  endif

  " Pass 1 to normal so vim doesn't interpret ^i as a TAB (they use the same keycode of 9)
  if a:scope == "i"
    exe "normal! 1" . "\<c-i>"
  elseif a:scope == "o"
    exe "normal! 1" . "\<c-o>"
  endif

  " Refresh jump list
  if qutil#IsQuickfixOpen()
    let title = getqflist({'title': 1})['title']
    if title == "Jump"
      call s:OpenJumpList()
    endif
  endif
endfunction

nnoremap <silent> <leader>ju :call <SID>OpenJumpList()<CR>
nnoremap <silent> <c-i> :call <SID>Jump("i")<CR>
nnoremap <silent> <c-o> :call <SID>Jump("o")<CR>
""""""""""""""""""""""""""""""""""""""JumpList""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""ChangeList""""""""""""""""""""""""""""""""""""""" {{{
function s:GetChangeList()
  let list = reverse(getchangelist()[0])
  return map(list, "#{col: v:val.col, lnum: v:val.lnum, bufnr: bufnr()}")
endfunction

nnoremap <silent> <leader>ch <cmd>call <SID>GetChangeList()->qutil#AddLinePreview()->qutil#LoadQuickfix("Change")<CR>

""""""""""""""""""""""""""""""""""""""JumpList""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Modified""""""""""""""""""""""""""""""""""""""" {{{
function! s:GetModified()
  let infos = filter(getbufinfo(), "v:val.changed")
  let nrs = map(infos, "v:val.bufnr")
  let names = map(nrs, 'expand("#" . v:val . ":p")')
  return filter(names, "filereadable(v:val)")
endfunction

command! -nargs=0 Modified call s:GetModified()->qutil#DropInQuickfix("Modified")
""""""""""""""""""""""""""""""""""""""Modified""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Unique""""""""""""""""""""""""""""""""""""""" {{{
function! s:UniqueQuickfix()
  let qf = copy(getqflist())
  call map(qf, {key, value -> #{key: key, value: value}})
  let Cmp = {a, b, -> a.value['bufnr'] - b.value['bufnr']}
  call uniq(sort(qf, Cmp), Cmp)
  call sort(qf, {a, b -> a.key - b.key})
  call map(qf, 'v:val.value')
  call qutil#SetQuickfix(qf, "Unique")
endfunction

command! -nargs=0 Unique call s:UniqueQuickfix() 
""""""""""""""""""""""""""""""""""""""Unique""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Cfdo""""""""""""""""""""""""""""""""""""""" {{{
function! s:QuickfixExMap(cmd)
  let nrs = map(getqflist(), "v:val.bufnr")
  let nrs = uniq(sort(nrs))
  let oldbuf = bufnr()
  for nr in nrs
    exe "keepjumps b " . nr
    let v:errmsg = ""
    silent! exe a:cmd
    if !empty(v:errmsg)
      echom "Error in: " . bufname(nr)
      echom v:errmsg
      break
    endif
  endfor
  exe "b " . oldbuf
endfunction

command! -nargs=+ Cfdo call s:QuickfixExMap(<q-args>)
""""""""""""""""""""""""""""""""""""""Cfdo""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Repos""""""""""""""""""""""""""""""""""""""" {{{
function! s:IsGitDir(dir)
  if a:dir[-1:-1] == '/'
    " Unlikely branch
    let git_dir = a:dir[:-2]
  else
    let git_dir = a:dir
  endif
  let git_dir ..= "/.git"
  return isdirectory(git_dir)
endfunction

function! s:CacheRepos()
  " Sanity check
  if !empty($GIT_CEILING_DIRECTORIES) || !empty($GIT_WORK_TREE) || !empty($GIT_DIR)
    call nvim_echo([["Git environment variables detected (not supported)!", "WarningMsg"]], v:true, #{})
    let s:repos = []
    return
  endif

  let memo = {}
  let old = filter(deepcopy(v:oldfiles), "filereadable(v:val)")
  for file in old
    let old_subdir = file
    let subdir = fnamemodify(old_subdir, ":h")
    while subdir != old_subdir
      if !has_key(memo, subdir)
        let memo[subdir] = s:IsGitDir(subdir)
      else
        break
      endif
      let old_subdir = subdir
      let subdir = fnamemodify(subdir, ":h")
    endwhile
  endfor
  let s:repos = keys(filter(memo, 'v:val'))
endfunction

function! qutil#GetRepos()
  if !exists('s:repos')
    call s:CacheRepos()
  endif
  return copy(s:repos)
endfunction

function! qutil#ReposCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  return qutil#GetRepos()->qutil#FileCompletionPass(a:ArgLead)
endfunction

command! -bang -nargs=? -complete=customlist,qutil#ReposCompl Repos
      \ call qutil#GetRepos()->qutil#CommandPass(<q-args>)->qutil#DropInQuickfix("Repos")
""""""""""""""""""""""""""""""""""""""Repos""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""CmdCompl""""""""""""""""""""""""""""""""""""""" {{{
function! qutil#CmdCompl(cmdline)
  let complete = 'complete -C ' . shellescape(a:cmdline)
  let output = system(["/usr/bin/fish", "-c", complete])

  " Remove color codes
  let esc = 27
  let pat = printf('%c][^\\]*%c\\', esc, esc)
  let output = substitute(output, pat, "", "g")

  " Split into lines
  let output = split(output, nr2char(10))
  " Split by tab (remove completion description)
  let compl = map(output, "split(v:val, nr2char(9))[0]")
  return compl
endfunction
""""""""""""""""""""""""""""""""""""""CmdCompl""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Make""""""""""""""""""""""""""""""""""""""" {{{
function! qutil#Make(command, ...)
  if has_key(g:statusline_dict, "make") && !empty(g:statusline_dict['make'])
    return -1
  endif

  let opts = get(a:000, 0, #{})

  let command = a:command
  if empty(command)
    return init#Warn("Empty command supplied")
  endif

  " Relative paths in the output are resolved against this, so it has to be the tree the
  " command actually builds, not whichever one is being edited.
  const cwd = get(opts, "cwd", FugitiveWorkTree())

  const preview = get(opts, "preview", v:false)
  if !preview
    let g:make_error_list = []
    let job_callbacks = #{cwd: cwd,
          \ on_stdout: function("s:OnMakeStdout"),
          \ on_stderr: function("s:OnMakeStderr"),
          \ on_exit: function("s:OnMakeExit", [opts])
          \ }
    return init#Jobstart(command, job_callbacks)
  else
    call init#SmartSplit('bot')
    let id = init#Termopen(command, #{cwd: cwd, on_exit: function("s:OnMakeExit", [opts])})
    call cursor("$", 1)
    return id
  endif
endfunction

function! s:OnMakeStdout(_0, data, _1)
  for data in a:data
    let text = substitute(data, '\n', '', 'g')
    if len(text) > 0
      let m = matchlist(text, '\[ *\([0-9]\+%\)\]')
      if len(m) > 1 && !empty(m[1])
        let g:statusline_dict['make'] = 'Building ' .. m[1]
      endif
    endif
  endfor
endfunction

function! s:OnMakeStderr(_0, data, _1)
  for data in a:data
    let text = substitute(data, '\n', '', 'g')
    if len(text) > 0
      let m = matchlist(text, '\(.*\):\([0-9]\+\):\([0-9]\+\): \(.*\)')
      if len(m) >= 5
        let file = m[1]
        let lnum = m[2]
        let col = m[3]
        let text = m[4]
        if filereadable(file)
          let types = ["error:", "warning:", "required from here"]
          let matched_types = filter(types, "stridx(text, v:val) >= 0")
          if !empty(matched_types)
            let item = #{filename: file, text: text, lnum: lnum, col: col}
            call add(g:make_error_list, item)
          endif
        endif
      endif
      let m = matchlist(text, '\(.*\):\([0-9]\+\):\s*\(.*\)')
      if len(m) >= 4
        let file = m[1]
        let lnum = m[2]
        let text = m[3]
        if filereadable(file)
          let types = ["undefined reference"]
          let matched_types = filter(types, "stridx(text, v:val) >= 0")
          if !empty(matched_types)
            let item = #{filename: file, text: text, lnum: lnum}
            call add(g:make_error_list, item)
          endif
        endif
      endif
    endif
  endfor
endfunction

function! s:OnMakeExit(opts, _0, code, _1)
  if a:code == 0
    echom "Make successful!"
    if has_key(a:opts, "on_success")
      let args = get(a:opts, "args", [])
      let Cb = function(a:opts["on_success"], args)
      call Cb()
    endif
  else
    call nvim_echo([["Make failed!", "ErrorMsg"]], v:true, #{})
  endif
  if exists("g:make_error_list") && len(g:make_error_list) > 0
    call qutil#SetQuickfix(g:make_error_list, "Make")
    copen
  endif
  silent! unlet g:make_error_list
  let g:statusline_dict['make'] = ''
endfunction

""""""""""""""""""""""""""""""""""""""Make""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Mark""""""""""""""""""""""""""""""""""""""" {{{
function! s:OpenMarks(bang)
  if a:bang == "!"
    let nrs = range(1, bufnr("$"))
  else
    let nrs = [bufnr()]
  endif

  let list = []
  for i in nrs
    if buflisted(i)
      let buf_marks = getmarklist(i)
      let buf_marks = map(buf_marks, "#{bufnr: i, lnum: v:val.pos[1], col: v:val.pos[2], text: v:val.mark[1]}")
      let buf_marks = filter(buf_marks, 'v:val.text =~ "\\a"')
      let list += buf_marks
    endif
  endfor
  call qutil#SetQuickfix(list, 'Marks')
endfunction

command! -nargs=0 -bang Mark call <SID>OpenMarks("<bang>")
""""""""""""""""""""""""""""""""""""""Mark""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Cff""""""""""""""""""""""""""""""""""""""" {{{

function! s:CustomQuickfixFilter(bufnr, bang, arg)
  let mod = getbufvar(a:bufnr, '&modifiable', v:null)
  if !mod
    echo "Not modifiable!"
    return
  endif

  let expr =  'stridx(v:val, a:arg)'
  if empty(a:bang)
    let expr ..= ' >= 0'
  else
    let expr ..= ' < 0'
  endif

  " Delete non-matching lines one at a time (bottom-to-top so indices stay
  " valid). A single-line deletion shifts the extmarks below it up with their
  " lines, so surviving highlights are preserved. We clear the dropped line's
  " marks first (across all namespaces, hence -1) so they can't collapse onto
  " a surviving neighbour. Replacing the whole buffer at once would instead
  " collapse every mark toward row 0.
  let keep = map(getbufline(a:bufnr, 1, '$'), expr)
  for idx in reverse(range(len(keep)))
    if !keep[idx]
      call nvim_buf_clear_namespace(a:bufnr, -1, idx, idx + 1)
      call nvim_buf_set_lines(a:bufnr, idx, idx + 1, v:false, [])
    endif
  endfor

  " Keep any per-entry payload (see qutil#SetLineData) aligned with the surviving lines.
  let data = getbufvar(a:bufnr, 'qutil_line_data', v:null)
  if type(data) == v:t_list
    call setbufvar(a:bufnr, 'qutil_line_data', filter(data, 'keep[v:key]'))
  endif
endfunction

function! s:QuickfixFileFilter(bang, arg)
  let winids = qutil#GetQuickfixWins()
  if empty(winids)
    return
  endif
  let bufnr = winbufnr(winids[0])
  let is_custom = getbufvar(bufnr, 'custom_quickfix', v:null)

  if is_custom
    call s:CustomQuickfixFilter(bufnr, a:bang, a:arg)
  else
    " The window shows the module in place of the file name, so match either
    let expr = 'stridx(expand("#".v:val.bufnr.":p"), a:arg) >= 0'
          \ .. ' || stridx(get(v:val, "module", ""), a:arg) >= 0'
    if !empty(a:bang)
      let expr = '!(' .. expr .. ')'
    endif
    call qutil#SetQuickfix(filter(getqflist(), expr), "Cff")
  endif
endfunction

command! -nargs=1 -bang Cff call <SID>QuickfixFileFilter("<bang>", <q-args>)
""""""""""""""""""""""""""""""""""""""Cff""""""""""""""""""""""""""""""""""""""" }}}

""""""""""""""""""""""""""""""""""""""Cf""""""""""""""""""""""""""""""""""""""" {{{
function! s:QuickfixTextFilt(bang, arg)
  let winids = qutil#GetQuickfixWins()
  if empty(winids)
    return
  endif
  let bufnr = winbufnr(winids[0])
  let is_custom = getbufvar(bufnr, 'custom_quickfix', v:null)

  if is_custom
    call s:CustomQuickfixFilter(bufnr, a:bang, a:arg)
  else
    let expr = 'stridx(v:val.text, a:arg)'
    if empty(a:bang)
      let list = filter(getqflist(), expr . ' >= 0')
    else
      let list = filter(getqflist(), expr . ' < 0')
    endif
    call qutil#SetQuickfix(list, "Cf")
  endif
endfunction

command! -nargs=1 -bang Cf call <SID>QuickfixTextFilt("<bang>", <q-args>)
""""""""""""""""""""""""""""""""""""""Cf""""""""""""""""""""""""""""""""""""""" }}}
