import Foundation
import Darwin

let cliVersion = "1.0.0"

// MARK: - Helpers

func fprintErr(_ msg: String) {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
}

func runCommand(_ launchPath: String, _ args: [String]) -> (status: Int32, stdout: String, stderr: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: launchPath)
    p.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe
    do {
        try p.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (
            p.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    } catch {
        return (1, "", error.localizedDescription)
    }
}

func getPendingApprovalsText() -> String? {
    let res = runCommand("/usr/bin/xcrun", ["mcp-server", "status"])
    let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
    if combined.contains("Pending approvals:") {
        return combined
    }
    return nil
}

func prettyJSON(_ obj: Any) -> String {
    guard JSONSerialization.isValidJSONObject(obj),
          let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
          let str = String(data: data, encoding: .utf8) else {
        return "\(obj)"
    }
    return str
}

func sanitizeStem(_ name: String) -> String {
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
    var out = ""
    var prevUnderscore = false
    for scalar in name.unicodeScalars {
        if allowed.contains(scalar) {
            out.unicodeScalars.append(scalar)
            prevUnderscore = false
        } else if !prevUnderscore {
            out.append("_")
            prevUnderscore = true
        }
    }
    return out.isEmpty ? "Preview" : out
}

// MARK: - MCP JSON-RPC Stdio Client

enum MCPError: Error, CustomStringConvertible {
    case permissionRequired(String)
    case timedOut(Double)
    case processExited(String)
    case rpcError(String)
    case toolError(String)

    var description: String {
        switch self {
        case .permissionRequired(let m): return m
        case .timedOut(let s): return "Timed out after \(Int(s))s waiting for Xcode MCP response."
        case .processExited(let e): return "xcrun mcpbridge exited unexpectedly. stderr: \(e)"
        case .rpcError(let e): return "MCP error: \(e)"
        case .toolError(let e): return e
        }
    }
}

final class MCPClient {
    private let proc = Process()
    private let inPipe = Pipe()
    private let outPipe = Pipe()
    private let errPipe = Pipe()
    private let timeout: Double
    private let checkApprovalAfter: Double
    private var nextId = 0
    private var readBuffer = Data()

    init(timeout: Double = 180.0, checkApprovalAfter: Double = 4.0) throws {
        self.timeout = timeout
        self.checkApprovalAfter = checkApprovalAfter

        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        proc.arguments = ["mcpbridge"]
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        try initialize()
    }

