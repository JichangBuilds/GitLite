# GitLite — macOS 原生轻量 Git 管理工具

专为 macOS (14.0 Sonoma 及以上) 打造的**纯原生 Swift + SwiftUI** 轻量 Git 客户端，原生支持 **Apple Silicon（M1 / M2 / M3 / M4 `arm64`）与 Intel（`x86_64`）通用二进制**，采用**桌面主窗口 + 顶部菜单栏快捷入口二合一**形态，无 Electron / WebView 重型依赖。

## 核心特性

1. **多仓库批量扫描与状态总览**
   - 支持直接添加本地仓库、拖放文件夹到侧边栏，或递归扫描整个代码工作区目录（自动跳过 `node_modules`、`.build`、`Pods`、`DerivedData` 等构建目录）
   - 总览面板一眼查看所有项目的未提交改动数、待推送（Ahead）、待拉取（Behind）、储藏（Stash）和合并冲突状态，支持筛选与一键全部刷新 / 全部 Fetch / 全部 Pull
2. **变更暂存、分栏对比与 Hunk 级精细控制**
   - 清晰划分合并冲突、已暂存与未暂存文件，支持完整 UTF-8 中文路径及空格路径
   - 支持**统一视图**与**左右分栏对比（Split Diff）**一键切换
   - 支持**代码块（Hunk）级暂存、取消暂存与丢弃**，以及提交（含 Amend 修正上次提交）
3. **可视化分支提交图（Commit Graph）与多维检索**
   - 原生 `Canvas` 绘制平滑贝塞尔分支拓扑图，主干轨道保持垂直稳定，清晰标注 `HEAD`、本地分支、远程分支与标签
   - 支持按提交说明、正文、作者、Hash、分支名实时检索，点选任意提交即可查看改动文件列表与完整 Diff，支持 Cherry-pick、Revert、基于提交创建分支与标签
4. **分支、标签、储藏（Stash）与外部工具联动**
   - 一站式管理本地分支、远程分支（含检出追踪）、标签与远程仓库地址
   - 完整的 Stash 管理（创建含未跟踪文件、实时预览差异 Diff、Apply、Pop、Drop）
   - 自动检测本机已安装终端（Terminal、Tabby、iTerm2、Warp、Ghostty 等）与代码编辑器（Antigravity、VS Code、Cursor、Zed 等），支持一键在 Finder / 终端 / 编辑器中打开
5. **顶部菜单栏常驻助手（MenuBarExtra）**
   - 顶部状态栏实时显示待处理改动/推送计数
   - 关闭主窗口后自动在菜单栏轻量化驻留，支持弹窗内快速查看各项目状态、一键 Pull/Push、弹窗内直接快速提交改动，点击即可呼出主窗口

## 下载与安装

- **直接安装（推荐）**：前往 [GitHub Releases](https://github.com/JichangBuilds/GitLite/releases/latest) 下载 `GitLite-1.0.0-Universal.dmg`（原生支持 Apple Silicon M1–M4 与 Intel Mac），双击挂载后将 `GitLite.app` 拖入 `Applications` 即可。
- **首次打开提示处理**：本安装包为本地自签名版本，下载或跨 Mac 传输后若触发 macOS Gatekeeper 提示“已损坏”或“无法验证开发者”，在终端执行一次：
  ```bash
  xattr -cr /Applications/GitLite.app
  ```
- **常用快捷键**：
  - `⌘O` 添加本地仓库 / `⌘⇧O` 扫描工作目录
  - `⌘R` 刷新当前仓库 / `⌘⇧R` 刷新全部仓库
  - `⌘0` 多仓库总览 / `⌘1` 变更与暂存 / `⌘2` 历史图 / `⌘3` 分支与标签 / `⌘4` 储藏
  - `⌘⇧F` Fetch / `⌘⇧L` Pull / `⌘⇧P` Push / `⌘↩` 提交变更 / `⌘,` 偏好设置

## 从源码构建、打包安装包与测试

```bash
# 运行全部单元测试与真实 Git 仓库集成测试
swift test

# 编译 Universal (arm64 + x86_64) Release 版本并打包签名 GitLite.app
./Scripts/build_app.sh

# 一键产出 Universal DMG 安装包与干净的源码压缩包（输出至 dist/ 目录）
./Scripts/package_release.sh
```

> **提示（跨 Mac 安装）**：若将安装包复制到另一台 M 系列 Mac 后首次打开提示“已损坏”或“无法验证开发者”，拖入 `应用程序` 后在终端运行一次 `xattr -cr /Applications/GitLite.app` 清除 macOS 传输隔离属性即可。

## 项目结构

```text
├── Package.swift                      # SwiftPM 包定义（macOS 15+ / Swift 6）
├── GitLite.app                        # 已打包签名的可直接双击运行成品
├── Scripts/
│   ├── build_app.sh                   # Release 编译、图标生成、打包与签名脚本
│   └── generate_icon.swift            # 原生 CoreGraphics macOS 应用图标生成器
├── Sources/
│   ├── GitLiteCore/                   # UI 无关的核心 Git 引擎（100% 可测）
│   │   ├── Models.swift               # 数据模型与中文友好错误映射
│   │   ├── GitCommandRunner.swift     # 异步无死锁 Git CLI 执行器
│   │   ├── GitParsers.swift           # Status v2 / Diff / Split / Hunk Patch 解析器
│   │   ├── CommitGraphLayout.swift    # 分支提交拓扑轨道布局算法
│   │   ├── GitService.swift           # 完整 Git 高阶操作封装
│   │   ├── RepositoryScanner.swift    # 并发多仓库扫描与批量状态刷新
│   │   ├── ExternalToolsService.swift # 本机终端/编辑器/Finder 自动探测与联动
│   │   └── RepositoryStore.swift      # JSON 配置持久化
│   └── GitLite/                       # 原生 SwiftUI 桌面 + 菜单栏界面
│       ├── GitLiteApp.swift           # 应用入口、Window + MenuBarExtra + Settings + 快捷键
│       ├── AppState.swift             # 全局响应式状态管理与后台静默 Fetch
│       ├── MainWindowView.swift       # 三栏主窗口、侧边栏、工具栏与分支快切
│       ├── OverviewDashboardView.swift# 多仓库状态总览仪表盘
│       ├── WorkingTreeView.swift      # 暂存区、未暂存区与提交面板
│       ├── DiffViewerView.swift       # 统一/分栏 Diff 与 Hunk 级精细操作视图
│       ├── CommitHistoryView.swift    # Canvas 分支拓扑图、检索与提交审查器
│       ├── BranchesAndTagsView.swift  # 分支、标签与远程仓库管理
│       ├── StashManagerView.swift     # 储藏列表与实时 Diff 预览
│       ├── MenuBarPopoverView.swift   # 顶部菜单栏快捷面板（含快速提交）
│       ├── SettingsView.swift         # 偏好设置与工作区扫描管理
│       ├── Sheets.swift               # 新建分支 / 标签 / 储藏弹窗
│       └── DesignSystem.swift         # 主题配色、标签与 Toast 提示组件
└── Tests/GitLiteCoreTests/            # Swift Testing 单元与端到端集成测试套件
```

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
