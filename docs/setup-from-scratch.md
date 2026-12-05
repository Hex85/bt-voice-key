# 从零开始装到能用

本文面向「一台干净的 Ubuntu 24.04 + 一只小米蓝牙语音遥控器 2」，
从系统初始状态走到「按住遥控器语音键说话、松开上屏」。

**先明确三段责任**，否则容易在错误的地方排查：

```
① 系统蓝牙栈 (BlueZ)      让遥控器变成一个输入设备
② 语音输入工具 (VoCoType)  录音 + 本地识别 + 上屏
③ 本项目 (bt-voice-key)    把遥控器语音键映射成 VoCoType 的热键
```

三段缺一不可。本仓库只负责 ③，但它会告诉你 ①② 缺什么。

---

## 第 0 步：体检（先做这个）

```bash
# 国内用 Gitee，海外用 GitHub，二选一
git clone https://gitee.com/hex_85/bt-voice-key.git
# git clone https://github.com/Hex85/bt-voice-key.git

cd bt-voice-key
bash scripts/check-env.sh
```

已经用 deb 装过本项目的话，体检脚本在 `/usr/share/doc/bt-voice-key/scripts/`，
不用克隆仓库：

```bash
bash /usr/share/doc/bt-voice-key/scripts/check-env.sh
```

脚本会用 ✔ / ! / ✘ 标出每一项状态，并在没通过的地方直接给出下一条该跑的命令。
后面每一步做完都可以再跑一次，直到「结论」显示**链路完整**。

---

## 第 1 步：配对遥控器

1. 打开「设置 → 蓝牙」，或在终端：

   ```bash
   bluetoothctl
   [bluetooth]# power on
   [bluetooth]# agent on
   [bluetooth]# default-agent
   [bluetooth]# scan on
   ```

2. 遥控器进入配对模式：**同时长按「Home」+「返回」5～10 秒**，直到指示灯快速闪烁。
3. 终端里出现 `小米蓝牙语音遥控器` 后：

   ```
   [bluetooth]# pair <MAC>
   [bluetooth]# trust <MAC>
   [bluetooth]# connect <MAC>
   [bluetooth]# quit
   ```

验收：`bluetoothctl info <MAC>` 显示 `Paired: yes`、`Trusted: yes`。

> 注意：此时「Connected: yes」**不代表能用**。Ubuntu 24.04 的 BlueZ 5.72 会显示已连接，
> 但系统里并没有这个输入设备——下一节解决。

---

## 第 2 步：升级 BlueZ（Ubuntu 24.04 必修）

判断是否需要：

```bash
bash scripts/check-env.sh | grep -A2 BlueZ
```

- 显示 `BlueZ 5.7x < 5.75` → **必须升级**，否则第 3、4 步做完也不会有效果
  （遥控器根本不在 `/sys/class/input` 里，本项目没有设备可抓）。
- 显示 `✔ BlueZ ≥ 5.75` → 跳过本节。

升级方式：**从源码编译到 `/usr/local`，发行版包原样保留**，随时可回退。
完整命令（以 5.88 为例，按需换版本号）见
[troubleshooting 第一节](troubleshooting.md) 的「解决：编译新版 BlueZ」小节。

摘要：

```bash
sudo apt install -y build-essential libglib2.0-dev libdbus-1-dev libudev-dev \
                    libical-dev libreadline-dev libdw-dev libsystemd-dev pkg-config
curl -fLO https://mirrors.edge.kernel.org/pub/linux/bluetooth/bluez-5.88.tar.xz
tar -xf bluez-5.88.tar.xz && cd bluez-5.88
./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var \
            --disable-cups --disable-obex --disable-mesh --disable-manpages --disable-testing
make -j"$(nproc)"
sudo install -d -m 755 /usr/local/libexec/bluetooth
sudo install -m 755 src/bluetoothd /usr/local/libexec/bluetooth/bluetoothd
sudo mkdir -p /etc/systemd/system/bluetooth.service.d
printf '[Service]\nExecStart=\nExecStart=/usr/local/libexec/bluetooth/bluetoothd\n' \
  | sudo tee /etc/systemd/system/bluetooth.service.d/override.conf
sudo systemctl daemon-reload && sudo systemctl restart bluetooth
```

验收：

```bash
bash scripts/check-env.sh | grep -A2 BlueZ      # 应显示 ✔ BlueZ 5.88
grep -H . /sys/class/input/input*/name | grep 小米
```

第二条能列出设备才说明这一步真的成功。

> 如果换完 daemon 后日志里出现 `read_pnpid_cb() Error reading PNP_ID value`，
> 说明旧绑定密钥已失效，需要删除配对重新配对一次——见
> [troubleshooting 第一节](troubleshooting.md) 末尾的「切了 daemon 之后仍然不生成设备」。

回退：删掉 `/etc/systemd/system/bluetooth.service.d/override.conf`，
再 `sudo systemctl daemon-reload && sudo systemctl restart bluetooth`。

---

## 第 3 步：安装 VoCoType 和模型

本项目不含语音识别，这一步必须有。