    func close() {
        if proc.isRunning {
            proc.terminate()
            let deadline = Date().addingTimeInterval(2.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }

    private func send(_ payload: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: payload, options: [])
        inPipe.fileHandleForWriting.write(data)
        inPipe.fileHandleForWriting.write(Data("\n".utf8))
    }

    private func readLine(deadline: Date, checkApprovals: Bool, approvalChecked: inout Bool) throws -> String {
        let fd = outPipe.fileHandleForReading.fileDescriptor
        while true {
            if let nlIdx = readBuffer.firstIndex(of: 0x0A) {
                let lineData = readBuffer.subdata(in: readBuffer.startIndex..<nlIdx)
                readBuffer.removeSubrange(readBuffer.startIndex...nlIdx)
                return String(data: lineData, encoding: .utf8) ?? ""
            }

            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw MCPError.timedOut(timeout)
            }

            let waitFor = (checkApprovals && !approvalChecked) ? min(remaining, checkApprovalAfter) : remaining
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let timeoutMs = Int32(max(1, min(Double(Int32.max), waitFor * 1000.0)))
            let rc = poll(&pfd, 1, timeoutMs)

            if rc == 0 {
                if checkApprovals && !approvalChecked {
                    approvalChecked = true
                    if let pending = getPendingApprovalsText() {
                        throw MCPError.permissionRequired(
                            """
                            Xcode headless MCP requires one-time owner approval:

                            \(pending)

                            Approve permanently in Terminal with:
                              sudo xcrun mcp-server approve <AGENT_ID> --always
                              sudo xcrun mcp-server allow-folder <PROJECTS_DIR> --always
                            """
                        )
                    }
                }
                continue
            } else if rc < 0 {
                if errno == EINTR { continue }
                throw MCPError.processExited("poll failed with errno \(errno)")
            }

            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                readBuffer.append(chunk, count: n)
            } else if n == 0 {
                let errData = errPipe.fileHandleForReading.availableData
                let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw MCPError.processExited(errStr)
            } else {
                if errno == EINTR || errno == EAGAIN { continue }
                throw MCPError.processExited("read failed with errno \(errno)")
            }
        }
    }

    private func readResponse(expectedId: Int, checkApprovals: Bool) throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        var approvalChecked = false
        while true {
            let line = try readLine(deadline: deadline, checkApprovals: checkApprovals, approvalChecked: &approvalChecked)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let data = line.data(using: .utf8),
                  let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            if let id = msg["id"] as? Int, id == expectedId {
                if let err = msg["error"] {
                    throw MCPError.rpcError(prettyJSON(err))
                }
                return (msg["result"] as? [String: Any]) ?? [:]
            }
        }
    }

    private func initialize() throws {
        nextId += 1
        let reqId = nextId
        try send([
            "jsonrpc": "2.0",
            "id": reqId,
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-03-26",
                "capabilities": [:],
                "clientInfo": [
                    "name": "swiftui-preview-cli",
                    "version": cliVersion
                ]
            ]
        ])
        _ = try readResponse(expectedId: reqId, checkApprovals: false)
        try send([
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ])
    }

    func callTool(name: String, arguments: [String: Any]) throws -> [String: Any] {
        nextId += 1
        let reqId = nextId
        try send([
            "jsonrpc": "2.0",
            "id": reqId,
            "method": "tools/call",
            "params": [
                "name": name,
                "arguments": arguments
            ]
        ])
        return try readResponse(expectedId: reqId, checkApprovals: true)
    }
}

func parseToolPayload(_ result: [String: Any]) -> (payload: Any?, images: [[String: Any]]) {
    var images: [[String: Any]] = []
    var texts: [String] = []

    if let content = result["content"] as? [[String: Any]] {
        for item in content {
            let kind = item["type"] as? String
            if kind == "image" {
                images.append(item)
            } else if kind == "text", let txt = item["text"] as? String {
                texts.append(txt)
            }
        }
    }

    if let structured = result["structuredContent"] {
        return (structured, images)
    }
    let joined = texts.filter { !$0.isEmpty }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    if joined.isEmpty {
        return (nil, images)
    }
    if let data = joined.data(using: .utf8),
       let parsed = try? JSONSerialization.jsonObject(with: data) {
        return (parsed, images)
    }
    return (joined, images)
}

func ensureWorkspace(client: MCPClient, projectPath: String) throws -> String {
    let expanded = (projectPath as NSString).expandingTildeInPath
    let absPath = URL(fileURLWithPath: expanded).standardizedFileURL.path

    // Check open workspaces first (if agent is not yet approved, XcodeListWorkspaces returns an error — fall through to XcodeOpenWorkspace!)
    if let listRes = try? client.callTool(name: "XcodeListWorkspaces", arguments: [:]),
       (listRes["isError"] as? Bool) != true {
        let (data, _) = parseToolPayload(listRes)
        if let dict = data as? [String: Any],
           let workspaces = dict["workspaces"] as? [[String: Any]] {
            for ws in workspaces {
                if (ws["path"] as? String) == absPath {
                    if let wid = ws["identifier"] as? String, !wid.isEmpty {
                        return wid
                    }
                    return absPath
                }
            }
        }
    }

    let openRes = try client.callTool(name: "XcodeOpenWorkspace", arguments: ["path": absPath])
    let (opened, _) = parseToolPayload(openRes)
    if (openRes["isError"] as? Bool) == true {
        throw MCPError.toolError("XcodeOpenWorkspace failed: \(opened ?? "unknown error")")
    }
    if let dict = opened as? [String: Any] {
        for key in ["workspaceIdentifier", "identifier"] {
            if let val = dict[key] as? String, !val.isEmpty {
                return val
            }
        }
    }
    return absPath
}

