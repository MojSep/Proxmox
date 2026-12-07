#!/bin/bash
# ============================================================================
#   Visit more at https://github.com/MojSep
# ============================================================================
#  Proxmox VE — Professional Health & Configuration Audit
#  Compatible: PVE 7.x / 8.x   |   Standalone, Cluster, and HCI (Ceph) hosts
#  Run as: root (required for corosync, pvecm, ceph, SSL inspection)
# ============================================================================

set -u

# ---------- Colors ----------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; MAGENTA='\033[0;35m'; CYAN='\033[0;36m'
BOLD='\033[1m'; NC='\033[0m'

PASS=0; FAIL=0; WARN=0

print_status() {
    case "$1" in
        OK)      echo -e "[${GREEN}PASS${NC}] $2"; ((PASS++)) ;;
        FAIL)    echo -e "[${RED}FAIL${NC}] $2"; ((FAIL++)) ;;
        WARN)    echo -e "[${YELLOW}WARN${NC}] $2"; ((WARN++)) ;;
        INFO)    echo -e "[${BLUE}INFO${NC}] $2" ;;
        HINT)    echo -e "       ${YELLOW}↳ hint: $2${NC}" ;;
        SECTION) echo -e "\n${BOLD}${CYAN}── $1 ──${NC}" ;;
    esac
}
command_exists() { command -v "$1" >/dev/null 2>&1; }

# ============================================================================
#  PHASE 0 — Prerequisites
# ============================================================================
clear
echo -e "${BOLD}${MAGENTA}════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${MAGENTA}   Proxmox VE — Professional Health & Configuration Audit       ${NC}"
echo -e "${BOLD}${MAGENTA}════════════════════════════════════════════════════════════════${NC}"
echo -e "${CYAN}Visit more at https://github.com/MojSep${NC}"
echo -e "Run time : $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo -e "Host     : $(hostname -f 2>/dev/null || hostname)  |  User: $(id -un)"

print_status SECTION "0. Prerequisites"

if [[ $(id -u) -ne 0 ]]; then
    print_status FAIL "Script must be run as root (many PVE tools require root)."
    print_status HINT "Re-run with: sudo $0"
    exit 1
fi
print_status OK "Running as root."

if command_exists pveversion && [[ -d /etc/pve ]]; then
    print_status OK "Proxmox VE detected."
else
    print_status FAIL "This is NOT a Proxmox VE host (pveversion or /etc/pve missing)."
    exit 1
fi

if [[ -r /etc/pve/local ]]; then
    print_status OK "pmxcfs (/etc/pve) is mounted and readable."
else
    print_status FAIL "pmxcfs not mounted — pve-cluster service is down."
    print_status HINT "Investigate: systemctl status pve-cluster; journalctl -u pve-cluster -n 50"
fi

# ============================================================================
#  PHASE 1 — System Info (kernel, uptime, resources)
# ============================================================================
print_status SECTION "1. System Info & Resources"

PVE_VER=$(pveversion 2>/dev/null | head -1)
print_status INFO "PVE version: ${PVE_VER:-<unknown>}"

KERNEL=$(uname -r)
DEFAULT_KERNEL=$(dpkg -l 'proxmox-kernel-*' 2>/dev/null | awk '/^ii/ {print $2}' | sed 's/proxmox-kernel-//' | sort -V | tail -1)
print_status INFO "Running kernel: ${KERNEL}"
if [[ -n "$DEFAULT_KERNEL" && "$KERNEL" != "$DEFAULT_KERNEL" ]]; then
    print_status WARN "Running kernel (${KERNEL}) is not the newest installed (${DEFAULT_KERNEL})."
    print_status HINT "A reboot may be pending; check: pveversion -v | grep kernel"
else
    print_status OK "Running kernel matches newest installed (${DEFAULT_KERNEL:-unknown})."
fi

UPTIME_SEC=$(awk '{print int($1)}' /proc/uptime)
UP_H=$(printf "%dd %dh %dm" $((UPTIME_SEC/86400)) $(( (UPTIME_SEC%86400)/3600 )) $(( (UPTIME_SEC%3600)/60 )))
print_status INFO "Uptime: ${UP_H}"

REBOOT_REQ="no"
[[ -f /var/run/reboot-required ]] && REBOOT_REQ="yes"
if [[ "$REBOOT_REQ" == "yes" ]]; then
    print_status WARN "Reboot required (/var/run/reboot-required present)."
    print_status HINT "Package upgrades awaiting reboot; schedule a maintenance window."
else
    print_status OK "No reboot pending."
fi

