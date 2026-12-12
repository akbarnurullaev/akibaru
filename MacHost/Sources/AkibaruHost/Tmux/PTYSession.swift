import Foundation
import Darwin

public enum PTYError: Error, LocalizedError, Sendable {
    case forkFailed(Int32)
    case writeFailed(Int32)
    case resizeFailed(Int32)
    case closed

    public var errorDescription: String? {
        switch self {
        case .forkFailed(let code):
            return "forkpty failed with errno \(code): \(String(cString: strerror(code)))"
        case .writeFailed(let code):
            return "PTY write failed with errno \(code): \(String(cString: strerror(code)))"
        case .resizeFailed(let code):
            return "PTY resize (TIOCSWINSZ) failed with errno \(code): \(String(cString: strerror(code)))"
        case .closed:
            return "PTY session is closed"
        }
    }
}

/// Live PTY bridge spawning a child process (typically `tmux attach-session -t <name>`)
/// with non-blocking async output stream, write support, and `TIOCSWINSZ` resize support.
public final class PTYSession: @unchecked Sendable {
    public let sessionName: String
    public let pid: pid_t
    private let masterFD: Int32
    private let ioQueue: DispatchQueue
    private var readSource: DispatchSourceRead?
    private let lock = NSLock()
    private var isClosed = false

    private let outputContinuation: AsyncStream<Data>.Continuation
    public let outputStream: AsyncStream<Data>

    public init(
        sessionName: String,
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        cols: UInt16 = 80,
        rows: UInt16 = 24
    ) throws {
        self.sessionName = sessionName
        self.ioQueue = DispatchQueue(label: "com.akibaru.pty.\(sessionName)", qos: .userInteractive)

        var cont: AsyncStream<Data>.Continuation!
        self.outputStream = AsyncStream<Data> { continuation in
            cont = continuation
        }
        self.outputContinuation = cont

        var winSize = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        var master: Int32 = -1

        // Prepare C strings BEFORE forkpty to keep the child path async-signal-safe.
        let argvStrings = [executable] + arguments
        let cArgs: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) } + [nil]

        var mergedEnv = ProcessInfo.processInfo.environment
        let currentTerm = mergedEnv["TERM"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if currentTerm.isEmpty || currentTerm == "dumb" {
            mergedEnv["TERM"] = "xterm-256color"
        }
        mergedEnv["COLORTERM"] = "truecolor"
        mergedEnv["LANG"] = mergedEnv["LANG"] ?? "en_US.UTF-8"
        if let environment {
            for (k, v) in environment {
                mergedEnv[k] = v
            }
        }
        let envStrings = mergedEnv.map { "\($0.key)=\($0.value)" }
        let cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]

        defer {
            for ptr in cArgs { if let ptr { free(ptr) } }
            for ptr in cEnv { if let ptr { free(ptr) } }
        }

        let childPid = forkpty(&master, nil, nil, &winSize)
        if childPid < 0 {
            let err = errno
            cont.finish()
            throw PTYError.forkFailed(err)
        }

        if childPid == 0 {
            // Child process: exec the target binary directly.
            execve(executable, cArgs, cEnv)
            _exit(127)
        }

        // Parent process
        self.pid = childPid
        self.masterFD = master

        // Set non-blocking mode on master FD
        let flags = fcntl(master, F_GETFL)
        if flags >= 0 {
            _ = fcntl(master, F_SETFL, flags | O_NONBLOCK)
        }

        setupReadSource()
    }

    deinit {
        close()
    }

    private func setupReadSource() {
        let source = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: ioQueue)
        source.setEventHandler { [weak self] in
            self?.handleReadable()
        }
        source.setCancelHandler { [fd = masterFD] in
            Darwin.close(fd)
        }
        self.readSource = source
        source.resume()
    }

    private func handleReadable() {
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let bytesRead = Darwin.read(masterFD, &buffer, buffer.count)
            if bytesRead > 0 {
                outputContinuation.yield(Data(buffer[0..<bytesRead]))
            } else if bytesRead == 0 {
                close()
                return
            } else {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK {
                    return
                }
                if err == EINTR {
                    continue
                }
                // EIO or other error indicates child exited
                close()
                return
            }
        }
    }

    public func write(_ data: Data) throws {
        lock.lock()
        let closed = isClosed
        lock.unlock()
        guard !closed else { throw PTYError.closed }
        guard !data.isEmpty else { return }

        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let ptr = baseAddress.advanced(by: totalWritten)
                let written = Darwin.write(masterFD, ptr, rawBuffer.count - totalWritten)
                if written > 0 {
                    totalWritten += written
                } else if written < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        usleep(1000)
                        continue
                    }
                    throw PTYError.writeFailed(err)
                }
            }
        }
    }

    public func resize(cols: UInt16, rows: UInt16) throws {
        lock.lock()
        let closed = isClosed
        lock.unlock()
        guard !closed else { throw PTYError.closed }

        var winSize = winsize(
            ws_row: max(rows, 1),
            ws_col: max(cols, 1),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
        if ioctl(masterFD, TIOCSWINSZ, &winSize) != 0 {
            throw PTYError.resizeFailed(errno)
        }
        // Signal foreground process group that window size changed
        _ = kill(pid, SIGWINCH)
    }

    public func close() {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        let source = readSource
        readSource = nil
        lock.unlock()

        outputContinuation.finish()
        source?.cancel()

        // Gracefully terminate the attach child (does not kill the detached tmux session)
        if pid > 0 {
            _ = kill(pid, SIGHUP)
            var status: Int32 = 0
            _ = waitpid(pid, &status, WNOHANG)
        }
    }
}
