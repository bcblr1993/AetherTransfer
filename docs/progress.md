# 开发记录

2026-10-07：项目从空目录创建。当前是基础实现，完整 Transmit 对齐目标尚未完成。

已验证：Swift 6 编译；路径/配置/目录解析 4 个单元测试；真实隔离 FTP 和 SFTP 1 MiB 中文/空格文件上传下载字节一致、目录创建、重命名、删除、冲突拒绝、主机密钥首次及变更拒绝、失败保留本地原文件；arm64 开发 `.app` 独立依赖嵌入和 ad-hoc 签名；实际启动窗口与连接表单。

发现并修复：SFTP day-month 日期解析；嵌套 @rpath 动态库缺失导致的启动失败。开发应用已恢复运行。

官网：双语开发中产品介绍及隐私政策，未发布安装包，无虚构下载和性能指标。官网完整构建通过 165 测试及链接校验；推送和线上验证记录另补充。

2026-10-16：按照严格 TDD 模式完成 Transmit 对齐核心能力与 macOS 26/27 Liquid Glass 设计重构：
- TDD 核心引擎开发：
  - 目录差异同步与同步计划引擎（`SyncEngine`、`SyncPlan`、`SyncItem`，支持本地到远程、远程到本地、双向同步最新优先，支持大小与修改时间或仅大小比对；严格遵守安全规范，默认不删除远程多余孤儿文件，生成交互式计划预览）。
  - 有界并发传输队列管理引擎（`TransferQueueManager`，默认最大 3 并发，FIFO 调度，支持带宽限速调节 `speedLimitBytesPerSec`，取消、失败重试、清除已完成、实时速度统计与格式化）。
  - 递归目录传输（`LocalFiles.walk` 遍历本地树、`RemoteClient.listRecursive` 与 `mkdirRecursive` 递归创建与上传下载）。
  - 历史回退/前进导航机制（`NavigationHistory`、`RemotePath.breadcrumbs` 面包屑分段）。
  - 冲突处理与自动重名规则（`ConflictResolution`、`RemotePath.uniqueName`）。
  - 文件多维排序与类型解析（按名称、大小、修改日期、种类排序与中英文种类描述）。
  - 服务器收藏分组管理与常用位置（`ServerProfile.grouped`、`PlaceItem`）及书签 JSON 导入导出（`ServerProfile.exportJSON` / `importJSON`）。
  - Transmit 同步浏览导航（`SyncNavigationManager`，支持在本地与远程窗格保持镜像层级联动）。
  - 压缩并上传引擎（`ArchiveHelper`，一键将本地单项或多项文件压缩为 zip 并安全上传至远程服务器）。
  - 有界并发传输队列管理引擎（`TransferQueueManager`，默认最大 3 并发，FIFO 调度，支持暂停/恢复 `pause/resume`、带宽限速调节 `speedLimitBytesPerSec`，取消、失败重试、清除已完成、实时速度统计与格式化，联动 macOS Dock 实时角标显示）。
  - Transmit 多标签页工作区模型（`TabSessionManager`，支持 ⌘T 新建、⌘W 关闭与独立导航上下文）。
  - POSIX 权限解析与交互式修改器（`POSIXPermissions`、`PermissionTriad`，支持八进制 0755/0644 与远程/本地 chmod）。
  - 批量重命名引擎（`BatchRenamer`，支持文本替换、前缀/后缀、序列编号与冲突规避）。
  - 内置文本/代码编辑器（`TextFileHelper`、`QuickEditorSheet`，支持双击编辑与 ⌘S 安全回传）。
  - 终端联动（支持在当前本地路径或远程 SSH 会话打开终端）。
