local component  = require("component")
local computer   = require("computer")
local event      = require("event")
local filesystem = require("filesystem")
local process    = require("process")
local shell      = require("shell")

-- ===== 配置 =====
local PORT = 1001
local HOME_DIR = "/home/"
-- =================

local modem = component.modem
modem.open(PORT)

local running = {}

local function checksum(s)
    local h = 0
    for i = 1, #s do
        h = (h * 31 + s:byte(i)) % 2147483647
    end
    return #s .. ":" .. h
end

local function readFile(path)
    if not filesystem.exists(path) then return nil end
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function writeFile(path, content)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "w")
    if not f then return false, err end
    f:write(content)
    f:close()
    if filesystem.exists(path) then pcall(filesystem.remove, path) end
    local ok, rerr = pcall(filesystem.rename, tmp, path)
    if not ok then
        local g = io.open(path, "w")
        if not g then return false, rerr end
        g:write(content)
        g:close()
    end
    return true
end

local function pathOf(id)
    return HOME_DIR .. id .. ".lua"
end

local function startProgram(id)
    local path = pathOf(id)
    if not filesystem.exists(path) then
        return false, "文件不存在"
    end
    if running[id] then
        return false, "已在运行"
    end
    local p = process.create(function()
        pcall(function()
            shell.run(path)
        end)
        running[id] = nil
    end)
    running[id] = p
    return true
end

local function stopProgram(id)
    local p = running[id]
    if not p then
        return false, "未在运行"
    end
    pcall(process.stop, p)
    running[id] = nil
    return true
end

local function reply(sender, ...)
    pcall(modem.send, sender, PORT, ...)
end

while true do
    local ev, _, sender, port, _, tag, a1, a2 = event.pull("modem_message")
    if ev == "modem_message" and port == PORT then
        if tag == "PING" then
            local parts = {}
            local list = filesystem.list(HOME_DIR)
            if list then
                for name in list do
                    local id = name:match("^(.-)%.lua$")
                    if id and id ~= "netrecv" then
                        local c = readFile(pathOf(id)) or ""
                        table.insert(parts, id .. "=" .. checksum(c))
                    end
                end
            end
            table.sort(parts)
            reply(sender, "PONG", table.concat(parts, ","))

        elseif tag == "PUSH" then
            local id, code = a1, a2
            if type(id) ~= "string" or type(code) ~= "string" or id == "netrecv" then
                reply(sender, "ACK_ERROR", tostring(id), "参数错误")
            else
                local path = pathOf(id)
                local old = readFile(path)
                if old == code then
                    reply(sender, "ACK_UNCHANGED", id, checksum(code))
                else
                    local ok, err = writeFile(path, code)
                    if ok then
                        reply(sender, "ACK_UPDATED", id, checksum(code))
                    else
                        reply(sender, "ACK_ERROR", id, tostring(err))
                    end
                end
            end

        elseif tag == "START" then
            local id = a1
            if type(id) ~= "string" then
                reply(sender, "ACK_ERROR", tostring(id), "参数错误")
            else
                local ok, err = startProgram(id)
                if ok then reply(sender, "ACK_STARTED", id)
                else reply(sender, "ACK_ERROR", id, tostring(err)) end
            end

        elseif tag == "STOP" then
            local id = a1
            if type(id) ~= "string" then
                reply(sender, "ACK_ERROR", tostring(id), "参数错误")
            else
                local ok, err = stopProgram(id)
                if ok then reply(sender, "ACK_STOPPED", id)
                else reply(sender, "ACK_ERROR", id, tostring(err)) end
            end

        elseif tag == "REBOOT" then
            reply(sender, "ACK_REBOOT", computer.address())
            computer.pullSignal(0.1)
            computer.reboot()

        elseif tag == "SHUTDOWN" then
            reply(sender, "ACK_SHUTDOWN", computer.address())
            computer.pullSignal(0.1)
            computer.shutdown()
        end
    end
end