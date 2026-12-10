#!/usr/bin/env bash
# ============================================================================
#  FIT School -- GPS gateway on a Linux cloud server (2026-12-04).
#  Run:  sudo bash setup_gps_gateway.sh [school project ref]
#
#  Only for trackers that send to an IP address and port (GT06/Concox,
#  Teltonika, Coban, Queclink, most AIS-140 boxes ...). Phones and trackers
#  whose own platform can forward data to a web address need none of this.
#  One server serves ONE school (its positions go to that school's database).
#
#  WHAT IT DOES (safe to run again):
#    1. installs Traccar (free GPS software for 200+ tracker types) if missing
#    2. asks for the school's Supabase project and its GPS key
#       (GPS_INGEST_KEY), and checks with the school's GPS address that the
#       key is right -- nothing is changed if it is not
#    3. sets Traccar to send every position there (traccar.xml; the old file
#       is kept next to it), to accept trackers it does not know yet, and to
#       drop positions without a GPS fix
#    4. opens the tracker ports in ufw (if ufw is on)
#    5. restarts Traccar and shows what to set on the trackers
#
#  Test without changing anything: FIT_DRYRUN=1 (tests also use
#  FIT_TRACCAR_CONF = a traccar.xml to read, FIT_GPS_KEY).
# ============================================================================
set -euo pipefail

DRY=${FIT_DRYRUN:-}
CONF=${FIT_TRACCAR_CONF:-/opt/traccar/conf/traccar.xml}

say() { printf '%s\n' "$*"; }
fail() {
  printf '\n%s\nFix that, then run this again (it is safe to repeat).\n' "$*" >&2
  exit 1
}
urlenc() { # percent-encode everything but A-Z a-z 0-9 . _ ~ -
  local s=$1 o='' c h i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in
      [A-Za-z0-9._~-]) o+=$c ;;
      *) printf -v h '%%%02X' "'$c"; o+=$h ;;
    esac
  done
  printf '%s' "$o"
}

say ''
say '  FIT School -- GPS gateway (Traccar) on this server'
[ -n "$DRY" ] && say '  (DRY RUN: nothing is changed)'
say ''
[ -n "$DRY" ] || [ "$(id -u)" = 0 ] || fail 'Run it as root: sudo bash setup_gps_gateway.sh'

# ---- 1. Traccar ------------------------------------------------------------------
if [ ! -f "$CONF" ]; then
  [ -n "$DRY" ] && fail "(dry run) no $CONF"
  say 'Traccar is not installed yet: installing the latest release...'
  case $(uname -m) in
    x86_64 | amd64) arch=linux-64 ;;
    aarch64 | arm64) arch=linux-arm64 ;;
    *) arch=linux-arm ;;
  esac
  if ! command -v unzip >/dev/null || ! command -v curl >/dev/null; then
    apt-get update -qq && apt-get install -y -qq unzip curl >/dev/null
  fi
  zipurl=$(curl -fsSL https://api.github.com/repos/traccar/traccar/releases/latest |
    grep -oE "\"browser_download_url\": *\"[^\"]*traccar-$arch-[^\"]*\.zip\"" | head -1 | sed -E 's/.*"(https[^"]+)"$/\1/' || true)
  [ -n "$zipurl" ] || fail 'Could not find the Traccar download. Install it by hand (https://www.traccar.org/linux/), then run this again.'
  tmp=$(mktemp -d)
  curl -fsSL "$zipurl" -o "$tmp/traccar.zip"
  unzip -q "$tmp/traccar.zip" -d "$tmp"
  (cd "$tmp" && ./traccar.run)
  rm -rf "$tmp"
  systemctl enable traccar >/dev/null 2>&1 || true
  [ -f "$CONF" ] || fail "Traccar installed, but $CONF is missing."
fi
grep -q '</properties>' "$CONF" || fail "$CONF does not look like a Traccar settings file."
say "Traccar settings: $CONF"

# ---- 2. the school, its GPS key, and a check with its GPS address ------------
in=${1:-}
if [ -z "$in" ]; then
  say ''
  say "Paste the school's Supabase project ref or address, e.g. https://abcdefghijklmnopqrst.supabase.co"
  read -r -p 'Project: ' in
fi
ref=$(printf '%s' "$in" | tr 'A-Z' 'a-z' | grep -oE '(^|[^a-z0-9])[a-z]{20}([^a-z0-9]|$)' | head -1 | tr -cd 'a-z' || true)
[ ${#ref} -eq 20 ] || fail "'$in' is not a Supabase project ref or address (a ref is 20 small letters)."
say "Project: $ref"

key=${FIT_GPS_KEY:-}
if [ -z "$key" ]; then
  say ''
  say "The school's GPS key: the GPS_INGEST_KEY set on that Supabase project."
  read -r -s -p 'GPS key (not shown while typing): ' key
  say ''
fi
[ ${#key} -ge 16 ] || fail "That key is shorter than 16 characters. Use the GPS_INGEST_KEY set on the school's project."

address="https://$ref.supabase.co/functions/v1/gps-ingest"
say "Checking the key with the school's GPS address..."
hf=$(mktemp) # the key goes in a file, not on the command line
chmod 600 "$hf"
printf 'x-gps-key: %s\n' "$key" >"$hf"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 -X POST -H @"$hf" -H 'content-type: application/json' \
  --data '{"check":"fit-gps-gateway"}' "$address" || true)
rm -f "$hf"
case $code in
  400) problem='' ;; # the key is right; the check carries no position
  401) problem="The school's GPS address says the key is WRONG. Use the GPS_INGEST_KEY set on that project." ;;
  503) problem='GPS_INGEST_KEY is not set on that project yet. Set it first (see scripts/secret_keys_for_new_db.txt).' ;;
  404) problem='That project has no GPS address (gps-ingest). Install it first with supabase\deploy_school_functions.cmd.' ;;
  000 | '') problem="No answer from the school's GPS address. Check this server's internet." ;;
  *) problem="Unexpected answer $code from the school's GPS address." ;;
