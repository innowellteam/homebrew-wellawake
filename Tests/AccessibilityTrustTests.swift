import ApplicationServices

@main
struct AccessibilityTrustTests {
    static func main() {
        for _ in 0..<1_000 {
            precondition(accessibilityProcessIsTrusted() == AXIsProcessTrusted())
        }
        print("accessibility trust check passed")
    }
}
