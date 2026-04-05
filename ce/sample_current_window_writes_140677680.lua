-- Crimson Desert current-window write sampler
--
-- Purpose:
--   Lock onto player1's current just-window object, then trace who writes:
--     [current+0x20]  start
--     [current+0x24]  end
--
-- What it does:
--   1. Hooks the real overlap check/success inside sub_140677680
--   2. Waits for one native player1 just success
--   3. Captures that success's current pointer
--   4. Installs one hardware write watch on [current+0x20, size=8]
--   5. Logs the writer RIP + disasm + key regs + current pair values
--
-- Recommended usage:
--   1. Disable all AA scripts that modify this logic:
--      - replay / latch scripts
--      - upstream widen scripts
--      - overlap widen scripts
--   2. Make sure HexBane / other hardware breakpoints are all removed
--   3. Run this file in CE Lua Engine
--   4. First reproduce one native just guard / just evade
--      so the script can lock onto player1 current window
--   5. Then do:
--      - empty guard / empty evade
--      - normal guard / get hit
--      - just guard / just evade
--   6. Send back:
--      ce/current-window-writes-140677680.log
--
-- Helper commands in Lua Engine:
--   JUST_CURRENT_WINDOW_SAMPLER_RESET_ID()
--   JUST_CURRENT_WINDOW_SAMPLER_UNLOCK()
--   JUST_CURRENT_WINDOW_SAMPLER_STOP()

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\current-window-writes-140677680.log]],
  max_write_logs = 256,
}

