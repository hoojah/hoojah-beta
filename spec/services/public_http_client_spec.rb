require "rails_helper"
require "socket"

RSpec.describe PublicHttpClient do
  describe ".public_address?" do
    it "accepts ordinary public addresses" do
      %w[93.184.215.14 8.8.8.8 2606:4700:4700::1111].each do |address|
        expect(described_class.public_address?(address)).to be(true), address
      end
    end

    it "refuses every private and special-use range, including the ones IPAddr's predicates miss" do
      %w[
        127.0.0.1 10.1.2.3 172.16.0.1 192.168.1.1 169.254.169.254 0.0.0.0 100.64.0.1
        198.18.0.1 224.0.0.1 255.255.255.255
        ::1 :: fe80::1 fc00::1 ff02::1 ::ffff:127.0.0.1 ::127.0.0.1
        64:ff9b::a9fe:a9fe 64:ff9b:1::1 2002:7f00:1:: 2001::1 2001:db8::1
      ].each do |address|
        expect(described_class.public_address?(address)).to be(false), address
      end
    end
  end

  describe ".get refusals" do
    it "never opens a socket for a disallowed URL" do
      expect(TCPSocket).not_to receive(:open)
      %w[
        http://127.0.0.1/ http://localhost/ http://2130706433/ http://[::1]/ http://[::ffff:10.0.0.1]/
        http://169.254.169.254/latest/meta-data/ http://8.8.8.8:6379/ http://user:pw@8.8.8.8/
        file:///etc/passwd ftp://8.8.8.8/
      ].each do |url|
        expect { described_class.get(url, max_bytes: 10) }.to raise_error(described_class::Error), url
      end
    end

    it "refuses a host when any one of its addresses is private" do
      allow_any_instance_of(described_class).to receive(:lookup).and_return(%w[8.8.8.8 10.0.0.1])
      expect { described_class.get("http://mixed.example/", max_bytes: 10) }
        .to raise_error(described_class::Error, /public address/)
    end
  end

  # A real local server, with only its own loopback address and port let through.
  describe ".get against a server" do
    let(:server) { TCPServer.new("127.0.0.1", 0) }
    let(:port) { server.addr[1] }
    let(:requests) { Queue.new }

    def serve(*responses)
      @thread = Thread.new do
        responses.each do |response|
          socket = server.accept
          request = +""
          while (line = socket.gets) && line != "\r\n"
            request << line
          end
          requests << request
          socket.write(response)
          socket.close
        rescue Errno::EPIPE, Errno::ECONNRESET
          nil
        end
      end
    end

    before do
      stub_const("PublicHttpClient::PORTS", [port])
      allow_any_instance_of(described_class).to receive(:lookup) do |_, host|
        (host == "internal.example") ? ["10.0.0.1"] : ["127.0.0.1"]
      end
      allow(described_class).to receive(:public_address?) { |address| address == "127.0.0.1" }
    end

    after do
      @thread&.kill
      server.close
    end

    it "pins the checked address while sending the real Host, and reports the final URL" do
      serve("HTTP/1.1 302 Found\r\nLocation: http://final.example:#{port}/b\r\nContent-Length: 0\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n\r\nhello")

      response = described_class.get("http://start.example:#{port}/a", max_bytes: 100)

      expect(response.body).to eq("hello")
      expect(response.uri.to_s).to eq("http://final.example:#{port}/b")
      expect(response).to have_attributes(content_type: "text/html", charset: "utf-8")
      expect(requests.pop).to include("Host: start.example")
    end

    it "re-checks the target of a redirect" do
      serve("HTTP/1.1 302 Found\r\nLocation: http://internal.example:#{port}/\r\nContent-Length: 0\r\n\r\n")
      expect { described_class.get("http://start.example:#{port}/", max_bytes: 100) }
        .to raise_error(described_class::Error, /internal.example does not resolve to a public address/)
    end

    it "gives up on a redirect loop" do
      serve(*["HTTP/1.1 302 Found\r\nLocation: /\r\nContent-Length: 0\r\n\r\n"] * 6)
      expect { described_class.get("http://start.example:#{port}/", max_bytes: 100) }
        .to raise_error(described_class::Error, /too many redirects/)
    end

    it "stops reading at the cap" do
      serve("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n#{"x" * 5000}")
      expect(described_class.get("http://start.example:#{port}/", max_bytes: 100).body.bytesize).to eq(100)
    end

    it "rejects an oversized body when half of it is useless" do
      serve("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n\r\n#{"x" * 5000}")
      expect { described_class.get("http://start.example:#{port}/", max_bytes: 100, overflow: :reject) }
        .to raise_error(described_class::Error, /larger than/)
    end

    it "bounds the whole fetch, not just each read" do
      stub_const("PublicHttpClient::DEADLINE", 0.3)
      @thread = Thread.new { server.accept && sleep }
      expect { described_class.get("http://start.example:#{port}/", max_bytes: 100) }
        .to raise_error(described_class::Error, /Timeout/)
    end
  end
end
