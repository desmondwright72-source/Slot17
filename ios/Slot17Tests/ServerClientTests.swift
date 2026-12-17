import Network
import XCTest

/// The app's real network code against a small server on this device, for what a gap in coverage does to it.
final class ServerClientTests: XCTestCase {
    /// Answers `/api/state` at once. The first stream says one thing and then nothing more, as a stuck connection
    /// does; the later ones work.
    private final class Server {
        let listener: NWListener
        let queue = DispatchQueue(label: "server")
        var connections: [NWConnection] = []
        var streams = 0
        var endFirstStream = false

        init(ready: XCTestExpectation) throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
            listener.newConnectionHandler = { [weak self] c in
                guard let self else { return }
                self.connections.append(c)
                c.start(queue: self.queue)
                self.read(c)
            }
            listener.start(queue: queue)
        }

        func message(_ seq: Int) -> String {
            #"{"boot":"b","seq":\#(seq),"server_mono_s":\#(1000 + seq),"server_age_s":0.1,"state":null}"#
        }

        func read(_ c: NWConnection) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, error in
                guard let self, let data, error == nil else { return }
                if String(decoding: data, as: UTF8.self).hasPrefix("GET /api/stream") {
                    self.streams += 1
                    let seq = self.streams == 1 ? 1 : 10
                    let text = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
                        + "data: \(self.message(seq))\n\n"
                    let end = self.streams == 1 && self.endFirstStream
                    c.send(content: Data(text.utf8), contentContext: end ? .finalMessage : .defaultMessage,
                           isComplete: end, completion: .contentProcessed { _ in })
                } else {
                    let body = self.message(5)
                    let text = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
                    c.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
                    self.read(c)
                }
            }
        }
    }

    private func start() throws -> (Server, ServerClient) {
        let ready = expectation(description: "listening")
        let server = try Server(ready: ready)
        wait(for: [ready], timeout: 10)
        let client = ServerClient()
        client.configure(ServerLink.parse("http://127.0.0.1:\(server.listener.port!.rawValue)/?key=abcdefgh"))
        addTeardownBlock { client.closeStream(); server.listener.cancel() }
        return (server, client)
    }

    func testASilentStreamIsReplacedOverANewConnection() throws {
        let (server, client) = try start()
        var seqs: [Int] = []
        let first = expectation(description: "first stream"), second = expectation(description: "second stream")
        client.onMessage = { m in
            seqs.append(m.seq)
            if m.seq == 1 { first.fulfill() }
            if m.seq == 10 { second.fulfill() }
        }
        client.openStream()
        wait(for: [first], timeout: 10)
        XCTAssertLessThan(Mono.now() - client.streamAliveAt, 2)

        // Silent from here on. The request around it must answer while that stream hangs.
        let answered = expectation(description: "asked around")
        RunLoop.main.run(until: Date().addingTimeInterval(LinkTracker.hedgeAfter + 0.2))
        XCTAssertTrue(LinkTracker.hedge(silent: Mono.now() - client.streamAliveAt, sinceProbe: 10))
        client.probe(newConnection: true) { result, begin, end in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertLessThan(end - begin, LinkTracker.hedgeTimeout)
            if case .success(let m) = result { XCTAssertEqual(m.seq, 5) } else { XCTFail("no answer: \(result)") }
            client.openStream()
            answered.fulfill()
        }
        wait(for: [answered, second], timeout: 10)
        XCTAssertEqual(seqs, [1, 10])
        XCTAssertEqual(server.queue.sync { server.streams }, 2)
        XCTAssertEqual(client.emptyOpens, 0)
        XCTAssertLessThan(Mono.now() - client.streamAliveAt, 2)
    }

    func testAStreamTheServerEndedIsAskedAroundAtOnce() throws {
        let (server, client) = try start()
        server.queue.sync { server.endFirstStream = true }
        client.openStream()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, Mono.now() - client.streamAliveAt <= LinkTracker.hedgeAfter || client.streamOpens == 0 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            if Mono.now() - client.openedAt > 2 { break }
        }
        XCTAssertGreaterThan(Mono.now() - client.streamAliveAt, LinkTracker.hedgeAfter)
        XCTAssertLessThan(Mono.now() - client.openedAt, 2, "known well before 2.5 s of silence")
    }
}
