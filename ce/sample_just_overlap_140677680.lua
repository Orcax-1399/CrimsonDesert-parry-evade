-- Crimson Desert just-overlap sampler
--
-- Purpose:
--   Freeze the real overlap values used by sub_140677680 when it succeeds.
--
-- What it logs:
--   current window   = [r9+0x20, r9+0x24]
--   event window     = [event+0x0, event+0x4]
--   event tag        = [event+0x8]  (31=JustGuard, 32=JustEvade)
--   result object    = r13
--   self actor id    = [r13+8]+0x60
--
-- Recommended usage:
--   1. Disable all AA scripts that modify this logic:
--      - replay / latch scripts
--      - upstream widen scripts
--      - overlap widen scripts
--   2. Run this file in CE Lua Engine
--   3. Reproduce:
--      - empty guard / empty evade
--      - normal guard / evade
--      - just guard / just evade
--   4. Send back:
--      ce/just-overlap-samples-140677680.log

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\just-overlap-samples-140677680.log]],
}

local ADDR = {
  check = getAddress('CrimsonDesert.exe+6777D3'),
  success = getAddress('CrimsonDesert.exe+67796C'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if JUST_OVERLAP_SAMPLER_STATE and JUST_OVERLAP_SAMPLER_STATE.active then
  print('[just-overlap-sampler] existing session found, stopping it first')
  JUST_OVERLAP_SAMPLER_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  player1_actor_id = 0,
  check_count = 0,
  success_count = 0,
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
    rip = tonumber(RIP),
  }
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
    'SUCCESS #%d seq=%d tag=%s(%u) result=%s self=%s actorId=%u current=%s event=%s cur=[%.6f, %.6f] evt=[%.6f, %.6f] curWidth=%.6f evtWidth=%.6f',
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
    c.event_end or -1,
    (c.current_start and c.current_end) and (c.current_end - c.current_start) or -1,
    (c.event_start and c.event_end) and (c.event_end - c.event_start) or -1
  ))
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

function JUST_OVERLAP_SAMPLER_RESET_ID()
  STATE.player1_actor_id = 0
  log_line('player1 actor id reset to 0')
end

function JUST_OVERLAP_SAMPLER_STOP()
  if not STATE.active then
    return
  end
  remove_bp_all()
  close_log()
  STATE.active = false
  JUST_OVERLAP_SAMPLER_STATE = STATE
  print('[just-overlap-sampler] stopped')
end

local function start()
  open_log()
  STATE.active = true
  JUST_OVERLAP_SAMPLER_STATE = STATE
  log_line('just-overlap-sampler started')
  install_bp()
end

start()