CPU_CORES=$(nproc)
LOAD1=$(awk '{print $1}' /proc/loadavg)
LOAD_PCT=$(awk -v l="$LOAD1" -v c="$CPU_CORES" 'BEGIN{printf "%d", (l/c)*100}')
if   [[ "$LOAD_PCT" -ge 150 ]]; then print_status FAIL "Load average ${LOAD1} on ${CPU_CORES} cores (${LOAD_PCT}% — critical)."
elif [[ "$LOAD_PCT" -ge 100 ]]; then print_status WARN "Load average ${LOAD1} on ${CPU_CORES} cores (${LOAD_PCT}% — saturated)."
else                                print_status OK   "Load average ${LOAD1} on ${CPU_CORES} cores (${LOAD_PCT}%)."
fi

MEM_TOTAL_MB=$(awk '/^MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo)
MEM_AVAIL_MB=$(awk '/^MemAvailable:/ {printf "%d", $2/1024}' /proc/meminfo)
MEM_USED_MB=$((MEM_TOTAL_MB - MEM_AVAIL_MB))
MEM_PCT=$(( MEM_TOTAL_MB > 0 ? MEM_USED_MB * 100 / MEM_TOTAL_MB : 0 ))
if   [[ "$MEM_PCT" -ge 92 ]]; then print_status FAIL "Memory usage ${MEM_PCT}% (${MEM_USED_MB}/${MEM_TOTAL_MB} MB — critical)."
elif [[ "$MEM_PCT" -ge 80 ]]; then print_status WARN "Memory usage ${MEM_PCT}% (${MEM_USED_MB}/${MEM_TOTAL_MB} MB)."
else                                print_status OK   "Memory usage ${MEM_PCT}% (${MEM_USED_MB}/${MEM_TOTAL_MB} MB)."
fi

SWAP_TOTAL=$(awk '/^SwapTotal:/ {printf "%d", $2/1024}' /proc/meminfo)
SWAP_USED_MB=$(awk '/^SwapTotal:/ {t=$2} /^SwapFree:/ {f=$2} END {printf "%d", (t-f)/1024}' /proc/meminfo)
if [[ "$SWAP_TOTAL" -gt 0 ]]; then
    SWAP_PCT=$(( SWAP_USED_MB * 100 / SWAP_TOTAL ))
    if   [[ "$SWAP_PCT" -ge 50 ]]; then print_status WARN "Swap usage ${SWAP_PCT}% (${SWAP_USED_MB}/${SWAP_TOTAL} MB — memory pressure)."
    else                                print_status OK   "Swap usage ${SWAP_PCT}% (${SWAP_USED_MB}/${SWAP_TOTAL} MB)."
    fi
else
    print_status INFO "No swap configured."
fi

ROOT_USAGE=$(df -P / | awk 'NR==2 {gsub("%",""); print $5}')
ROOT_AVAIL=$(df -Ph / | awk 'NR==2 {print $4}')
if   [[ "$ROOT_USAGE" -ge 90 ]]; then print_status FAIL "Root filesystem ${ROOT_USAGE}% used (${ROOT_AVAIL} free)."
elif [[ "$ROOT_USAGE" -ge 80 ]]; then print_status WARN "Root filesystem ${ROOT_USAGE}% used (${ROOT_AVAIL} free)."
else                                  print_status OK   "Root filesystem ${ROOT_USAGE}% used (${ROOT_AVAIL} free)."
fi

if [[ -d /var/lib/vz ]]; then
    VZ_USAGE=$(df -P /var/lib/vz | awk 'NR==2 {gsub("%",""); print $5}')
    VZ_AVAIL=$(df -Ph /var/lib/vz | awk 'NR==2 {print $4}')
    if   [[ "$VZ_USAGE" -ge 90 ]]; then print_status FAIL "/var/lib/vz ${VZ_USAGE}% used (${VZ_AVAIL} free)."
    elif [[ "$VZ_USAGE" -ge 80 ]]; then print_status WARN "/var/lib/vz ${VZ_USAGE}% used (${VZ_AVAIL} free)."
    else                                print_status OK   "/var/lib/vz ${VZ_USAGE}% used (${VZ_AVAIL} free)."
    fi
fi

# ============================================================================
#  PHASE 2 — Core PVE services
# ============================================================================
print_status SECTION "2. Core PVE Services"

CORE_SERVICES=(pve-cluster pvedaemon pveproxy pvestatd pve-firewall)
for svc in "${CORE_SERVICES[@]}"; do
    if ! systemctl list-unit-files "${svc}.service" >/dev/null 2>&1 \
       || ! systemctl cat "${svc}.service" >/dev/null 2>&1; then
        print_status INFO "Service ${svc} — not installed (skipped)."
        continue
    fi
    enabled=$(systemctl is-enabled "${svc}.service" 2>/dev/null || echo "unknown")
    active=$(systemctl is-active "${svc}.service" 2>/dev/null || echo "inactive")
    if [[ "$active" == "active" && "$enabled" == "enabled" ]]; then
        print_status OK "${svc} — active + enabled."
    elif [[ "$active" == "active" && "$enabled" != "enabled" ]]; then
        print_status WARN "${svc} — active but NOT enabled at boot."
        print_status HINT "systemctl enable ${svc}"
    else
        print_status FAIL "${svc} — NOT active (state='${active}')."
        print_status HINT "journalctl -u ${svc} -n 50 --no-pager"
    fi
done

# Optional: spiceproxy is present on all PVE hosts
if systemctl list-unit-files spiceproxy.service >/dev/null 2>&1; then
    sp=$(systemctl is-active spiceproxy 2>/dev/null || echo inactive)
    [[ "$sp" == "active" ]] && print_status OK "spiceproxy — active." \
                            || print_status WARN "spiceproxy — not active (console via SPICE unavailable)."
fi

# ============================================================================
#  PHASE 3 — Cluster / Corosync
# ============================================================================
print_status SECTION "3. Cluster / Corosync"

if [[ -f /etc/pve/corosync.conf ]]; then
    print_status INFO "Cluster configuration detected (/etc/pve/corosync.conf)."

    if command_exists pvecm; then
        CM_STATUS=$(timeout 8 pvecm status 2>&1 || true)
        if echo "$CM_STATUS" | grep -qi "Quorate:[[:space:]]*Yes"; then
            print_status OK "Cluster is QUORATE."
            NODES=$(echo "$CM_STATUS" | grep -i "Nodes:" | awk '{print $2}')
            print_status INFO "Cluster nodes: ${NODES:-unknown}"
        elif echo "$CM_STATUS" | grep -qi "Quorate:[[:space:]]*No"; then
            print_status FAIL "Cluster has LOST QUORUM — read-only pmxcfs, VMs may freeze."
            print_status HINT "pvecm status ; systemctl status corosync ; pvecm expected <n>"
        else
            print_status FAIL "Unable to determine quorum status."
            print_status HINT "pvecm status (run as root)"
        fi

        # Corosync ring errors
        RING_ERR=$(echo "$CM_STATUS" | grep -i "errors" | head -1)
        [[ -n "$RING_ERR" ]] && print_status INFO "Ring: ${RING_ERR}"

        # Node online count
        NODE_LIST=$(echo "$CM_STATUS" | awk '/^Membership information:/,/^$/' | grep -c '^    ')
        [[ "${NODE_LIST:-0}" -ge 2 ]] && print_status OK "Membership shows ${NODE_LIST} node(s)."
    fi

    # Corosync service
    cs=$(systemctl is-active corosync 2>/dev/null || echo inactive)
    if [[ "$cs" == "active" ]]; then
        print_status OK "corosync service — active."
    else
        print_status FAIL "corosync service — NOT active."
        print_status HINT "journalctl -u corosync -n 50 --no-pager"
    fi
else
    print_status INFO "Standalone host (no cluster config). Cluster checks skipped."
fi

# ============================================================================
#  PHASE 4 — Storage
# ============================================================================
print_status SECTION "4. Storage"

if command_exists pvesm; then
    if pvesm status -format yaml >/dev/null 2>&1 || pvesm status >/dev/null 2>&1; then
        STORAGE_LINES=$(pvesm status 2>/dev/null | tail -n +2)
        if [[ -z "$STORAGE_LINES" ]]; then
            print_status WARN "No storage configured."
        else
            while IFS= read -r line; do
                [[ -z "$line" ]] && continue
                sname=$(echo "$line" | awk '{print $1}')
                stype=$(echo "$line" | awk '{print $2}')
                sstatus=$(echo "$line" | awk '{print $3}')
                sused=$(echo "$line" | awk '{print $6}')

                if [[ "$sstatus" != "active" ]]; then
                    print_status FAIL "Storage '${sname}' (${stype}) — status='${sstatus}'."
                    print_status HINT "pvesm status -storage ${sname}"
                    continue
                fi

                if [[ "$sused" =~ ^[0-9]+$ ]]; then
                    if   [[ "$sused" -ge 90 ]]; then
                        print_status FAIL "Storage '${sname}' (${stype}) — ${sused}% full."
                        print_status HINT "Free space or migrate volumes: pvesm list ${sname}"
                    elif [[ "$sused" -ge 80 ]]; then
                        print_status WARN "Storage '${sname}' (${stype}) — ${sused}% full."
                    else
                        print_status OK   "Storage '${sname}' (${stype}) — ${sused}% used (active)."
                    fi
                else
                    print_status OK "Storage '${sname}' (${stype}) — active."
                fi
            done <<< "$STORAGE_LINES"
        fi
    else
        print_status FAIL "pvesm status failed (pmxcfs unreachable?)."
    fi
else
    print_status FAIL "pvesm not available."
fi

# ============================================================================
#  PHASE 5 — Virtual Machines (qemu)
# ============================================================================
print_status SECTION "5. Virtual Machines (QEMU)"

if command_exists qm; then
    VM_LIST=$(qm list 2>/dev/null | tail -n +2)
    if [[ -z "$VM_LIST" ]]; then
        print_status INFO "No VMs defined."
    else
        TOTAL_VM=$(echo "$VM_LIST" | wc -l)
        RUNNING_VM=$(echo "$VM_LIST" | awk '$3=="running"' | wc -l)
        STOPPED_VM=$(echo "$VM_LIST" | awk '$3=="stopped"' | wc -l)
        print_status INFO "VMs: ${TOTAL_VM} total, ${RUNNING_VM} running, ${STOPPED_VM} stopped."

        # VMs with onboot=1 that are stopped
        while read -r vmid _ _ _; do
            [[ -z "$vmid" ]] && continue
            onboot=$(qm config "$vmid" 2>/dev/null | awk -F': ' '/^onboot:/ {print $2}')
            vmstate=$(qm status "$vmid" 2>/dev/null | awk '{print $2}')
            if [[ "$onboot" == "1" && "$vmstate" != "running" ]]; then
                print_status WARN "VM ${vmid} has onboot=1 but is ${vmstate}."
                print_status HINT "qm start ${vmid}   (or check /var/log/pve/tasks/ for failure)"
            fi
        done < <(echo "$VM_LIST" | awk '{print $1, $2, $3, $4}')

        # VMs with errors in recent tasks (last 50)
        FAIL_TASKS=$(pvesh get /nodes/"$(hostname -s)"/tasks --limit 200 --output-format json 2>/dev/null \
                     | grep -o '"status":"[^"]*"' | grep -v '"status":"OK"' | wc -l || echo 0)
        if [[ "${FAIL_TASKS:-0}" -gt 0 ]]; then
            print_status WARN "${FAIL_TASKS} failed task(s) in last 200 — investigate recent operations."
            print_status HINT "pvesh get /nodes/$(hostname -s)/tasks --limit 20 --output-format yaml"
        fi
    fi
else
    print_status FAIL "qm not available."
fi

# ============================================================================
#  PHASE 6 — Containers (LXC)
# ============================================================================
print_status SECTION "6. Containers (LXC)"

if command_exists pct; then
    CT_LIST=$(pct list 2>/dev/null | tail -n +2)
    if [[ -z "$CT_LIST" ]]; then
        print_status INFO "No containers defined."
    else
        TOTAL_CT=$(echo "$CT_LIST" | wc -l)
        RUNNING_CT=$(echo "$CT_LIST" | awk '$2=="running"' | wc -l)
        STOPPED_CT=$(echo "$CT_LIST" | awk '$2=="stopped"' | wc -l)
        print_status INFO "Containers: ${TOTAL_CT} total, ${RUNNING_CT} running, ${STOPPED_CT} stopped."

        while read -r ctid ctstatus _; do
            [[ -z "$ctid" ]] && continue
            onboot=$(pct config "$ctid" 2>/dev/null | awk -F': ' '/^onboot:/ {print $2}')
            if [[ "$onboot" == "1" && "$ctstatus" != "running" ]]; then
                print_status WARN "CT ${ctid} has onboot=1 but is ${ctstatus}."
                print_status HINT "pct start ${ctid}"
            fi
        done < <(echo "$CT_LIST" | awk '{print $1, $2, $3}')
    fi
else
    print_status FAIL "pct not available."
fi

# ============================================================================
#  PHASE 7 — ZFS (optional)
# ============================================================================
print_status SECTION "7. ZFS"

if command_exists zpool; then
    ZPOOLS=$(zpool list -H -o name 2>/dev/null)
    if [[ -z "$ZPOOLS" ]]; then
        print_status INFO "ZFS tools present but no pools imported."
    else
        for pool in $ZPOOLS; do
            zhealth=$(zpool list -H -o health "$pool" 2>/dev/null)
            zcap=$(zpool list -H -o capacity "$pool" 2>/dev/null | tr -d '%')
            case "$zhealth" in
                ONLINE)
                    if   [[ "$zcap" -ge 90 ]]; then
                        print_status FAIL "ZFS pool '${pool}' — ${zcap}% full (critical)."
                        print_status HINT "zfs list -o name,used,avail -r ${pool}"
                    elif [[ "$zcap" -ge 80 ]]; then
                        print_status WARN "ZFS pool '${pool}' — ${zcap}% full."
                    else
                        print_status OK   "ZFS pool '${pool}' — ONLINE (${zcap}% used)."
                    fi
                    ;;
                DEGRADED) print_status FAIL "ZFS pool '${pool}' — DEGRADED."
                          print_status HINT "zpool status ${pool}"
                          ;;
                FAULTED|UNAVAIL) print_status FAIL "ZFS pool '${pool}' — ${zhealth}."
                          print_status HINT "zpool status ${pool}"
                          ;;
                *)        print_status WARN "ZFS pool '${pool}' — health='${zhealth}'." ;;
            esac
        done

        # ARC size vs memory
        if [[ -r /proc/spl/kstat/zfs/arcstats ]]; then
            ARC_MB=$(( $(awk '/^size / {print $3}' /proc/spl/kstat/zfs/arcstats 2>/dev/null) / 1024 / 1024 ))
            if [[ "${ARC_MB:-0}" -gt $((MEM_TOTAL_MB / 2)) ]]; then
                print_status INFO "ZFS ARC: ${ARC_MB} MB — >50% of RAM (normal but watch container headroom)."
            else
                print_status INFO "ZFS ARC: ${ARC_MB} MB."
            fi
        fi
    fi
