import Foundation
import DiskScanner

/// Çöp Kutusu boşaltılınca hemen açılacak alan. Kopyalanmış (clone) ve anlık görüntüde tutulan bloklar
/// başka yerde de kullanıldığı için sayılmaz; sonuç bir alt sınırdır.
public enum Reclaim {
    public static func atLeast(_ url: URL, cancel: CancelFlag? = nil) -> Int64 {
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup(url.path), nil]
        defer { free(argv[0]) }
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(fts) }
        var total: Int64 = 0, n = 0
        var links: [UInt64: UInt16] = [:]
        while let ent = fts_read(fts) {
            n += 1
            if n % 512 == 0, cancel?.isSet == true { break }
            guard Int32(ent.pointee.fts_info) == FTS_F, let st = ent.pointee.fts_statp?.pointee else { continue }
            // Hard link'in alanı ancak bütün adları silinince açılır.
            if st.st_nlink > 1 {
                links[UInt64(st.st_ino), default: 0] += 1
                guard links[UInt64(st.st_ino)] == st.st_nlink else { continue }
            }
            total += privateSize(ent.pointee.fts_accpath) ?? 0
        }
        return total
    }

    private static func privateSize(_ path: UnsafePointer<CChar>) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // Yanıt: 4 bayt uzunluk, ardından hizasız 8 baytlık boyut.
        return withUnsafeTemporaryAllocation(byteCount: 12, alignment: 8) { buffer in
            guard getattrlist(path, &request, buffer.baseAddress!, buffer.count, UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0,
                  buffer.loadUnaligned(as: UInt32.self) == 12 else { return nil }
            return buffer.loadUnaligned(fromByteOffset: 4, as: Int64.self)
        }
    }
}
