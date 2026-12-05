# Transmit 功能对齐矩阵

依据：本机 Transmit 协议菜单与 Panic 官方功能/协议文档（2026-10-07）。目标是等价的文件传输工作流，使用自己的品牌、代码与原生 macOS 26 Liquid Glass 设计。

## 已完成对齐（v1.0.0 旗舰正式版）

- **Option A 3D 航空货运箱图标（`website_content/apps/aethertransfer/media/icon.png`）**：
  - 升级为 Option A 3D 航空货运箱 `1024×1024` 透明 RGBA 1:1 精抠图标，由 `scripts/create_icon.swift` 统一生成应用 `AppIcon.icns`。
- **持久化线程安全 libcurl 会话池（`CTransfer.c` / `ConnectionPool.swift` / `RemoteClient.swift`）**：
  - 新增 `ATSessionPool` 与 `ConnectionSessionPool`，按长度前缀 SHA-256 哈希键隔离不同连接资料、凭据、主机指纹、被动模式与网络代理配置；仅回收 `CURLE_OK` 且未取消的句柄（每键上限 4、总上限 24、60 秒 TTL），借出与归还均执行 `curl_easy_reset` 并持续强制 TLS `CURLOPT_CAINFO` 与 SFTP `CURLOPT_SSH_HOSTKEYFUNCTION` 校验。
- **有界 LRU 目录列表缓存与合并刷新（`DirectoryListingCache.swift` / `Workspace.swift`）**：
  - 新增线程安全有界 LRU `DirectoryListingCache`（默认 128 项 / 60 秒 TTL、支持单路径及子树失效）与 `scheduleLocalRefresh` / `scheduleRemoteRefresh` 防抖合并刷新调度，减少重复目录枚举开销。
- **Finder/Transmit 内联重命名与 Type-Ahead 快速跳转（`DirectoryListingCache.swift` / `OutlineFileTableView.swift`）**：
  - `NSOutlineView` 列表支持选中项按 `Return` 触发 `InlineRenameHelper` 原地编辑并自动预选非扩展名主干（点文件与目录按规处理、`Esc` 取消、拦截非法路径字符），以及 `TypeAheadMatcher` 键入滚动缓冲快速定位（前缀优先、大小写与变音符号不敏感）。
- **脱敏双语传输错误诊断（`TransferErrorDiagnostics.swift`）**：
  - 将原始协议、网络、超时、主机密钥变更、TLS 证书、认证、权限、冲突、未找到与配额/磁盘满错误映射为 10 类 `ErrorCategory` 双语根因摘要与建议，所有技术细节均经 `TranscriptRedactor.sanitize` 脱敏。

## 已完成对齐（v0.8.0 Transmit 5 严格对齐）

- **高级文件规则与内联规则测试器（`FileRulesEngine.swift` / `SyncAndRulesView.swift`）**：
  - 新增 `RuleField.kind`（`RuleFileKind`：文件夹、图片、归档、代码、文本、音频、视频、PDF、文档、其他）、`RuleSizeUnit`（`Bytes` / `KB` / `MB` / `GB`）体积单位，以及相对修改时间谓词 `withinLast` / `notWithinLast`（搭配 `RuleDateUnit`：天/周/月）。
  - `RulesSettingsView` 内置 `inlineRuleTesterBar` 实时测试示例文件名、大小与修改时间，即时验证规则集合是否跳过或命中。
- **同步预览筛选、安全守卫与实时汇总（`SyncEngine.swift` / `SyncAndRulesView.swift`）**：
  - `SyncSheet` 新增基于 `SyncPreviewFilter` 的分类筛选胶囊（全部 / 上传 / 下载 / 删除 / 冲突 / 跳过）以及执行前基于 `SyncSafetyAdvisor` 的高风险目标确认弹窗（守护 `/`、`/System`、`/Library`、`/Applications`、`/Users`、主目录 `>= 50` 项、启用删除与 `>= 50` 项或 `>= 500 MiB` 大批量变更）。
  - 同步执行过程实时展示进度条与完成摘要（`SyncPlan.summaryLine`）。
