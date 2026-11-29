# Freshly

<img src="docs/assets/icon.png" alt="Freshly 图标" width="128">

Freshly 是一款原生 macOS 本地视觉素材库，用来离线收集、整理和浏览图片、动图与视频。原件保留为普通文件，整理信息保存在本地。没有账号、云同步、遥测或图片编辑功能。

**版本：0.1.0（build 1）** · macOS 14+ · Apple silicon（arm64）· [GNU GPL v3.0](LICENSE)

当前仅提供源码，未发布安装包、Git 标签或 GitHub Release。其他 Mac 用户可按下文自行构建；构建所需的 Xcode 与 Swift 工具链不属于应用运行依赖。

Freshly is a native, offline visual library for macOS. Collect and browse local media while keeping originals as ordinary files. [English documentation](README.en.md)

## 功能

- 真实项目文件夹与收集箱，支持导入文件、拖放和粘贴。
- 自动发现素材库内新保存的文件，下次打开时补充扫描。
- 参考图册、收藏、标签、备注与搜索；图册分组不复制原件。
- 素材墙、大图缩放、透明背景切换及固定在其他窗口上方的参考小窗。
- 应用内回收站与还原，原件也可在 Finder 中找到。

常见图片、SVG、GIF 和视频的实际预览能力取决于 macOS 系统解码器；参考小窗中的动图显示为静态参考图。

## 素材库

首次打开时选择或新建本地文件夹，例如 `~/Pictures/Freshly`。应选择素材库根目录，无需单独选择收集箱。

```text
Freshly/
├── 收集箱/             默认收集位置
├── 示例项目/           一个项目对应一个真实文件夹
└── .library/
    ├── library.sqlite  文件索引、图册、标签、收藏与备注
    ├── trash.json      回收站记录
    └── Trash/          回收站原件
```

在侧栏「项目文件夹」旁点 `+`，或按 `⌘⇧N` 创建项目。项目右键菜单可打开文件夹、复制保存路径或重命名项目。外部导入会复制到当前项目；未选项目时保存到收集箱。来源文件保留，同名文件自动编号。已经在库内的原件直接使用，不重复复制。

其他应用也可以直接把素材保存到项目目录或收集箱。大文件建议先写成 `.partial`，完成后在同一目录改成正式文件名。应用会等待文件稳定后扫描，无需连接生成工具或其他服务。

参考图册是虚拟分组，同一素材可加入多个图册。它与磁盘上的项目文件夹相互独立。项目重命名会同步更新索引及回收站还原位置，并保留整理信息。

## 常用快捷键

| 操作 | 快捷键 |
| --- | --- |
| 预览所选素材／返回 | 空格／Esc |
| 上一张／下一张 | 左／右方向键 |
| 搜索 | `⌘F` |
| 新建项目文件夹 | `⌘⇧N` |
| 收集文件或文件夹 | `⌘O` |
| 粘贴图片或文件 | `⌘V`（文字输入时正常粘贴）／`⌘⇧V` |
| 放大／缩小／适合窗口 | `⌘+`／`⌘−`／`⌘0` |
| 收藏／素材信息／播放暂停 | `F`／`I`／`P` |

完整操作以应用菜单为准。「⋯ → 中文字体」可选择本机已有的苹方、宋体或楷体，只影响界面显示。

## 本地存储与备份

应用启用 App Sandbox，通过用户选择的文件夹及安全范围书签访问素材，不申请网络客户端或服务端权限，也不包含自动更新检查或 HTTP 服务。若将库放在 iCloud Drive、Dropbox、NAS 等位置，相应系统或软件仍可能同步这些文件。

备份前先退出应用，再复制整个素材库，包括隐藏的 `.library` 目录。若仍有 SQLite 的 `-wal` 或 `-shm` 文件，应一并保留。单独复制项目目录只能带走原件，不包含图册、标签和备注。缩略图位于应用缓存目录，可重建，无需备份。

移动整个库后可重新选择素材库。不要单独删除 `.library`，否则会丢失整理信息。同一磁盘中身份明确的普通文件重命名或移动可保留整理信息；跨磁盘移动等情况可能作为新素材处理，操作前建议备份。

## 从源码构建

需要 macOS 14+、Xcode 命令行工具和 Swift 6 工具链。当前手动构建面向 Apple silicon（arm64）。项目采用 SwiftUI、AppKit、系统媒体框架及系统 SQLite，无第三方包下载步骤。

```bash
./scripts/build-app.sh
./scripts/smoke-app.sh
swift test
```

默认生成 `dist/Freshly.app`；也可以向构建脚本传入另一个输出目录。脚本从 `packaging/Info.plist` 读取应用名和可执行名，不会自行安装应用。产物使用 ad hoc 签名，尚未经过 Apple 公证；macOS 可能要求在「系统设置 → 隐私与安全性」中确认打开。

如需手动安装，把打包产物复制到「应用程序」。确认安装版可用后，将开发产物压缩归档并收起散落的 `.app`，避免 Finder 或启动器出现重复入口。

独立自检不打开图形窗口，输出 JSON，并清理自己创建的临时素材和数据库：

```bash
APP_NAME=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' packaging/Info.plist)
APP_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' packaging/Info.plist)
"dist/$APP_NAME.app/Contents/MacOS/$APP_EXECUTABLE" --self-check
```

`smoke-app.sh` 检查 Bundle、代码签名、沙盒与网络权限，并连续两次运行扫描、SQLite、图册持久化及清理自检。`swift test` 运行核心测试；这些检查不能代替实际 UI 测试，也不代表覆盖所有媒体格式或超大图的峰值内存表现。

## 开发与许可

架构与目录见 [架构说明](docs/architecture.md)，版本记录见 [CHANGELOG](CHANGELOG.md)。本仓库当前代码采用 [GNU General Public License，版本 3](LICENSE)（仅限第 3 版，SPDX：`GPL-3.0-only`），项目版权与许可应用声明见 [NOTICE](NOTICE)。

GPL 允许使用、修改、商用和销售副本。分发本程序或其修改版时，须遵守 GPL v3 的相应要求，包括保留版权与许可声明、随附许可证，并按 GPL 提供对应源码；修改版也须按 GPL v3 授权并注明修改。完整条款以 [LICENSE](LICENSE) 为准。

此前以 MIT 许可证分发的副本仍保留原有许可权利；删除旧仓库不会撤销这些权利。

请勿向仓库提交个人素材库、数据库、机器日志或构建产物。
