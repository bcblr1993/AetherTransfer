import Foundation
import Testing
@testable import AetherTransferCore

@Suite("Transmit v0.8.0 SyncPreviewFilter, Summary & SyncSafetyAdvisor")
struct TransmitV8SyncSafetyTests {

    private func makeSamplePlan(simulateOnly: Bool = false) -> SyncPlan {
        let items: [SyncItem] = [
            SyncItem(relativePath: "src/App.swift", actionType: .upload, size: 2_048, isEnabled: true),
            SyncItem(relativePath: "assets/Logo.png", actionType: .download, size: 4_096, isEnabled: true),
            SyncItem(relativePath: "assets/Banner.png", actionType: .upload, size: 10_000, isEnabled: false),
            SyncItem(relativePath: "legacy/old.txt", actionType: .deleteRemote, size: 512, isEnabled: true),
            SyncItem(relativePath: "temp/cache.tmp", actionType: .deleteLocal, size: 1_024, isEnabled: true),
            SyncItem(relativePath: "legacy/disabled-delete.txt", actionType: .deleteRemote, size: 256, isEnabled: false),
            SyncItem(relativePath: "README.md", actionType: .skipIdentical, size: 1_024, isEnabled: false)
        ]
        return SyncPlan(
            direction: .bidirectional,
            rule: .sizeAndDate,
            deleteOrphans: true,
            simulateOnly: simulateOnly,
            items: items
        )
    }

    // MARK: - SyncPreviewFilter & SyncPlan.filteredItems