else
    print_status INFO "ZFS tools not installed. Skipped."
fi

# ============================================================================
#  PHASE 8 — Ceph (optional)
# ============================================================================
print_status SECTION "8. Ceph"

if command_exists ceph; then
    if [[ -d /etc/ceph ]] || ls /etc/pve/ceph.conf >/dev/null 2>&1; then
        CEPH_STATUS=$(timeout 8 ceph -s 2>/dev/null || true)
        if [[ -z "$CEPH_STATUS" ]]; then
            print_status FAIL "ceph -s returned nothing (cluster unreachable)."
            print_status HINT "systemctl status ceph-* ; journalctl -u ceph-mon@* -n 50"
        else
            ceph_health=$(echo "$CEPH_STATUS" | awk '/health:/ {print $2}' | tr -d ':')
            case "$ceph_health" in
                HEALTH_OK) print_status OK "Ceph health: HEALTH_OK." ;;
                HEALTH_WARN) print_status WARN "Ceph health: HEALTH_WARN."
                             print_status HINT "ceph health detail"
                             ;;
                HEALTH_ERR) print_status FAIL "Ceph health: HEALTH_ERR."
                             print_status HINT "ceph health detail"
                             ;;
                *)           print_status WARN "Ceph health: '${ceph_health:-unknown}'." ;;
            esac

            osds_up=$(echo "$CEPH_STATUS" | grep -o "[0-9]* up" | head -1 | awk '{print $1}')
            osds_total=$(echo "$CEPH_STATUS" | grep -o "[0-9]* up, [0-9]* in" | head -1 | grep -o "in" >/dev/null && echo "$CEPH_STATUS" | grep -oE "[0-9]+ up, [0-9]+ in" | awk '{print $3}')
            print_status INFO "Ceph OSDs: ${osds_up:-?} up / ${osds_total:-?} total."

            if echo "$CEPH_STATUS" | grep -qi "near full\|full"; then
                print_status FAIL "Ceph cluster NEAR FULL or FULL."
                print_status HINT "ceph df detail"
            fi
        fi
    else
        print_status INFO "Ceph tools present but no config found."
    fi
