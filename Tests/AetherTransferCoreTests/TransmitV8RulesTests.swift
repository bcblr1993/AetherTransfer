import Foundation
import Testing
@testable import AetherTransferCore

@Test func ruleFieldKindClassifiesAndMatchesLabelsKeysAndGlobs() {
    // 1. Canonical classification across all 10 categories
    let samples: [(name: String, isDir: Bool, canonical: String, en: String, zh: String)] = [
        ("assets.zip", true, "folder", "Folder", "文件夹"),
        ("photo.png", false, "image", "Image", "图像"),
        ("hero.HEIC", false, "image", "Image", "图像"),
        ("bundle.tar.gz", false, "archive", "Archive", "压缩文件"),
        ("backup.7z", false, "archive", "Archive", "压缩文件"),
        ("main.swift", false, "code", "Source Code", "源代码"),
        ("app.TSX", false, "code", "Source Code", "源代码"),
        ("notes.txt", false, "text", "Plain Text", "纯文本文件"),
        ("README.md", false, "text", "Plain Text", "纯文本文件"),
        ("track.mp3", false, "audio", "Audio", "音频"),
        ("lossless.flac", false, "audio", "Audio", "音频"),
        ("clip.mp4", false, "video", "Video", "视频"),
        ("demo.MOV", false, "video", "Video", "视频"),
        ("manual.pdf", false, "pdf", "PDF Document", "PDF 文稿"),
        ("report.docx", false, "document", "Document", "文稿"),
        ("budget.xlsx", false, "document", "Document", "文稿"),
        ("firmware.bin", false, "other", "Other", "其他"),
        ("Makefile", false, "other", "Other", "其他")
    ]

    for sample in samples {
        let canonicalIs = RulePredicate(field: .kind, op: .is, value: sample.canonical)
        let enIs = RulePredicate(field: .kind, op: .is, value: sample.en)
        let zhIs = RulePredicate(field: .kind, op: .is, value: sample.zh)
        let canonicalIsNot = RulePredicate(field: .kind, op: .isNot, value: sample.canonical)
        let enIsNot = RulePredicate(field: .kind, op: .isNot, value: sample.en)
        let zhIsNot = RulePredicate(field: .kind, op: .isNot, value: sample.zh)

        #expect(canonicalIs.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))
        #expect(enIs.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))
        #expect(zhIs.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))

        // `isNot` must be the exact complement of `is`
        #expect(!canonicalIsNot.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))
        #expect(!enIsNot.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))
        #expect(!zhIsNot.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))

        let wrongKind = sample.canonical == "folder" ? "image" : "folder"
        let wrongIsNot = RulePredicate(field: .kind, op: .isNot, value: wrongKind)
        #expect(wrongIsNot.matches(name: sample.name, relativePath: sample.name, isDirectory: sample.isDir))
    }

    // 2. Plural canonical keys & localized variants
    #expect(RulePredicate(field: .kind, op: .is, value: "folders").matches(name: "src", relativePath: "src", isDirectory: true))
    #expect(RulePredicate(field: .kind, op: .is, value: "images").matches(name: "pic.jpg", relativePath: "pic.jpg"))
    #expect(RulePredicate(field: .kind, op: .is, value: "archives").matches(name: "pkg.zip", relativePath: "pkg.zip"))
    #expect(RulePredicate(field: .kind, op: .is, value: "documents").matches(name: "plan.docx", relativePath: "plan.docx"))

    // 3. Partial & glob matching
    let globCode = RulePredicate(field: .kind, op: .matchesGlob, value: "*Code*")
    #expect(globCode.matches(name: "index.ts", relativePath: "src/index.ts"))
    #expect(!globCode.matches(name: "notes.txt", relativePath: "notes.txt"))

    let globCaseSensitive = RulePredicate(field: .kind, op: .matchesGlob, value: "*code*", caseSensitive: true)
    #expect(globCaseSensitive.matches(name: "index.ts", relativePath: "src/index.ts")) // canonical "code"
    let globCaseSensitiveUpper = RulePredicate(field: .kind, op: .matchesGlob, value: "SOURCE*", caseSensitive: true)
    #expect(!globCaseSensitiveUpper.matches(name: "index.ts", relativePath: "src/index.ts"))

    let beginsPdf = RulePredicate(field: .kind, op: .beginsWith, value: "PDF")
    #expect(beginsPdf.matches(name: "guide.pdf", relativePath: "guide.pdf"))
    #expect(!beginsPdf.matches(name: "guide.docx", relativePath: "guide.docx"))

    let containsZhDoc = RulePredicate(field: .kind, op: .contains, value: "文稿")
    #expect(containsZhDoc.matches(name: "guide.pdf", relativePath: "guide.pdf"))
    #expect(containsZhDoc.matches(name: "spec.docx", relativePath: "spec.docx"))
    #expect(!containsZhDoc.matches(name: "clip.mp4", relativePath: "clip.mp4"))

    let endsImage = RulePredicate(field: .kind, op: .endsWith, value: "age")
    #expect(endsImage.matches(name: "logo.svg", relativePath: "logo.svg"))
}