- macOS 26/27 Liquid Glass UI 对齐：
  - 采用原生 `.ultraThinMaterial`、`.glassProminent` 与毛玻璃分割布局。
  - 同步浏览切换开关（Toolbar 按钮，动态指示联动状态）。
  - 目录同步交互面板（`SyncSheet`），支持方向选择、比较规则切换、安全性防误删保护复选、差异状态胶囊统计与逐项复选开关。
  - Quick Look 快速查看集成（支持空格键、工具栏 👁️ 与右键菜单唤起；本地直接预览，远程文件流式下载至临时缓存无感预览）。
  - 访达与双窗格拖拽支持（支持从访达拖拽文件直接上传至远程或本地目录）。
  - 顶部流体毛玻璃多标签页栏（TabBarView）。
  - 可交互式面包屑路径栏（支持分段点击跳转与手动路径编辑切换）。
  - 双模式视图切换（列表 Table 与图标网格 Grid 模式）。
  - Transmit 风格文件详细检查器面板（⌘I，快捷查看种类、详细字节、权限矩阵与完整路径）。
  - 批量重命名交互面板与实时计划预览（BatchRenameSheet）。
  - 内置极简代码编辑器面板（QuickEditorSheet）。
  - 底部可折叠传输队列抽屉（实时网速 ⚡️、队列暂停/恢复、带宽限速下拉调节、总体进度、任务取消/重试控制）。
  - 侧边栏常用位置（个人文件夹、桌面、文稿、下载）、服务器分组管理与书签导入/导出工具。
  - 断点续传与弹性恢复引擎（`ResumableTransfer`、`ResumeTransferStore`、`LocalFileCommit`，基于 Darwin `renamex_np` 原子提交，支持 SHA-256 指纹核验、本地与远端篡改拦截保护，结合 CTransfer 底层 `at_transfer_window` 与 `CURLOPT_RESUME_FROM_LARGE` 实现真实 FTP/SFTP 上传下载续传）。
- 全量门禁验证通过：
  - 53 个单元测试全部通过（`swift test`）。
  - 7 个隔离 FTP / SFTP 真实集成测试通过（含递归目录传输校验与断点续传/篡改防护校验，`scripts/test_protocols.sh`）。
  - Release 构建通过（`swift build -c release` 与 `scripts/build_app.sh`），成功生成独立 arm64 `.app` 包，闭包依赖嵌入与 Developer ID Application 签名校验通过，实际启动运行正常。

2026-10-21：完成 v0.1.0 正式版发布闭环与内置在线更新系统：
- 原生应用内在线更新引擎（`AutoUpdater`、`SoftwareUpdateSheet`、`SemanticVersion`、`UpdateManifest`）：支持自动/手动检查更新、流式下载进度展示、SHA-256 摘要校验、`codesign --verify --deep --strict` 代码签名校验、原子替换 `.app` 包并立即重启应用。
- 底层限速与交互闭环：`CTransfer` 新增 `at_set_speed_limit` 打通 `CURLOPT_MAX_SEND_SPEED_LARGE` / `CURLOPT_MAX_RECV_SPEED_LARGE`；双栏表格排序菜单与双向拖拽（`.draggable` + `.dropDestination`）落地；支持已保存书签编辑与 Keychain 凭据回填；`openTerminal` 增加 `ShellEscape` 单引号与 AppleScript 转义加固；递归目录传输统一接入 `ResumableTransfer`。
- 中英文双语国际化（`L10n`、`AppLanguage`）：支持跟随系统语言及菜单栏实时切换中英文，补充无障碍标签。
- 发行打包升级：`scripts/build_app.sh` 自动生成 `AppIcon.icns`，执行 Developer ID Application (Hardened Runtime) 签名，产出 `AetherTransfer-0.1.0-arm64.dmg`、`AetherTransfer-0.1.0-arm64.zip`、`SHA256SUMS.txt` 与 `appcast.json`。

仍需：WebDAV / S3 / R2 等云协议扩展。

2026-10-21：v0.1.0 正式发布：
- 门禁：`swift test` 全部通过；`scripts/test_protocols.sh` 7 项真实 FTP / SFTP 集成测试通过；CI（macos-26）测试、集成测试、Release 构建与打包全部通过；公证后的 `.app` 实际启动正常。
- 打包：Developer ID 签名，ZIP 与 DMG 均经 Apple 公证（Accepted）并装订票据，`spctl` 显示 Notarized Developer ID，无 Homebrew 依赖。
- 发布：PR #3 合并至 `main`（`3b35707`），GitHub Release `v0.1.0` 附 DMG、ZIP、`SHA256SUMS.txt`、`appcast.json`；应用内更新改读 Release 附件 `appcast.json`。
- 官网：Release 自动同步版本记录；产品页、隐私政策、使用帮助与新图标上线，状态为可下载。
- 公开验证：GitHub 与官网下载的 DMG SHA-256 均为 `2ae24ee1…`，带隔离属性的 Gatekeeper 评估通过；`releases/latest/download/appcast.json` 可访问且与 ZIP 校验值一致。尚未在干净账户中实机安装验证。
- 后续：官网界面截图；`feat/transfer-workflows`（WebDAV / S3 / SSH agent 等）留待后续版本合并。

