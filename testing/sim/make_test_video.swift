// Encodes the test picture for fake_camera.py: 60 frames 640x360, left half green, right half magenta, a white bar that moves.
//   swift testing/sim/make_test_video.swift OUTDIR   ->  h264.bin, hevc.bin, mjpeg.bin
// Each file: records of [1 byte kind][4 byte big-endian length][bytes]; kind 0 = parameter set, 1 = keyframe, 2 = other frame.
// Frames of h264/hevc are NAL units with 4-byte lengths.
import AVFoundation
import ImageIO
import VideoToolbox

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let w = 640, h = 360, frames = 60

func picture(_ n: Int) -> CVPixelBuffer {
    var b: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &b)
    CVPixelBufferLockBaseAddress(b!, [])
    let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    c.setFillColor(red: 0, green: 0.8, blue: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
    c.setFillColor(red: 0.8, green: 0, blue: 0.8, alpha: 1); c.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
    c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1); c.fill(CGRect(x: n * w / frames, y: 0, width: 8, height: h))
    CVPixelBufferUnlockBaseAddress(b!, [])
    return b!
}
func record(_ kind: UInt8, _ d: Data) -> Data {
    var r = Data([kind]); withUnsafeBytes(of: UInt32(d.count).bigEndian) { r.append(contentsOf: $0) }
    return r + d
}
func encode(_ type: CMVideoCodecType, _ name: String) {
    var s: VTCompressionSession?
    guard VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: type, encoderSpecification: nil,
                                     imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                     compressionSessionOut: &s) == noErr, let s else { print("\(name): no encoder on this Mac"); return }
    VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 20 as CFNumber)
    VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: 1_000_000 as CFNumber)
    var file = Data(), haveSets = false
    for n in 0..<frames {
        VTCompressionSessionEncodeFrame(s, imageBuffer: picture(n), presentationTimeStamp: CMTime(value: Int64(n), timescale: 20),
                                        duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { status, _, sample in
            guard status == noErr, let sample, let block = CMSampleBufferGetDataBuffer(sample) else { return }
            if !haveSets, let f = CMSampleBufferGetFormatDescription(sample) {
                haveSets = true
                for i in 0..<(type == kCMVideoCodecType_H264 ? 2 : 3) {
                    var p: UnsafePointer<UInt8>?, size = 0
                    if type == kCMVideoCodecType_H264 {
                        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p,
                            parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                    } else {
                        CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p,
                            parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                    }
                    if let p { file += record(0, Data(bytes: p, count: size)) }
                }
            }
            var d = Data(count: CMBlockBufferGetDataLength(block))
            d.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            let a = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
            let notSync = a?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
            file += record(notSync ? 2 : 1, d)
        }
    }
    VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
    try! file.write(to: out.appendingPathComponent(name))
    print("\(name): \(file.count) bytes")
}
encode(kCMVideoCodecType_H264, "h264.bin")
encode(kCMVideoCodecType_HEVC, "hevc.bin")
var jpegs = Data()
for n in 0..<frames {
    var image: CGImage?
    VTCreateCGImageFromCVPixelBuffer(picture(n), options: nil, imageOut: &image)
    let d = NSMutableData()
    let to = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(to, image!, nil)
    CGImageDestinationFinalize(to)
    jpegs += record(1, d as Data)
}
try jpegs.write(to: out.appendingPathComponent("mjpeg.bin"))
