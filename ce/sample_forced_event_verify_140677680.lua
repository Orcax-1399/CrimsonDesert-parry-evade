-- Crimson Desert forced-event verifier
--
-- Purpose:
--   Verify AA scripts that patch the overlap block at sub_140677680,
--   especially force_event_window_140677680.aa
--
-- What it logs:
--   - raw event window from memory      = [event+0x0, event+0x4]
--   - forced event window from symbols  = forced_event_start / forced_event_end
--   - current window from memory        = [r9+0x20, r9+0x24]
--   - tag / current / event pointer
--
-- Interpretation:
--   If force_event_window_140677680.aa is active, you should usually see:
--     rawEvt=[original_start, original_end]
--     forcedEvt=[0.000000, 5.000000]
--   That is expected, because the AA changes compare-time values, not event memory.
--
-- Usage:
--   1. Enable force_event_window_140677680.aa
--   2. Disable other overlap/upstream/replay AAs
--   3. Run this Lua in CE
--   4. Reproduce just guard / just evade a few times
--   5. Send back:
--      ce/forced-event-verify-140677680.log

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\forced-event-verify-140677680.log]],
  max_lines = 200,
}

local ADDR = {
  check = getAddress('CrimsonDesert.exe+6777D3'),
  success = getAddress('CrimsonDesert.exe+67796C'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if FORCED_EVENT_VERIFY_STATE and FORCED_EVENT_VERIFY_STATE.active then
  print('[forced-event-verify] existing session found, stopping it first')
  FORCED_EVENT_VERIFY_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  player1_actor_id = 0,
  line_count = 0,
  last_check = nil,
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

local function install_bp()
  log_line(string.format('bp(check) set @ %s (%s)', hex64(ADDR.check), try_set_bp(ADDR.check)))
  log_line(string.format('bp(success) set @ %s (%s)', hex64(ADDR.success), try_set_bp(ADDR.success)))
end

local function remove_bp_all()
  remove_bp(ADDR.check)
  remove_bp(ADDR.success)
end

local function read_forced_symbol_float(name)
  local sym = getAddressSafe(name)
  if not sym then
    return nil
  end
  return read_f32(sym)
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

  STATE.last_check = {
    result_obj = gate.result_obj,
    self_actor = gate.self_actor,
    actor_id = gate.actor_id,
    current_ptr = current_ptr,
    event_ptr = event_ptr,
    current_start = read_f32(current_ptr + 0x20),
    current_end = read_f32(current_ptr + 0x24),
    raw_event_start = read_f32(event_ptr + 0x00),
    raw_event_end = read_f32(event_ptr + 0x04),
    tag = read_u8(event_ptr + 0x08) or 0,
  }
end

local function capture_success()
  local gate = gate_player1()
  if not gate or not STATE.last_check then
    return
  end

  STATE.line_count = STATE.line_count + 1

  local c = STATE.last_check
  local forced_event_start = read_forced_symbol_float('forced_event_start')
  local forced_event_end = read_forced_symbol_float('forced_event_end')
  local tag_name = (c.tag == 31 and 'JustGuard') or (c.tag == 32 and 'JustEvade') or ('Tag' .. tostring(c.tag))

  log_line(string.format(
    'SUCCESS #%d tag=%s(%u) current=%s event=%s cur=[%.6f, %.6f] rawEvt=[%.6f, %.6f] forcedEvt=[%.6f, %.6f]',
    STATE.line_count,
    tag_name,
    c.tag,
    hex64(c.current_ptr),
    hex64(c.event_ptr),
    c.current_start or -1,
    c.current_end or -1,
    c.raw_event_start or -1,
    c.raw_event_end or -1,
    forced_event_start or -1,
    forced_event_end or -1
  ))

  if STATE.line_count >= CONFIG.max_lines then
    log_line(string.format('max_lines reached (%d), stopping', CONFIG.max_lines))
    FORCED_EVENT_VERIFY_STOP()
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
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function FORCED_EVENT_VERIFY_STOP()
  if not STATE.active then
    return
  end
  remove_bp_all()
  close_log()
  STATE.active = false
  FORCED_EVENT_VERIFY_STATE = STATE
  print('[forced-event-verify] stopped')
end

local function start()
  open_log()
  STATE.active = true
  FORCED_EVENT_VERIFY_STATE = STATE
  log_line('forced-event-verify started')
  install_bp()
end

start()
