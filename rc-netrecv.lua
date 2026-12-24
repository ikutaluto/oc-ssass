function start()
    local thread   = require("thread")
    local shell    = require("shell")
    local computer = require("computer")
    thread.create(function()
        while true do
            shell.run("/home/netrecv.lua")
            computer.pullSignal(2)
        end
    end):detach()
end