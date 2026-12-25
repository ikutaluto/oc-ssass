# oc-ssass

GTNH 2.9.3 / OpenComputers 的自用部署仓库。

这篇说明只讲**怎么装机、怎么自启动、服主怎么更新现有节点**，不展开 `ssass.lua` 本身的自动化逻辑。

## 先看懂三件事

1. **GitHub 仓库是安装源。** 新节点安装时，安装器从本仓库下载 `stage2.lua`、`oc-manifest.cfg` 和要装的文件。
2. **安装 EEPROM 只管第一次装机。** 安装成功后，EEPROM 会被改写成普通 Lua BIOS，以后开机直接进硬盘里的 OpenOS。
3. **服主更新的是服务器存档里的节点硬盘，不是改 GitHub。** 已装好的节点不会自动从仓库同步；要直接改对应节点目录，再让节点重启。

装机流程：

```text
mkinstaller 刷安装 EEPROM
        ↓
目标机开机 → 安装器读取仓库 → 写 OpenOS 和程序文件
        ↓
成功后安装器把 EEPROM 恢复为标准 Lua BIOS，并重启
        ↓
OpenOS → /home/.shrc → nodeinfo → /home/ssass.lua
```

## 需要准备什么

- **制作机**：一台能正常运行的 OpenOS 电脑，有 GPU、屏幕，并装有 oc-hub 的 `mkinstaller`。本仓库的 `installer/` 目录就是给它用的安装器文件。
- **每台要装的节点**：安装 EEPROM、一块可写硬盘、Internet Card、屏幕和 GPU。
- **OpenOS 软盘（推荐）**：目标机还没有 OpenOS 时，安装器会优先从插着的 OpenOS 软盘复制系统，不再从网络下载 OpenOS。

> 软盘只省掉 OpenOS 的下载。`stage2.lua`、`oc-manifest.cfg`、`ssass.lua`、`shrc`、`nodeinfo.lua` 和 `luabios.lua` 仍要从 GitHub 下载，所以装机时目标机需要能访问 GitHub。

每台节点使用自己的安装 EEPROM。一块 EEPROM 成功装完一台后就已经变成普通 BIOS 了，下一台需要重新用 `mkinstaller` 刷一块（或在制作机上把同一块重刷回安装器）。

## 第一步：刷安装 EEPROM

在制作机上运行 `mkinstaller`，把要刷的 EEPROM 插在制作机里。

1. 类型选 **1. auto-installer**。
2. 配置填：

   | 项目 | 填写内容 |
   | --- | --- |
   | GitHub user/org | `ikutaluto` |
   | Repository | `oc-ssass` |
   | Branch | `main` |
   | Stage-2 path | `installer/stage2.lua` |

3. 可以起个 profile 名保存，之后不用重复填；不保存就直接回车。
4. 确认界面出现后输入大写的 `FLASH`。

刷写前，mkinstaller 会把原来 EEPROM 的内容备份到制作机的 `/home/eeprom-backup.lua`。刷好后这块 EEPROM 就是安装 EEPROM。

## 第二步：给节点自动装系统

1. 把刷好的安装 EEPROM、Internet Card 和可写硬盘装进目标机；有 OpenOS 软盘就插上软盘，接好屏幕和 GPU，然后开机。
2. 屏幕会显示下载和安装进度。安装器从本仓库读取 `oc-manifest.cfg`，把列出的程序文件写进硬盘。
3. 安装器这样选目标盘：
   - 如果某块**可写**硬盘已经有 OpenOS（根目录有 `/init.lua`），就装到这块盘，并跳过 OpenOS 安装；
   - 否则选容量最大的可写硬盘作为目标盘。这时有 OpenOS 软盘就从软盘复制；没有软盘才从 `oc-manifest.cfg` 的 `openos` 项指向的 GTNH 仓库下载。

   想装到指定硬盘时，不要同时留另一块已经装了 OpenOS 的可写盘。
4. 成功后，硬盘卷标会变成 `OC-ssass`，EEPROM 会被恢复为标准 Lua BIOS，启动盘指向这块硬盘。屏幕显示 `installation complete - rebooting in 5 seconds` 后，机器会在 5 秒后自动重启。
5. 重启后直接进入 OpenOS，并自动启动节点程序。

