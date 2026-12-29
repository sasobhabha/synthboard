import Foundation

struct SavedRecording: Identifiable, Equatable {
    let url: URL
    let name: String
    let createdAt: Date
    let duration: TimeInterval
    let fileSize: Int64

    var id: URL { url }
}

/// Saves recorded takes as 16-bit stereo WAV files with a timestamp file name.
///
/// The app writes straight into its own `Documents/Recordings` folder, which
/// iOS exposes in the Files app as "On My iPhone → SynthBoard → Recordings".
///
/// A keyboard extension is sandboxed separately. When the user turns on
/// "Allow Full Access", the extension writes to a shared App Group staging
/// folder. The app then moves those takes into its visible Documents folder
/// the next time it becomes active. Without Full Access, keyboard takes fall
/// back to the extension's own Documents/Recordings folder.
enum RecordingStore {
    static let appGroupIdentifier = "group.com.shashwath.synthboard"
    static let didChangeNotification = Notification.Name("SynthBoardRecordingsDidChange")
    static let fileSampleRate: Double = 44_100

    static var isKeyboardExtension: Bool {
        Bundle.main.bundlePath.hasSuffix(".appex")
    }

    /// The folder shown in Files under On My iPhone → SynthBoard.
    static var visibleRecordingsDirectory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recordings", isDirectory: true)
        ensureDirectory(url)
        return url
    }

    /// Shared staging folder for takes recorded from the keyboard with Full Access.
    static var sharedStagingDirectory: URL? {
        guard let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else { return nil }
        let url = group
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
        ensureDirectory(url)
        return FileManager.default.isWritableFile(atPath: url.path) ? url : nil
    }

    /// Where this process writes new takes.
    static var writeDirectory: URL {
        if isKeyboardExtension, let staging = sharedStagingDirectory {
            return staging
        }
        return visibleRecordingsDirectory
    }

    // Backwards-compatible name used by older call sites.
    static var recordingsDirectory: URL { writeDirectory }

    @discardableResult
    static func save(chars: [SynthTypedChar], knobs: [Float]) -> URL? {
        let stereo = SynthOfflineRecorder.renderStereo(
            chars: chars,
            knobs: knobs,
            sampleRate: fileSampleRate
        )
        guard !stereo.isEmpty else { return nil }
        return save(stereo: stereo, sampleRate: Int(fileSampleRate))
    }

    private static func save(stereo: [Float], sampleRate: Int) -> URL? {
        let directory = writeDirectory
        let fileManager = FileManager.default

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = formatter.string(from: Date())

        var url = directory.appendingPathComponent("\(stamp).wav")
        var suffix = 2
        while fileManager.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(stamp)-\(suffix).wav")
            suffix += 1
        }

        let data = makeWAV(stereo: stereo, sampleRate: sampleRate)
        do {
            try data.write(to: url, options: .atomic)
            // A keyboard take goes to the hidden staging folder; the app moves it
            // into the visible Documents folder when it next becomes active.
            NotificationCenter.default.post(name: didChangeNotification, object: url)
            return url
        } catch {
            return nil
        }
    }

    /// Moves any takes recorded by the keyboard extension out of the hidden
    /// App Group staging folder and into the visible Documents folder.
    static func syncSharedRecordings() {
        guard !isKeyboardExtension, let staging = sharedStagingDirectory else { return }
        let visible = visibleRecordingsDirectory
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey]
        let files = (try? fileManager.contentsOfDirectory(
            at: staging, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []

        for source in files where source.pathExtension.lowercased() == "wav" {
            let destination = visible.appendingPathComponent(source.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) {
                // Same timestamp already exists in the visible folder.
                try? fileManager.removeItem(at: source)
                continue
            }
            do {
                try fileManager.moveItem(at: source, to: destination)
            } catch {
                // If moving fails, try a copy so the take is not lost.
                if (try? fileManager.copyItem(at: source, to: destination)) != nil {
                    try? fileManager.removeItem(at: source)
                }
            }
        }
    }

    static func list() -> [SavedRecording] {
        syncSharedRecordings()
        let directory = isKeyboardExtension ? writeDirectory : visibleRecordingsDirectory
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isRegularFileKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []

        let recordings: [SavedRecording] = urls.compactMap { url in
            guard url.pathExtension.lowercased() == "wav" else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let size = Int64(values?.fileSize ?? 0)
            let date = values?.creationDate
                ?? values?.contentModificationDate
                ?? .distantPast
            let duration = max(0, Double(max(0, size - 44)) / (fileSampleRate * 4.0))
            return SavedRecording(url: url, name: url.lastPathComponent, createdAt: date, duration: duration, fileSize: size)
        }
        return recordings.sorted { $0.createdAt > $1.createdAt }
    }

    static func delete(_ recording: SavedRecording) {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: recording.url)
        if let staging = sharedStagingDirectory {
            let staged = staging.appendingPathComponent(recording.name)
            try? fileManager.removeItem(at: staged)
        }
        NotificationCenter.default.post(name: didChangeNotification, object: recording.url)
    }

    private static func ensureDirectory(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    // MARK: - WAV encoding

    static func makeWAV(stereo: [Float], sampleRate: Int) -> Data {
        let channels = 2
        let bitsPerSample = 16
        let bytesPerSample = bitsPerSample / 8
        let dataSize = stereo.count * bytesPerSample
        let byteRate = sampleRate * channels * bytesPerSample
        let blockAlign = channels * bytesPerSample

        var data = Data(capacity: 44 + dataSize)

        func appendASCII(_ text: String) {
            data.append(contentsOf: Array(text.utf8))
        }
        func appendLE32(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func appendLE16(_ value: UInt16) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE32(UInt32(36 + dataSize))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(UInt16(channels))
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(byteRate))
        appendLE16(UInt16(blockAlign))
        appendLE16(UInt16(bitsPerSample))
        appendASCII("data")
        appendLE32(UInt32(dataSize))

        var pcm = [Int16](repeating: 0, count: stereo.count)
        for i in 0..<stereo.count {
            let clamped = max(-1, min(1, stereo[i]))
            pcm[i] = Int16(clamped * 32_767.0)
        }
        pcm.withUnsafeBytes { raw in
            data.append(raw.bindMemory(to: UInt8.self))
        }
        return data
    }
}
