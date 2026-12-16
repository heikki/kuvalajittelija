import Foundation

/// Runs async work for each item of a list with a limit on the tasks at a time.
nonisolated enum Parallel {
    /// Runs the work for each item, at most `width` items at a time. Gives the results in the order of the items.
    /// The progress gets the number of the finished items after each item.
    static func map<T: Sendable, R: Sendable>(_ items: [T], width: Int, progress: (@Sendable (Int) async -> Void)? = nil,
                                              _ work: @escaping @Sendable (T) async -> R) async -> [R] {
        await withTaskGroup(of: (Int, R).self) { tasks in
            var out = [R?](repeating: nil, count: items.count)
            var next = 0, done = 0
            func start(_ tasks: inout TaskGroup<(Int, R)>) {
                let i = next, item = items[i]
                next += 1
                tasks.addTask { (i, await work(item)) }
            }
            while next < min(width, items.count) { start(&tasks) }
            for await (i, r) in tasks {
                out[i] = r
                done += 1
                await progress?(done)
                if next < items.count { start(&tasks) }
            }
            return out.map { $0! }
        }
    }
}

/// Lets at most a given number of tasks work at a time. The other tasks wait in their order.
actor Gate {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ width: Int) { free = width }

    func enter() async {
        if free > 0 { free -= 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}

/// Keeps data by a key up to a limit of bytes. The system removes old data when the memory is low.
/// NSCache is safe in all threads, so the class is too.
nonisolated final class DataCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSData>()

    init(limit: Int) { cache.totalCostLimit = limit }

    subscript(key: String) -> Data? {
        get { cache.object(forKey: key as NSString) as Data? }
        set {
            if let newValue { cache.setObject(newValue as NSData, forKey: key as NSString, cost: newValue.count) }
            else { cache.removeObject(forKey: key as NSString) }
        }
    }
}
