-- Weather and air quality for SolarOS. Touch or keyboard, portrait or landscape.
-- Run:  playground run weather-air
-- Data: Open-Meteo forecast and air quality (free, no key). Location comes from an IP lookup
-- (ipwho.is, then ipapi.co); the last good location is remembered, and London is the fallback.
-- The layout fits the canvas on both axes and is centred, and touch uses the same transform as drawing.
-- On a canvas smaller than the layout (such as 320x240) it switches to two pages: current weather and the
-- next hours, then air quality and indoor. Keys: R refreshes, N flips the page, Q or Esc quits.
-- With neither a touch screen nor a keyboard it says so and exits.
local solaros = require("solaros")
local rawgfx, input, storage = solaros.gfx, solaros.input, solaros.storage

------------------------------------------------------------------ settings
local PLACE = "London"                 -- home: used if the location lookup has never worked
local LAT, LON = 51.5072, -0.1276
local TZ = "auto"                        -- Open-Meteo picks the time zone from the coordinates
local LOC_FILE = "/weather/loc.txt"      -- last good location: lat, lon, place
local CACHE_DIR, CACHE_FILE = "/weather", "/weather/cache.txt"
local PRESS = { down = true, press = true, pressed = true, tap = true, touch = true, click = true }
local NH = 8                             -- hours fetched (the landscape screen shows the first 6)

local function url_w()
  return "https://api.open-meteo.com/v1/forecast?latitude=" .. LAT .. "&longitude=" .. LON ..
    "&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m" ..
    "&hourly=temperature_2m,precipitation_probability&forecast_hours=" .. NH ..
    "&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,uv_index_max" ..
    "&timezone=" .. TZ .. "&forecast_days=1"
end
local function url_a()
  return "https://air-quality-api.open-meteo.com/v1/air-quality?latitude=" .. LAT .. "&longitude=" .. LON ..
    "&current=european_aqi,pm10,pm2_5,nitrogen_dioxide,ozone" ..
    "&timezone=" .. TZ
end