- **SSH 密钥管理器私钥导入、指纹与删除（`SSHConfigAndKeys.swift` / `InspectorAndSheetsView.swift`）**：
  - 新增 `SSHKeyManager.importKeyFile`（通过 `O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW` 强制 `0o600` 权限，拒绝符号链接、`>64 KiB` 文件及无有效私钥头的文件），支持展示 SHA-256 指纹、复制公钥、二次确认弹窗后复制私钥（永不写入日志）及删除密钥。
- **服务器文件夹、清除历史、安全导出与多选复制（`Storage.swift` / `ServersLaunchpadView.swift` / `FileSelectionCopyFormatter.swift` / `OutlineFileTableView.swift`）**：
  - 新增 `ServerFolderManager` 自定义服务器文件夹创建/重命名/删除、启动台清除连接历史、纯 JSON（不含密码）与加密 `.aethersync` 导出选择弹窗，以及 `QuickConnectPreferences` 记忆上次快速连接协议。
  - 文件浏览器与菜单栏支持多选复制路径（`⇧⌘C`）与剥离 URL userinfo 的多选复制 URL（`⌃⌘C`）。

## 已完成对齐（v0.7.1 用户体验与传输稳定性修复）

- **单实例更新重启闭环（`AutoUpdater.swift` / `AetherTransferApp.swift`）**：
  - `AutoUpdater.generateRelaunchScript` 在重启目标应用时传入 `--replacing-pid "$PID"`；`AetherAppDelegate.applicationDidFinishLaunching` 结合 `AutoUpdater.parseReplacingPID` 与 `AutoUpdater.shouldTerminatePeerInstance` 自动终止旧版或缺失包的同 bundle 进程并前置新实例，确保更新后仅存单个运行实例。
- **高填充无框 Option 1 3D 航天飞机图标（`website_content/apps/aethertransfer/media/icon.png`）**：
  - 进一步优化无框 3D 航天飞机主体的高填充比例与阴影平衡，对齐 macOS Dock 原生应用视觉权重。
- **FTP/FTPS 上传兼容性增强（`CTransfer.c` / `RemoteClient.swift` / `ResumableTransfer.swift`）**：
  - `CTransfer` 启用 `CURLOPT_FTP_SKIP_PASV_IP` 与 30 秒 `CURLOPT_FTP_RESPONSE_TIMEOUT`，并在 ASCII 模式与断点续传上传时避免误传本地 `CURLOPT_INFILESIZE_LARGE`；`RemoteClient` 支持 `EPSV` 失败自动回退 `PASV`（`at_set_ftp_use_epsv`），并在 `.part` 暂存或重命名失败时自动回退直接 `STOR` 上传。
- **密码显隐切换与连接信息复制（`ServersLaunchpadView.swift` / `BrowserPaneViews.swift` / `TransmitV6SheetsView.swift` / `ServerConnectionShareFormatter.swift`）**：
  - 新增 `RevealableSecureField` 明文显隐切换控件，覆盖服务器书签、快速连接、第二窗格连接与网络代理编辑器中的所有密码/口令/Token 字段；服务器右键菜单新增「复制连接信息」与「复制连接信息（含密码）」（`ServerConnectionShareFormatter`）。

## 已完成对齐（v0.7.0 Option 1 航天飞机图标、更新器修复与 Transmit 5 核心对等）

- **Option 1 3D 航天飞机连续圆角应用图标**：
  - `website_content/apps/aethertransfer/media/icon.png` 升级为 Option 1 3D 等距航天飞机 1024×1024 透明 RGBA 连续圆角矩形（`squircle` + 柔光投影），并由 `scripts/create_icon.swift` 统一生成应用 `AppIcon.icns`。
