# oc-ssass
gtnh2.9.3 oc-ssass自动化 自用 

有一些oc-hub的文件用来刷自动装系统程序的EEPROM

总控推送程序更新 子机独立运行自动化程序(已废弃,超过一百台ssass更推荐在服务端维护)
master.lua:主控程序,netrecv.lua:子机联络程序,rc-netrecv.lua:子机开机自启动联络程序

服务端维护方案
.shrc:自启动脚本,nodeinfo.lua:节点身份写入工具
.shrc会先执行 /usr/bin/nodeinfo.lua 自动生成一次节点信息,然后执行 /home/ssass.lua
