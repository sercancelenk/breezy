import Foundation
import Testing
import TestSupport
@testable import DiskScanner

/// Silmeden önceki son bakış: herhangi bir derinlikteki yeni dosya ya da okunamayan yer öneriyi bozar.
@Test func hasChangedSeesEveryDepthButNotBackgroundMaintenance() throws {
    let t = try TempDir(); defer { t.remove() }
    for f in ["p/a/b/c.swift", "p/.git/HEAD", "p/.git/objects/pack/x.pack", "p/.DS_Store"] { try t.file(f) }
    try t.age("p", daysAgo: 100)
    let p = t.url.appendingPathComponent("p"), since = Date().addingTimeInterval(-99 * 86_400)
    #expect(!Activity.hasChanged(in: p, since: since))
    try t.file("p/.git/objects/pack/y.pack"); try t.file("p/.DS_Store")          // git bakımı ve Finder
    #expect(!Activity.hasChanged(in: p, since: since))
    for f in ["p/a/b/c.swift", "p/.git/HEAD", "p/.git/logs/HEAD"] {
        try t.file(f)
        #expect(Activity.hasChanged(in: p, since: since), "\(f)")
        try t.setModified(f, daysAgo: 100)
        #expect(!Activity.hasChanged(in: p, since: since))
    }
    #expect(Activity.hasChanged(in: t.url.appendingPathComponent("yok"), since: since))
}