- **应用内更新原子替换闭环修复（`AutoUpdater.swift` / `Workspace.swift` / `SyncAndRulesView.swift`）**：
  - 修复更新过程中卡在「正在原子替换应用包并重启至…」的问题：在调用 `NSApp.terminate` 前先关闭弹窗与附加 AppKit Sheet 并设置 `isInstallingUpdate` 跳过关闭拦截；新增 `AutoUpdater.preflightInstallTarget` 校验 `.app` 目标、`AppTranslocation` 与父目录/目标可写权限（失败时支持一键「在访达中显示当前应用」）；`generateRelaunchScript` 改用同文件系统 `ditto` 暂存、30 秒 PID 退出超时守卫与自动回滚，并通过 `nohup` 脱离父进程独立运行与清理临时目录/脚本。
- **本地与远程递归文件搜索（`RecursiveSearchEngine.swift` / `TransmitV7SheetsView.swift`）**：
  - 新增 `RecursiveSearchSheet`（`⇧⌘F`），通过后台 BFS 遍历本地（`Darwin.realpath` 符号链接环路保护）与远程目录树，支持 `*` / `?` 通配符与子串匹配、大小/修改时间筛选、`maxDepth`/`maxResults` 边界与随时取消，并支持打开定位、Quick Look、传输或复制路径。
- **语法高亮代码编辑器与跳至行（`CodeSyntaxHighlighter.swift` / `InspectorAndSheetsView.swift` / `TransmitV7SheetsView.swift`）**：
  - 内置编辑器升级为 AppKit `CodeEditorTextView`（`NSTextView` + `LineNumberRulerView` 行号栏），集成支持 16 种语言的 `CodeSyntaxHighlighter`（512 KB 保护上限与线性无回溯正则）、Go to Line（`⌘L`）、实时行列显示、Word Wrap 开关与 `⌘+` / `⌘-` / `⌘0` 字号调节。
- **多窗口工作区、启动行为与快捷工作流（`AetherTransferApp.swift` / `Workspace+TransmitV7.swift` / `WebURLMapper.swift` / `SyncPresetsAndAutomation.swift`）**：
  - 新增独立多窗口工作区（`WindowGroup(id: "workspace-window", for: WindowLaunchRequest.self)`、`⌘N` 新建窗口、标签页右键「移至新窗口」、Launchpad 右键「在新窗口打开」），以及「设置 → 通用」的 `StartupBehavior`（显示启动台 / 打开上次本地文件夹 / 自动连接收藏服务器）。
  - 新增「忽略规则直接传输」、基于 `WebURLMapper` 的「在浏览器中预览 (`⌥⌘B`)」与「复制 Web URL」（严格拒绝非 `http`/`https` 与 URL userinfo）、文件夹「添加到常用位置 (`⌥⌘P`)」、仅克隆非秘密字段的「创建服务器副本 (`Duplicate Server`)」、preview-first 的 `SyncPresetStore` 同步预设，以及严格拒绝 embedded userinfo 与密钥查询参数的 `AutomationURLRouter`（`aethertransfer://sync|browse|search|download|connect`）。

## 已完成对齐（v0.6.0 Option C 图标与 Transmit 5 进阶对齐）

- **Option C Glacier Light 连续圆角应用图标**：
  - `website_content/apps/aethertransfer/media/icon.png` 升级为 1024×1024 透明 RGBA 连续圆角矩形（`squircle` + 柔光投影），并由 `scripts/create_icon.swift` 统一生成应用 `AppIcon.icns`。
- **全局网络代理、TCP Keep-Alive 与默认 FTP/SFTP 客户端（`NetworkProxyConfig.swift`）**：
  - 支持在「设置 → 网络与云端」配置全局 HTTP / HTTPS / SOCKS4 / SOCKS5 / SOCKS5h（远程 DNS）代理、绕过主机列表与 Keychain 代理密码（`ProxyCredentialStore`），以及 TCP Keep-Alive（`tcpKeepAliveEnabled`、`tcpKeepIdleSeconds`、`tcpKeepIntervalSeconds`），同时打通 `CTransfer`（libcurl）与 `URLSession` 云客户端（`ProxyURLSessionFactory` / `RemoteClient.urlSession()`），并在错误文本中自动脱敏代理凭据。
  - 支持将 AetherTransfer 注册为系统默认 `ftp://` 与 `sftp://` URL 处理应用（`NSWorkspace.shared.setDefaultApplication(at:toOpenURLsWithScheme:)`）。