else
    print_status INFO "Ceph not installed. Skipped."
fi

# ============================================================================
#  PHASE 9 — Network
# ============================================================================
print_status SECTION "9. Network"

if command_exists ip; then
    # Default route
    if ip route | grep -q '^default'; then
        DEF_VIA=$(ip route | awk '/^default/ {print $3; exit}')
        DEF_DEV=$(ip route | awk '/^default/ {print $5; exit}')
        print_status OK "Default route via ${DEF_VIA} dev ${DEF_DEV}."
    else
        print_status FAIL "No default route."
    fi

    # Bridges (essential for VMs/CTs)
    BRIDGES=$(ip -br link show type bridge 2>/dev/null | awk '{print $1}')
    if [[ -n "$BRIDGES" ]]; then
        for br in $BRIDGES; do
            st=$(ip -br link show "$br" 2>/dev/null | awk '{print $2}' | tr -d ' ')
            if [[ "$st" == "UP" ]]; then
                print_status OK "Bridge '${br}' is UP."
            else
                print_status FAIL "Bridge '${br}' is ${st} (VMs on this bridge lose network)."
            fi
        done
    else
        print_status WARN "No Linux bridges detected — VMs/CTs have no network path."
        print_status HINT "Check /etc/network/interfaces"
    fi

    # vmbr0 specifically (default bridge)
    if ip link show vmbr0 >/dev/null 2>&1; then
        print_status OK "vmbr0 exists (default PVE bridge)."
    else
        print_status WARN "vmbr0 is missing — verify bridge naming convention."
    fi
