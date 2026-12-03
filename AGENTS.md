# AetherTransfer 开发规范

原生 Apple Silicon macOS 文件传输客户端，Swift 6 + SwiftUI / AppKit。

- 先读现有实现，保持修改范围明确。不得提交服务器凭据、主机地址、私钥或测试生成文件。
- 首版 v0.1.0 范围以 `docs/first-version.md` 为准；不以空界面或 mock 传输代替真实协议验收。
- 网络与文件 IO 离开主线程；有界缓冲；任务必须可取消。取消或失败不得把部分文件报告为成功。
- SFTP 必须验证主机密钥，首次连接让用户核对指纹；密钥变化拒绝连接。TLS 必须验证证书。
- 密码和密钥口令存入 Keychain；连接资料只保存非秘密字段。日志不得包含凭据或 URL userinfo。
- 删除与覆盖必须由用户具体操作触发；同步先预览，不默认删除远程文件。
- 唯一当前生产依赖为 libcurl（其 SFTP 后端 libssh2）；添加依赖前说明用途、许可证和打包方式。
- 提交采用 Conventional Commits；PR 说明行为、验证和剩余限制。新功能在 `feat/*` 分支。
- 门禁：`swift test`、`swift build -c release`、真实 FTP/SFTP 集成测试、运行界面检查。
- 官网产品内容在 `website_content/apps/aethertransfer/`，同步只改对应目录。未发布时标记 dev，无虚构下载或性能指标。
- Release 另需 arm64 独立打包、依赖嵌入、Developer ID 签名、公证、校验和、公开下载验证。

## 每次发布后的磁盘清理（必须执行）
- 构建前检查本项目产物占用及磁盘可用空间；空间不足先清理已确认可删除的旧产物，不能继续堆积。
- 每次新版本发布并完成适用平台的签名公证、官网更新、应用内升级与功能验收后，必须清理本项目之前版本遗留的可再生成构建产物、测试临时文件以及之前版本安装包，不能只发布不收尾，防止持续占用导致磁盘溢出。
- 清理范围包括已确认归属本项目且不再使用的旧预览包、解包后的旧测试 App、旧构建中间产物（`.build/`、`outputs/AetherTransfer.app`、`outputs/dmg_staging`、`outputs/AppIcon.iconset`、`outputs/icon_master.png`）、临时 DMG 挂载目录、重复下载和解压副本、测试夹具（`/tmp/verify-*`、`/tmp/upgrade-test-*`、`/tmp/AetherTransferVerify`）、测试进程、VM 内对应临时文件，以及**本地所有之前版本的安装包（`outputs/AetherTransfer-<old>-arm64.{dmg,zip}`）**。测试产生的偏好设置须恢复，临时挂载须卸载。仍在使用的构建和其他任务的环境不得清理。
- 清理前必须列出具体路径并检查实际内容、归属及用途，记录占用；禁止仅凭名称、版本号或宽泛通配符递归删除。用户已授权上述明确的项目构建、测试临时文件及旧版安装包清理，无需逐次重复确认；归属或保留需求不明确的文件先确认。
- **保留**：源码、Git 历史、签名与公证记录、必要的验收报告和发布截图，以及**仅当前最新正式版本**的本地安装包（`outputs/AetherTransfer-<latest>-arm64.{dmg,zip}`、`SHA256SUMS.txt`、`appcast.json`）；历版历史安装包以 GitHub Releases 为永久归档，不再在本地 `outputs/` 堆积。签名密钥、凭据、用户数据和其他项目文件禁止清理。
- **必须执行**：应用内升级验收所需的上一正式版本基线仅保留到升级测试通过；验收完成后，必须执行 `python3 scripts/clean_generated.py post-release <VERSION>`（或等价逐项校验清理）清理 `.build/`、未打包的 `.app` 中间产物及所有本地之前版本安装包（`outputs/AetherTransfer-<old>-arm64.{dmg,zip}`），并重算校验当前版本 `outputs/SHA256SUMS.txt`。
- 发布收尾必须验证当前版本保留产物可用、临时挂载已卸载、测试进程已退出、VM 环境已恢复，并报告清理路径、实际释放空间及当前磁盘剩余空间。未完成清理及验证，不得宣称发布流程全部完成。项目发布清理授权不改变应用面向用户的清理确认与安全规则。
