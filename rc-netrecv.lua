function start()
    local thread = require("thread")
    local shell = require("shell")
    thread.create(function()
        while true do
            pcall(shell.execute, "/home/netrecv.lua")
            require("computer").pullSignal(2)
        end
    end):detach()
end