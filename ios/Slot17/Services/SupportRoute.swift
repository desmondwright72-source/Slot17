import Foundation

/// Support packages from the app (1.5.0): the car computer makes one (p0/support.py) and uploads it to the server;
/// here it is listed, shared through the share sheet, sent to the Slot17 team with the person's consent, taken back
/// from them, or deleted. `phoneFiles` uploads this phone's log and, only when asked, its drive data with places
/// before the car computer is asked, so the server can add them to the package.
///
/// 1.12: or straight to the Slot17 team, with or without a server, over Bluetooth too. The phone asks the team's inbox
/// for a code (`TeamInbox`), sends its own files there, and the car computer sends the package under that code, up to
/// 10 GB in pieces. The phone keeps each code with its tokens (`sent`): it shows how far the package has come, and
/// takes it back.
final class SupportRoute: ObservableObject {
    @Published private(set) var packages: [SupportPackage] = []
    /// Packages sent straight to the team from this phone, newest first.
    @Published private(set) var sent: [TeamTicket] = []
    /// Asking the car computer for a package.
    @Published private(set) var request = ActionState()
    /// Sharing, sending, taking back or deleting one.
    @Published private(set) var fileAction = ActionState()
    /// A downloaded package for the share sheet; the card shows it and clears this.
    @Published var share: URL?

    var client: ServerClient?
    var sendOp: (String, [String: Any], @escaping (ActionState) -> Void) -> Void = { _, _, _ in }
    var carState: () -> PiState? = { nil }
    var phoneFiles: (Bool, Bool, @escaping () -> Void) -> Void = { _, _, then in then() }
    /// This phone's log and (only with places) its drive data, as (name in the inbox, bytes).
    var phoneData: (Bool, Bool, @escaping ([(String, Data)]) -> Void) -> Void = { _, _, then in then([]) }
    var inbox = TeamInbox()
    var note: (String) -> Void = { _ in }
    /// The code the request under way is for, when it goes to the team.
    private var teamCode: String?
    private static let sentFile = "support-sent.json"

    init() {
        sent = (JSONStore.load(Self.sentFile, as: [TeamTicket].self) ?? []).filter { !$0.expired() }
    }

    private func saveSent() {
        JSONStore.save(sent, Self.sentFile)
    }

    var hasServer: Bool { client?.link != nil }

    var drives: [DriveRow] { carState()?.drives ?? [] }
    var progress: String? { SupportWords.progress(carState()?.support) }

    var unavailable: String? {
        // Made on the car computer and kept on the server: without one (1.8.0) there is nowhere to put it.
        if client?.link == nil { return "Support packages go through a server, and none is set up. On the car computer: python3 ~/Slot17/p0/support.py" }
        guard let state = carState() else { return "The car computer has not reported yet" }
        if !(state.features ?? []).contains("support") { return "The car computer needs software 1.5.0 for this" }
        return nil
    }

    /// Why a package can't go straight to the team now, or nil. No server needed: Bluetooth carries the request.
    var teamUnavailable: String? {
        guard let state = carState() else { return "The car computer has not reported yet: connect over Bluetooth, or set up a server" }
        if !(state.features ?? []).contains("support_team") { return "The car computer needs software 1.12 to send a package to the team itself" }
        return nil
    }

    func create(choice: String, session: String?, window: [Int]?, recordings: Bool, phoneLog: Bool, places: Bool,
                toTeam: Bool = false) {
        if toTeam {
            return createForTeam(choice: choice, session: session, window: window, recordings: recordings,
                                 phoneLog: phoneLog, places: places)
        }
        guard unavailable == nil, !request.busy else { return }
        teamCode = nil
        var fields: [String: Any] = ["choice": choice, "phone_log": phoneLog, "places": places]
        if choice != "quick", let session { fields["session"] = session }
        if choice != "quick", let window { fields["window"] = window }
        if choice == "everything" { fields["recordings"] = recordings }
        note("support package requested: \(SupportWords.choice(choice))\(places ? ", with places" : "")")
        request = .init(text: "Preparing…", busy: true)
        phoneFiles(phoneLog, places) { [weak self] in
            self?.sendOp("support", fields) { self?.request = $0 }
        }
    }

