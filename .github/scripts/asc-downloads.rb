# Counts SIDLNE downloads from App Store Connect Sales reports and writes a short summary.
# Usage: ruby asc-downloads.rb KEY_PATH KEY_ID ISSUER_ID VENDOR_NUMBER OUT_FILE
# Apple publishes each day's report a day or so later, so "this week" ends two days ago
# (a Monday run covers Sunday to Saturday).
require "openssl"
require "json"
require "base64"
require "net/http"
require "zlib"
require "stringio"
require "date"

key_path, key_id, issuer, vendor, out_file = ARGV
APP_ID = "6819790430"
LAUNCH = Date.new(2026, 11, 19)
# Product type identifiers in Apple's Sales reports
NEW_TYPES = %w[1 1F 1T F1].freeze       # first-time downloads
REDOWNLOAD_TYPES = %w[3 3F 3T F3].freeze # people getting it again
UPDATE_TYPES = %w[7 7F 7T F7].freeze     # updates to a new version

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

# One Sales report as { new:, re:, updates:, countries: {code => new} }. Days with no activity count as zero.
def report(frequency, date_str)
  q = URI.encode_www_form("filter[frequency]" => frequency, "filter[reportType]" => "SALES", "filter[reportSubType]" => "SUMMARY",
                          "filter[vendorNumber]" => VENDOR, "filter[reportDate]" => date_str, "filter[version]" => "1_0")
  uri = URI("https://api.appstoreconnect.apple.com/v1/salesReports?#{q}")
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) do |h|
    h.get(uri, "Authorization" => "Bearer #{TOKEN}", "Accept" => "application/a-gzip")
  end
  empty = { new: 0, re: 0, updates: 0, countries: Hash.new(0) }
  return empty if res.code == "404" # Apple: no sales or downloads for that period
  unless res.code == "200"
    msg = res.body.to_s.gsub(/\s+/, " ")[0, 300]
    abort "::error::Apple rejected the Vendor Number. Check ASC_VENDOR_NUMBER (App Store Connect > Payments and Financial Reports, top left). Apple says: #{msg}" if msg =~ /vendor/i
    abort "::error::Sales report #{frequency} #{date_str}: HTTP #{res.code}. Apple says: #{msg}"
  end
  tsv = Zlib::GzipReader.new(StringIO.new(res.body)).read.force_encoding("UTF-8")
  rows = tsv.lines.map { |l| l.chomp.split("\t") }
  head = rows.shift || []
  col = ->(name) { head.index(name) }
  ui, ti, ai, ci = col["Units"], col["Product Type Identifier"], col["Apple Identifier"], col["Country Code"]
  rows.each_with_object(empty) do |r, acc|
    next unless r[ai].to_s == APP_ID
    units = r[ui].to_i
    type = r[ti].to_s
    if NEW_TYPES.include?(type) then acc[:new] += units; acc[:countries][r[ci]] += units
    elsif REDOWNLOAD_TYPES.include?(type) then acc[:re] += units
    elsif UPDATE_TYPES.include?(type) then acc[:updates] += units
    end
  end
end
VENDOR = vendor.to_s.strip
abort "::error::ASC_VENDOR_NUMBER is not set. Add it under Settings > Secrets and variables > Actions > Variables." if VENDOR.empty?

def sum(list) = list.each_with_object({ new: 0, re: 0, updates: 0, countries: Hash.new(0) }) { |r, a|
  a[:new] += r[:new]; a[:re] += r[:re]; a[:updates] += r[:updates]; r[:countries].each { |c, n| a[:countries][c] += n }
}

latest = Date.today - 2
week = (0..6).map { |i| latest - i }
prev = (7..13).map { |i| latest - i }
this_week = sum(week.map { |d| report("DAILY", d.iso8601) })
last_week = sum(prev.map { |d| report("DAILY", d.iso8601) })

# All-time: whole months from Apple's monthly reports, then the days of the current month
# (Apple posts a month's report about a week after it ends; until then that month is counted day by day.)
months = []
m = Date.new(LAUNCH.year, LAUNCH.month, 1)
while m.next_month + 8 <= Date.today
  months << report("MONTHLY", m.strftime("%Y-%m")); m = m.next_month
end
days = ([m, LAUNCH].max..latest).map { |d| report("DAILY", d.iso8601) }
total = sum(months + days)

change = last_week[:new].zero? ? "" : format(" (%+d%% vs. the week before)", ((this_week[:new] - last_week[:new]) * 100.0 / last_week[:new]).round)
top = this_week[:countries].sort_by { |_, n| -n }.first(5).map { |c, n| "#{c} #{n}" }.join(", ")
range = "#{week.last.strftime('%b %-d')} to #{latest.strftime('%b %-d')}"

lines = []
lines << "## SIDLNE downloads: #{range}"
lines << ""
lines << "| | This week | Week before |"
lines << "|---|---:|---:|"
lines << "| **New downloads** | **#{this_week[:new]}** | #{last_week[:new]} |"
lines << "| Re-downloads | #{this_week[:re]} | #{last_week[:re]} |"
lines << "| Updates installed | #{this_week[:updates]} | #{last_week[:updates]} |"
lines << ""
lines << "**#{this_week[:new]} new downloads this week**#{change}."
lines << "**#{total[:new]} total** since launch on #{LAUNCH.strftime('%b %-d, %Y')}."
lines << "Top countries this week: #{top}." unless top.empty?
lines << ""
lines << "_From Apple's Sales reports, which run about a day behind. Product page views and conversion are in App Store Connect > Analytics._"
File.write(out_file, lines.join("\n") + "\n")
puts lines.join("\n")
