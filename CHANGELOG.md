# Changelog

## [1.0.1] - 2026-12-28

- fix(security): switch `RemotePath.validate`, `InlineRenameHelper`, and `SSHKeyManager` control-character checks to `unicodeScalars` to block Swift CRLF grapheme-cluster bypasses; validate `RemoteClient.mkdir`/`remove` and `BatchRenamer` names; strip setuid/setgid/sticky bits and verify `S_IFREG` in `LocalFileCommit`; reject symlinks in `FileDiffEngine` (`O_NOFOLLOW|O_NONBLOCK`); escape unzip glob wildcards in `ArchiveHelper`; validate `EncryptedProfileSync` envelope version/salt; expand `TranscriptRedactor` for `X-Subject-Token` and JSON `Proxy-Authorization`; block extended secret query keys and invalid local paths in `AutomationURLRouter`; reject malformed proxy hosts in `NetworkProxyConfig`.
- fix(transfers): fix 0-byte resumable downloads/uploads, Keep-Both upload conflict checks, and empty checkpoint cleanup in `ResumableTransfer`; add concurrent `busy` guard and partial-file SHA-256 (`partialDigest`) integrity verification; add unpooled SFTP retry fallback for libcurl reused 0-byte `CURLE_TOO_MANY_REDIRECTS`; fix `TransferQueue` cancel race and operation cleanup; fix `WebDAVClient` `PROPFIND` double percent-decoding; fix `ArchiveHelper` >64 KiB pipe deadlock and atomic zip creation; fix `SyncEngine`, `SyncNavigation`, and `DragPathHelper` sibling prefix boundary matching and deepest-first sync deletion ordering.
- fix(app): lock target server client snapshots for queued transfers and built-in editor to prevent cross-server routing; isolate `OutlineFileTableView` state across servers and remove main-thread drag semaphore; move `SSHKeyManagerSheet` and local sync/zip operations off `@MainActor`; mark secret clipboard copies with `ConcealedType`/`TransientType` and confirmation prompts; add single-prompt batch delete (`deleteEntries`), scrollable `TitlebarTabStripView`, isolated Quick Look staging directories, child `Progress` aggregation for multi-file drags, accurate swapped-pane `StatusBarView`, `AutoUpdater` `.zip` SHA-256 line preference, `ftpes` URL scheme registration, and Swift 6 `.build/out` cleanup support in `scripts/clean_generated.py`.
- test(core,protocols): add `AuditSecurityAndEdgeCasesTests` (11 comprehensive security, protocol, concurrency, and boundary test suites) and real loopback SFTP overwrite/0-byte resumable integration tests in `ProtocolIntegrationTests`.

## [1.0.0] - 2026-12-05

- feat(icon): adopt Option A 3D Air-Freight Transit Case 1024x1024 transparent 1:1 cutout icon (`website_content/apps/aethertransfer/media/icon.png` -> `AppIcon.icns`).
- feat(pool): add persistent thread-safe libcurl session pool (`ATSessionPool` in `CTransfer.c` + `ConnectionSessionPool` in `ConnectionPool.swift`) with SHA-256 length-prefixed bucket keys isolating credentials, proxy settings, host keys, and protocol options, reusing only clean `CURLE_OK` non-cancelled handles while keeping TLS certificate verification and SFTP `CURLOPT_SSH_HOSTKEYFUNCTION` checks active.
- feat(cache): add bounded thread-safe LRU `DirectoryListingCache` (128 entries, 60s TTL, subtree invalidation) and coalesced `scheduleLocalRefresh` / `scheduleRemoteRefresh` scheduling in `Workspace.swift`.
- feat(browser): add Finder/Transmit-style Inline Rename (`InlineRenameHelper` with stem pre-selection on `Return`, validation, and `Escape` cancel) and `TypeAheadMatcher` rolling-buffer quick jump in `OutlineFileTableView`.
- feat(diagnostics): add `TransferErrorDiagnostics` mapping raw libcurl, SFTP, FTP, TLS, cloud storage, and filesystem errors into normalized `ErrorCategory` diagnoses with bilingual root-cause hints and `TranscriptRedactor.sanitize` protection across queue, workspace, and sheet errors.
- test(core,protocols): add `ConnectionPoolAndReliabilityTests` and `DirectoryCacheAndDiagnosticsTests`, expanding core XCTest and protocol integration coverage.

