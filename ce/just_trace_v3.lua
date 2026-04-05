-- Crimson Desert just/perfect trace helper v3 for Cheat Engine Lua
--
-- Focus:
--   1. Observe 0x1479A2B90 (evade outer gate)
--   2. Auto-discover and trace the live virtual gate (currently seen as 0x14030ADD0)
--   3. Log the virtual gate return value (AL) on function return
--   4. Keep 0x14BACF250 only as a selector/mode observation window
--
-- Usage:
--   1. Attach CE to CrimsonDesert.exe
--   2. Run this file in Lua Engine
--   3. Reproduce:
--      - empty roll
--      - just evade
--      - normal guard
--      - perfect guard
--   4. Read the log file
--
-- Stop:
--   JUST_TRACE_V3_STOP()

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\just-trace-v3.log]],

  enable_guard_bp = true,
  enable_evade_outer_bp = true,
  auto_bp_evade_virtual = true,

  guard_hit_limit = 120,
  evade_outer_hit_limit = 120,
  evade_virtual_entry_limit = 120,
  evade_virtual_return_limit = 120,
}

local ADDR = {
  guard = getAddress('CrimsonDesert.exe+BACF250'),
  evade_outer = getAddress('CrimsonDesert.exe+79A2B90'),
  word_145C45FA8 = getAddress('CrimsonDesert.exe+5C45FA8'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if JUST_TRACE_V3_STATE and JUST_TRACE_V3_STATE.active then
  print('[just-trace-v3] existing session found, stopping it first')
  JUST_TRACE_V3_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  hits = {
    guard = 0,
    evade_outer = 0,
    evade_virtual_entry = 0,
    evade_virtual_return = 0,
  },
  evade_virtual_addr = nil,
  return_watch = {},   -- [retaddr] = { count = N, notes = {...} }
}

local function ts()
  return os.date('%Y-%m-%d %H:%M:%S')
end

local function open_log()
  local f, err = io.open(CONFIG.log_path, 'w')
  if not f then
    error('打开日志文件失败: ' .. tostring(err))
  end
  STATE.log_file = f
end

local function close_log()
  if STATE.log_file then
    STATE.log_file:flush()
    STATE.log_file:close()
    STATE.log_file = nil
  end
end

local function log_line(s)
  local line = string.format('[%s] %s', ts(), s)
  print(line)
  if STATE.log_file then
    STATE.log_file:write(line, '\n')
    STATE.log_file:flush()
  end
end

local function hex64(v)
  if v == nil then
    return 'nil'
  end
  return string.format('0x%X', tonumber(v))
end

local function read_byte(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, t = pcall(readBytes, addr, 1, true)
  if not ok or not t or not t[1] then
    return nil
  end
  return t[1]
end

local function read_word(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, t = pcall(readBytes, addr, 2, true)
  if not ok or not t or not t[1] or not t[2] then
    return nil
  end
  return t[1] | (t[2] << 8)
end

local function read_dword(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, v = pcall(readInteger, addr)
  if not ok then
    return nil
  end
  return v
end

local function read_qword(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, v = pcall(readQword, addr)
  if not ok then
    return nil
  end
  return v
end

local function try_set_bp(addr)
  local ok = pcall(function()
    debug_setBreakpoint(addr, 1, bptExecute, bpmDebugRegister)
  end)
  if ok then
    return 'hardware'
  end
  debug_setBreakpoint(addr)
  return 'normal'
end

local function remove_bp(addr)
  if addr then
    pcall(debug_removeBreakpoint, addr)
  end
end

local function add_return_watch(retaddr, note)
  if not retaddr or retaddr == 0 then
    return
  end

  local slot = STATE.return_watch[retaddr]
  if not slot then
    slot = { count = 0, notes = {} }
    STATE.return_watch[retaddr] = slot
    local mode = try_set_bp(retaddr)
    log_line(string.format('evade_virtual return bp set @ %s (%s)', hex64(retaddr), mode))
  end

  slot.count = slot.count + 1
  table.insert(slot.notes, note)
end

local function pop_return_watch(retaddr)
  local slot = STATE.return_watch[retaddr]
  if not slot then
    return nil
  end

  local note = nil
  if #slot.notes > 0 then
    note = table.remove(slot.notes, 1)
  end

  slot.count = slot.count - 1
  if slot.count <= 0 then
    STATE.return_watch[retaddr] = nil
    remove_bp(retaddr)
  end

  return note
end

local function install_evade_virtual_bp(addr)
  if not CONFIG.auto_bp_evade_virtual then
    return
  end
  if not addr or addr == 0 then
    return
  end
  if STATE.evade_virtual_addr == addr then
    return
  end
  if STATE.evade_virtual_addr then
    remove_bp(STATE.evade_virtual_addr)
  end
  STATE.evade_virtual_addr = addr
  local mode = try_set_bp(addr)
  log_line(string.format('evade_virtual entry bp set @ %s (%s)', hex64(addr), mode))
end

local function install_breakpoints()
  if CONFIG.enable_guard_bp then
    log_line(string.format('guard bp set @ %s (%s)', hex64(ADDR.guard), try_set_bp(ADDR.guard)))
  end
  if CONFIG.enable_evade_outer_bp then
    log_line(string.format('evade_outer bp set @ %s (%s)', hex64(ADDR.evade_outer), try_set_bp(ADDR.evade_outer)))
  end
end

local function remove_breakpoints()
  remove_bp(ADDR.guard)
  remove_bp(ADDR.evade_outer)
  remove_bp(STATE.evade_virtual_addr)
  for retaddr, _ in pairs(STATE.return_watch) do
    remove_bp(retaddr)
  end
  STATE.return_watch = {}
end

local function log_guard()
  if STATE.hits.guard >= CONFIG.guard_hit_limit then
    return
  end
  STATE.hits.guard = STATE.hits.guard + 1

  local a1 = RCX
  local a2 = RDX
  local a3 = R8

  local mode = read_byte(a2 + 0xAC)
  local acc = read_qword(a2 + 0x70)
  local ae = acc and read_byte(acc + 0xAE) or nil
  local af = acc and read_byte(acc + 0xAF) or nil
  local b6 = acc and read_byte(acc + 0xB6) or nil
  local c7 = acc and read_byte(acc + 0xC7) or nil

  local h68 = a3 and read_qword(a3 + 0x68) or nil
  local h20 = h68 and read_qword(h68 + 0x20) or nil
  local selector = h20 and read_byte(h20 + 0x79) or nil

  log_line(string.format(
    'guard hit #%d rip=%s a1=%s a2=%s a3=%s mode=%s acc=%s AE=%s AF=%s B6=%s C7=%s selector=%s',
    STATE.hits.guard,
    hex64(RIP),
    hex64(a1),
    hex64(a2),
    hex64(a3),
    tostring(mode),
    hex64(acc),
    tostring(ae),
    tostring(af),
    tostring(b6),
    tostring(c7),
    tostring(selector)
  ))
end

local function log_evade_outer()
  if STATE.hits.evade_outer >= CONFIG.evade_outer_hit_limit then
    return
  end
  STATE.hits.evade_outer = STATE.hits.evade_outer + 1

  local a1 = RCX
  local a2 = RDX
  local a3 = R8
  local a4 = R9

  local acc = read_qword(a2 + 0x70)
  local ae = acc and read_byte(acc + 0xAE) or nil
  local b5 = acc and read_byte(acc + 0xB5) or nil
  local c7 = acc and read_byte(acc + 0xC7) or nil

  local flag_5fa8 = read_word(ADDR.word_145C45FA8)
  local vf = a1 and read_qword(a1) or nil
  local vfunc440 = vf and read_qword(vf + 0x1B8) or nil

  install_evade_virtual_bp(vfunc440)

  log_line(string.format(
    'evade_outer hit #%d rip=%s a1=%s a2=%s a3=%s a4=%s acc=%s AE=%s B5=%s C7=%s flag5FA8=%s vfunc440=%s',
    STATE.hits.evade_outer,
    hex64(RIP),
    hex64(a1),
    hex64(a2),
    hex64(a3),
    hex64(a4),
    hex64(acc),
    tostring(ae),
    tostring(b5),
    tostring(c7),
    tostring(flag_5fa8),
    hex64(vfunc440)
  ))
end

local function log_evade_virtual_entry()
  if STATE.hits.evade_virtual_entry >= CONFIG.evade_virtual_entry_limit then
    return
  end
  STATE.hits.evade_virtual_entry = STATE.hits.evade_virtual_entry + 1

  local a1 = RCX
  local a2 = RDX
  local a3 = R8
  local a4 = R9
  local a5 = read_qword(RSP + 0x28)
  local retaddr = read_qword(RSP)

  local a2_78 = a2 and read_qword(a2 + 0x78) or nil
  local a2_d0 = read_qword(a2 + 0xD0)
  local a2_d8 = read_dword(a2 + 0xD8)

  local a4_88 = a4 and read_qword(a4 + 0x88) or nil
  local a4_88_1 = a4_88 and read_byte(a4_88 + 0x1) or nil

  add_return_watch(retaddr, {
    a1 = a1,
    a2 = a2,
    a3 = a3,
    a4 = a4,
    a5 = a5,
    retaddr = retaddr,
    a2_78 = a2_78,
    a2_d0 = a2_d0,
    a2_d8 = a2_d8,
    a4_88_1 = a4_88_1,
  })

  log_line(string.format(
    'evade_virtual entry #%d rip=%s ret=%s a1=%s a2=%s a3=%s a4=%s a5=%s [a2+78]=%s [a2+D0]=%s [a2+D8]=%s [a4+88]+1=%s',
    STATE.hits.evade_virtual_entry,
    hex64(RIP),
    hex64(retaddr),
    hex64(a1),
    hex64(a2),
    hex64(a3),
    hex64(a4),
    hex64(a5),
    hex64(a2_78),
    hex64(a2_d0),
    tostring(a2_d8),
    tostring(a4_88_1)
  ))
end

local function log_evade_virtual_return(retaddr)
  if STATE.hits.evade_virtual_return >= CONFIG.evade_virtual_return_limit then
    pop_return_watch(retaddr)
    return
  end
  STATE.hits.evade_virtual_return = STATE.hits.evade_virtual_return + 1

  local note = pop_return_watch(retaddr)
  local al = tonumber(RAX) & 0xFF

  if note then
    log_line(string.format(
      'evade_virtual return #%d rip=%s from=%s AL=%d a1=%s a2=%s a3=%s a4=%s a5=%s [a2+78]=%s [a2+D0]=%s [a2+D8]=%s [a4+88]+1=%s',
      STATE.hits.evade_virtual_return,
      hex64(RIP),
      hex64(note.retaddr),
      al,
      hex64(note.a1),
      hex64(note.a2),
      hex64(note.a3),
      hex64(note.a4),
      hex64(note.a5),
      hex64(note.a2_78),
      hex64(note.a2_d0),
      tostring(note.a2_d8),
      tostring(note.a4_88_1)
    ))
  else
    log_line(string.format(
      'evade_virtual return #%d rip=%s AL=%d note=nil',
      STATE.hits.evade_virtual_return,
      hex64(RIP),
      al
    ))
  end
end

function debugger_onBreakpoint()
  if not STATE.active then
    debug_continueFromBreakpoint(co_run)
    return 1
  end

  local rip = tonumber(RIP)

  if rip == ADDR.guard then
    log_guard()
  elseif rip == ADDR.evade_outer then
    log_evade_outer()
  elseif STATE.evade_virtual_addr and rip == STATE.evade_virtual_addr then
    log_evade_virtual_entry()
  elseif STATE.return_watch[rip] then
    log_evade_virtual_return(rip)
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function JUST_TRACE_V3_STOP()
  if not STATE.active then
    return
  end
  remove_breakpoints()
  close_log()
  STATE.active = false
  JUST_TRACE_V3_STATE = STATE
  print('[just-trace-v3] stopped')
end

local function start()
  open_log()
  STATE.active = true
  JUST_TRACE_V3_STATE = STATE
  log_line('just-trace-v3 started')
  install_breakpoints()
end

start()