// MARK: - Subcommands

func cmdStatus() -> Int32 {
    let res = runCommand("/usr/bin/xcrun", ["mcp-server", "status", "--format", "json"])
    let out = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    if !out.isEmpty { print(out) } else if !err.isEmpty { print(err) }
    return res.status
}

func cmdInfo(project: String) throws -> Int32 {
    let client = try MCPClient()
    defer { client.close() }
    let wsId = try ensureWorkspace(client: client, projectPath: project)
    let (schemes, _) = parseToolPayload(try client.callTool(name: "XcodeListSchemes", arguments: ["workspaceIdentifier": wsId]))
    let (dests, _) = parseToolPayload(try client.callTool(name: "XcodeListRunDestinations", arguments: ["workspaceIdentifier": wsId]))
    let summary: [String: Any] = [
        "workspaceIdentifier": wsId,
        "schemes": schemes ?? NSNull(),
        "destinations": dests ?? NSNull()
    ]
    print(prettyJSON(summary))
    return 0
}

struct RenderArgs {
    var project: String = ""
    var file: String = ""
    var index: Int = 0
    var scheme: String? = nil
    var device: String? = nil
    var platform: String? = nil
    var osVersion: String? = nil
    var destId: String? = nil
    var variants: [String] = []
    var locale: String? = nil
    var mode: String? = nil
    var delay: Int? = nil
    var timeout: Int = 120
    var outPath: String? = nil
    var showOverrides: Bool = false
}