如果安装中途报错，先按屏幕提示检查网络或硬盘，然后重新开机重试。已经复制到目标盘的 OpenOS 会被识别并跳过，安装器会继续补齐或覆盖要安装的程序文件。

## 第三步：开机后的自启动

成功安装后，硬盘上有这三个文件：

| 安装后的路径 | 来源 | 作用 |
| --- | --- | --- |
| `/home/.shrc` | 仓库的 `shrc` | OpenOS 交互式 Shell 启动时执行 |
| `/usr/bin/nodeinfo.lua` | 仓库的 `nodeinfo.lua` | 第一次启动时生成节点身份 |
| `/home/ssass.lua` | 仓库的 `ssass.lua` | 节点主程序 |

开机顺序：

```text
Lua BIOS → OpenOS → 交互式 Shell 读取 /home/.shrc
         → /usr/bin/nodeinfo.lua
         → /home/ssass.lua
```

`.shrc` 的两行内容就是先运行 `nodeinfo`，再运行主程序。主程序在终端前台运行，输出和手动启动时一样。

### 节点编号

第一次启动时，如果 `/home/node.info` 不存在，`nodeinfo.lua` 会自动生成节点信息：

- 默认编号是 `ssass-` 加上启动盘地址的前 12 位十六进制字符（地址里的 `-` 会去掉）。
- 同时写入 `/etc/hostname` 和 `/home/node.info`。
- 之后再开机发现 `/home/node.info` 已存在，就不会覆盖它。

要自己指定编号和分组，先让主程序退出或中断、回到 Shell，再运行：

```bash
/usr/bin/nodeinfo.lua ssass-001 group1
```

`group1` 可以省略。编号只能使用字母、数字、`_` 和 `-`。执行后重启机器，新编号和分组才会用于启动流程。也可以在中断主程序后运行 `nodeinfo ssass-001 group1`，效果相同。

### 关于自启动的限制

- 这是 **OpenOS 交互式 Shell 的自启动**，节点需要正常的 GPU、屏幕和终端，不能当成无屏幕的后台服务。
- 主程序没有守护进程，也没有自动拉起。它退出或报错后会回到 Shell 提示符，不会再启动一次；重新开机才会再次执行 `.shrc`，也可以手动运行 `/home/ssass.lua`。
- 如果一直停在 Shell 提示符，检查 `/home/.shrc` 是否存在，以及屏幕上有无主程序的报错信息。

## 第四步：服主怎么更新现有节点

**改 GitHub 仓库不会改动已安装的节点。** 仓库只在“新节点安装”时被安装器下载；装好后的机器每次开机不会访问 GitHub，也不会自动拉取新版本。更新现有节点，是改服务器存档里的硬盘文件。

只更新主程序时，**不用重新刷 EEPROM，也不用重新跑安装器**：替换节点硬盘里的 `home/ssass.lua`，再重启这台节点即可。反过来，准备装新节点前，要先把准备部署的文件提交并推到仓库的 `main` 分支，安装器读取的是 `main` 的当前内容。

### 文件对应关系

OpenComputers 把硬盘保存在服务端存档的 `opencomputers` 目录下，一般长这样：

```text
world/opencomputers/<文件系统 UUID>/
```

以服务端实际的存档路径为准。对应关系：

| 仓库里的文件 | 节点目录下的实际位置 | 什么时候要改 |
| --- | --- | --- |
| `ssass.lua` | `world/opencomputers/<UUID>/home/ssass.lua` | 更新主程序时 |
| `shrc` | `world/opencomputers/<UUID>/home/.shrc` | 更新自启动脚本时 |
| `nodeinfo.lua` | `world/opencomputers/<UUID>/usr/bin/nodeinfo.lua` | 更新节点信息工具时 |
| `oc-manifest.cfg` | 不放进节点目录 | 只影响以后新装的节点 |
| `installer/*` | 不在节点硬盘里 | 只用于安装 EEPROM；其中 `boot.lua` 已经写进已刷的 EEPROM，改仓库不会自动改旧 EEPROM |

找节点时，可以打开 `<UUID>/home/node.info`，里面有 `id`、`group`、`computer`、`filesystem` 等信息，便于把硬盘目录和游戏里的机器对应起来。`/home/node.info` 和 `/etc/hostname` 是每台机器自己生成的数据，不要把一台机器的这两个文件复制给其他机器。

