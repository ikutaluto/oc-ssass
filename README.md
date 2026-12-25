# oc-ssass
gtnh2.9.3 oc-ssass自动化 自用 

有一些oc-hub的文件用来刷自动装系统程序的EEPROM

服务端维护方案
.shrc:自启动脚本,nodeinfo.lua:节点身份写入工具
.shrc会先执行 /usr/bin/nodeinfo.lua 自动生成一次节点信息,然后执行 /home/ssass.lua
