local component = require("component")
local computer = require("computer")
local sides = require("sides")
local event = require("event")

local config = {
  sourceSide = sides.east,        --ME流体缓存器相对转运器方向
  tankSide = sides.north,         --超级缸相对转运器方向
  feedSide = sides.up,            --流体p2p输入端相对转运器方向
  outputSide = sides.west,        --高于阈值反物质回收接口相对转运器方向
  tankReserveAmount = "100M",     --超级缸缓存数量
  ssassMaintainAmount = "78M",    --反物质维持/转运数量
  startSide = sides.south,        --SSASS主机相对红石I/O端口方向
  timeout = 8,                    --超时时长(秒)
  pollInterval = 0.15,            --轮询间隔(秒)
  outputInterval = 60,            --反物质向外部输出间隔周期
  feedTick = 15,                  --正常发配延迟tick
  minFeedTick = 12,               --错序发配延迟tick
}

for _, key in ipairs({"tankReserveAmount", "ssassMaintainAmount"}) do
  local value = config[key]
  if type(value) == "string" then
    local millions = value:match("^%s*(%d+%.?%d*)%s*[Mm]%s*$")
    config[key] = math.floor(tonumber(millions or value) * (millions and 1000000 or 1))
  end
end

local machine, transposer, redstone
local stopped, machineStopped = {}, {}

local function enabled()
  return redstone.getInput(config.startSide) > 0
end

local function pullRedstone(timeout)
  local ev, _, side = event.pull(timeout, "redstone_changed")
  if ev == "redstone_changed" and side == config.startSide and not enabled() then
    error(stopped, 0)
  end
end

local function stopMachine()
  if machine then machine.setWorkAllowed(false) end
end

local function transfer(from, to, amount)
  local _, moved = transposer.transferFluid(from, to, amount)
  return moved
end

local function feed()
  local amount = math.min(config.ssassMaintainAmount, transposer.getTankLevel(config.tankSide))
  amount = amount - amount % 16
  if amount > 0 then
    local _, moved = transposer.transferFluid(config.tankSide, config.feedSide, amount)
    return moved, amount
  end
  return 0, 0
end

local function recover(watchSwitch)
  if watchSwitch then pullRedstone(0) end
  return transfer(config.sourceSide, config.tankSide, 2147483647)
end

local function drainExcess()
  local tankLevel = transposer.getTankLevel(config.tankSide)
  if tankLevel > config.tankReserveAmount then
    transfer(config.tankSide, config.outputSide, tankLevel - config.tankReserveAmount)
  end
end

local function bootstrapIfNeeded()
  if transposer.getTankLevel(config.tankSide) > 0 then return end

  stopMachine()
  local t = computer.uptime() + config.timeout
  while machine.getWorkMaxProgress() > 0 or machine.isMachineActive() do
    if computer.uptime() >= t then error("初始化：停机超时", 0) end
    os.sleep(config.pollInterval)
  end

  local iface, bottle
  for _, kind in ipairs({"fluid_interface", "me_interface"}) do
    for address in component.list(kind, true) do
      local p = component.proxy(address)
      for _, item in ipairs(p.getItemsInNetwork() or {}) do
        local label = tostring(item.label):lower()
        local name = tostring(item.name):lower()
        if label:find("克莱因", 1, true)
          or label:find("klein", 1, true)
          or name:find("volumetric_flask_infinite", 1, true) then
          iface, bottle = p, item
          break
        end
      end
      if iface then break end
    end
    if iface then break end
  end
  if not iface then error("初始化：输出网络中没有克莱因瓶", 0) end

  bottle.size = 1
  iface.setInterfaceConfiguration(1, bottle)
  local slot
  local limit = computer.uptime() + 30
  while not slot do
    for i = 1, (transposer.getInventorySize(config.outputSide) or 0) do
      if (transposer.getContainerLevelInSlot(config.outputSide, i) or 0) > 0 then
        slot = i
        break
      end
    end
    if not slot then
      if computer.uptime() >= limit then
        iface.setInterfaceConfiguration(1)
        error("初始化：等待克莱因瓶超时", 0)
      end
      os.sleep(0.1)
    end
  end

  transposer.transferItem(config.outputSide, config.tankSide, 1, slot, 1)
  iface.setInterfaceConfiguration(1)

  while transposer.getTankLevel(config.tankSide) < config.tankReserveAmount do
    os.sleep(0.1)
  end
  drainExcess()

  transposer.transferItem(config.tankSide, config.outputSide, 1, 2, 1)

  feed()
  os.sleep(0.2)
  print("等待手动标记 ME 流体缓存器")
  while transposer.getTankLevel(config.tankSide) < config.tankReserveAmount do
    recover(false)
    os.sleep(1)
  end
  drainExcess()
  print("初始化完成")