1. 到 [VoCoType-linux Releases](https://github.com/LeonardNJU/VocoType-linux/releases/latest)
   下载与输入法框架匹配的 deb：

   | 你的输入法 | 选这个文件 |
   |---|---|
   | Fcitx 5 | `vocotype-linux-fcitx5_<版本>_amd64.deb` |
   | IBus | `vocotype-linux-ibus_<版本>_amd64.deb` |

   国内直连 GitHub 慢的话，给下载链接前面拼 `https://gh-proxy.com/`：

   ```bash
   curl -fLO "https://gh-proxy.com/https://github.com/LeonardNJU/VocoType-linux/releases/download/v5.0.9/vocotype-linux-fcitx5_5.0.9-1_amd64.deb"
   curl -fLsS -O "https://gh-proxy.com/https://github.com/LeonardNJU/VocoType-linux/releases/download/v5.0.9/SHA256SUMS"
   sha256sum -c SHA256SUMS --ignore-missing
   sudo apt install -y ./vocotype-linux-fcitx5_*.deb
   ```

2. 下载识别模型（走 modelscope 国内源，约 1.4 GB）：

   ```bash
   /usr/libexec/vocotype-model-manager --download --all
   /usr/libexec/vocotype-model-manager --check      # 末尾应为 "missing":0
   ```

3. 启动识别后端并重启输入法框架：

   ```bash
   systemctl --user enable --now vocotype-fcitx5-backend
   fcitx5 -r -d
   ```

   > **`fcitx5 -r -d` 必须在桌面会话里的终端执行**（普通终端自带 `WAYLAND_DISPLAY`）。
   > 从 SSH、cron、或任何没有图形连接的终端里执行，fcitx5 会起得来、也能出字，
   > 但**候选词窗口再也画不出来**——症状是「能打拼音、空格出字，但看不到可选词」。
   > 中招后的修法与判据见 [troubleshooting 第七节](troubleshooting.md)。

4. 验收（用**物理键盘**）：

   ```bash
   journalctl --user -u vocotype-fcitx5-backend -n 20 | grep 'Successfully load model'
   fcitx5-remote                                    # 有输出即 fcitx5 在跑
   ```

   然后在任意输入框按住物理键盘 `F9` 说一句话、松开，应能出字。
   **这一步不通过，后面的遥控器一定也不会出字。**

---

## 第 4 步：安装本项目

两种方式，任选其一：

**A. deb 包（推荐）**

```bash
# 下载 bt-voice-key_<版本>_all.deb（两个平台都有）：
#   https://gitee.com/hex_85/bt-voice-key/releases
#   https://github.com/Hex85/bt-voice-key/releases
sudo apt install -y ./bt-voice-key_<版本>_all.deb
systemctl --user daemon-reload && systemctl --user enable --now bt-voice-key
```

**B. 从仓库**

```bash
sudo apt install -y python3-evdev
./install.sh
```

两种方式做的事一样：程序本体、udev 规则（让当前用户能读遥控器、能写 `/dev/uinput`）、
systemd 用户服务、设为开机自启。差别只在落点：

| | 程序 | udev 规则 | 用户服务 | 卸载 |
|---|---|---|---|---|
| A. deb | `/usr/lib/bt-voice-key/` + `bt-voice-key` 命令 | `/usr/lib/udev/rules.d/`（包管理） | `/usr/lib/systemd/user/`（已全局 enable） | `sudo apt remove bt-voice-key` |
| B. 仓库 | 仓库目录 + `./bridge.py` | `/etc/udev/rules.d/` | `~/.config/systemd/user/` | `./uninstall.sh` |

**别混用**：先 B 再 A（或反过来）会留下两套规则和两份 unit，`apt remove` 之后仍然在跑。
换方式前先 `./uninstall.sh`。

`systemctl --user enable --now bt-voice-key` 只需要在**当前会话**跑一次让服务立刻起来
（deb 的 postinst 已经做了全局 enable，root 无法替你启动用户级实例）。

验收：

```bash
systemctl --user is-active bt-voice-key                       # active
journalctl --user -u bt-voice-key -n 10 | grep 已独占设备
grep -H . /sys/class/input/*/name | grep 'bt-voice-key'       # 虚拟键盘存在
/usr/bin/python3 tests/selftest.py                            # 仅仓库方式；5 项断言全 PASS
bt-voice-key --list                                           # 仅 deb 方式；能看到遥控器
```

---

## 第 5 步：端到端验证

1. 点进一个能打字的输入框（记事本最稳）。
2. **按住遥控器语音键**说一句话，松开。
3. 文字应上屏；随后按遥控器 `OK` 等于回车，可直接发送。

---

## 全流程清单

- [ ] 遥控器已配对（`Paired: yes` / `Trusted: yes`）
- [ ] BlueZ ≥ 5.75（`check-env.sh` 显示 ✔）
- [ ] `/sys/class/input` 里能看到「小米蓝牙语音遥控器」
- [ ] VoCoType 已安装，模型 `missing: 0`
- [ ] 物理键盘按 `F9` 能出字
- [ ] 本项目已安装（deb 包或 `./install.sh`），服务 active
- [ ] 遥控器语音键能出字

---

## 常见卡点

| 现象 | 多半是 | 看这里 |
|---|---|---|
| 遥控器显示「已连接」，但系统里没有设备 | BlueZ 版本太低 | 本文第 2 步 |
| 换了 BlueZ 还是没设备，日志报读 PNP_ID 失败 | 旧绑定密钥失效 | 删配对后重新配对 |
| 物理键盘 F9 能出字，遥控器按键没反应 | 桥接没装或没在跑 | `journalctl --user -u bt-voice-key` |
| 说完正确上屏，几秒后又冒出别的内容 | 该吞掉按键自动重复 | 本项目已处理；自研桥接要注意 |
| 按住遥控器时浏览器被刷新 | 没有独占设备 | 确认服务日志里有「已独占设备」 |
| 有字但全是乱的/识别不准 | 麦克风选错或环境噪声 | VoCoType 设置中心 → 麦克风 |
| 能打拼音、空格出字，但看不到候选词 | fcitx5 在无图形连接的终端里被重启 | troubleshooting 第七节 |

更细的排查见 [troubleshooting.md](troubleshooting.md)。