## [0.8.0] - 2026-12-04

- feat(rules): add `RuleField.kind` (`RuleFileKind` classification), `RuleSizeUnit` (`Bytes`/`KB`/`MB`/`GB`), relative date operators (`withinLast`/`notWithinLast` with `RuleDateUnit` days/weeks/months), and an inline Rule Tester (`inlineRuleTesterBar`) in `RulesSettingsView`.
- feat(sync): add `SyncPreviewFilter` category pills (`All`, `Uploads`, `Downloads`, `Deletions`, `Conflicts`, `Skipped`), `SyncSafetyAdvisor` pre-flight confirmation guards (blocking/warning on `/`, `/System`, `/Library`, `/Applications`, `/Users`, home root `>= 50` items, enabled deletions, and large changes `>= 50` items or `>= 500 MiB`), and live sync progress/summary reporting (`SyncPlan.summaryLine`).
- feat(keys): enhance `SSHKeyManager` & `SSHKeyManagerSheet` with `importKeyFile` (enforcing `0o600` via `O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW`, rejecting symlinks, `>64 KiB` files, and malformed private keys), SHA-256 fingerprint display, Copy Public Key, confirmation-gated Copy Private Key (no private key logging), and key deletion.
- feat(servers-copy): add `ServerFolderManager` custom server folder CRUD (create/rename/delete), Launchpad Clear History action, Export JSON (without passwords) vs encrypted `.aethersync` chooser, `QuickConnectPreferences` last-protocol memory, and multi-select Copy Path (`⇧⌘C`) & Copy URL (`⌃⌘C`) via `FileSelectionCopyFormatter` (stripping URL userinfo).
- test(core,integration): add `TransmitV8RulesTests`, `TransmitV8SyncSafetyTests`, `TransmitV8KeysAndCopyTests`, and `TransmitV8IntegrationTests`.

## [0.7.1] - 2026-12-03

- fix(updater): launch replacement `.app` with `--replacing-pid` and automatically terminate prior or stale peer instances in `AetherAppDelegate.applicationDidFinishLaunching` via `AutoUpdater.parseReplacingPID` and `AutoUpdater.shouldTerminatePeerInstance` so in-app updates keep exactly one running instance.
- feat(icon): refine high-fill frameless Option 1 3D shuttle icon (`website_content/apps/aethertransfer/media/icon.png`) for balanced macOS Dock visual weight.
- fix(ftp): harden FTP/FTPS uploads with `CURLOPT_FTP_SKIP_PASV_IP`, 30s `CURLOPT_FTP_RESPONSE_TIMEOUT`, `INFILESIZE_LARGE` suppression for ASCII and resumed uploads, automatic `EPSV` -> `PASV` fallback (`at_set_ftp_use_epsv`), and direct `STOR` fallback when `.part` staging or rename fails.
- feat(credentials): add `RevealableSecureField` password reveal toggle across server bookmark, quick connect, second pane, and network proxy editors.
- feat(launchpad): add right-click `复制连接信息` / `Copy Connection Info` and `复制连接信息（含密码）` / `Copy Connection Info (with Password)` via `ServerConnectionShareFormatter`.
- test(core,protocols): add `FTPUploadResilienceTests`, `ServerShareFormatterTests`, and expanded `AutoUpdaterTests` & `ProtocolIntegrationTests`.

## [0.7.0] - 2026-12-03

