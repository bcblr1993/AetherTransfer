# AetherTransfer

为 Apple 芯片打造的原生 macOS 文件传输工作台。全面覆盖传统协议与对象存储，在原生 Liquid Glass 界面中提供双栏/分栏浏览、任务调度、目录同步、检查器校验与自动化上传工作流。

**状态：v1.0.0（旗舰正式版：Option A 3D 航空货运箱图标、持久化线程安全 libcurl 会话池、有界 LRU 目录缓存与合并刷新、内联重命名与 Type-Ahead 快速跳转、脱敏双语传输错误诊断）。** [下载](https://github.com/bcblr1993/AetherTransfer/releases/latest) · [官网](https://www.aethernative.com/apps/aethertransfer/) · [对齐矩阵](docs/transmit-parity.md) · [首版范围](docs/first-version.md)

支持 **SFTP、隐式 FTPS、显式 FTPS (`AUTH TLS`)、FTP（Active/Passive、EPSV 自动回退 PASV、直传 STOR 回退与 ASCII/Binary/Auto）、WebDAV / WebDAV HTTPS、Amazon S3（含服务商预设、`ListBuckets` 与 AWS STS `AssumeRole` + MFA）/ Cloudflare R2 / MinIO、Backblaze B2、Microsoft Azure Blob、OpenStack Swift**。采用 Option A 3D 航空货运箱 1024px 1:1 透明抠图图标与零侧边栏双栏多窗口工作区（支持 `⌘N` 新建窗口、标签页移至新窗口及启动行为配置），配备 38pt 统一紧凑标题栏（标签页命名样式、右键复制/关闭其他标签页、传输进度环 `⇅` Transfers 弹出面板与独立窗口、操作 `⚙️`、检查器 `ⓘ`、搜索 `🔍`）、原生 `NSOutlineView` 三列树形文件浏览器（懒加载目录展开、Finder/Transmit 风格 `Return` 内联重命名与主干预选、`TypeAheadMatcher` 键入快速跳转、本地访达标签圆点与编辑、打开方式、原生共享 `Share…`、添加到常用位置 `⌥⌘P`、浏览器预览 `⌥⌘B` / 复制 Web URL、多选复制路径 `⇧⌘C` 与复制 URL `⌃⌘C`、忽略规则传输、移动至…、访达显示 `⌥⌘R`）、有界 LRU `DirectoryListingCache` 与防抖合并刷新调度、底层持久化线程安全 `ATSessionPool` + `ConnectionSessionPool` libcurl 会话池（SHA-256 隔离键并持续强制 TLS/SSH 主机密钥校验）、`TransferErrorDiagnostics` 脱敏双语根因错误诊断、本地与远程递归文件搜索（`⇧⌘F`）、28pt 紧凑窗格头栏与 Places 快捷栏、高密度 Server Outline 启动台（自定义服务器文件夹增删改、清除历史、纯 JSON 无密码或加密 `.aethersync` 导出选择、快速连接最后协议记忆、自定义服务器图标、排列方式、创建副本、密码显隐切换、右键复制连接信息（含可选密码）、DockSend、Bonjour 局域网发现与非秘密连接历史）、全局网络代理（HTTP / HTTPS / SOCKS4 / SOCKS5 / SOCKS5h + Keychain 凭据与密码显隐切换）与 TCP Keep-Alive、规则化云存储自定义上传请求头、非阻塞逐行/二进制文件对比面板（`⌥⌘=`）、系统默认 FTP/SFTP 客户端设置、上传/下载 2×2 冲突行为矩阵与出错继续、`CertificateInspector` TLS/SSH 证书指纹检查、24pt 活动栏与分栏状态栏、级联 Miller 分栏 / 缩略图网格 / 画廊预览视图与 View Options（`⌘J`）、Raw FTP/SFTP 命令控制台、FileZilla / Cyberduck / Transmit / SSH / AWS 书签导入器、防 Zip-Slip 解压、内置 16 语言语法高亮代码编辑器（行号栏、跳至行 `⌘L`、查找替换 `⌘F` 与多编码 UTF-8 / UTF-16 / ISO-8859-1 / GB18030）、高级目录同步（预览分类筛选胶囊、`SyncSafetyAdvisor` 安全确认守卫、实时进度汇总、同步预设、时差补偿/最近修改/跟随符号链接/干跑模拟/CSV 导出）、三标签文件检查器、增强规则过滤引擎（`Kind` 分类、`KB/MB/GB` 单位、相对时间谓词、内联 Rule Tester 与 ASCII 扩展名）、脱敏协议日志、Finder Droplets 与 `aethertransfer://` 自动化 URL 路由、SSH 密钥管理器（`Ed25519` / `RSA-4096` 生成、`0o600` 私钥导入、SHA-256 指纹、复制公私钥与删除）与 Known Hosts、按扩展名自定义外部编辑器与保存自动回传、`.aethersync` 零知识加密书签保险箱、菜单栏微件、活跃传输关闭/断连守护、0 字节断点暂存清理与单实例 `--replacing-pid` 脱离父进程原子替换的安全应用内更新。需第三方 OAuth 应用凭据的消费级网盘（Box、Dropbox、Google Drive、OneDrive）暂不包含。

## 开发

要求 Apple Silicon、macOS 26+、Xcode 26+ / Swift 6。开发环境使用 Homebrew libcurl（带 SFTP 后端）：

```sh
brew install curl
./scripts/test_core.sh
./scripts/test_protocols.sh
swift run AetherTransfer
```

`scripts/build_app.sh` 生成独立 arm64 `.app`、DMG、ZIP、`SHA256SUMS.txt` 与 `appcast.json`，并嵌入动态依赖、TLS 根证书与第三方许可证；用户安装包不依赖 Homebrew。设置 `NOTARY_PROFILE` 后自动提交 Apple 公证并装订票据，发布流程见 [docs/release.md](docs/release.md)。

## 产品分工

AetherTransfer 专注文件管理与传输；ApexTerm 专注 SSH 终端与运维（支持从当前路径或远程会话联动打开终端）。无追踪、无云端账号要求，凭据保存在系统 Keychain。

## 贡献与安全

见 [贡献规范](CONTRIBUTING.md)、[安全报告](SECURITY.md)、[第三方声明](THIRD_PARTY_NOTICES.md)。请勿在 Issue 中上传密码、私钥、真实服务器配置或未脱敏日志。
