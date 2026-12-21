import Foundation

/// The Slot17 team's inbox at support.slot17.cloud, straight from this phone (1.12): no server needed. The phone asks
/// for a code, sends its own log and (only when asked) its drive data there, and hands the code with its upload token
/// to the car computer, which sends the package itself in pieces. Nothing can be read back from the inbox: the upload
/// token only adds to that one package and says how far it is; the delete token takes it back.
final class TeamInbox {
    static let base = URL(string: "https://support.slot17.cloud/v2/packages")!

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    private func request(_ url: URL, _ method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Slot17-iOS", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// A code for a package still to come. Only after the person agreed: the consent header says so.
    func reserve(_ done: @escaping (Result<TeamReservation, Error>) -> Void) {
        var request = request(Self.base, "POST")
        request.setValue("yes", forHTTPHeaderField: "X-Slot17-Consent")
        request.httpBody = Data()
        perform(request) { result in
            done(result.flatMap { data in Result { try JSONDecoder().decode(TeamReservation.self, from: data) } })
        }
    }

    /// This phone's log ("app-log.txt") or drive data ("drive-data-with-places.json"), beside the package.
    func phoneFile(_ ticket: TeamTicket, name: String, data: Data, _ done: @escaping (Result<Data, Error>) -> Void) {
        let url = Self.base.appendingPathComponent(ticket.code).appendingPathComponent("phone").appendingPathComponent(name)
        var request = request(url, "PUT")
        request.setValue("Bearer \(ticket.uploadToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        request.timeoutInterval = 120
        perform(request, done)
    }

    func status(_ ticket: TeamTicket, _ done: @escaping (Result<TeamStatus, Error>) -> Void) {
        var request = request(Self.base.appendingPathComponent(ticket.code), "GET")
        request.setValue("Bearer \(ticket.uploadToken)", forHTTPHeaderField: "Authorization")
        perform(request) { result in
            done(result.flatMap { data in Result { try JSONDecoder().decode(TeamStatus.self, from: data) } })
        }
    }

    /// Takes it back: deleted from the inbox at once. Already gone (404) counts as done.
    func delete(_ ticket: TeamTicket, _ done: @escaping (Result<Void, Error>) -> Void) {
        var request = request(Self.base.appendingPathComponent(ticket.code), "DELETE")
        request.setValue(ticket.deleteToken, forHTTPHeaderField: "X-Delete-Token")
        perform(request) { result in
            switch result {
            case .success: done(.success(()))
            case .failure(let error) where ServerClient.status(of: error) == 404: done(.success(()))
            case .failure(let error): done(.failure(error))
            }
        }
    }

    private func perform(_ request: URLRequest, _ done: @escaping (Result<Data, Error>) -> Void) {
        session.dataTask(with: request) { data, response, error in
            let result: Result<Data, Error>
            if let error {
                result = .failure(error)
            } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                result = .failure(ServerClient.HTTPError.status(status))
            } else {
                result = .success(data ?? Data())
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    /// Why the inbox refused, in the app's words.
    static func why(_ error: Error) -> String {
        switch ServerClient.status(of: error) {
        case 400: return "the Slot17 team's inbox refused it"
        case 403: return "the code's token is not right"
        case 404: return "the Slot17 team's inbox no longer has it"
        case 413: return "it is over 10 GB"
        case 429: return "too many packages today; try again tomorrow"
        case 507: return "the Slot17 team's inbox is full; try again later"
        default: return error.localizedDescription
        }
    }
}
