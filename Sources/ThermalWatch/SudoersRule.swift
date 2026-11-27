import Foundation

/// The sudoers rule that lets the app run its powermetrics command, and nothing else, without a password.
enum SudoersRule {
    static let path = "/etc/sudoers.d/thermal-watch"
    static let command = ([PowerMetrics.executable] + PowerMetrics.arguments).joined(separator: " ")

    enum Outcome {
        case installed
        case canceled
        case failed(String)
    }

    /// `<user> ALL = (root) NOPASSWD: <command>`; nil for a user name that would need escaping in sudoers.
    static var rule: String? {
        let user = NSUserName()
        guard user.range(of: "^[A-Za-z0-9_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil else { return nil }
        return "\(user) ALL = (root) NOPASSWD: \(command)"
    }

    /// Writes the rule as root after the system administrator-password prompt. The rule never passes through a
    /// user-writable file, and `visudo` checks it before it is moved into place.
    static func install(completion: @escaping (Outcome) -> Void) {
        guard let rule else {
            completion(.failed("User name \(NSUserName()) needs a hand-written sudoers rule."))
            return
        }
        let shell = [
            "set -e",
            "d=/private/etc/sudoers.d",
            "/bin/mkdir -p $d",
            "t=$(/usr/bin/mktemp $d/.thermal-watch.XXXXXX)",  // names with a dot are skipped by sudo
            "trap '/bin/rm -f \"$t\"' EXIT",
            "/bin/echo '\(rule)' > \"$t\"",
            "/bin/chmod 0440 \"$t\"",
            "/usr/sbin/visudo -cqf \"$t\"",
            "/bin/mv -f \"$t\" $d/thermal-watch",
        ].joined(separator: "; ")
        let script = "do shell script \(appleScriptString(shell)) with prompt "
            + "\(appleScriptString("ThermalWatch wants to let powermetrics run without a password.")) "
            + "with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        process.terminationHandler = { process in
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let outcome: Outcome = process.terminationStatus == 0 ? .installed
                : message.contains("(-128)") ? .canceled
                : .failed(message)
            DispatchQueue.main.async { completion(outcome) }
        }
        do {
            try process.run()
        } catch {
            completion(.failed(error.localizedDescription))
        }
    }

    private static func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
