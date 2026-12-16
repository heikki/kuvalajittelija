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
