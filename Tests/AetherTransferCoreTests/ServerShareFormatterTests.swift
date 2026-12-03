import XCTest
@testable import AetherTransferCore

final class ServerShareFormatterTests: XCTestCase {
    private var previousLanguage: AppLanguage = .system

    override func setUp() {
        super.setUp()
        previousLanguage = L10n.currentPreference
        L10n.currentPreference = .en
    }

    override func tearDown() {
        L10n.currentPreference = previousLanguage
        super.tearDown()
    }

    func testFormatSFTPRedactedAndWithPassword() {
        let profile = ServerProfile(
            name: "Prod App",
            host: "app.example.com",
            port: 2222,
            username: "deploy",
            protocolKind: .sftp,
            initialPath: "/srv/www",
            privateKeyPath: "/Users/alice/.ssh/id_ed25519",
            useSSHAgent: true
        )

        let redacted = ServerConnectionShareFormatter.format(profile)
        XCTAssertTrue(redacted.contains("Name: Prod App"))
        XCTAssertTrue(redacted.contains("Protocol: SFTP"))
        XCTAssertTrue(redacted.contains("Host: app.example.com"))
        XCTAssertTrue(redacted.contains("Port: 2222"))
        XCTAssertTrue(redacted.contains("Username: deploy"))
        XCTAssertTrue(redacted.contains("Authentication: SSH Agent"))
        XCTAssertTrue(redacted.contains("Private Key: /Users/alice/.ssh/id_ed25519"))
        XCTAssertTrue(redacted.contains("Initial Path: /srv/www"))
        XCTAssertTrue(redacted.contains("Connection URL: sftp://deploy@app.example.com:2222/srv/www"))
        XCTAssertFalse(redacted.contains("Password:"))

        let emptyPassword = ServerConnectionShareFormatter.format(profile, password: "")
        XCTAssertEqual(emptyPassword, redacted)

        let withPassword = ServerConnectionShareFormatter.format(profile, password: "sftp-secret-pw")
        XCTAssertTrue(withPassword.contains("Password: sftp-secret-pw"))
        XCTAssertTrue(withPassword.contains("Connection URL: sftp://deploy@app.example.com:2222/srv/www"))
        XCTAssertFalse(withPassword.contains("deploy:sftp-secret-pw@"))
    }

    func testFormatFTPPassiveAndActiveModes() {
        let passiveFTP = ServerProfile(
            name: "Legacy FTP",
            host: "ftp.example.com",
            port: 21,
            username: "ftpuser",
            protocolKind: .ftp,
            initialPath: "/pub",
            ftpPassiveMode: true
        )
        let passiveText = ServerConnectionShareFormatter.format(passiveFTP)
        XCTAssertTrue(passiveText.contains("Protocol: FTP (Passive (PASV))"))
        XCTAssertTrue(passiveText.contains("Connection URL: ftp://ftpuser@ftp.example.com:21/pub"))
        XCTAssertFalse(passiveText.contains("Password:"))

        let activeFTPS = ServerProfile(
            name: "Active FTPS",
            host: "ftps.example.com",
            port: 990,
            username: "secureuser",
            protocolKind: .ftps,
            initialPath: "/",
            ftpPassiveMode: false
        )
        let activeText = ServerConnectionShareFormatter.format(activeFTPS, password: "ftps-pass")
        XCTAssertTrue(activeText.contains("Protocol: FTPS (Active (PORT))"))
        XCTAssertTrue(activeText.contains("Connection URL: ftps://secureuser@ftps.example.com:990/"))
        XCTAssertTrue(activeText.contains("Password: ftps-pass"))
        XCTAssertFalse(activeText.contains("secureuser:ftps-pass@"))
    }

    func testFormatWebDAVAndWebDAVS() {
        let dav = ServerProfile(
            name: "DAV Share",
            host: "dav.example.com",
            port: 8080,
            username: "alice",
            protocolKind: .webdav,
            initialPath: "/remote.php/dav"
        )
        let davText = ServerConnectionShareFormatter.format(dav)
        XCTAssertTrue(davText.contains("Protocol: WebDAV"))
        XCTAssertTrue(davText.contains("Connection URL: http://alice@dav.example.com:8080/remote.php/dav"))
        XCTAssertFalse(davText.contains("Password:"))

        let davs = ServerProfile(
            name: "Secure DAV",
            host: "davs.example.com",
            port: 443,
            username: "bob",
            protocolKind: .webdavs,
            initialPath: "/files"
        )
        let davsText = ServerConnectionShareFormatter.format(davs, password: "dav-secret")
        XCTAssertTrue(davsText.contains("Protocol: WebDAV HTTPS"))
        XCTAssertTrue(davsText.contains("Connection URL: https://bob@davs.example.com:443/files"))
        XCTAssertTrue(davsText.contains("Password: dav-secret"))
    }

