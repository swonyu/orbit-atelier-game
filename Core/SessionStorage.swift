import Foundation

/// Verifies the value accepted by local preferences. This is not a disk-flush or
/// power-loss durability guarantee; callers must keep a failed session in memory.
enum SessionStorage {
    @discardableResult
    static func writeAndVerify(_ data: Data, forKey key: String, in defaults: UserDefaults) -> Bool {
        defaults.set(data, forKey: key)
        return defaults.data(forKey: key) == data
    }
}
