import Darwin
import Foundation
import MCP
import StudioMCPBridge
import ToonCore
import ToonMetal

@main
struct ToonStudioMCPCommand {
    static func main() async {
        let isHeadless = CommandLine.arguments.dropFirst().contains("--headless")
        let executor: any StudioMCPToolExecutor = isHeadless
            ? HeadlessStudioExecutor()
            : LiveStudioExecutor()
        let server = await StudioMCPServer.makeServer(executor: executor)
        let transport = DrainingStdioTransport()

        do {
            try await server.start(transport: transport)
            await server.waitUntilCompleted()
            try await transport.waitUntilDrained()
        } catch {
            FileHandle.standardError.write(Data("ToonStudioMCP: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