fi

# DNS resolution test
if getent hosts deb.debian.org >/dev/null 2>&1 || getent hosts proxmox.com >/dev/null 2>&1; then
    print_status OK "DNS resolution works."
else
    print_status FAIL "DNS resolution FAILED — apt/pvesubscription will break."
    print_status HINT "Check /etc/resolv.conf and nameserver reachability."
fi

# /etc/hosts sanity — must resolve own FQDN
OWN_FQDN=$(hostname -f 2>/dev/null || true)
if [[ -n "$OWN_FQDN" ]]; then
    if getent hosts "$OWN_FQDN" >/dev/null 2>&1; then
        print_status OK "FQDN '${OWN_FQDN}' resolves locally."
    else
        print_status FAIL "FQDN '${OWN_FQDN}' does NOT resolve — cluster join will fail."
        print_status HINT "Add to /etc/hosts: <node-ip> <fqdn> <shortname>"
    fi
fi

# ============================================================================
#  PHASE 10 — Firewall
# ============================================================================
print_status SECTION "10. Firewall"

if command_exists pve-firewall; then
    fw_status=$(timeout 5 pve-firewall status 2>/dev/null || echo "unknown")
    if echo "$fw_status" | grep -qi "enabled/running"; then
        print_status OK "Proxmox firewall: enabled + running."
    elif echo "$fw_status" | grep -qi "enabled"; then
        print_status WARN "Proxmox firewall: enabled but not fully running."
    else
        print_status WARN "Proxmox firewall: DISABLED (host is unfiltered)."
        print_status HINT "For internet-exposed hosts: Datacenter → Firewall → Enable"
    fi
