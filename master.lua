local component = require("component")
local computer  = require("computer")
local event     = require("event")
local term      = require("term")
local fs        = require("filesystem")
local unicode   = require("unicode")
local gpu   = component.gpu
local modem = component.modem
local HOME_DIR = "/home/"
local CFG_PATH = "/home/master.cfg"
local NODES_PATH = "/home/master.nodes"
local MAX_PACKET = 8192
local PROBE_TIMEOUT = 5
local ACTION_TIMEOUT = 2.5
local PUSH_TIMEOUT = 4
local W, H = gpu.getResolution()
if W < 120 or H < 40 then
    term.clear()
    term.write("主控面板需要至少120x40的分辨率\n")
    return end
local C_BG = 0x0D1117
local C_HEADER = 0x111C26
local C_PANEL = 0x111923
local C_BORDER = 0x2D3F50
local C_TEXT = 0xE6EDF3
local C_MUTED = 0x7D8590
local C_GREEN = 0x3FB950
local C_CYAN = 0x39C5CF
local C_BLUE = 0x58A6FF
local C_YELLOW = 0xD29922
local C_ORANGE = 0xF0883E
local C_RED = 0xF85149
local C_PURPLE = 0xBC8CFF
local C_BUTTON = 0x182431
local C_BUTTON_DIS = 0x121A22
local C_ACTIVE = 0x1F3446
local LOG_LINES = 4
local LOG_H = LOG_LINES + 2
local LOG_Y = H - LOG_H + 1
local BODY_Y = 6
local BODY_BOTTOM = LOG_Y - 2
local BODY_H = BODY_BOTTOM - BODY_Y + 1
local LEFT_W = 36
local RIGHT_X = 38
local RIGHT_W = W - 37
local RX = 40
local TAB_Y = BODY_Y + 1
local TABLE_Y = BODY_Y + 4
local ROW_Y = BODY_Y + 5
local PAGE_Y = BODY_BOTTOM - 1
local PAGE_SIZE = math.max(1, math.min(20, PAGE_Y - 1 - ROW_Y + 1))
local groups = {}
local current = nil
local logs = {}
local view = { btn = {}, tabs = {}, rowMap = {} }
local STATUS_INFO = {
    synced  = {label = "已同步",   color = C_GREEN,  rank = 6},
    old     = {label = "旧版本",   color = C_YELLOW, rank = 3},
    stopped = {label = "未运行",   color = C_ORANGE, rank = 2},
    error   = {label = "异常",     color = C_RED,    rank = 1},
    offline = {label = "无响应",   color = C_MUTED,  rank = 4},
    online  = {label = "在线",     color = C_CYAN,   rank = 5},
    unknown = {label = "未检测",   color = C_MUTED,  rank = 7}, }
local function textWidth(s)
    return unicode.wlen(tostring(s)) end
local function fitText(s, maxW)
    s = tostring(s)
    if maxW <= 0 then return "" end
    if unicode.wlen(s) <= maxW then return s end
    if maxW <= 3 then return unicode.wtrunc(s, maxW) end
    return unicode.wtrunc(s, maxW - 3) .. "..." end
