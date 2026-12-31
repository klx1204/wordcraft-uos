# WordCraft UOS 20 (aarch64) 构建说明

目标宿主：UOS 20（aarch64，glibc 2.28，Wayland / KWin 5.27.2，Mali `libmali`，DDE 系统缩放 1.75）。

`main` 只跟踪上游 `storytold/wordcraft` 并新增：

- `.github/workflows/uos20-deb.yml`：GitHub Actions 构建工作流（`ubuntu-24.04-arm` + `debian:10` 容器）
- `uos20/`：构建脚本、补丁、UOS postinstall

构建时在容器里 clone 上游 tag 再打补丁，不修改 fork 的 `main` 源码。

## 约束（不能破坏）

1. **GPU 走 Mali GL/EGL，不走 llvmpipe/软件渲染**：强制 `Backends::GL`，拒绝 `DeviceType::Cpu`
   以及名字含 `llvmpipe`/`swrast` 的适配器；要求原生 Wayland 会话（`WAYLAND_DISPLAY` 或
   `WAYLAND_SOCKET`），没有则拒绝启动，避免 X11/GLX 回退到 Mesa 软件渲染。X11 显示服务器
   偏好在此构建中也被强制为 Wayland。
2. **wgpu-hal 30.0.1 必须用 `uos20/wgpu-hal-30.0.1.patch`**：libmali 只报 EGL 1.4、没有
   `NATIVE_RENDERABLE` 的 ES2 窗口配置，需要 `eglGetPlatformDisplayEXT` 和 tier 1 配置。
3. **界面缩放跟随 DDE 系统缩放（1.75），不跟 KWin 的 1.0**：
   `crates/ui-egui/src/app.rs` 读取 `gsettings get com.deepin.xsettings scale-factor`（回退
   `dconf read /com/deepin/xsettings/scale-factor`），把 DDE 缩放当作真实屏幕缩放参与
   Interface Size 计算，并按 `DDE 缩放 / winit 上报缩放` 放大根界面缩放，使 egui 最终
   `pixels_per_point = DDE 缩放 × Interface Size`，与 KWin 上报的 1.0 无关。Options 页的
   Auto 百分比也使用该有效缩放。
4. **glibc ≤ 2.28**：在 `debian:10`（glibc 2.28）里构建，CI 用 `objdump -T` 检查
   `wordcraft` / `wordcraft-cli` 的最高 `GLIBC_*` 符号不超过 `GLIBC_2.28`。
5. deb 依赖改为 `libc6 (>= 2.28)`、`libgcc-s1 | libgcc1`；postinstall 换成
   `uos20/wordcraft-postinstall.sh`（刷新缓存并重启 `dde-launcher`，不添加 ArtCraft 官方 apt
   源，官方源要求 glibc 2.35）。

## 补丁

- `uos20/nfpm-uos20.patch`：`packaging/linux/nfpm.yaml` 的 deb 依赖。
- `uos20/wordcraft-uos20.patch`：
  - `apps/wordcraft/src/uos_graphics.rs`（新增）/ `main.rs`：Linux 默认 GL-only、Wayland
    强制、设备 limits 夹到 Mali 支持范围、拒绝软件适配器。
  - `crates/ui-egui/src/app.rs` / `lib.rs` / `options.rs`：读取 DDE 系统缩放并换算根界面缩放。
- `uos20/wgpu-hal-30.0.1.patch`：Mali `libmali` EGL 兼容补丁（解包 `wgpu-hal-30.0.1.crate` 后应用）。
- `uos20/wordcraft-postinstall.sh`：UOS postinst（构建时覆盖 `packaging/linux/postinst.sh`）。

改补丁后请把工作流里的 `UOS_REV` 递增（如 `uos20.1` → `uos20.2`），这样 deb 版本
（`0.22.0+uos20.2`）和 artifact 名都会变化。

## 触发与下载

```sh
gh workflow run uos20-deb.yml -R klx1204/wordcraft-uos -f tag=v0.22.0
gh run list -R klx1204/wordcraft-uos --workflow uos20-deb.yml
gh run watch <run-id> -R klx1204/wordcraft-uos --exit-status --interval 20
gh run download <run-id> -R klx1204/wordcraft-uos \
  -n wordcraft-uos20-v0.22.0-uos20.1 -D out
```

网络不通时加 `HTTPS_PROXY=http://127.0.0.1:7890 HTTP_PROXY=http://127.0.0.1:7890`。

工作流不发布 Release/tag；产物为 `wordcraft-0.22.0+uos20.1-linux-aarch64.deb` 和 `SHA256SUMS`。

## 本机安装与验收

```sh
sudo dpkg -i wordcraft-0.22.0+uos20.1-linux-aarch64.deb
dpkg -l wordcraft | tail -1
WAYLAND_DISPLAY=wayland-0 wordcraft --sample &
pid=$(pgrep -x wordcraft | head -1)
rg -i 'mali|swrast|llvmpipe|libEGL_mesa|libLLVM|libvulkan' /proc/$pid/maps | sort -u
```

期望：

- `/proc/<pid>/maps` 有 `/dev/mali0` 和 `libmali.so...`；没有 `swrast_dri.so`、`llvmpipe`、
  `libEGL_mesa`（默认 GL-only 也不应加载 `libvulkan`/`libLLVM`）。
- 界面按系统缩放 1.75 倍显示（Interface Size = Auto 时），不会跟着 KWin 的 1.0 缩成 1×；
  `gsettings set com.deepin.xsettings scale-factor 1.5` 之类改系统缩放后重启应用应跟随。
- Wayland 会话下启动；无 `WAYLAND_DISPLAY`/`WAYLAND_SOCKET` 时应直接报错退出而不是走 X11。

## 已知风险

CI 只能验证编译、glibc 基线、deb 安装和 `--version`，无法验证 Mali 实际渲染；egui-wgpu 在
Mali GLES 上的纹理/首帧兼容性需要本机实测。若出现花屏/纹理空白，再按现象补 `wgpu-hal` 或
`egui-wgpu`。