    @Test("SyncPreviewFilter matches categories and SyncPlan.filteredItems combines filter and searchQuery")
    func previewFilterAndSearchQuery() {
        let previousLang = L10n.currentPreference
        defer { L10n.currentPreference = previousLang }
        L10n.currentPreference = .en

        #expect(SyncPreviewFilter.allCases == [.all, .changed, .deleted, .unchanged])
        #expect(SyncPreviewFilter.all.localizedTitle == "All")
        #expect(SyncPreviewFilter.changed.localizedTitle == "Changed")
        #expect(SyncPreviewFilter.deleted.localizedTitle == "Deleted")
        #expect(SyncPreviewFilter.unchanged.localizedTitle == "Unchanged")

        L10n.currentPreference = .zhHans
        #expect(SyncPreviewFilter.all.localizedTitle == "全部")
        #expect(SyncPreviewFilter.changed.localizedTitle == "有变更")
        #expect(SyncPreviewFilter.deleted.localizedTitle == "待删除")
        #expect(SyncPreviewFilter.unchanged.localizedTitle == "无变化")

        let plan = makeSamplePlan()

        #expect(plan.filteredItems(filter: .all, searchQuery: "").count == 7)
        #expect(
            plan.filteredItems(filter: .changed, searchQuery: "").map(\.relativePath)
                == ["src/App.swift", "assets/Logo.png", "assets/Banner.png"]
        )
        #expect(
            plan.filteredItems(filter: .deleted, searchQuery: "").map(\.relativePath)
                == ["legacy/old.txt", "temp/cache.tmp", "legacy/disabled-delete.txt"]
        )
        #expect(
            plan.filteredItems(filter: .unchanged, searchQuery: "").map(\.relativePath)
                == ["README.md"]
        )

        // Case-insensitive searchQuery with whitespace trimming
        #expect(
            plan.filteredItems(filter: .all, searchQuery: "  ASSETS ").map(\.relativePath)
                == ["assets/Logo.png", "assets/Banner.png"]
        )
        #expect(
            plan.filteredItems(filter: .changed, searchQuery: "logo").map(\.relativePath)
                == ["assets/Logo.png"]
        )
        #expect(
            plan.filteredItems(filter: .deleted, searchQuery: "cache").map(\.relativePath)
                == ["temp/cache.tmp"]
        )
        #expect(
            plan.filteredItems(filter: .unchanged, searchQuery: "readme").map(\.relativePath)
                == ["README.md"]
        )
        #expect(plan.filteredItems(filter: .changed, searchQuery: "nonexistent").isEmpty)
        #expect(plan.filteredItems(filter: .all, searchQuery: "   \n  ").count == 7)
    }

    // MARK: - Total Active Transfer Bytes & Summary Line

    @Test("SyncPlan.totalActiveTransferBytes excludes disabled, deleted, and unchanged items")
    func totalActiveTransferBytes() {
        let plan = makeSamplePlan()
        // Enabled upload (2048) + enabled download (4096) = 6144;
        // excludes disabled upload (10000), deletions (512, 1024, 256), and skipIdentical (1024).
        #expect(plan.totalActiveTransferBytes == 6_144)

        let emptyPlan = SyncPlan(direction: .localToRemote, items: [])
        #expect(emptyPlan.totalActiveTransferBytes == 0)
    }

    @Test("SyncPlan.summaryLine formats transferred, deleted, and skipped counts in EN and ZH")
    func summaryLineFormatting() {
        let previousLang = L10n.currentPreference
        defer { L10n.currentPreference = previousLang }

        let plan = makeSamplePlan(simulateOnly: false)
        L10n.currentPreference = .en
        let enSummary = plan.summaryLine(transferred: 3, deleted: 2, skipped: 5)
        #expect(enSummary.contains("3"))
        #expect(enSummary.contains("2"))
        #expect(enSummary.contains("5"))
        #expect(enSummary.localizedCaseInsensitiveContains("transferred"))
        #expect(enSummary.localizedCaseInsensitiveContains("deleted"))
        #expect(enSummary.localizedCaseInsensitiveContains("skipped"))

        L10n.currentPreference = .zhHans
        let zhSummary = plan.summaryLine(transferred: 3, deleted: 2, skipped: 5)
        #expect(zhSummary.contains("3"))
        #expect(zhSummary.contains("2"))
        #expect(zhSummary.contains("5"))
        #expect(zhSummary.contains("传输"))
        #expect(zhSummary.contains("删除"))
        #expect(zhSummary.contains("跳过"))

        let simPlan = makeSamplePlan(simulateOnly: true)
        L10n.currentPreference = .en
        #expect(simPlan.summaryLine(transferred: 1, deleted: 0, skipped: 2).contains("1"))
    }

    // MARK: - SyncSafetyAdvisor

    @Test("SyncSafetyAdvisor flags system and broad roots")
    func safetyAdvisorFlagsSystemAndBroadRoots() {
        let home = URL(fileURLWithPath: "/Users/alice")
        let smallPlan = SyncPlan(
            direction: .localToRemote,
            items: [
                SyncItem(relativePath: "file.txt", actionType: .upload, size: 128, isEnabled: true)
            ]
        )

        let dangerousRoots = ["/", "/System", "/System/", "/Library", "/Applications", "/Users"]
        for rawPath in dangerousRoots {
            let rootURL = URL(fileURLWithPath: rawPath)
            let assessment = SyncSafetyAdvisor.evaluate(plan: smallPlan, localRoot: rootURL, homeDirectory: home)
            let expectedNormalized = rootURL.standardizedFileURL.path
            #expect(assessment.requiresConfirmation)
            #expect(assessment.warnings.contains(.systemOrBroadLocalRoot(path: expectedNormalized)))
        }
    }

    @Test("SyncSafetyAdvisor flags home directory root only when plan has at least 50 items")
    func safetyAdvisorHomeRootThreshold() {
        let home = URL(fileURLWithPath: "/Users/alice")

        let items49 = (0..<49).map { idx in
            SyncItem(relativePath: "doc-\(idx).txt", actionType: .skipIdentical, size: 64, isEnabled: false)
        }
        let plan49 = SyncPlan(direction: .localToRemote, items: items49)
        let assessment49 = SyncSafetyAdvisor.evaluate(plan: plan49, localRoot: home, homeDirectory: home)
        #expect(assessment49.requiresConfirmation == false)
        #expect(assessment49.warnings.isEmpty)

        let items50 = (0..<50).map { idx in
            SyncItem(relativePath: "doc-\(idx).txt", actionType: .skipIdentical, size: 64, isEnabled: false)
        }
        let plan50 = SyncPlan(direction: .localToRemote, items: items50)
        let assessment50 = SyncSafetyAdvisor.evaluate(plan: plan50, localRoot: home, homeDirectory: home)
        #expect(assessment50.requiresConfirmation == true)
        #expect(assessment50.warnings.contains(.systemOrBroadLocalRoot(path: home.standardizedFileURL.path)))
    }

    @Test("SyncSafetyAdvisor flags destructive deletions only for enabled delete items")
    func safetyAdvisorDestructiveDeletions() {
        let home = URL(fileURLWithPath: "/Users/alice")
        let project = home.appendingPathComponent("Sites/project")

        let planWithDeletions = SyncPlan(
            direction: .localToRemote,
            deleteOrphans: true,
            items: [
                SyncItem(relativePath: "a.txt", actionType: .deleteRemote, size: 100, isEnabled: true),
                SyncItem(relativePath: "b.txt", actionType: .deleteLocal, size: 200, isEnabled: true),
                SyncItem(relativePath: "c.txt", actionType: .deleteRemote, size: 300, isEnabled: false)
            ]
        )
        let assessment = SyncSafetyAdvisor.evaluate(plan: planWithDeletions, localRoot: project, homeDirectory: home)
        #expect(assessment.requiresConfirmation == true)
        #expect(assessment.warnings == [.destructiveDeletions(count: 2)])

        let planWithDisabledDeletionOnly = SyncPlan(
            direction: .localToRemote,
            deleteOrphans: true,
            items: [
                SyncItem(relativePath: "keep.txt", actionType: .upload, size: 100, isEnabled: true),
                SyncItem(relativePath: "c.txt", actionType: .deleteRemote, size: 300, isEnabled: false)
            ]
        )
        let safeAssessment = SyncSafetyAdvisor.evaluate(plan: planWithDisabledDeletionOnly, localRoot: project, homeDirectory: home)
        #expect(safeAssessment.requiresConfirmation == false)
        #expect(safeAssessment.warnings.isEmpty)
    }

    @Test("SyncSafetyAdvisor flags largeChangeVolume by item count (>= 50) or total bytes (>= 500 MiB)")
    func safetyAdvisorLargeChangeVolume() {
        let home = URL(fileURLWithPath: "/Users/alice")
        let project = home.appendingPathComponent("Sites/project")

        // 49 active items below 500 MiB -> safe
        let active49 = (0..<49).map { idx in
            SyncItem(relativePath: "file-\(idx).txt", actionType: .upload, size: 1_024, isEnabled: true)
        }
        let safe49 = SyncSafetyAdvisor.evaluate(
            plan: SyncPlan(direction: .localToRemote, items: active49),
            localRoot: project,
            homeDirectory: home
        )
        #expect(safe49.requiresConfirmation == false)
        #expect(safe49.warnings.isEmpty)

        // 50 active items with small total size -> flagged
        let active50 = (0..<50).map { idx in
            SyncItem(relativePath: "file-\(idx).txt", actionType: .upload, size: 1_024, isEnabled: true)
        }
        let flaggedCount = SyncSafetyAdvisor.evaluate(
            plan: SyncPlan(direction: .localToRemote, items: active50),
            localRoot: project,
            homeDirectory: home
        )
        #expect(flaggedCount.requiresConfirmation == true)
        #expect(flaggedCount.warnings == [.largeChangeVolume(itemCount: 50, totalBytes: 50 * 1_024)])

        // 1 huge item >= 500 MiB -> flagged
        let fiveHundredMiB: Int64 = 500 * 1024 * 1024
        let hugePlan = SyncPlan(
            direction: .localToRemote,
            items: [
                SyncItem(relativePath: "archive.tar.gz", actionType: .upload, size: fiveHundredMiB, isEnabled: true)
            ]
        )
        let flaggedBytes = SyncSafetyAdvisor.evaluate(
            plan: hugePlan,
            localRoot: project,
            homeDirectory: home
        )
        #expect(flaggedBytes.requiresConfirmation == true)
        #expect(flaggedBytes.warnings == [.largeChangeVolume(itemCount: 1, totalBytes: fiveHundredMiB)])
    }

    @Test("Safe small project sync returns requiresConfirmation == false and empty warnings")
    func safetyAdvisorSafeSmallProjectSync() {
        let home = URL(fileURLWithPath: "/Users/alice")
        let project = home.appendingPathComponent("Sites/project")
        let smallItems = (0..<5).map { idx in
            SyncItem(relativePath: "page-\(idx).html", actionType: .upload, size: 4_096, isEnabled: true)
        }
        let plan = SyncPlan(direction: .localToRemote, items: smallItems)

        let assessment = SyncSafetyAdvisor.evaluate(plan: plan, localRoot: project, homeDirectory: home)
        #expect(assessment.requiresConfirmation == false)
        #expect(assessment.warnings.isEmpty)
    }

    @Test("SyncSafetyAdvisor combines multiple warnings cleanly")
    func safetyAdvisorCombinesWarnings() {
        let home = URL(fileURLWithPath: "/Users/alice")
        var items = (0..<49).map { idx in
            SyncItem(relativePath: "item-\(idx).bin", actionType: .upload, size: 1024, isEnabled: true)
        }
        items.append(SyncItem(relativePath: "orphan.bin", actionType: .deleteRemote, size: 1024, isEnabled: true))
        let plan = SyncPlan(direction: .localToRemote, deleteOrphans: true, items: items)

        let assessment = SyncSafetyAdvisor.evaluate(plan: plan, localRoot: home, homeDirectory: home)
        #expect(assessment.requiresConfirmation == true)
        #expect(assessment.warnings.count == 3)
        #expect(assessment.warnings.contains(.systemOrBroadLocalRoot(path: home.standardizedFileURL.path)))
        #expect(assessment.warnings.contains(.destructiveDeletions(count: 1)))
        #expect(assessment.warnings.contains(.largeChangeVolume(itemCount: 50, totalBytes: 49 * 1024)))
    }
}
