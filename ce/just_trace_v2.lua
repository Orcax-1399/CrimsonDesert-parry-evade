-- Crimson Desert just/perfect trace helper v2 for Cheat Engine Lua
--
-- Key correction from v1:
--   0x1479A2B90 does not always call 0x141091610.
--   If word_145C45FA8 != 0, it calls the virtual function at [a1]+0x1B8 instead.
--   The user's samples strongly suggest the live evade path is this virtual call,
--   not 0x141091610.
--
-- Usage:
-- 1. Attach CE to CrimsonDesert.exe.
-- 2. Run this file in Lua Engine.
-- 3. Reproduce:
--    - empty roll
--    - just evade
--    - normal guard
--    - perfect guard
-- 4. Read the log.
--
-- Stop:
--    JUST_TRACE_V2_STOP()

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\just-trace-v2.log]],

  enable_guard_bp = true,
  enable_evade_outer_bp = true,
  enable_guard_family_bp = true,

  auto_bp_evade_virtual = true,

  guard_hit_limit = 120,
  evade_outer_hit_limit = 120,
  guard_family_hit_limit = 120,
  evade_virtual_hit_limit = 120,
}

local ADDR = {
  guard = getAddress('CrimsonDesert.exe+BACF250'),
  evade_outer = getAddress('CrimsonDesert.exe+79A2B90'),
  guard_family = getAddress('CrimsonDesert.exe+108EAB0'),
  word_145C45FA8 = getAddress('CrimsonDesert.exe+5C45FA8'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if JUST_TRACE_V2_STATE and JUST_TRACE_V2_STATE.active then
  print('[just-trace-v2] existing session found, stopping it first')
  JUST_TRACE_V2_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  hits = {
    guard = 0,
    evade_outer = 0,
    guard_family = 0,
    evade_virtual = 0,
  },
  evade_virtual_addr = nil,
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
  log_line(string.format('evade_virtual bp set @ %s (%s)', hex64(addr), mode))
end

local function install_breakpoints()
  if CONFIG.enable_guard_bp then
    log_line(string.format('guard bp set @ %s (%s)', hex64(ADDR.guard), try_set_bp(ADDR.guard)))
  end
  if CONFIG.enable_evade_outer_bp then
    log_line(string.format('evade_outer bp set @ %s (%s)', hex64(ADDR.evade_outer), try_set_bp(ADDR.evade_outer)))
  end
  if CONFIG.enable_guard_family_bp then
    log_line(string.format('guard_family bp set @ %s (%s)', hex64(ADDR.guard_family), try_set_bp(ADDR.guard_family)))
  end
end

local function remove_breakpoints()
  remove_bp(ADDR.guard)
  remove_bp(ADDR.evade_outer)
  remove_bp(ADDR.guard_family)
  remove_bp(STATE.evade_virtual_addr)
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

  local p8 = a3 and read_qword(a3 + 0x8) or nil
  local p68 = p8 and read_qword(p8 + 0x68) or nil
  local p188 = p68 and read_qword(p68 + 0x188) or nil
  local a0 = p188 and read_byte(p188 + 0xA0) or nil

  local flag_5fa8 = read_word(ADDR.word_145C45FA8)
  local vf = a1 and read_qword(a1) or nil
  local vfunc440 = vf and read_qword(vf + 0x1B8) or nil

  install_evade_virtual_bp(vfunc440)

  log_line(string.format(
    'evade_outer hit #%d rip=%s a1=%s a2=%s a3=%s a4=%s acc=%s AE=%s B5=%s C7=%s chainA0=%s flag5FA8=%s vfunc440=%s',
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
    tostring(a0),
    tostring(flag_5fa8),
    hex64(vfunc440)
  ))
end

local function log_guard_family()
  if STATE.hits.guard_family >= CONFIG.guard_family_hit_limit then
    return
  end
  STATE.hits.guard_family = STATE.hits.guard_family + 1

  local a1 = RCX
  local a2 = RDX
  local a3 = R8
  local a4 = R9

  local acc = read_qword(a2 + 0x70)
  local ae = acc and read_byte(acc + 0xAE) or nil
  local af = acc and read_byte(acc + 0xAF) or nil
  local c7 = acc and read_byte(acc + 0xC7) or nil

  log_line(string.format(
    'guard_family hit #%d rip=%s a1=%s a2=%s a3=%s a4=%s acc=%s AE=%s AF=%s C7=%s',
    STATE.hits.guard_family,
    hex64(RIP),
    hex64(a1),
    hex64(a2),
    hex64(a3),
    hex64(a4),
    hex64(acc),
    tostring(ae),
    tostring(af),
    tostring(c7)
  ))
end

local function log_evade_virtual()
  if STATE.hits.evade_virtual >= CONFIG.evade_virtual_hit_limit then
    return
  end
  STATE.hits.evade_virtual = STATE.hits.evade_virtual + 1

  log_line(string.format(
    'evade_virtual hit #%d rip=%s rcx=%s rdx=%s r8=%s r9=%s',
    STATE.hits.evade_virtual,
    hex64(RIP),
    hex64(RCX),
    hex64(RDX),
    hex64(R8),
    hex64(R9)
  ))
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
  elseif rip == ADDR.guard_family then
    log_guard_family()
  elseif STATE.evade_virtual_addr and rip == STATE.evade_virtual_addr then
    log_evade_virtual()
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function JUST_TRACE_V2_STOP()
  if not STATE.active then
    return
  end
  remove_breakpoints()
  close_log()
  STATE.active = false
  JUST_TRACE_V2_STATE = STATE
  print('[just-trace-v2] stopped')
end

local function start()
  open_log()
  STATE.active = true
  JUST_TRACE_V2_STATE = STATE
  log_line('just-trace-v2 started')
  install_breakpoints()
end

start()
