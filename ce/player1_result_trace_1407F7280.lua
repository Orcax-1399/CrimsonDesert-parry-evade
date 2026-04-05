-- Crimson Desert player1 just-result trace
--
-- Focus:
--   sub_1407F7280 result write layer
--   only protagonist 1
--   only these slots:
--     +0x22B  has_any
--     +0x238  guard_target_id
--     +0x23C  evade_target_id
--     +0x240  guard_extra
--     +0x241  evade_extra
--
-- Usage:
--   1. Attach CE to CrimsonDesert.exe
--   2. Run this file in Lua Engine while controlling protagonist 1
--   3. Reproduce:
--      - empty roll
--      - roll and get hit
--      - just evade
--      - guard / just guard if needed
--   4. Read:
--      D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\player1-result-trace-1407F7280.log
--
-- Notes:
-- - The script auto-captures the first seen self actor id as protagonist 1.
-- - If you want to recapture, call:
--     PLAYER1_RESULT_TRACE_RESET_ID()
-- - To stop:
--     PLAYER1_RESULT_TRACE_STOP()

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\player1-result-trace-1407F7280.log]],
  log_every_player_frame = true,
  log_only_changes_when_idle = false,
}

local ADDR = {
  hit = getAddress('CrimsonDesert.exe+7F78E9'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if PLAYER1_RESULT_TRACE_STATE and PLAYER1_RESULT_TRACE_STATE.active then
  print('[player1-result-trace] existing session found, stopping it first')
  PLAYER1_RESULT_TRACE_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  player1_actor_id = 0,
  player_hit_index = 0,
  last = {
    has_any = nil,
    guard_id = nil,
    evade_id = nil,
    guard_extra = nil,
    evade_extra = nil,
  },
  streak = {
    guard = 0,
    evade = 0,
  },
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
  log_line(string.format('bp set @ %s (%s)', hex64(ADDR.hit), try_set_bp(ADDR.hit)))
end

local function remove_bp_all()
  remove_bp(ADDR.hit)
end

local function current_state_changed(has_any, guard_id, evade_id, guard_extra, evade_extra)
  return STATE.last.has_any ~= has_any
      or STATE.last.guard_id ~= guard_id
      or STATE.last.evade_id ~= evade_id
      or STATE.last.guard_extra ~= guard_extra
      or STATE.last.evade_extra ~= evade_extra
end

local function log_player_result()
  local a1 = tonumber(R13)
  if not a1 or a1 == 0 then
    return
  end

  local self_actor = read_u64(a1 + 0x08)
  if not self_actor or self_actor == 0 then
    return
  end

  local actor_id = read_u32(self_actor + 0x60)
  if not actor_id or actor_id == 0 then
    return
  end

  if STATE.player1_actor_id == 0 then
    STATE.player1_actor_id = actor_id
    log_line(string.format('player1 actor id captured = %u (0x%X)', actor_id, actor_id))
  end

  if actor_id ~= STATE.player1_actor_id then
    return
  end

  local has_any = read_u8(a1 + 0x22B) or 0
  local guard_id = read_u32(a1 + 0x238) or 0
  local evade_id = read_u32(a1 + 0x23C) or 0
  local guard_extra = read_u8(a1 + 0x240) or 0
  local evade_extra = read_u8(a1 + 0x241) or 0

  if guard_id ~= 0 or guard_extra ~= 0 then
    STATE.streak.guard = STATE.streak.guard + 1
  else
    STATE.streak.guard = 0
  end

  if evade_id ~= 0 or evade_extra ~= 0 then
    STATE.streak.evade = STATE.streak.evade + 1
  else
    STATE.streak.evade = 0
  end

  STATE.player_hit_index = STATE.player_hit_index + 1

  local changed = current_state_changed(has_any, guard_id, evade_id, guard_extra, evade_extra)
  local should_log = CONFIG.log_every_player_frame
  if not should_log and changed then
    should_log = true
  end
  if not should_log and CONFIG.log_only_changes_when_idle then
    should_log = has_any ~= 0 or guard_id ~= 0 or evade_id ~= 0 or guard_extra ~= 0 or evade_extra ~= 0
  end

  if should_log then
    log_line(string.format(
      'frame=%d rip=%s a1=%s self=%s actorId=%u has=%u guardId=%u evadeId=%u gExtra=%u eExtra=%u gFrames=%d eFrames=%d changed=%s',
      STATE.player_hit_index,
      hex64(RIP),
      hex64(a1),
      hex64(self_actor),
      actor_id,
      has_any,
      guard_id,
      evade_id,
      guard_extra,
      evade_extra,
      STATE.streak.guard,
      STATE.streak.evade,
      changed and '1' or '0'
    ))
  end

  STATE.last.has_any = has_any
  STATE.last.guard_id = guard_id
  STATE.last.evade_id = evade_id
  STATE.last.guard_extra = guard_extra
  STATE.last.evade_extra = evade_extra
end

function debugger_onBreakpoint()
  if not STATE.active then
    debug_continueFromBreakpoint(co_run)
    return 1
  end

  local rip = tonumber(RIP)
  if rip == ADDR.hit then
    log_player_result()
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function PLAYER1_RESULT_TRACE_RESET_ID()
  STATE.player1_actor_id = 0
  log_line('player1 actor id reset to 0')
end

function PLAYER1_RESULT_TRACE_STOP()
  if not STATE.active then
    return
  end
  remove_bp_all()
  close_log()
  STATE.active = false
  PLAYER1_RESULT_TRACE_STATE = STATE
  print('[player1-result-trace] stopped')
end

local function start()
  open_log()
  STATE.active = true
  PLAYER1_RESULT_TRACE_STATE = STATE
  log_line('player1-result-trace started')
  install_bp()
end

start()
