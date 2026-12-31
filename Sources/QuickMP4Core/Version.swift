import Foundation

enum QuickMP4 {
  static let version = "0.1.0"
}

struct QuickMP4Error: LocalizedError, Equatable {
  let message: String

  init(_ message: String) {
    self.message = message
  }

  var errorDescription: String? { message }
}

enum StandardPaths {
  static let home = FileManager.default.homeDirectoryForCurrentUser
  static let support = home.appending(path: "Library/Application Support/QuickMP4")
  static let logs = home.appending(path: "Library/Logs/QuickMP4")
  static let workflow = home.appending(path: "Library/Services/QuickMP4.workflow")
  static let queueLock = support.appending(path: "menubar.lock")
  static let queueSocket = support.appending(path: "menubar.sock")
  static let homebrewBinary = "/opt/homebrew/bin/quickmp4"
}

enum VideoAction: Equatable, Sendable {
  case copy(tag: String?, bitstreamFilter: String?)
  case reject(String)
}

enum AudioAction: Equatable, Sendable {
  case copy
  case flac(downmix: Bool)
  case unreadable
}

enum CodecRules {
  static let sourceExtensions: Set<String> = [
    "mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "m2ts", "mts", "mpg", "mpeg", "vob", "flv",
    "3gp",
  ]

  static let profile7Filter = "filter_units=remove_types=63"
  static let hdr10Filter = "dovi_rpu=strip=1,filter_units=remove_types=63"

  static func video(_ stream: VideoStream, hasAV1Decoder: Bool) -> VideoAction {
    switch stream.codec {
    case "hevc":
      switch stream.dolbyVisionProfile {
      case 5: .copy(tag: "dvh1", bitstreamFilter: nil)
      case 20 where stream.hasOnlyDolbyColors: .copy(tag: "dvh1", bitstreamFilter: nil)
      case 7: .copy(tag: "hvc1", bitstreamFilter: profile7Filter)
      default: .copy(tag: "hvc1", bitstreamFilter: nil)
      }
    case "h264":
      .copy(tag: "avc1", bitstreamFilter: nil)
    case "av1":
      hasAV1Decoder
        ? .copy(tag: "av01", bitstreamFilter: nil)
        : .reject("The video is AV1, which needs a Mac with an M3 chip or later.")
    case "mpeg1video", "mpeg2video", "mjpeg":
      .copy(tag: nil, bitstreamFilter: nil)
    case "mpeg4":
      stream.reorderedFrames > 0 || stream.usesQuarterPixelMotion
        ? .reject(
          "The video is the advanced kind of MPEG-4 used by most Xvid and DivX files. "
            + "macOS opens it but shows no picture.")
        : .copy(tag: nil, bitstreamFilter: nil)
    default:
      .reject("macOS can't play \(videoName(stream.codec)) video in an MP4 file.")
    }
  }

  static func audio(_ stream: AudioStream) -> AudioAction {
    let channels = stream.channels
    switch stream.codec {
    case "aac" where channels <= 8 && !["Main", "SSR", "LTP"].contains(stream.profile):
      return .copy
    case "alac", "ac3", "eac3", "flac", "opus", "mp3", "mp2",
      "pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le":
      return channels <= 8 ? .copy : .flac(downmix: true)
    case "ac4", "unknown", "":
      return .unreadable
    default:
      return .flac(downmix: channels > 8)
    }
  }

  static func isPCM(_ codec: String) -> Bool {
    codec.hasPrefix("pcm_")
  }

  static func isCoverArt(_ codec: String) -> Bool {
    ["png", "bmp", "gif", "webp", "tiff"].contains(codec)
  }

  static func isText(_ codec: String) -> Bool {
    ["subrip", "srt", "ass", "ssa", "webvtt", "text"].contains(codec)
  }

  static func isPicture(_ codec: String) -> Bool {
    ["hdmv_pgs_subtitle", "dvd_subtitle"].contains(codec)
  }

  static func videoName(_ codec: String) -> String {
    let names = [
      "hevc": "HEVC", "h264": "H.264", "av1": "AV1", "vp9": "VP9", "vp8": "VP8", "vc1": "VC-1",
      "vvc": "VVC", "ffv1": "FFV1", "theora": "Theora", "prores": "ProRes", "dnxhd": "DNxHD",
      "jpeg2000": "JPEG 2000", "mpeg1video": "MPEG-1", "mpeg2video": "MPEG-2", "mpeg4": "MPEG-4",
      "mjpeg": "Motion JPEG", "wmv3": "Windows Media", "wmv2": "Windows Media",
      "wmv1": "Windows Media", "msmpeg4v3": "DivX 3", "msmpeg4v2": "MS MPEG-4", "h263": "H.263",
      "flv1": "Flash", "rawvideo": "uncompressed",
    ]
    return names[codec] ?? codec.uppercased()
  }

  static func audioName(_ codec: String, profile: String? = nil) -> String {
    if codec == "dts", let profile, profile.hasPrefix("DTS") { return profile }
    let names = [
      "aac": "AAC", "alac": "Apple Lossless", "ac3": "AC-3", "eac3": "E-AC-3", "flac": "FLAC",
      "opus": "Opus", "mp3": "MP3", "mp2": "MP2", "dts": "DTS", "truehd": "TrueHD",
      "vorbis": "Vorbis", "wmav2": "WMA", "wmapro": "WMA Pro", "ac4": "AC-4", "mlp": "MLP",
    ]
    return names[codec] ?? (isPCM(codec) ? "PCM" : codec.uppercased())
  }

  static func subtitleName(_ codec: String) -> String {
    let names = [
      "subrip": "SRT", "srt": "SRT", "ass": "ASS", "ssa": "SSA", "webvtt": "WebVTT",
      "text": "text", "mov_text": "MP4 text", "hdmv_pgs_subtitle": "PGS",
      "dvd_subtitle": "VobSub", "dvb_subtitle": "DVB", "dvb_teletext": "teletext",
      "eia_608": "closed captions",
    ]
    return names[codec] ?? codec
  }

  static func channelName(_ stream: AudioStream) -> String {
    switch stream.channels {
    case 1: "Mono"
    case 2: "Stereo"
    default:
      stream.layout.flatMap { layout in
        let name = layout.prefix { $0 != "(" }
        return name.first?.isNumber == true ? String(name) : nil
      } ?? "\(stream.channels) channels"
    }
  }
}