    func testFormatS3() {
        let s3Profile = ServerProfile(
            name: "Assets S3",
            host: "",
            port: 443,
            username: "AKIAEXAMPLE123",
            protocolKind: .s3,
            initialPath: "/releases",
            s3Bucket: "prod-assets",
            s3Region: "us-west-2",
            s3PathStyle: true
        )

        let redacted = ServerConnectionShareFormatter.format(s3Profile)
        XCTAssertTrue(redacted.contains("Name: Assets S3"))
        XCTAssertTrue(redacted.contains("Protocol: S3 / R2"))
        XCTAssertTrue(redacted.contains("Host: s3.us-west-2.amazonaws.com"))
        XCTAssertTrue(redacted.contains("Port: 443"))
        XCTAssertTrue(redacted.contains("Username (Access Key ID): AKIAEXAMPLE123"))
        XCTAssertTrue(redacted.contains("Bucket: prod-assets"))
        XCTAssertTrue(redacted.contains("Region: us-west-2"))
        XCTAssertTrue(redacted.contains("Addressing: Path-Style"))
        XCTAssertTrue(redacted.contains("Connection URL: https://s3.us-west-2.amazonaws.com:443/prod-assets/releases"))
        XCTAssertFalse(redacted.contains("Secret Access Key:"))

        let withSecret = ServerConnectionShareFormatter.format(s3Profile, password: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
        XCTAssertTrue(withSecret.contains("Secret Access Key: wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"))
        XCTAssertFalse(withSecret.contains("wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY@"))
    }

    func testFormatBackblazeB2() {
        let b2Profile = ServerProfile(
            name: "B2 Backups",
            host: "",
            port: 443,
            username: "004keyid123",
            protocolKind: .b2,
            initialPath: "/nightly",
            b2BucketName: "company-backups",
            b2BucketId: "4a48fe8875c6214145260818"
        )

        let redacted = ServerConnectionShareFormatter.format(b2Profile)
        XCTAssertTrue(redacted.contains("Protocol: Backblaze B2"))
        XCTAssertTrue(redacted.contains("Host: api.backblazeb2.com"))
        XCTAssertTrue(redacted.contains("Username (Key ID): 004keyid123"))
        XCTAssertTrue(redacted.contains("Bucket: company-backups"))
        XCTAssertTrue(redacted.contains("Bucket ID: 4a48fe8875c6214145260818"))
        XCTAssertTrue(redacted.contains("Connection URL: https://api.backblazeb2.com:443/company-backups/nightly"))
        XCTAssertFalse(redacted.contains("Application Key:"))

        let withKey = ServerConnectionShareFormatter.format(b2Profile, password: "K004appKeySecret")
        XCTAssertTrue(withKey.contains("Application Key: K004appKeySecret"))
    }

    func testFormatAzureBlobKeyAndSAS() {
        let keyProfile = ServerProfile(
            name: "Azure Key",
            host: "",
            port: 443,
            protocolKind: .azureBlob,
            initialPath: "/logs",
            azureAccountName: "mystorageacct",
            azureContainer: "app-logs",
            azureUseSAS: false
        )

        let redactedKey = ServerConnectionShareFormatter.format(keyProfile)
        XCTAssertTrue(redactedKey.contains("Protocol: Azure Blob"))
        XCTAssertTrue(redactedKey.contains("Host: mystorageacct.blob.core.windows.net"))
        XCTAssertTrue(redactedKey.contains("Account: mystorageacct"))
        XCTAssertTrue(redactedKey.contains("Container: app-logs"))
        XCTAssertTrue(redactedKey.contains("Connection URL: https://mystorageacct.blob.core.windows.net:443/app-logs/logs"))
        XCTAssertFalse(redactedKey.contains("Account Key:"))

        let withAccountKey = ServerConnectionShareFormatter.format(keyProfile, password: "azure-account-key==")
        XCTAssertTrue(withAccountKey.contains("Account Key: azure-account-key=="))

        var sasProfile = keyProfile
        sasProfile.azureUseSAS = true
        let withSAS = ServerConnectionShareFormatter.format(sasProfile, password: "sv=2024-01-01&sig=xyz")
        XCTAssertTrue(withSAS.contains("Auth Mode: SAS Token"))
        XCTAssertTrue(withSAS.contains("SAS Token: sv=2024-01-01&sig=xyz"))
    }

    func testFormatOpenStackSwift() {
        let swiftProfile = ServerProfile(
            name: "Swift Cluster",
            host: "",
            port: 443,
            username: "swift-admin",
            protocolKind: .openstackSwift,
            initialPath: "/archives",
            swiftAuthURL: "https://identity.example.com/v3/auth/tokens",
            swiftContainer: "cold-storage",
            swiftTenantOrProject: "prod-tenant"
        )

        let redacted = ServerConnectionShareFormatter.format(swiftProfile)
        XCTAssertTrue(redacted.contains("Protocol: OpenStack Swift"))
        XCTAssertTrue(redacted.contains("Host: identity.example.com"))
        XCTAssertTrue(redacted.contains("Auth URL: https://identity.example.com/v3/auth/tokens"))
        XCTAssertTrue(redacted.contains("Container: cold-storage"))
        XCTAssertTrue(redacted.contains("Tenant / Project: prod-tenant"))
        XCTAssertTrue(redacted.contains("Connection URL: https://identity.example.com:443/cold-storage/archives"))
        XCTAssertFalse(redacted.contains("API Key / Password:"))

        let withKey = ServerConnectionShareFormatter.format(swiftProfile, password: "swift-api-secret")
        XCTAssertTrue(withKey.contains("API Key / Password: swift-api-secret"))
    }

    func testChineseLocalizationLabels() {
        L10n.currentPreference = .zhHans
        let profile = ServerProfile(
            name: "生产服务器",
            host: "prod.example.com",
            port: 22,
            username: "root",
            protocolKind: .sftp,
            initialPath: "/var/www"
        )
        let text = ServerConnectionShareFormatter.format(profile, password: "pw123")
        XCTAssertTrue(text.contains("名称: 生产服务器"))
        XCTAssertTrue(text.contains("协议: SFTP"))
        XCTAssertTrue(text.contains("主机: prod.example.com"))
        XCTAssertTrue(text.contains("端口: 22"))
        XCTAssertTrue(text.contains("用户名: root"))
        XCTAssertTrue(text.contains("初始路径: /var/www"))
        XCTAssertTrue(text.contains("连接地址 (URL): sftp://root@prod.example.com:22/var/www"))
        XCTAssertTrue(text.contains("密码: pw123"))
    }
}