else
    print_status INFO "pve-firewall not available."
fi

# iptables rules count
if command_exists iptables; then
    RULE_COUNT=$(iptables -S 2>/dev/null | wc -l)
    print_status INFO "iptables rules loaded: ${RULE_COUNT}"
fi

# ============================================================================
#  PHASE 11 — SSL Certificates
# ============================================================================
print_status SECTION "11. SSL Certificates"

check_cert() {
    local file=$1 label=$2
    if [[ ! -f "$file" ]]; then
        print_status WARN "${label} not found at ${file}."
        return
    fi
    local enddate days
    enddate=$(openssl x509 -in "$file" -noout -enddate 2>/dev/null | cut -d= -f2)
    if [[ -z "$enddate" ]]; then
        print_status FAIL "${label} — unreadable certificate."
        return
    fi
    local end_epoch now_epoch
    end_epoch=$(date -d "$enddate" +%s 2>/dev/null || echo 0)
    now_epoch=$(date +%s)
    days=$(( (end_epoch - now_epoch) / 86400 ))

    if   [[ "$days" -lt 0 ]];  then print_status FAIL "${label} — EXPIRED ${days#-} day(s) ago."
    elif [[ "$days" -lt 14 ]]; then print_status FAIL "${label} — expires in ${days} day(s) (critical)."
    elif [[ "$days" -lt 30 ]]; then print_status WARN "${label} — expires in ${days} day(s)."
    else                            print_status OK   "${label} — valid for ${days} day(s)."
    fi
}

check_cert "/etc/pve/local/pve-ssl.pem"       "Node SSL cert (pve-ssl.pem)"
check_cert "/etc/pve/pve-root-ca.pem"         "PVE Root CA (pve-root-ca.pem)"

# Check if custom cert replaces self-signed
if [[ -f /etc/pve/local/pveproxy-ssl.pem ]]; then
    print_status INFO "Custom pveproxy certificate installed (LE or commercial)."
else
    print_status WARN "pveproxy uses DEFAULT self-signed certificate."
    print_status HINT "Browser will show warning; use pveproxy cert upload or ACME."
fi

# ============================================================================
#  PHASE 12 — Subscription & Repositories
# ============================================================================
print_status SECTION "12. Subscription & Repositories"

# Subscription status
SUB_STATUS="unknown"
if command_exists pvesubscription; then
    sub_out=$(timeout 10 pvesubscription status 2>/dev/null || true)
    if echo "$sub_out" | grep -qi "status: Active"; then
        SUB_STATUS="active"
        print_status OK "Subscription: ACTIVE."
    elif echo "$sub_out" | grep -qi "status: Expired"; then
        SUB_STATUS="expired"
        print_status FAIL "Subscription: EXPIRED (no enterprise repo access)."
    else
        SUB_STATUS="none"
        print_status WARN "No active subscription detected."
    fi
fi

# Enterprise repo warning
ENT_REPO="/etc/apt/sources.list.d/pve-enterprise.list"
if [[ -f "$ENT_REPO" ]] && grep -q '^deb ' "$ENT_REPO" 2>/dev/null; then
    if [[ "$SUB_STATUS" != "active" ]]; then
        print_status FAIL "Enterprise repo ENABLED but subscription not active — apt update will 401."
        print_status HINT "Comment out pve-enterprise.list OR subscribe."
    else
        print_status OK "Enterprise repo enabled with active subscription."
    fi
else
    print_status OK "Enterprise repo not enabled (using community repo)."
fi

# No-subscription repo
NOSUB_REPO="/etc/apt/sources.list.d/pve-no-subscription.list"
if [[ -f "$NOSUB_REPO" ]]; then
    print_status OK "pve-no-subscription repo present (community channel)."
fi

# apt lists freshness
if [[ -d /var/lib/apt/lists ]]; then
    stale=$(find /var/lib/apt/lists -name "*.Packages*" -mtime +7 2>/dev/null | head -1)
    if [[ -n "$stale" ]]; then
        print_status WARN "apt package lists older than 7 days — 'apt update' may be stale."
        print_status HINT "apt update"
    else
        print_status OK "apt package lists are recent."
    fi
