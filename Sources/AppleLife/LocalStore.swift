// LocalStore.swift
// 本机持久化：把每个模块导入后的汇总结果存成 JSON，放在 App 自己的 Application Support 文件夹里。
// 下次打开 App 直接读取，不用重新导入；数据只保存在这台设备上，不会上传。

import Foundation

enum LocalStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ApplifeTracke", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func fileURL(_ name: String) -> URL {
        directory.appendingPathComponent(name + ".json")
    }

    static func save<T: Encodable>(_ value: T, name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: fileURL(name), options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let data = try? Data(contentsOf: fileURL(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }

    static func delete(name: String) {
        try? FileManager.default.removeItem(at: fileURL(name))
    }
}
