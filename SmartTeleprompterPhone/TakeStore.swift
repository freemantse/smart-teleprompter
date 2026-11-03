import Foundation
import TeleprompterCore

enum TakeStore {
    static func documentsRoot() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func fileURL(relative: String) -> URL {
        relative.split(separator: "/").reduce(documentsRoot()) { partial, part in
            partial.appendingPathComponent(String(part))
        }
    }

    static func writeSidecar(_ bytes: Data, takeID: TakeID) throws {
        let dest = fileURL(relative: TakeLayout.sidecarRelativePath(takeID))
        try FileManager.default.createDirectory(
            at: dest.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(dest.lastPathComponent + ".tmp")
        try bytes.write(to: tmp, options: .atomic)
        if FileManager.default.fileExists(atPath: dest.path) {
            _ = try FileManager.default.replaceItemAt(dest, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: dest)
        }
    }
}