------------------------------------------------------------------ scaling
-- The layout is drawn in "units": 400x240 in landscape, 240x400 in portrait. K converts units to pixels and
-- is chosen so the whole layout fits the canvas on BOTH axes; OX/OY centre it. Drawing and touch (to_units)
-- use this one transform. Text is not scaled (one fixed font), only the place it starts from.
local K, OX, OY, P, W, H, TS = 1, 0, 0, false, 400, 240, 1
local compact, page = false, 1   -- compact: the canvas is smaller than the layout, so use two pages
local KB = false          -- a keyboard was ready at start-up: show the key letters on the buttons
local gfx = setmetatable({
  fill_rect = function(x, y, w, h) rawgfx.fill_rect(OX + x * K // 1, OY + y * K // 1, math.max(1, w * K // 1), math.max(1, h * K // 1)) end,
  rect = function(x, y, w, h) rawgfx.rect(OX + x * K // 1, OY + y * K // 1, math.max(1, w * K // 1), math.max(1, h * K // 1)) end,
  text = function(x, y, t) rawgfx.text(OX + x * K // 1, OY + y * K // 1, t) end,
}, { __index = rawgfx })

local function set_canvas(w, h)
  W, H = w, h
  P = H > W
  local uw, uh = 400, 240
  if P then uw, uh = 240, 400 end
  K = math.min(W / uw, H / uh)             -- fit both axes
  OX = math.floor((W - uw * K) / 2)        -- centre what is left over
  OY = math.floor((H - uh * K) / 2)
  TS = 1
  -- Text cannot shrink, so below this the full layout crowds. Draw the two-page layout in plain pixels.
  compact = K < 0.97
  if compact then K, OX, OY = 1, 0, 0 end
end

-- Re-read the canvas size (the screen can rotate while the app is open). True if it changed.
local function relayout()
  local ok, w, h = pcall(rawgfx.size)
  if not ok or not w or not h then return false end
  if w ~= W or h ~= H then
    set_canvas(w, h)
    return true
  end
  return false
end

-- Touch pixels to layout units: the exact inverse of how gfx draws (same K, same offset).
local function to_units(px, py)
  return (px / TS - OX) / K, (py / TS - OY) / K
end

------------------------------------------------------------------ big digits (seven segment)
local SEG = {
  ["0"] = "abcdef", ["1"] = "bc", ["2"] = "abged", ["3"] = "abgcd", ["4"] = "fgbc",
  ["5"] = "afgcd", ["6"] = "afgedc", ["7"] = "abc", ["8"] = "abcdefg", ["9"] = "abcdfg",
  ["-"] = "g", [" "] = "",
}
-- filled bar with chamfered ends (reads as slightly rounded). horizontal if w >= h.
local function pill(x, y, w, h)
  local r = math.min(2, (math.min(w, h) - 1) // 2)
  if r <= 0 then gfx.fill_rect(x, y, w, h); return end
  if w >= h then
    gfx.fill_rect(x, y + r, w, h - 2 * r)
    for i = 0, r - 1 do
      local ins = r - i
      gfx.fill_rect(x + ins, y + i, w - 2 * ins, 1)
      gfx.fill_rect(x + ins, y + h - 1 - i, w - 2 * ins, 1)
    end
  else
    gfx.fill_rect(x + r, y, w - 2 * r, h)
    for i = 0, r - 1 do
      local ins = r - i
      gfx.fill_rect(x + i, y + ins, 1, h - 2 * ins)
      gfx.fill_rect(x + w - 1 - i, y + ins, 1, h - 2 * ins)
    end
  end
end
local function glyph(ch, x, y, w, h, t)
  if ch == ":" then
    gfx.fill_rect(x + w // 2 - t // 2, y + h // 3, t, t)
    gfx.fill_rect(x + w // 2 - t // 2, y + 2 * h // 3, t, t)
    return
  elseif ch == "." then
    gfx.fill_rect(x + w // 2 - t // 2, y + h - t, t, t)
    return
  end
  local s = SEG[ch]
  if not s or s == "" then return end
  local mid = y + (h - t) // 2
  local function has(c) return s:find(c, 1, true) ~= nil end
  if has("a") then pill(x, y, w, t) end
  if has("g") then pill(x, mid, w, t) end
  if has("d") then pill(x, y + h - t, w, t) end
  if has("f") then pill(x, y, t, h // 2 + t // 2) end
  if has("b") then pill(x + w - t, y, t, h // 2 + t // 2) end
  if has("e") then pill(x, mid, t, h - (mid - y)) end
  if has("c") then pill(x + w - t, mid, t, h - (mid - y)) end
end
-- returns x after the last glyph
local function bignum(str, x, y, w, h, t)
  for ch in str:gmatch(".") do
    if ch == ":" or ch == "." then
      glyph(ch, x, y, t * 2, h, t); x = x + t * 2 + 3
    else
      glyph(ch, x, y, w, h, t); x = x + w + 6
    end
  end
  return x
end

------------------------------------------------------------------ data
local WMO = {
  [0] = "Clear", [1] = "Mostly clear", [2] = "Part cloudy", [3] = "Overcast",
  [45] = "Fog", [48] = "Rime fog", [51] = "Light drizzle", [53] = "Drizzle", [55] = "Heavy drizzle",
  [56] = "Freezing drizzle", [57] = "Freezing drizzle", [61] = "Light rain", [63] = "Rain", [65] = "Heavy rain",
  [66] = "Freezing rain", [67] = "Freezing rain", [71] = "Light snow", [73] = "Snow", [75] = "Heavy snow",
  [77] = "Snow grains", [80] = "Light showers", [81] = "Showers", [82] = "Heavy showers",
  [85] = "Snow showers", [86] = "Snow showers", [95] = "Thunderstorm", [96] = "Thunder + hail", [99] = "Thunder + hail",
}

local function aqi_label(a)
  if not a then return "n/a" end
  if a <= 20 then return "GOOD" elseif a <= 40 then return "FAIR" elseif a <= 60 then return "MODERATE"
  elseif a <= 80 then return "POOR" elseif a <= 100 then return "VERY POOR" end
  return "EXTREMELY POOR"
end

-- one plain English line per band (23 characters max, it has to fit the landscape column)
local function aqi_advice(a)
  if not a then return "no air data yet" end
  if a <= 20 then return "Clean air, enjoy it"
  elseif a <= 40 then return "Fine for most people"
  elseif a <= 60 then return "Sensitive folk: go easy"
  elseif a <= 80 then return "Limit time outdoors"
  elseif a <= 100 then return "Stay in if you can" end
  return "Avoid outdoor effort"
end

local function num(body, key)
  return tonumber(body:match('"' .. key .. '":(%-?[%d%.]+)'))
end
local function first_of(body, key)   -- first element of "key":[a,b,...]
  return tonumber(body:match('"' .. key .. '":%[(%-?[%d%.]+)'))
end

local FIELDS = { "temp", "feels", "hum", "wind", "code", "hi", "lo", "rain", "uv",
                 "aqi", "pm25", "pm10", "no2", "o3" }

-- the "hourly" object holds flat arrays (no nested braces). d.hrs = { {h=hour, t=temp, r=rain %}, ... }
-- With forecast_hours the first entry is the current hour.
local function parse_hourly(b, d)
  local hs = b:match('"hourly":{(.-)}')
  if not hs then return end
  local function arr(key) return hs:match('"' .. key .. '":%[([^%]]*)%]') end
  local ts, tp, pr = arr("time"), arr("temperature_2m"), arr("precipitation_probability")
  if not (ts and tp) then return end
  local hrs, temps, rains = {}, {}, {}
  for h in ts:gmatch("T(%d+):") do hrs[#hrs + 1] = tonumber(h) end
  local n = 0
  for v in tp:gmatch("[^,]+") do n = n + 1; temps[n] = tonumber(v) end      -- "null" stays nil, keep the index
  n = 0
  if pr then for v in pr:gmatch("[^,]+") do n = n + 1; rains[n] = tonumber(v) end end
  local out = {}
  for i = 1, math.min(NH, #hrs) do out[i] = { h = hrs[i], t = temps[i], r = rains[i] } end
  if #out > 0 then d.hrs = out end
end

local function parse_weather(b, d)
  d.temp = num(b, "temperature_2m"); d.hum = num(b, "relative_humidity_2m")
  d.feels = num(b, "apparent_temperature"); d.code = num(b, "weather_code")
  d.wind = num(b, "wind_speed_10m")
  d.hi = first_of(b, "temperature_2m_max"); d.lo = first_of(b, "temperature_2m_min")
  d.rain = first_of(b, "precipitation_probability_max"); d.uv = first_of(b, "uv_index_max")
  local t = b:match('"current":{"time":"[%d%-]+T(%d+:%d+)"')
  if t then d.obs = t end
  parse_hourly(b, d)
end
local function parse_air(b, d)
  d.aqi = num(b, "european_aqi"); d.pm25 = num(b, "pm2_5"); d.pm10 = num(b, "pm10")
  d.no2 = num(b, "nitrogen_dioxide"); d.o3 = num(b, "ozone")
end

local function safe_read(path)
  local ok, data = pcall(storage.read_file, path, 4096)
  if ok and type(data) == "string" and #data > 0 then return data end
end
local function save_cache(d)
  local out = {}
  for _, k in ipairs(FIELDS) do if d[k] then out[#out + 1] = k .. "=" .. d[k] end end
  if d.obs then out[#out + 1] = "obs=" .. d.obs end
  if d.hrs then               -- hrs=hour:temp:rain,...  ("-" for a missing value)
    local o = {}
    for i, e in ipairs(d.hrs) do
      o[i] = e.h .. ":" .. (e.t and math.floor(e.t + 0.5) or "-") .. ":" .. (e.r and math.floor(e.r + 0.5) or "-")
    end
    out[#out + 1] = "hrs=" .. table.concat(o, ",")
  end
  pcall(storage.makedirs, CACHE_DIR)
  pcall(storage.write_file, CACHE_FILE, table.concat(out, "\n") .. "\n")
end
local function load_cache()
  local s = safe_read(CACHE_FILE)
  if not s then return nil end
  local d = {}
  for k, v in s:gmatch("(%w+)=([^\n]+)") do
    if k == "obs" then d[k] = v
    elseif k == "hrs" then
      local list = {}
      for h, t, r in v:gmatch("([^:,]+):([^:,]+):([^:,]+)") do
        if tonumber(h) then list[#list + 1] = { h = tonumber(h), t = tonumber(t), r = tonumber(r) } end
      end
      if #list > 0 then d.hrs = list end
    else d[k] = tonumber(v) end
  end
  return d
end

------------------------------------------------------------------ input helpers
local function clock_ms()
  for _, n in ipairs({ "ticks_ms", "uptime_ms", "monotonic_ms", "millis", "now_ms" }) do
    local f = solaros.time and solaros.time[n]
    if type(f) == "function" then
      local ok, v = pcall(f)
      if ok and type(v) == "number" then return v end
    end
  end
end

-- True if a ready input source of this class ("touch", "keyboard") is registered. If the list cannot be
-- read at all, return `default` rather than lock a working device out.
local function has_source(class, default)
  if type(input.sources) ~= "function" then return default end
  local ok, list = pcall(input.sources)
  if not ok or type(list) ~= "table" then return default end
  for _, s in ipairs(list) do
    if type(s) == "table" and s.ready and s.source_class_name == class then return true end
  end
  return false
end

-- Waits up to ms for a key or a touch/gesture event. Returns the key code (or nil) and the event (or nil).
-- Keys come from rawgfx.getch, which waits out its timeout when a keyboard is present. If it came back at
-- once there is no keyboard to wait on, so wait in input.read instead of spinning.
local has_getch = type(rawgfx.getch) == "function"
local function poll(ms)
  local code, t0 = nil, clock_ms()
  if has_getch then
    local ok, v = pcall(rawgfx.getch, ms)
    if not ok then has_getch = false
    elseif type(v) == "number" and v > 0 then code = v end
  end
  local ev
  if not code then
    local t1 = clock_ms()
    local blocked = has_getch and t0 and t1 and (t1 - t0) >= ms * 0.8
    local ok, e = pcall(input.read, blocked and 0 or ms)
    if ok then ev = e end
  end
  return code, ev
end

-- R refreshes, Q or Esc quits.
local function key_action(code)
  if not code then return nil end
  if code == 113 or code == 81 or code == 27 or code == rawgfx.KEY_ESCAPE then return "quit" end
  if code == 114 or code == 82 then return "refresh" end
  if code == 110 or code == 78 then return "page" end
end

------------------------------------------------------------------ quit swipe (in from the left edge)
-- The app watches for the edge-swipe event itself (the shell-level key chord does not close apps).
-- Gesture field names (gesture_name, direction_name) were confirmed on the Sticky. Any other gesture is
-- shown in the footer.
local want_quit = false
local last_gesture = ""
local draw_cur = nil   -- set in main(): redraws the current screen

local function is_quit(ev)
  if not ev or ev.type ~= "gesture" then return false end
  local g = string.lower(tostring(ev.gesture_name or ev.name or ""))
  local dir = string.lower(tostring(ev.direction_name or ev.direction or ""))
  last_gesture = g .. "/" .. dir
  return g:find("edge", 1, true) ~= nil and dir == "east"
end

-- Wait about ms without needing a time API. A quit swipe or the Q or Esc key during the wait is noticed.
local function pause(ms)
  for _ = 1, math.max(1, (ms + 99) // 100) do
    local code, ev = poll(100)
    if is_quit(ev) or key_action(code) == "quit" then want_quit = true; return end
  end
end

------------------------------------------------------------------ network
-- diag is drawn in the footer so a failed refresh shows WHY (photo it and send it over)
local diag = ""
local last_err = ""

local function wifi_text()
  local ok, t = pcall(solaros.wifi.status_text)
  return ok and tostring(t) or "?"
end

local function short(s, n)
  s = tostring(s or ""):gsub("%s+", " ")
  return #s > n and s:sub(1, n) or s
end

local we_started = false   -- true if this run switched the radio on (we switch it off again on exit)

local function try_get(url)
  local ok, res = pcall(solaros.http.request, "GET", url, nil, nil, 15000)
  if ok and type(res) == "table" and res.status_code == 200 and res.body then return res.body end
  last_err = ok and ("HTTP " .. tostring(type(res) == "table" and res.status_code or res)) or tostring(res)
end

local function show(n, redraw)
  diag = "wifi:" .. short(wifi_text(), 10) .. " t" .. n .. " " .. short(last_err, 22)
  if redraw then redraw() end
end

-- Patient fetch. connect_saved is called ONCE per kick (calling it repeatedly can restart
-- the association). If nothing works after ~20s, do one full stop/start kick, then wait again.
-- A quit swipe during a wait gives up at once (an HTTP request already in flight still has to finish).
local function http_get(url, redraw)
  for round = 1, 2 do
    for n = 1, 10 do
      if want_quit then return nil end
      local body = try_get(url)
      if body then return body end
      show(n, redraw)
      pause(2000)
    end
    if round == 1 then
      if want_quit then return nil end
      diag = "kick: restarting wifi"
      if redraw then redraw() end
      pcall(solaros.wifi.stop); pause(1500)
      pcall(solaros.wifi.start); pause(1000)
      pcall(solaros.wifi.connect_saved)
      we_started = true
      pause(3000)
    end
  end
  return nil
end

-- Where am I? IP geolocation (no GPS on the Sticky). Rough: city level, and on a phone hotspot it can be
-- the carrier's gateway city. Two services with the same JSON keys; falls back to the last good location.
local LOC_URLS = { "https://ipwho.is/", "https://ipapi.co/json/" }

local function load_loc()
  local s = safe_read(LOC_FILE)
  if not s then return end
  local la, lo, name = s:match("^(%-?[%d%.]+)\n(%-?[%d%.]+)\n([^\n]*)")
  if la and lo then LAT, LON, PLACE = tonumber(la), tonumber(lo), (name ~= "" and name or PLACE) end
end

local function locate()
  for _, u in ipairs(LOC_URLS) do
    if want_quit then return false end
    local ok, res = pcall(solaros.http.request, "GET", u, nil, nil, 10000)
    if ok and type(res) == "table" and res.status_code == 200 and res.body then
      local b = res.body
      local la, lo = tonumber(b:match('"latitude":%s*(%-?[%d%.]+)')), tonumber(b:match('"longitude":%s*(%-?[%d%.]+)'))
      local city = b:match('"city":%s*"([^"]*)"')
      if la and lo and math.abs(la) <= 90 and math.abs(lo) <= 180 then
        LAT, LON = la, lo
        PLACE = (city and city ~= "") and city or string.format("%.2f,%.2f", la, lo)
        pcall(storage.makedirs, CACHE_DIR)
        pcall(storage.write_file, LOC_FILE, string.format("%.4f\n%.4f\n%s\n", la, lo, PLACE))
        return true
      end
    end
  end
  return false
end

-- returns true if fresh data was fetched
local function refresh(d, say, redraw)
  last_err, diag = "", ""
  say("connecting...")
  if wifi_text() == "off" then   -- only switch on if it is off; otherwise reuse the link
    pcall(solaros.wifi.start); we_started = true
    pause(800)
    pcall(solaros.wifi.connect_saved)
    pause(2500)
  end
  if want_quit then return false end
  say("locating...")
  local located = locate()
  if want_quit then return false end
  say(located and ("fetching " .. short(PLACE, 12) .. "...") or "fetching (old location)...")
  local bw = http_get(url_w(), redraw)
  local ba = bw and http_get(url_a(), redraw)
  if not bw then return false end
  parse_weather(bw, d)
  if ba then parse_air(ba, d) end
  save_cache(d)
  diag = ""
  return true
end

------------------------------------------------------------------ drawing
local btns = {}
local function btn(x, y, w, h, id, label) return { x = x, y = y, w = w, h = h, id = id, label = label } end
local function hit(b, x, y) return x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h end

local function draw_button(b)
  gfx.color(gfx.WHITE); gfx.fill_rect(b.x, b.y, b.w, b.h)
  gfx.color(gfx.BLACK); gfx.rect(b.x, b.y, b.w, b.h)
  gfx.font(gfx.FONT_BOLD)
  gfx.text(b.x + 8, b.y + b.h // 2 + 4, b.label)
end

local function f0(v)
  if not v then return "--" end
  local s = string.format("%.0f", v)
  return s == "-0" and "0" or s
end
local function f1(v) return v and string.format("%.1f", v) or "--" end

local function indoor()
  local t, h
  pcall(function() t = solaros.sensors.temperature(); h = solaros.sensors.humidity() end)
  return t, h
end

-- Next-hours strip. y is the baseline of the hour labels. Per column: hour, temp, rain bar (full = 100%),
-- rain chance. Plain black and white. Text is assumed 8 px per character (FONT_BOLD), which is 8 / K units.
local function draw_hours(d, x, y, w, n, bh)
  gfx.color(gfx.BLACK); gfx.font(gfx.FONT_BOLD)
  local hs = d.hrs
  if not hs or #hs == 0 then gfx.text(x, y + 20, "no hourly data yet"); return end
  n = math.min(n, #hs)
  local cw = w // n
  local function mid(cx, base, s) gfx.text(cx + (cw - math.floor(8 * #s / K)) // 2, base, s) end
  for i = 1, n do
    local e, cx = hs[i], x + (i - 1) * cw
    mid(cx, y, i == 1 and "NOW" or string.format("%02d", e.h))
    mid(cx, y + 16, f0(e.t))
    local bx = cx + cw // 2 - 6
    gfx.rect(bx, y + 22, 12, bh + 2)
    local rs = "--"
    if e.r then
      local fh = math.floor(bh * math.min(e.r, 100) / 100 + 0.5)
      if fh > 0 then gfx.fill_rect(bx, y + 23 + bh - fh, 12, fh) end
      rs = e.r >= 100 and "100" or (f0(e.r) .. "%")
    end
    mid(cx, y + bh + 37, rs)
  end
end

local status_line = ""

------------------------------------------------------------------ two pages for small canvases
-- Page 1: current weather and the next hours. Page 2: air quality and indoor. Wide and short canvases
-- (480x222, 384x168) use two columns; squarer ones (320x240, 240x320) stack everything. Plain pixels, K = 1.
local function compact_buttons(y, h)
  local gap = 6
  local bw = (W - 24 - 2 * gap) // 3
  local base = { "REFRESH", page == 1 and "NEXT" or "BACK", "QUIT" }
  local keys = { "R", "N", "Q" }
  local with = KB
  for i = 1, 3 do if 8 * (#base[i] + 2) + 8 > bw then with = false end end   -- no room for the letters
  local ids = { "refresh", "page", "quit" }
  btns = {}
  for i = 1, 3 do
    btns[i] = btn(12 + (i - 1) * (bw + gap), y, bw, h, ids[i], with and (keys[i] .. " " .. base[i]) or base[i])
  end
end

local function compact_air(d, x, y, st, cols)
  gfx.text(x, y, "AIR QUALITY")
  gfx.text(x, y + st, short(aqi_label(d.aqi) .. (d.aqi and ("  (AQI " .. f0(d.aqi) .. ")") or ""), cols))
  gfx.text(x, y + 2 * st, short(aqi_advice(d.aqi), cols))
  gfx.text(x, y + 3 * st, short("PM2.5 " .. f1(d.pm25) .. "  PM10 " .. f1(d.pm10), cols))
  gfx.text(x, y + 4 * st, short("NO2 " .. f0(d.no2) .. "  O3 " .. f0(d.o3) .. " ug/m3", cols))
end

local function compact_indoor(x, y, cols)
  local it, ih = indoor()
  gfx.text(x, y, "INDOOR")
  gfx.text(x, y + 18, short(f1(it) .. " C   " .. f0(ih) .. "% humidity", cols))
end

local function draw_compact(d)
  local wide = H < 232
  local bh = 24
  local by = H - bh - (wide and 5 or 6)
  local hy = wide and 14 or 16
  local split = W // 2 + (W > 400 and 10 or 0)
  local colc = (split - 8 - 12) // 8                         -- characters that fit in the left column
  local desc = WMO[d.code or -1] or "--"
  gfx.clear(gfx.WHITE)
  gfx.color(gfx.BLACK)
  gfx.font(gfx.FONT_BOLD)
  -- header: place and observation time, or what the app is doing (fetching, offline)
  local s = diag ~= "" and diag or status_line
  if s == "" or s == "updated just now" then s = d.obs and ("as of " .. d.obs) or "" end
  local hc = wide and colc or (W - 12 - 44) // 8
  gfx.text(12, hy, short(short(PLACE, 10) .. "  " .. s, hc))
  gfx.text(W - 44, hy, page .. "/2")
  if wide then
    gfx.fill_rect(split - 8, 8, 1, by - 12)
    if page == 1 then
      local bigh = H < 200 and 34 or 40
      local x = bignum(f0(d.temp), 12, 22, 22, bigh, 4)
      gfx.text(x + 2, 22 + bigh // 2, "C")
      local y0 = 22 + bigh + 18
      gfx.text(12, y0, short(desc, colc))
      gfx.text(12, y0 + 16, short("Feels " .. f0(d.feels) .. "C  Hi " .. f0(d.hi) .. "  Lo " .. f0(d.lo), colc))
      gfx.text(12, y0 + 32, short("Hum " .. f0(d.hum) .. "%  Wind " .. f0(d.wind) .. " km/h", colc))
      gfx.text(12, y0 + 48, short("Rain " .. f0(d.rain) .. "%  UV " .. f1(d.uv), colc))
      gfx.text(split, hy, "NEXT HOURS")
      local hs = d.hrs
      if not hs or #hs == 0 then
        gfx.text(split, 32, "no hourly data yet")
      else
        local n = math.min(H < 200 and 5 or 6, #hs)
        local rowh = (by - 30) // (H < 200 and 5 or 6)
        for i = 1, n do
          local e, yy = hs[i], 32 + (i - 1) * rowh
          local rs = e.r and (f0(e.r) .. "%") or "--"
          gfx.text(split, yy, string.format("%3s %3sC %4s", i == 1 and "NOW" or string.format("%02d", e.h), f0(e.t), rs))
          gfx.rect(split + 112, yy - 9, 60, 8)
          if e.r then
            local fw = math.floor(58 * math.min(e.r, 100) / 100 + 0.5)
            if fw > 0 then gfx.fill_rect(split + 113, yy - 8, fw, 7) end
          end
        end
      end
    else
      compact_air(d, 12, 38, H < 200 and 17 or 20, colc)
      compact_indoor(split, 38, (W - split - 12) // 8)
    end
  else
    if page == 1 then
      local x = bignum(f0(d.temp), 12, 26, 26, 44, 5)
      gfx.text(x + 2, 56, "C")
      local dx = x + 26
      gfx.text(dx, 44, short(desc, (W - dx - 8) // 8))
      gfx.text(dx, 64, "Feels " .. f0(d.feels) .. "C")
      gfx.text(12, 98, "Hi " .. f0(d.hi) .. "  Lo " .. f0(d.lo) .. "   Rain " .. f0(d.rain) .. "%")
      gfx.text(12, 114, "Humidity " .. f0(d.hum) .. "%   Wind " .. f0(d.wind) .. " km/h")
      gfx.text(12, 130, "UV " .. f1(d.uv))
      gfx.fill_rect(12, 138, W - 24, 1)
      draw_hours(d, 12, 154, W - 24, 6, 12)
    else
      compact_air(d, 12, 44, 20, (W - 24) // 8)
      compact_indoor(12, 156, (W - 24) // 8)
    end
  end
  compact_buttons(by, bh)
  for _, b in ipairs(btns) do draw_button(b) end
  gfx.present()
end

local function draw(d, fresh)
  if relayout() then diag = "canvas " .. W .. "x" .. H end
  if compact then return draw_compact(d) end
  gfx.clear(gfx.WHITE)
  gfx.color(gfx.BLACK)
  gfx.font(gfx.FONT_BOLD)
  local desc = WMO[d.code or -1] or "--"
  local it, ih = indoor()

  local function air_block(x, y, st)
    gfx.font(gfx.FONT_BOLD)
    gfx.text(x, y, "AIR QUALITY")
    gfx.text(x, y + st, aqi_label(d.aqi) .. (d.aqi and ("  (AQI " .. f0(d.aqi) .. ")") or ""))
    gfx.text(x, y + 2 * st, aqi_advice(d.aqi))
    gfx.text(x, y + 3 * st, "PM2.5 " .. f1(d.pm25) .. "  PM10 " .. f1(d.pm10))
    gfx.text(x, y + 4 * st, "NO2 " .. f0(d.no2) .. "  O3 " .. f0(d.o3) .. " ug/m3")
  end
  local function indoor_block(x, y)
    gfx.text(x, y, "INDOOR")
    gfx.text(x, y + 18, f1(it) .. " C   " .. f0(ih) .. "% humidity")
  end

  if P then
    gfx.text(12, 18, short(PLACE, 14) .. "  " .. (d.obs and ("as of " .. d.obs) or ""))
    local x = bignum(f0(d.temp), 12, 30, 26, 44, 5)
    gfx.text(x + 4, 52, "C")
    gfx.text(12, 90, desc)
    gfx.text(12, 108, "Feels " .. f0(d.feels) .. "C   Hi " .. f0(d.hi) .. "  Lo " .. f0(d.lo))
    gfx.text(12, 124, "Humidity " .. f0(d.hum) .. "%   Wind " .. f0(d.wind) .. " km/h")
    gfx.text(12, 140, "Rain chance " .. f0(d.rain) .. "%   UV " .. f1(d.uv))
    gfx.fill_rect(12, 152, 216, 1)
    draw_hours(d, 12, 168, 216, 8, 22)
    gfx.fill_rect(12, 236, 216, 1)
    air_block(12, 252, 16)
    indoor_block(12, 334)
    btns = { btn(12, 358, 108, 24, "refresh", KB and "R REFRESH" or "REFRESH"), btn(126, 358, 102, 24, "quit", KB and "Q QUIT" or "QUIT") }
    gfx.text(12, 394, short(diag ~= "" and diag or status_line, 28))
  else
    gfx.text(12, 18, short(PLACE, 14) .. "  " .. (d.obs and ("as of " .. d.obs) or ""))
    local x = bignum(f0(d.temp), 12, 28, 26, 44, 5)
    gfx.text(x + 4, 50, "C")
    gfx.text(12, 90, desc)
    gfx.text(12, 108, "Feels " .. f0(d.feels) .. "C   Hi " .. f0(d.hi) .. "  Lo " .. f0(d.lo))
    gfx.text(12, 124, "Humidity " .. f0(d.hum) .. "%   Wind " .. f0(d.wind) .. " km/h")
    gfx.text(12, 140, "Rain chance " .. f0(d.rain) .. "%   UV " .. f1(d.uv))
    gfx.fill_rect(12, 150, 176, 1)
    draw_hours(d, 12, 162, 176, 6, 18)
    gfx.fill_rect(200, 10, 1, 225)
    air_block(212, 18, 18)
    indoor_block(212, 112)
    btns = { btn(212, 150, 84, 30, "refresh", KB and "R REFRESH" or "REFRESH"), btn(302, 150, 86, 30, "quit", KB and "Q QUIT" or "QUIT") }
    gfx.text(212, 205, short(status_line, 23))
    gfx.text(212, 222, short(diag, 23))
  end
  for _, b in ipairs(btns) do draw_button(b) end
  gfx.present()
end

------------------------------------------------------------------ input / main
-- idle timeout: quit after IDLE_S seconds without a tap or key so the CPU can rest
local IDLE_S = 180

-- Waits for something to do. Returns "tap", x, y (layout units), or "refresh", "page" or "quit" (from a key), or
-- "redraw" (the screen rotated), or nil to quit (swipe, idle, or the system asked us to exit).
local function wait_tap()
  local t0, ticks = clock_ms(), 0
  while not solaros.should_exit() do
    local code, ev = poll(200)
    if ev or code then t0, ticks = clock_ms(), 0 else ticks = ticks + 1 end
    local t1 = clock_ms()
    if (t0 and t1 and t1 - t0 > IDLE_S * 1000) or (not t1 and ticks > IDLE_S * 5) then return nil end
    local cw, ch = rawgfx.size()
    if cw ~= W or ch ~= H then return "redraw" end
    if code then
      local a = key_action(code)
      if a == "quit" then return nil end
      if a then return a end
    end
    if ev and ev.type == "gesture" then
      if is_quit(ev) then return nil end
      -- not the quit swipe: show what arrived, then carry on
      diag = "gesture " .. short(last_gesture, 24)
      if draw_cur then draw_cur() end
    end
    if ev and ev.type == "pointer" and ev.mode == input.MODE_ABSOLUTE then
      if ev.x > W or ev.y > H then TS = 2 end
      if PRESS[string.lower(tostring(ev.action_name or ""))] then
        local x, y = to_units(ev.x, ev.y)
        return "tap", x, y
      end
    end
  end
end

-- Shown when there is neither a touch screen nor a keyboard: say so, then leave after a few seconds.
local function no_input_screen()
  local w, h = rawgfx.size()
  set_canvas(w, h)
  gfx.clear(gfx.WHITE)
  gfx.color(gfx.BLACK)
  gfx.font(gfx.FONT_BOLD)
  gfx.text(12, 30, "WEATHER")
  gfx.text(12, 60, "No touchscreen or keyboard")
  gfx.text(12, 80, "found. Weather needs one.")
  gfx.text(12, 110, "Exiting in a moment.")
  gfx.present()
  for _ = 1, 40 do
    if solaros.should_exit() then return end
    poll(250)
  end
end

local function main()
  local touch = has_source("touch", true)      -- cannot tell: assume yes
  KB = has_source("keyboard", false)
  if not touch and not KB then return no_input_screen() end
  local w, h = rawgfx.size()
  set_canvas(w, h)
  load_loc()
  local d = load_cache() or {}
  status_line = d.obs and "cached - fetching..." or "fetching..."
  draw_cur = function() draw(d) end
  draw(d)
  local function say(s) status_line = s; draw(d) end
  local function redraw() draw(d) end
  local ok = refresh(d, say, redraw)
  if want_quit then return end
  status_line = ok and "updated just now" or ("offline - cached" .. (d.obs and (" " .. d.obs) or ""))
  draw(d)
  input.clear()
  while not solaros.should_exit() and not want_quit do
    local kind, x, y = wait_tap()
    if not kind then break end
    local go = (kind == "refresh")
    local flip = (kind == "page")
    if kind == "redraw" then
      draw(d)
    elseif kind == "tap" then
      for _, b in ipairs(btns) do
        if hit(b, x, y) then
          if b.id == "quit" then return end
          if b.id == "page" then flip = true else go = true end
        end
      end
    end
    if flip and compact then
      page = page == 1 and 2 or 1
      draw(d)
    end
    if go then
      ok = refresh(d, say, redraw)
      if want_quit then return end
      status_line = ok and "updated just now" or "offline - cached"
      draw(d)
    end
  end
end

rawgfx.begin()
local okm, err = pcall(main)
rawgfx["end"]()
if we_started then pcall(solaros.wifi.disconnect); pcall(solaros.wifi.stop) end
if not okm then error(err) end
