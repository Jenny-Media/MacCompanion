// Unsigned video QA only. The six decoder sources import RFBProtocol for
// logging. Do not link the upstream logger, environment switches or relay.
package enum VNCDiagnostics {
    package static func isEnabled(_ key: String) -> Bool { false }
}

package struct VNCLogger: Sendable {
    package init(category: String) {}
    package func debug(_ message: @autoclosure () -> String) {}
    package func info(_ message: @autoclosure () -> String) {}
    package func warning(_ message: @autoclosure () -> String) {}
    package func error(_ message: @autoclosure () -> String) {}
}
