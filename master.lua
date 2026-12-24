local component = require("component")
local computer  = require("computer")
local event     = require("event")
local term      = require("term")
local fs        = require("filesystem")

local gpu   = component.gpu
local modem = component.modem

local SRC_DIR  = "/home/work/"
local CFG_PATH = "/home/master.cfg"

local W, H = gpu.getResolution()

local state = {
    port = 1001,
    id = "ssass",
    nodes = {},
    lastCheck = 0,
    targetSum = nil,
    message = "就绪",
}

local function checksum(s)
    local h = 0
    for i = 1, #s do
        h = (h * 31 + s:byte(i)) % 2147483647
    end
    return #s .. ":" .. h
end

local function loadCfg()
    if not fs.exists(CFG_PATH) then return end
    local f = io.open(CFG_PATH, "r")
    if not f then return end
    local data = f:read("*a")
    f:close()
    local p = tonumber(data:match("port=(%d+)"))
    local i = data:match("id=([%w_%-]+)")
    if p then state.port = p end
    if i then state.id = i end
end

local function saveCfg()
    local f = io.open(CFG_PATH, "w")
    if not f then return end
    f:write("port=" .. tostring(state.port) .. "\n")
    f:write("id=" .. tostring(state.id) .. "\n")
    f:close()
end

local function readSource(id)
    local path = SRC_DIR .. id .. ".lua"
    if not fs.exists(path) then return nil end
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function countNodes()
    local n = 0
    for _ in pairs(state.nodes) do n = n + 1 end
    return n
end

local function set(x, y, text, fg, bg)
    gpu.setForeground(fg or 0xFFFFFF)
    gpu.setBackground(bg or 0x000000)
    gpu.set(x, y, text)
end

local function fill(x, y, w, h, bg)
    gpu.setBackground(bg or 0x000000)
    gpu.fill(x, y, w, h, " ")
end

local layout = {
    portBtn   = {x=2,  y=4,  w=22, h=3},
    idBtn     = {x=2,  y=8,  w=22, h=3},
    pushBtn   = {x=2,  y=12, w=22, h=3},
    startBtn  = {x=2,  y=16, w=10, h=3},
    stopBtn   = {x=14, y=16, w=10, h=3},
    rebootBtn = {x=2,  y=20, w=22, h=3},
    checkBtn  = {x=26, y=4,  w=18, h=3},
    quitBtn   = {x=26, y=8,  w=18, h=3},
    listX     = 46,
    listY     = 4,
}

