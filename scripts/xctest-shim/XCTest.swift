// A minimal stand-in for XCTest so the suite can run with only the Command Line Tools installed.
// Xcode builds and CI use Apple's XCTest instead. Only the features this project uses are provided.
@_exported import AppKit
@_exported import Carbon
@_exported import Foundation

@objcMembers open class XCTestCase: NSObject { public override required init() { super.init() } }

public enum Shim {
    static var failures: [String] = []
    static func fail(_ message: String, _ file: StaticString, _ line: UInt) {
        failures.append("\((("\(file)") as NSString).lastPathComponent):\(line): \(message)")
    }

    /// Runs every test method and exits with a status. `--shard i/n` runs every n-th test.
    public static func main() -> Never {
        let args = CommandLine.arguments
        var shard = (0, 1)
        if let i = args.firstIndex(of: "--shard"), args.count > i + 1 {
            let parts = args[i + 1].split(separator: "/").compactMap { Int($0) }
            if parts.count == 2 { shard = (parts[0], parts[1]) }
        }
        var count: UInt32 = 0
        var tests: [(XCTestCase.Type, Selector)] = []
        // Only this executable's classes are visited: some system classes cannot be messaged safely.
        if let names = objc_copyClassNamesForImage(class_getImageName(XCTestCase.self)!, &count) {
            for i in 0..<Int(count) {
                guard let found = objc_getClass(names[i]) as? AnyClass, class_getSuperclass(found) === XCTestCase.self,
                      let type = found as? XCTestCase.Type else { continue }
                var methods: UInt32 = 0
                guard let found = class_copyMethodList(type, &methods) else { continue }
                for m in 0..<Int(methods) {
                    let selector = method_getName(found[m])
                    if NSStringFromSelector(selector).hasPrefix("test") { tests.append((type, selector)) }
                }
                free(found)
            }
        }
        tests.sort { "\($0.0).\($0.1)" < "\($1.0).\($1.1)" }
        tests = tests.enumerated().filter { $0.offset % shard.1 == shard.0 }.map(\.element)
        setvbuf(stdout, nil, _IOLBF, 0)
        var failed = 0
        for (type, selector) in tests {
            failures = []
            if args.contains("--list") { print("\(type) \(NSStringFromSelector(selector))"); continue }
            let name = NSStringFromSelector(selector)
            autoreleasepool { run(type.init(), selector, name) }
            if !failures.isEmpty {
                failed += 1
                print("FAILED \(type).\(name.components(separatedBy: ":")[0])")
                failures.forEach { print("    \($0)") }
            }
        }
        print("Executed \(tests.count) tests, \(failed) failed")
        exit(failed == 0 && !tests.isEmpty ? 0 : 1)
    }

    private static func run(_ test: XCTestCase, _ selector: Selector, _ name: String) {
        guard let method = class_getInstanceMethod(type(of: test), selector) else { return }
        let imp = method_getImplementation(method)
        if name.hasSuffix("ompletionHandler:") {
            var done = false
            let block: @convention(block) (NSError?) -> Void = { error in
                DispatchQueue.main.async { if let error { fail("threw \(error)", "", 0) }; done = true }
            }
            // A non-throwing async method calls the block without an argument, so its type must differ.
            let plain: @convention(block) () -> Void = { DispatchQueue.main.async { done = true } }
            typealias Function = @convention(c) (AnyObject, Selector, AnyObject) -> Void
            let throwing = throwingTests.contains(name)
            unsafeBitCast(imp, to: Function.self)(test, selector, throwing ? block as AnyObject : plain as AnyObject)
            let limit = Date().addingTimeInterval(40)
            while !done, Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
            if !done { fail("timed out", "", 0) }
        } else if name.hasSuffix("AndReturnError:") {
            typealias Function = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Unmanaged<NSError>?>) -> Bool
            // The error is autoreleased, so it must not be released again here.
            var error: Unmanaged<NSError>?
            if !unsafeBitCast(imp, to: Function.self)(test, selector, &error) {
                fail("threw \(error?.takeUnretainedValue().description ?? "an error")", "", 0)
            }
        } else {
            typealias Function = @convention(c) (AnyObject, Selector) -> Void
            unsafeBitCast(imp, to: Function.self)(test, selector)
        }
    }

    /// Names of `async throws` tests, filled in by scripts/test.sh from the test sources.
    public static var throwingTests: Set<String> = []
}

public func XCTFail(_ message: String = "failed", file: StaticString = #filePath, line: UInt = #line) { Shim.fail(message, file, line) }
public func XCTAssertTrue(_ value: @autoclosure () throws -> Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { if try !value() { Shim.fail("expected true. \(message)", file, line) } } catch { Shim.fail("threw \(error)", file, line) }
}
public func XCTAssertFalse(_ value: @autoclosure () throws -> Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { if try value() { Shim.fail("expected false. \(message)", file, line) } } catch { Shim.fail("threw \(error)", file, line) }
}
public func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let (x, y) = (try a(), try b()); if x != y { Shim.fail("\(x) is not equal to \(y). \(message)", file, line) } } catch { Shim.fail("threw \(error)", file, line) }
}
public func XCTAssertNotEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let x = try a(); if try x == b() { Shim.fail("both are \(x). \(message)", file, line) } } catch { Shim.fail("threw \(error)", file, line) }
}
public func XCTAssertNil(_ value: @autoclosure () throws -> Any?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { if let x = try value() { Shim.fail("\(x) is not nil. \(message)", file, line) } } catch { Shim.fail("threw \(error)", file, line) }
}
public func XCTAssertNotNil(_ value: @autoclosure () throws -> Any?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { if try value() == nil { Shim.fail("is nil. \(message)", file, line) } } catch { Shim.fail("threw \(error)", file, line) }
}
public func XCTAssertThrowsError<T>(_ value: @autoclosure () throws -> T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { _ = try value(); Shim.fail("did not throw. \(message)", file, line) } catch {}
}
public struct XCTUnwrapError: Error {}
public func XCTUnwrap<T>(_ value: @autoclosure () throws -> T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) throws -> T {
    if let x = try value() { return x }
    Shim.fail("could not unwrap. \(message)", file, line)
    throw XCTUnwrapError()
}
