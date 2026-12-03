#!/bin/bash
#
# diy-dae.sh —— dae 专用 DIY 脚本（part 2）
# 执行时机：load custom configuration 阶段，当前目录 = openwrt 源码根
#
# 输入（由 workflow 的 "Resolve dae version and checksum" 步骤注入）：
#   DAE_VERSION  例如 2026.11.28（kenzok8 dae-src 的日期版本号）
#   DAE_SHA256   dae-src-<ver>-<short>.tar.gz 的 sha256，必须与版本严格对应
# 两者刻意不给默认值：写死默认值等于偷偷固定版本，升级时会以为改了其实没改。
#
# 源码来源：kenzok8/small 的 dae 包（本仓库 package/dae），不再是 ImmortalWrt
# 官方 packages feed 里的 dae。package/dae 与 package/luci-app-daede 已随本仓库
# 提供，workflow 会在编译前把它们拷进 openwrt/package/。这样：
#   - 用 kenzok8 的 Makefile / patches / init / example.dae，构建行为与上游一致；
#   - 不依赖 CI 现场 git clone kenzok8/small，避免上游仓库变动导致构建漂移。
#
# 这个脚本做四件事：
#   1) 沿用 diy-part2.sh 的常规定制（默认 IP 改成 192.168.2.1 等）
#   2) 校验本地 kenzok8 dae 包存在，并把 tarball 的版本/hash 写进其 Makefile
#   3) 打开 dae 必需的 eBPF/BTF 内核选项
#   4) 选中 dae + luci-app-daede（dae 后端），移除官方 luci-app-dae / dae-geoip / dae-geosite
#
# 关于后端：luci-app-daede 默认 active_backend='daed'。本仓库已在
# package/luci-app-daede/root/etc/config/daede 里改为 'dae'，首次刷机即为 dae 后端。
# daed 本体不编进固件（不需要 Web 配置订阅那套）。
#
# 为什么必须自己开 BTF：
#   dae 用 eBPF + CO-RE，运行时必须有 /sys/kernel/btf/vmlinux。
#   ImmortalWrt 的 config/Config-kernel.in 里 KERNEL_DEBUG_INFO_BTF 的默认值是
#   「filogic 等目标 && BUILDBOT = y」，而 GitHub Actions 里 BUILDBOT=n，
#   静默走默认 = 关。不显式打开，编出来的固件能启动、dae 能装，
#   但 eBPF 加载会失败，而且日志里看不出是内核少东西。
#
#   另外 KERNEL_DEBUG_INFO_REDUCED 在非 BUILDBOT 时默认 y，
#  而 BTF 依赖 !KERNEL_DEBUG_INFO_REDUCED —— 所以这一项也必须显式关掉。
#
#   kenzok8 的 dae Makefile 依赖里直接写了 @KERNEL_XDP_SOCKETS，
#  所以这一项也必须显式=y（否则 PACKAGE_dae 不可见，=y 会被 defconfig 静默丢弃）。
#
set -e

DAE_VER="${DAE_VERSION:-}"
DAE_HASH="${DAE_SHA256:-}"
# 本地 kenzok8 包（workflow 已拷进 openwrt/package/）
DAE_MK="package/dae/Makefile"
DAEDE_MK="package/luci-app-daede/Makefile"
WS="${GITHUB_WORKSPACE:-$(pwd)}"

if [ -z "${DAE_VER}" ] || [ "${DAE_VER}" = "latest" ]; then
    echo "::error::DAE_VERSION 未解析（当前值 '${DAE_VER}'）。应由 workflow 的 Resolve dae version 步骤注入；本地手动执行请显式传入 DAE_VERSION=<日期版本> DAE_SHA256=<64 位 sha256>"
    exit 1
fi
if [ "${#DAE_HASH}" -ne 64 ]; then
    echo "::error::DAE_SHA256 不是合法的 sha256（长度 ${#DAE_HASH}），拒绝在不校验的情况下打包"
    exit 1
fi

echo "=== [diy-dae] kenzok8 dae 版本: ${DAE_VER} ==="
echo "=== [diy-dae] 源码 sha256: ${DAE_HASH} ==="

# ---------------------------------------------------------------- 1) 常规定制
if [ -f "${WS}/diy-part2.sh" ]; then
    echo "--- 执行 diy-part2.sh ---"
    bash "${WS}/diy-part2.sh"
else
    echo "::warning::未找到 ${WS}/diy-part2.sh，跳过常规定制"
fi

# ---------------------------------------------------------------- 2) dae 版本/hash
for f in "${DAE_MK}" "${DAEDE_MK}"; do
    [ -f "$f" ] || { echo "::error::找不到 $f（workflow 应先把 package/dae 与 package/luci-app-daede 拷进 openwrt/package/）"; exit 1; }
