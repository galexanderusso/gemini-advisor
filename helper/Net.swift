// The one door to the network. The helper connects to one host of Google and to nothing else:
//   generativelanguage.googleapis.com   the Gemini API
// and there to these paths only (built in Gate.swift from checked parts):
//   POST   /v1beta/interactions                  a round, sent in the background
//   GET    /v1beta/interactions/<id>             its state and, when done, the reply
//   POST   /v1beta/interactions/<id>/cancel      stop it
//   DELETE /v1beta/interactions/<id>             forget it at Google once collected
//   POST   /v1beta/models/<model>:countTokens    the exact size before sending (free)
//   GET    /v1beta/models/<model>                whether a key works (free)
//   GET    /v1beta/models?pageSize=1             the same, before a model is chosen
// https only, with the system's own check of the server's certificate; redirects are never followed; no proxy, no
// cookies, no cache. No address is taken from an answer. No other program is started, no telemetry, no update check.
// In the self-test mode the same requests go to the stand-in on 127.0.0.1, and nowhere else.
import Foundation

let googleHost = "generativelanguage.googleapis.com"
struct Answer { let status: Int; let headers: [String: String]; let body: Data }

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
private func makeSession() -> URLSession {
  let c = URLSessionConfiguration.ephemeral
  c.connectionProxyDictionary = [:]; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil; c.urlCredentialStorage = nil
  c.requestCachePolicy = .reloadIgnoringLocalCacheData; c.tlsMinimumSupportedProtocolVersion = .TLSv12; c.waitsForConnectivity = false
  c.httpMaximumConnectionsPerHost = 4
  return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
}
private let reading = makeSession()

// One request with the key. `path` is built by the caller from checked parts. Throws the "unreached" kind when the
// request surely did not leave this Mac, and the "doubt" kind when it may have reached Google.
func google(_ method: String, _ path: String, key: String, body: Data? = nil, seconds: Double = 60, what: String) async throws -> Answer {
  guard ["GET", "POST", "DELETE"].contains(method), matches(path, "/v1beta/(interactions(/[A-Za-z0-9_.-]{1,200}(/cancel)?)?|models/[a-z0-9.-]{1,80}(:countTokens)?|models\\?pageSize=1)") else { throw Say("The connector does not connect there.") }
  let address = selfTest.map { "http://127.0.0.1:\($0.port)\(path)" } ?? "https://\(googleHost)\(path)"
  guard let url = URL(string: address), selfTest != nil ? (url.host == "127.0.0.1") : (url.host == googleHost && url.scheme == "https" && url.user == nil && url.port == nil && (url.query == nil || url.query == "pageSize=1")) else { throw Say("That address could not be built.") }
  var r = URLRequest(url: url, timeoutInterval: seconds)
  r.httpMethod = method; r.httpBody = body
  r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
  if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
  r.setValue("advisor/\(helperVersion)", forHTTPHeaderField: "User-Agent")
  // A request that costs money goes over a connection of its own: on a connection used before, the system may quietly
  // send it again.
  let fresh = method != "GET"
  let session = fresh ? makeSession() : reading
  defer { if fresh { session.finishTasksAndInvalidate() } }
  let t0 = Date()
  do {
    let (d, resp) = try await session.data(for: r)
    guard let h = resp as? HTTPURLResponse else { throw noAnswer("Google did not answer.") }
    log("NET", googleHost, "\(what): \(h.statusCode) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
    guard d.count <= 256 * 1024 * 1024 else { throw noAnswer("The answer from Google was too large.") }
    var hs: [String: String] = [:]
    for (k, v) in h.allHeaderFields { hs[String(describing: k).lowercased()] = String(describing: v) }
    return Answer(status: h.statusCode, headers: hs, body: d)
  } catch let e as Say { throw e } catch {
    let c = (error as? URLError)?.code
    log("NET", googleHost, "\(what): no answer (\(c.map { String($0.rawValue) } ?? "?"))")
    switch c {
    case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
      throw Say("The certificate of Google's server could not be checked, so the connector did not go on.", kind: "unreached")
    case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .appTransportSecurityRequiresSecureConnection, .badURL, .unsupportedURL, .internationalRoamingOff, .dataNotAllowed:
      throw Say("Google could not be reached: this Mac seems to be offline, or Google's server is out of reach (\(c!.rawValue)). Nothing was sent.", kind: "unreached")
    case .timedOut: throw noAnswer("Google did not answer within \(Int(seconds)) seconds.")
    default: throw noAnswer("The connection to Google broke off before an answer came (\((error as NSError).code)).")
    }
  }
}
