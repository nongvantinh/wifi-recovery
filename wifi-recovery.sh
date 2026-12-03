#!/usr/bin/env bash
# Continuous NetworkManager Wi-Fi recovery. No passwords are read or stored.
set -u
export LC_ALL=C
IFACE=""
for cmd in nmcli curl flock timeout awk sort cut; do
    command -v "$cmd" >/dev/null || { echo "Missing dependency: $cmd" >&2; exit 1; }
done
INTERVAL=${WIFI_INTERVAL:-10}
FAIL_LIMIT=${WIFI_FAIL_LIMIT:-3}
WAIT=${WIFI_CONNECT_TIMEOUT:-25}
BACKOFF=${WIFI_BACKOFF:-15}
URL1=${WIFI_PROBE_URL1:-https://www.gstatic.com/generate_204}
URL2=${WIFI_PROBE_URL2:-https://cp.cloudflare.com/generate_204}
log() { printf '%s %s\n' "$(date -Is)" "$*"; }
nm() { timeout 35 nmcli "$@"; }
interfaces() {
    nm -t -e no -f DEVICE,TYPE,STATE device status |
        awk -F: -v wanted="${WIFI_IFACE:-}" '$2 == "wifi" && $3 != "unmanaged" && $3 != "unavailable" && (wanted == "" || $1 == wanted) {print $1}'
}
active_uuid() {
    nm -t -e no -f UUID,DEVICE connection show --active |
        awk -F: -v dev="$IFACE" '$2 == dev {print $1; exit}'
}
healthy() {
    local state url code
    state=$(nm -g GENERAL.STATE device show "$IFACE" 2>/dev/null) || return 1
    [[ ${state%% *} == 100 ]] || return 1
    for url in "$URL1" "$URL2"; do
        code=$(curl --noproxy '*' --interface "$IFACE" --connect-timeout 3 \
            --max-time 5 --silent --output /dev/null --write-out '%{http_code}' "$url") || continue
        [[ $code == 204 ]] && return 0
    done
    return 1
}
profiles() {
    nm -t -e no -f UUID,TYPE,AUTOCONNECT-PRIORITY,TIMESTAMP connection show |
        awk -F: '$2 == "802-11-wireless" || $2 == "wifi"' |
        sort -t: -k3,3nr -k4,4nr | cut -d: -f1
}
find_healthy() {
    local dev
    for dev in "${devices[@]}"; do
        IFACE=$dev
        if healthy; then return 0; fi
    done
    return 1
}
if [[ ${1:-} == --check ]]; then
    mapfile -t devices < <(interfaces)
    log "Interfaces: ${devices[*]:-(none)}; saved Wi-Fi profiles: $(profiles | wc -l)"
    if find_healthy; then log "Internet probe succeeded on $IFACE"; exit 0; fi
    log "Internet probe failed"; exit 1
fi
if [[ ${1:-} != "" ]]; then echo "Usage: $0 [--check]"; exit 2; fi
for value in "$INTERVAL" "$FAIL_LIMIT" "$WAIT" "$BACKOFF"; do
    [[ $value =~ ^[1-9][0-9]*$ ]] || { log "Invalid numeric configuration"; exit 2; }
done
(( WAIT <= 30 )) || { log "WIFI_CONNECT_TIMEOUT must be <= 30"; exit 2; }
lockdir=${WIFI_LOCK_DIR:-${XDG_RUNTIME_DIR:-"${HOME:?}/.cache"}}
mkdir -p "$lockdir" || exit 1
exec 9>"$lockdir/wifi-recovery.lock" || exit 1
flock -n 9 || { log "Another recovery process is already running"; exit 1; }
trap 'log "Recovery stopped"; exit 0' INT TERM
last_good=""
fails=0
log "Discovering Wi-Fi adapters; checking every ${INTERVAL}s; retrying indefinitely"
while true; do
    mapfile -t devices < <(interfaces)
    if find_healthy; then
        current=$(active_uuid)
        if [[ $current != "$last_good" || $fails -gt 0 ]]; then
            log "Internet working on $(nm -g GENERAL.CONNECTION device show "$IFACE")"
        fi
        last_good=$current
        fails=0
        sleep "$INTERVAL"
        continue
    fi
    ((fails+=1))
    log "Connectivity check failed ($fails/$FAIL_LIMIT)"
    if (( fails < FAIL_LIMIT )); then sleep "$INTERVAL"; continue; fi
    # Respect airplane mode / deliberate radio disablement; keep checking.
    if [[ $(nm radio wifi 2>/dev/null) != enabled ]]; then
        log "Wi-Fi radio disabled or NetworkManager unavailable; waiting"
        sleep "$BACKOFF"; continue
    fi
    recovered=0
    for IFACE in "${devices[@]}"; do
    # Refresh scan and profile lists each sweep (including newly saved profiles).
    nm --wait 10 device wifi rescan ifname "$IFACE" >/dev/null 2>&1 || true
    sleep 2
    mapfile -t scan < <(nm -t -e no -f BSSID,SIGNAL,SSID device wifi list ifname "$IFACE" --rescan no 2>/dev/null)
    mapfile -t saved < <(profiles)
    # Prioritize the last working profile, then saved priority and recency.
    ordered=()
    for uuid in "${saved[@]}"; do
        [[ $uuid == "$last_good" ]] && ordered+=("$uuid")
    done
    for uuid in "${saved[@]}"; do
        [[ $uuid != "$last_good" ]] && ordered+=("$uuid")
    done
    for uuid in "${ordered[@]}"; do
        # Stop immediately if NetworkManager has already recovered by itself.
        target=$IFACE
        if find_healthy; then recovered=1; break; fi
        IFACE=$target
        ssid=$(nm -e no -g 802-11-wireless.ssid connection show uuid "$uuid" 2>/dev/null) || continue
        [[ -n $ssid && $ssid != -- ]] || continue
        aps=()
        for line in "${scan[@]}"; do
            bssid=${line:0:17}
            [[ $bssid =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ ]] || continue
            rest=${line:18}
            [[ ${rest#*:} == "$ssid" ]] && aps+=("$bssid")
        done
        if (( ${#aps[@]} == 0 )); then
            hidden=$(nm -g 802-11-wireless.hidden connection show uuid "$uuid" 2>/dev/null)
            [[ $hidden == yes ]] || continue
            aps+=("")
        fi
        # Try every visible AP/band for each saved SSID, strongest scan result first.
        for ap in "${aps[@]}"; do
            target=$IFACE
            if find_healthy; then recovered=1; break 2; fi
            IFACE=$target
            log "Trying $ssid ${ap:-[hidden]}"
            args=(--wait "$WAIT" connection up uuid "$uuid" ifname "$IFACE")
            [[ -n $ap ]] && args+=(ap "$ap")
            nm "${args[@]}" 2>&1 || true
            target=$IFACE
            if find_healthy; then recovered=1; break 2; fi
            IFACE=$target
        done
    done
    (( recovered )) && break
    done
    if (( recovered )); then
        last_good=$(active_uuid)
        log "Recovered internet on $(nm -g GENERAL.CONNECTION device show "$IFACE")"
        fails=0
        sleep "$INTERVAL"
    else
        log "No working saved network yet; rescanning in ${BACKOFF}s"
        sleep "$BACKOFF"
    fi
done