local function inRect(x, y, r)
    return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function drawButton(r, text, bg)
    fill(r.x, r.y, r.w, r.h, bg or 0x1565C0)
    gpu.setForeground(0xFFFFFF)
    local tx = r.x + math.max(0, math.floor((r.w - #text) / 2))
    gpu.set(tx, r.y + math.floor(r.h / 2), text)
end

local function drawNodes()
    local x, y = layout.listX, layout.listY
    set(x, y - 1, "在线节点 (" .. countNodes() .. ")", 0xFFFF00)
    local list = {}
    for addr, info in pairs(state.nodes) do
        table.insert(list, {addr = addr, info = info})
    end
    table.sort(list, function(a, b) return a.addr < b.addr end)

    local synced, old = 0, 0
    if state.targetSum then
        for _, item in ipairs(list) do
            if item.info.sum == state.targetSum then synced = synced + 1
            else old = old + 1 end
        end
        set(x, y, "已同步:" .. synced .. " 旧版本:" .. old, 0x00FF00)
        y = y + 1
    end

    local maxShow = H - y - 1
    for i, item in ipairs(list) do
        if i > maxShow then
            set(x, y + i, "...还有 " .. (#list - maxShow) .. " 台", 0x888888)
            break
        end
        local txt = item.addr:sub(1, 8)
        local color = 0xFFFFFF
        if state.targetSum then
            if item.info.sum == state.targetSum then
                txt = txt .. " [已同步]"
                color = 0x00FF00
            else
                txt = txt .. " [旧版本]"
                color = 0xFFAA00
            end
        end
        set(x, y + i, txt, color)
    end
end

local function draw()
    term.clear()
    fill(1, 1, W, 2, 0x1E3A5F)
    set(2, 1, "主控面板 | 端口:" .. state.port .. " | 程序:" .. state.id, 0xFFFFFF, 0x1E3A5F)
    set(2, 2, "在线:" .. countNodes() .. " | " .. state.message, 0xFFFFFF, 0x1E3A5F)

    drawButton(layout.portBtn, "端口: " .. state.port, 0x2E7D32)
    drawButton(layout.idBtn, "程序: " .. state.id, 0x6A1B9A)
    drawButton(layout.pushBtn, "推送更新", 0x1565C0)
    drawButton(layout.startBtn, "启动", 0x2E7D32)
    drawButton(layout.stopBtn, "停止", 0xB71C1C)
    drawButton(layout.rebootBtn, "重启子机", 0xE65100)
    drawButton(layout.checkBtn, "刷新检测", 0x00838F)
    drawButton(layout.quitBtn, "退出面板", 0x455A64)

    drawNodes()
end

local function probe(timeout)
    pcall(modem.open, state.port)
    modem.broadcast(state.port, "PING")
    local deadline = computer.uptime() + (timeout or 3)
    local found = {}
    while computer.uptime() < deadline do
        local ev, _, from, port, _, tag, payload = event.pull(0.1, "modem_message")
        if ev == "modem_message" and port == state.port and tag == "PONG" and type(payload) == "string" then
            local map = {}
            for part in payload:gmatch("[^,]+") do
                local k, v = part:match("^([^=]+)=(.+)$")
                if k then map[k] = v end
            end
            found[from] = {sum = map[state.id] or "", all = map}
        end
    end
    state.nodes = found
    state.lastCheck = computer.uptime()
end

local function pushUpdate()
    local code = readSource(state.id)
    if not code then
        state.message = "找不到 " .. SRC_DIR .. state.id .. ".lua"
        return
    end
    if #code > 8192 then
        state.message = "脚本超过8192字节"
        return
    end
    state.targetSum = checksum(code)
    pcall(modem.open, state.port)
    modem.broadcast(state.port, "PUSH", state.id, code)
    state.message = "已广播更新，请手动启动"
end

local function sendCmd(cmd, id)
    pcall(modem.open, state.port)
    modem.broadcast(state.port, cmd, id or state.id)
    state.message = "已广播 " .. cmd
end

local function editNumber(cur, title)
    local buf = tostring(cur)
    local x, y = 2, H
    fill(1, y, W, 1, 0x000000)
    set(x, y, title .. ": " .. buf .. "_", 0xFFFF00)
    while true do
        local ev, _, char, code = event.pull("key_down")
        if ev == "key_down" then
            if code == 28 then break
            elseif code == 14 then buf = buf:sub(1, -2)
            elseif char and char >= 48 and char <= 57 and #buf < 8 then
                buf = buf .. string.char(char)
            end
            set(x, y, title .. ": " .. buf .. "_", 0xFFFF00)
        end
    end
    return tonumber(buf)
end

local function editString(cur, title)
    local buf = cur
    local x, y = 2, H
    fill(1, y, W, 1, 0x000000)
    set(x, y, title .. ": " .. buf .. "_", 0xFFFF00)
    while true do
        local ev, _, char, code = event.pull("key_down")
        if ev == "key_down" then
            if code == 28 then break
            elseif code == 14 then buf = buf:sub(1, -2)
            elseif char and ((char >= 48 and char <= 57) or (char >= 65 and char <= 90) or (char >= 97 and char <= 122) or char == 95 or char == 45) then
                buf = buf .. string.char(char)
            end
            set(x, y, title .. ": " .. buf .. "_", 0xFFFF00)
        end
    end
    return buf
end

loadCfg()
pcall(modem.open, state.port)

local quit = false
while not quit do
    draw()
    local ev, _, x, y = event.pull(0.5, "touch")
    if ev == "touch" then
        if inRect(x, y, layout.portBtn) then
            local p = editNumber(state.port, "端口")
            if p and p >= 0 and p <= 65535 and p ~= state.port then
                pcall(modem.close, state.port)
                state.port = p
                pcall(modem.open, state.port)
                state.nodes = {}
                state.targetSum = nil
                state.message = "端口已改为 " .. p
                saveCfg()
            end
        elseif inRect(x, y, layout.idBtn) then
            local id = editString(state.id, "程序id")
            if id and id ~= "" and id ~= "netrecv" then
                state.id = id
                state.targetSum = nil
                state.message = "程序id:" .. id
                saveCfg()
            end
        elseif inRect(x, y, layout.pushBtn) then
            pushUpdate()
        elseif inRect(x, y, layout.startBtn) then
            sendCmd("START", state.id)
        elseif inRect(x, y, layout.stopBtn) then
            sendCmd("STOP", state.id)
        elseif inRect(x, y, layout.rebootBtn) then
            sendCmd("REBOOT")
        elseif inRect(x, y, layout.checkBtn) then
            probe()
            state.message = "检测完成"
        elseif inRect(x, y, layout.quitBtn) then
            quit = true
        end
    end
end
term.clear()