- feat(icon): adopt Option 1 3D isometric space shuttle 1024x1024 transparent RGBA continuous-squircle app icon (`website_content/apps/aethertransfer/media/icon.png` -> `AppIcon.icns`).
- fix(updater): fix in-app AutoUpdater hang during atomic swap by dismissing attached modal sheets before `NSApp.terminate`, adding `AutoUpdater.preflightInstallTarget` (App Translocation and write-permission checks with Reveal in Finder), staging onto the target filesystem via `ditto`, detaching the swap helper via `nohup` with PID-exit timeout guard and rollback, and adding real child-process end-to-end tests in `AutoUpdaterTests`.
- feat(search): add `RecursiveSearchEngine` (`searchLocal` with `Darwin.realpath` symlink-loop guard and `searchRemote` BFS with `maxDepth`/`maxResults`, wildcard glob/substring matching, size/modified-date filters, and cooperative cancellation) plus `RecursiveSearchSheet` (`⇧⌘F`).
- feat(editor): upgrade `QuickEditorSheet` to native AppKit `CodeEditorTextView` (`NSTextView` + `LineNumberRulerView` line numbers) powered by `CodeSyntaxHighlighter` (16 languages, 512 KB cap, non-backtracking regexes), Go to Line (`⌘L`), cursor line/column indicator, word-wrap toggle, and `⌘+`/`⌘-`/`⌘0` font zoom persisted in `FilesPreferencesStore`.
- feat(windows-prefs): add multi-window workspace support (`WindowGroup(id: "workspace-window", for: WindowLaunchRequest.self)`, `⌘N` New Window, `Move Tab to New Window`, `Open in New Window`), `StartupBehavior` settings (`Show Servers Launchpad`, `Open Last Local Folder`, `Auto-Connect Favorite`), and `Duplicate Server` (non-secret fields only).
- feat(workflows-automation): add `Transfer Without Rules`, `WebURLMapper` (`Preview in Browser` `⌥⌘B` / `Copy Web URL` rejecting non-HTTP(S) and URL userinfo), `Add Folder to Places` (`⌥⌘P`), `SyncPresetStore` preview-first presets, and `AutomationURLRouter` (`aethertransfer://sync|browse|search|download|connect` rejecting embedded userinfo and secret query parameters).
- test(core): add `RecursiveSearchTests`, `CodeEditorAndPrefsTests`, `TransmitV7AutomationTests`, and expanded `AutoUpdaterTests`.

## [0.6.0] - 2026-12-02

- feat(icon): adopt Option C Glacier Light 1024x1024 transparent RGBA continuous-squircle app icon (`website_content/apps/aethertransfer/media/icon.png` -> `AppIcon.icns`).
- feat(network): add `NetworkProxyConfig` (`HTTP`, `HTTPS`, `SOCKS4`, `SOCKS5`, `SOCKS5h` remote DNS, bypass host list, Keychain `ProxyCredentialStore` in `com.aethertransfer.proxy`) and TCP Keep-Alive (`CURLOPT_TCP_KEEPALIVE`, `CURLOPT_TCP_KEEPIDLE`, `CURLOPT_TCP_KEEPINTVL`) wired into `CTransfer` libcurl transfers and `URLSession`-based cloud clients (`ProxyURLSessionFactory` / `RemoteClient.urlSession()`).
- feat(cloud): add glob-based `CloudHeaderRule`, `CloudHeaderRuleStore`, and `CloudHeaderSanitizer` (RFC 9110 header name checks, CR/LF/NUL stripping, forbidden auth/signing/transport header blocking) wired into `S3Client`, `B2Client`, `AzureBlobClient`, and `SwiftStorageClient` uploads.
- feat(diff): add off-main-thread `FileDiffEngine` and `FileCompareSheet` (`⌥⌘=`, Compare with Opposite Pane or 2 selected files) with 2 MB size cap, line-by-line text diff, unified patch export, and binary SHA-256 fallback, cleaning temporary downloaded remote files automatically.
- feat(finder-actions): add local Finder Tags display and editing (`Tags >`), `Open With >` (`NSWorkspace.shared.urlsForApplications(toOpen:)` + `Other…`), native `Share…` (`NSSharingServicePicker`), and `Network & Cloud` settings tab with default `ftp://` / `sftp://` client registration.
- test(core): add `NetworkProxyTests` and `TransmitV6CoreTests` covering proxy/keep-alive wiring, Keychain credential storage, header sanitization, line/binary file diffing, and v0.6 settings integration.