func cmdRender(_ args: RenderArgs) throws -> Int32 {
    let client = try MCPClient(timeout: Double(args.timeout) + 30.0)
    defer { client.close() }

    let wsId = try ensureWorkspace(client: client, projectPath: args.project)
    if let scheme = args.scheme, !scheme.isEmpty {
        let sw = try client.callTool(name: "XcodeSwitchScheme", arguments: [
            "workspaceIdentifier": wsId,
            "schemeName": scheme
        ])
        if (sw["isError"] as? Bool) == true {
            let (payload, _) = parseToolPayload(sw)
            fprintErr("Warning: XcodeSwitchScheme failed: \(payload ?? "unknown error")")
        }
    }

    var toolArgs: [String: Any] = [
        "workspaceIdentifier": wsId,
        "sourceFilePath": args.file,
        "previewDefinitionIndexInFile": args.index,
        "timeout": args.timeout
    ]
    if let mode = args.mode { toolArgs["displayMode"] = mode }
    if let delay = args.delay { toolArgs["snapshotDelay"] = delay }
    if let locale = args.locale { toolArgs["previewLocalizationOverride"] = locale }

    var dest: [String: String] = [:]
    if let device = args.device { dest["deviceModelName"] = device }
    if let platform = args.platform { dest["platformName"] = platform }
    if let osVer = args.osVersion { dest["systemVersion"] = osVer }
    if let destId = args.destId { dest["identifier"] = destId }
    if !dest.isEmpty {
        toolArgs["preferredRenderDestination"] = dest
    }

    if !args.variants.isEmpty {
        var variantMap: [String: String] = [:]
        for pair in args.variants {
            guard let eq = pair.firstIndex(of: "=") else {
                fprintErr("Invalid --variant '\(pair)'; expected Key=Value")
                return 2
            }
            let k = pair[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let v = pair[pair.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            variantMap[k] = v
        }
        toolArgs["previewVariantOverrides"] = variantMap
    }

    let res = try client.callTool(name: "RenderPreview", arguments: toolArgs)
    let (payload, images) = parseToolPayload(res)
    if (res["isError"] as? Bool) == true {
        fprintErr(prettyJSON(["error": payload ?? "RenderPreview failed"]))
        return 1
    }

    let fm = FileManager.default
    let outURL: URL
    if let explicit = args.outPath, !explicit.isEmpty {
        let expanded = (explicit as NSString).expandingTildeInPath
        outURL = URL(fileURLWithPath: expanded).standardizedFileURL
    } else {
        let stem = sanitizeStem(URL(fileURLWithPath: args.file).deletingPathExtension().lastPathComponent)
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("swiftui-previews")
        outURL = dir.appendingPathComponent("\(stem)_p\(args.index)_\(Int(Date().timeIntervalSince1970)).png")
    }
    try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    var savedPath: String? = nil
    if let firstImg = images.first,
       let b64 = firstImg["data"] as? String,
       let raw = Data(base64Encoded: b64) {
        try raw.write(to: outURL)
        savedPath = outURL.path
    } else if let dict = payload as? [String: Any] {
        var candidates: [String] = []
        if let snap = dict["snapshot"] as? [String: Any], let p = snap["path"] as? String {
            candidates.append(p)
        }
        for key in ["previewSnapshotPath", "snapshotPath", "imagePath", "filePath", "path"] {
            if let p = dict[key] as? String { candidates.append(p) }
        }
        for c in candidates where fm.fileExists(atPath: c) {
            if fm.fileExists(atPath: outURL.path) { try? fm.removeItem(at: outURL) }
            try fm.copyItem(atPath: c, toPath: outURL.path)
            savedPath = outURL.path
            break
        }
    }

    var summary: [String: Any] = [
        "workspaceIdentifier": wsId,
        "sourceFilePath": args.file,
        "previewIndex": args.index,
        "savedImage": savedPath ?? NSNull()
    ]
    if let dict = payload as? [String: Any] {
        for k in ["displayName", "sourceLineNumber", "renderedDestination", "errors", "warnings"] {
            if let val = dict[k] {
                if let arr = val as? [Any], arr.isEmpty { continue }
                summary[k] = val
            }
        }
        if args.showOverrides, let so = dict["supportedOverrides"] {
            summary["supportedOverrides"] = so
        } else if let so = dict["supportedOverrides"] as? [String: Any] {
            var groups: [String: Any] = [:]
            if let dm = so["displayModes"] { groups["displayModes"] = dm }
            if let pv = so["previewVariants"] { groups["previewVariants"] = pv }
            if let locs = so["localizations"] { groups["localizations"] = locs }
            if let dests = so["renderDestinations"] as? [Any] { groups["destinationCount"] = dests.count }
            summary["availableOverrideGroups"] = groups
        }
    } else if let payload = payload {
        summary["rawResponse"] = payload
    }

    print(prettyJSON(summary))
    return savedPath != nil ? 0 : 2
}

// MARK: - CLI Parsing

func printUsage() {
    print("""
    swiftui-preview-cli \(cliVersion) — Render SwiftUI #Preview snapshots via Xcode 27.2+ headless MCP.

    USAGE:
      swiftui-preview-cli status
      swiftui-preview-cli info --project <App.xcodeproj>
      swiftui-preview-cli render --project <App.xcodeproj> --file <Relative/View.swift> [options]
      swiftui-preview-cli --version

    RENDER OPTIONS:
      --project <path>        Path to .xcodeproj or .xcworkspace (required)
      --file <path>           Project-relative Swift file path (required)
      --index <n>             Zero-based #Preview index in file (default: 0)
      --scheme <name>         Optional Xcode scheme name
      --device <model>        Device model name (e.g. 'iPhone 18 Pro', 'iPhone Duo')
      --platform <name>       Platform name (e.g. 'iOS Simulator', 'macOS')
      --os <version>          OS version (e.g. '27.2')
      --dest-id <id>          Exact destination identifier from supportedOverrides
      --variant <Key=Value>   Preview variant override (repeatable)
      --locale <code>         Locale identifier override (e.g. 'en', 'ja')
      --mode <static|interactive>
                              Display mode (default: static)
      --delay <seconds>       Snapshot delay in seconds (interactive mode)
      --timeout <seconds>     Render timeout in seconds (default: 120)
      --out <path>            Output PNG path (defaults to /tmp/swiftui-previews/...)
      --show-overrides        Print full supportedOverrides (all devices & variants)
      -v, --version           Print CLI version
      -h, --help              Show this help
    """)
}

let rawArgs = CommandLine.arguments
if rawArgs.count <= 1 || rawArgs[1] == "-h" || rawArgs[1] == "--help" {
    printUsage()
    exit(0)
}
if rawArgs[1] == "-v" || rawArgs[1] == "--version" || rawArgs[1] == "version" {
    print(cliVersion)
    exit(0)
}

func requireNext(_ flag: String, _ i: inout Int) -> String {
    guard i + 1 < rawArgs.count else {
        fprintErr("Error: Missing value for \(flag)")
        exit(2)
    }
    i += 1
    return rawArgs[i]
}

do {
    switch rawArgs[1] {
    case "status":
        exit(cmdStatus())

    case "info":
        var project = ""
        var i = 2
        while i < rawArgs.count {
            let a = rawArgs[i]
            if a == "--project" { project = requireNext(a, &i) }
            else if a == "-h" || a == "--help" { printUsage(); exit(0) }
            else { fprintErr("Unknown argument: \(a)"); exit(2) }
            i += 1
        }
        guard !project.isEmpty else {
            fprintErr("Error: --project is required for 'info'.")
            exit(2)
        }
        exit(try cmdInfo(project: project))

    case "render":
        var r = RenderArgs()
        var i = 2
        while i < rawArgs.count {
            let a = rawArgs[i]
            switch a {
            case "--project": r.project = requireNext(a, &i)
            case "--file": r.file = requireNext(a, &i)
            case "--index":
                let v = requireNext(a, &i)
                guard let n = Int(v) else { fprintErr("Invalid --index: \(v)"); exit(2) }
                r.index = n
            case "--scheme": r.scheme = requireNext(a, &i)
            case "--device": r.device = requireNext(a, &i)
            case "--platform": r.platform = requireNext(a, &i)
            case "--os": r.osVersion = requireNext(a, &i)
            case "--dest-id": r.destId = requireNext(a, &i)
            case "--variant": r.variants.append(requireNext(a, &i))
            case "--locale": r.locale = requireNext(a, &i)
            case "--mode":
                let v = requireNext(a, &i)
                guard v == "static" || v == "interactive" else { fprintErr("Invalid --mode: \(v)"); exit(2) }
                r.mode = v
            case "--delay":
                let v = requireNext(a, &i)
                guard let n = Int(v) else { fprintErr("Invalid --delay: \(v)"); exit(2) }
                r.delay = n
            case "--timeout":
                let v = requireNext(a, &i)
                guard let n = Int(v) else { fprintErr("Invalid --timeout: \(v)"); exit(2) }
                r.timeout = n
            case "--out": r.outPath = requireNext(a, &i)
            case "--show-overrides": r.showOverrides = true
            case "-h", "--help": printUsage(); exit(0)
            default:
                fprintErr("Unknown argument: \(a)")
                exit(2)
            }
            i += 1
        }
        guard !r.project.isEmpty, !r.file.isEmpty else {
            fprintErr("Error: --project and --file are required for 'render'.")
            exit(2)
        }
        exit(try cmdRender(r))

    default:
        fprintErr("Unknown command: \(rawArgs[1])")
        printUsage()
        exit(2)
    }
} catch let err as MCPError {
    fprintErr(err.description)
    if case .permissionRequired = err { exit(3) }
    exit(1)
} catch {
    fprintErr("Error: \(error.localizedDescription)")
    exit(1)
}
