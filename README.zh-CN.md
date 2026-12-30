<p align="center"><img src="Resources/AppIcon.svg" width="128" alt=""></p>

# Wallpaper Manager

[English](README.md) | **简体中文**

一个 macOS 菜单栏小工具，配合**系统设置 › 墙纸**里的自动轮换使用。它能找出每块屏幕当前显示的是哪张图片，让你可以：

- **Move to Trash（移到废纸篓）**：删掉不喜欢的图片（只删这块屏幕上的这个文件，其他都不变）
- **Show in Finder（在访达中显示）**：直接定位到文件，方便旋转、编辑、重命名或移动
- **Next Picture（下一张）**：不用等计时，马上换图
- **Put Back（放回原处）**：撤销上一次“移到废纸篓”

App 本身不需要任何设置，照常在系统设置里选择文件夹和更换间隔即可。如果有多台显示器、各自轮换不同的文件夹，每块屏幕在菜单里都有自己的一栏：

![示意图：两块屏幕显示不同的墙纸，菜单里每块屏幕各有一栏，包含预览图、Move to Trash、Show in Finder 和更换间隔](docs/images/menu.png)

*此图为示意图，实际菜单的外观跟随你的 macOS 设置。App 界面目前只有英文，下面是对照：*

| 菜单项 | 含义 |
| --- | --- |
| Move to Trash | 把这块屏幕当前的图片移到废纸篓 |
| Show in Finder | 在访达中显示这个文件 |
| macOS changes it every 10 minutes | macOS 每 10 分钟更换一次 |
| Next Picture on All Screens | 所有屏幕换下一张 |
| Put Back “bridge.jpg” | 把 bridge.jpg 从废纸篓放回原处 |
| Open at Login | 登录时自动打开 |
| Quit Wallpaper Manager | 退出 |

点按菜单栏图标（左键或右键均可）打开菜单。点按预览图可以打开图片，把鼠标停在预览图上可以查看完整路径。

## 工作原理与限制

macOS 没有提供官方方法让 app 查询当前轮换到了哪张图片，所以本 app 依赖两个未公开的细节，都是在 macOS 26 上观察到的：

- **文件夹：** 系统设置把每台显示器的墙纸设置存放在
  `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`。App 从中读取每台显示器的文件夹和更换间隔。
- **当前图片：** macOS 的墙纸进程会一直打开着屏幕上的那张图片。App 会检查该进程打开了各屏幕文件夹里的哪个文件：平时每秒一次，菜单打开时或图片刚更换后每秒四次（每次检查约占用 10 毫秒 CPU；显示器睡眠时暂停检查）。图片一开始切换，macOS 就会打开新文件，所以菜单大约一秒内就能跟上。使用 Next 或 Move to Trash 之后，macOS 还需要大约一秒来载入新图片。每个文件只会对应到当前文件夹包含它的那块屏幕，所以菜单里不会出现两块屏幕显示同一个文件的情况。

![Move to Trash 会删除文件，但画面要等这块屏幕下次自动更换时才变；Next Picture on All Screens 会让所有屏幕立刻换图](docs/images/actions.zh-CN.png)

**Next Picture 会同时更换所有屏幕。** 它的做法是重启 macOS 的墙纸进程（`killall WallpaperAgent`），让每块屏幕从各自的文件夹里重新选一张图，系统设置里的选项全部保留。屏幕可能会短暂闪一下。macOS 没有办法只更换一块屏幕而不重置它的轮换设置。

**Move to Trash 只删除文件。** 其他屏幕不受影响，每块屏幕的计时也照常进行。被删除的图片会留在屏幕上，直到 macOS 下一次按计划更换这块屏幕（如果设置为每分钟更换，就是一分钟之内）。想马上换掉它，请用 **Next Picture on All Screens**；如上所述，这会让所有屏幕都换图。