fi

# Pending upgrades (informational only)
UPGRADABLE=$(apt list --upgradable 2>/dev/null | grep -c upgradable || echo 0)
print_status INFO "Packages with pending upgrades: ${UPGRADABLE}"

# ============================================================================
#  PHASE 13 — Backups
# ============================================================================
print_status SECTION "13. Backups"

# Backup jobs configured?
HAS_JOBS=0
[[ -s /etc/pve/jobs.cfg ]] && HAS_JOBS=1
[[ -s /etc/pve/vzdump.cron ]] && HAS_JOBS=1
[[ -f /etc/cron.d/vzdump ]] && HAS_JOBS=1

if [[ "$HAS_JOBS" -eq 1 ]]; then
    print_status OK "Backup job(s) configured (/etc/pve/jobs.cfg or vzdump.cron)."
else
    print_status FAIL "NO backup jobs configured — data loss risk on VM/CT failure."
    print_status HINT "Datacenter → Backup → Add (schedule + storage)."
fi

# Recent backup files
RECENT_BACKUPS=$(find /var/lib/vz/dump /mnt/*/dump /mnt/*/backup -maxdepth 2 \
                    -type f \( -name "vzdump-*.zst" -o -name "vzdump-*.gz" -o -name "vzdump-*.vma*" \) \
                    -mtime -2 2>/dev/null | wc -l)

if [[ "$RECENT_BACKUPS" -gt 0 ]]; then
    print_status OK "Found ${RECENT_BACKUPS} backup file(s) created in last 2 days."
else
    print_status WARN "No backup file created in last 2 days (across default storages)."
    print_status HINT "Verify: pvesh get /nodes/$(hostname -s)/tasks --limit 20"
fi

# Last vzdump task
LAST_VZDUMP=$(pvesh get /nodes/"$(hostname -s)"/tasks --limit 50 --typefilter vzdump --output-format json 2>/dev/null \
              | grep -o '"starttime":[0-9]*' | head -1 | cut -d: -f2 || echo "")
if [[ -n "$LAST_VZDUMP" && "$LAST_VZDUMP" =~ ^[0-9]+$ ]]; then
    AGE_DAYS=$(( ( $(date +%s) - LAST_VZDUMP ) / 86400 ))
    if   [[ "$AGE_DAYS" -ge 7 ]]; then print_status FAIL "Last vzdump task ran ${AGE_DAYS} day(s) ago."
    elif [[ "$AGE_DAYS" -ge 3 ]]; then print_status WARN "Last vzdump task ran ${AGE_DAYS} day(s) ago."
    else                                print_status OK   "Last vzdump task ran ${AGE_DAYS} day(s) ago."
    fi
else
    print_status WARN "No vzdump task found in recent task history."
fi

# ============================================================================
#  PHASE 14 — HA Manager (optional)
# ============================================================================
print_status SECTION "14. High Availability"

if command_exists ha-manager; then
    ha_out=$(timeout 5 ha-manager status 2>/dev/null || true)
    if echo "$ha_out" | grep -qi "quorum OK"; then
        print_status OK "HA manager: quorum OK."
    elif echo "$ha_out" | grep -qi "no quorum"; then
        print_status FAIL "HA manager: NO QUORUM — failover disabled."
    else
        print_status INFO "HA manager: ${ha_out:0:80}"
    fi

    # HA resources in error
    ha_errors=$(echo "$ha_out" | grep -ci "error" || true)
    if [[ "${ha_errors:-0}" -gt 0 ]]; then
        print_status WARN "HA reports ${ha_errors} resource(s) in error state."
        print_status HINT "ha-manager status"
    fi
else
    print_status INFO "HA manager not configured."
fi

# ============================================================================
#  PHASE 15 — Time Synchronization
# ============================================================================
print_status SECTION "15. Time Synchronization"

if command_exists timedatectl; then
    sync=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo "unknown")
    if [[ "$sync" == "yes" ]]; then
        print_status OK "System clock is synchronized (NTP)."
    else
        print_status FAIL "System clock NOT synchronized — corosync, SSL, logs will misbehave."
        print_status HINT "systemctl status chrony  OR  systemctl status systemd-timesyncd"
    fi

    tz=$(timedatectl show -p Timezone --value 2>/dev/null || echo "unknown")
    print_status INFO "Timezone: ${tz}"

    if command_exists chronyc; then
        chronyc tracking >/dev/null 2>&1 && print_status OK "chronyd is running." \
                                          || print_status WARN "chronyd NOT running."
    fi
fi

# ============================================================================
#  PHASE 16 — Security
# ============================================================================
print_status SECTION "16. Security"