@Test func ruleSizeUnitEvaluatesBytesKBMBGBPredicates() {
    #expect(RuleSizeUnit.bytes.multiplier == 1)
    #expect(RuleSizeUnit.kb.multiplier == 1024)
    #expect(RuleSizeUnit.mb.multiplier == 1024 * 1024)
    #expect(RuleSizeUnit.gb.multiplier == 1024 * 1024 * 1024)

    // Greater than 10 KB (10240 bytes)
    let gt10KB = RulePredicate(field: .sizeBytes, op: .greaterThan, value: "10", sizeUnit: .kb)
    #expect(gt10KB.matches(name: "a.bin", relativePath: "a.bin", size: 10 * 1024 + 1))
    #expect(!gt10KB.matches(name: "b.bin", relativePath: "b.bin", size: 10 * 1024))
    #expect(!gt10KB.matches(name: "dir", relativePath: "dir", isDirectory: true, size: 100 * 1024))

    // Less than 2 MB (2 * 1024 * 1024 bytes)
    let lt2MB = RulePredicate(field: .sizeBytes, op: .lessThan, value: "2", sizeUnit: .mb)
    #expect(lt2MB.matches(name: "small.bin", relativePath: "small.bin", size: 2 * 1024 * 1024 - 1))
    #expect(!lt2MB.matches(name: "exact.bin", relativePath: "exact.bin", size: 2 * 1024 * 1024))
    #expect(!lt2MB.matches(name: "dir", relativePath: "dir", isDirectory: true, size: 0))

    // Exact match and isNot with GB and Bytes
    let is1GB = RulePredicate(field: .sizeBytes, op: .is, value: "1", sizeUnit: .gb)
    #expect(is1GB.matches(name: "iso.dmg", relativePath: "iso.dmg", size: 1024 * 1024 * 1024))
    #expect(!is1GB.matches(name: "iso.dmg", relativePath: "iso.dmg", size: 1024 * 1024 * 1024 - 1))

    let isNot512B = RulePredicate(field: .sizeBytes, op: .isNot, value: "512", sizeUnit: .bytes)
    #expect(!isNot512B.matches(name: "exact.dat", relativePath: "exact.dat", size: 512))
    #expect(isNot512B.matches(name: "other.dat", relativePath: "other.dat", size: 513))
    #expect(!isNot512B.matches(name: "dir", relativePath: "dir", isDirectory: true, size: 0))

    // Fractional unit value (1.5 MB = 1_572_864 bytes)
    let is1_5MB = RulePredicate(field: .sizeBytes, op: .is, value: "1.5", sizeUnit: .mb)
    #expect(is1_5MB.matches(name: "half.bin", relativePath: "half.bin", size: 1_572_864))

    // Legacy string with explicit unit suffix when sizeUnit is default .bytes
    let legacyUnitStr = RulePredicate(field: .sizeBytes, op: .greaterThan, value: "10 KB")
    #expect(legacyUnitStr.matches(name: "a.bin", relativePath: "a.bin", size: 10 * 1024 + 1))
    #expect(!legacyUnitStr.matches(name: "b.bin", relativePath: "b.bin", size: 10 * 1024))
}

