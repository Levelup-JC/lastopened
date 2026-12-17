# 文件速搜

极简 Mac 文件搜索工具：全局快捷键呼出一个搜索框，按文件名搜，每条结果标出「最近打开时间」和「修改时间」，同名文件一眼看出哪份是最新版。

状态：可用（2026-12-17）。应用在 `1-产出/文件速搜.app`，用法见 `1-产出/使用说明.md`，构建见 `4-过程/src/README.md`。

## 来源与取舍

- 参考：Easy Finder 1.4.11 的搜索框（闭源，Dream Ahead），它底层基于开源 [Filetor](https://github.com/davidpraznik/Filetor)（MIT，Swift/SwiftUI，双栏文件管理器）。
- 决定：不 fork 整个 Filetor（双栏、文件夹树等都用不上），新写一个只有搜索框的小应用；外观和交互沿用 Easy Finder 的搜索框。Filetor 的搜索只过滤当前文件夹，和这里用的 Spotlight 全盘文件名搜索不是同一件事，没有复用它的代码，说明见 `4-过程/src/NOTICE`。
- 全局快捷键用系统的 `RegisterEventHotKey` 自己注册。sindresorhus/KeyboardShortcuts 依赖 SwiftUI 预览宏，本机只有 Command Line Tools、没有完整 Xcode，编不过，所以没用。
- 「最近打开时间」直接读 Spotlight 的 kMDItemLastUsedDate，不自己记录。

## 目录

- 1-产出：可运行的 .app、使用说明、验证截图
- 4-过程/src：源码（git 仓库在本项目根目录）
