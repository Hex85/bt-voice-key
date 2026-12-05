#!/usr/bin/env bash
# 把 BlueZ 升到能识别 BLE HID 遥控器的版本（≥ 5.75）。
# 做法：源码编译到 /usr/local，systemd drop-in 只覆盖 ExecStart，发行版包原样保留。
# 版本门控：当前运行的 bluetoothd 已 ≥ 5.75 时直接退出，可反复执行。
#
#   BLUEZ_VER=5.88                  # 要编译的版本
#   BLUEZ_MIRROR=                   # 源码镜像前缀，默认官方 kernel.org
#   FORCE=1                         # 即使已达标也重新编译

set -uo pipefail

NEED="5.75"
VER="${BLUEZ_VER:-5.88}"
MIRROR="${BLUEZ_MIRROR:-https://mirrors.edge.kernel.org/pub/linux/bluetooth}"
WORK="${WORKDIR:-$HOME/.cache/bt-voice-key}"
TARGET=/usr/local/libexec/bluetooth/bluetoothd
DROPIN=/etc/systemd/system/bluetooth.service.d/override.conf

say()  { echo "==> $*"; }
die()  { echo "错误: $*" >&2; exit 1; }
hint() { echo "    → $*"; }
ver_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }

running_bluez_version() {
  local pid exe
  pid=$(pgrep -x bluetoothd | head -1) || return 1
  exe=$(tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null | head -1)
  [ -n "$exe" ] || exe="/proc/$pid/exe"
  "$exe" --version 2>/dev/null | awk '{print $NF}'
}

running_exe() {
  local pid
  pid=$(pgrep -x bluetoothd | head -1) || return 1
  tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null | head -1
}

# ---------- 1. 版本门控 ----------
CUR=$(running_bluez_version || true)
EXE=$(running_exe || true)
say "当前 bluetoothd: ${CUR:-未知}  ($EXE)"
if [ -n "$CUR" ] && ver_ge "$CUR" "$NEED" && [ "${FORCE:-0}" != "1" ]; then
  say "已满足 ≥ $NEED，无需编译"
  [ "$EXE" = "$TARGET" ] && hint "使用的是自编译版本；如要回到发行版，删掉 $DROPIN 后重启 bluetooth"
  exit 0
fi

# ---------- 2. 依赖 ----------
say "检查编译依赖"
DEPS="build-essential libglib2.0-dev libdbus-1-dev libudev-dev libical-dev libreadline-dev libdw-dev libsystemd-dev pkg-config"
MISSING=""
for p in $DEPS; do
  dpkg -s "$p" >/dev/null 2>&1 || MISSING="$MISSING $p"
done
if [ -n "$MISSING" ]; then
  say "安装缺失依赖:$MISSING（需要 sudo 密码）"
  sudo apt install -y $MISSING || die "依赖安装失败"
else
  echo "    依赖齐全"
fi

# ---------- 3. 下载 ----------
mkdir -p "$WORK"
TARBALL="bluez-$VER.tar.xz"
SRC="$WORK/$TARBALL"
if [ -s "$SRC" ] && tar -tJf "$SRC" >/dev/null 2>&1; then
  say "已有可用的源码包，跳过下载"
else
  say "下载 bluez-$VER 源码"
  curl -fL --retry 3 -m 600 -o "$SRC" "$MIRROR/$TARBALL" || die "下载失败: $MIRROR/$TARBALL"
  tar -tJf "$SRC" >/dev/null 2>&1 || die "下载的文件不完整，删掉重试: $SRC"
fi

# ---------- 4. 编译 ----------
say "解压并编译（8 核约 1-2 分钟）"
rm -rf "$WORK/bluez-$VER"
tar -xf "$SRC" -C "$WORK" || die "解压失败"
cd "$WORK/bluez-$VER" || die "目录不存在"

./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var \
            --disable-cups --disable-obex --disable-mesh \
            --disable-manpages --disable-testing >"$WORK/configure.log" 2>&1 \
  || { tail -20 "$WORK/configure.log" >&2; die "configure 失败，日志: $WORK/configure.log"; }

make -j"$(nproc)" >"$WORK/make.log" 2>&1 \
  || { tail -20 "$WORK/make.log" >&2; die "编译失败，日志: $WORK/make.log"; }
[ -x src/bluetoothd ] || die "没有生成 src/bluetoothd"

# ---------- 5. 安装 ----------
say "安装 daemon 到 $TARGET（不动发行版包）"
sudo install -d -m 755 /usr/local/libexec/bluetooth
sudo install -m 755 src/bluetoothd "$TARGET"
say "写入 systemd drop-in"
sudo mkdir -p "$(dirname "$DROPIN")"
printf '[Service]\nExecStart=\nExecStart=%s\n' "$TARGET" | sudo tee "$DROPIN" >/dev/null

# ---------- 6. 重启 ----------
say "重启蓝牙服务"
sudo systemctl daemon-reload || die "daemon-reload 失败"
sudo systemctl restart bluetooth || die "重启 bluetooth 失败"
sleep 3

# ---------- 7. 验收 ----------
echo
say "验收"
NEW=$(running_bluez_version || true)
NEW_EXE=$(running_exe || true)
echo "    运行版本: ${NEW:-未知}"
echo "    进程路径: ${NEW_EXE:-未知}"
if [ -n "$NEW" ] && ver_ge "$NEW" "$NEED"; then
  echo "    ✔ 已达到 ≥ $NEED"
else
  die "版本仍是 $NEW，未生效"
fi

echo
say "下一步"
hint "让遥控器重新连一次（按一下遥控器按键），然后跑 bash scripts/check-env.sh 确认设备出现"
hint "如果日志里出现 read_pnpid_cb() 读 PNP_ID 失败，需要删除配对后重新配对（见 docs/troubleshooting.md）"
echo
echo "回退到发行版 BlueZ："
echo "    sudo rm $DROPIN && sudo systemctl daemon-reload && sudo systemctl restart bluetooth"