local function fmtTime(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = seconds % 60
    return string.format("%02d:%02d:%02d", h, m, s) end
local function fmtAge(seconds)
    seconds = math.max(0, seconds or 0)
    if seconds < 2 then
        return "刚刚" elseif seconds < 60 then
        return string.format("%d秒前", math.floor(seconds)) elseif seconds < 3600 then
        return string.format("%d分前", math.floor(seconds / 60)) end
    return string.format("%d时前", math.floor(seconds / 3600)) end
local function checksum(s)
    local h = 0
    for i = 1, #s do
        h = (h * 31 + s:byte(i)) % 2147483647 end
    return #s .. ":" .. h end
local function readTextFile(path)
    if not fs.exists(path) then return nil end
    local f = io.open(path, "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data end
local function writeTextFile(path, data)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    f:write(data)
    f:close()
    if fs.exists(path) then
        pcall(fs.remove, path) end
    local ok = pcall(fs.rename, tmp, path)
    if not ok then
        local g = io.open(path, "w")
        if not g then return false end
        g:write(data)
        g:close() end
    return true end
local function normalizeProgram(input)
    local s = (input or ""):match("^%s*(.-)%s*$")
    if s == "" then
        return "" end
    if not s:match("^/") then
        s = HOME_DIR .. s end
    if not s:match("%.lua$") then
        s = s .. ".lua" end
    local file = s:match("^/home/([^/]+)$")
    if not file then
        return nil, "只能选择/home下的程序文件" end
    if file == "master.lua" or file == "netrecv.lua" or file == "rc-netrecv.lua" then
        return nil, "不能选择该文件" end
    return HOME_DIR .. file end
local function programId(g)
    if g.path == "" then
        return nil end
    return g.path:match("^/home/(.+)%.lua$") end
local function programName(g)
    if g.path == "" then
        return "选择程序" end
    return g.path:match("([^/]+)$") end
local function refreshTarget(g)
    g.targetSum = nil
    g.srcSize = nil
    if g.path == "" then
        return false end
    local data = readTextFile(g.path)
    if not data then
        return false end
    g.targetSum = checksum(data)
    g.srcSize = #data
    return true end
local function readSource(g)
    if g.path == "" then
        return nil end
    return readTextFile(g.path) end
local function makeGroup(port, path)
    return {
        port = port,
        path = path or "",
        targetSum = nil,
        srcSize = nil,
        nodes = {},
        probed = false,
        lastProbe = nil,
        page = 1,
        filter = "all",
        message = "就绪", } end
local function findGroup(port)
    for i, g in ipairs(groups) do
        if g.port == port then
            return g, i end end end
local function sortGroups()
    table.sort(groups, function(a, b) return a.port < b.port end) end
local function addGroup(port, path)
    local existing = findGroup(port)
    if existing then
        return existing end
    local g = makeGroup(port, path)
    groups[#groups + 1] = g
    sortGroups()
    return g end
local function addLog(text, color)
    logs[#logs + 1] = {
        t = computer.uptime(),
        text = tostring(text),
        color = color or C_TEXT, }
    while #logs > LOG_LINES do
        table.remove(logs, 1) end end
local function notify(g, text, color)
    g.message = tostring(text)
    addLog(text, color) end
local function loadConfig()
    local data = readTextFile(CFG_PATH)
    if data then
        local isNew = data:match("version=2") ~= nil
        if isNew then
            for line in data:gmatch("[^\r\n]+") do
                local p, savedPath = line:match("^group=(%d+),(.*)$")
                if p then
                    local port = tonumber(p)
                    if port and port >= 1 and port <= 65535 and not findGroup(port) then
                        local path = ""
                        if savedPath and savedPath ~= "" then
                            local normalized = normalizeProgram(savedPath)
                            if normalized then
                                path = normalized end end
                        addGroup(port, path) end end end
            local cp = tonumber(data:match("current=(%d+)"))
            if cp then
                current = findGroup(cp) end else
            local port = tonumber(data:match("port=(%d+)")) or 1001
            if port < 1 or port > 65535 then
                port = 1001 end
            local savedPath = data:match("path=([^\r\n]+)")
            local path = ""
            if savedPath then
                local normalized = normalizeProgram(savedPath)
                if normalized then
                    path = normalized end end
            addGroup(port, path) end end
    if #groups == 0 then
        addGroup(1001, "") end
    if not current then
        current = groups[1] end
    for _, g in ipairs(groups) do
        refreshTarget(g)
        g.message = g.path == "" and "未选择程序" or "就绪" end end
local function saveConfig()
    local lines = {"version=2", "current=" .. tostring(current and current.port or 1001)}
    for _, g in ipairs(groups) do
        lines[#lines + 1] = "group=" .. g.port .. "," .. g.path end
    writeTextFile(CFG_PATH, table.concat(lines, "\n") .. "\n") end
local function loadRoster()
    local data = readTextFile(NODES_PATH)
    if not data then
        return 0 end
    local port = nil
    local count = 0
    for line in data:gmatch("[^\r\n]+") do
        local p = tonumber(line:match("^port=(%d+)$"))
        if p then
            port = p else
            local addr, dist, sum, run = line:match("^node=([^|]+)|([^|]*)|([^|]*)|([^|]*)$")
            if addr and port then
                local g = findGroup(port)
                if g and not g.nodes[addr] then
                    g.nodes[addr] = {
                        addr = addr,
                        online = nil,
                        lastDistance = tonumber(dist) or nil,
                        sum = sum ~= "" and sum or nil,
                        run = run ~= "" and run or nil,
                        err = nil,
                        lastSeen = nil, }
                    count = count + 1 end end end end
    return count end
local function saveRoster()
    local lines = {"version=2"}
    for _, g in ipairs(groups) do
        local addrs = {}
        for addr in pairs(g.nodes) do
            addrs[#addrs + 1] = addr end
        table.sort(addrs)
        if #addrs > 0 then
            lines[#lines + 1] = "port=" .. g.port
            for _, addr in ipairs(addrs) do
                local n = g.nodes[addr]
                lines[#lines + 1] = "node=" .. addr .. "|" .. tostring(n.lastDistance or "") .. "|" .. tostring(n.sum or "") .. "|" .. tostring(n.run or "") end end end
    writeTextFile(NODES_PATH, table.concat(lines, "\n") .. "\n") end
local function statusOf(g, n)
    if not g.probed then
        return "unknown" end
    if n.online == false then
        return "offline" end
    if n.online ~= true then
        return "unknown" end
    if g.path == "" or not g.targetSum then
        return "online" end
    if n.run == "error" then
        return "error" end
    if n.run == "stopped" then
        return "stopped" end
    if n.sum ~= g.targetSum then
        return "old" end
    return "synced" end
local function countStatuses(g)
    local c = {known = 0, online = 0, synced = 0, old = 0, bad = 0, offline = 0, unknown = 0}
    for _, n in pairs(g.nodes) do
        c.known = c.known + 1
        if n.online == true then
            c.online = c.online + 1 end
        local st = statusOf(g, n)
        if st == "synced" then
            c.synced = c.synced + 1 elseif st == "old" then
            c.old = c.old + 1 elseif st == "stopped" or st == "error" then
            c.bad = c.bad + 1 elseif st == "offline" then
            c.offline = c.offline + 1 else
            c.unknown = c.unknown + 1 end end
    return c end
local function isException(st)
    return st == "old" or st == "stopped" or st == "error" or st == "offline" end
local function filterMatch(st, filter)
    if filter == "all" then
        return isException(st) elseif filter == "old" then
        return st == "old" elseif filter == "bad" then
        return st == "stopped" or st == "error" elseif filter == "offline" then
        return st == "offline" end
    return false end
local function distanceText(n)
    if n.lastDistance then
        return tostring(math.floor(n.lastDistance + 0.5)) .. "格" end
    return "--" end
local function lastSeenText(n)
    if n.online == true then
        return "刚刚" end
    if n.lastSeen then
        return fmtAge(computer.uptime() - n.lastSeen) end
    return "未知" end
local function rowInfo(st, n)
    if st == "error" then
        return n.err and n.err ~= "" and n.err or "程序异常退出" elseif st == "stopped" then
        return "程序未运行" elseif st == "old" then
        return "文件校验不一致" elseif st == "offline" then
        return "检测无响应" end
    return "" end
local function runInfo(n)
    if n.run == "running" then
        return "运行中", C_GREEN elseif n.run == "stopped" then
        return "未运行", C_ORANGE elseif n.run == "error" then
        return "异常退出", C_RED end
    return "未上报", C_MUTED end
local function fill(x, y, w, h, bg)
    gpu.setBackground(bg or C_BG)
    gpu.fill(x, y, w, h, " ") end
local function set(x, y, text, fg, bg)
    gpu.setForeground(fg or C_TEXT)
    gpu.setBackground(bg or C_BG)
    gpu.set(x, y, text) end
local function inRect(x, y, r)
    return r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h end
local function drawFrame(x, y, w, h, title, titleColor)
    fill(x, y, w, h, C_PANEL)
    gpu.setForeground(C_BORDER)
    gpu.setBackground(C_PANEL)
    gpu.set(x, y, "┌" .. string.rep("─", w - 2) .. "┐")
    gpu.set(x, y + h - 1, "└" .. string.rep("─", w - 2) .. "┘")
    for i = 1, h - 2 do
        gpu.set(x, y + i, "│")
        gpu.set(x + w - 1, y + i, "│") end
    if title then
        gpu.setForeground(titleColor or C_CYAN)
        gpu.setBackground(C_PANEL)
        gpu.set(x + 2, y, " " .. title .. " ") end end
local function drawButton(r, text, accent, enabled, selected)
    local bg = enabled and (selected and C_ACTIVE or C_BUTTON) or C_BUTTON_DIS
    fill(r.x, r.y, r.w, r.h, bg)
    fill(r.x, r.y, 1, r.h, enabled and accent or C_BORDER)
    local maxW = r.w - 3
    local label = fitText(text, maxW)
    local tx = r.x + 1 + math.max(0, math.floor((r.w - 2 - textWidth(label)) / 2))
    local fg = enabled and C_TEXT or C_MUTED
    gpu.setForeground(fg)
    gpu.setBackground(bg)
    gpu.set(tx, r.y + math.floor((r.h - 1) / 2), label) end
local function drawHeader(g, c)
    fill(1, 1, W, 4, C_HEADER)
    fill(1, 1, 1, 4, C_CYAN)
    fill(1, 5, W, 1, 0x172431)
    local _, gi = findGroup(g.port)
    set(3, 1, "主控面板  ·  节点部署控制台", C_CYAN, C_HEADER)
    local right1 = "组 " .. gi .. "/" .. #groups .. "   端口 " .. g.port .. "   运行 " .. fmtTime(computer.uptime())
    set(W - textWidth(right1) - 1, 1, right1, C_MUTED, C_HEADER)
    local sizeText = g.targetSum and g.targetSum:match("^(%d+):") or "--"
    local sumText = g.targetSum or "未设置"
    local right2 = "文件 " .. sizeText .. "B/8192   目标校验 " .. sumText
    local rx = W - textWidth(right2) - 1
    local maxPath = rx - 3 - textWidth("程序  ") - 4
    local displayPath = g.path ~= "" and g.path or "未选择"
    if maxPath >= 4 then
        displayPath = fitText(displayPath, maxPath) end
    set(3, 2, "程序  " .. displayPath, C_TEXT, C_HEADER)
    set(rx, 2, right2, C_MUTED, C_HEADER)
    local sx = 3
    local function seg(txt, color)
        set(sx, 3, txt, color, C_HEADER)
        sx = sx + textWidth(txt) + 2 end
    local hasTarget = g.path ~= "" and g.targetSum ~= nil
    if not g.probed then
        seg("已知 " .. c.known, C_MUTED)
        seg("尚未检测", C_YELLOW) elseif hasTarget then
        seg("在线 " .. c.online, C_CYAN)
        seg("已同步 " .. c.synced, C_GREEN)
        seg("旧版本 " .. c.old, C_YELLOW)
        seg("未运行/异常 " .. c.bad, C_RED)
        seg("无响应 " .. c.offline, C_MUTED)
        seg("已知 " .. c.known, C_MUTED) else
        seg("在线 " .. c.online, C_CYAN)
        if g.probed then
            seg("无响应 " .. c.offline, C_MUTED) end
        seg("已知 " .. c.known, C_MUTED)
        seg(g.path == "" and "未选择程序" or "目标文件不存在", C_YELLOW) end
    local px = 3
    if not g.probed then
        local t = "同步进度  尚未检测"
        set(px, 4, t, C_MUTED, C_HEADER)
        px = px + textWidth(t) + 3 elseif not hasTarget then
        local t = g.path == "" and "同步进度  未选择程序" or "同步进度  目标文件不存在"
        set(px, 4, t, C_YELLOW, C_HEADER)
        px = px + textWidth(t) + 3 else
        local pct = c.known > 0 and math.floor(c.synced * 100 / c.known + 0.5) or 0
        local barW = 24
        local filled = math.floor(barW * pct / 100 + 0.5)
        local prefix = "同步进度  ["
        set(px, 4, prefix, C_MUTED, C_HEADER)
        local bx = px + textWidth(prefix)
        if filled > 0 then
            gpu.setForeground(C_GREEN)
            gpu.setBackground(C_HEADER)
            gpu.set(bx, 4, string.rep("█", filled)) end
        if filled < barW then
            gpu.setForeground(C_BORDER)
            gpu.setBackground(C_HEADER)
            gpu.set(bx + filled, 4, string.rep("░", barW - filled)) end
        local suffix = "] " .. c.synced .. "/" .. c.known .. " (" .. pct .. "%)"
        set(bx + barW, 4, suffix, C_TEXT, C_HEADER)
        px = bx + barW + textWidth(suffix) + 3 end
    if g.message and g.message ~= "" then
        local avail = W - px - 1
        if avail > 4 then
            set(px, 4, fitText("状态  " .. g.message, avail), C_MUTED, C_HEADER) end end end
local function drawLeft(g, c)
    drawFrame(1, BODY_Y, LEFT_W, BODY_H, "控制", C_CYAN)
    local _, gi = findGroup(g.port)
    local b = {}
    local x, w = 3, 32
    local half = 15
    local y = BODY_Y + 2
    b.group = {x = x, y = y, w = w, h = 2}
    drawButton(b.group, "组 " .. gi .. "/" .. #groups .. "   端口 " .. g.port, C_BLUE, true, false)
    y = y + 3
    b.program = {x = x, y = y, w = w, h = 2}
    drawButton(b.program, g.path == "" and "选择程序" or ("程序  " .. programName(g)), C_PURPLE, true, false)
    y = y + 3
    b.push = {x = x, y = y, w = w, h = 2}
    drawButton(b.push, "推送更新", C_BLUE, g.path ~= "" and g.targetSum ~= nil, false)
    y = y + 3
    b.start = {x = x, y = y, w = half, h = 2}
    b.stop = {x = x + half + 2, y = y, w = half, h = 2}
    local canRun = programId(g) ~= nil
    drawButton(b.start, "启动本组", C_GREEN, canRun, false)
    drawButton(b.stop, "停止本组", C_ORANGE, canRun, false)
    y = y + 3
    b.reboot = {x = x, y = y, w = half, h = 2}
    b.check = {x = x + half + 2, y = y, w = half, h = 2}
    drawButton(b.reboot, "重启本组", C_RED, true, false)
    drawButton(b.check, "刷新检测", C_CYAN, true, false)
    y = y + 3
    b.prev = {x = x, y = y, w = half, h = 2}
    b.next = {x = x + half + 2, y = y, w = half, h = 2}
    drawButton(b.prev, "上一组", C_MUTED, #groups > 1, false)
    drawButton(b.next, "下一组", C_MUTED, #groups > 1, false)
    y = y + 3
    b.quit = {x = x, y = y, w = w, h = 2}
    drawButton(b.quit, "退出面板", C_MUTED, true, false)
    view.btn = b
    local infoY = y + 3
    local info = {
        {"本组信息", C_CYAN},
        {"节点 " .. c.known .. " / 在线 " .. c.online, C_TEXT},
        {"目标 " .. (g.targetSum and (tostring(g.srcSize) .. " / 8192 B") or "未设置"), C_TEXT},
        {"校验 " .. (g.targetSum or "--"), C_MUTED},
        {"检测 " .. (g.lastProbe and fmtAge(computer.uptime() - g.lastProbe) or "未检测"), C_MUTED},
        {"", C_MUTED},
        {"点异常行查看详情", C_MUTED},
        {"单机操作只影响该节点", C_MUTED}, }
    for i = 1, #info do
        local yy = infoY + i - 1
        if yy > BODY_BOTTOM - 1 then break end
        if info[i][1] ~= "" then
            set(x, yy, fitText(info[i][1], w), info[i][2], C_PANEL) end end end
local function drawRight(g, c)
    drawFrame(RIGHT_X, BODY_Y, RIGHT_W, BODY_H, "异常节点  ·  点击行查看", C_CYAN)
    local allExceptions = c.old + c.bad + c.offline
    local tabs = {
        {key = "all", text = "全部异常 " .. allExceptions, color = C_CYAN, w = 18},
        {key = "old", text = "旧版本 " .. c.old, color = C_YELLOW, w = 16},
        {key = "bad", text = "未运行/异常 " .. c.bad, color = C_RED, w = 20},
        {key = "offline", text = "无响应 " .. c.offline, color = C_MUTED, w = 16}, }
    local tx = RX
    local tabList = {}
    for _, t in ipairs(tabs) do
        local r = {x = tx, y = TAB_Y, w = t.w, h = 2}
        drawButton(r, t.text, t.color, true, g.filter == t.key)
        tabList[#tabList + 1] = {key = t.key, rect = r}
        tx = tx + t.w + 1 end
    view.tabs = tabList
    set(RX, TABLE_Y, "节点地址", C_MUTED, C_PANEL)
    set(RX + 15, TABLE_Y, "状态", C_MUTED, C_PANEL)
    set(RX + 27, TABLE_Y, "距离", C_MUTED, C_PANEL)
    set(RX + 38, TABLE_Y, "最后响应", C_MUTED, C_PANEL)
    set(RX + 51, TABLE_Y, "说明", C_MUTED, C_PANEL)
    local list = {}
    for addr, n in pairs(g.nodes) do
        local st = statusOf(g, n)
        if filterMatch(st, g.filter) then
            list[#list + 1] = {addr = addr, n = n, st = st} end end
    table.sort(list, function(a, b)
        local ra = STATUS_INFO[a.st].rank or 99
        local rb = STATUS_INFO[b.st].rank or 99
        if ra == rb then
            return a.addr < b.addr end
        return ra < rb
    end)
    local total = #list
    local pages = math.max(1, math.ceil(total / PAGE_SIZE))
    if g.page > pages then g.page = pages end
    if g.page < 1 then g.page = 1 end
    local start = (g.page - 1) * PAGE_SIZE
    local rowMap = {}
    local infoMax = W - 3 - (RX + 51)
    for i = 1, PAGE_SIZE do
        local item = list[start + i]
        if not item then break end
        local yy = ROW_Y + i - 1
        rowMap[yy] = item.addr
        local info = STATUS_INFO[item.st]
        set(RX, yy, item.addr:sub(1, 12), C_TEXT, C_PANEL)
        set(RX + 15, yy, info.label, info.color, C_PANEL)
        set(RX + 27, yy, distanceText(item.n), C_MUTED, C_PANEL)
        set(RX + 38, yy, lastSeenText(item.n), C_MUTED, C_PANEL)
        set(RX + 51, yy, fitText(rowInfo(item.st, item.n), infoMax), info.color, C_PANEL) end
    view.rowMap = rowMap
    if total == 0 then
        local msg, color
        if not g.probed then
            msg, color = "尚未检测，点击左侧「刷新检测」", C_MUTED elseif allExceptions == 0 then
            msg, color = "当前没有异常节点", C_GREEN else
            msg, color = "该分类下没有节点", C_MUTED end
        set(RX, ROW_Y + 2, msg, color, C_PANEL) end
    local prevR = {x = RX, y = PAGE_Y, w = 10, h = 1}
    local nextR = {x = W - 11, y = PAGE_Y, w = 10, h = 1}
    drawButton(prevR, "上一页", C_CYAN, g.page > 1, false)
    drawButton(nextR, "下一页", C_CYAN, g.page < pages, false)
    view.pagePrev = g.page > 1 and prevR or nil
    view.pageNext = g.page < pages and nextR or nil
    set(RX + 13, PAGE_Y, "第 " .. g.page .. "/" .. pages .. " 页  ·  当前 " .. total .. " 条", C_MUTED, C_PANEL) end
local function drawLogs()
    drawFrame(1, LOG_Y, W, LOG_H, "操作日志", C_BLUE)
    for i = 1, LOG_LINES do
        local entry = logs[i]
        if entry then
            local yy = LOG_Y + i
            local prefix = "[" .. fmtTime(entry.t) .. "] "
            set(3, yy, prefix, C_MUTED, C_PANEL)
            local avail = W - 3 - textWidth(prefix) - 1
            set(3 + textWidth(prefix), yy, fitText(entry.text, avail), entry.color or C_TEXT, C_PANEL) end end end
local function draw()
    view = {btn = {}, tabs = {}, rowMap = {}}
    gpu.setBackground(C_BG)
    gpu.fill(1, 1, W, H, " ")
    local c = countStatuses(current)
    drawHeader(current, c)
    drawLeft(current, c)
    drawRight(current, c)
    drawLogs() end
local function askConfirm(title, text)
    local mw = math.min(W - 10, 58)
    local mh = 8
    local mx = math.floor((W - mw) / 2) + 1
    local my = math.floor((H - mh) / 2) + 1
    drawFrame(mx, my, mw, mh, title, C_YELLOW)
    set(mx + 3, my + 2, fitText(text, mw - 6), C_TEXT, C_PANEL)
    local bw = 10
    local yes = {x = mx + 3, y = my + 5, w = bw, h = 2}
    local no = {x = mx + mw - bw - 3, y = my + 5, w = bw, h = 2}
    drawButton(yes, "确认", C_RED, true, true)
    drawButton(no, "取消", C_MUTED, true, false)
    while true do
        local ev, _, x, y = event.pull("touch")
        if ev == "touch" then
            if inRect(x, y, yes) then return true end
            if inRect(x, y, no) then return false end end end end
local function sumFor(payload, id)
    if not id or type(payload) ~= "string" then
        return nil end
    for part in payload:gmatch("[^,]+") do
        local sep = part:find("=", 1, true)
        if sep then
            local key = part:sub(1, sep - 1)
            if key == id then
                return part:sub(sep + 1) end end end
    return nil end
local function applyPong(g, n, dist, payload, run, err)
    local id = programId(g)
    n.online = true
    n.lastSeen = computer.uptime()
    if type(dist) == "number" and dist > 0 then
        n.lastDistance = dist end
    if id then
        n.sum = sumFor(payload, id) or "" end
    if type(run) == "string" and run ~= "" then
        n.run = run
        n.err = run == "error" and tostring(err or "程序异常退出") or nil else
        n.run = nil
        n.err = nil end end
local function waitForTag(g, addr, accepted, timeout)
    local deadline = computer.uptime() + timeout
    while true do
        local wait = deadline - computer.uptime()
        if wait <= 0 then return nil end
        local ev, _, from, port, _, tag, a1, a2 = event.pull(wait, "modem_message")
        if not ev then return nil end
        if from == addr and port == g.port and accepted[tag] then
            return tag, a1, a2 end end end
local function probeGroup(g, timeout)
    refreshTarget(g)
    local id = programId(g)
    pcall(modem.open, g.port)
    if id then
        modem.broadcast(g.port, "PING", id) else
        modem.broadcast(g.port, "PING") end
    local deadline = computer.uptime() + (timeout or PROBE_TIMEOUT)
    local found = {}
    while true do
        local wait = deadline - computer.uptime()
        if wait <= 0 then break end
        local ev, _, from, port, dist, tag, a1, a2, a3 = event.pull(wait, "modem_message")
        if not ev then break end
        if port == g.port and tag == "PONG" and from then
            found[from] = {dist = dist, payload = a1, run = a2, err = a3} end end
    for addr, reply in pairs(found) do
        local n = g.nodes[addr]
        if not n then
            n = {addr = addr}
            g.nodes[addr] = n end
        applyPong(g, n, reply.dist, reply.payload, reply.run, reply.err) end
    for addr, n in pairs(g.nodes) do
        if not found[addr] then
            n.online = false end end
    g.probed = true
    g.lastProbe = computer.uptime()
    saveRoster()
    local c = countStatuses(g)
    local color = (c.old == 0 and c.bad == 0 and c.offline == 0) and C_GREEN or C_YELLOW
    if g.path ~= "" and not g.targetSum then
        notify(g, "检测完成 在线" .. c.online .. " 目标文件不存在", C_YELLOW) elseif g.path == "" then
        notify(g, "检测完成 在线" .. c.online .. " / 已知" .. c.known, C_BLUE) else
        notify(g, string.format("检测 在线%d 已同步%d 旧版%d 异常%d 无响应%d", c.online, c.synced, c.old, c.bad, c.offline), color) end
    return c end
local function pushGroup(g)
    if g.path == "" then
        notify(g, "请先选择程序", C_YELLOW)
        return end
    local code = readSource(g)
    if not code then
        notify(g, "找不到 " .. g.path, C_RED)
        return end
    if #code > MAX_PACKET then
        notify(g, "脚本超过8192字节", C_RED)
        return end
    local id = programId(g)
    g.targetSum = checksum(code)
    g.srcSize = #code
    local expectedOnline = 0
    for _, n in pairs(g.nodes) do
        if n.online == true then expectedOnline = expectedOnline + 1 end end
    pcall(modem.open, g.port)
    if not pcall(modem.broadcast, g.port, "PUSH", id, code) then
        notify(g, "推送发送失败", C_RED)
        return end
    local deadline = computer.uptime() + PUSH_TIMEOUT
    local updated, unchanged, errors, responded = 0, 0, 0, 0
    local seen = {}
    while true do
        local wait = deadline - computer.uptime()
        if wait <= 0 then break end
        local ev, _, from, port, _, tag, a1, a2 = event.pull(wait, "modem_message")
        if not ev then break end
        if port == g.port and from and not seen[from] and a1 == id and
            (tag == "ACK_UPDATED" or tag == "ACK_UNCHANGED" or tag == "ACK_ERROR") then
            seen[from] = true
            responded = responded + 1
            local n = g.nodes[from]
            if not n then
                n = {addr = from}
                g.nodes[from] = n end
            if tag == "ACK_ERROR" then
                errors = errors + 1 else
                if tag == "ACK_UPDATED" then
                    updated = updated + 1 else
                    unchanged = unchanged + 1 end
                n.sum = a2 or n.sum
                n.online = true
                n.lastSeen = computer.uptime() end
            if expectedOnline > 0 and responded >= expectedOnline then
                break end end end
    local noReply = 0
    for _, n in pairs(g.nodes) do
        if n.online ~= true then noReply = noReply + 1 end end
    saveRoster()
    local color = (errors == 0 and noReply == 0) and C_GREEN or C_YELLOW
    notify(g, string.format("推送 更新%d 未变%d 失败%d 无回执%d", updated, unchanged, errors, noReply), color) end
local function pushOne(g, addr)
    local n = g.nodes[addr]
    if not n then return end
    if g.path == "" then
        notify(g, "请先选择程序", C_YELLOW)
        return end
    local code = readSource(g)
    if not code then
        notify(g, "找不到 " .. g.path, C_RED)
        return end
    if #code > MAX_PACKET then
        notify(g, "脚本超过8192字节", C_RED)
        return end
    local id = programId(g)
    g.targetSum = checksum(code)
    g.srcSize = #code
    if not pcall(modem.send, addr, g.port, "PUSH", id, code) then
        notify(g, "单机推送发送失败", C_RED)
        return end
    local accepted = {ACK_UPDATED = true, ACK_UNCHANGED = true, ACK_ERROR = true}
    local tag, a1, a2 = waitForTag(g, addr, accepted, ACTION_TIMEOUT)
    if not tag then
        notify(g, "单机推送无回执 " .. addr:sub(1, 8), C_YELLOW) elseif tag == "ACK_ERROR" then
        notify(g, "单机推送失败 " .. tostring(a2 or a1), C_RED) else
        n.sum = a2 or g.targetSum
        n.online = true
        n.lastSeen = computer.uptime()
        saveRoster()
        notify(g, "单机推送 " .. addr:sub(1, 8) .. (tag == "ACK_UPDATED" and " 已更新" or " 代码相同"), C_GREEN) end end
local function pingOne(g, addr, timeout)
    local n = g.nodes[addr]
    if not n then return false end
    local id = programId(g)
    pcall(modem.open, g.port)
    if id then
        pcall(modem.send, addr, g.port, "PING", id) else
        pcall(modem.send, addr, g.port, "PING") end
    local deadline = computer.uptime() + (timeout or ACTION_TIMEOUT)
    while true do
        local wait = deadline - computer.uptime()
        if wait <= 0 then break end
        local ev, _, from, port, dist, tag, a1, a2, a3 = event.pull(wait, "modem_message")
        if not ev then break end
        if from == addr and port == g.port and tag == "PONG" then
            applyPong(g, n, dist, a1, a2, a3)
            saveRoster()
            notify(g, "单机检测成功 " .. addr:sub(1, 8), C_GREEN)
            return true end end
    n.online = false
    saveRoster()
    notify(g, "单机检测无响应 " .. addr:sub(1, 8), C_YELLOW)
    return false end
local function targetCommand(g, addr, cmd)
    local n = g.nodes[addr]
    if not n then return end
    if n.online ~= true then
        notify(g, "节点无响应，无法执行 " .. cmd, C_YELLOW)
        return end
    local id = programId(g)
    if cmd ~= "REBOOT" and not id then
        notify(g, "请先选择程序", C_YELLOW)
        return end
    pcall(modem.open, g.port)
    local sent
    if cmd == "REBOOT" then
        sent = pcall(modem.send, addr, g.port, cmd) else
        sent = pcall(modem.send, addr, g.port, cmd, id) end
    if not sent then
        notify(g, cmd .. " 发送失败", C_RED)
        return end
    local accepted
    if cmd == "START" then
        accepted = {ACK_STARTED = true, ACK_ERROR = true} elseif cmd == "STOP" then
        accepted = {ACK_STOPPED = true, ACK_ERROR = true} else
        accepted = {ACK_REBOOT = true} end
    local tag, a1, a2 = waitForTag(g, addr, accepted, ACTION_TIMEOUT)
    if not tag then
        notify(g, cmd .. " 无回执 " .. addr:sub(1, 8), C_YELLOW)
        return end
    if tag == "ACK_ERROR" then
        notify(g, cmd .. " 失败 " .. tostring(a2 or a1), C_RED)
        return end
    n.online = true
    n.lastSeen = computer.uptime()
    if cmd == "START" then
        n.run = "running"
        n.err = nil
        notify(g, "已启动 " .. addr:sub(1, 8), C_GREEN) elseif cmd == "STOP" then
        n.run = "stopped"
        n.err = nil
        notify(g, "已停止 " .. addr:sub(1, 8), C_ORANGE) else
        notify(g, "已广播重启 " .. addr:sub(1, 8), C_BLUE) end
    saveRoster() end
local function broadcastCommand(g, cmd)
    local id = programId(g)
    if cmd ~= "REBOOT" and not id then
        notify(g, "请先选择程序", C_YELLOW)
        return end
    pcall(modem.open, g.port)
    if cmd == "REBOOT" then
        modem.broadcast(g.port, cmd) else
        modem.broadcast(g.port, cmd, id) end
    notify(g, "已广播 " .. cmd .. "  端口 " .. g.port, C_BLUE) end
local function switchGroup(target, message)
    if not target then return end
    if current and current ~= target then
        pcall(modem.close, current.port) end
    current = target
    pcall(modem.open, current.port)
    notify(current, message or ("切换到端口 " .. current.port), C_CYAN)
    saveConfig() end
local function drawDetail(g, addr)
    local n = g.nodes[addr]
    if not n then return nil end
    local mw = math.min(W - 8, 104)
    local mh = 21
    local mx = math.floor((W - mw) / 2) + 1
    local my = math.floor((H - mh) / 2) + 1
    drawFrame(mx, my, mw, mh, "节点详情", C_CYAN)
    local x = mx + 3
    local inner = mw - 6
    local info = STATUS_INFO[statusOf(g, n)]
    set(x, my + 1, fitText("节点地址  " .. addr, inner), C_TEXT, C_PANEL)
    set(x, my + 2, "当前状态  " .. info.label, info.color, C_PANEL)
    set(x, my + 3, "距离      " .. distanceText(n), C_TEXT, C_PANEL)
    set(x, my + 4, "最后响应  " .. lastSeenText(n), C_TEXT, C_PANEL)
    local rt, rc = runInfo(n)
    set(x, my + 5, (n.online == true and "运行状态  " or "上次运行  ") .. rt, rc, C_PANEL)
    set(x, my + 6, "节点校验  " .. (n.sum and n.sum ~= "" and n.sum or "--"), C_TEXT, C_PANEL)
    set(x, my + 7, "目标校验  " .. (g.targetSum or "未设置"), C_TEXT, C_PANEL)
    if n.run == "error" then
        set(x, my + 8, "错误信息  " .. fitText(n.err or "程序异常退出", inner - 10), C_RED, C_PANEL) end
    local bw = math.floor((inner - 4) / 3)
    local bx1, bx2, bx3 = x, x + bw + 2, x + (bw + 2) * 2
    local remote = n.online == true
    local hasId = programId(g) ~= nil
    local btns = {
        recheck = {x = bx1, y = my + 10, w = bw, h = 2},
        push = {x = bx2, y = my + 10, w = bw, h = 2},
        start = {x = bx3, y = my + 10, w = bw, h = 2},
        stop = {x = bx1, y = my + 13, w = bw, h = 2},
        reboot = {x = bx2, y = my + 13, w = bw, h = 2},
        remove = {x = bx3, y = my + 13, w = bw, h = 2},
        close = {x = x, y = my + 16, w = inner, h = 2}, }
    drawButton(btns.recheck, "重新检测本机", C_CYAN, true, false)
    drawButton(btns.push, "单独推送", C_BLUE, remote and hasId, false)
    drawButton(btns.start, "启动本机", C_GREEN, remote and hasId, false)
    drawButton(btns.stop, "停止本机", C_ORANGE, remote and hasId, false)
    drawButton(btns.reboot, "重启本机", C_RED, remote, false)
    drawButton(btns.remove, "移出名册", C_PURPLE, true, false)
    drawButton(btns.close, "关闭", C_MUTED, true, false)
    set(x, my + 19, "仅对本节点单播，其他节点不受影响", C_MUTED, C_PANEL)
    return btns end
local function openDetail(g, addr)
    while g.nodes[addr] do
        draw()
        local btns = drawDetail(g, addr)
        local ev, _, x, y = event.pull("touch")
        if ev == "touch" then
            local n = g.nodes[addr]
            local remote = n and n.online == true
            local hasId = programId(g) ~= nil
            if inRect(x, y, btns.close) then
                break elseif inRect(x, y, btns.recheck) then
                pingOne(g, addr) elseif inRect(x, y, btns.push) then
                if remote and hasId then pushOne(g, addr) end elseif inRect(x, y, btns.start) then
                if remote and hasId then targetCommand(g, addr, "START") end elseif inRect(x, y, btns.stop) then
                if remote and hasId then
                    if askConfirm("停止本机", "确认只停止节点 " .. addr:sub(1, 8) .. " ？") then
                        targetCommand(g, addr, "STOP") end end elseif inRect(x, y, btns.reboot) then
                if remote then
                    if askConfirm("重启本机", "确认只重启节点 " .. addr:sub(1, 8) .. " ？") then
                        targetCommand(g, addr, "REBOOT") end end elseif inRect(x, y, btns.remove) then
                g.nodes[addr] = nil
                saveRoster()
                notify(g, "已从名册移出 " .. addr:sub(1, 8), C_PURPLE)
                break end end end end
local function editNumber(cur, title)
    local buf = tostring(cur)
    local x, y = 2, H
    fill(1, y, W, 1, C_BG)
    set(x, y, title .. ": " .. buf .. "_", C_YELLOW, C_BG)
    while true do
        local ev, _, char, code = event.pull("key_down")
        if ev == "key_down" then
            if code == 28 then
                break elseif code == 14 then
                buf = buf:sub(1, -2) elseif char and char >= 48 and char <= 57 and #buf < 5 then
                buf = buf .. string.char(char) end
            set(x, y, title .. ": " .. buf .. "_", C_YELLOW, C_BG) end end
    return tonumber(buf) end
local function editString(cur, title)
    local buf = cur or ""
    local x, y = 2, H
    fill(1, y, W, 1, C_BG)
    set(x, y, title .. ": " .. buf .. "_", C_YELLOW, C_BG)
    while true do
        local ev, _, char, code = event.pull("key_down")
        if ev == "key_down" then
            if code == 28 then
                break elseif code == 14 then
                buf = buf:sub(1, -2) elseif char and #buf < 80 and (
                (char >= 48 and char <= 57) or
                (char >= 65 and char <= 90) or
                (char >= 97 and char <= 122) or
                char == 95 or char == 45 or char == 46 or char == 47
            ) then
                buf = buf .. string.char(char) end
            set(x, y, title .. ": " .. buf .. "_", C_YELLOW, C_BG) end end
    return buf end
loadConfig()
local loadedRoster = loadRoster()
if not fs.exists(NODES_PATH) then
    saveRoster() end
saveConfig()
pcall(modem.open, current.port)
addLog("主控面板已就绪", C_CYAN)
if loadedRoster > 0 then
    addLog("名册已加载 " .. loadedRoster .. " 台", C_MUTED) end
local quit = false
draw()
while not quit do
    local ev, _, x, y = event.pull("touch")
    if ev == "touch" then
        local g = current
        local b = view.btn
        if inRect(x, y, b.group) then
            local p = editNumber(g.port, "组端口")
            if p then
                if p < 1 or p > 65535 then
                    notify(g, "端口无效", C_RED) elseif p ~= g.port then
                    local existing = findGroup(p)
                    if existing then
                        switchGroup(existing, "已切换到端口 " .. p) else
                        local ng = addGroup(p, g.path)
                        refreshTarget(ng)
                        switchGroup(ng, "新增分组 端口 " .. p .. "，继承程序 " .. (ng.path ~= "" and ng.path or "未选择")) end end end elseif inRect(x, y, b.program) then
            local input = editString(g.path, "程序文件")
            local path, err = normalizeProgram(input)
            if path then
                if path ~= g.path then
                    g.path = path
                    refreshTarget(g)
                    g.page = 1
                    notify(g, path == "" and "已清除程序" or ("已选择 " .. path), C_PURPLE)
                    saveConfig() end else
                notify(g, err or "无效的程序文件", C_RED) end elseif inRect(x, y, b.push) then
            pushGroup(g) elseif inRect(x, y, b.start) then
            broadcastCommand(g, "START") elseif inRect(x, y, b.stop) then
            if programId(g) and askConfirm("停止本组", "确认向本组所有节点广播 STOP？") then
                broadcastCommand(g, "STOP") end elseif inRect(x, y, b.reboot) then
            if askConfirm("重启本组", "确认向本组所有节点广播 REBOOT？") then
                broadcastCommand(g, "REBOOT") end elseif inRect(x, y, b.check) then
            probeGroup(g, PROBE_TIMEOUT) elseif inRect(x, y, b.prev) then
            if #groups > 1 then
                local _, gi = findGroup(g.port)
                local ni = gi - 1
                if ni < 1 then ni = #groups end
                switchGroup(groups[ni], "切换到分组 端口 " .. groups[ni].port) end elseif inRect(x, y, b.next) then
            if #groups > 1 then
                local _, gi = findGroup(g.port)
                local ni = gi + 1
                if ni > #groups then ni = 1 end
                switchGroup(groups[ni], "切换到分组 端口 " .. groups[ni].port) end elseif inRect(x, y, b.quit) then
            quit = true else
            local addr = view.rowMap[y]
            local clickedTab = nil
            for _, tab in ipairs(view.tabs) do
                if inRect(x, y, tab.rect) then
                    clickedTab = tab.key
                    break end end
            if clickedTab then
                if g.filter ~= clickedTab then
                    g.filter = clickedTab
                    g.page = 1 end elseif inRect(x, y, view.pagePrev) then
                g.page = math.max(1, g.page - 1) elseif inRect(x, y, view.pageNext) then
                g.page = g.page + 1 elseif addr and x >= RX then
                openDetail(g, addr) end end end
    if not quit then
        draw() end end
term.clear()
