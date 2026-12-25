local component = require("component")
local computer = require("computer")

local args = table.pack(...)
local id = args[1]
local group = args[2]
local automatic = false

if not id or id == "" then
    local existing = io.open("/home/node.info", "r")
    if existing then
        existing:close()
        return
    end
    automatic = true
    local fsid = tostring(computer.getBootAddress()):gsub("-", "")
    id = "ssass-" .. fsid:sub(1, 12)
end

if id:find("[^%w_%-]") then
    print("用法: nodeinfo <节点编号> [分组]")
    return
end

local lines = {
    "id=" .. id,
    "role=ssass",
    "program=/home/ssass.lua",
    "computer=" .. tostring(computer.address()),
    "filesystem=" .. tostring(computer.getBootAddress()),
}

if component.isAvailable("modem") then
    lines[#lines + 1] = "modem=" .. tostring(component.modem.address)
end

if group and group ~= "" then
    lines[#lines + 1] = "group=" .. group
end

local function writeFile(path, text)
    local f, err = io.open(path, "w")
    if not f then
        error(err or ("无法写入 " .. path))
    end
    f:write(text)
    f:close()
end

writeFile("/etc/hostname", id .. "\n")
writeFile("/home/node.info", table.concat(lines, "\n") .. "\n")
if not automatic then
    print("已设置节点 " .. id)
    print(table.concat(lines, "\n"))
end