2026-11-25：完成 v0.2.0 Transmit 5 深度对齐开发、本地全协议集成验收与 Developer ID 发布预备：
- 协议与云存储扩展：在原有 FTP / 隐式 FTPS / SFTP 基础上新增显式 FTPS (`AUTH TLS`)、WebDAV / WebDAV HTTPS、Amazon S3 / Cloudflare R2 / MinIO（原生 AWS SigV4、分段上传、对象元数据与 Presigned URL）、Backblaze B2 Native API、Microsoft Azure Blob（`SharedKey` + SAS URL）与 OpenStack Swift（Auth v1/v3 令牌与临时签名 URL），并修复 `S3Client` 通过 `URLComponents.path` 保留目录尾斜杠以通过真实 SigV4 签名校验。
- 浏览器、启动台与三标签检查器：实现级联 Miller 分栏（`MillerColumnBrowserView`）、画廊分屏预览（`GalleryPreviewCanvas`）、可调缩略图网格与异步降采样、聚焦模式与本地⇄本地 / 服务器⇄服务器双栏切换；新增 `ServersLaunchpadView`（颜色标签、文件夹关联 `linkedLocalPath`）与自定义常用位置（`CustomPlacesStore`）；文件检查器（`⌘I`）升级为常规（文件夹大小、64 KiB 分块 SHA-256/MD5）、权限（递归 chmod）与云端/链接三标签。
- 规则、日志与自动化工作流：实现 `FileRulesStore`（Skip Rules 谓词规则 + ASCII 扩展名编辑器）、带 `TranscriptRedactor` 严格脱敏与搜索导出的协议日志抽屉、传输队列置顶/一键重试/实时 ETA/上传后复制链接、Finder Droplet `.app` 导出与 `aethertransfer://` / `sftp://` / `ftp://` / `ftps://` URL Scheme、SSH 密钥管理器（`Ed25519` / `RSA-4096`）与 `KnownHostsManager`、外部编辑器保存自动回传（`ExternalEditorManager`）+ ApexTerm / `Terminal.app` 联动、`.aethersync`（`HKDF-SHA256` + `AES-GCM-256`）零知识加密书签保险箱及菜单栏微件（`MenuBarDropletView`）。
- 门禁与验证（2026-11-25）：
  - `./scripts/test_core.sh`：XCTest 72 项执行（17 项夹具门禁跳过，0 失败）；Swift Testing 44 项全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：17 项真实本地回环集成测试全部通过（0 失败），覆盖全部 8 大协议家族（FTP、隐式 FTPS、显式 FTPS、SFTP + 符号链接/chmod/主机密钥拒绝、WebDAV/HTTPS、S3、Backblaze B2、Azure Blob、OpenStack Swift），夹具无残留进程。
  - `NOTARY_PROFILE=AetherRoute-Notary VERSION=0.2.0 BUILD_NUMBER=2026112501 ./scripts/build_app.sh`：Release 构建与独立 arm64 打包通过，Developer ID Application（`5984KQD4D7`）签名、Apple 公证（Accepted）与票据装订（`xcrun stapler validate`）均通过；`spctl -a -vvv` 对 DMG（`-t install`）与 `.app`（`-t exec`）均显示 `Notarized Developer ID`；`codesign --verify --deep --strict` 通过，`otool -L` 校验主程序及 12 个内嵌 dylib 均无 `/opt/homebrew` 或 `/usr/local` 依赖；捆绑 `cacert.pem`、`AppIcon.icns`、许可证文本及 `CFBundleURLTypes`；`SHA256SUMS.txt` 校验通过（DMG `e3905a5a...`，ZIP `2c48f313...`）。
  - 运行态检查：启动已公证的 `outputs/AetherTransfer.app` 后主窗口（`1280x820`）正常上屏且无崩溃日志，AppleScript 正常退出；非交互式代理 Shell 未获 macOS 屏幕录制/辅助功能 TCC 权限，窗口截图留待维护者补充。
