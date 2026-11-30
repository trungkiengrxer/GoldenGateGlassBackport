// Sandboxed helper binary used by activity-tests (Review Focus 3): verifies a sandboxed client cannot look up
// a generic Mach port name but can reach the island through its own app-group alias port name.
import Foundation

@main enum ActivitySandboxClient {
    static func main() {
        let genericName = CommandLine.arguments.dropFirst().first ?? activityPortName
        let generic = IslandClientTransport(names: [genericName])
        print("lookup generic:", generic.isConnected ? "connected" : "failed")

        let alias = IslandClientTransport(names: IslandClientTransport.defaultNames())
        if let rep = alias.send(.hello, HelloRequest(version: activityProtocolVersion, pid: getpid(),
                                                     bundleID: Bundle.main.bundleIdentifier ?? "test.ggisland.client"),
                                reply: HelloReply.self) {
            print("hello alias: token \(rep.token)")
        } else {
            print("hello alias: failed")
        }
    }
}
