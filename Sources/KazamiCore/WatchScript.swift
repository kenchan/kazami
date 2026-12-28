import Foundation

// The script behind the watches. Kazami keeps it in the home, like the patrol script, with the catalog filled in.
extension Templates {
    static let watchScriptPath = "bin/kazami-watch"

    static let watchScript = watchScriptSource
        .replacingOccurrences(of: "__KINDS__", with: "{" + WatchCatalog.all.map { t in
            pythonString(t.id) + ": (" + [t.title, t.schedule, t.steps].map(pythonString).joined(separator: ", ") + ")"
        }.joined(separator: ",\n         ") + "}")
        .replacingOccurrences(of: "__LOG__", with: pythonString(watchLogPath))
        .replacingOccurrences(of: "__UNSET__", with: pythonString(WatchCatalog.toolsUnset))

    /// Python/kazami-watch.py, which the build puts into the program. The newline at its end stays out.
    private static let watchScriptSource = String(decoding: PackageResources.kazami_watch_py, as: UTF8.self)
        .trimmingCharacters(in: .newlines)
}