    /// Straight to the team (1.12): a code from the inbox, this phone's files there, then the car computer is asked.
    private func createForTeam(choice: String, session: String?, window: [Int]?, recordings: Bool, phoneLog: Bool, places: Bool) {
        guard teamUnavailable == nil, !request.busy else { return }
        note("support package for the Slot17 team requested: \(SupportWords.choice(choice))\(places ? ", with places" : "")")
        request = .init(text: "Asking the Slot17 team's inbox for a code…", busy: true)
        inbox.reserve { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.request = .init(text: "Not sent: \(TeamInbox.why(error)). This phone needs internet for it.", level: .bad)
            case .success(let reservation):
                let ticket = TeamTicket(reservation, at: Date(), choice: choice, places: places)
                self.sent.insert(ticket, at: 0)
                self.saveSent()
                self.teamCode = ticket.code
                self.note("support package: the Slot17 team's code is \(ticket.code)")
                self.request = .init(text: "Code \(ticket.code). Sending this phone's files…", busy: true)
                self.phoneData(phoneLog, places) { files in
                    self.sendPhoneFiles(files[...], ticket) {
                        var fields: [String: Any] = ["choice": choice, "phone_log": false, "places": false,
                                                     "team": ["code": ticket.code, "token": ticket.uploadToken]]
                        if choice != "quick", let session { fields["session"] = session }
                        if choice != "quick", let window { fields["window"] = window }
                        if choice == "everything" { fields["recordings"] = recordings }
                        self.sendOp("support", fields) { self.request = $0 }
                    }
                }
            }
        }
    }

    private func sendPhoneFiles(_ files: ArraySlice<(String, Data)>, _ ticket: TeamTicket, then: @escaping () -> Void) {
        guard let first = files.first else { return then() }
        let (name, data) = first
        inbox.phoneFile(ticket, name: name, data: data) { [weak self] result in
            if case .failure(let error) = result {
                self?.note("support package: \(name) did not reach the Slot17 team: \(TeamInbox.why(error))")
            }
            self?.sendPhoneFiles(files.dropFirst(), ticket, then: then)
        }
    }

    /// How far each package sent to the team has come, from the inbox itself: also when the car computer's answer
    /// can't reach this phone (out of Bluetooth range, a request that outlived the server's wait).
    func refreshSent() {
        for ticket in sent where !ticket.finished {
            inbox.status(ticket) { [weak self] result in
                guard let self, let i = self.sent.firstIndex(where: { $0.code == ticket.code }) else { return }
                switch result {
                case .success(let status):
                    self.sent[i].apply(status)
                case .failure(let error) where ServerClient.status(of: error) == 404:
                    self.sent[i].state = "failed"
                    self.sent[i].problem = "the Slot17 team's inbox no longer has it"
                case .failure:
                    return                                       // no internet now: as it was
                }
                self.saveSent()
            }
        }
    }

    var sending: Bool { sent.contains { !$0.finished } }

    /// Deleted from the team's inbox at once, and from this phone's list.
    func takeBack(_ ticket: TeamTicket) {
        fileAction = .init(text: "Taking it back…", busy: true)
        inbox.delete(ticket) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.sent.removeAll { $0.code == ticket.code }
                self.saveSent()
                self.note("support package \(ticket.code) taken back from the Slot17 team")
                self.fileAction = .init(text: "Deleted from the Slot17 team's inbox", level: .ok)
            case .failure(let error):
                self.fileAction = .init(text: "It did not work: \(TeamInbox.why(error))", level: .bad)
            }
        }
    }

    /// Off this phone's list only: for one that never arrived.
    func forget(_ ticket: TeamTicket) {
        sent.removeAll { $0.code == ticket.code }
        saveSent()
    }

    /// The server's answer for the request: the car computer's ack, with the package's name when it is ready.
    func apply(_ op: OpStatus) {
        guard op.id == request.id else { return }
        if let code = teamCode {
            switch op.state {
            case "done":
                request = .init(id: op.id, text: "Sent. Your code is \(code): give it to the Slot17 team. They delete it after 30 days.", level: .ok)
                note("support package sent to the Slot17 team as \(code)")
                refreshSent()
            case "failed", "expired":
                request = .init(id: op.id, text: op.detail.isEmpty ? "It did not work" : op.detail, level: .bad)
                refreshSent()
            default:
                request = .init(id: op.id, text: progress ?? "Waiting for the car computer…", level: .idle, busy: true)
            }
            return
        }
        switch op.state {
        case "done":
            request = .init(id: op.id, text: "Ready: \(op.detail)", level: .ok)
            refresh()
        case "failed", "expired":
            request = .init(id: op.id, text: op.detail.isEmpty ? "It did not work" : op.detail, level: .bad)
        default:
            request = .init(id: op.id, text: progress ?? "Waiting for the car computer…", level: .idle, busy: true)
        }
    }

    func refresh() {
        guard client?.link != nil else { packages = []; return }
        client?.listSupport { [weak self] result in
            switch result {
            case .success(let rows): self?.packages = rows
            case .failure(let error): self?.fileAction = .init(text: "Could not list them: \(error.localizedDescription)", level: .bad)
            }
        }
    }

    func shareFile(_ p: SupportPackage) {
        fileAction = .init(text: "Downloading \(SupportWords.size(p.size))…", busy: true)
        client?.downloadSupport(p.name) { [weak self] result in
            switch result {
            case .success(let url):
                self?.fileAction = ActionState()
                self?.share = url
            case .failure(let error):
                self?.fileAction = .init(text: "Could not download it: \(error.localizedDescription)", level: .bad)
            }
        }
    }

    func sendToTeam(_ p: SupportPackage) {
        action("send", p, busy: "Sending to the Slot17 team…", consent: true) { [weak self] body in
            let code = body["code"] as? String ?? "?"
            self?.note("support package sent to the Slot17 team as \(code)")
            return "Sent. Your code is \(code): give it to the Slot17 team. They delete it after 30 days."
        }
    }

    func takeBack(_ p: SupportPackage) {
        action("unsend", p, busy: "Taking it back…") { _ in "Deleted from the Slot17 team's inbox" }
    }

    func delete(_ p: SupportPackage) {
        action("delete", p, busy: "Deleting…") { body in
            switch body["team"] as? String {
            case "deleted": return "Deleted from your server and from the Slot17 team's inbox"
            case "left": return "Deleted from your server. The Slot17 team's inbox did not answer; their copy goes after its 30 days."
            default: return "Deleted from your server"
            }
        }
    }

    private func action(_ kind: String, _ p: SupportPackage, busy: String, consent: Bool = false,
                        done: @escaping ([String: Any]) -> String) {
        fileAction = .init(text: busy, busy: true)
        var json: [String: Any] = ["name": p.name]
        if consent { json["consent"] = true }
        client?.supportAction(kind, json: json) { [weak self] result in
            switch result {
            case .success(let data):
                let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                self?.fileAction = .init(text: done(body), level: .ok)
                self?.refresh()
            case .failure(let error):
                let why: String
                switch ServerClient.status(of: error) {
                case 400: why = "the server refused it (one older than 1.12 sends at most 50 MB: choose Slot17 team when you make the package)"
                case 502: why = "the Slot17 team's inbox did not answer; try again later"
                default: why = error.localizedDescription
                }
                self?.fileAction = .init(text: "It did not work: \(why)", level: .bad)
            }
        }
    }
}
