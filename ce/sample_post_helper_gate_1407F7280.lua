-- Crimson Desert post-helper gate sampler
--
-- Focus:
--   sub_1407F7280
--   only protagonist 1
--   only the branch after sub_140677680 helper returns
--
-- What it answers:
--   helper 成功以后，为什么有时不会变成真正的 just 结果？
--
-- Logged addresses:
--   0x1407F77E0  guard helper return gate
--   0x1407F7855  evade helper return gate
--   0x1407F78E9  final tuple already written to result object
--
-- Suggested use:
--   1. 关闭会改结果/时间窗的 AA 和旧的高频 Lua 采样脚本
--   2. 只开这个脚本
--   3. 用主角1重现：
--      - 空举盾
--      - 防御按死但没有精准
--      - 精准防御
--      - 空翻滚
--      - 精准闪避
--   4. 把日志发回：
--      ce/post-helper-gate-1407F7280.log
--
-- If actor id capture is wrong:
--   POST_HELPER_GATE_RESET_ID()
--
-- To stop:
--   POST_HELPER_GATE_STOP()

local CONFIG = {
  log_path = [[D:\Workspace\cpp\CrimsonDesertASI\stamina-spirit\ce\post-helper-gate-1407F7280.log]],
  max_lines = 500,
}

local ADDR = {
  guard_gate = getAddress('CrimsonDesert.exe+7F77E0'),
  evade_gate = getAddress('CrimsonDesert.exe+7F7855'),
  final_after = getAddress('CrimsonDesert.exe+7F78E9'),
}

if getOpenedProcessID() == 0 then
  error('请先在 CE 里附加到 CrimsonDesert.exe，再运行这个脚本。')
end

if POST_HELPER_GATE_STATE and POST_HELPER_GATE_STATE.active then
  print('[post-helper-gate] existing session found, stopping it first')
  POST_HELPER_GATE_STOP()
end

