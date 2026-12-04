# CMCC-RAX3000M-NAND

## immortalwrt-dae（kenzok8 dae + Luci 面板的固件）

`.github/workflows/immortalwrt-dae.yml`：在 ImmortalWrt master 上编译 RAX3000M(NAND) 固件，
代理部分**只装 kenzok8 的 dae**，配 **kenzok8 的 `luci-app-daede` 面板（dae 后端）**，
不含 passwall / passwall2，也不含 daed。

- 触发：Actions → **immortalwrt-dae Builder** → Run workflow
  - `dae_version` 留空或填 `latest`：自动取 `kenzok8/openwrt-daede` 的 `dae-src` **最新**
    源码包（按文件名日期排序）
  - `dae_version` 填 `2026.11.28` 之类：钉死该日期版本，便于复现同一份固件
- 配置基线：`config/dae.config`（改 `env.CONFIG_FILE` 可换成其它 config）
- DIY 脚本：
  - `diy-dae-part1.sh` —— feeds 不做任何定制，不引入 passwall（原 `diy-part1.sh` 会在
    feeds 更新前 `git clone` 三个 Openwrt-Passwall 仓库）
  - `diy-dae.sh` —— 校验本地 kenzok8 包 + 写入源码版本/hash + 打开内核 BTF，
    选中 dae / v2ray-geoip / v2ray-geosite 与 **`luci-app-daede`（dae 后端）**

### dae 源码来自哪里：kenzok8，不是 ImmortalWrt 官方

**当前配方用的 dae 是 kenzok8 维护的分支，不是 ImmortalWrt 主仓库 `packages/net/dae`。**
两者差异很大，不能混用：

| 项目 | ImmortalWrt 官方 dae | kenzok8 dae（本配方） |
|---|---|---|
| 源码 | `daeuniverse/dae` release 的 `dae-full-src.zip` | `kenzok8/openwrt-daede` 的 `dae-src-<日期>-<hash>.tar.gz` |
| 版本 | 语义版（2.0.0 / 2.1.1） | 日期版（如 `2026.11.28`） |
| Makefile | feeds `packages/net/dae` | 本仓库 `package/dae/Makefile` |
| patches | 无 | 带 kenzok8 的功能补丁（如 `response_ttl`） |
| geo 数据 | `dae-geoip` / `dae-geosite` | `v2ray-geoip` / `v2ray-geosite` |
| LuCI 面板 | `luci-app-dae` | `luci-app-daede`（dae/daed 双后端，本配方选 dae） |

`package/dae` 与 `package/luci-app-daede` 是从 kenzok8/small 原样纳入本仓库的（含
Makefile、patches、files/init、面板脚本与中文语言）。**随仓库提供**而不是 CI 现场
`git clone kenzok8/small`，这样上游仓库变动/网络抖动不会让构建悄悄漂移；要升级
k8 的包定义，手动同步这两个目录即可。

> `luci-app-daede` 的 Makefile 里引用了 `$(CURDIR)/../dae/files/dae.config`，
> 所以 dae 与 luci-app-daede 必须同级放在 `package/` 下，不能只放其中一个。

### 和 passwall 版的配置差异

`config/dae.config` 由 `config/passwall2.config` 派生，关掉了 passwall 及其专属组件
（sing-box / chinadns-ng / dns2socks / microsocks / ipt2socks / tcping / geoview），
并加上 kenzok8 dae 所需的包。目标设备（`mediatek/filogic` + `DEVICE_cmcc_rax3000m`）、
内核选项、LuCI 组件、ddns-go、wireguard 等保持原样。

workflow 在 `make defconfig` 后有**反向校验**：`luci-app-passwall*` 以及官方
`luci-app-dae` / `dae-geoip` / `dae-geosite` / `daed` 若被依赖顺带拉进来，直接
`::error::` 失败，避免「以为换干净了、其实混进了旧包」。

### 版本与校验值是自动的

kenzok8 的 dae 源码包是 `PKG_VERSION` + `PKG_HASH` **成对**使用的，只改版本号会在
`make download` 阶段校验失败。workflow 第一步「Resolve dae version and checksum
(kenzok8)」会：

1. 调 `api.github.com/repos/kenzok8/openwrt-daede/releases/tags/dae-src` 拿全部源码包 asset；
2. 从 asset 名解析日期版本（或按用户钉死的版本匹配），从 asset 的
   `digest: sha256:<64位>` 字段取完整校验值；
3. 把 `DAE_VERSION` / `DAE_SHA256` 写进 `$GITHUB_ENV`，`diy-dae.sh` 套用到
   `package/dae/Makefile` 的 `PKG_VERSION` / `PKG_HASH` / `PKG_SOURCE`（源码名里的
   12 位短 hash 取完整 hash 的前 12 位，与 kenzok8 命名规则一致）。

即升级不需要改任何文件，跑一次就是 kenzok8 最新版；想锁定只填日期版本，校验值仍自动取。
`diy-dae.sh` 不给版本/校验值留默认值——留默认值等于偷偷钉死版本，升级时会以为改了其实没改。

启用 dae 的关键是**内核必须带 BTF**（dae 用 eBPF CO-RE，运行时读 `/sys/kernel/btf/vmlinux`）。
ImmortalWrt 的 `KERNEL_DEBUG_INFO_BTF` 只在 `BUILDBOT=y` 时对 filogic 默认开启，
GitHub Actions 里 `BUILDBOT=n`，所以 `diy-dae.sh` 显式写入：