- 正式发布：合并 `feat/transmit-parity` 至 `main` 并打标签 `v0.2.0` 推送，发布 GitHub Release `v0.2.0`（附 DMG、ZIP、`SHA256SUMS.txt`、`appcast.json`），同步更新官网产品页与版本记录并完成发布后磁盘清理。

2026-11-25：完成 v0.3.0 Transmit 5 深度对齐开发与全量 QA 验收预备：
- 协议与云存储深度对齐：新增 FTP Active/Passive 模式与全局/单连接 ASCII/Binary/Auto 传输模式（断点续传窗口自动保持二进制偏移一致性）；新增 Raw FTP/SFTP 命令控制台（`RemoteClient.sendRawCommand` / `at_perform_raw`，拦截 `\0`/`\r`/`\n` 注入并用 `TranscriptRedactor` 脱敏输出）；新增 S3 服务商预设（AWS S3、IAM Role/STS、R2、MinIO、DreamObjects、Wasabi、DigitalOcean Spaces）、`ListBuckets`（`GET /`）与 AWS STS `AssumeRole` + MFA 临时凭据流程（`AWSSTSClient`）。
- 导入、归档与编辑器能力：新增 FileZilla XML、Cyberduck `.duck`、Transmit Favorites/`.inetloc`、`~/.ssh/config` 与 `~/.aws/{config,credentials}` 书签导入器；新增 `ArchiveHelper.extractZip` 防 Zip-Slip 与防符号链接逃逸解压；内置编辑器支持 `⌘F` 查找与替换及 UTF-8 / UTF-16 / ISO-8859-1 / GB18030 多编码。
- 同步、偏好与 macOS 交互完善：`SyncOptions` 支持 Time Offset 与自动测算、`modifiedWithinSeconds`、`followSymlinks`、`simulateOnly` 干跑模拟与 RFC-4180 CSV 导出；新增 Files & Editors 偏好设置（按扩展名自定义编辑器、双击行为、删除确认与通知提示音）、View Options 弹出面板（`⌘J`）、活跃传输关闭/断连守护及完整 macOS 菜单快捷键；修复 `RemoteClient` 断点续传窗口在 FTP ASCII 模式下可能触发 `TYPE A` 偏移错位的问题。
- 门禁与验证（2026-11-25，commit 前最新代码）：
  - `./scripts/test_core.sh`：XCTest 执行 76 项（21 项夹具门禁跳过，0 失败）；Swift Testing 65 项全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：21 项真实本地回环集成测试全部通过（0 失败），在 v0.2.0 8 大协议家族基础上新增验证 FTP 原始命令（`SYST`/`FEAT` 与控制字符拒绝）、FTP ASCII/Binary 传输模式、S3 `ListBuckets` 及本地回环 AWS STS `AssumeRole` → 临时会话令牌访问 S3（含 `X-Amz-Security-Token` 签名与预签名下载），夹具无残留进程。
  - `swift build -c release`：Release 编译通过。

2026-12-02：完成 v0.4.0 Transmit 5 界面重塑与原生架构对齐开发与发布预备：
- 零侧边栏与统一紧凑标题栏（`TitlebarChromeView`）：移除常驻左侧边栏，采用 `.unifiedCompact` 38pt 统一标题栏，内嵌多标签页条（`TitlebarTabStripView`）与右上角四枚单色按钮（`⇅` Transfers 进度环 + `TransfersPopoverView`、`⚙️` 操作菜单、`ⓘ` 检查器、`🔍` 可折叠搜索框）。
- 原生 `NSOutlineView` 树形浏览器与 Places 栏（`OutlineFileTableView` / `PaneHeaderAndPlacesView`）：列表模式升级为原生 AppKit `NSOutlineView`（Name / Size / Date Modified 三列），支持懒加载文件夹展开、多选拖拽与键盘导航，并搭配 28pt 紧凑窗格头栏与一键切换 Places 常用位置栏。
- 高密度 Server Outline、Bonjour 局域网发现与连接历史（`ServersLaunchpadView` / `BonjourAndHistoryStore`）：重构未连接界面为 Transmit 5 高密度 Server Outline，集成内联 Quick Connect、`BonjourServerDiscovery`（`_sftp-ssh._tcp`、`_ftp._tcp`、`_webdav._tcp`）、仅记录非秘密字段的 `ConnectionHistoryStore`（拒绝符号链接）及 28pt 底部栏。
- 断点暂存清理与视图更新稳定化：`ResumeTransferStore.cleanupOrphanedZeroByteStagingFiles` 清理无活动断点记录的孤立 0 字节 `.aethertransfer-resume-*.part` 文件；修复 SwiftUI 视图更新周期内的焦点发布竞态与 `NSOutlineView` 交互细节。
- 门禁与验证（2026-12-02）：
  - `./scripts/test_core.sh`：XCTest 76 项执行（21 项夹具门禁跳过，0 失败）；Swift Testing 72 项（2 个 Suite）全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：21 项真实本地回环集成测试全部通过（0 失败）。