@Test func ruleOperatorWithinLastAndNotWithinLastWithDateUnits() {
    #expect(RuleDateUnit.days.secondsPerUnit == 86_400)
    #expect(RuleDateUnit.weeks.secondsPerUnit == 7 * 86_400)
    #expect(RuleDateUnit.months.secondsPerUnit == 30 * 86_400)

    let now = Date(timeIntervalSince1970: 1_765_000_000)

    // Days: within last 7 days
    let within7Days = RulePredicate(field: .modifiedDate, op: .withinLast, value: "7", dateUnit: .days)
    #expect(within7Days.matches(name: "now.txt", relativePath: "now.txt", modified: now, referenceDate: now))
    #expect(within7Days.matches(name: "recent.txt", relativePath: "recent.txt", modified: now.addingTimeInterval(-3 * 86_400), referenceDate: now))
    #expect(within7Days.matches(name: "boundary.txt", relativePath: "boundary.txt", modified: now.addingTimeInterval(-7 * 86_400), referenceDate: now))
    #expect(!within7Days.matches(name: "stale.txt", relativePath: "stale.txt", modified: now.addingTimeInterval(-(7 * 86_400 + 1)), referenceDate: now))
    #expect(!within7Days.matches(name: "future.txt", relativePath: "future.txt", modified: now.addingTimeInterval(3600), referenceDate: now))
    #expect(!within7Days.matches(name: "nil.txt", relativePath: "nil.txt", modified: nil, referenceDate: now))

    // Days: not within last 7 days
    let notWithin7Days = RulePredicate(field: .modifiedDate, op: .notWithinLast, value: "7", dateUnit: .days)
    #expect(!notWithin7Days.matches(name: "recent.txt", relativePath: "recent.txt", modified: now.addingTimeInterval(-3 * 86_400), referenceDate: now))
    #expect(notWithin7Days.matches(name: "stale.txt", relativePath: "stale.txt", modified: now.addingTimeInterval(-10 * 86_400), referenceDate: now))
    #expect(!notWithin7Days.matches(name: "nil.txt", relativePath: "nil.txt", modified: nil, referenceDate: now))

    // Weeks: within last 2 weeks (14 days)
    let within2Weeks = RulePredicate(field: .modifiedDate, op: .withinLast, value: "2", dateUnit: .weeks)
    #expect(within2Weeks.matches(name: "13d.txt", relativePath: "13d.txt", modified: now.addingTimeInterval(-13 * 86_400), referenceDate: now))
    #expect(!within2Weeks.matches(name: "15d.txt", relativePath: "15d.txt", modified: now.addingTimeInterval(-15 * 86_400), referenceDate: now))

    // Months: not within last 2 months (60 days)
    let notWithin2Months = RulePredicate(field: .modifiedDate, op: .notWithinLast, value: "2", dateUnit: .months)
    #expect(!notWithin2Months.matches(name: "59d.txt", relativePath: "59d.txt", modified: now.addingTimeInterval(-59 * 86_400), referenceDate: now))
    #expect(notWithin2Months.matches(name: "61d.txt", relativePath: "61d.txt", modified: now.addingTimeInterval(-61 * 86_400), referenceDate: now))

    // Static evaluate(rule: ..., now:)
    let rule = SkipRule(name: "Recent", predicates: [within7Days])
    #expect(SkipRule.evaluate(rule: rule, name: "recent.txt", relativePath: "recent.txt", modified: now.addingTimeInterval(-86_400), now: now))
    #expect(!SkipRule.evaluate(rule: rule, name: "old.txt", relativePath: "old.txt", modified: now.addingTimeInterval(-8 * 86_400), now: now))
    #expect(FileRulesStore.evaluate(rule: rule, name: "recent.txt", relativePath: "recent.txt", modified: now.addingTimeInterval(-86_400), now: now))
}

@Test func backwardCompatibleCodableDecodingOfLegacyRulePredicateJSON() throws {
    // 1. v0.2-v0.7 JSON missing `sizeUnit` and `dateUnit`
    let v07JSON = """
    {
        "id": "11111111-1111-1111-1111-111111111111",
        "field": "sizeBytes",
        "op": "greaterThan",
        "value": "1048576",
        "caseSensitive": false
    }
    """.data(using: .utf8)!
    let decoded07 = try JSONDecoder().decode(RulePredicate.self, from: v07JSON)
    #expect(decoded07.field == .sizeBytes)
    #expect(decoded07.op == .greaterThan)
    #expect(decoded07.value == "1048576")
    #expect(decoded07.sizeUnit == .bytes)
    #expect(decoded07.dateUnit == .days)

    // 2. Earliest v0.2 JSON using legacy `"operator"` key and omitting `id`, `caseSensitive`, `sizeUnit`, `dateUnit`
    let v02JSON = """
    {
        "field": "modifiedDate",
        "operator": "lessThan",
        "value": "30d"
    }
    """.data(using: .utf8)!
    let decoded02 = try JSONDecoder().decode(RulePredicate.self, from: v02JSON)
    #expect(decoded02.field == .modifiedDate)
    #expect(decoded02.op == .lessThan)
    #expect(decoded02.value == "30d")
    #expect(decoded02.caseSensitive == false)
    #expect(decoded02.sizeUnit == .bytes)
    #expect(decoded02.dateUnit == .days)

    // 3. Round-trip new v0.8 RulePredicate + SkipRule
    let v08Rule = SkipRule(
        name: "Large Old Archives",
        matchMode: .all,
        scope: .transfersAndSync,
        predicates: [
            RulePredicate(field: .kind, op: .is, value: "archive"),
            RulePredicate(field: .sizeBytes, op: .greaterThan, value: "50", sizeUnit: .mb),
            RulePredicate(field: .modifiedDate, op: .notWithinLast, value: "1", dateUnit: .months)
        ]
    )
    let encoded = try JSONEncoder().encode(v08Rule)
    let roundTripped = try JSONDecoder().decode(SkipRule.self, from: encoded)
    #expect(roundTripped == v08Rule)
    #expect(roundTripped.predicates[1].sizeUnit == .mb)
    #expect(roundTripped.predicates[2].dateUnit == .months)
}