## [0.5.0] - 2026-12-02

- feat(conflicts): add Transmit 5 2x2 granular `TransferConflictMatrix` (`FileConflictPolicy` including `.resume`/`.keepBoth`, `FolderConflictPolicy` including `.merge`, and `continueAfterError` queue error policy) in `ConflictPolicy.swift` and Settings -> Transfers.
- feat(security): add `CertificateInspector` and `CertificateDetailsSheet` (`Server -> Certificate Details…`) for non-blocking TLS certificate chain & SHA-256 fingerprint inspection and SFTP pinned SSH host key inspection.
- feat(tabs-dock): add `TabTitleStyle` (`Server` / `Folder` / `Server & Folder`) setting, tab context menu (`Duplicate Tab`, `Close Other Tabs`), bookmark `Open in New Tab`, custom `ServerIconPreset` icons, DockSend (`useDockSend` + `AetherAppDelegate` Dock drop handling), Launchpad `Arrange By` sorting, and inline connecting overlay with `Cancel`.
- feat(files-windows): add `Move To…` (`MoveItemsSheet`), local `Reveal in Finder (⌥⌘R)` & `Open with Default App`, slim 24pt `ActivityBarView` (`View -> Show Activity Bar`), split Transmit `StatusBarView` with item/selected byte totals, and detached `TransfersWindowView` & `TranscriptWindowView`.
- test(core): add `TransmitV5CoreTests` covering conflict matrix decisions, backwards-compatible `ServerProfile` icon/DockSend decoding, `TabSessionManager` tab duplication/close-others, and `CertificateInspector` SFTP/FTP checks.

## [0.4.0] - 2026-12-02

- feat(ui): redesign workspace to Transmit 5 zero-sidebar dual-pane chrome (`TitlebarChromeView`) with a 38pt unified compact titlebar (`.unifiedCompact`), integrated `TitlebarTabStripView`, and four monochrome trailing glyphs (`⇅` Transfers, `⚙️` Actions, `ⓘ` Inspector, `🔍` collapsible Search).
- feat(browser): replace file list with native AppKit `NSOutlineView` 3-column tree browser (`OutlineFileTableView`: Name / Size / Date Modified) supporting lazy folder disclosure expansion, multi-row drag-and-drop, and keyboard navigation, paired with a 28pt compact pane header and toggleable Places bar (`PaneHeaderAndPlacesView`).
- feat(launchpad): redesign `ServersLaunchpadView` into a high-density Transmit 5 Server Outline with inline Quick Connect, collapsible Bonjour Shared servers, non-secret Connection History, color tags, and a 28pt bottom action bar.
- feat(core): add `BonjourServerDiscovery` (`_sftp-ssh._tcp`, `_ftp._tcp`, `_webdav._tcp` via `NWBrowser`) and secret-free `ConnectionHistoryStore` (`history.json` with symlink rejection and deduplication).
- feat(transfers): add titlebar `TitlebarTransferButton` progress ring and `TransfersPopoverView` (`ActivityAndTranscriptView`) for quick active/recent task monitoring, pause/resume, cancel, and retry.
- fix(resume): add `ResumeTransferStore.cleanupOrphanedZeroByteStagingFiles` to clean up orphaned 0-byte `.aethertransfer-resume-*.part` staging files without active resume records, and prevent SwiftUI view-update focus publishing races.
- test(core): add `TransmitV4CoreTests` covering `ConnectionHistoryStore` persistence/deduplication/secret exclusion/symlink safety, `BonjourServerDiscovery` protocol mapping, and orphaned 0-byte staging cleanup.

