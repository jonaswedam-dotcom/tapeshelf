import AVFoundation

/// Decodes any downloaded or shared media into 16-bit stereo WAV with Apple's own decoder.
///
/// Why this exists (measured, Dec 2026): TikTok's playback versions are often 32 kbps HE-AAC v2.
/// Handing those to the web view to decode produced mono sound cut off around 7 kHz on the iPhone,
/// and loud tracks decode to peaks above full scale, which the old 16-bit conversion hard-clipped.
/// Apple's decoder (the one TikTok itself plays through) rebuilds the full sound; reading it as
/// floating point lets us measure the peak first and only turn the level down when it would clip.
enum AudioConverter {
    static let sampleRate = 48_000   // the iPhone's hardware rate, so the web view never resamples
    static let channels = 2
    static let maxSeconds: Double = 180

    static func wav(from file: URL) async throws -> Data {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw FetchError.noSound }

        // Pass 1: find the loudest sample
        var peak: Float = 0
        try readFloats(asset, track) { chunk in
            for x in chunk { let a = abs(x); if a > peak { peak = a } }
        }
        guard peak > 0 else { throw FetchError.noSound }
        let gain: Float = peak > 0.999 ? 0.999 / peak : 1

        // Pass 2: convert to 16-bit with that gain
        var pcm = Data()
        try readFloats(asset, track) { chunk in
            var ints = [Int16](repeating: 0, count: chunk.count)
            for i in 0..<chunk.count {
                ints[i] = Int16((max(-1, min(1, chunk[i] * gain)) * 32767).rounded())
            }
            ints.withUnsafeBytes { pcm.append(contentsOf: $0) }
        }
        guard !pcm.isEmpty else { throw FetchError.noSound }
        return header(dataBytes: pcm.count) + pcm
    }

    private static func readFloats(_ asset: AVURLAsset, _ track: AVAssetTrack, _ body: (UnsafeBufferPointer<Float>) -> Void) throws {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? FetchError.noSound }
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var floats = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = floats.withUnsafeMutableBytes { ptr in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: ptr.baseAddress!)
            }
            if status == kCMBlockBufferNoErr { floats.withUnsafeBufferPointer(body) }
        }
        guard reader.status == .completed else { throw reader.error ?? FetchError.noSound }
    }

    private static func header(dataBytes: Int) -> Data {
        var h = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; h.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; h.append(Data(bytes: &x, count: 2)) }
        h.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        h.append(contentsOf: Array("WAVE".utf8))
        h.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(channels); u32(sampleRate)
        u32(sampleRate * channels * 2); u16(channels * 2); u16(16)
        h.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return h
    }
}