done

# kenzok8 上游 dae Makefile 的 DEPENDS 里没有 $(BPF_DEPENDS)。ImmortalWrt master
# 靠它 select NEED_BPF_TOOLCHAIN，缺了它 include/bpf.mk 会把 CLANG 指向
# /invalid/clang，bpf-headers 在 non-BUILDBOT 构建里必挂。本地包已补，这里防回归。
if ! grep -q 'BPF_DEPENDS' "${DAE_MK}"; then
    echo "::error::${DAE_MK} 缺少 \$(BPF_DEPENDS)，会导致 CLANG=/invalid/clang；请恢复本地补丁"
    exit 1
fi

OLD_VER="$(sed -n 's/^PKG_VERSION:=//p' "${DAE_MK}")"
echo "--- kenzok8 dae Makefile: ${OLD_VER:-未知} -> ${DAE_VER} ---"

# kenzok8 的 dae-src 文件名带 12 位短 hash（取自完整 sha256 前 12 位），
# 版本号与完整 hash 必须成对改写，否则 make download 会校验失败。
SHORT="${DAE_HASH:0:12}"
sed -i -E \
    -e "s|^PKG_VERSION:=.*|PKG_VERSION:=${DAE_VER}|" \
    -e "s|^PKG_HASH:=.*|PKG_HASH:=${DAE_HASH}|" \
    -e "s|^PKG_SOURCE:=.*|PKG_SOURCE:=dae-src-${DAE_VER}-${SHORT}.tar.gz|" \
    "${DAE_MK}"

# 校验改写结果
if ! grep -qx "PKG_VERSION:=${DAE_VER}" "${DAE_MK}" \
   || ! grep -qx "PKG_HASH:=${DAE_HASH}" "${DAE_MK}" \
   || ! grep -qx "PKG_SOURCE:=dae-src-${DAE_VER}-${SHORT}.tar.gz" "${DAE_MK}"; then
    echo "::error::dae 版本/hash/源码名改写失败，请检查 package/dae/Makefile 格式"
    echo "--- 当前 Makefile 头部 ---"
    sed -n '1,20p' "${DAE_MK}"
    exit 1
fi
sed -n '/^PKG_VERSION:=/p;/^PKG_HASH:=/p;/^PKG_SOURCE:=/p' "${DAE_MK}"

# ------------------------------------------------- 3) 内核 BTF + 包选择注入
cat >> .config <<EOF

# ===== 以下由 diy-dae.sh 注入（kenzok8 dae ${DAE_VER} 需要 eBPF CO-RE / BTF）=====
CONFIG_KERNEL_DEBUG_INFO=y
# CONFIG_KERNEL_DEBUG_INFO_REDUCED is not set
CONFIG_KERNEL_DEBUG_INFO_BTF=y
CONFIG_KERNEL_BPF_EVENTS=y
CONFIG_DWARVES=y
# kenzok8 dae 的 DEPENDS 直接写了 @KERNEL_XDP_SOCKETS，必须为 y
CONFIG_KERNEL_XDP_SOCKETS=y

# --- dae 本体（kenzok8 包）---
CONFIG_PACKAGE_dae=y
# kenzok8 dae 用 v2ray-geoip / v2ray-geosite 作为 geo 数据（不是 dae-geoip/geosite）
CONFIG_PACKAGE_v2ray-geoip=y
CONFIG_PACKAGE_v2ray-geosite=y
# 其运行期依赖，显式钉住，避免依赖 select 传递被 defconfig 丢掉
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_kmod-sched-core=y
CONFIG_PACKAGE_kmod-sched-bpf=y
CONFIG_PACKAGE_kmod-xdp-sockets-diag=y
CONFIG_PACKAGE_kmod-veth=y

# --- LuCI 面板：kenzok8 的 luci-app-daede，后端选 dae ---
CONFIG_PACKAGE_luci-app-daede=y
# luci-app-daede 自带中文 lmo（无独立 i18n 包）；后端 config 选 dae
CONFIG_PACKAGE_luci-app-daede_dae=y
CONFIG_LUCI_LANG_zh_Hans=y

# --- 显式关掉官方 dae 面板与旧 geo 包，避免被依赖顺带拉入 ---
# CONFIG_PACKAGE_luci-app-dae is not set
# CONFIG_PACKAGE_luci-i18n-dae-zh-cn is not set
# CONFIG_PACKAGE_dae-geoip is not set
# CONFIG_PACKAGE_dae-geosite is not set
# CONFIG_PACKAGE_daed is not set
# ===== 注入结束 =====
EOF

echo "--- .config 末尾注入内容 ---"
tail -n 34 .config
echo "=== [diy-dae] 完成 ==="
