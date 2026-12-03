import Foundation
import TraceCore

// The `trace` command: reads Trace's database and prints what was asked for.
// Everything it can do is in `CommandLineTool`; this file finds the database
// and reports failures.

/// Where Trace keeps its records.
func usualDatabase() -> String {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
    return support.appendingPathComponent("Trace/trace.sqlite").path
}

/// The version of the Trace.app this tool sits in, at Contents/Helpers.
func bundledVersion() -> String {
    let tool = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let plist = tool.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    let info = NSDictionary(contentsOf: plist)
    return info?["CFBundleShortVersionString"] as? String ?? ""
}

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data(("trace: " + message + "\n").utf8))
    exit(code)
}

do {
    let text = try CommandLineTool.run(Array(CommandLine.arguments.dropFirst()), version: bundledVersion()) { path in
        try EventStore(readingAt: path ?? usualDatabase())
    }
    FileHandle.standardOutput.write(Data(text.utf8))
} catch let failure as CommandLineTool.Failure {
    fail(failure.message, code: failure.isUsage ? 2 : 1)
} catch StoreError.missing(let path) {
    fail("There is no Trace database at \(path). Open Trace once so that it starts recording.", code: 1)
} catch StoreError.outdated {
    fail("This database comes from an older Trace. Open Trace once to bring it up to date.", code: 1)
} catch {
    fail("The database could not be read: \(error.localizedDescription)", code: 1)
}
