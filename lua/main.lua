-- LS034SL Main Entry (replaces stock main.lua via stock LAN OTA)
-- Resets stock init.lua crash counter, boots Wi-Fi + HTTP :80 (with optional token auth
-- and a 30s boot rescue window for /ota/* so you can never lock yourself out).

pcall(function() zpack.writefile("error", "0", 2) end)

_G.APP_LOADED = false
_G.APP_ERR = nil
_G.APP_HANDLER = nil
_G.RESCUE_OPEN = true

local AUTH_TOKEN = nil

local function json_resp(conn, code, tbl)
  local ok, body = pcall(cjson.encode, tbl)
  if not ok then body = '{"ok":false,"err":"json"}' end
  conn:send("HTTP/1.1 " .. code .. "\r\nContent-Type: application/json\r\nContent-Length: " .. #body .. "\r\nConnection: close\r\n\r\n" .. body)
end

local function read_lua_table(fname)
  local s = zpack.readfile(fname, 2)
  if not s and file.open(fname, "r") then
    s = file.read()
    file.close()
  end
  if not s then return nil end
  local f = loadstring("return " .. s)
  if not f then return nil end
  local ok, tb = pcall(f)
  if ok and type(tb) == "table" then return tb end
  return nil
end

local function load_auth()
  local tb = read_lua_table("auth.conf")
  if tb and type(tb.TOKEN) == "string" and #tb.TOKEN > 0 then
    AUTH_TOKEN = tb.TOKEN
  else
    AUTH_TOKEN = nil
  end
end

local function is_authorized(hdr, query, path)
  if not AUTH_TOKEN then return true end
  if path == "/" or path == "/status" then return true end
  if _G.RESCUE_OPEN and path:sub(1, 5) == "/ota/" then return true end
  local tok = query:match("token=([^&]+)")
  if not tok then
    tok = hdr:match("[Aa]uthorization:%s*[Bb]earer%s+([^\r\n]+)")
       or hdr:match("[Xx]%-[Tt]oken:%s*([^\r\n]+)")
  end
  return tok == AUTH_TOKEN
end

local function start_wifi()
  local cfg = read_lua_table("wifi.conf")
  wifi.setmode(wifi.STATION)
  if cfg and cfg.SSID then
    wifi.sta.config(cfg.SSID, cfg.Key or "")
  else
    wifi.sta.config("LifeSmart_AP", "12345678")
  end
  wifi.sta.connect()
  tmr.alarm(5, 25000, tmr.ALARM_SINGLE, function()
    if wifi.sta.getip() == nil then
      wifi.setmode(wifi.STATIONAP)
      wifi.ap.config({ ssid = "LS034SL-Rescue", auth = wifi.OPEN })
    end
  end)
end

local function handle_request(conn, method, path, query, body)
  if path == "/" or path == "/status" then
    return json_resp(conn, "200 OK", {
      ok = true,
      heap = node.heap(),
      ip = wifi.sta.getip() or wifi.ap.getip() or "",
      mac = wifi.sta.getmac(),
      rssi = wifi.sta.getrssi(),
      auth_enabled = (AUTH_TOKEN ~= nil),
      rescue_open = _G.RESCUE_OPEN,
      app_loaded = _G.APP_LOADED,
      app_err = _G.APP_ERR
    })
  elseif path == "/files" then
    return json_resp(conn, "200 OK", { ok = true, files = file.list() })
  elseif path == "/ota/delete" and method == "POST" then
    local fname = query:match("file=([^&]+)")
    if not fname then return json_resp(conn, "400 Bad Request", { ok = false, err = "missing file" }) end
    file.remove(fname)
    if fname == "auth.conf" then load_auth() end
    return json_resp(conn, "200 OK", { ok = true, deleted = fname })
  elseif path == "/ota/reboot" and method == "POST" then
    json_resp(conn, "200 OK", { ok = true, rebooting = true })
    tmr.alarm(6, 500, tmr.ALARM_SINGLE, function() node.restart() end)
    return
  elseif path == "/eval" and method == "POST" then
    local f, err = loadstring(body)
    if not f then return json_resp(conn, "400 Bad Request", { ok = false, err = tostring(err) }) end
    local ok, r1, r2, r3 = pcall(f)
    return json_resp(conn, "200 OK", { ok = ok, r1 = tostring(r1), r2 = tostring(r2), r3 = tostring(r3) })
  elseif _G.APP_HANDLER then
    local ok, handled = pcall(_G.APP_HANDLER, conn, method, path, query, body, json_resp)
    if ok and handled then return end
    if not ok then return json_resp(conn, "500 Internal Server Error", { ok = false, err = tostring(handled) }) end
  end
  json_resp(conn, "404 Not Found", { ok = false, err = "not found", path = path })
end

local function start_http()
  local srv = net.createServer(net.TCP, 15)
  srv:listen(80, function(conn)
    local buf = ""
    local hdr_done = false
    local method, full_path, path, query = "", "", "", ""
    local clen = 0
    local upload_file = nil
    local written = 0

    conn:on("receive", function(c, chunk)
      if upload_file then
        file.write(chunk)
        written = written + #chunk
        if written >= clen then
          file.flush()
          file.close()
          local done_name = upload_file
          upload_file = nil
          if done_name == "auth.conf" then load_auth() end
          json_resp(c, "200 OK", { ok = true, file = done_name, written = written })
        end
        return
      end

      buf = buf .. chunk
      if not hdr_done then
        local i, j = buf:find("\r\n\r\n")
        if not i then return end
        local hdr = buf:sub(1, i - 1)
        buf = buf:sub(j + 1)
        hdr_done = true
        method, full_path = hdr:match("^(%u+)%s+(%S+)")
        method = method or "GET"
        full_path = full_path or "/"
        path, query = full_path:match("^([^?]*)%??(.*)$")
        clen = tonumber(hdr:match("[Cc]ontent%-[Ll]ength:%s*(%d+)")) or 0

        if not is_authorized(hdr, query, path) then
          json_resp(c, "401 Unauthorized", { ok = false, err = "unauthorized" })
          return
        end

        if path == "/ota/upload" and method == "POST" then
          local fname = query:match("file=([^&]+)")
          if not fname or fname == "" then
            json_resp(c, "400 Bad Request", { ok = false, err = "missing file" })
            return
          end
          file.remove(fname)
          if not file.open(fname, "w") then
            json_resp(c, "500 Internal Server Error", { ok = false, err = "open failed" })
            return
          end
          upload_file = fname
          if #buf > 0 then
            file.write(buf)
            written = #buf
            buf = ""
          end
          if written >= clen then
            file.flush()
            file.close()
            upload_file = nil
            if fname == "auth.conf" then load_auth() end
            json_resp(c, "200 OK", { ok = true, file = fname, written = written })
          end
          return
        end
      end

      if hdr_done and #buf >= clen then
        local body = buf:sub(1, clen)
        buf = ""
        handle_request(c, method, path, query, body)
      end
    end)

    conn:on("sent", function(c) c:close() end)
    conn:on("disconnection", function()
      if upload_file then
        pcall(file.close)
        upload_file = nil
      end
    end)
  end)
end

load_auth()
start_wifi()
start_http()

-- Close boot rescue window after 30s
tmr.alarm(2, 30000, tmr.ALARM_SINGLE, function()
  _G.RESCUE_OPEN = false
end)

tmr.alarm(0, 3000, tmr.ALARM_SINGLE, function()
  if file.open("app.lua", "r") then
    file.close()
    local ok, err = pcall(dofile, "app.lua")
    _G.APP_LOADED = ok
    if not ok then _G.APP_ERR = tostring(err) end
  end
end)
