import Darwin
import Foundation
import Synchronization

struct POSIXFailure: LocalizedError {
  let action: String
  let code: Int32

  init(_ action: String, code: Int32 = errno) {
    self.action = action
    self.code = code
  }

  var errorDescription: String? {
    if code == ENOSPC { return "The disk is full." }
    return "\(action): \(POSIX.message(code))"
  }
}

struct VolumeInfo: Equatable {
  let identifier: UInt64
  let format: String
  let freeBytes: Int

  var isAPFS: Bool { format == "apfs" }
}

struct FileIdentity: Hashable {
  let device: Int32
  let inode: UInt64
}

enum POSIX {
  static func message(_ code: Int32) -> String {
    unsafe String(cString: strerror(code))
  }

  static func status(_ path: String) -> stat? {
    var info = stat()
    return unsafe stat(path, &info) == 0 ? info : nil
  }

  static func linkExists(_ path: String) -> Bool {
    var info = stat()
    return unsafe lstat(path, &info) == 0
  }

  static func identity(_ path: String) -> FileIdentity? {
    status(path).map { FileIdentity(device: $0.st_dev, inode: $0.st_ino) }
  }

  static func isInCloudOnly(_ path: String) -> Bool {
    status(path).map { $0.st_flags & UInt32(SF_DATALESS) != 0 } ?? false
  }

  static func volume(of path: String) throws -> VolumeInfo {
    var info = statfs()
    guard unsafe statfs(path, &info) == 0 else {
      let parent = URL(filePath: path).deletingLastPathComponent().path(percentEncoded: false)
      if errno == ENOENT, parent.count < path.count { return try volume(of: parent) }
      throw POSIXFailure("Couldn't read the disk of \(path)")
    }
    let format = withUnsafeBytes(of: info.f_fstypename) { raw in
      unsafe String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }
    let first = UInt64(UInt32(bitPattern: info.f_fsid.val.0))
    let second = UInt64(UInt32(bitPattern: info.f_fsid.val.1))
    return VolumeInfo(
      identifier: first << 32 | second,
      format: format,
      freeBytes: Int(info.f_bavail) * Int(info.f_bsize))
  }

  static func clone(_ source: String, to destination: String) throws {
    guard unsafe clonefile(source, destination, UInt32(CLONE_NOOWNERCOPY)) == 0 else {
      throw POSIXFailure("Couldn't make an instant copy")
    }
  }

  static func resetAttributes(_ path: String, quarantineFrom source: String) throws {
    guard unsafe lchflags(path, 0) == 0 else {
      throw POSIXFailure("Couldn't unlock the new file")
    }
    if let empty = unsafe acl_init(1) {
      unsafe acl_set_link_np(path, ACL_TYPE_EXTENDED, empty)
      unsafe acl_free(UnsafeMutableRawPointer(empty))
    }
    let mask = umask(0)
    umask(mask)
    guard unsafe chmod(path, 0o666 & ~mask) == 0 else {
      throw POSIXFailure("Couldn't set permissions on the new file")
    }
    for name in attributeNames(path) where name != "com.apple.quarantine" {
      unsafe removexattr(path, name, XATTR_NOFOLLOW)
    }
    if let quarantine = attribute("com.apple.quarantine", of: source) {
      _ = quarantine.withUnsafeBytes { bytes in
        unsafe setxattr(path, "com.apple.quarantine", bytes.baseAddress, bytes.count, 0, 0)
      }
    }
  }

  static func attributeNames(_ path: String) -> [String] {
    let size = unsafe listxattr(path, nil, 0, XATTR_NOFOLLOW)
    guard size > 0 else { return [] }
    var buffer = [UInt8](repeating: 0, count: size)
    let count = buffer.withUnsafeMutableBytes { bytes in
      unsafe listxattr(
        path, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), size, XATTR_NOFOLLOW)
    }
    guard count > 0 else { return [] }
    return buffer.prefix(count).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
  }

  static func attribute(_ name: String, of path: String) -> [UInt8]? {
    let size = unsafe getxattr(path, name, nil, 0, 0, 0)
    guard size > 0 else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    let count = buffer.withUnsafeMutableBytes { bytes in
      unsafe getxattr(path, name, bytes.baseAddress, size, 0, 0)
    }
    return count > 0 ? Array(buffer.prefix(count)) : nil
  }

  static func publish(_ source: String, to destination: String, overwrite: Bool) throws {
    if overwrite {
      guard unsafe rename(source, destination) == 0 else {
        throw POSIXFailure("Couldn't save the finished file")
      }
      return
    }
    if unsafe renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 { return }
    let code = errno
    if code == EEXIST { throw destinationExists(destination) }
    guard code == ENOTSUP || code == EINVAL else {
      throw POSIXFailure("Couldn't save the finished file", code: code)
    }
    let placeholder = unsafe open(destination, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o644)
    guard placeholder >= 0 else {
      if errno == EEXIST { throw destinationExists(destination) }
      throw POSIXFailure("Couldn't save the finished file")
    }
    close(placeholder)
    guard unsafe rename(source, destination) == 0 else {
      let failure = POSIXFailure("Couldn't save the finished file")
      unsafe unlink(destination)
      throw failure
    }
  }

  private static func destinationExists(_ path: String) -> QuickMP4Error {
    let name = URL(filePath: path).lastPathComponent
    return QuickMP4Error("\(name) appeared while converting, so it was left alone.")
  }

  static func removeEmptyFolder(_ path: String) {
    _ = unsafe rmdir(path)
  }

  static func processExists(_ identifier: Int32) -> Bool {
    kill(identifier, 0) == 0 || errno == EPERM
  }

  static func isTerminal(_ descriptor: Int32) -> Bool {
    isatty(descriptor) == 1
  }

  static func terminalWidth() -> Int {
    var size = winsize()
    guard unsafe ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 else { return 80 }
    return Int(size.ws_col)
  }
}