- **规则化云存储自定义上传请求头（`CloudUploadHeaders.swift`）**：
  - 支持按 Glob 模式为 S3 / R2 / MinIO、Backblaze B2、Azure Blob 与 OpenStack Swift 上传附加自定义 HTTP 头（如 `Cache-Control`、`x-amz-acl` 等）；`CloudHeaderSanitizer` 执行 RFC 9110 字段名校验、剥离 CR/LF/NUL 字节，并拦截 `Authorization`、`Host`、`Content-Length`、`X-Amz-*`、`X-Auth-Token` 等关键签名/传输头。
- **非阻塞文件对比与访达原生集成（`FileDiffEngine.swift` / `Workspace+TransmitV6.swift` / `TransmitV6SheetsView.swift`）**：
  - 新增 `FileCompareSheet`（`对比文件…` / `⌥⌘=`），在后台线程执行文本逐行 diff（支持 Unified Patch 导出）或 2 MB 上限下的二进制 SHA-256 与字节对比，并在远程对比结束后自动清理临时下载文件。
  - 文件列表与右键菜单新增本地访达标签彩色圆点与 `标签 >`（`.tagNamesKey`）、`打开方式 >`（`NSWorkspace.shared.urlsForApplications(toOpen:)` + `其他…`）以及系统原生 `共享…`（`NSSharingServicePicker`）。

## 已完成对齐（v0.5.0 原生工作流深度补全）

- **2×2 上传/下载冲突矩阵与出错策略（`ConflictPolicy.swift`）**：
  - 支持在设置 → 传输中分别为「下载文件 / 下载文件夹 / 上传文件 / 上传文件夹」配置默认策略（询问、替换、Resume 断点续传、跳过、保留两者、Merge 合并），并提供「遇到传输错误后继续其余任务」开关。
- **TLS 证书链与 SSH 主机指纹检查器（`CertificateInspector.swift` / `CertificateDetailsSheet`）**：
  - 新增「服务器 → 证书详细信息…」菜单及顶部操作菜单入口，通过后台非阻塞 `NWConnection` TLS 握手读取证书主体、签发者、序列号、有效期与 SHA-256 指纹，或展示 SFTP 已固定的 SSH 主机公钥指纹。
- **DockSend、自定义图标、排序与标签页增强**：
  - `ServerProfile` 新增自定义 SF Symbol 图标（`ServerIconPreset`）与 `useDockSend` 开关，`AetherAppDelegate` 支持把文件拖至 Dock 图标一键加入上传队列。
  - `ServersLaunchpadView` 新增 `Arrange By` 排序（名称/地址/协议/颜色标签）、右键「在新标签页中打开」与内联连接中取消控制；标题栏标签页新增「服务器 / 文件夹 / 服务器 & 文件夹」命名样式、右键复制标签页与关闭其他标签页。
- **文件移动、访达定位、`24pt` 活动栏与独立窗口（`TransmitV5SheetsView.swift`）**：
  - 新增 `MoveItemsSheet`（文件菜单及右键「移动至…」）、本地「在访达中显示 (`⌥⌘R`)」与「使用默认应用打开」、可切换的 `24pt` `ActivityBarView`、分栏式数量与选中字节数状态栏，以及可独立分离的 `Transfers` 与 `Transcript` 窗口。

## 已完成对齐（v0.4.0 界面重塑与原生架构对齐）

- **零侧边栏双栏工作区与 38pt 统一紧凑标题栏（`TitlebarChromeView`）**：
  - 移除常驻左侧边栏，窗口采用 `.unifiedCompact` 38pt 统一标题栏，内嵌多标签页条（`TitlebarTabStripView`）与右上角四枚单色控制按钮（`⇅` Transfers 进度环、`⚙️` 操作菜单、`ⓘ` 检查器、`🔍` 可折叠搜索框）。
  - 点击 `⇅` 按钮展开 `TransfersPopoverView` 快速查看活跃与近期传输、暂停/恢复、取消、重试或切换到底部完整队列与协议日志抽屉。
