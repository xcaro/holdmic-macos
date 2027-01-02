import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func check(_ condition: @autoclosure () throws -> Bool, file: StaticString = #fileID, line: UInt = #line) throws {
    if try !condition() { throw Failure("\(file):\(line)") }
}

private var passed = 0
private var failed = 0

@MainActor
func test(_ id: String, _ body: @MainActor (Fixture) throws -> Void) {
    do {
        try body(Fixture())
        passed += 1
        print("PASS \(id)")
    } catch {
        failed += 1
        print("FAIL \(id) — \(error)")
    }
}

@main enum Runner {
    @MainActor
    static func main() {
        concurrencyBehavior()
        microphoneBehavior()
        channelChangeBehavior()
        microphoneAppsBehavior()
        recoveryBehavior()
        shortcutBehavior()
        presentationBehavior()
        lifecycleBehavior()
        compatibilityBehavior()
        safetyBehavior()
        privacyBehavior()
        print("\(passed) passed, \(failed) failed")
        if failed != 0 { exit(1) }
    }
}
