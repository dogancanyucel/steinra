import Foundation
import PulseCore
import Synchronization

/// The one place where Steinra itself goes online (T204; NoNetworkTests refuses it everywhere else): GitHub's list of Steinra's
/// releases and, from it, one file and its signature. It says "Steinra" and nothing more: no cookie, no version, no language, no
/// system. What comes back is untrusted until `UpdateSignature` holds.
public enum UpdateFetch {
    public enum Failure: Error, Equatable, Sendable {
        /// No connection, no answer in time, or one that broke off.
        case noAnswer
        /// GitHub's own refusal: 403 and 429 for asked too often, 404 for a file that is gone.
        case status(Int)
        /// Sent on to an address that is not GitHub's.
        case elsewhere
        /// More than was offered: read no further.
        case tooLarge
        case notSaved(Refusal)
        /// Steinra held itself back: a phone's connection or Low Data Mode, and nobody pressed.
        case spared
    }

    public struct Rules: Sendable {
        /// Which addresses may be asked, one the server sends on to included.
        var allowed: @Sendable (URL) -> Bool = NewVersion.mayAsk
        /// The longest wait for the next piece of an answer.
        var patience: TimeInterval = 10
        /// Whether he pressed for it. By itself Steinra downloads nothing over a phone's connection or in Low Data Mode.
        let pressed: Bool
        public init(pressed: Bool = false) { self.pressed = pressed }
    }

    /// The answer, at most `most` bytes. - rules: only a test gives others.
    public static func data(_ address: String, most: Int, rules: Rules = Rules()) async -> Result<Data, Failure> {
        let kept = Mutex(Data())
        let failure = await fetch(address, most: most, wholeWithin: 30, rules: rules) { piece in kept.withLock { $0.append(piece) }; return true }
        return failure.map(Result.failure) ?? .success(kept.withLock { $0 })
    }

    /// Saves the answer as `file`, which must not exist yet; a failure leaves no file. 30 minutes: a slow line still brings 200 MB.
    public static func save(_ address: String, as file: URL, most: Int, rules: Rules = Rules()) async -> Failure? {
        // Made here and by nobody else: a link or a file already standing there is not written through.
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return .notSaved(errno == ENOSPC ? .diskFull : .notPermitted) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let trouble = Mutex<Refusal?>(nil)
        @Sendable func kept(_ write: () throws -> Void) -> Bool {
            do { try write(); return true } catch { trouble.withLock { $0 = isFull(error) ? .diskFull : Refusal(error) }; return false }
        }
        var failure = await fetch(address, most: most, wholeWithin: 1800, rules: rules) { piece in kept { try handle.write(contentsOf: piece) } }
        if failure == nil, !kept({ try handle.synchronize() }) { failure = .notSaved(.gone) }
        if case .notSaved = failure, let why = trouble.withLock({ $0 }) { failure = .notSaved(why) }
        try? handle.close()
        if failure != nil { try? FileManager.default.removeItem(at: file) }
        return failure
    }

    /// A full disk comes as a POSIX error here, which `Refusal` does not know.
    static func isFull(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC) || (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isFull) ?? false
    }

    /// Why a transfer that nobody here stopped ended early.
    static func reason(_ error: (any Error)?) -> Failure? {
        guard let error else { return nil }
        let why = (error as? URLError)?.networkUnavailableReason
        return why == .expensive || why == .constrained ? .spared : .noAnswer
    }

    private static func fetch(_ address: String, most: Int, wholeWithin: TimeInterval, rules: Rules, take: @escaping @Sendable (Data) -> Bool) async -> Failure? {
        guard let url = URL(string: address), rules.allowed(url) else { return .elsewhere }
        let set = URLSessionConfiguration.ephemeral
        set.timeoutIntervalForRequest = rules.patience
        set.timeoutIntervalForResource = wholeWithin
        set.httpShouldSetCookies = false
        set.httpCookieAcceptPolicy = .never
        set.httpCookieStorage = nil
        set.urlCache = nil
        set.urlCredentialStorage = nil
        set.allowsConstrainedNetworkAccess = rules.pressed
        set.allowsExpensiveNetworkAccess = rules.pressed
        // By itself URLSession adds the app's version, macOS's and the languages the owner reads.
        set.httpAdditionalHeaders = ["User-Agent": ThisApp.name, "Accept-Language": "en", "Accept": "*/*"]
        let transfer = Transfer(most: most, allowed: rules.allowed, take: take)
        let session = URLSession(configuration: set, delegate: transfer, delegateQueue: nil)
        let task = session.dataTask(with: url)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { ended in
                transfer.wait(ended)
                task.resume()
                session.finishTasksAndInvalidate()   // Lets the transfer go once it has ended.
            }
        } onCancel: { task.cancel() }
    }

    /// Its calls come one at a time on the session's own queue. A transfer cancelled before it began can end before anybody waits for it:
    /// the end is kept then, or the wait would last until Steinra closes (T206).
    final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let most: Int, allowed: @Sendable (URL) -> Bool, take: @Sendable (Data) -> Bool
        private enum End { case running, awaited(CheckedContinuation<Failure?, Never>), over(Failure?) }
        private let end = Mutex(End.running)
        private var received = 0, failure: Failure?

        init(most: Int, allowed: @escaping @Sendable (URL) -> Bool, take: @escaping @Sendable (Data) -> Bool) {
            (self.most, self.allowed, self.take) = (most, allowed, take)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, allowed(url) else {
                failure = .elsewhere
                completionHandler(nil)
                return task.cancel()
            }
            completionHandler(request)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 { failure = failure ?? .status(status) } else if response.expectedContentLength > Int64(most) { failure = .tooLarge }
            completionHandler(failure == nil ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard failure == nil else { return }
            received += data.count
            if received > most { failure = .tooLarge } else if !take(data) { failure = .notSaved(.gone) }
            if failure != nil { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let result = failure ?? UpdateFetch.reason(error)
            let waiting = end.withLock { end -> CheckedContinuation<Failure?, Never>? in
                defer { end = .over(result) }
                return if case .awaited(let c) = end { c } else { nil }
            }
            waiting?.resume(returning: result)
        }

        func wait(_ continuation: CheckedContinuation<Failure?, Never>) {
            let over = end.withLock { end -> Failure?? in
                if case .over(let result) = end { return .some(result) }
                end = .awaited(continuation)
                return nil
            }
            if let over { continuation.resume(returning: over) }
        }
    }
}
