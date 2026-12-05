#!/usr/bin/env bash
# 安装/升级 VoCoType-linux 并下载识别模型。
# 版本门控：已装且不比官方新 → 直接跳过，可以反复执行。
#
#   GH_MIRROR=https://gh-proxy.com/    # 默认值；直连 GitHub 快的话设为空
#   VOCOTYPE_FLAVOR=fcitx5|ibus        # 默认自动判断

set -uo pipefail

REPO="LeonardNJU/VocoType-linux"
MIRROR="${GH_MIRROR-https://gh-proxy.com/}"
WORK="${WORKDIR:-$HOME/.cache/bt-voice-key}"

say()  { echo "==> $*"; }
die()  { echo "错误: $*" >&2; exit 1; }
hint() { echo "    → $*"; }

ver_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }

# ---------- 1. 判断输入法框架 ----------
say "检测输入法框架"
if [ -n "${VOCOTYPE_FLAVOR:-}" ]; then
  FLAVOR="$VOCOTYPE_FLAVOR"
elif command -v fcitx5 >/dev/null || pgrep -x fcitx5 >/dev/null; then
  FLAVOR=fcitx5
elif command -v ibus >/dev/null || pgrep -x ibus-daemon >/dev/null; then
  FLAVOR=ibus
else
  die "既没有 fcitx5 也没有 ibus。VoCoType 需要其中一个作为宿主输入法。
     → 先装 fcitx5（sudo apt install fcitx5 fcitx5-chinese-addons），或显式指定 VOCOTYPE_FLAVOR"
fi
echo "    选择: $FLAVOR"

# ---------- 2. 查官方最新版本 ----------
say "查询 VoCoType 最新发行版"
REL_JSON=$(curl -fsSL -m 20 "https://api.github.com/repos/$REPO/releases/latest") \
  || die "访问 GitHub API 失败（网络问题？可设置 GH_MIRROR）"

TMP_JSON=$(mktemp)
printf '%s' "$REL_JSON" >"$TMP_JSON"
read -r TAG DEB_NAME SUMS_NAME <<<"$(/usr/bin/python3 -c '
import json, re, sys
flavor = sys.argv[2]
data = json.load(open(sys.argv[1], encoding="utf-8"))
tag = data["tag_name"]
deb = sums = ""
for a in data["assets"]:
    n = a["name"]
    if re.match(r"vocotype-linux-" + flavor + r"_.*_amd64\.deb$", n):
        deb = n
    if n == "SHA256SUMS":
        sums = n
print(tag, deb, sums)
' "$TMP_JSON" "$FLAVOR")"
rm -f "$TMP_JSON"
[ -n "${DEB_NAME:-}" ] || die "在 $TAG 里找不到 $FLAVOR 的 amd64 deb 资产"
echo "    最新版本: $TAG"
echo "    安装包:   $DEB_NAME"

# ---------- 3. 版本门控 ----------
INSTALLED=$(dpkg-query -W -f='${Version}' "vocotype-linux-$FLAVOR" 2>/dev/null || true)
NEW_VER=$(printf '%s' "$TAG" | sed 's/^v//')
if [ -n "$INSTALLED" ]; then
  echo "    已安装:   $INSTALLED"
  if ver_ge "${INSTALLED%%-*}" "$NEW_VER"; then
    say "已是最新或更新，跳过安装"
    SKIP_INSTALL=1
  fi
fi

# ---------- 4. 下载并校验 ----------
if [ -z "${SKIP_INSTALL:-}" ]; then
  mkdir -p "$WORK"
  BASE="https://github.com/$REPO/releases/download/$TAG"
  say "下载（出口: ${MIRROR:-直连}）"
  curl -fL --retry 3 -m 900 -o "$WORK/$DEB_NAME" "$MIRROR$BASE/$DEB_NAME" \
    || die "下载失败：$DEB_NAME"
  curl -fsL -m 120 -o "$WORK/$SUMS_NAME" "$MIRROR$BASE/$SUMS_NAME" \
    || die "下载失败：$SUMS_NAME"

  say "校验 SHA256"
  ( cd "$WORK" && grep " $DEB_NAME\$" "$SUMS_NAME" | sha256sum -c - ) \
    || die "校验失败，安装包可能不完整或已被篡改"

  say "安装 $DEB_NAME（需要 sudo 密码）"
  sudo apt install -y "$WORK/$DEB_NAME" || die "apt 安装失败"
fi

# ---------- 5. 模型 ----------
MM=/usr/libexec/vocotype-model-manager
if [ -x "$MM" ]; then
  MISSING=$("$MM" --check 2>/dev/null | /usr/bin/python3 -c 'import sys,json;print(json.load(sys.stdin).get("missing","?"))' 2>/dev/null)
  say "识别模型: 缺 $MISSING 个文件"
  if [ "${MISSING:-1}" != "0" ]; then
    say "下载模型（modelscope 国内源，约 1.4 GB，视网速需要几分钟到十几分钟）"
    "$MM" --download --all >/tmp/vocotype-models.log 2>&1 || {
      tail -5 /tmp/vocotype-models.log >&2; die "模型下载失败，日志: /tmp/vocotype-models.log"; }
    MISSING=$("$MM" --check 2>/dev/null | /usr/bin/python3 -c 'import sys,json;print(json.load(sys.stdin).get("missing","?"))')
    [ "$MISSING" = "0" ] || die "模型仍缺 $MISSING 个文件，重跑本脚本可续传"
    say "模型齐全"
  fi
else
  die "找不到 $MM —— 安装似乎没完成"
fi

# ---------- 6. 启动后端 ----------
say "启动识别后端"
systemctl --user enable --now "vocotype-$FLAVOR-backend" 2>/dev/null || {
  hint "用户级 systemd 启动失败，请手动执行: systemctl --user enable --now vocotype-$FLAVOR-backend"
}
if [ "$FLAVOR" = fcitx5 ]; then
  say "重启 fcitx5 以加载 VoCoType 模块"
  fcitx5 -r -d >/dev/null 2>&1 || hint "请手动执行 fcitx5 -r -d"
fi

# ---------- 7. 验收 ----------
echo
say "验收"
sleep 2
systemctl --user is-active "vocotype-$FLAVOR-backend" && echo "    后端: 运行中"
grep -qs vocotype /proc/$(pgrep -x fcitx5 2>/dev/null || echo 0)/maps 2>/dev/null && echo "    fcitx5 模块: 已加载"
CONF="$HOME/.config/fcitx5/conf/vocotype.conf"
[ -f "$CONF" ] && echo "    按住说话键: $(awk -F= '/^PTTKey=/{print $2}' "$CONF")"
echo
echo "下一步：用物理键盘按住上面的键说一句话，确认能出字；"
echo "        然后装 bt-voice-key（./install.sh）把遥控器语音键接到同一个键上。"
