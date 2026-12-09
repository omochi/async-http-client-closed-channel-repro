import AsyncHTTPClient
import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOHTTP1
import NIOPosix

private final class ServerHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    let receivedOK: NIOLockedValueBox<Int>
    private var pendingPath: String?

    init(receivedOK: NIOLockedValueBox<Int>) {
        self.receivedOK = receivedOK
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            pendingPath = head.uri
            if head.uri == "/ok" {
                receivedOK.withLockedValue { $0 += 1 }
            }
        case .end:
            let path = pendingPath
            pendingPath = nil
            switch path {
            case "/reject":
                respond(.forbidden, closeAfterWrite: true, context: context)
            case "/ok":
                respond(.ok, closeAfterWrite: false, context: context)
            default:
                break
            }
        default:
            break
        }
    }

    private func respond(_ status: HTTPResponseStatus, closeAfterWrite: Bool, context: ChannelHandlerContext) {
        let head = HTTPResponseHead(
            version: .http1_1,
            status: status,
            headers: ["Content-Length": "0"]
        )
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        let promise = closeAfterWrite ? context.eventLoop.makePromise(of: Void.self) : nil
        if let promise {
            let channel = context.channel
            promise.futureResult.whenSuccess { channel.close(mode: .all, promise: nil) }
        }
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: promise)
    }
}

@main
struct Repro {
    static func main() async throws {
        let arguments = CommandLine.arguments.dropFirst()
        let iterations = arguments.first.flatMap(Int.init) ?? (arguments.isEmpty ? 100 : 0)
        guard arguments.count <= 1, iterations > 0 else {
            print("Usage: swift run Repro [positive iteration count]")
            exit(2)
        }

        let receivedOK = NIOLockedValueBox(0)
        let serverLoop = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let clientLoop = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let listener = try await ServerBootstrap(group: serverLoop)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline(withPipeliningAssistance: false)
                    try channel.pipeline.syncOperations.addHandler(ServerHandler(receivedOK: receivedOK))
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        let port = listener.localAddress!.port!
        let client = HTTPClient(eventLoopGroup: clientLoop)

        func put(_ path: String) async throws -> HTTPResponseStatus {
            var request = HTTPClientRequest(url: "http://127.0.0.1:\(port)/\(path)")
            request.method = .PUT
            request.body = .bytes(ByteBuffer(string: "original"))
            let response = try await client.execute(request, timeout: .seconds(2))
            _ = try await response.body.collect(upTo: 1024)
            return response.status
        }

        var succeeded = 0
        var closedChannel = 0
        var closedBeforeArrival = 0
        var other: [String: Int] = [:]

        for _ in 0..<iterations {
            do {
                let rejection = try await put("reject")
                guard rejection == .forbidden else {
                    other["first PUT returned \(rejection)", default: 0] += 1
                    continue
                }
            } catch {
                other["first PUT threw \(error)", default: 0] += 1
                continue
            }

            let previouslyReceived = receivedOK.withLockedValue { $0 }
            do {
                let result = try await put("ok")
                if result == .ok {
                    succeeded += 1
                } else {
                    other["second PUT returned \(result)", default: 0] += 1
                }
            } catch ChannelError.ioOnClosedChannel {
                closedChannel += 1
                if receivedOK.withLockedValue({ $0 }) == previouslyReceived {
                    closedBeforeArrival += 1
                }
            } catch {
                other["second PUT threw \(error)", default: 0] += 1
            }
        }

        print("Trials: \(iterations)")
        print("Second PUT returned 200: \(succeeded)")
        print("Second PUT threw ChannelError.ioOnClosedChannel: \(closedChannel)")
        print("Closed-channel errors without /ok observed by the server: \(closedBeforeArrival)")
        for (error, count) in other.sorted(by: { $0.key < $1.key }) {
            print("\(error): \(count)")
        }

        try await client.shutdown()
        try await listener.close()
        try await clientLoop.shutdownGracefully()
        try await serverLoop.shutdownGracefully()
    }
}