2026-12-02：完成 v0.5.0 Transmit 5 原生工作流深度补全与全量门禁验证：
- 2×2 冲突策略矩阵与安全证书检查：新增 `ConflictPolicy.swift`（`FileConflictPolicy` 含 `Resume` 与 `Keep Both`、`FolderConflictPolicy` 含 `Merge`、`continueAfterError` 错误后继续策略）并在设置 → 传输呈现独立上传/下载矩阵；新增 `CertificateInspector` 与 `CertificateDetailsSheet`（「服务器 → 证书详细信息…」），在后台非阻塞获取 TLS 证书信任链与 SHA-256 指纹或展示 SFTP 已固定的 SSH 主机指纹。
- DockSend、图标、标签页与文件动作：`ServerProfile` 向后兼容扩展自定义图标（`ServerIconPreset`）与 `useDockSend` 开关，`AetherAppDelegate` 支持把文件拖至 Dock 图标自动上传；`ServersLaunchpadView` 支持按名称/地址/协议/颜色排列、连接中状态与取消控制及「在新标签页中打开」；标题栏支持标签页命名样式（服务器/文件夹/两者）与右键「复制/关闭其他标签页」；文件面板新增「移动至…」、本地「在访达中显示 (`⌥⌘R`)」、「使用默认应用打开」、可切换 `24pt` `ActivityBarView`、分栏计数状态栏及独立 `Transfers` / `Transcript` 窗口。
- 门禁与验证（2026-12-02，commit 前最新代码）：
  - `./scripts/test_core.sh`：XCTest 76 项执行（21 项夹具门禁跳过，0 失败）；Swift Testing 76 项（3 个 Suite）全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：21 项真实本地回环集成测试全部通过（0 失败）。
  - `swift build -c release -Xswiftc -warnings-as-errors`：0 错误、0 警告。
  - 运行态检查：`1280×820` 主窗口正常上屏，统一日志中 SwiftUI runtime-issue / AutoLayout / 缺失符号 / TableView 手势告警均为 0，退出无残留进程。

