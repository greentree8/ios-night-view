import AVFoundation

struct Recording: Identifiable {
    let id = UUID()
    let url: URL

    var name: String { url.deletingPathExtension().lastPathComponent }

    var date: Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
    }

    var duration: TimeInterval {
        CMTimeGetSeconds(AVURLAsset(url: url).duration)
    }
}