```
CONFIG_KERNEL_DEBUG_INFO=y
# CONFIG_KERNEL_DEBUG_INFO_REDUCED is not set   ← BTF 依赖它必须为 n
CONFIG_KERNEL_DEBUG_INFO_BTF=y
CONFIG_KERNEL_BPF_EVENTS=y
CONFIG_DWARVES=y
CONFIG_KERNEL_XDP_SOCKETS=y                     ← 见下节，缺了 dae 会整块消失
CONFIG_PACKAGE_dae=y                            ← kenzok8 包
CONFIG_PACKAGE_v2ray-geoip=y                    ← kenzok8 用的 geo 数据
CONFIG_PACKAGE_v2ray-geosite=y
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_kmod-sched-core=y
CONFIG_PACKAGE_kmod-sched-bpf=y
CONFIG_PACKAGE_kmod-xdp-sockets-diag=y
CONFIG_PACKAGE_kmod-veth=y
CONFIG_PACKAGE_luci-app-daede=y                 ← 面板
CONFIG_PACKAGE_luci-app-daede_dae=y             ← 后端选 dae（默认 daed，必须显式改）
CONFIG_LUCI_LANG_zh_Hans=y
```

另有一个更容易踩的坑：kenzok8 上游 `dae/Makefile` 的 `DEPENDS` 里**漏了
`$(BPF_DEPENDS)`**。ImmortalWrt master 的 `include/bpf.mk` 靠这一项 select
`NEED_BPF_TOOLCHAIN`，缺了它 `USE_LLVM_BUILD` 在非 BUILDBOT 构建里不会默认打开，
`CLANG` 会退回 `/invalid/clang`，`bpf-headers` 直接报
`LLVM/clang version too old. Minimum required: 12, found: .`。本仓库已在
`package/dae/Makefile` 里补上 `$(BPF_DEPENDS)`，`diy-dae.sh` 和 workflow 的
`make defconfig` 校验也会分别检查 `CONFIG_NEED_BPF_TOOLCHAIN=y` 和任意
`CONFIG_USE_LLVM_*=y`，防止以后同步上游时把这个补丁丢掉。

workflow 在 `make defconfig` 之后逐项核对以上符号，缺一项就以 `::error::` 失败；
编译后从 `bin/targets/*/*/*.manifest` 确认 `dae`、`luci-app-daede` 真的进了镜像——
**包编出来不等于装进固件**。

### LuCI 面板（服务 → dae）

面板是 kenzok8 的 `luci-app-daede`，支持 dae / daed 双后端；本配方**只用 dae 后端**：

- 编译期：`CONFIG_PACKAGE_luci-app-daede_dae=y` 选中 dae 后端依赖；
- 运行期：`/etc/config/daede` 里 `option active_backend 'dae'`（本仓库已把默认值从
  `daed` 改成 `dae`），首次刷机即为 dae 面板。

面板的 Makefile 还会无条件安装 `/usr/share/luci-app-daede/defaults/daed` 模板（给
"恢复默认" 功能用），所以仓库里保留了 `package/daed/files/daed.config` 这一个模板文件。
它**没有 Makefile，不会被编译或安装**，固件里仍然只有 dae 后端。

**首次刷机后的一个坑**：`/etc/dae/config.dae` 不是包提供的文件（包里只装 `example.dae`），
而 UCI 默认 `enabled '0'`。正确顺序是先进面板把配置（`lan_interface` 改成 `br-lan`、
按需加订阅和分组）**保存**，再回设置页打开启用。直接启用而不先保存，会因为
`validate -c /etc/dae/config.dae` 找不到文件而启动失败。

### 为什么 `.config` 里写了 `dae=y`，defconfig 之后却没了

这是实际踩过的坑，链子比较长，记下来免得再查一遍：

1. kenzok8 dae 的 `DEPENDS` 里直接写了 `+@KERNEL_XDP_SOCKETS`；
2. `kmod-xdp-sockets-diag` 在 `package/kernel/linux/modules/netsupport.mk` 里写着
   `DEPENDS:=@KERNEL_XDP_SOCKETS`；
3. `scripts/package-metadata.pl` 的 `mconf_depends()` 把每个 `+依赖` 的
   `depends on` **重新发到本包上**；
4. 于是 `PACKAGE_dae` 带上了 `depends on KERNEL_XDP_SOCKETS`；
5. 而 `config/passwall2.config` 里是 `# CONFIG_KERNEL_XDP_SOCKETS is not set`
   （passwall 不需要 BTF，当年这么写没问题）；kconfig 规则是**符号不可见时
   忽略 `.config` 里的用户值**；
6. 结果 `PACKAGE_dae` 整块隐形，`CONFIG_PACKAGE_dae=y` 被 `make defconfig`
   **静默丢弃**，一个报错都不给——但 BTF 那些符号全都正常保留，
   看起来像"只有 dae 有问题"。

开了 BTF 后 `KERNEL_XDP_SOCKETS` 本应自动为 y，只是被 config 里那行显式
`not set` 压住。现在 `config/dae.config` 与 `diy-dae.sh` 都显式写 y。

同症状的排查口诀：**符号在 `tmp/.config-package.in` 里存在、但值不生效 ⇒ 找它的
`depends on` 里有没有哪个 `KERNEL_*` 是 n**。workflow 校验失败时会自动打印符号
定义、`.config` 实际值，以及 `package/dae/` 是否存在。

### 升级 dae 的已知风险

`diy-dae.sh` 只换版本号与校验值，构建配方沿用 `package/dae/Makefile`（kenzok8 维护）。
如果 kenzok8 的 Makefile 结构、patches 或 init 脚本随版本变化，需要同步更新本仓库
`package/dae/` 与 `package/luci-app-daede/`。源码包不带 `vendor/`，依赖新版 Go 基建
联网拉模块（CI 环境已具备）。大版本/大改动时先对照 kenzok8/small 里这两个目录的最新版。