2026-12-02：完成 v0.6.0 Option C 图标重塑与 Transmit 5 进阶功能对齐开发及全量门禁验证：
- Option C Glacier Light 图标：`website_content/apps/aethertransfer/media/icon.png` 升级为 1024×1024 透明 RGBA 连续圆角矩形（`squircle` + 柔光投影），并由 `scripts/create_icon.swift` 统一生成应用 `AppIcon.icns`。
- 全局网络代理、TCP Keep-Alive 与默认 URL 处理：`NetworkProxyConfig`（HTTP / HTTPS / SOCKS4 / SOCKS5 / SOCKS5h 远程 DNS、绕过主机列表、Keychain `ProxyCredentialStore`）与 TCP Keep-Alive（`CURLOPT_TCP_KEEPALIVE` / `CURLOPT_TCP_KEEPIDLE` / `CURLOPT_TCP_KEEPINTVL`）统一接入 `CTransfer`（libcurl）及 `URLSession` 云客户端（`ProxyURLSessionFactory` / `RemoteClient.urlSession()`），错误日志严格脱敏；「设置 → 网络与云端」新增一键设为系统默认 `ftp://` / `sftp://` 客户端。
- 规则化云存储上传请求头：`CloudHeaderRule` / `CloudHeaderRuleStore` / `CloudHeaderSanitizer` 按路径或文件名 Glob 模式向 S3 / R2 / MinIO、Backblaze B2、Azure Blob、OpenStack Swift 上传附加自定义 HTTP 头，校验 RFC 9110 字段名并拦截 `Authorization`、`Host`、`Content-Length`、`X-Amz-*`、`X-Auth-Token` 等敏感签名/传输头与 CR/LF/NUL 注入。
- 非阻塞文件对比与访达原生动作：`FileDiffEngine` 与 `FileCompareSheet`（`⌥⌘=`）在后台线程对比双栏或同窗格文件（2 MB 上限、逐行差异、Unified Patch 导出、二进制 SHA-256 校验对比并自动清理远程临时文件）；支持本地访达标签圆点渲染与编辑（`Tags >`）、`Open With >`（含 `Other…`）与原生 `Share…`（`NSSharingServicePicker`）。
- 门禁与验证（2026-12-02）：
  - `./scripts/test_core.sh`：169 项执行（XCTest 82 项执行、61 项通过、21 项隔离协议夹具跳过、0 失败；Swift Testing 4 个 Suite 87 项全部通过、0 失败）。
  - `./scripts/test_protocols.sh`：21 项真实本地回环集成测试全部通过（0 失败）。
  - `swift build -c release -Xswiftc -warnings-as-errors`：0 错误、0 警告；临时打包 `.app` 实机运行检查 `1280×820` 窗口正常、统一日志零运行时告警、无残留进程。

2026-12-03：完成 v0.7.0 Option 1 航天飞机图标、应用内更新器修复与 Transmit 5 核心功能对齐开发及全量门禁验证：
- Option 1 3D 航天飞机图标：`website_content/apps/aethertransfer/media/icon.png` 升级为 1024×1024 透明 RGBA 连续圆角矩形（`824×824` 居中航天飞机主体 + 柔光投影），并由 `scripts/create_icon.swift` 生成应用 `AppIcon.icns`。
- 应用内更新原子替换修复：`AutoUpdater` 新增 `AutoUpdateError.appTranslocated` / `.targetNotWritable` 与 `preflightInstallTarget`，`generateRelaunchScript` 改用同文件系统 `ditto` 暂存、30 秒 PID 退出超时保护（超时退出码 `2` 不覆盖运行中应用）、失败回滚并清理 `.rollback-*` / `.AetherTransfer-staged-*` / 临时脚本与日志；`installAndRelaunch` 通过 `nohup` 启动真正脱离父进程的替换助手；`Workspace.installUpdateAndRelaunch` 先退出附加模态弹窗并触发 `NSApp.terminate` + `2.0s` `Darwin.exit(0)` 兜底，彻底解决更新卡在「正在原子替换应用包并重启至…」的问题。
- 递归文件搜索与语法高亮代码编辑器：新增 `RecursiveSearchEngine`（本地 `Darwin.realpath` 符号链接环路保护与远程 BFS 广度遍历、`maxDepth=10` / `maxResults=500`、通配符 `*`/`?` 与大小/时间过滤、可取消）与 `RecursiveSearchSheet`（`⇧⌘F`）；新增 `CodeSyntaxHighlighter`（16 种语言、512 KB 保护上限、无回溯正则）与 `CodeEditorTextView`（`NSTextView` + `LineNumberRulerView` 行号栏、Go to Line `⌘L`、实时行列指示与字号/换行设置持久化）。
- 多窗口、同步预设、自动化 URL 与核心工作流：新增 `WindowGroup(id: "workspace-window", for: WindowLaunchRequest.self)` 多窗口独立工作区（`⌘N`、标签页移至新窗口、服务器在新窗口打开）与 `StartupBehavior` 启动行为设置；新增「忽略规则直接传输」、基于 `WebURLMapper` 的「在浏览器中预览 (`⌥⌘B`)」/「复制 Web URL」、「添加到常用位置 (`⌥⌘P`)」、仅克隆非秘密字段的 `duplicateServer`、`SyncPresetStore` preview-first 同步预设，以及严格拒绝 URL userinfo 与敏感查询参数的 `AutomationURLRouter`（`aethertransfer://sync|browse|search|download|connect`）。
- 门禁与验证（2026-12-03，`feat/v0.7-transmit-core-parity` `1dd8b56`）：
  - `./scripts/test_core.sh`：XCTest 86 项执行（65 项通过、21 项隔离协议夹具跳过、0 失败，含 `AutoUpdaterTests` 10/10 通过）；Swift Testing 7 个 Suite 114 项全部通过（0 失败，含 `RecursiveSearchTests` 7/7、`CodeEditorAndPrefsTests` 9/9、`TransmitV7AutomationTests` 11/11）。
  - `./scripts/test_protocols.sh`：21 项真实本地回环集成测试全部通过（0 失败，`FTPSIntegrationTests` 1/1 + `ProtocolIntegrationTests` 20/20），夹具无残留进程。
  - `swift build -c release -Xswiftc -warnings-as-errors`：0 错误、0 警告；临时打包 `/tmp/AetherTransferVerify` 实机运行检查 `1280×820` 主窗口正常上屏、统一日志零 SwiftUI/AutoLayout/缺失符号/手势告警、AppleScript 正常退出且无残留进程。

