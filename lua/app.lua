-- LS034SL Application: STM8S105 UART TL1 Bridge (RGB Light + IR Learn/Send + Button)

_G.STATE = {
  model = "LS034SL", api = 2, mac = wifi.sta.getmac(),
  confirmed = false, revision = 0,
  r = 0,
  g = 0,
  b = 0,
  last_rgb = 0x00ffffff,
  led_type = 0xff,
  led_val = 0,
  last_ir_hex = "",
  last_ir_ts = 0,
  last_verb = 0,
  study = 0
}

local uart_buf = ""
local hdr = false
local fsize = 0

local function to_hex(s)
  return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function from_hex(h)
  return (h:gsub("%s+", ""):gsub("..", function(c) return string.char(tonumber(c, 16) or 0) end))
end

-- One pending HA request. A revision check also covers events between requests.
local pending, wait_ticks, age = nil, 0, 0
local function flush()
  if pending then
    local send = pending
    pending = nil
    pcall(send)
  end
end
local function changed()
  _G.STATE.revision = _G.STATE.revision + 1
  flush()
end

local function set_rgb_val(val)
  if not val or val < 0 or val > 16777215 then return end
  _G.STATE.confirmed = false
  mep.mep_tl1set(1, 0xff, val, 0x04)
  -- Never infer output from a request. Read back after the UART write.
  age = 98
end