- **原生 `NSOutlineView` 三列树形浏览器与 Places 快捷栏**：
  - 列表模式升级为原生 AppKit `NSOutlineView`（`OutlineFileTableView`：Name / Size / Date Modified 三列），支持文件夹展开三角懒加载子目录、多行选择、拖拽上传下载与键盘导航。
  - 每个窗格配备 28pt 紧凑头栏与可切换的 Places 常用位置栏（`PaneHeaderAndPlacesView`）。
- **高密度 Server Outline、Bonjour 局域网发现与非秘密连接历史**：
  - 未连接启动台（`ServersLaunchpadView`）重构为 Transmit 5 风格的高密度 Server Outline，集成内联 Quick Connect、Bonjour 局域网服务发现（`BonjourServerDiscovery`：`_sftp-ssh._tcp`、`_ftp._tcp`、`_webdav._tcp`）、仅保存非秘密字段的 `ConnectionHistoryStore`（严禁写入密码或密钥，拒绝符号链接）及 28pt 底部栏。
- **断点续传 0 字节暂存清理**：
  - `ResumeTransferStore.cleanupOrphanedZeroByteStagingFiles` 自动识别并清理无活动断点记录的孤立 0 字节 `.aethertransfer-resume-*.part` 暂存文件。

## 已完成对齐（v0.3.0 深度对齐）

- **FTP 高级连接选项与原始命令控制台**：
  - **FTP Active / Passive 模式与传输模式**：支持切换 Passive / Active（`CURLOPT_FTPPORT`）模式、连接超时配置（`connectTimeoutSeconds`），以及按全局/单连接配置的 `TransferMode`（`Automatic` 按 ASCII 扩展名自动判定、`ASCII`、`Binary`，断点续传窗口自动保持二进制字节偏移一致性）。
  - **Raw FTP / SFTP Command Console**：内置原始命令控制台（`RawCommandSheet`），通过 `RemoteClient.sendRawCommand` / `at_perform_raw` 在后台执行 FTP（`SYST`、`FEAT` 等）与 SFTP 命令，严格拦截 `\0` / `\r` / `\n` 控制字符注入并用 `TranscriptRedactor` 脱敏输出。
- **S3 服务商预设、桶列表发现与 AWS STS 临时凭据**：
  - **S3 Provider Presets**：内置 Amazon S3、Amazon S3 (IAM Role / STS)、Cloudflare R2、MinIO / 兼容 S3、DreamObjects、Wasabi 与 DigitalOcean Spaces 预设（自动填充默认端点与 Path-Style）。
  - **S3 `ListBuckets` 与 AWS STS `AssumeRole`**：支持留空 Bucket 自动列举账户下所有存储桶（`GET /`）；支持配置 IAM Role ARN、External ID、自定义 STS 端点与 MFA 验证码弹窗，通过 `AWSSTSClient` SigV4 调用 `AssumeRole` 获取临时 `AccessKeyId` / `SecretAccessKey` / `X-Amz-Security-Token` 会话凭据而不改动持久化密钥。
- **跨客户端书签导入器与安全 Zip 解压**：
  - **Bookmark Importers**：支持一键扫描并导入 FileZilla XML、Cyberduck `.duck`（XML 与二进制 Plist）、Transmit Favorites / `.inetloc`、`~/.ssh/config` 与 `~/.aws/config` + `~/.aws/credentials`，并安全写入系统 Keychain。
  - **安全 Zip 解压**：支持本地 `.zip` 安全解压（`ArchiveHelper.extractZip`），在解压前预扫描条目并拒绝 `..` 路径穿越（Zip-Slip）与符号链接逃逸。