## [0.3.0] - 2026-11-25

- feat(protocols): add FTP Active/Passive toggle (`CURLOPT_FTPPORT`), global/per-profile `TransferMode` (Automatic/ASCII/Binary), Raw FTP/SFTP Command Console (`RemoteClient.sendRawCommand` / `at_perform_raw`) with control-character rejection and `TranscriptRedactor` output sanitization, and custom `connectTimeoutSeconds`.
- feat(s3-sts): add `S3ProviderPreset` templates (AWS S3, AWS S3 IAM Role/STS, Cloudflare R2, MinIO, DreamObjects, Wasabi, DigitalOcean Spaces), S3 `ListBuckets` (`GET /`) bucket discovery, and `AWSSTSClient` SigV4 `AssumeRole` with External ID, custom STS endpoint, and MFA prompt issuing ephemeral `X-Amz-Security-Token` credentials.
- feat(importers-archive): add `BookmarkImporters` for FileZilla XML, Cyberduck `.duck` (XML/binary plist), Transmit Favorites/`.inetloc`, `~/.ssh/config`, and `~/.aws/{config,credentials}`, plus safe `ArchiveHelper.extractZip` with Zip-Slip and symlink-escape pre-scan rejection.
- feat(editor-sync-prefs): add built-in editor Find & Replace (`⌘F`) and multi-encoding support (UTF-8, UTF-16, ISO-8859-1, GB18030); expand `SyncOptions` with Time Offset + auto-detect, Modified-Within filter, Follow Symlinks, Simulate dry-run, and RFC-4180 CSV export (`SyncPlan.exportReportCSV`); add `FilesPreferencesStore` (per-extension custom editors, double-click action, delete confirmation, notifications/sounds), `ViewOptionsPopover` (`⌘J`), active-transfer close/disconnect guard, and complete macOS menu shortcuts.
- fix(ftp): ensure byte-offset resumed transfers (`offset != nil`) stay in binary mode so server and local offsets match even when `TransferMode.automatic` is active for text extensions.
- test(protocols): expand loopback `ProtocolIntegrationTests` (`scripts/protocol_fixtures.py`) with real FTP `SYST`/`FEAT` raw commands, FTP ASCII vs Binary transfers, S3 `ListBuckets`, and loopback AWS STS `AssumeRole` -> S3 `X-Amz-Security-Token` end-to-end verification (21 integration tests, 0 failures).

## [0.2.0] - 2026-11-25

- feat(protocols): add Explicit FTPS (`AUTH TLS`), WebDAV/WebDAVS (`PROPFIND`/`MKCOL`/`MOVE`/`DELETE`), Amazon S3 / Cloudflare R2 / MinIO (AWS SigV4, multipart upload, metadata, presigned URLs), Backblaze B2 Native API, Microsoft Azure Blob (`SharedKey` + SAS URLs), and OpenStack Swift (`X-Auth-Token` + temporary URLs).
- feat(browser): add cascading Miller Columns view (`MillerColumnBrowserView`), Gallery Split preview view (`GalleryPreviewCanvas`), resizable Thumbnail Grid with off-main-thread image downsampling, Focus Mode (Left Only / Dual Pane / Right Only), and Local⇄Local / Server⇄Server dual-pane source switching.
- feat(launchpad): add Servers Launchpad (`ServersLaunchpadView`) with server color tag filtering (`ServerColorTag`), Folder Linking (`linkedLocalPath`), and pinned Custom Places (`CustomPlacesStore`) supporting drag-and-drop.
- feat(inspector): upgrade File Inspector (`⌘I`) to a 3-tab panel (General with off-main-thread Folder Size and chunked SHA-256/MD5 checksums; Permissions with recursive chmod; Cloud / URLs with remote object metadata editing and configurable Presigned/SAS URL generation).
- feat(rules): add Transmit-style Skip Rules predicate builder (`FileRulesStore`) and customizable ASCII file extensions editor (`AsciiFileExtensions`) wired into browser filtering, directory sync, and transfers.
- feat(transcript): add categorized protocol Transcript drawer with strict `TranscriptRedactor` secret/userinfo/header sanitization, search/filter, copy, and sanitized file export, alongside queue state filters, Move to Top, Retry All Failed, live ETA, and copy-URL-after-upload.
- feat(automation): add Finder Droplet `.app` exporter (`DropletExporter`), URL scheme handling (`aethertransfer://`, `sftp://`, `ftp://`, `ftps://`), Menu Bar Droplet (`MenuBarExtra`) live queue & quick-copy actions, and `.aethersync` zero-knowledge encrypted bookmark vault (`HKDF-SHA256` + `AES-GCM-256`).
- feat(ssh-editor): add SSH Key Manager (`Ed25519` / `RSA-4096` generation), Known Hosts management (`KnownHostsManager`), `~/.ssh/config` import, SSH Agent auth, live External Editor save-back watching (`ExternalEditorManager`), and ApexTerm / `Terminal.app` integration.
- fix(s3): preserve trailing slashes in `S3Client` canonical URI signing paths via `URLComponents.path` so folder marker operations (`mkdir`, `copy`, `delete`) verify cleanly under AWS SigV4.
- test(protocols): expand local loopback integration suite across all 8 protocol families with ephemeral fixture CA TLS verification, plus comprehensive core unit and integration tests.