# SSH root login
if [[ -f /etc/ssh/sshd_config ]]; then
    permit=$(grep -E '^PermitRootLogin' /etc/ssh/sshd_config | awk '{print $2}' | head -1)
    if [[ -z "$permit" ]]; then
        print_status INFO "PermitRootLogin not set — using default 'prohibit-password'."
    elif [[ "$permit" == "yes" ]]; then
        print_status WARN "SSH root login with password enabled (PermitRootLogin=yes)."
        print_status HINT "Set 'PermitRootLogin prohibit-password' and use SSH keys."
    else
        print_status OK "SSH root login restricted (PermitRootLogin=${permit})."
    fi
fi

# fail2ban
if systemctl list-unit-files fail2ban.service >/dev/null 2>&1; then
    f2b=$(systemctl is-active fail2ban 2>/dev/null || echo inactive)
    [[ "$f2b" == "active" ]] && print_status OK "fail2ban active (brute-force protection)." \
                             || print_status WARN "fail2ban installed but NOT active."
else
    print_status WARN "fail2ban not installed — SSH/PVE brute-force is unthrottled."
    print_status HINT "apt install fail2ban (protects /var/log/auth.log)"
fi

# PVE root password age (informational)
if command_exists chage; then
    pw_age=$(chage -l root 2>/dev/null | awk -F: '/Last password change/ {gsub(/^ +/,"",$2); print $2}')
    print_status INFO "Root password last changed: ${pw_age:-unknown}"
fi

# ============================================================================
#  PHASE 17 — Kernel & System Logs
# ============================================================================
print_status SECTION "17. Kernel & System Logs"

# Kernel errors
if command_exists dmesg; then
    kerr=$(dmesg --level=err,crit,alert,emerg 2>/dev/null | tail -20)
    if [[ -z "$kerr" ]]; then
        print_status OK "No kernel err/crit messages in dmesg."
    else
        count=$(echo "$kerr" | wc -l)
        print_status WARN "${count} kernel error-level message(s) in dmesg (last 20 shown below)."
        echo -e "${YELLOW}${kerr}${NC}" | sed 's/^/       /'
    fi

    # OOM killer
    if dmesg 2>/dev/null | grep -qi "killed process"; then
        print_status FAIL "OOM killer has terminated a process (system under memory pressure)."
        print_status HINT "dmesg | grep -i 'killed process' ; check VM memory allocations."
    else
        print_status OK "No OOM-kill events in dmesg."
    fi
fi

# Journal — recent errors
if command_exists journalctl; then
    journal_errs=$(journalctl -p 3 --since "24 hours ago" --no-pager 2>/dev/null | wc -l)
    if   [[ "$journal_errs" -ge 50 ]]; then
        print_status WARN "${journal_errs} error-level journal entries in last 24h."
        print_status HINT "journalctl -p 3 --since '24 hours ago' | tail -50"
    elif [[ "$journal_errs" -ge 10 ]]; then
        print_status INFO "${journal_errs} error-level entries in last 24h."
    else
        print_status OK "Low error volume in journal (last 24h): ${journal_errs}."
    fi
fi

# pveproxy / pvedaemon / pvestatd errors
for svc in pveproxy pvedaemon pvestatd; do
    if systemctl is-active "$svc" >/dev/null 2>&1; then
        err_count=$(journalctl -u "$svc" --since "1 hour ago" -p 3 --no-pager 2>/dev/null | wc -l)
        if [[ "$err_count" -eq 0 ]]; then
            print_status OK "${svc} — no error-level entries in last hour."
        else
            print_status WARN "${svc} — ${err_count} error-level entries in last hour."
            print_status HINT "journalctl -u ${svc} -n 30 --no-pager"
        fi
    fi
done

# ============================================================================
#  PHASE 18 — Summary
# ============================================================================
echo -e "\n${BOLD}${MAGENTA}════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${MAGENTA}                        SUMMARY                                  ${NC}"
echo -e "${BOLD}${MAGENTA}════════════════════════════════════════════════════════════════${NC}"
printf "  ${GREEN}PASS${NC} : %d\n" "$PASS"
printf "  ${RED}FAIL${NC} : %d\n" "$FAIL"
printf "  ${YELLOW}WARN${NC} : %d\n" "$WARN"
echo -e "${BOLD}${MAGENTA}════════════════════════════════════════════════════════════════${NC}"

if   [[ $FAIL -eq 0 && $WARN -eq 0 ]]; then
    echo -e "\n${GREEN}${BOLD}🎉 OVERALL: HEALTHY${NC} — no failures or warnings."
elif [[ $FAIL -eq 0 ]]; then
    echo -e "\n${YELLOW}${BOLD}⚠️  OVERALL: WARNING${NC} — no failures, ${WARN} warning(s)."
else
    echo -e "\n${RED}${BOLD}❌ OVERALL: UNHEALTHY${NC} — ${FAIL} critical failure(s)."
fi

echo -e "\n${CYAN}Visit more at https://github.com/MojSep${NC}\n"

# ============================================================================
#   Visit more at https://github.com/MojSep
# ============================================================================

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