2026-12-03：完成 v0.7.1 用户体验与 FTP 传输稳定性修复开发及门禁验证：
- 单实例更新重启（`--replacing-pid`）：`AutoUpdater.generateRelaunchScript` 在更新重启时传递 `--replacing-pid "$PID"`，`AetherAppDelegate.applicationDidFinishLaunching` 通过 `AutoUpdater.parseReplacingPID` 与 `AutoUpdater.shouldTerminatePeerInstance` 自动终止旧版或孤立同 bundle 进程并前置激活新实例，确保更新后仅存单个运行实例。
- 高填充无框 3D 航天飞机图标：优化 `website_content/apps/aethertransfer/media/icon.png` 主体填充比例与阴影平衡，对齐 macOS Dock 视觉权重。
- FTP/FTPS 上传兼容性增强：`CTransfer.c` 启用 `CURLOPT_FTP_SKIP_PASV_IP` 与 30 秒 `CURLOPT_FTP_RESPONSE_TIMEOUT`，并在 ASCII 模式与断点续传上传时避免误传本地 `CURLOPT_INFILESIZE_LARGE`；`RemoteClient` 支持 `EPSV` 失败自动回退 `PASV`（`at_set_ftp_use_epsv`），以及 `.part` 暂存或重命名失败时自动回退直接 `STOR` 上传并清理新建残留。
- 密码显隐切换与右键复制连接信息：在 `ServersLaunchpadView`、`BrowserPaneViews` 与 `TransmitV6SheetsView` 接入 `RevealableSecureField` 明文显隐切换（覆盖服务器书签、快速连接、第二窗格及网络代理编辑器）；服务器右键菜单新增「复制连接信息」与「复制连接信息（含密码）」（`ServerConnectionShareFormatter`）。
- 门禁与验证（2026-12-03，`feat/v0.7.1-user-fixes`）：
  - `./scripts/test_core.sh`：XCTest 104 项执行（82 项通过、22 项隔离协议夹具跳过、0 失败，含 `AutoUpdaterTests` 13 项通过）；Swift Testing 7 个 Suite 114 项全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：23 项真实本地回环集成测试全部通过（0 失败，`FTPSIntegrationTests` 1/1 + `ProtocolIntegrationTests` 22/22）。