local STATE = {
  active = false,
  log_file = nil,
  player1_actor_id = 0,
  line_count = 0,
  guard_index = 0,
  evade_index = 0,
  final_index = 0,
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
  STATE.line_count = STATE.line_count + 1
  if STATE.line_count >= CONFIG.max_lines then
    print(string.format('[%s] max_lines reached (%d), stopping', ts(), CONFIG.max_lines))
    POST_HELPER_GATE_STOP()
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

local function reg_u32(v)
  if not v then
    return 0
  end
  return tonumber(v) & 0xFFFFFFFF
end

local function reg_u8(v)
  if not v then
    return 0
  end
  return tonumber(v) & 0xFF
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
  log_line(string.format('bp(guard_gate) set @ %s (%s)', hex64(ADDR.guard_gate), try_set_bp(ADDR.guard_gate)))
  log_line(string.format('bp(evade_gate) set @ %s (%s)', hex64(ADDR.evade_gate), try_set_bp(ADDR.evade_gate)))
  log_line(string.format('bp(final_after) set @ %s (%s)', hex64(ADDR.final_after), try_set_bp(ADDR.final_after)))
end

local function remove_bp_all()
  remove_bp(ADDR.guard_gate)
  remove_bp(ADDR.evade_gate)
  remove_bp(ADDR.final_after)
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

local function reason_text(helper_ok, key_ok, already_taken)
  if helper_ok == 0 then
    return 'helper0'
  end
  if key_ok == 0 then
    return 'key0'
  end
  if already_taken ~= 0 then
    return 'already1'
  end
  return 'commit'
end

local function log_guard_gate()
  local gate = gate_player1()
  if not gate then
    return
  end

  local rbp = tonumber(RBP) or 0
  local candidate = tonumber(R14) or 0
  local helper_ok = reg_u8(RBX)
  local key_ok = read_u8(rbp + 0x450) or 0
  local already_guard = reg_u32(RSI)
  local extra = read_u8(rbp + 0x560) or 0
  local pending_evade = reg_u32(RDI)
  local candidate_id = read_u32(candidate + 0x60) or 0
  local mem_has = read_u8(gate.result_obj + 0x22B) or 0
  local mem_guard = read_u32(gate.result_obj + 0x238) or 0
  local mem_evade = read_u32(gate.result_obj + 0x23C) or 0
  local mem_gextra = read_u8(gate.result_obj + 0x240) or 0
  local mem_eextra = read_u8(gate.result_obj + 0x241) or 0
  local would_write = (helper_ok ~= 0 and key_ok ~= 0 and already_guard == 0) and 1 or 0

  STATE.guard_index = STATE.guard_index + 1

  log_line(string.format(
    'guard_gate #%d rip=%s result=%s self=%s actorId=%u cand=%s candId=%u helper=%u key=%u already=%u extra=%u pendingEvade=%u wouldWrite=%u reason=%s mem={has=%u gId=%u eId=%u gX=%u eX=%u}',
    STATE.guard_index,
    hex64(RIP),
    hex64(gate.result_obj),
    hex64(gate.self_actor),
    gate.actor_id,
    hex64(candidate),
    candidate_id,
    helper_ok,
    key_ok,
    already_guard,
    extra,
    pending_evade,
    would_write,
    reason_text(helper_ok, key_ok, already_guard),
    mem_has,
    mem_guard,
    mem_evade,
    mem_gextra,
    mem_eextra
  ))
end

local function log_evade_gate()
  local gate = gate_player1()
  if not gate then
    return
  end

  local rbp = tonumber(RBP) or 0
  local candidate = tonumber(R14) or 0
  local helper_ok = reg_u8(RBX)
  local key_ok = read_u8(rbp + 0x568) or 0
  local already_evade = reg_u32(RDI)
  local extra = read_u8(rbp + 0x570) or 0
  local pending_guard = reg_u32(RSI)
  local candidate_id = read_u32(candidate + 0x60) or 0
  local mem_has = read_u8(gate.result_obj + 0x22B) or 0
  local mem_guard = read_u32(gate.result_obj + 0x238) or 0
  local mem_evade = read_u32(gate.result_obj + 0x23C) or 0
  local mem_gextra = read_u8(gate.result_obj + 0x240) or 0
  local mem_eextra = read_u8(gate.result_obj + 0x241) or 0
  local would_write = (helper_ok ~= 0 and key_ok ~= 0 and already_evade == 0) and 1 or 0

  STATE.evade_index = STATE.evade_index + 1

  log_line(string.format(
    'evade_gate #%d rip=%s result=%s self=%s actorId=%u cand=%s candId=%u helper=%u key=%u already=%u extra=%u pendingGuard=%u wouldWrite=%u reason=%s mem={has=%u gId=%u eId=%u gX=%u eX=%u}',
    STATE.evade_index,
    hex64(RIP),
    hex64(gate.result_obj),
    hex64(gate.self_actor),
    gate.actor_id,
    hex64(candidate),
    candidate_id,
    helper_ok,
    key_ok,
    already_evade,
    extra,
    pending_guard,
    would_write,
    reason_text(helper_ok, key_ok, already_evade),
    mem_has,
    mem_guard,
    mem_evade,
    mem_gextra,
    mem_eextra
  ))
end

local function log_final_after()
  local gate = gate_player1()
  if not gate then
    return
  end

  local rsp = tonumber(RSP) or 0
  local pending_has = read_u8(rsp + 0x30) or 0
  local pending_gextra = read_u8(rsp + 0x31) or 0
  local pending_eextra = read_u8(rsp + 0x32) or 0
  local pending_guard = reg_u32(RSI)
  local pending_evade = reg_u32(RDI)
  local final_has = read_u8(gate.result_obj + 0x22B) or 0
  local final_guard = read_u32(gate.result_obj + 0x238) or 0
  local final_evade = read_u32(gate.result_obj + 0x23C) or 0
  local final_gextra = read_u8(gate.result_obj + 0x240) or 0
  local final_eextra = read_u8(gate.result_obj + 0x241) or 0

  STATE.final_index = STATE.final_index + 1

  log_line(string.format(
    'final #%d rip=%s result=%s self=%s actorId=%u pending={has=%u gId=%u eId=%u gX=%u eX=%u} final={has=%u gId=%u eId=%u gX=%u eX=%u}',
    STATE.final_index,
    hex64(RIP),
    hex64(gate.result_obj),
    hex64(gate.self_actor),
    gate.actor_id,
    pending_has,
    pending_guard,
    pending_evade,
    pending_gextra,
    pending_eextra,
    final_has,
    final_guard,
    final_evade,
    final_gextra,
    final_eextra
  ))
end

function debugger_onBreakpoint()
  if not STATE.active then
    debug_continueFromBreakpoint(co_run)
    return 1
  end

  local rip = tonumber(RIP)
  if rip == ADDR.guard_gate then
    log_guard_gate()
  elseif rip == ADDR.evade_gate then
    log_evade_gate()
  elseif rip == ADDR.final_after then
    log_final_after()
  end

  debug_continueFromBreakpoint(co_run)
  return 1
end

function POST_HELPER_GATE_RESET_ID()
  STATE.player1_actor_id = 0
  log_line('player1 actor id reset to 0')
end

function POST_HELPER_GATE_STOP()
  if not STATE.active then
    return
  end
  remove_bp_all()
  close_log()
  STATE.active = false
  POST_HELPER_GATE_STATE = STATE
  print('[post-helper-gate] stopped')
end

local function start()
  open_log()
  STATE.active = true
  POST_HELPER_GATE_STATE = STATE
  log_line('post-helper-gate sampler started')
  install_bp()
end

start()
