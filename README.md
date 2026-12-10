# ReturnToLC Edge v0.2 — 实验版

仿 Andarium 的单根贴边胶囊，只用于返回 LiveContainer。
默认右侧，9×58 pt，距边缘 3 pt，透明触摸区域 28×70 pt。拖动可换边、调整高度，位置保存到当前容器 App 的 UserDefaults（不保证跨 App 同步）。闲置 3 秒后淡到 60%。iOS 26 SDK 编译时支持系统 UIGlassEffect，旧 SDK 则为普通磨砂；宿主兼容性可能影响玻璃效果。外观为独立实现，未复制 Andarium 的 Swift 源码。

## Windows 编译（GitHub Actions）
1. 新建空 GitHub 仓库（可设 Private）。将本目录内所有文件上传至仓库根目录，务必包含 `.github/workflows/build.yml`。推荐使用 GitHub Desktop 将整个目录添加到 GitHub 仓库，避免漏掉隐藏目录。
2. 仓库 Actions → Build ReturnToLC → Run workflow（如已自动触发 push 构建，可直接打开该次运行）。
3. 成功后在 Artifacts 下载 ReturnToLC-dylib.zip，解压取得 ReturnToLC.dylib。

Mac 可直接执行 `bash build.sh`，需安装带 iOS SDK 的 Xcode。不需要 Theos。

## 安装测试
在 LiveContainer 模块页面创建 ReturnToLC 文件夹，导入 dylib，并给一个非关键测试 App 选择该模块文件夹。确认 TweakLoader 可用、关闭不加载/不注入 TweakLoader 的选项，退出并重新启动 App。单击胶囊返回，拖动不会触发返回。成功后才考虑移至全局模块目录。不要同时加载旧版，不开启 Load Tweaks to LiveContainer Itself。若闪退或挡住交互，关闭模块并重新启动，不需要重装 App 或删除数据。

返回使用 LiveContainer 官方公开的 `livecontainer://livecontainer-launch?bundle-name=ui`。普通单 App 模式优先；多任务、不同窗口层级及不同 LC 实例尚未验证。仅胶囊附近的透明命中区接收触摸，窗口不主动抢占 key window；不访问网络、不读取其他 App 文件、不申请额外权限。返回可能触发宿主重启或终止当前 App，未保存的操作请先保存。

参考： https://github.com/imxieyi/Kernarium/blob/main/Andarium/Andarium/Shared/SideKeys.swift

状态：源码及构建流程已准备；尚未经过 Apple SDK 编译或 iOS 实机测试。
