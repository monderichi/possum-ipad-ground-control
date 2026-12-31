// Camera feed: puts pictures on screen. One AVSampleBufferDisplayLayer for every source: H.264 / H.265 pictures are decoded
// by the layer itself (hardware), JPEG and USB pictures arrive decoded. Everything is shown at once, without a buffer,
// because a late picture is worth less to a pilot than a dropped one.

import AVFoundation
import ImageIO
import MAVLinkKit
import UIKit

/// Every session shows its pictures from its own queue, and an old session may still be at work when the next one starts. So all
/// state is behind a lock, and only the holder of the newest ticket (`begin`) gets anything on screen.
final class VideoRenderer {
    let layer: AVSampleBufferDisplayLayer

    private var parameterSets: [Data] = []
    private var codec: VideoCodec?
    private var format: CMVideoFormatDescription?
    private var needsKeyframe = true
    private let lock = NSLock()
    private var ticket = 0
    private var failures: [Double] = [] // times of recent decoding errors

    init() {
        layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect // the whole picture: a 4:3 camera gets bars at the sides, nothing is cut off
    }

    /// At the start of each session: nothing of the earlier stream may be reused, and nothing more of it is shown.
    func begin() -> Int {
        lock.lock()
        defer { lock.unlock() }
        ticket += 1
        failures = []
        parameterSets = []
        codec = nil
        format = nil
        needsKeyframe = true
        layer.flush()
        return ticket
    }

    /// True after repeated decoding errors: this iPad can't show the stream.
    var cannotDecode: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failures.filter { Self.now - $0 < 30 }.count >= 3
    }

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    /// The layer reports errors late, so a picture counts only when the last seconds were free of them.
    private var decodesWell: Bool { Self.now - (failures.last ?? -100) > 2 }

    /// True when the picture was handed to the screen and the ones before it could be decoded.
    func show(_ unit: VideoAccessUnit, ticket t: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard t == ticket else { return false }
        recoverIfFailed()
        if needsKeyframe && !unit.isKeyframe { return false }
        if format == nil || unit.codec != codec || unit.parameterSets != parameterSets {
            guard unit.isKeyframe, let fresh = Self.makeFormat(unit.codec, unit.parameterSets) else { return false }
            format = fresh
            codec = unit.codec
            parameterSets = unit.parameterSets
        }
        guard let format, let sample = Self.makeSample(VideoFraming.lengthPrefixed(unit.nalUnits), format: format) else { return false }
        needsKeyframe = false
        enqueue(sample, keyframe: unit.isKeyframe)
        return decodesWell
    }

    func show(jpeg: Data, ticket t: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard t == ticket else { return false }
        recoverIfFailed()
        // The size limit also protects against a picture that claims to be enormous.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1920]
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let pixels = Self.makePixels(image) else { return false }
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &description)
        guard let description else { return false }
        var timing = Self.timing
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: description,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return false }
        enqueue(sample, keyframe: true)
        return true
    }

    /// A decoded picture from a USB receiver.
    func show(_ sample: CMSampleBuffer, ticket t: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard t == ticket else { return false }
        recoverIfFailed()
        enqueue(sample, keyframe: true)
        return true
    }

    // MARK: Helpers

    /// The layer stops for good after a decoding error or a trip to the background, until it is flushed.
    private func recoverIfFailed() {
        if layer.status == .failed { failures = failures.suffix(9) + [Self.now] }
        guard layer.status == .failed || layer.requiresFlushToResumeDecoding else { return }
        layer.flush()
        needsKeyframe = true
    }

    private func enqueue(_ sample: CMSampleBuffer, keyframe: Bool) {
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            func set(_ key: CFString, _ value: Bool) {
                CFDictionarySetValue(first, Unmanaged.passUnretained(key).toOpaque(),
                                     Unmanaged.passUnretained(value ? kCFBooleanTrue! : kCFBooleanFalse!).toOpaque())
            }
            set(kCMSampleAttachmentKey_DisplayImmediately, true)
            set(kCMSampleAttachmentKey_NotSync, !keyframe)
        }
        layer.enqueue(sample)
    }

    private static var timing: CMSampleTimingInfo {
        CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
    }

    private static func makeFormat(_ codec: VideoCodec, _ sets: [Data]) -> CMVideoFormatDescription? {
        guard sets.count == (codec == .h264 ? 2 : 3), sets.allSatisfy({ !$0.isEmpty }) else { return nil }
        let copies = sets.map { set -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: set.count)
            set.copyBytes(to: p, count: set.count)
            return p
        }
        defer { copies.forEach { $0.deallocate() } }
        let pointers = copies.map { UnsafePointer($0) }
        let sizes = sets.map(\.count)
        var out: CMVideoFormatDescription?
        let status: OSStatus
        switch codec {
        case .h264:
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: 4, formatDescriptionOut: &out)
        case .hevc:
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &out)
        }
        return status == noErr ? out : nil
    }

    private static func makeSample(_ data: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        guard !data.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: data.count,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = data.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard copied == noErr else { return nil }
        var timing = Self.timing
        var size = data.count
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                  sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                  sampleSizeArray: &size, sampleBufferOut: &sample)
        return sample
    }

    private static func makePixels(_ image: CGImage) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
                                           kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &out)
        guard let out else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(out), width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(out),
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return out
    }
}
