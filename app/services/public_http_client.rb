require "net/http"

# GET for URLs a USER typed. Anything that fetches one of those is a server-side request
# forgery target ("unfurl http://169.254.169.254/…"), so this is the only way the app may
# do it. The guards, all re-applied on EVERY redirect hop:
#
#   - http/https on their default ports, no credentials in the URL;
#   - the hostname is resolved HERE, every address it returns must be public, and the
#     connection is pinned to the address that was checked (`ipaddr=`). Checking and then
#     letting Net::HTTP resolve again is a DNS-rebinding hole;
#   - no environment proxy: it would do its own resolution and void the pin;
#   - a size cap while streaming, and one deadline over the whole chain, because a
#     per-read timeout alone lets a server drip a byte at a time and hold a worker.
#
# The ranges are spelled out rather than using IPAddr#private?/#loopback?/#link_local?:
# those predicates miss CGNAT, NAT64 and 6to4, which is exactly how Campfire's unfurl guard
# was bypassed (CVE-2026-100355).
class PublicHttpClient
  class Error < StandardError; end

  Response = Data.define(:uri, :content_type, :charset, :body)

  USER_AGENT = "Mozilla/5.0 (compatible; HoojahBot/1.0; +https://hoojah.rudzainy.com)"
  PORTS = [80, 443].freeze
  MAX_REDIRECTS = 4
  READ_TIMEOUT = 5
  DEADLINE = 12

  NON_PUBLIC_V4 = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
    192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15
    198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
  ].map { |range| IPAddr.new(range) }.freeze

  # IPv6 is an allowlist: only global unicast, minus the special-use blocks carved out of
  # it (Teredo and friends, documentation, 6to4). Mapped, NAT64, unique-local and
  # link-local addresses all sit outside 2000::/3 and so never pass.
  GLOBAL_V6 = IPAddr.new("2000::/3")
  NON_PUBLIC_V6 = %w[2001::/23 2001:db8::/32 2002::/16 3fff::/20].map { |range| IPAddr.new(range) }.freeze

  NETWORK_ERRORS = [
    SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
    Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError,
    URI::Error, IPAddr::Error, Zlib::Error
  ].freeze

  # `overflow:` decides what a body past max_bytes means. :truncate suits HTML (the
  # metadata is near the top); :reject suits an image (half of one is useless).
  def self.get(url, max_bytes:, overflow: :truncate, accept: "*/*")
    Timeout.timeout(DEADLINE) { new(max_bytes:, overflow:, accept:).get(url) }
  rescue *NETWORK_ERRORS => e
    raise Error, "#{e.class}: #{e.message}"
  end

  def self.public_address?(address)
    ip = IPAddr.new(address)
    return NON_PUBLIC_V4.none? { |range| range.include?(ip) } if ip.ipv4?
    GLOBAL_V6.include?(ip) && NON_PUBLIC_V6.none? { |range| range.include?(ip) }
  end

  def initialize(max_bytes:, overflow:, accept:)
    @max_bytes = max_bytes
    @overflow = overflow
    @accept = accept
  end

  def get(url)
    uri = URI.parse(url)
    (MAX_REDIRECTS + 1).times do
      result = request(uri)
      return result if result.is_a?(Response)
      uri = result
    end
    raise Error, "too many redirects"
  end

  private

  # A Response, or the URI to try next.
  def request(uri)
    address = resolve(uri)
    http = Net::HTTP.new(uri.hostname, uri.port, nil)
    http.ipaddr = address
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = http.read_timeout = http.ssl_timeout = READ_TIMEOUT
    http.max_retries = 0

    http.start do
      http.request(build_request(uri)) do |response|
        case response
        when Net::HTTPSuccess
          return Response.new(uri:, content_type: response.content_type.to_s.downcase,
            charset: response.type_params["charset"], body: read(response))
        when Net::HTTPRedirection
          raise Error, "redirect without a location" if response["location"].blank?
          return URI.join(uri, response["location"])
        else
          raise Error, "HTTP #{response.code}"
        end
      end
    end
  end

  # "identity": a compressed body could inflate far past the cap inside one chunk.
  def build_request(uri)
    Net::HTTP::Get.new(uri, "User-Agent" => USER_AGENT, "Accept" => @accept, "Accept-Encoding" => "identity")
  end

  def resolve(uri)
    unless uri.is_a?(URI::HTTP) && uri.hostname.present? && uri.userinfo.nil? && PORTS.include?(uri.port)
      raise Error, "URL not allowed"
    end
    addresses = lookup(uri.hostname)
    unless addresses.any? && addresses.all? { |address| self.class.public_address?(address) }
      raise Error, "#{uri.hostname} does not resolve to a public address"
    end
    # Prefer IPv4: containers commonly have no IPv6 route.
    addresses.find { |address| IPAddr.new(address).ipv4? } || addresses.first
  end

  def lookup(hostname)
    Addrinfo.getaddrinfo(hostname, nil, nil, :STREAM).map(&:ip_address).uniq
  end

  def read(response)
    body = +"".b
    response.read_body do |chunk|
      body << chunk
      next if body.bytesize <= @max_bytes
      raise Error, "body larger than #{@max_bytes} bytes" if @overflow == :reject
      return body.byteslice(0, @max_bytes)
    end
    body
  end
end