end

local function waitFor(predicate, message, timeout)
  local limit = timeout or config.timeout
  local deadline = computer.uptime() + limit
  local lastProgress
  while true do
    pullRedstone(config.pollInterval)
    local cur = machine.getWorkProgress()
    if predicate(cur) then return end
    local now = computer.uptime()
    if lastProgress ~= cur then
      lastProgress = cur
      deadline = now + limit
    end
    if now >= deadline then
      if not enabled() then error(stopped, 0) end
      if not machine.isWorkAllowed() and machine.getWorkMaxProgress() == 0 then
        error(machineStopped, 0)
      end
      error(message, 0)
    end
  end
end

local function runSession()
  stopMachine()

  waitFor(function()
    return machine.getWorkMaxProgress() == 0 and not machine.isMachineActive()
  end, "SSASS 停机超时")

  -- 启动前把缸整理到 100M：先给满缸腾空间，回收后再排掉多出的量。
  -- 只在启动时执行，不进入工作循环。
  drainExcess()
  recover(true)
  drainExcess()
  feed()
  if not enabled() then error(stopped, 0) end
  machine.setWorkAllowed(true)

  local deadline = computer.uptime() + config.timeout
  while true do
    pullRedstone(config.pollInterval)
    if machine.isWorkAllowed() then break end
    if computer.uptime() >= deadline then
      if not enabled() then error(stopped, 0) end
      error("工作许可未生效", 0)
    end
  end
  print("启动成功")
  os.sleep(math.random() * config.pollInterval)

  local lastProgress = machine.getWorkProgress()
  local fed = true
  local late = false
  local cycle = 0
  local lastCheck = computer.uptime()
  local feedTick = config.feedTick
  local goodStreak = 0

  while true do
    pullRedstone(config.pollInterval)
    local cur = machine.getWorkProgress()

    if cur < lastProgress then
      if late then
        late = false
        fed = true
      else
        if not fed then
          feedTick = math.max(config.minFeedTick, feedTick - 1)
          goodStreak = 0
        else
          goodStreak = goodStreak + 1
          if goodStreak >= 10 then
            feedTick = math.min(config.feedTick, feedTick + 1)
            goodStreak = 0
          end
        end
        recover(false)
        cycle = cycle + 1
        if cycle % config.outputInterval == 0 then drainExcess() end
        fed = false
      end
      lastProgress = machine.getWorkProgress()
    else
      if cur >= feedTick and not fed then
        local moved, want = feed()
        fed = true
        local after = machine.getWorkProgress()
        if after < cur then
          late = true
          feedTick = math.max(config.minFeedTick, feedTick - 1)
          goodStreak = 0
        elseif want > 0 and moved < want * 0.95 then
          feedTick = math.max(config.minFeedTick, feedTick - 1)
          goodStreak = 0
        end
      end
      lastProgress = cur
    end

    local now = computer.uptime()
    if now - lastCheck >= 5 then
      lastCheck = now
      if not machine.isWorkAllowed() and machine.getWorkMaxProgress() == 0 then
        error(machineStopped, 0)
      end
    end
  end
end

local function main()
  for address in component.list("gt_machine", true) do
    local proxy = component.proxy(address)
    if proxy.getName and proxy.getName() == "antimatterForge" then
      machine = proxy
      break
    end
  end
  if not machine then error("未找到 antimatterForge", 0) end
  machine.setWorkAllowed(false)
  redstone, transposer = component.redstone, component.transposer
  bootstrapIfNeeded()

  while true do
    print("已停机，等待外部红石信号")
    while not enabled() do event.pull(10, "redstone_changed") end

    local ok, reason = pcall(runSession)
    stopMachine()
    recover(false)
    drainExcess()

    if reason == machineStopped then
      print("主机已关机；等待外部红石信号撤销后重新启用")
      while enabled() do event.pull(10, "redstone_changed") end
    elseif not ok and reason ~= stopped then
      print("运行异常：" .. tostring(reason))
      os.sleep(4)
    end
  end
end

local ok, reason = pcall(main)
local safe, shutdownReason = pcall(stopMachine)
if not safe then io.stderr:write(tostring(shutdownReason) .. "\n") end
if not ok then
  io.stderr:write("程序停止：" .. tostring(reason) .. "\n")
end
