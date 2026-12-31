#if !DEV || os(watchOS)
/// The checks for development aren't in the app that's given to anybody.
enum DevTools {
    @MainActor static func showDemo() {}
    static func run(_ arguments: [String]) -> Bool { false }
}
#endif
