import Foundation

/// One `powermetrics --samplers cpu_power` sample.
struct PowerSample: TimedSample {
    struct Cluster {
        let name: String
        /// Average frequency of its cores while active, weighted by active time; nil when none ran.
        let mhz: Double?
        /// Mean of its cores' active share, 0...1.
        let active: Double
        let cores: [Core]
    }

    struct Core {
        let cpu: Int
        /// Average frequency while active; nil when the core did not run during the sample.
        let mhz: Double?
        /// Share of the sample the core was not idle, 0...1.
        let active: Double
    }

    let date: Date
    let cpuWatts: Double?
    let gpuWatts: Double?
    /// CPU + GPU + ANE.
    let combinedWatts: Double?
    let clusters: [Cluster]
}

extension PowerSample {
    /// Parses one document of `powermetrics -f plist` output.
    init?(plist data: Data) {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let processor = root["processor"] as? [String: Any],
              let clusters = processor["clusters"] as? [[String: Any]], !clusters.isEmpty
        else { return nil }

        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        func watts(_ key: String) -> Double? { number(processor[key]).map { $0 / 1000 } }  // reported in mW

        self.init(
            date: root["timestamp"] as? Date ?? Date(),
            cpuWatts: watts("cpu_power"),
            gpuWatts: watts("gpu_power"),
            combinedWatts: watts("combined_power"),
            clusters: clusters.map { cluster in
                let cores = (cluster["cpus"] as? [[String: Any]] ?? []).map { cpu in
                    Core(cpu: Int(number(cpu["cpu"]) ?? -1),
                         mhz: number(cpu["freq_hz"]).flatMap { $0 > 0 ? $0 / 1e6 : nil },
                         active: min(max(1 - (number(cpu["idle_ratio"]) ?? 1), 0), 1))
                }
                // The cluster's own idle_ratio and freq_hz disagree with its CPUs' (on an M4: E-Cluster 3% active
                // while its cores were 6-29% active; P-Cluster 0 MHz while its cores ran at 2.1-2.4 GHz), so the
                // cluster figures come from the cores.
                let activeTime = cores.reduce(0) { $0 + ($1.mhz == nil ? 0 : $1.active) }
                return Cluster(
                    name: cluster["name"] as? String ?? "Cluster",
                    mhz: activeTime > 0 ? cores.reduce(0) { $0 + ($1.mhz ?? 0) * $1.active } / activeTime : nil,
                    active: cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.active } / Double(cores.count),
                    cores: cores)
            })
    }
}

/// Splits `powermetrics -f plist` output into its plist documents.
struct PlistStream {
    private static let documentEnd = Data("</plist>".utf8)
    private var buffer = Data()

    /// Adds a chunk of output and returns the documents it completed.
    mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var documents: [Data] = []
        // Split at the closing tag rather than the NUL that separates documents: with line-buffered output, the NUL
        // after a document arrives only with the next one.
        while let end = buffer.range(of: Self.documentEnd) {
            let document = buffer[buffer.startIndex..<end.upperBound]
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
            documents.append(Data(document.drop { $0 == 0 || $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }))
        }
        if buffer.count > 1 << 22 {
            buffer.removeAll()  // never a document: don't grow without bound
        }
        return documents
    }
}

/// Runs powermetrics through `sudo -n` and parses its output on a background thread.
final class PowerMetrics {
    static let executable = "/usr/bin/powermetrics"
    /// The sudoers rule allows exactly this argument list (see `SudoersRule`).
    static let arguments = ["--samplers", "cpu_power", "-i", "2000", "-f", "plist", "-b", "1"]
    static let interval: TimeInterval = 2

    enum Failure {
        /// sudo wants a password: there is no sudoers rule for the command.
        case needsPassword
        case exited(String)
    }

    private var process: Process?

    /// Starts powermetrics. `onSample` is called for each sample and `onExit` once when it stops, with the number of
    /// samples it produced; both on the main queue.
    func start(onSample: @escaping (PowerSample) -> Void, onExit: @escaping (Failure, Int) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", Self.executable] + Self.arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            onExit(.exited(error.localizedDescription), 0)
            return
        }
        self.process = process

        let reader = Thread {
            var stream = PlistStream()
            var samples = 0
            var loggedBadDocument = false
            var chunk = [UInt8](repeating: 0, count: 1 << 16)
            let fd = output.fileHandleForReading.fileDescriptor
            while true {
                let count = read(fd, &chunk, chunk.count)
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { break }
                for document in stream.append(Data(chunk[0..<count])) {
                    guard let sample = PowerSample(plist: document) else {
                        if !loggedBadDocument {
                            loggedBadDocument = true
                            let head = String(decoding: document.prefix(300), as: UTF8.self)
                            log.error("Unreadable powermetrics sample: \(head, privacy: .public)")
                        }
                        continue
                    }
                    samples += 1
                    DispatchQueue.main.async { onSample(sample) }
                }
            }
            process.waitUntilExit()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let failure: Failure = message.hasPrefix("sudo:")
                ? .needsPassword
                : .exited(message.isEmpty ? "powermetrics exited with status \(process.terminationStatus)" : message)
            let total = samples
            DispatchQueue.main.async { onExit(failure, total) }
        }
        reader.name = "powermetrics"
        reader.start()
    }

    /// sudo runs as root, so the user can't always signal it. If this fails, powermetrics stops at its next write
    /// after the app exits and the pipe closes.
    func stop() {
        process?.terminate()
    }
}
