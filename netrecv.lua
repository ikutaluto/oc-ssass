local component  = require("component")
local computer   = require("computer")
local event      = require("event")
local filesystem = require("filesystem")
local shell      = require("shell")
local thread     = require("thread")
local term       = require("term")
local tty        = require("tty")
local unicode    = require("unicode")

local PORT = 1001
local HOME_DIR = "/home/"

local modem = component.modem
pcall(modem.setStrength, 10000)
modem.open(PORT)

local running = {}
local lastState = {}
local lastError = {}

local gpu = component.gpu
local W, H = 80, 25
if gpu then
    W, H = gpu.getResolution()
end

local function hideCursor()
    pcall(term.setCursorBlink, false)
    local win = tty.window
    if not win then return end
    win.blink = false
    local cur = win.cursor
    if type(cur) ~= "table" then return end
    if cur.hide_blink ~= true then
        local raw = cur.echo
        if type(raw) ~= "function" then return end
        cur.echo = function(self, arg, num)
            if arg == nil or arg == true then return end
            return raw(self, arg, num)
        end
        cur.hide_blink = true
    end
    pcall(cur.echo, cur, false)
end

hideCursor()
event.timer(1, hideCursor)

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
    if filesystem.exists(path) then
        pcall(filesystem.remove, path)
    end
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

local function makeEnv(id)
    local y = 1
    local function out(s)
        if not gpu then return end
        s = tostring(s)
        for line in (s .. "\n"):gmatch("(.-)\n") do
            if #line > W then
                line = line:sub(1, W)
            end
            if y > H then
                hideCursor()
                gpu.setBackground(0x000000)
                gpu.fill(1, 1, W, H, " ")
                y = 1
            end
            gpu.set(1, y, line)
            y = y + 1
        end
    end
    local errout = {
        write = function(_, ...)
            local t = {}
            for i = 1, select("#", ...) do
                t[i] = tostring(select(i, ...))
            end
            out(table.concat(t, ""))
        end
    }
    return setmetatable({
        print = function(...)
            local t = {}
            for i = 1, select("#", ...) do
                t[i] = tostring(select(i, ...))
            end
            out(table.concat(t, "\t"))
        end,
        io = setmetatable({
            write = function(_, ...)
                local t = {}
                for i = 1, select("#", ...) do
                    t[i] = tostring(select(i, ...))
                end
                out(table.concat(t, ""))
            end,
            stderr = errout
        }, { __index = io })
    }, { __index = _G })
end

local function cleanError(s)
    s = tostring(s or ""):gsub("[\r\n\t]+", " ")
    if unicode.wlen(s) <= 160 then
        return s
    end
    return unicode.wtrunc(s, 160)
end

local function stateOf(id)
    if running[id] then
        return "running", nil
    end
    local st = lastState[id] or "stopped"
    if st == "error" then
        return st, lastError[id]
    end
    return st, nil
end

local function startProgram(id)
    local path = pathOf(id)
    if not filesystem.exists(path) then
        return false, "文件不存在"
    end
    if running[id] then
        return false, "已在运行"
    end

    if gpu then
        hideCursor()
        gpu.setBackground(0x000000)
        gpu.fill(1, 1, W, H, " ")
    end

    running[id] = true
    lastState[id] = "running"
    lastError[id] = nil

    local h
    h = thread.create(function()
        local ok, result, reason = pcall(shell.execute, path, makeEnv(id))
        if running[id] == true or running[id] == h then
            running[id] = nil
            if not ok then
                lastState[id] = "error"
                lastError[id] = tostring(result)
            elseif result == false then
                lastState[id] = "error"
                lastError[id] = tostring(reason or "程序执行失败")
            else
                lastState[id] = "stopped"
                lastError[id] = nil
            end
        end
    end)
    if running[id] == true then
        running[id] = h
    end
    return true
end

local function stopProgram(id)
    local h = running[id]
    if not h then
        return false, "未在运行"
    end
    running[id] = nil
    lastState[id] = "stopped"
    lastError[id] = nil
    if type(h) ~= "boolean" then
        pcall(thread.kill, h)
    end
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
                    if id and id ~= "netrecv" and id ~= "test" then
                        local c = readFile(pathOf(id)) or ""
                        table.insert(parts, id .. "=" .. checksum(c))
                    end
                end
            end
            table.sort(parts)
            local payload = table.concat(parts, ",")
            if type(a1) == "string" and a1 ~= "" then
                local st, err = stateOf(a1)
                reply(sender, "PONG", payload, st, cleanError(err))
            else
                reply(sender, "PONG", payload)
            end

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
                if ok then
                    reply(sender, "ACK_STARTED", id)
                else
                    reply(sender, "ACK_ERROR", id, tostring(err))
                end
            end

        elseif tag == "STOP" then
            local id = a1
            if type(id) ~= "string" then
                reply(sender, "ACK_ERROR", tostring(id), "参数错误")
            else
                local ok, err = stopProgram(id)
                if ok then
                    reply(sender, "ACK_STOPPED", id)
                else
                    reply(sender, "ACK_ERROR", id, tostring(err))
                end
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
