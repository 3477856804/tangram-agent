#!/usr/bin/env bash
# 用户级 GTK3 开发库安装（无需 root）
# 用途：为 Flutter Linux 桌面构建提供 gtk+-3.0 pkg-config 模块
# 原理：apt download 下载 *.deb → dpkg -x 解压到用户目录 → 修复 .so 符号链接 → 用 PKG_CONFIG_SYSROOT_DIR 指向
# 用法：source ./scripts/setup_gtk3_sysroot.sh   （或 bash 执行后按提示 export 环境变量）

set -euo pipefail

BASE="${HOME}/.local/gtk3-sysroot"
DEBS="${HOME}/.local/gtk3-debs"
mkdir -p "$BASE" "$DEBS"

# 1) 解压所有已下载的 .deb（重复执行安全：覆盖解压）
count=0
for deb in "$DEBS"/*.deb; do
    [ -f "$deb" ] || continue
    dpkg -x "$deb" "$BASE" >/dev/null 2>&1 || echo "warn: 解压失败 $deb"
    count=$((count+1))
done
echo "[1/3] 解压 $count 个 deb 到 $BASE"

# 2) 修复 .so 符号链接：dev 包只带指向 .so.N 的相对链接，真实库(.so.N)在运行时包/系统里。
#    将每个破损链接替换为从系统复制的真实库文件，使 sysroot 自包含可链接。
python3 - "$BASE" <<'PY'
import os, shutil, sys
base = sys.argv[1]
sysdirs = ['/usr/lib/x86_64-linux-gnu','/lib/x86_64-linux-gnu','/usr/lib','/lib']
links = []
for root, dirs, files in os.walk(os.path.join(base,'usr','lib')):
    for f in files:
        p = os.path.join(root,f)
        if os.path.islink(p) and '.so' in f:
            links.append(p)
fixed = broken_left = 0
for link in links:
    if os.path.exists(os.path.realpath(link)):  # 目标可达，跳过
        continue
    target = os.readlink(link)
    cand = os.path.basename(target)
    src = None
    for d in sysdirs:
        c = os.path.join(d, cand)
        if os.path.exists(c):
            src = os.path.realpath(c)
            break
    if src:
        os.remove(link)
        shutil.copy2(src, link)
        fixed += 1
    else:
        broken_left += 1
print(f"[2/3] 修复 {fixed} 个符号链接，仍缺 {broken_left} 个")
PY

# 3) 验证 pkg-config
export PKG_CONFIG_SYSROOT_DIR="$BASE"
export PKG_CONFIG_PATH="$BASE/usr/lib/x86_64-linux-gnu/pkgconfig:$BASE/usr/lib/pkgconfig:$BASE/usr/share/pkgconfig"
echo "[3/3] pkg-config 验证:"
if pkg-config --exists gtk+-3.0; then
    echo "  gtk+-3.0 $(pkg-config --modversion gtk+-3.0) OK"
    echo "  cflags: $(pkg-config --cflags gtk+-3.0 | head -c 200)"
    echo "  libs:   $(pkg-config --libs gtk+-3.0 | head -c 200)"
    echo "STATUS=READY"
else
    echo "STATUS=INCOMPLETE (gtk+-3.0 仍未找到，检查缺失包)"
    pkg-config --exists gtk+-3.0 || true
fi

cat <<'EOF'

=== 在 Flutter 构建时启用（每个新 shell 执行一次，或写入 ~/.bashrc）===
export PKG_CONFIG_SYSROOT_DIR="$HOME/.local/gtk3-sysroot"
export PKG_CONFIG_PATH="$PKG_CONFIG_SYSROOT_DIR/usr/lib/x86_64-linux-gnu/pkgconfig:$PKG_CONFIG_SYSROOT_DIR/usr/share/pkgconfig"
export LD_LIBRARY_PATH="$PKG_CONFIG_SYSROOT_DIR/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"
EOF