### 推荐更新步骤

1. 先备份服务端存档，至少备份 `world/opencomputers`。
2. **保存并停止服务器**，再改节点文件。
3. 对要更新的节点目录，用仓库里的新文件替换对应的 `home/ssass.lua`；如果这次也改了自启动脚本或节点信息工具，再替换 `home/.shrc`、`usr/bin/nodeinfo.lua`。
4. 部署这次更新时，先更新一台测试机，确认没有问题再批量更新其他节点。
5. 启动服务器，让相关节点重新启动。运行中的程序只存在于内存里，不重启节点就不会加载新文件；服务器重启后如果节点还没有重新启动，在游戏里让对应电脑重启一次。

> OpenComputers 的 `filesystem.bufferChanges` 默认是 `true`，运行中的文件改动会先留在内存缓冲里，外部直接改存档目录可能被覆盖。所以默认配置下不要在开服时直接改这些文件。如果已经把这个设置改为 `false`，可以不停服改文件，但改完仍然要重启节点才会运行新程序。

### 批量更新（可选，PowerShell 示例）

下面示例只改已经装过 `ssass` 的节点，并且只替换该节点上已经存在的三个文件。**先停服、备份，并修改路径后再运行。**

```powershell
$repoDir = "D:\oc-ssass"                        # 本仓库检出目录
$ocDir   = "D:\server\world\opencomputers"     # 服务端存档的 opencomputers 目录

$files = @{
    "home\ssass.lua"       = "ssass.lua"
    "home\.shrc"           = "shrc"
    "usr\bin\nodeinfo.lua" = "nodeinfo.lua"
}

Get-ChildItem -LiteralPath $ocDir -Directory | ForEach-Object {
    $nodeDir = $_.FullName
    if (Test-Path -LiteralPath (Join-Path $nodeDir "home\ssass.lua")) {
        foreach ($target in $files.Keys) {
            $dst = Join-Path $nodeDir $target
            if (Test-Path -LiteralPath $dst) {
                Copy-Item -LiteralPath (Join-Path $repoDir $files[$target]) -Destination $dst -Force
            }
        }
        Write-Host "已更新 $($_.Name)"
    }
}
```

Linux 服务端按同一张对应表复制文件即可。不要用这个脚本覆盖 `/home/node.info`、`/etc/hostname` 等每台机器自己的数据。

## 常见问题

**开机蓝色错误页，提示连接 `raw.githubusercontent.com/.../stage2.lua` 超时**

这是安装器在下载安装脚本时就无法访问 GitHub，还没读到 `oc-manifest.cfg`。插 OpenOS 软盘不能绕过这一步。检查目标机的 Internet Card 和服务器到 GitHub 的网络，然后重新开机重试。

**没有插 OpenOS 软盘，安装器开始下载 OpenOS**

这是正常的兜底流程。当前 `oc-manifest.cfg` 的 `openos` 项指向 `GTNewHorizons/OpenComputers` 的 OpenOS 目录；这一步还要用 GitHub API 和 raw 下载。网络不稳定时建议始终插 OpenOS 软盘。

**改完 GitHub，游戏里的节点没有更新**

这是设计如此。GitHub 是安装源，不是运行时的同步源。按上面“服主怎么更新现有节点”的步骤改服务器存档并重启节点。

**开机后停在 Shell，没有自动运行**

先确认节点有正常屏幕和终端，再检查 `/home/.shrc` 和 `/home/ssass.lua` 是否存在。若主程序报错退出，修复后重启机器即可；这套启动方式不会在退出后自动重新拉起程序。

**改过文件、也重启了，节点编号却变了**

只有在 `/home/node.info` 不存在时才会自动生成编号。不要删除这个文件来“刷新编号”；要改名请用 `/usr/bin/nodeinfo.lua <编号> [分组]`。

## 仓库范围

这条自动安装与自启动链路使用 `oc-manifest.cfg`、`shrc`、`nodeinfo.lua`、`ssass.lua` 和 `installer/` 中的安装器文件。`hive/`、`gui/`、`ocgit/` 等其他目录不在 `oc-manifest.cfg` 的安装清单里，本说明不涉及它们。
