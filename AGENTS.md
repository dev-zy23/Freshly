# 开发约定

## 架构与范围

本项目是已有架构的原生 macOS 离线素材库，日常开发沿用 [docs/architecture.md](docs/architecture.md) 的分层。开始新软件项目或整体架构重构时，先调用 `$architecture-kickoff`，调研同类实现，再确定语言、分层、目录与资源方案；用户要求先评审时先交付设计。

应用负责本地收集、整理和浏览。不要未经任务授权加入云同步、账号、遥测、自动更新、图片编辑或网络服务。

## 名称与兼容性

- 用户可见名称以 `packaging/Info.plist` 的 `CFBundleDisplayName` 为单一配置来源；脚本与运行时从配置读取，不在源码中硬编码品牌。`CFBundleName` 应与显示名一致。
- Swift 技术名称保持中性：`VisualLibraryCore`、`VisualLibraryApp`、`VisualLibraryCoreTests`，可执行文件为 `VisualLibrary`。
- Bundle identifier 为 `dev.zy23.visual-library`，库元数据目录为 `.library`。修改持久化标识前应考虑权限书签、设置、缓存与已有资料的兼容性。
- 构建脚本从 Info.plist 读取名称、可执行名与标识，避免为品牌改名批量替换工程实现。

## 版本与验证

每次版本更新或修复完成并通过必要检查后，都提交并推送源码到 GitHub，不需要再次询问是否上传；同步更新版本号和 CHANGELOG。普通的「提交」或「上传 GitHub」也只提交并推送源码。仅在用户明确要求时创建 Git 标签、GitHub Release 或公开发布安装包。

初始公开版本为 `0.1.0`（build 1），音乐播放版本为 `0.2.0`（build 7）。按用户最新要求，之后每次更新继续使用 `0.2.x` 修订号顺序，包括新增功能，例如 `0.2.1`、`0.2.2`；除非用户另行指定，不自动提升次版本号。同步更新 Info.plist 和 CHANGELOG，build 号继续递增。

按改动运行必要检查：核心逻辑使用 `swift test`，打包使用 `./scripts/build-app.sh` 与 `./scripts/smoke-app.sh`，界面变更补充实际 UI 检查。不要把历史结果表述为本轮验证结果。

界面验收使用 `./scripts/build-ui-check.sh` 的独立标识、独立沙盒和合成素材库。禁止向用户真实素材库放测试图片或测试作品集，禁止把未通过界面验收的实验版覆盖已安装的稳定版。退出应用后不要再读取其窗口，以免验证工具自动重新打开它。

不要提交 `.build`、`dist`、`qa`、个人媒体、素材库数据库、机器日志或本机绝对路径。测试素材应在测试中生成，或使用明确可分发的最小样例。

## 许可与源码声明

本仓库当前项目代码采用 GNU General Public License version 3 only，SPDX 标识为 `GPL-3.0-only`。不要改为 `GPL-3.0-or-later`，也不要额外加入禁止商用或销售等限制。此前以 MIT 分发的副本仍保留其原有许可权利。

`LICENSE` 保持 GNU GPL v3 许可证原文，项目版权与第 3 版 only 的应用声明放在 `NOTICE`。新增或修改项目源码时，保留或添加适合该文件格式的版权声明与 `SPDX-License-Identifier: GPL-3.0-only` 文件头，并指向仓库中的 `LICENSE` 和 `NOTICE`。不要覆盖第三方文件原有的版权或许可声明。

对外分发时保留版权与许可声明并附许可证，按 GPL v3 要求提供对应源码。普通「提交」继续只提交并推送源码；没有明确授权不创建标签、GitHub Release 或发布安装包。

## Git commit messages

Write commit subjects in English using `type: summary` or `type(scope): summary`. Use a lowercase type such as `feat`, `fix`, `docs`, `test`, `perf`, `refactor`, `chore`, `ci`, or `release`. Keep an optional scope short and lowercase, use ASCII parentheses and a colon followed by one space, and omit the trailing period.

Use a concise, specific summary with an active verb. Examples: `fix(library): preserve tags after file moves` and `docs: explain the local setup`.