## [0.1.2] - 2026-11-04

- feat(icon): use the approved dark connection-bridge icon as the shared app and website master; generate all ICNS sizes from it.
- fix(ui): merge file-view commands into the native View menu instead of displaying two View menus.
- fix(tls): bundle CA roots and configure FTPS requests to use them, removing the Homebrew certificate-path dependency.
- fix(packaging): include license texts and Homebrew source formulas for the actual embedded dependency closure; refuse to overwrite a running output app.

## [0.1.1] - 2026-10-22

- fix(credentials): "Save credentials in macOS Keychain" now defaults to on; turning it off removes stored secrets; connecting a bookmark without a stored password asks for it (with an option to save) instead of connecting with an empty password; Keychain read errors are shown instead of being treated as "no password".
- feat(drag): drop onto a folder row (list or icon view) to upload or download into that folder; drag remote files and folders into Finder or other apps through file promises that download via the transfer queue and hand over only verified files; local items are offered as copies; multi-row drags in list view; dropping on the remote side while disconnected explains that a connection is needed.
- feat(transfer): uploads, downloads and local copies take a target directory and resolve conflicts against that directory's listing; local copies run off the main thread and never copy a folder into itself.
- feat(queue): `TransferQueueManager.enqueue(onFinish:)` reports the first terminal state of each task.

## [0.1.0] - 2026-10-21