- **内置编辑器查找替换与多字符编码**：
  - 支持在内置编辑器中按 `⌘F` 展开查找与替换栏（单次替换 / 全部替换），并支持切换 **UTF-8、UTF-16、ISO-8859-1（ISO Latin 1）与 GB18030** 字符编码读写文件。
- **高级目录同步、偏好设置、视图选项与操作守护**：
  - **SyncOptions 与 CSV 报告**：支持时间偏移补偿（Time Offset）与自动时间差估算（`estimateTimeOffset`）、仅同步最近 N 秒/分钟内修改（`modifiedWithinSeconds`）、跟随符号链接（`followSymlinks`）、只模拟不执行的干跑模式（`simulateOnly`）以及 RFC-4180 CSV 同步报告导出（`SyncPlan.exportReportCSV`）。
  - **Files & Editors 偏好设置与视图选项**：新增 `FilesPreferencesStore`（双击行为、默认外部编辑器、按文件扩展名指定自定义编辑器、删除前确认、默认传输模式、完成通知与提示音）与 `ViewOptionsPopover`（`⌘J` 图标大小、间距、列表列与字号调节）。
  - **守护与菜单快捷键**：新增活跃传输关闭窗口/断开连接守护提醒，以及完整对齐 macOS 原生菜单栏快捷键（`AppMenus`）。

## 已完成对齐（v0.2.0）

- **全协议传输引擎（10 种协议模式 / 8 大协议家族）**：
  - **传统与安全文件协议**：FTP、隐式 FTPS（Implicit TLS，端口 990）、**显式 FTPS（Explicit `AUTH TLS`，端口 21）**、SFTP（基于 `libcurl` + `libssh2`，支持符号链接创建、POSIX 权限修改与 `SHA-256` 主机密钥指纹首次核对及变更拒绝）。
  - **WebDAV 与对象存储**：**WebDAV / WebDAV HTTPS**（RFC 4918 `PROPFIND`、`GET`、`PUT`、`MKCOL`、`MOVE`、`DELETE`、`HEAD`）、**Amazon S3 / Cloudflare R2 / MinIO**（原生 `CryptoKit` AWS Signature V4、Virtual-Hosted 与 Path-Style 寻址、`ListObjectsV2` 分页、分段上传 Multipart Upload、对象元数据编辑与 Presigned URL 临时签名链接）、**Backblaze B2 Native API**（`b2_authorize_account`、分页列表、SHA-1 校验上传、范围下载、复制与临时授权链接）、**Microsoft Azure Blob**（`SharedKey` HMAC 签名、容器列表、BlockBlob 上传、元数据与 SAS 签名链接）、**OpenStack Swift**（v1.0 Auth 令牌、JSON 列表、`X-Copy-From` 复制与临时签名 URL）。
- **多形态浏览器、分栏与双栏来源切换**：
  - 四种文件视图模式：**列表（List，可选权限列）**、**级联分栏（Cascading Miller Columns）**、**缩略图网格（Thumbnail Grid，可调缩放与异步降采样缩略图）**、**画廊预览分栏（Gallery Split）**。
  - **聚焦模式（Focus Mode）**：支持仅左侧、双栏、仅右侧三种布局；**双栏来源切换**支持本地 ⇄ 远程、**本地 ⇄ 本地（Local ⇄ Local）** 与 **远程 ⇄ 远程（Server ⇄ Server）** 跨连接传输。
  - 多标签页工作区与独立会话快照、可交互面包屑路径栏、历史后退/前进、多维排序、实时搜索、隐藏文件开关、Quick Look 预览与 Finder 原生双向拖放。
- **服务器启动台、文件夹关联与常用位置**：
  - **Servers Launchpad**：服务器卡片/列表快速入口、分组与搜索、**颜色标签筛选（ServerColorTag）**、**文件夹关联（Folder Linking：`linkedLocalPath` 连接即自动切换本地目录）**、书签 JSON 导入导出与 macOS Keychain 凭据存储。
  - **常用位置（Custom Places）**：支持系统常用文件夹与用户自定义钉选本地/远程常用路径，并支持向常用位置直接拖放上传或下载。
