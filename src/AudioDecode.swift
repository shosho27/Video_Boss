import Foundation
import AudioToolbox

struct VBError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum AudioDecode {
    private static func checked(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw VBError(message: "\(what) failed (code \(status)).") }
    }

    /// Converts any audio or video file into 16 kHz mono 16-bit WAV for Whisper.
    /// Uses macOS audio decoding first; falls back to ffmpeg for codecs macOS lacks (Opus, Vorbis).
    static func toWhisperWAV(from source: URL, to wav: URL) throws {
        do { try viaCoreAudio(from: source, to: wav) }
        catch {
            guard let ffmpeg = Tools.find("ffmpeg") else {
                throw VBError(message: "macOS can't decode this file's audio (\(error.localizedDescription)) and ffmpeg isn't installed (brew install ffmpeg).")
            }
            try? FileManager.default.removeItem(at: wav)
            let p = Process(); p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = ["-v", "error", "-y", "-i", source.path, "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wav.path]
            p.standardOutput = FileHandle.nullDevice
            let err = Pipe(); p.standardError = err
            try p.run()
            let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw VBError(message: "ffmpeg could not read the audio. \(text.suffix(300))") }
        }
    }

    private static func viaCoreAudio(from source: URL, to wav: URL) throws {
        var input: ExtAudioFileRef?
        try checked(ExtAudioFileOpenURL(source as CFURL, &input), "Opening \(source.lastPathComponent)")
        guard let input else { throw VBError(message: "Could not open the audio.") }
        defer { ExtAudioFileDispose(input) }
        var client = AudioStreamBasicDescription(
            mSampleRate: 16000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        try checked(ExtAudioFileSetProperty(input, kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client), "Setting audio format")
        var output: ExtAudioFileRef?
        var fileFormat = client
        try checked(ExtAudioFileCreateWithURL(wav as CFURL, kAudioFileWAVEType, &fileFormat, nil, 0, &output), "Creating WAV")
        guard let output else { throw VBError(message: "Could not create the working audio file.") }
        defer { ExtAudioFileDispose(output) }
        let frames: UInt32 = 4096
        var packet = [Int16](repeating: 0, count: Int(frames))
        var done = false
        while !done {
            try packet.withUnsafeMutableBytes { raw in
                var buffer = AudioBufferList(mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: frames * 2, mData: raw.baseAddress))
                var count = frames
                try checked(ExtAudioFileRead(input, &count, &buffer), "Reading audio")
                if count == 0 { done = true; return }
                try checked(ExtAudioFileWrite(output, count, &buffer), "Writing audio")
            }
        }
    }
}