在 macOS 26 上的测试结果：通过官方 API 更改某块屏幕的文件夹，会把它的更换间隔重置为 30 分钟；而直接修改 Index.plist，要等墙纸进程重启后才生效（重启又会更换所有屏幕）。所以没有办法只让一块屏幕提前换图，而不影响其他屏幕或它自己的设置。

由于这些细节没有官方文档，将来的 macOS 更新可能会改变它们。

## 故障排查

如果某块屏幕显示的图片不对，或者长时间停在“Finding the current picture…”（正在查找当前图片），请运行：

```bash
rm -f /tmp/wm-status.txt; open -n -W --stdout /tmp/wm-status.txt --stderr /tmp/wm-status.txt -a "/Applications/Wallpaper Manager.app" --args --status; sleep 1; cat /tmp/wm-status.txt
```

它会列出每台显示器的文件夹、app 能否读取该文件夹、app 检测到的图片、找到的墙纸设置条目，以及 macOS 当前打开的图片文件。反馈问题时请附上这些输出。

请像上面这样用 `open` 运行：如果直接运行可执行文件，macOS 用的是终端的权限，而不是 app 的权限，权限问题就看不出来。

如果菜单显示“macOS isn’t letting this app read the folder”（macOS 不允许此 app 读取该文件夹），请选择 **Allow Access in System Settings…**，打开 Wallpaper Manager 的访问权限。如果那里没有它，或者已经打开，授权可能属于之前构建的版本。在允许之前，菜单仍会显示当前图片的文件名，但没有预览，也不能移到废纸篓。文件夹在外置硬盘上时，请先退出 app，运行下面的命令，再重新打开 app 并点“允许”（网络硬盘请改用 `SystemPolicyNetworkVolumes`）：

```bash
tccutil reset SystemPolicyRemovableVolumes io.github.d-jiao.WallpaperManager
```

## 系统要求

- macOS 13 Ventura 或更高版本（在 macOS 26 上测试过）
- Xcode，或者只装 Xcode 命令行工具（`xcode-select --install`）

## 安装

```bash
git clone https://github.com/d-jiao/mac-wallpaper-manager.git
cd mac-wallpaper-manager
make install
```

这会构建 app，把它复制到 `/Applications/Wallpaper Manager.app` 并启动。之后在菜单里选择 **Open at Login**，它就会随 Mac 自动启动。以后拉取更新后，再运行一次 `make install` 即可升级。

## 说明

- **用的就是 macOS 的普通废纸篓。** 在清空之前，删掉的图片可以用菜单里的 **Put Back** 恢复，也可以在访达的废纸篓里找回。
- **权限：** 如果墙纸文件夹在桌面、文稿、下载、iCloud 云盘或外置硬盘上，macOS 会询问一次是否允许 Wallpaper Manager 访问。因为 app 是在本机签名的（没有使用 Apple Developer ID），重新构建后 macOS 可能会再问一次。
- 内置墙纸、“照片”相簿和航拍墙纸没有可以操作的文件，所以这些屏幕只会显示“Not shuffling a folder”（没有在轮换文件夹）。

## 卸载

先关闭 **Open at Login**，然后运行：

```bash
make uninstall
```

## 开发

```bash
make test   # 单元测试：读取墙纸设置、查找当前图片
make run    # 构建并运行，不安装
```

项目结构：

```
Sources/WallpaperCore/      读取 Index.plist，判断当前图片（纯 Swift，有单元测试）
Sources/WallpaperManager/   菜单栏 app：菜单、轮询、废纸篓和访达操作
Tests/WallpaperCoreTests/   单元测试
Resources/Info.plist        App 包的元数据
scripts/build-app.sh        构建 .app 包
docs/images/render.js       绘制 README 插图（Node 和 Playwright）
```

每次推送到 `main` 时，GitHub Actions 会在 macOS 上构建 app 并运行测试。

修改本文件时，请同步更新 [README.md](README.md)。