- **三标签页文件检查器（3-Tab File Inspector `⌘I`）**：
  - **常规（General）**：文件类型、路径、修改时间、本地/远程**文件夹大小汇总计算（Folder Size）**，以及分块流式（64 KiB）**SHA-256 / MD5 校验和**计算。
  - **权限（Permissions）**：交互式 POSIX 权限矩阵、八进制输入与**递归修改权限（Recursive Chmod）**。
  - **云端与链接（Cloud / URLs）**：S3 / R2、Backblaze B2、Azure Blob、OpenStack Swift 对象 `Content-Type` / 自定义元数据读写，以及按有效期生成与一键复制 Presigned / SAS 临时签名链接。
- **文件规则引擎与 ASCII 扩展名**：
  - **Skip Rules 规则引擎（`FileRulesStore`）**：支持按文件名、扩展名、路径、字节大小、修改日期组合谓词规则（全部/任一/均不满足；支持通配符 Glob），作用于文件浏览器、队列传输或目录同步过滤。
  - **ASCII 文本扩展名编辑器（`AsciiFileExtensions`）**：可自定义纯文本/ASCII 识别扩展名并随时恢复默认列表。
- **传输队列与脱敏协议日志抽屉**：
  - 底部双标签抽屉：**传输队列**（状态筛选、置顶 `Move to Top`、一键重试全部失败 `Retry All Failed`、并发 1~10、暂停/恢复、取消、速度限制、实时剩余时间 ETA、上传后自动复制链接、`Merge` 合并文件夹/覆盖/跳过/保留两者冲突策略、`.aetherresume` 断点续传、Dock 角标）与 **协议日志（Transcript）**。
  - **Transcript Logger**：按连接/命令/响应/传输/同步/错误分类记录，内置 `TranscriptRedactor` 严格脱敏密码、口令、Token、签名查询参数、Authorization 头与 URL userinfo，支持搜索、复制与 `NSSavePanel` 脱敏导出。
- **文件夹同步**：
  - 本地 ⇄ 远程单向/双向对比预览，按大小与修改时间比较，集成 `FileRulesStore` 跳过规则与 `.DS_Store` / `.git` / `node_modules` 等 Glob 过滤，支持逐项勾选、Markdown 同步报告导出，以及默认不删除远程多余文件的安全保护。
- **Droplets 闪电上传微应用与 URL Scheme**：
  - **Droplets 导出**：将指定服务器配置与远程目标路径导出为独立 Finder `.app` 上传小工具（`DropletExporter`），拖入文件即自动拉起队列上传。
  - **URL Scheme**：注册 `aethertransfer://`、`sftp://`、`ftp://`、`ftps://`（不含明文持久化凭据），支持外部唤起连接或触发上传。
- **SSH 密钥管理、Known Hosts 与外部编辑联动**：
  - 解析导入 `~/.ssh/config` 主机配置、SSH Agent 免密认证（`CURLSSH_AUTH_AGENT`）、内置 **SSH 密钥管理器（`Ed25519` / `RSA-4096` 生成与公钥复制）** 与 **Known Hosts 管理（`KnownHostsManager`）**。
  - 内置单文件编辑器与 **外部编辑器实时保存自动回传（`ExternalEditorManager`）**，支持 **ApexTerm 优先与 `Terminal.app` 回退** 在当前路径或远程会话打开终端。
- **加密配置同步、菜单栏微件与安全更新**：
  - **零知识加密书签保险箱（`.aethersync`）**：使用 `HKDF-SHA256` + `AES-GCM-256` 导出与导入加密书签配置。
  - **菜单栏微件（`MenuBarExtra` Droplet）**：实时展示活跃任务与 ETA、快捷复制上次上传链接、拖拽触发上传与快速导出 Droplet。
  - **应用内更新（`AutoUpdater`）**：检查 `appcast.json`、流式下载并核对 SHA-256 与 Apple 代码签名后原子替换重启，支持中英双语实时切换。