esac
if [ -n "$problem" ]; then
  [ -n "$DRY" ] || fail "$problem"
  say "  (dry run) $problem"
else
  say 'The key is right.'
fi

# ---- 3. traccar.xml -----------------------------------------------------------------
new=$(mktemp)
# our earlier lines, and forward keys of older Traccar guides
sed -E -e '/<!-- FIT School GPS gateway/d' \
  -e "/<entry key=['\"](forward\.(url|type|json|enable|header|retry\.enable)|database\.registerUnknown|filter\.(enable|invalid|zero|duplicate))['\"]>/d" \
  -e '/<\/properties>/,$d' "$CONF" >"$new"
{
  say "    <!-- FIT School GPS gateway: positions go to the school's database (setup_gps_gateway.sh $(date +%F)) -->"
  say "    <entry key='forward.url'>$address?key=$(urlenc "$key")</entry>"
  say "    <entry key='forward.type'>json</entry>"
  say "    <entry key='forward.retry.enable'>true</entry>"
  say "    <entry key='database.registerUnknown'>true</entry>"
  say "    <entry key='filter.enable'>true</entry>"
  say "    <entry key='filter.invalid'>true</entry>"
  say "    <entry key='filter.zero'>true</entry>"
  say "    <entry key='filter.duplicate'>true</entry>"
  say '</properties>'
} >>"$new"
if [ -n "$DRY" ]; then
  cp "$new" "$CONF.dryrun.xml"
  say "  (dry run) the new settings are in $CONF.dryrun.xml"
else
  backup="$CONF.before-fit-$(date +%Y%m%d-%H%M%S)"
  cp -p "$CONF" "$backup"
  cat "$new" >"$CONF" # keeps the file's owner and rights
  chmod o-r "$CONF" # it holds the GPS key
  say "Traccar settings saved (the old file: $backup)."
fi
rm -f "$new"

# ---- 4. tracker ports (5000-5999 only: never the web page, 8082) ---------------------
lo=5000 hi=5300
def="$(dirname "$CONF")/default.xml"
if [ -f "$def" ]; then
  ports=$(grep -oE "key=['\"][a-z0-9]+\.port['\"]>[0-9]+<" "$def" | grep -oE '[0-9]+<$' | tr -d '<' | awk '$1 >= 5000 && $1 <= 5999' | sort -n || true)
  if [ -n "$ports" ]; then lo=$(printf '%s\n' "$ports" | head -1); hi=$(printf '%s\n' "$ports" | tail -1); fi
fi
if [ -n "$DRY" ]; then
  say "  (dry run) would open TCP and UDP ports $lo-$hi in ufw (if it is on)"
elif command -v ufw >/dev/null && ufw status | grep -q 'Status: active'; then
  ufw allow "$lo:$hi/tcp" >/dev/null
  ufw allow "$lo:$hi/udp" >/dev/null
  say "Tracker ports $lo-$hi are open in ufw."
else
  say "ufw is off: nothing to open on the server itself."
fi

# ---- 5. restart Traccar, and what to do next ------------------------------------
if [ -n "$DRY" ]; then
  say '  (dry run) would restart Traccar'
else
  systemctl restart traccar
  say 'Traccar restarted with the new settings.'
fi
ip=$(curl -s --max-time 10 https://api.ipify.org || true)
say ''
say 'NEXT'
say "  1. In the cloud provider's firewall (security group), allow TCP and UDP $lo-$hi."
say '     Do NOT open 8082 to everyone: to see the Traccar page, use'
say '     ssh -L 8082:localhost:8082 <user>@<this server>  and open http://localhost:8082'
say '     (the first time, create the Traccar login).'
say '  2. For each tracker, find its model at https://www.traccar.org/devices/ -- the PORT is'
say '     shown there (e.g. Concox GT06N = 5023, Teltonika FMB920 = 5027, Coban TK103-2B = 5001).'
say "  3. Set the tracker (usually an SMS command from its manual) to this server's IP and that port."
[ -n "$ip" ] && say "     This server's public IP: $ip"
say '  4. In FIT School: Transport > Vehicles > GPS Devices -- add it with its IMEI;'
say '     GPS Mapping -- put it on its bus.'
[ -n "$DRY" ] && say 'Dry run finished: nothing was changed.'
exit 0