local ADDR = {
  check = getAddress('CrimsonDesert.exe+6777D3'),
  success = getAddress('CrimsonDesert.exe+67796C'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if JUST_CURRENT_WINDOW_SAMPLER_STATE and JUST_CURRENT_WINDOW_SAMPLER_STATE.active then
  print('[current-window-sampler] existing session found, stopping it first')
  JUST_CURRENT_WINDOW_SAMPLER_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  player1_actor_id = 0,
  check_count = 0,
  success_count = 0,
  write_count = 0,
  last_check = nil,
  locked_current_ptr = 0,
  locked_watch_start_addr = 0,
  locked_watch_end_addr = 0,
  last_pair_a = nil,
  last_pair_b = nil,
}

local function ts()
  return os.date('%Y-%m-%d %H:%M:%S')
end

local function hex64(v)
  if v == nil then
    return 'nil'
  end
  return string.format('0x%X', tonumber(v))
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

local function read_u8(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, t = pcall(readBytes, addr, 1, true)
  if not ok or not t or not t[1] then
    return nil
  end
  return t[1]
end

local function read_u32(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, v = pcall(readInteger, addr)
  if not ok then
    return nil
  end
  return v & 0xFFFFFFFF
end

local function read_u64(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, v = pcall(readQword, addr)
  if not ok then
    return nil
  end
  return v
end

local function read_f32(addr)
  if not addr or addr == 0 then
    return nil
  end
  local ok, v = pcall(readFloat, addr)
  if not ok then
    return nil
  end
  return v
end

local function try_set_exec_bp(addr)
  local ok = pcall(function()
    debug_setBreakpoint(addr, 1, bptExecute, bpmDebugRegister)
  end)
  if ok then
    return 'hardware'
  end
  debug_setBreakpoint(addr)
  return 'normal'
end

local function try_set_write_bp(addr, size)
  local ok, err = pcall(function()
    debug_setBreakpoint(addr, size, bptWrite, bpmDebugRegister)
  end)
  if not ok then
    error('设置写入硬件断点失败: ' .. tostring(err))
  end
  return 'hardware'
end

local function remove_bp(addr)
  if addr then
    pcall(debug_removeBreakpoint, addr)
  end
end

local function install_exec_bps()
  log_line(string.format('bp(check) set @ %s (%s)', hex64(ADDR.check), try_set_exec_bp(ADDR.check)))
  log_line(string.format('bp(success) set @ %s (%s)', hex64(ADDR.success), try_set_exec_bp(ADDR.success)))
end

local function remove_exec_bps()
  remove_bp(ADDR.check)
  remove_bp(ADDR.success)
end

local function remove_write_bp()
  if STATE.locked_watch_start_addr ~= 0 then
    remove_bp(STATE.locked_watch_start_addr)
  end
  if STATE.locked_watch_end_addr ~= 0 then
    remove_bp(STATE.locked_watch_end_addr)
  end
  STATE.locked_watch_start_addr = 0
  STATE.locked_watch_end_addr = 0
end

local function read_locked_pair()
  if STATE.locked_current_ptr == 0 then
    return nil, nil
  end
  return read_f32(STATE.locked_current_ptr + 0x20), read_f32(STATE.locked_current_ptr + 0x24)
end

local function gate_player1()
  local result_obj = tonumber(R13)
  if not result_obj or result_obj == 0 then
    return nil
  end

  local self_actor = read_u64(result_obj + 0x08)
  if not self_actor or self_actor == 0 then
    return nil
  end

  local actor_id = read_u32(self_actor + 0x60)
  if not actor_id or actor_id == 0 then
    return nil
  end

  if STATE.player1_actor_id == 0 then
    STATE.player1_actor_id = actor_id
    log_line(string.format('player1 actor id captured = %u (0x%X)', actor_id, actor_id))
  end

  if actor_id ~= STATE.player1_actor_id then
    return nil
  end

  return {
    result_obj = result_obj,
    self_actor = self_actor,
    actor_id = actor_id,
  }
end

local function capture_check()
  local gate = gate_player1()
  if not gate then
    return
  end

  local current_ptr = tonumber(R9)
  local event_ptr = tonumber(RAX)
  if not current_ptr or current_ptr == 0 or not event_ptr or event_ptr == 0 then
    return
  end

  local current_start = read_f32(current_ptr + 0x20)
  local current_end = read_f32(current_ptr + 0x24)
  local event_start = read_f32(event_ptr + 0x00)
  local event_end = read_f32(event_ptr + 0x04)
  local tag = read_u8(event_ptr + 0x08) or 0

  STATE.check_count = STATE.check_count + 1
  STATE.last_check = {
    seq = STATE.check_count,
    result_obj = gate.result_obj,
    self_actor = gate.self_actor,
    actor_id = gate.actor_id,
    current_ptr = current_ptr,
    event_ptr = event_ptr,
    current_start = current_start,
    current_end = current_end,
    event_start = event_start,
    event_end = event_end,
    tag = tag,
    tag_name = (tag == 31 and 'JustGuard') or (tag == 32 and 'JustEvade') or ('Tag' .. tostring(tag)),
  }
end

local function lock_current_window(current_ptr, why)
  if not current_ptr or current_ptr == 0 then
    return
  end

  local changed = (STATE.locked_current_ptr ~= current_ptr)
  remove_write_bp()
  STATE.locked_current_ptr = current_ptr
  STATE.locked_watch_start_addr = current_ptr + 0x20
  STATE.locked_watch_end_addr = current_ptr + 0x24
  STATE.last_pair_a = read_f32(current_ptr + 0x20)
  STATE.last_pair_b = read_f32(current_ptr + 0x24)

  log_line(string.format(
    'watch(current+20) set @ %s (%s) reason=%s current=%s pair=[%.6f, %.6f]%s',
    hex64(STATE.locked_watch_start_addr),
    try_set_write_bp(STATE.locked_watch_start_addr, 4),
    why or 'unknown',
    hex64(current_ptr),
    STATE.last_pair_a or -1,
    STATE.last_pair_b or -1,
    changed and ' relock=1' or ''
  ))
  log_line(string.format(
    'watch(current+24) set @ %s (%s) reason=%s current=%s pair=[%.6f, %.6f]%s',
    hex64(STATE.locked_watch_end_addr),
    try_set_write_bp(STATE.locked_watch_end_addr, 4),
    why or 'unknown',
    hex64(current_ptr),
    STATE.last_pair_a or -1,
    STATE.last_pair_b or -1,
    changed and ' relock=1' or ''
  ))
end

local function capture_success()
  local gate = gate_player1()
  if not gate then
    return
  end

  STATE.success_count = STATE.success_count + 1

  if not STATE.last_check then
    log_line(string.format(
      'SUCCESS #%d without last_check rip=%s result=%s actorId=%u',
      STATE.success_count,
      hex64(RIP),
      hex64(gate.result_obj),
      gate.actor_id
    ))
    return
  end

  local c = STATE.last_check
  log_line(string.format(
    'SUCCESS #%d seq=%d tag=%s(%u) result=%s self=%s actorId=%u current=%s event=%s cur=[%.6f, %.6f] evt=[%.6f, %.6f]',
    STATE.success_count,
    c.seq,
    c.tag_name,
    c.tag,
    hex64(c.result_obj),
    hex64(c.self_actor),
    c.actor_id,
    hex64(c.current_ptr),
    hex64(c.event_ptr),
    c.current_start or -1,
    c.current_end or -1,
    c.event_start or -1,
    c.event_end or -1
  ))

  if STATE.locked_current_ptr == 0 or STATE.locked_current_ptr ~= c.current_ptr then
    lock_current_window(c.current_ptr, 'native just success')
  end
end

local function safe_disasm(addr)
  local ok, s = pcall(disassemble, addr)
  if ok and s then
    return s
  end
  return 'disasm_failed'
end

local function capture_write()
  if STATE.locked_current_ptr == 0 then
    return
  end

  STATE.write_count = STATE.write_count + 1
  local cur_a, cur_b = read_locked_pair()
  local inst = safe_disasm(tonumber(RIP))

  log_line(string.format(
    'WRITE #%d rip=%s inst=%s current=%s watchStart=%s watchEnd=%s pair=[%.6f, %.6f] prev=[%.6f, %.6f] rax=%s rcx=%s rdx=%s r8=%s r9=%s rsp=%s',
    STATE.write_count,
    hex64(RIP),
    inst,
    hex64(STATE.locked_current_ptr),
    hex64(STATE.locked_watch_start_addr),
    hex64(STATE.locked_watch_end_addr),
    cur_a or -1,
    cur_b or -1,
    STATE.last_pair_a or -1,
    STATE.last_pair_b or -1,
    hex64(RAX),
    hex64(RCX),
    hex64(RDX),
    hex64(R8),
    hex64(R9),
    hex64(RSP)
  ))

  STATE.last_pair_a = cur_a
  STATE.last_pair_b = cur_b

  if STATE.write_count >= CONFIG.max_write_logs then
    log_line(string.format('max_write_logs reached (%d), stopping watcher', CONFIG.max_write_logs))
    JUST_CURRENT_WINDOW_SAMPLER_STOP()
  end
end

function debugger_onBreakpoint()
  if not STATE.active then
    debug_continueFromBreakpoint(co_run)
    return 1
  end

  local rip = tonumber(RIP)
  if rip == ADDR.check then
    capture_check()
  elseif rip == ADDR.success then
    capture_success()
  else
    capture_write()
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function JUST_CURRENT_WINDOW_SAMPLER_RESET_ID()
  STATE.player1_actor_id = 0
  log_line('player1 actor id reset to 0')
end

function JUST_CURRENT_WINDOW_SAMPLER_UNLOCK()
  remove_write_bp()
  STATE.locked_current_ptr = 0
  STATE.last_pair_a = nil
  STATE.last_pair_b = nil
  log_line('current window lock cleared')
end

function JUST_CURRENT_WINDOW_SAMPLER_STOP()
  if not STATE.active then
    return
  end
  remove_write_bp()
  remove_exec_bps()
  close_log()
  STATE.active = false
  JUST_CURRENT_WINDOW_SAMPLER_STATE = STATE
  print('[current-window-sampler] stopped')
end

local function start()
  open_log()
  STATE.active = true
  JUST_CURRENT_WINDOW_SAMPLER_STATE = STATE
  log_line('current-window-sampler started')
  install_exec_bps()
end

start()
