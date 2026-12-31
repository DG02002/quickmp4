import Darwin
import Foundation

enum QueueSocket {
  private static let limit = 16 << 20
  private static let answer: [UInt8] = Array("ok".utf8)

  static func send(_ paths: [String], to url: URL) -> Bool {
    guard let descriptor = open(), let request = try? JSONEncoder().encode(paths) else {
      return false
    }
    defer { close(descriptor) }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    let size = socklen_t(MemoryLayout<timeval>.size)
    _ = unsafe setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
    _ = unsafe setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
    guard unsafe withAddress(url, { unsafe connect(descriptor, $0, $1) }) == 0 else { return false }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    guard (try? handle.write(contentsOf: request)) != nil, shutdown(descriptor, SHUT_WR) == 0
    else { return false }
    return (try? handle.read(upToCount: answer.count)).map { Array($0) == answer }
      ?? false
  }

  final class Server: Sendable {
    private let url: URL
    private let source: any DispatchSourceRead

    init(_ url: URL, onRequest: @escaping @Sendable ([String]) -> Void) throws {
      guard let descriptor = QueueSocket.open() else {
        throw POSIXFailure("Couldn't open the queue")
      }
      self.url = url
      _ = unsafe unlink(url.path(percentEncoded: false))
      guard unsafe QueueSocket.withAddress(url, { unsafe bind(descriptor, $0, $1) }) == 0,
        unsafe chmod(url.path(percentEncoded: false), 0o600) == 0, listen(descriptor, 16) == 0
      else {
        let failure = POSIXFailure("Couldn't open the queue")
        close(descriptor)
        throw failure
      }
      source = DispatchSource.makeReadSource(
        fileDescriptor: descriptor, queue: DispatchQueue(label: "quickmp4.socket"))
      source.setEventHandler {
        let client = accept(descriptor, nil, nil)
        guard client >= 0 else { return }
        QueueSocket.receive(client, onRequest)
      }
      source.setCancelHandler { close(descriptor) }
      source.resume()
    }

    func stop() {
      _ = unsafe unlink(url.path(percentEncoded: false))
      source.cancel()
    }
  }

  private static func receive(_ client: Int32, _ onRequest: ([String]) -> Void) {
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    let size = socklen_t(MemoryLayout<timeval>.size)
    _ = unsafe setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
    let handle = FileHandle(fileDescriptor: client, closeOnDealloc: true)
    var request = Data()
    while request.count < limit, let part = try? handle.read(upToCount: 65_536), !part.isEmpty {
      request += part
    }
    guard let paths = try? JSONDecoder().decode([String].self, from: request) else { return }
    onRequest(paths)
    try? handle.write(contentsOf: answer)
  }

  private static func open() -> Int32? {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    return descriptor
  }

  private static func withAddress(
    _ url: URL, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32
  ) -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array(url.path(percentEncoded: false).utf8)
    let isShortEnough = withUnsafeMutableBytes(of: &address.sun_path) { bytes in
      guard path.count < bytes.count else { return false }
      unsafe bytes.copyBytes(from: path)
      return true
    }
    guard isShortEnough else {
      errno = ENAMETOOLONG
      return -1
    }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    return withUnsafePointer(to: &address) { pointer in
      unsafe pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { unsafe body($0, size) }
    }
  }
}
