# Expires old TestFlight builds so the builds list in App Store Connect stays tidy.
# Keeps the build that is live on the App Store, any build attached to a version that is
# being prepared or reviewed, and the newest build. Customers see no change.
# Usage: ruby asc-expire-builds.rb KEY_PATH KEY_ID ISSUER_ID DRY_RUN(true|false)
require "openssl"
require "json"
require "base64"
require "net/http"

key_path, key_id, issuer, dry = ARGV
DRY = dry.to_s != "false"
APP_ID = "6819790430"
def b64(s) = Base64.urlsafe_encode64(s, padding: false)
KEY = OpenSSL::PKey::EC.new(File.read(key_path))
def token(key_id, issuer)
  header = b64({ alg: "ES256", kid: key_id, typ: "JWT" }.to_json)
  now = Time.now.to_i
  payload = b64({ iss: issuer, iat: now, exp: now + 900, aud: "appstoreconnect-v1" }.to_json)
  der = KEY.sign(OpenSSL::Digest.new("SHA256"), "#{header}.#{payload}")
  r, s = OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\0") }
  "#{header}.#{payload}.#{b64(r + s)}"
end
TOKEN = token(key_id, issuer)

def api(method, path, body = nil)
  uri = URI(path.start_with?("http") ? path : "https://api.appstoreconnect.apple.com#{path}")
  Net::HTTP.start(uri.host, uri.port, use_ssl: true) do |h|
    req = Net::HTTP.const_get(method.capitalize).new(uri, "Authorization" => "Bearer #{TOKEN}", "Content-Type" => "application/json")
    req.body = body.to_json if body
    res = h.request(req)
    abort "::error::#{method} #{uri.path}: HTTP #{res.code} #{res.body.to_s.gsub(/\s+/, ' ')[0, 300]}" unless res.code.start_with?("2")
    res.body.to_s.empty? ? {} : JSON.parse(res.body)
  end
end

# Builds attached to App Store versions (live, in review, or being prepared) stay
keep = {}
api("GET", "/v1/apps/#{APP_ID}/appStoreVersions?limit=50&include=build")["data"].each do |v|
  bid = v.dig("relationships", "build", "data", "id")
  next unless bid
  state = v.dig("attributes", "appStoreState").to_s
  next if %w[REPLACED_WITH_NEW_VERSION REMOVED_FROM_SALE DEVELOPER_REMOVED_FROM_SALE].include?(state)
  keep[bid] = "App Store #{v.dig('attributes', 'versionString')} (#{state.downcase.tr('_', ' ')})"
end

# Every build for the app, newest first
builds = []
url = "/v1/builds?filter[app]=#{APP_ID}&sort=-uploadedDate&limit=200&fields[builds]=version,uploadedDate,expired,processingState&include=preReleaseVersion&fields[preReleaseVersions]=version"
versions = {}
while url
  page = api("GET", url)
  (page["included"] || []).each { |i| versions[i["id"]] = i.dig("attributes", "version") if i["type"] == "preReleaseVersions" }
  builds.concat(page["data"])
  url = page.dig("links", "next")
end
abort "::error::No builds found for app #{APP_ID}." if builds.empty?
newest = builds.first["id"]
keep[newest] ||= "newest build"

label = ->(b) { "#{versions[b.dig('relationships', 'preReleaseVersion', 'data', 'id')] || '?'} (#{b.dig('attributes', 'version')})" }
to_expire = builds.reject { |b| keep[b["id"]] || b.dig("attributes", "expired") }
puts "#{builds.size} builds in all. Keeping:"
builds.select { |b| keep[b["id"]] }.each { |b| puts "  #{label[b]}: #{keep[b['id']]}" }
puts "Already expired: #{builds.count { |b| b.dig('attributes', 'expired') && !keep[b['id']] }}"
puts "#{DRY ? 'Would expire' : 'Expiring'} #{to_expire.size}: #{to_expire.map(&label).join(', ')}"
unless DRY
  to_expire.each { |b| api("PATCH", "/v1/builds/#{b['id']}", { data: { type: "builds", id: b["id"], attributes: { expired: true } } }) }
  puts "Done. #{to_expire.size} old builds expired."
end
File.write(ENV["GITHUB_STEP_SUMMARY"], "Kept #{keep.size} builds; #{DRY ? 'would expire' : 'expired'} #{to_expire.size}.\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