final class ReadableFile: Sendable {
  let path: String
  let size: Int
  private let descriptor: Int32

  init(_ url: URL, readAhead: Bool = false) throws {
    path = url.path(percentEncoded: false)
    descriptor = unsafe open(path, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { throw POSIXFailure("Couldn't open \(url.lastPathComponent)") }
    var info = stat()
    guard unsafe fstat(descriptor, &info) == 0 else {
      let failure = POSIXFailure("Couldn't read \(url.lastPathComponent)")
      close(descriptor)
      throw failure
    }
    size = Int(info.st_size)
    if !readAhead { _ = fcntl(descriptor, F_RDAHEAD, 0) }
  }

  deinit { close(descriptor) }

  func read(at offset: Int, upTo count: Int) throws -> [UInt8] {
    guard offset >= 0, count >= 0, offset <= size else {
      throw QuickMP4Error("The file ends too early.")
    }
    let wanted = min(count, size - offset)
    var failure: POSIXFailure?
    let bytes = unsafe [UInt8](unsafeUninitializedCapacity: wanted) { buffer, filled in
      while filled < wanted {
        let start = unsafe buffer.baseAddress.map { unsafe UnsafeMutableRawPointer($0 + filled) }
        let result = unsafe pread(descriptor, start, wanted - filled, off_t(offset + filled))
        if result < 0 {
          if errno == EINTR { continue }
          failure = POSIXFailure("Couldn't read the file")
          return
        }
        if result == 0 { return }
        filled += result
      }
    }
    if let failure { throw failure }
    return bytes
  }

  func read(at offset: Int, count: Int) throws -> [UInt8] {
    guard count <= size else { throw QuickMP4Error("The file ends too early.") }
    let bytes = try read(at: offset, upTo: count)
    guard bytes.count == count else { throw QuickMP4Error("The file ends too early.") }
    return bytes
  }
}

final class WritableFile {
  private let descriptor: Int32

  init(existing url: URL) throws {
    descriptor = unsafe open(url.path(percentEncoded: false), O_RDWR | O_CLOEXEC)
    guard descriptor >= 0 else { throw POSIXFailure("Couldn't write \(url.lastPathComponent)") }
  }

  deinit { close(descriptor) }

  func write(_ bytes: [UInt8], at offset: Int) throws {
    try bytes.withUnsafeBytes { buffer in
      var written = 0
      while written < bytes.count {
        let start = unsafe buffer.baseAddress.map { unsafe $0 + written }
        let result = unsafe pwrite(
          descriptor, start, bytes.count - written, off_t(offset + written))
        if result < 0 {
          if errno == EINTR { continue }
          throw POSIXFailure("Couldn't write the new file")
        }
        written += result
      }
    }
  }

  func truncate(at size: Int) throws {
    guard ftruncate(descriptor, off_t(size)) == 0 else {
      throw POSIXFailure("Couldn't write the new file")
    }
  }
}

final class FileLock: Sendable {
  private let descriptor: Int32

  init(_ url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    descriptor = unsafe open(
      url.path(percentEncoded: false), O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else { throw POSIXFailure("Couldn't open a lock file") }
  }

  deinit { close(descriptor) }

  func tryLock() -> Bool {
    flock(descriptor, LOCK_EX | LOCK_NB) == 0
  }

  func lock() async throws {
    while !tryLock() { try await Task.sleep(for: .milliseconds(200)) }
  }

  func unlock() {
    _ = flock(descriptor, LOCK_UN)
  }
}