local function send_ir_hex(hex)
  if type(hex) ~= "string" or #hex > 534 or #hex % 2 ~= 0 or hex:find("[^%x]") then return false end
  local bin = from_hex(hex)
  if #bin == 0 then return false end
  if #bin < 12 or bin:sub(1, 4) ~= "\000\000\000\000" then
    if #bin > 255 then return false end
    bin = "\000\000\000\0000000\000\011\001" .. string.char(#bin) .. bin
  end
  _G.STATE.last_verb = 0
  local pkt = zpack.pack("A>H>IA", "BL00", 51, #bin, bin)
  zpack.tl1msg(pkt, 51, #bin)
  return true
end

-- CRITICAL: Switch NodeMCU C layer (mep / zpack.tl1msg) to STM8 TL1 UART mode
mep.set_lsrm(3)

-- Setup UART0 for STM8S105 (115200 8N1, no Lua interpreter echo)
uart.setup(0, 115200, 8, uart.PARITY_NONE, uart.STOPBITS_1, 0)
uart.on("data", 0, function(data)
  if #uart_buf < 512 then
    uart_buf = uart_buf .. data
  else
    uart_buf = data
  end
end, 0)

-- Parse incoming TL1 frames from STM8S105 every 100ms
tmr.alarm(3, 100, tmr.ALARM_AUTO, function()
  wait_ticks = wait_ticks + 1
  if wait_ticks >= 80 then flush() end
  age = age + 1
  if age == 100 or age == 120 or age % 150 == 0 then
    mep.mep_tl1get(1)
  end
  if age >= 140 and _G.STATE.confirmed then
    _G.STATE.confirmed = false
    changed()
  end
  if #uart_buf <= 3 then return end
  if not hdr then
    local r, sz, off = ai.odtl1_parse(uart_buf, 0, 0)
    fsize = sz or 0
    if r then hdr = true end
    uart_buf = uart_buf:sub((off or 0) + 1)
  end
  if hdr and #uart_buf >= fsize + 3 then
    hdr = false
    local r, verb, payload = ai.odtl1_parse(uart_buf, 0, 1)
    uart_buf = uart_buf:sub(fsize + 4)
    if r and verb and payload then
      _G.STATE.last_verb = verb
      if verb == 0x83 or verb == 0x84 or verb == 0x43 or verb == 0x87 then
        local _, idx, ty, val = zpack.unpack(payload, "bb>I", 13)
        if idx == 1 and val then
          age = 0
          local notify = not _G.STATE.confirmed or val ~= _G.STATE.led_val or ty ~= _G.STATE.led_type
          _G.STATE.confirmed = true
          _G.STATE.led_type = ty
          _G.STATE.led_val = val
          _G.STATE.on = (val ~= 0)
          if val ~= 0 then
            _G.STATE.last_rgb = val
            _G.STATE.r = bit.band(bit.rshift(val, 16), 0xff)
            _G.STATE.g = bit.band(bit.rshift(val, 8), 0xff)
            _G.STATE.b = bit.band(val, 0xff)
          end
          if notify then changed() end
        end
      elseif verb == 0x0b then
        _G.STATE.last_ir_hex = to_hex(payload)
        _G.STATE.last_ir_ts = tmr.now()
        _G.STATE.study = 0
        changed()
      end
    end
  end
end)

mep.mep_tl1get(1)

-- Physical button on GPIO5 (NodeMCU pin 1):
-- Short press: toggle light; Long press (~5s): open 60s OTA rescue window (blue flash)
gpio.mode(1, gpio.INPUT)
local btn_prev = 1
local btn_hold = 0
tmr.alarm(4, 150, tmr.ALARM_AUTO, function()
  local cur = gpio.read(1)
  if cur == 0 then
    btn_hold = btn_hold + 1
    if btn_hold == 33 then
      _G.RESCUE_OPEN = true
      set_rgb_val(0x000044ff)
      tmr.alarm(2, 60000, tmr.ALARM_SINGLE, function()
        _G.RESCUE_OPEN = false
      end)
    end
  elseif btn_prev == 0 and cur == 1 then
    if btn_hold > 0 and btn_hold < 33 then
      if _G.STATE.on then
        set_rgb_val(0)
      else
        set_rgb_val(_G.STATE.last_rgb)
      end
    end
    btn_hold = 0
  end
  btn_prev = cur
end)

-- Register HTTP API routes
_G.APP_HANDLER = function(conn, method, path, query, body, json_resp)
  if path == "/events" and method == "GET" then
    flush()
    wait_ticks = 0
    pending = function() json_resp(conn, "200 OK", {ok=true, state=_G.STATE}) end
    if tonumber(query:match("rev=(%d+)")) ~= _G.STATE.revision then flush() end
    return true
  elseif path == "/state" and method == "GET" then
    json_resp(conn, "200 OK", { ok = true, state = _G.STATE })
    return true
  elseif path == "/light" and method == "POST" then
    local ok, req = pcall(cjson.decode, body)
    if not ok or type(req) ~= "table" then
      json_resp(conn, "400 Bad Request", { ok = false, err = "invalid json" })
      return true
    end
    if req.on == false or req.on == 0 then
      set_rgb_val(0)
    elseif req.val ~= nil then
      set_rgb_val(tonumber(req.val) or 0)
    elseif req.color ~= nil then
      local c = tostring(req.color):gsub("^#", "")
      set_rgb_val(tonumber(c, 16) or 0)
    elseif req.r ~= nil or req.g ~= nil or req.b ~= nil then
      local r = tonumber(req.r) or _G.STATE.r
      local g = tonumber(req.g) or _G.STATE.g
      local b = tonumber(req.b) or _G.STATE.b
      set_rgb_val(r * 65536 + g * 256 + b)
    elseif req.on == true or req.on == 1 then
      set_rgb_val(_G.STATE.last_rgb)
    end
    json_resp(conn, "200 OK", { ok = true, state = _G.STATE })
    return true
  elseif path == "/ir/send" and method == "POST" then
    local ok, req = pcall(cjson.decode, body)
    if not ok or type(req) ~= "table" or not (req.hex or req.code) then
      json_resp(conn, "400 Bad Request", { ok = false, err = "missing hex" })
      return true
    end
    local sent = send_ir_hex(req.hex or req.code)
    json_resp(conn, "200 OK", { ok = sent })
    return true
  elseif path == "/ir/learn" and method == "POST" then
    local ok, req = pcall(cjson.decode, body)
    local st = (ok and type(req) == "table" and req.state) or 1
    _G.STATE.study = st
    _G.STATE.last_ir_hex = ""
    local a, b = ai.studyst(st, _G.STATE.led_type)
    if a and a ~= 0 then
      local ty, m = mep.getledmod(a, (b or 1) - 1, _G.STATE.led_type, _G.STATE.led_val)
      if m then mep.mep_tl1set(1, ty or 0xff, m, 0x04) end
    end
    json_resp(conn, "200 OK", { ok = true, study = st })
    return true
  end
  return false
end