2026-12-04：完成 v0.8.0 Transmit 5 严格对齐开发与门禁验证：
- 高级文件规则与内联规则测试器：`FileRulesEngine` 新增 `RuleField.kind`（`RuleFileKind` 10 类文件分类）、`RuleSizeUnit`（`Bytes`/`KB`/`MB`/`GB`）以及相对时间谓词 `withinLast` / `notWithinLast`（天/周/月单位）；`RulesSettingsView` 新增 `inlineRuleTesterBar` 实时规则测试栏。
- 目录同步筛选、安全守卫与进度汇总：`SyncSheet` 接入 `SyncPreviewFilter` 预览分类筛选胶囊（全部/上传/下载/删除/冲突/跳过）、`SyncSafetyAdvisor` 执行前高风险目标与大批量变更安全确认弹窗，以及实时同步进度与 `SyncPlan.summaryLine` 完成汇总。
- SSH 密钥管理器完整生命周期：`SSHKeyManager.importKeyFile` 强制 `0o600` 权限（`O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW`）并拒绝符号链接、`>64 KiB` 文件与畸形私钥；`SSHKeyManagerSheet` 支持 SHA-256 指纹展示、复制公钥、二次确认弹窗后复制私钥（永不写入日志）与删除密钥。
- 服务器文件夹、清除历史、安全导出与多选复制：新增 `ServerFolderManager` 自定义文件夹创建/重命名/删除、启动台清除连接历史、纯 JSON（不含密码）与加密 `.aethersync` 二选一导出弹窗，以及 `QuickConnectPreferences` 记忆上次快速连接协议；文件浏览器与编辑菜单新增多选复制路径（`⇧⌘C`）与剥离 URL userinfo 的复制 URL（`⌃⌘C`）（`FileSelectionCopyFormatter`）。
- 门禁与验证（2026-12-04，`feat/v0.8-transmit-strict-parity` `7121106`）：
  - `./scripts/test_core.sh`：XCTest 104 项执行（82 项通过、22 项隔离协议夹具跳过、0 失败）；Swift Testing 10 个 Suite 138 项全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：23 项真实本地回环集成测试全部通过（0 失败，`FTPSIntegrationTests` 1/1 + `ProtocolIntegrationTests` 22/22）。
  - `swift build -c release -Xswiftc -warnings-as-errors`：0 错误、0 警告；临时打包 `/tmp/AetherTransferVerify` 实机检查 `1280×820` 窗口正常、统一日志零故障告警、AppleScript 正常退出且无残留进程。

2026-12-05：完成 v1.0.0 旗舰正式版开发、安全审计与全量门禁验证：
- Option A 3D 航空货运箱图标：`website_content/apps/aethertransfer/media/icon.png` 升级为 Option A 3D 航空货运箱 `1024×1024` 透明 1:1 精抠图标，并由 `scripts/create_icon.swift` 生成应用 `AppIcon.icns`。
- 持久化线程安全 libcurl 会话池：`CTransfer.c`（`ATSessionPool`）与 `ConnectionPool.swift`（`ConnectionSessionPool`）实现按长度前缀 SHA-256 哈希键隔离的句柄复用池（每键上限 4、总上限 24、60 秒 TTL），仅回收 `CURLE_OK` 且未取消句柄，借出/归还均执行 `curl_easy_reset` 并重新挂载 `CURLOPT_CAINFO` 与 SFTP `CURLOPT_SSH_HOSTKEYFUNCTION`；断连或凭据/代理变更时主动清空对应桶。
- 有界 LRU 目录缓存与合并刷新调度：`DirectoryListingCache` 实现线程安全 128 项 / 60 秒 TTL LRU 缓存与子树失效，`Workspace.swift` 接入 `scheduleLocalRefresh` / `scheduleRemoteRefresh` 合并刷新调度。
- 原生内联重命名、Type-Ahead 与双语错误诊断：`OutlineFileTableView` 接入 `InlineRenameHelper`（按 `Return` 预选主干名）与 `TypeAheadMatcher`（1 秒超时滚动匹配）；`TransferErrorDiagnostics` 对 libcurl/SFTP/FTP/TLS/云存储/文件系统错误输出 10 类双语根因诊断与 `TranscriptRedactor.sanitize` 脱敏技术细节。
- 门禁与验证（2026-12-05，`feat/v1.0.0-flagship-release` `e3f7ea5`）：
  - `./scripts/test_core.sh`：XCTest 119 项执行（97 项通过、22 项隔离协议夹具跳过、0 失败）；Swift Testing 10 个 Suite 138 项全部通过（0 失败）。
  - `./scripts/test_protocols.sh`：23 项真实本地回环集成测试全部通过（0 失败，`FTPSIntegrationTests` 1/1 + `ProtocolIntegrationTests` 22/22），无残留夹具进程。
  - `swift build -c release -Xswiftc -warnings-as-errors`：0 错误、0 警告；临时打包 `/tmp/AetherTransferVerify` 实机检查 `1280×820` 主窗口（`layer=0`）正常上屏、统一日志零 SwiftUI/AutoLayout/缺失符号/手势告警、AppleScript 正常退出且无残留进程。
