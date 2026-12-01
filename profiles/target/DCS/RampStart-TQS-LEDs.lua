-- DCS F-16 / Hornet / Tomcat lamp bridge, 2026-11-14.
-- Uses TMHotasLEDSync v2 framing and DCS2Target's documented lamp arguments.
-- No input injection, no Export.lua replacement, no non-loopback traffic.
package.path = package.path .. ';' .. lfs.currentdir() .. '/LuaSocket/?.lua'
local socket = require('socket')
local callbacks, connection = {}, nil
local active, nextConnect, lastFrame = false, 0, 0
local aircraft, lastDiagnostic, lastError = nil, nil, 0
local lamps = {{'N',350},{'L',351},{'R',352},{'W',369},{'Q',396},
               {'A',398},{'Z',423},{'J',400},{'E',424},{'V',402}}
-- Hornet arguments verified against installed MainPanel/lamps.lua.
-- Tomcat arguments from DCS-BIOS F-14 module; OFF flags suppress unpowered flags.
local hornetLamps = {{'N',166},{'L',165},{'R',167},{'W',227}}
local tomcatLamps = {{'N',8301,8300},{'L',8302,8303},{'R',8305,8304},{'W',15001}}
local tomcats = {['F-14B']=true,['F-14A-95-GR']=true,
    ['F-14A-135-GR']=true,['F-14A-135-GR-Early']=true,['F-14BU']=true}
local function note(message)
    log.write('RampStart-TQS-LEDs', log.INFO, message)
end
local function close()
    if connection then pcall(connection.close, connection) end
    connection, aircraft, lastDiagnostic = nil, nil, nil
end
local function send(payload)
    if not connection then return false end
    local length = #payload + 2
    local packet = string.char(length % 256, math.floor(length / 256)) .. payload
    local sent = connection:send(packet)
    if sent ~= #packet then
        close() -- bounded send: never stall a simulation frame retrying writes
        nextConnect = socket.gettime() + 2
        return false
    end
    return true
end
local function connect(now)
    if connection then return true end
    if now < nextConnect then return false end
    nextConnect = now + 2
    local candidate = socket.tcp()
    candidate:settimeout(0.001)
    local ok = candidate:connect('127.0.0.1', 29914)
    if not ok then candidate:close(); return false end
    candidate:setoption('tcp-nodelay', true)
    connection = candidate
    if not send('vDRampStart-1.0') then return false end
    note('Connected to TARGET LED receiver at 127.0.0.1:29914')
    return true
end
local function update()
    if not active then return end
    local now = socket.gettime()
    if now - lastFrame < 0.1 then return end
    -- A long pause can trip the receiver's watchdog. Resend module identity.
    if now - lastFrame > 2 then aircraft = nil end
    lastFrame = now
    if not connect(now) then return end
    local ownship = Export.LoGetSelfData()
    local name = ownship and ownship.Name or ''
    if name ~= aircraft then
        if not send('q') or not send('m' .. name) then return end
        aircraft = name
        note('Aircraft: ' .. (name ~= '' and name or '(none)'))
    end
    local selected = name == 'F-16C_50' and lamps
        or name == 'FA-18C_hornet' and hornetLamps
        or tomcats[name] and tomcatLamps
    if not selected then send('h'); return end
    local device = Export.GetDevice(0)
    if not device or type(device) == 'number' then send('q'); return end
    local fields = {'u'}
    for _, lamp in ipairs(selected) do
        local value = device:get_argument_value(lamp[2]) or 0
        if lamp[3] and (device:get_argument_value(lamp[3]) or 0) >= 0.5 then value = 0 end
        fields[#fields+1] = lamp[1] .. '1' .. (value >= 0.5 and '1' or '0')
    end
    -- These aircraft do not share the F-16 RWR panel semantics; clear all RWR lamps.
    if name ~= 'F-16C_50' then fields[#fields+1] = 'Q10A10Z10J10E10V10' end
    local mech = Export.LoGetMechInfo()
    local brake = mech and mech.speedbrakes and mech.speedbrakes.value or 0
    local percent = math.floor(math.max(0, math.min(1, brake)) * 100 + 0.5)
    fields[#fields+1] = string.format('B3%03d', percent)
    local payload = table.concat(fields)
    -- Full snapshots make reconnects/restarts recover without stale deltas.
    if send(payload) and payload ~= lastDiagnostic then
        note('State ' .. payload)
        lastDiagnostic = payload
    end
end
function callbacks.onSimulationStart()
    close()
    active, nextConnect, lastFrame = true, 0, 0
    note('Started; F-16/Hornet/Tomcat gear and dual speedbrake bars; F-16 RWR enabled')
end
function callbacks.onSimulationStop()
    send('q')
    close()
    active = false
    note('Stopped; LEDs cleared')
end
function callbacks.onSimulationFrame()
    local ok, err = pcall(update)
    if not ok then
        close()
        local now = socket.gettime()
        nextConnect = now + 2
        if now - lastError > 10 then note('Export unavailable: ' .. tostring(err)); lastError = now end
    end
end
DCS.setUserCallbacks(callbacks)
note('Hook loaded')
