import AVFoundation

/// The 32 videos of the RangeLab project, drawn in Blender: another renderer, other golfers, landscape, people in the way.
/// They were made without this app in mind, which makes them a fair test.
enum BlenderVideos {
    private struct Truth: Decodable {
        struct Event: Decodable { let kind: String; let impact: Double? }
        let view: String
        let hand: Int
        let fps, width, height: Double
        let player: [Event]
    }
    private struct Tap: Decodable { let tee_tap_px: [Double] }

    /// Writes the files the phone would have written next to each video.
    static func prepare(_ set: String, from project: URL, into tests: URL) async throws {
        let source = project.appendingPathComponent(set)
        let truths = (try? FileManager.default.contentsOfDirectory(at: source.appendingPathComponent("truth"), includingPropertiesForKeys: nil)) ?? []
        for url in truths where url.pathExtension == "json" {
            let id = url.deletingPathExtension().lastPathComponent
            let folder = tests.appendingPathComponent("Blender/\(set)/\(id)")
            func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
            if FileManager.default.fileExists(atPath: file("truth.json").path) { continue }
            print("preparing \(set) \(id)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let truth = try JSONDecoder().decode(Truth.self, from: Data(contentsOf: url))
            let tap = try JSONDecoder().decode(Tap.self, from: Data(contentsOf: source.appendingPathComponent("setup/\(id).json"))).tee_tap_px
            let setup = PracticeSetup(side: truth.view.hasPrefix("face") ? .faceOn : .downTheLine, leftHanded: truth.hand != 1,
                                      ball: Point(x: tap[0] / truth.width, y: tap[1] / truth.height))
            try JSONEncoder().encode(setup).write(to: file("setup.json"))
            try? FileManager.default.removeItem(at: file("Practice.mov"))
            try FileManager.default.createSymbolicLink(at: file("Practice.mov"), withDestinationURL: source.appendingPathComponent("media/\(id).mp4"))

            let asset = AVURLAsset(url: source.appendingPathComponent("media/\(id).mp4"))
            let video = try await asset.loadTracks(withMediaType: .video)[0], audio = try await asset.loadTracks(withMediaType: .audio)[0]
            let tracks = try Tracks(folder, ball: setup.ball)
            try FrameReader(asset: asset, track: video, size: try await video.load(.naturalSize))
                .read(from: 0, to: try await asset.load(.duration).seconds) { tracks.add($0, at: $1) }
            try tracks.finish()
            try listen(asset, audio, file("sound.levels"))
            let shots = truth.player.compactMap { event in event.impact.map { Shot(time: $0 / truth.fps) } }
            try JSONEncoder().encode(shots).write(to: file("truth.json"))
        }
    }

    private static func listen(_ asset: AVAsset, _ track: AVAssetTrack, _ url: URL) throws {
        let meter = try SoundMeter(url: url), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        reader.startReading()
        while let buffer = output.copyNextSampleBuffer() { meter.append(buffer, at: CMSampleBufferGetPresentationTimeStamp(buffer).seconds) }
    }
}
