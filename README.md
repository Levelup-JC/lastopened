# 文件速搜

极简 Mac 文件搜索工具：全局快捷键呼出一个搜索框，按文件名搜，每条结果标出「最近打开时间」和「修改时间」，同名文件一眼看出哪份是最新版。

状态：开发中（2026-12-16 立项）。

## 来源与取舍

- 参考：Easy Finder 1.4.11 的搜索框（闭源，Dream Ahead），它底层基于开源 [Filetor](https://github.com/davidpraznik/Filetor)（MIT，Swift/SwiftUI，双栏文件管理器）。
- 决定：不 fork 整个 Filetor（双栏、文件夹树等都用不上），新写一个只有搜索框的小应用；外观和交互沿用 Easy Finder 的搜索框，Filetor 里能用的代码按 MIT 署名复用。
- 「最近打开时间」直接读 Spotlight 的 kMDItemLastUsedDate，不自己记录。

## 目录

- 1-产出：可运行的 .app 和使用说明
- 4-过程/src：源码（git 仓库在本项目根目录）
