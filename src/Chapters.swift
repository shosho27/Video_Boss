import AVFoundation
import Foundation

struct Chapter: Equatable { var start: Double, title: String }

/// Markers become chapters in saved videos: each one is titled with its note, or numbered when it has none.
enum Chapters {
    /// `clips` are the ranges joined into one video, in order. No markers inside them means no chapters.
    static func list(_ clips: [(start: Double, end: Double, name: String, markers: [(time: Double, note: String)])]) -> [Chapter] {
        var out: [Chapter] = [], offset = 0.0, marked = false
        for c in clips {
            var here = c.markers.filter { $0.time >= c.start && $0.time < c.end - TrimModelLimits.minLength }.sorted { $0.time < $1.time }.map { Chapter(start: offset + $0.time - c.start, title: $0.note) }
            marked = marked || !here.isEmpty
            // Players expect a chapter from the very start; joined clips each begin one, titled with the clip's name.
            if here.first.map({ $0.start - offset < 0.5 }) == true { here[0].start = offset } else { here.insert(Chapter(start: offset, title: clips.count > 1 ? c.name : ""), at: 0) }
            out += here; offset += c.end - c.start
        }
        guard marked else { return [] }
        return out.enumerated().map { i, c in
            let title = c.title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return Chapter(start: c.start, title: title.isEmpty ? "Chapter \(i + 1)" : title)
        }
    }

    /// Adds a chapter track in place. Picture and sound aren't copied or changed, and QuickTime shows the titles.
    static func add(_ chapters: [Chapter], to video: URL) async throws {
        let length = try await AVURLAsset(url: video).load(.duration)
        let movie = try AVMutableMovie(url: video, options: nil)
        movie.defaultMediaDataStorage = AVMediaDataStorage(url: video)
        guard let text = movie.addMutableTrack(withMediaType: .text, copySettingsFrom: nil) else { throw VBError(message: "macOS couldn't add a chapter track.") }
        text.languageCode = "eng"; text.extendedLanguageTag = "en"; text.isEnabled = false
        // A plain QuickTime text description: size, kind, reserved bytes, data reference 1, then default styling.
        let about = big(UInt32(60)) + Data("text".utf8) + Data(count: 6) + big(UInt16(1)) + Data(count: 44)
        var format: CMFormatDescription?
        about.withUnsafeBytes {
            _ = CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(allocator: nil, bigEndianTextDescriptionData: $0.bindMemory(to: UInt8.self).baseAddress!,
                                                                             size: about.count, flavor: nil, mediaType: kCMMediaType_Text, formatDescriptionOut: &format)
        }
        let starts = chapters.map { CMTime(seconds: $0.start, preferredTimescale: 1000) }
        for (i, c) in chapters.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1] : length
            guard end > starts[i] else { continue }
            let title = Data(c.title.utf8.prefix(60_000)), sample = big(UInt16(title.count)) + title + big(UInt32(12)) + Data("encd".utf8) + big(UInt32(0x100))   // UTF-8
            var block: CMBlockBuffer?, made: CMSampleBuffer?, size = sample.count
            var timing = CMSampleTimingInfo(duration: end - starts[i], presentationTimeStamp: starts[i], decodeTimeStamp: .invalid)
            guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                     dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
                  sample.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }) == noErr,
                  CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &made) == noErr, let made else { throw VBError(message: "macOS couldn't write a chapter.") }
            try text.append(made, decodeTime: nil, presentationTime: nil)
        }
        let whole = CMTimeRange(start: .zero, duration: length)
        text.insertMediaTimeRange(whole, into: whole)
        for track in movie.tracks where track.mediaType == .video || track.mediaType == .audio { track.addTrackAssociation(to: text, type: .chapterList) }
        try movie.writeHeader(to: video, fileType: .mp4, options: .addMovieHeaderToDestination)
    }

    private static func big<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
}

enum TrimModelLimits { static let minLength = 0.1 }

extension TrimModel {
    func chapters(_ items: [TrimItem]) -> [Chapter] {
        Chapters.list(items.map { i in   // in the saved clip's own time, so chapters stay right after a freeze or a cut
            (0, i.savedLength, i.url.deletingPathExtension().lastPathComponent, i.liveMarkers.filter { $0 < i.end }.map { ($0 - i.start + i.extras.added(from: i.start, to: $0), i.info($0).note) })
        })
    }

    /// Adds chapters to a video that was just saved. If that fails, the video is kept without them.
    func addChapters(_ chapters: [Chapter], to video: URL) async {
        guard !chapters.isEmpty else { return }
        do {
            try await Chapters.add(chapters, to: video)
            // That put the index at the end
            do { try await Task.detached { try WebOptimize.apply(video) }.value } catch { log?.add("\(video.lastPathComponent) isn't web optimized: \(error.localizedDescription)") }
            log?.add("Added \(chapters.count) chapters to \(video.lastPathComponent)") }
        catch { log?.add("Saved \(video.lastPathComponent) without chapters: \(error.localizedDescription)") }
    }
}
