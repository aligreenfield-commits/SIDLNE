# Updates only the Promotional Text on the version that is live on the App Store.
# Apple lets this one field change at any time, without App Review.
# Usage: ruby asc-promo.rb KEY_PATH KEY_ID ISSUER_ID
require "openssl"
require "json"
require "base64"
require "net/http"

key_path, key_id, issuer = ARGV
APP_ID = "6819790430"
LISTING = JSON.parse(File.read(File.join(__dir__, "../../appstore/listing.json")))
TEXT = LISTING.fetch("promotionalText").strip
LOCALE = LISTING["locale"] || "en-US"
abort "::error::Promotional Text is #{TEXT.length} characters; Apple allows 170." if TEXT.length > 170

def b64(s) = Base64.urlsafe_encode64(s, padding: false)
KEY = OpenSSL::PKey::EC.new(File.read(key_path))
header = b64({ alg: "ES256", kid: key_id, typ: "JWT" }.to_json)
now = Time.now.to_i
payload = b64({ iss: issuer, iat: now, exp: now + 900, aud: "appstoreconnect-v1" }.to_json)
der = KEY.sign(OpenSSL::Digest.new("SHA256"), "#{header}.#{payload}")
r, s = OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\0") }
TOKEN = "#{header}.#{payload}.#{b64(r + s)}"

def api(method, path, body = nil)
  uri = URI("https://api.appstoreconnect.apple.com#{path}")
  Net::HTTP.start(uri.host, uri.port, use_ssl: true) do |h|
    req = Net::HTTP.const_get(method.capitalize).new(uri, "Authorization" => "Bearer #{TOKEN}", "Content-Type" => "application/json")
    req.body = body.to_json if body
    res = h.request(req)
    abort "::error::#{method} #{uri.path}: HTTP #{res.code} #{res.body.to_s.gsub(/\s+/, ' ')[0, 300]}" unless res.code.start_with?("2")
    JSON.parse(res.body)
  end
end

live = api("GET", "/v1/apps/#{APP_ID}/appStoreVersions?filter[appStoreState]=READY_FOR_SALE&limit=1")["data"].first
abort "::error::No version is live on the App Store." unless live
loc = api("GET", "/v1/appStoreVersions/#{live['id']}/appStoreVersionLocalizations?limit=50")["data"].find { |l| l.dig("attributes", "locale") == LOCALE }
abort "::error::No #{LOCALE} listing on version #{live.dig('attributes', 'versionString')}." unless loc
before = loc.dig("attributes", "promotionalText").to_s
puts "Live version: #{live.dig('attributes', 'versionString')}"
puts "Before: #{before}"
if before.strip == TEXT
  puts "Already up to date."
else
  api("PATCH", "/v1/appStoreVersionLocalizations/#{loc['id']}", { data: { type: "appStoreVersionLocalizations", id: loc["id"], attributes: { promotionalText: TEXT } } })
  puts "After:  #{TEXT}"
end