## 后续待办（需第三方 OAuth 应用凭据的消费级云盘）

- 消费级 OAuth 专有云盘协议：**Box、Dropbox、Google Drive、Microsoft OneDrive**（需向各平台注册独立第三方 OAuth 客户端凭据并通过线上账号授权流程验收，当前版本未包含）。

## 实施顺序

1. 原生工程、GitHub 规范、官网开发中入口、FTP/SFTP 协议与安全基础。（已完成）
2. 双栏与任务队列、递归/冲突/续传/编辑/文件管理的完整核心工作流。（已完成）
3. 全协议引擎（WebDAV/S3/R2/B2/Azure/Swift/Explicit FTPS）、Miller 分栏/画廊/聚焦模式、Servers Launchpad、三标签检查器、规则引擎、脱敏日志、Droplets 与 `.aethersync`。（已完成 `v0.2.0`）
4. 深度工作流对齐：FTP Active/Passive & ASCII/Binary、Raw FTP/SFTP 控制台、S3 预设 / `ListBuckets` / AWS STS `AssumeRole` + MFA、跨客户端书签导入、防 Zip-Slip 解压、编辑器查找替换与多编码、高级同步（时差补偿/干跑/CSV）、Files 偏好设置、View Options、断连守护与菜单快捷键。（已完成 `v0.3.0`）
5. Transmit 5 界面重塑与原生架构对齐：零侧边栏 38pt 统一标题栏标签页与四枚单色工具按钮、原生 `NSOutlineView` 三列树形文件浏览器、28pt 窗格头栏与 Places 栏、高密度 Server Outline（Bonjour + 连接历史）、`⇅` Transfers 弹出面板与 0 字节暂存清理。（已完成 `v0.4.0`）
6. Transmit 5 原生工作流深度补全：2×2 上传/下载冲突矩阵（含 Resume/Merge）、`CertificateInspector` TLS/SSH 指纹检查、DockSend 与自定义图标、标签页复制/命名样式、`Move To…`/访达显示、`24pt` 活动栏与独立传输/日志窗口。（已完成 `v0.5.0`）
7. Option C Glacier Light 图标、全局网络代理与 TCP Keep-Alive、规则化云上传请求头、非阻塞文件对比（`⌥⌘=`）、本地访达标签、`Open With`、`Share…` 与默认 FTP/SFTP 客户端设置。（已完成 `v0.6.0`）
8. Option 1 3D 航天飞机图标、应用内更新原子替换修复、本地/远程递归搜索（`⇧⌘F`）、语法高亮代码编辑器（行号与 `⌘L` 跳至行）、多窗口工作区（`⌘N`）、忽略规则传输、浏览器预览（`⌥⌘B`）/ Web URL、同步预设与 `aethertransfer://` 自动化 URL、服务器副本及启动行为设置。（已完成 `v0.7.0`）
9. 用户体验与 FTP 传输稳定性修复：单实例更新重启（`--replacing-pid`）、高填充 Option 1 3D 航天飞机图标优化、FTP/FTPS 上传兼容性增强（`SKIP_PASV_IP` / `EPSV->PASV` / ASCII 与续传大小修复 / `STOR` 回退）、密码显隐切换与右键复制连接信息。（已完成 `v0.7.1`）
10. Transmit 5 严格对齐收官：规则 `Kind` / `KB/MB/GB` / 相对时间与规则测试器、同步预览筛选与 `SyncSafetyAdvisor` 安全守卫、SSH 私钥导入（`0o600`）/ 指纹 / 删除、自定义服务器文件夹、清除历史、JSON / `.aethersync` 导出、快速连接协议记忆及多选复制路径（`⇧⌘C`）/ URL（`⌃⌘C`）。（已完成 `v0.8.0`）
11. 消费级 OAuth 云盘集成与真机账号长稳验收。（后续版本）

参考：
- https://help.panic.com/transmit/transmit5/features/
- https://help.panic.com/transmit/transmit5/protocols/
- https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
