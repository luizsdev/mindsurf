import Foundation
import os

// Minimal standalone-CLT XCTest compatibility shim so Tests/JarvisTests/ compiles and runs
// without full Xcode. All real Xcode builds continue using Apple's XCTest.framework.

private struct FailureRecord: Sendable {
    let message: String
    let file: StaticString
    let line: UInt
}

private final class ActiveTestState: @unchecked Sendable {
    static let shared = ActiveTestState()
    private let lock = OSAllocatedUnfairLock(initialState: [FailureRecord]())

    func reset() {
        lock.withLock { $0.removeAll() }
    }

    func record(_ message: String, file: StaticString, line: UInt) {
        lock.withLock { $0.append(FailureRecord(message: message, file: file, line: line)) }
    }

    func drain() -> [FailureRecord] {
        lock.withLock {
            let out = $0
            $0.removeAll()
            return out
        }
    }
}

public struct XCTSkip: Error, CustomStringConvertible, Sendable {
    public let message: String
    public let file: StaticString
    public let line: UInt

    public init(_ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
        self.message = message()
        self.file = file
        self.line = line
    }

    public var description: String { message.isEmpty ? "Skipped" : message }
}

private struct UnwrapError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

open class XCTestCase: NSObject {
    open var continueAfterFailure: Bool = true

    public required override init() {
        super.init()
    }

    open func setUp() {}
    open func tearDown() {}
    open func setUpWithError() throws {}
    open func tearDownWithError() throws {}
}

public enum _XCTestRunnerBridge {
    public static func resetFailures() {
        ActiveTestState.shared.reset()
    }

    public static func drainFailures() -> [(message: String, file: String, line: UInt)] {
        ActiveTestState.shared.drain().map { ($0.message, String(describing: $0.file), $0.line) }
    }
}

@inline(__always)
private func formatNote(_ base: String, _ message: () -> String) -> String {
    let extra = message()
    return extra.isEmpty ? base : "\(base) - \(extra)"
}

public func XCTFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    ActiveTestState.shared.record(message.isEmpty ? "XCTFail" : message, file: file, line: line)
}

public func XCTAssertTrue(
    _ expression: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try !expression() {
            ActiveTestState.shared.record(formatNote("XCTAssertTrue failed", message), file: file, line: line)
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertTrue threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertFalse(
    _ expression: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() {
            ActiveTestState.shared.record(formatNote("XCTAssertFalse failed", message), file: file, line: line)
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertFalse threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertNil(
    _ expression: @autoclosure () throws -> Any?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if let value = try expression() {
            ActiveTestState.shared.record(formatNote("XCTAssertNil failed: \(value)", message), file: file, line: line)
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertNil threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertNotNil(
    _ expression: @autoclosure () throws -> Any?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() == nil {
            ActiveTestState.shared.record(formatNote("XCTAssertNotNil failed", message), file: file, line: line)
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertNotNil threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTUnwrap<T>(
    _ expression: @autoclosure () throws -> T?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> T {
    guard let value = try expression() else {
        let note = formatNote("XCTUnwrap failed: expected non-nil value of type \(T.self)", message)
        ActiveTestState.shared.record(note, file: file, line: line)
        throw UnwrapError(message: note)
    }
    return value
}

public func XCTAssertEqual<T: Equatable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if lhs != rhs {
            ActiveTestState.shared.record(
                formatNote("XCTAssertEqual failed: (\"\(lhs)\") is not equal to (\"\(rhs)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertEqual threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertEqual<T: FloatingPoint>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    accuracy: T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        let diff = abs(lhs - rhs)
        if !(diff <= accuracy) {
            ActiveTestState.shared.record(
                formatNote("XCTAssertEqual failed: (\"\(lhs)\") is not equal to (\"\(rhs)\") +/- (\"\(accuracy)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertEqual threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertNotEqual<T: Equatable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if lhs == rhs {
            ActiveTestState.shared.record(
                formatNote("XCTAssertNotEqual failed: (\"\(lhs)\") is equal to (\"\(rhs)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertNotEqual threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertGreaterThan<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs > rhs) {
            ActiveTestState.shared.record(
                formatNote("XCTAssertGreaterThan failed: (\"\(lhs)\") is not greater than (\"\(rhs)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertGreaterThan threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertGreaterThanOrEqual<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs >= rhs) {
            ActiveTestState.shared.record(
                formatNote("XCTAssertGreaterThanOrEqual failed: (\"\(lhs)\") is less than (\"\(rhs)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertGreaterThanOrEqual threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertLessThan<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs < rhs) {
            ActiveTestState.shared.record(
                formatNote("XCTAssertLessThan failed: (\"\(lhs)\") is not less than (\"\(rhs)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertLessThan threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertLessThanOrEqual<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs <= rhs) {
            ActiveTestState.shared.record(
                formatNote("XCTAssertLessThanOrEqual failed: (\"\(lhs)\") is greater than (\"\(rhs)\")", message),
                file: file,
                line: line
            )
        }
    } catch {
        ActiveTestState.shared.record(formatNote("XCTAssertLessThanOrEqual threw error: \(error)", message), file: file, line: line)
    }
}

public func XCTAssertThrowsError<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ errorHandler: (any Error) -> Void = { _ in }
) {
    do {
        _ = try expression()
        ActiveTestState.shared.record(
            formatNote("XCTAssertThrowsError failed: did not throw an error", message),
            file: file,
            line: line
        )
    } catch {
        errorHandler(error)
    }
}

public func XCTAssertNoThrow<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        _ = try expression()
    } catch {
        ActiveTestState.shared.record(
            formatNote("XCTAssertNoThrow failed: threw error \"\(error)\"", message),
            file: file,
            line: line
        )
    }
}
