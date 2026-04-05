-- Crimson Desert just/perfect trace helper for Cheat Engine Lua
--
-- Usage:
-- 1. Attach CE to CrimsonDesert.exe first.
-- 2. Open Lua Engine.
-- 3. Run this file.
-- 4. Reproduce:
--    - normal guard
--    - perfect guard
--    - perfect counter follow-up
--    - normal evade
--    - just evade
-- 5. Read the log file printed in the Lua console.
--
-- Stop:
--    JUST_TRACE_STOP()
--
-- Notes:
-- - This script prefers hardware execute breakpoints.
-- - If hardware BP setup fails, it falls back to normal execute breakpoints.
-- - The two timing floats can be patched optionally, but that is secondary.

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\just-trace.log]],

  enable_guard_bp = true,
  enable_evade_outer_bp = true,
  enable_evade_inner_bp = true,

  guard_hit_limit = 80,
  evade_outer_hit_limit = 80,
  evade_inner_hit_limit = 80,

  patch_time_constants = false,
  freshness_seconds = 10.0,  -- 0x145C4A988, default 3.0f
  gate_seconds = 5.0,        -- 0x145C4AA78, default 1.0f
}

local ADDR = {
  guard = getAddress('CrimsonDesert.exe+BACF250'),
  evade_outer = getAddress('CrimsonDesert.exe+79A2B90'),
  evade_inner = getAddress('CrimsonDesert.exe+10919D0'),
  freshness = getAddress('CrimsonDesert.exe+5C4A988'),
  gate = getAddress('CrimsonDesert.exe+5C4AA78'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if JUST_TRACE_STATE and JUST_TRACE_STATE.active then
  print('[just-trace] existing session found, stopping it first')
  JUST_TRACE_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  hits = {
    guard = 0,
    evade_outer = 0,
    evade_inner = 0,
  },
  original = {
    freshness = nil,
    gate = nil,
  }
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

local function read_float_safe(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, v = pcall(readFloat, addr)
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
    return true, 'hardware'
  end

  debug_setBreakpoint(addr)
  return false, 'normal'
end

local function remove_bp(addr)
  pcall(debug_removeBreakpoint, addr)
end

local function install_breakpoints()
  if CONFIG.enable_guard_bp then
    local hw, mode = try_set_bp(ADDR.guard)
    log_line(string.format('guard bp set @ %s (%s)', hex64(ADDR.guard), mode))
  end
  if CONFIG.enable_evade_outer_bp then
    local hw, mode = try_set_bp(ADDR.evade_outer)
    log_line(string.format('evade_outer bp set @ %s (%s)', hex64(ADDR.evade_outer), mode))
  end
  if CONFIG.enable_evade_inner_bp then
    local hw, mode = try_set_bp(ADDR.evade_inner)
    log_line(string.format('evade_inner bp set @ %s (%s)', hex64(ADDR.evade_inner), mode))
  end
end

local function remove_breakpoints()
  remove_bp(ADDR.guard)
  remove_bp(ADDR.evade_outer)
  remove_bp(ADDR.evade_inner)
end

local function patch_time_constants()
  if not CONFIG.patch_time_constants then
    return
  end

  STATE.original.freshness = read_float_safe(ADDR.freshness)
  STATE.original.gate = read_float_safe(ADDR.gate)

  writeFloat(ADDR.freshness, CONFIG.freshness_seconds)
  writeFloat(ADDR.gate, CONFIG.gate_seconds)

  log_line(string.format(
    'patched time constants: freshness %.3f -> %.3f, gate %.3f -> %.3f',
    tonumber(STATE.original.freshness or -1),
    tonumber(CONFIG.freshness_seconds),
    tonumber(STATE.original.gate or -1),
    tonumber(CONFIG.gate_seconds)
  ))
end

local function restore_time_constants()
  if not CONFIG.patch_time_constants then
    return
  end

  if STATE.original.freshness ~= nil then
    writeFloat(ADDR.freshness, STATE.original.freshness)
  end
  if STATE.original.gate ~= nil then
    writeFloat(ADDR.gate, STATE.original.gate)
  end

  log_line(string.format(
    'restored time constants: freshness %.3f, gate %.3f',
    tonumber(STATE.original.freshness or -1),
    tonumber(STATE.original.gate or -1)
  ))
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

  log_line(string.format(
    'evade_outer hit #%d rip=%s a1=%s a2=%s a3=%s a4=%s acc=%s AE=%s B5=%s C7=%s chainA0=%s',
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
    tostring(a0)
  ))
end

local function log_evade_inner()
  if STATE.hits.evade_inner >= CONFIG.evade_inner_hit_limit then
    return
  end
  STATE.hits.evade_inner = STATE.hits.evade_inner + 1

  local a1 = RCX
  local a2 = RDX
  local a3 = R8
  local a4 = R9
  local a5 = read_qword(RSP + 0x28)
  local a6 = read_qword(RSP + 0x30)

  local acc = read_qword(a2 + 0x70)
  local ae = acc and read_byte(acc + 0xAE) or nil
  local af = acc and read_byte(acc + 0xAF) or nil
  local f0c = acc and read_float_safe(acc + 0x0C) or nil
  local f10 = acc and read_float_safe(acc + 0x10) or nil
  local f14 = acc and read_float_safe(acc + 0x14) or nil

  log_line(string.format(
    'evade_inner hit #%d rip=%s a1=%s a2=%s a3=%s a4=%s a5=%s a6=%s acc=%s AE=%s AF=%s f0C=%s f10=%s f14=%s',
    STATE.hits.evade_inner,
    hex64(RIP),
    hex64(a1),
    hex64(a2),
    hex64(a3),
    hex64(a4),
    hex64(a5),
    hex64(a6),
    hex64(acc),
    tostring(ae),
    tostring(af),
    tostring(f0c),
    tostring(f10),
    tostring(f14)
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
  elseif rip == ADDR.evade_inner then
    log_evade_inner()
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function JUST_TRACE_STOP()
  if not STATE.active then
    return
  end

  remove_breakpoints()
  restore_time_constants()
  close_log()
  STATE.active = false
  JUST_TRACE_STATE = STATE
  log_line('just-trace stopped')
end

local function start()
  open_log()
  STATE.active = true
  JUST_TRACE_STATE = STATE

  log_line('just-trace started')
  log_line(string.format(
    'config: guard_limit=%d evade_outer_limit=%d evade_inner_limit=%d patch_time_constants=%s',
    CONFIG.guard_hit_limit,
    CONFIG.evade_outer_hit_limit,
    CONFIG.evade_inner_hit_limit,
    tostring(CONFIG.patch_time_constants)
  ))

  patch_time_constants()
  install_breakpoints()
end

start()
