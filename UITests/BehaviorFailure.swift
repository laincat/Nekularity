import XCTest

struct BehaviorFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