- feat(icon): redesign the app icon as a macOS-grid light plate with a blue folder and embossed upload / download arrows, rendered by `scripts/create_icon.swift` at 1024 px.
- fix(updater): publish `appcast.json` and the update ZIP as GitHub Release assets and point the default feed to `releases/latest/download/appcast.json`, keeping the GitHub Releases API fallback.
- feat(updater): add zero-dependency native In-App Online Updater (`AutoUpdater`, `SoftwareUpdateSheet`, `SemanticVersion`, `UpdateManifest`) supporting automatic/manual update checks, GitHub Releases API dual-channel fallback, streaming in-app download with live progress, SHA-256 + `codesign` verification, and atomic `.app` bundle replacement with immediate relaunch.
- feat(settings): add native macOS Settings window (`⌘,`, `SettingsView`) for dynamic max concurrency (1-10), default conflict resolution policy, default local folder, interface language, and automatic update checks.
- feat(tabs): add per-tab remote session and directory listing snapshot cache (`TabStateSnapshot`) for instant tab switching without re-listing or dropping active sessions.
- feat(i18n): add bilingual (`zh-Hans` / `en`) localization engine (`L10n`, `AppLanguage`) with system language detection, live language switching in menu bar, and VoiceOver accessibility labels.
- feat(throttle): wire `TransferQueueManager.speedLimitBytesPerSec` down to `CTransfer` (`at_set_speed_limit`, `CURLOPT_MAX_SEND_SPEED_LARGE`, `CURLOPT_MAX_RECV_SPEED_LARGE`) for real bandwidth throttling.
- feat(bookmarks): add in-place server bookmark editing (`ConnectionView` edit mode with Keychain credential prefill) alongside JSON export/import.
- feat(security): harden `Workspace.openTerminal` with `ShellEscape` single-quote and AppleScript escaping, embed Hardened Runtime `Entitlements.plist` (`com.apple.security.automation.apple-events`) and `NSAppleEventsUsageDescription`, and route recursive directory transfers through `ResumableTransfer`.
- feat(release): upgrade `scripts/build_app.sh` to generate `AppIcon.icns`, sign with Developer ID Application (Hardened Runtime + Entitlements), support automated `notarytool` + `stapler` notarization, and output `AetherTransfer-0.1.0-arm64.dmg`, `AetherTransfer-0.1.0-arm64.zip`, `SHA256SUMS.txt`, and `appcast.json`.
- feat(resume): add byte-range resumable transfers (`ResumableTransfer`, `ResumeTransferStore`, `LocalFileCommit`) with atomic Darwin `renamex_np`, SHA-256 fingerprinting, source/target tampering protection, and CTransfer `CURLOPT_RESUME_FROM_LARGE` windowed transfer support.
- feat(sync-nav): add Transmit-style synchronized browsing (`SyncNavigationManager`) to mirror directory navigation between local and remote panes.
- feat(archive): add Compress and Upload action (`ArchiveHelper`) to compress local selections into zip archives on the fly and upload directly.
- feat(queue): add queue pause and resume controls, and live macOS Dock badge counter.
- feat(sync): add Transmit-style directory synchronization and difference engine (`SyncEngine`, `SyncPlan`, `SyncSheet`) supporting local-to-remote, remote-to-local, bidirectional sync, rule customization, and safe-by-default orphan preservation.
- feat(preview): add spacebar Quick Look preview (`.quickLookPreview`, toolbar button, context menu) with automatic remote download caching.
- feat(drag-drop): add Finder and pane drag-and-drop support (`.dropDestination`, `.draggable`) for uploading and downloading files.
- feat(throttle): add bandwidth throttling and speed limiter presets (500 KB/s - 10 MB/s, Unlimited) in `TransferQueueManager` and Activity Queue Drawer.
- feat(bookmarks): add server bookmark backup and JSON interchange (`ServerProfile.exportJSON`, `ServerProfile.importJSON`).
- feat(tabs): add Transmit-style multi-tab workspace sessions (`TabSessionManager`, ⌘T, ⌘W) with independent local/remote paths and server connections.
- feat(permissions): add POSIX permissions parser, octal formatter, and interactive chmod editor in File Inspector.
- feat(rename): add Transmit-style batch renamer with text replace, prefix/suffix, sequence numbering rules, and live conflict detection.
- feat(editor): add built-in quick text/code editor (`QuickEditorSheet`) supporting viewing and remote save-back (⌘S).
- feat(terminal): add "Open in Terminal" action for both local directories and remote SSH server sessions.
- feat(transfer): add recursive directory upload and download support.
- feat(nav): add navigation history (back/forward) and interactive breadcrumb path bar.
- feat(conflict): implement conflict resolution strategy (overwrite, skip, keep both with auto-rename).
- feat(sort): support multi-column sorting (name, size, date, kind) and list/grid view switching.
- feat(profile): support server bookmark grouping and system Places navigation.
- feat(ui): align interface to macOS 26/27 Liquid Glass design specification with native materials, Transmit-style file inspector (⌘I), and real-time activity queue drawer.
- test: add 49 comprehensive TDD unit tests and 7 real FTP/SFTP protocol integration tests.