@Test func combinedAllAnyNoneEvaluationWithKindSizeAndRelativeDates() {
    let now = Date(timeIntervalSince1970: 1_765_000_000)
    let recent = now.addingTimeInterval(-2 * 86_400)
    let old = now.addingTimeInterval(-45 * 86_400)

    // ALL: large (> 5 MB) video older than 1 month (notWithinLast 1 month)
    let archiveVideosRule = SkipRule(
        name: "Large Stale Videos",
        matchMode: .all,
        scope: .all,
        predicates: [
            RulePredicate(field: .kind, op: .is, value: "Video"),
            RulePredicate(field: .sizeBytes, op: .greaterThan, value: "5", sizeUnit: .mb),
            RulePredicate(field: .modifiedDate, op: .notWithinLast, value: "1", dateUnit: .months)
        ]
    )
    #expect(FileRulesStore.evaluate(
        rule: archiveVideosRule,
        name: "raw.mp4",
        relativePath: "media/raw.mp4",
        size: 10 * 1024 * 1024,
        modified: old,
        now: now
    ))
    // Fails because recent
    #expect(!FileRulesStore.evaluate(
        rule: archiveVideosRule,
        name: "raw.mp4",
        relativePath: "media/raw.mp4",
        size: 10 * 1024 * 1024,
        modified: recent,
        now: now
    ))
    // Fails because too small
    #expect(!FileRulesStore.evaluate(
        rule: archiveVideosRule,
        name: "tiny.mp4",
        relativePath: "media/tiny.mp4",
        size: 1024 * 1024,
        modified: old,
        now: now
    ))
    // Fails because not a video
    #expect(!FileRulesStore.evaluate(
        rule: archiveVideosRule,
        name: "backup.zip",
        relativePath: "media/backup.zip",
        size: 10 * 1024 * 1024,
        modified: old,
        now: now
    ))

    // ANY: archive OR > 1 GB
    let heavyRule = SkipRule(
        name: "Archives or Huge Files",
        matchMode: .any,
        scope: .transfersAndSync,
        predicates: [
            RulePredicate(field: .kind, op: .is, value: "压缩文件"),
            RulePredicate(field: .sizeBytes, op: .greaterThan, value: "1", sizeUnit: .gb)
        ]
    )
    #expect(SkipRule.evaluate(rule: heavyRule, name: "small.zip", relativePath: "small.zip", size: 128, now: now))
    #expect(SkipRule.evaluate(rule: heavyRule, name: "dump.bin", relativePath: "dump.bin", size: 2 * 1024 * 1024 * 1024, now: now))
    #expect(!SkipRule.evaluate(rule: heavyRule, name: "doc.pdf", relativePath: "doc.pdf", size: 500_000, now: now))

    // NONE: skip everything except recent code or text modified within last 1 week
    let keepOnlyRecentSourceOrText = SkipRule(
        name: "Skip Non-Recent Source/Text",
        matchMode: .none,
        scope: .all,
        predicates: [
            RulePredicate(field: .kind, op: .is, value: "code"),
            RulePredicate(field: .kind, op: .is, value: "text")
        ]
    )
    #expect(!SkipRule.evaluate(rule: keepOnlyRecentSourceOrText, name: "app.swift", relativePath: "app.swift", modified: recent, now: now))
    #expect(!SkipRule.evaluate(rule: keepOnlyRecentSourceOrText, name: "README.md", relativePath: "README.md", modified: recent, now: now))
    #expect(SkipRule.evaluate(rule: keepOnlyRecentSourceOrText, name: "photo.png", relativePath: "photo.png", modified: recent, now: now))
}
