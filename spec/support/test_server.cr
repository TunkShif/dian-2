require "http/server"
require "uri"

module TestServer
  def self.with_http(handler : Proc(HTTP::Server::Context, _), &)
    server = HTTP::Server.new do |ctx|
      handler.call(ctx)
    end
    address = server.bind_unused_port
    spawn { server.listen unless server.closed? }
    Fiber.yield
    begin
      yield URI.new(scheme: "http", host: "127.0.0.1", port: address.port).to_s
    ensure
      server.close
    end
  end

  def self.with_websocket(handler : Proc(HTTP::WebSocket, HTTP::Server::Context, _), &)
    ws_handler = HTTP::WebSocketHandler.new do |ws, ctx|
      handler.call(ws, ctx)
    end
    server = HTTP::Server.new([ws_handler])
    address = server.bind_unused_port
    spawn { server.listen unless server.closed? }
    Fiber.yield
    begin
      yield URI.new(scheme: "ws", host: "127.0.0.1", port: address.port).to_s
    ensure
      server.close
    end
  end
end
