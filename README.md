# bt-voice-key

[![GitHub release](https://img.shields.io/github/v/release/Hex85/bt-voice-key)](https://github.com/Hex85/bt-voice-key/releases)
[![GitHub stars](https://img.shields.io/github/stars/Hex85/bt-voice-key?style=flat)](https://github.com/Hex85/bt-voice-key/stargazers)
[![Gitee star](https://gitee.com/hex_85/bt-voice-key/badge/star.svg?theme=white)](https://gitee.com/hex_85/bt-voice-key/stargazers)
![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Platform: Linux](https://img.shields.io/badge/Platform-Linux-lightgrey.svg)

Turn your TV remote's voice button into a push-to-talk key on Linux.

蓝牙遥控器语音键 → 按住说话键。是 [VoCoType-linux](https://github.com/LeonardNJU/VocoType-linux)
这类语音输入工具的**配套工具**：它不产生文字，只负责把遥控器那颗键送到输入法的热键上。

**本工具只做一件事：按键映射。** 它不录音、不做语音识别、不产生任何文字。

它把**小米蓝牙语音遥控器（小米遥控器 2）**的语音键映射成桌面上的「按住说话」
热键，然后交给**已有的语音输入软件**去完成录音与识别。

**目前只实测过 [VoCoType-linux](https://github.com/LeonardNJU/VocoType-linux)**
（Fcitx5 + Wayland，本地 FunASR 识别）。原理上本项目不绑定具体工具：只要目标工具满足下面
三条，就可以用 `--dst-key` 接上；不满足就接不了。

1. 热键是**单个按键**（不支持 `Ctrl+Shift+X` 这类组合键）；
2. 语义是**按住不放**说话（不是按一下开始、再按一下停止）；
3. 能在**系统级全局**抓到这个键（GNOME Wayland 下的输入法插件通常可以，依赖 X11 grab 的独立程序不行）。

其他输入法/工具尚未实测。

按住遥控器语音键说话 → 松开上屏 → 按遥控器 OK 发送。方向键、OK、返回、Home、音量键照常可用。

## 它不做什么

| 不是 | 说明 |
|---|---|
| 不是语音识别软件 | 识别由 VoCoType 等工具完成；不装那些工具，本项目按了也不会有任何文字 |
| 不做录音 | 音频由输入法自己的录音进程采集 |
| 不做通用按键重映射 | 只处理一个设备的一个键（可配置），其余按键原样透传 |
| 不修改输入法 | 输入法不知道遥控器的存在，它只看到一次普通的按键 |

## 背景

这个项目来自一个很具体的缺口。

在 Windows / macOS 上已经有现成方案把蓝牙语音遥控器（包括小米遥控器 2）当成无线麦克风：
按住遥控器语音键说话，文字进当前应用——例如开源项目
[无线麦 SayAll](https://github.com/HD838A/remote-mic-app)（[官网](https://getsayall.com/)）。
但它**只提供 Windows 与 macOS 版本，没有 Linux 版**。

在 Linux 上能找到的同类工具是 [VoCoType-linux](https://github.com/LeonardNJU/VocoType-linux)，
本地离线识别、可用性都不错，但它**只能用键盘按键触发**（默认 `F9`），不认遥控器。

而 Linux 本身已经能把这只遥控器识别成一个普通输入设备——只差「把遥控器的语音键
换成 `F9`」这一层胶水。本项目就是这层胶水：

```
SayAll 的做法（Windows/macOS）     本项目 + VoCoType（Linux）
遥控器 → 音频 → 第三方语音 App      遥控器 → 按键映射 → VoCoType → 文字
```

选择只针对小米遥控器 2，是因为这就是手头唯一要用的设备；
相比做一个通用按键映射框架，把这只遥控器做到开箱可用更实际。

本项目仅借鉴上述项目的思路，未复用其代码（SayAll 为 GPL-3.0，本项目为 MIT）。

本项目是**社区配套工具，非 VoCoType-linux 官方项目**，与该项目作者无关。

## 为什么需要它

遥控器的语音键上报的是 `KEY_F5`。而桌面热键系统（输入法插件、快捷键守护进程）
**只匹配按了哪个键，不区分是哪个设备按的**——直接把语音输入的热键设成 F5，
你物理键盘的 F5（浏览器刷新）也会触发录音。

这个小程序的做法是：

```
遥控器 (/dev/input/eventN)
      │  独占（EVIOCGRAB），其他程序收不到它的按键
      ▼
   桥接进程
      │  语音键 KEY_F5 → 改写为 KEY_F9
      │  其余按键原样透传
      ▼
虚拟键盘 (/dev/uinput)
      │
      ▼
输入法/桌面收到一次普通的 F9 按下与松开
```

- 语音输入软件只知道「有人按住了 F9」，不需要任何改造；
- 物理键盘的 F5/F9 行为完全不变；
- 遥控器的其他键仍然能用（透传到虚拟键盘）。

## 前置条件

> **不确定自己缺哪一步？** 先跑体检，它会逐项检查并直接给出下一条该跑的命令：
>
> ```bash
> bash scripts/check-env.sh                              # 从仓库跑
> bash /usr/share/doc/bt-voice-key/scripts/check-env.sh  # 用 deb 装的
> ```
>
> 从一台干净的 Ubuntu 24.04 装到能用，完整顺序（蓝牙配对 → 升级 BlueZ →
> 装 VoCoType 与模型 → 装本项目）见 **[docs/setup-from-scratch.md](docs/setup-from-scratch.md)**。

| 项 | 要求 |
|---|---|
| **语音输入工具** | **必需**。例如 [VoCoType-linux](https://github.com/LeonardNJU/VocoType-linux)（Fcitx5 / IBus 集成），并确认它的「按住说话」热键可用。本项目只负责把遥控器按键送到这个热键上 |
| 系统 | Linux + systemd（在 Ubuntu 24.04 / Wayland 实测） |
| Python | 3.x + `python3-evdev` |
| BlueZ | **≥ 5.75**。Ubuntu 24.04 自带 5.72，无法解析该遥控器的 HID 描述符，设备根本不会出现在 `/sys/class/input` 里 |
| 遥控器 | 已在系统里完成蓝牙配对（`bluetoothctl info <MAC>` 显示 `Paired: yes`） |

BlueZ 版本不够时请先看 [docs/troubleshooting.md](docs/troubleshooting.md#一设备显示已连接但系统里没有输入设备)，
里面有从源码编译新版 BlueZ 并保留发行版包的完整步骤。

## 安装

> 先装好语音输入工具，并确认用物理键盘按它的「按住说话」键能正常上屏；
> 本项目只是把这颗键替换成遥控器上的语音键。

### 方式 A：deb 包（推荐，适合普通用户）

从发行版页面下载 `bt-voice-key_<版本>_all.deb`，国内用
[Gitee Releases](https://gitee.com/hex_85/bt-voice-key/releases)、海外用
[GitHub Releases](https://github.com/Hex85/bt-voice-key/releases)，然后：

```bash
sudo apt install -y ./bt-voice-key_<版本>_all.deb
systemctl --user daemon-reload && systemctl --user enable --now bt-voice-key
```

deb 包负责的部分：程序（`/usr/lib/bt-voice-key/bridge.py` + `bt-voice-key` 命令）、
udev 规则（装在 `/usr/lib/udev/rules.d/`，postinst 自动 reload）、systemd **用户**服务，
并已对所有用户 `enable`（下次登录自动运行）。

安装后那第二条命令只是**让当前这个会话立刻启动**——`systemctl --user` 必须由你自己执行，
root 的安装脚本无法替你启动用户级实例。所以它只需要跑一次，不是每次开机都要跑。

> **两种安装方式别混用**：先跑过 `./install.sh` 再装 deb（或反过来）会留下两份规则
> （`/etc/udev/rules.d/` 与 `/usr/lib/udev/rules.d/`）和用户级 unit 覆盖
> `/usr/lib` 里的包内 unit，之后 `apt remove` 也删不干净。换方式前先跑一次 `./uninstall.sh`。

卸载：`sudo apt remove bt-voice-key`（会一并停用服务、reload udev）。

### 方式 B：从仓库安装（适合想改代码的人）

```bash
sudo apt install -y python3-evdev

# 国内用 Gitee，海外用 GitHub，二选一
git clone https://gitee.com/hex_85/bt-voice-key.git
# git clone https://github.com/Hex85/bt-voice-key.git

cd bt-voice-key
./install.sh
```

### 配套脚本

| 脚本 | 作用 | 可重复执行 |
|---|---|---|
| `scripts/check-env.sh` | 环境体检，逐项给出状态和下一条命令 | ✅ |
| `scripts/install-vocotype.sh` | 安装/升级 VoCoType-linux，并下载识别模型（约 1.4 GB） | ✅ 已是最新则跳过 |
| `scripts/setup-bluez.sh` | BlueZ < 5.75 时编译新版到 `/usr/local`（保留发行版包、可回退） | ✅ 已达标则跳过 |
| `scripts/build-deb.sh` | 构建 `dist/bt-voice-key_<版本>_all.deb` | ✅ |

```bash
GH_MIRROR=https://gh-proxy.com/ bash scripts/install-vocotype.sh   # 国内加速
bash scripts/setup-bluez.sh                                        # 仅当版本不足才动手
```

### 自己构建 deb

```bash
bash scripts/build-deb.sh      # 产物在 dist/
```

`install.sh` 会做三件事：写 `/etc/udev/rules.d/70-bt-voice-key.rules`（给遥控器设备与
`/dev/uinput` 加 `uaccess`，免 root）、生成 systemd 用户服务、启用并启动它。

## 使用

1. 按住遥控器**语音键**说一句话，松开。
2. 文字由语音输入工具上屏。
3. 按遥控器 **OK** = 回车，发送消息。

## 验证安装

```bash
bt-voice-key --list                                 # deb 安装（等价于 ./bridge.py --list）
./bridge.py --list                                  # 仓库安装
# 应看到「小米蓝牙语音遥控器」，并显示 keys 数量
journalctl --user -u bt-voice-key -n 20            # 应看到「已独占设备，开始转发 KEY_F5 -> KEY_F9」
grep -H . /sys/class/input/*/name | grep -i 'virtual keyboard'   # 虚拟键盘已创建
```

## 配置

默认值：设备名 `小米蓝牙语音遥控器`、源键 `KEY_F5`、目标键 `KEY_F9`。

改法一（deb 与仓库安装通用）：用 systemd drop-in 覆盖，不去改单元文件本身，
升级/重装后不会丢：

```bash
systemctl --user edit bt-voice-key          # 打开编辑器，填入下面三行
```

```ini
[Service]
Environment="BT_REMOTE_DEVICE=小米蓝牙语音遥控器"
Environment="BT_REMOTE_SRC_KEY=KEY_F5"
Environment="BT_REMOTE_DST_KEY=KEY_PAUSE"
```

保存后再 `systemctl --user restart bt-voice-key`。想撤销就删掉
`~/.config/systemd/user/bt-voice-key.service.d/` 整个目录。

> 从仓库 `./install.sh` 装的用户也可以直接改 `~/.config/systemd/user/bt-voice-key.service`
> 里的三行 `Environment=`；但 deb 装的单元在 `/usr/lib/systemd/user/`（包管理的，别手改），
> 只能用上面的 drop-in。

改法二：不用服务，手动跑一次看现象

```bash
bt-voice-key --device-name "小米蓝牙语音遥控器" --src-key KEY_F5 --dst-key KEY_PAUSE -v   # deb
./bridge.py --device-name "小米蓝牙语音遥控器" --src-key KEY_F5 --dst-key KEY_PAUSE -v    # 仓库
```

`-v` 会把每个按键事件打到终端，方便确认键码。

## 与 VoCoType 配合

VoCoType 的「按住说话」默认是 `F9`（`~/.config/fcitx5/conf/vocotype.conf` 里的 `PTTKey`）。
两边对上即可：

- VoCoType 用默认 `F9`，本项目用默认 `KEY_F9` → 开箱即用；
- 若把 VoCoType 改成别的键，本项目加 `--dst-key KEY_XXX`（或改 `Environment=`）跟着改；
- 反过来，想用别的键触发，也可以只改本项目、不动 VoCoType。

VoCoType 自身需要先装好并下载模型（否则录音软件都不存在），安装步骤见它的官方 README。

## 自测（不需要真遥控器）

自测脚本在仓库里（deb 包不含 `tests/`，装包用户跳过这一节）：

```bash
sudo apt install -y python3-evdev
/usr/bin/python3 tests/selftest.py
```

它会造一个假的同名设备，验证四条断言：能独占设备、语音键被改写成目标键、
自动重复被丢弃、其他键正常透传。目标键用 `KEY_PAUSE`，不会触发语音输入。

## 已验证的硬件

小米蓝牙语音遥控器（小米遥控器 2），键位如下：

| 遥控器按键 | 上报键码 | 本程序的行为 |
|---|---|---|
| 语音键 | `KEY_F5` | 改写成 `KEY_F9`（可配置） |
| 方向键 | `KEY_UP` / `DOWN` / `LEFT` / `RIGHT` | 原样透传 |
| OK | `KEY_ENTER` | 原样透传（等于回车） |
| 返回 | `KEY_BACK` | 原样透传 |
| Home | `KEY_HOME` | 原样透传 |
| 音量 ± | `KEY_VOLUMEUP` / `KEY_VOLUMEDOWN` | 原样透传 |

## 已知限制

- 只在上面这一款遥控器上验证过。其他遥控器需要自己 `./bridge.py --list` 查名字、
  用 `evtest` 查键码，再改 `--device-name` / `--src-key`。
- 语音输入工具方面只实测过 VoCoType-linux（Fcitx5 + Wayland），其他工具未验证。
- 目标键只支持**单个按键**。目标工具若用组合键热键（`Ctrl+Shift+X` 这类），当前版本接不了。
- 依赖较新的 BlueZ（见前置条件）。
- 桥接进程独占遥控器设备；进程异常退出时按键会自动恢复（内核在进程退出时释放 grab）。

## 排错

见 [docs/troubleshooting.md](docs/troubleshooting.md)。

## License

MIT
