# 排错

## 一、设备显示「已连接」，但系统里没有输入设备

症状：

```bash
bluetoothctl info <MAC>     # Paired: yes, Trusted: yes, Connected: yes
grep . /sys/class/input/input*/name   # 找不到「小米蓝牙语音遥控器」
```

按键完全没反应，`./bridge.py --list` 也看不到它。

原因：BlueZ 解析 HID-over-GATT 描述符失败，主动放弃了这个设备。看日志可确认：

```bash
journalctl -u bluetooth -b --no-pager | grep -iE 'hog|hid'
```

出现下面这类行就是它：

```
profiles/input/hog-lib.c:report_reference_cb() Read Report Reference descriptor failed: Request attribute has encountered an unlikely error
profiles/deviceinfo/deviceinfo.c:read_pnpid_cb() Error reading PNP_ID value: Request attribute has encountered an unlikely error
```

相关修复在上游 **BlueZ 5.75** 一线（更早的 HoG 修复散在 5.55/5.65）。Ubuntu 24.04 发的是 5.72
且没有 backport。检查：

```bash
bluetoothctl --version
apt-cache policy bluez | head -3
```

### 解决：编译新版 BlueZ，装到 /usr/local，不动发行版包

以 5.88 为例（按需换成更新的版本号）：

```bash
# 1. 编译依赖
sudo apt install -y build-essential libglib2.0-dev libdbus-1-dev libudev-dev \
                    libical-dev libreadline-dev libdw-dev libsystemd-dev pkg-config

# 2. 取源码（国内可换镜像）
curl -fLO https://mirrors.edge.kernel.org/pub/linux/bluetooth/bluez-5.88.tar.xz
tar -xf bluez-5.88.tar.xz && cd bluez-5.88

# 3. 编译（不需要的部分关掉，快很多）
./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var \
            --disable-cups --disable-obex --disable-mesh --disable-manpages --disable-testing
make -j"$(nproc)"

# 4. 只把 daemon 装到 /usr/local
sudo install -d -m 755 /usr/local/libexec/bluetooth
sudo install -m 755 src/bluetoothd /usr/local/libexec/bluetooth/bluetoothd

# 5. 用 systemd drop-in 切换 ExecStart（发行版包保持原样）
sudo mkdir -p /etc/systemd/system/bluetooth.service.d
printf '[Service]\nExecStart=\nExecStart=/usr/local/libexec/bluetooth/bluetoothd\n' \
  | sudo tee /etc/systemd/system/bluetooth.service.d/override.conf

sudo systemctl daemon-reload && sudo systemctl restart bluetooth

# 6. 验收
sudo readlink /proc/$(pgrep -x bluetoothd)/exe   # 应指向 /usr/local/libexec/bluetooth/bluetoothd
bluetoothctl --version
```

回退：删掉 `/etc/systemd/system/bluetooth.service.d/override.conf`，再
`sudo systemctl daemon-reload && sudo systemctl restart bluetooth`，就回到发行版版本。

### 切了 daemon 之后仍然不生成设备

换 daemon 后如果连接能建立但立刻断开，并且日志变成**所有** GATT 读取都失败
（`read_pnpid_cb() Error reading PNP_ID value`），说明主机与遥控器之间的加密密钥已经对不上
（常见于旧配对信息残留）。需要删除配对、重新配对：

```bash
bluetoothctl remove <MAC>
bluetoothctl --timeout 5 pairable on
```

然后让遥控器进入配对模式（**同时长按 Home + 返回 5～10 秒**，指示灯快闪），
再等待配对完成。配对期间可以用下面的循环自动接住设备：

```bash
for i in $(seq 1 20); do
  { echo "agent on"; echo "default-agent"; echo "pairable on"; echo "scan on"; sleep 28
    echo "pair <MAC>"; sleep 18; echo "trust <MAC>"; sleep 2; echo "connect <MAC>"; sleep 12
    echo quit; } | timeout 90 bluetoothctl
  grep -iq 'xiaomi\|小米' /sys/class/input/*/name 2>/dev/null && { echo FOUND; break; }
  sleep 3
done
```

## 二、按住语音键时，浏览器/应用也跟着响应

说明没有独占设备（`EVIOCGRAB` 没生效或用的是旧脚本）。本程序的 `dev.grab()` 就是为此。
确认服务日志里有「已独占设备」。

## 三、说完话几秒后，屏幕上又冒出不是自己说的内容

原因是把按键的**自动重复事件（`EV_KEY` value=2）**也转发给了输入法。按住说话类应用会把
每个 REPEAT 当成一次新的按下，于是录音被反复重开，松手后仍有一次在录，把后续环境声识别上屏。

本程序已丢弃 REPEAT（只转发 0=松开、1=按下）。自己实现时同样的坑要注意。

## 四、服务起不来 / 一直显示「等待设备」

```bash
systemctl --user status bt-voice-key
journalctl --user -u bt-voice-key -n 50
```

- `ModuleNotFoundError: No module named 'evdev'` → `sudo apt install -y python3-evdev`
  （注意服务用的是系统 `/usr/bin/python3`，不是虚拟环境里的 Python）
- 一直「等待设备」→ 蓝牙没连上，先 `bluetoothctl info <MAC>` 确认 `Connected: yes`；
  遥控器休眠时按一下按键唤醒
- `Permission denied: '/dev/input/eventN'` → udev 规则没生效：

```bash
getfacl -p /dev/input/eventN | grep user:$USER      # 应有 user:你的用户名:rw-
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=input --action=change
```

## 五、想确认遥控器各键的真实键码

```bash
sudo apt install -y evtest
sudo evtest /dev/input/eventN
```

按一下要查的键，输出里的 `KEY_*` 就是它的键码；`value 1` 按下、`0` 松开、`2` 自动重复。

## 六、event 编号每次重连都变

不要写死 `/dev/input/eventN`。本程序按设备名遍历 `evdev.list_devices()` 查找，
设备断开后会重新扫描，因此蓝牙断连重连不需要人工干预。

## 七、能出字但看不到候选词

症状：拼音能打、按空格能上屏中文，但候选词窗口（以及 VoCoType 的状态条）不出现；
`fcitx5-remote -n` 没有输出。

原因：fcitx5 被从**没有图形连接的终端**重启过（SSH、cron、自动化脚本、CI 里的
`fcitx5 -r -d`）。新进程拿不到 `WAYLAND_DISPLAY` / `DISPLAY`，输入法引擎照跑、
按键照收，但经典界面（classicui）建不出窗口。

判据：

```bash
PID=$(pgrep -x fcitx5)
tr '\0' '\n' < /proc/$PID/environ | grep -E '^(WAYLAND_DISPLAY|DISPLAY)='   # 空 = 中招
ps -o rss,nlwp -p $PID      # 坏掉的实例约 12MB / 1 线程；正常约 80MB / 9 线程
journalctl --user -u fcitx5-session -n 20 | grep 'Created classicui'       # 正常会有这条
```

修复：把实例换成由 systemd 用户会话环境启动的那个。

```bash
fcitx5-remote -e && sleep 1                              # 停掉坏实例
systemd-run --user --unit=fcitx5-session --collect /usr/bin/fcitx5
```

注意**不要**在 systemd 单元里写 `fcitx5 -d`：它会 fork 后父进程退出，systemd 判定服务
结束，给整个 cgroup 发 SIGTERM（日志里是 `Get Signal No.: 15`），刚起来的实例立刻死。

日常正确做法：在**桌面会话的终端**里用 `fcitx5 -r -d` 重启，或直接注销重登。
