#!/usr/bin/env bash
set -euo pipefail

# ddesktop memory & runtime measurement script
# Usage: tools/measure.sh <PID> [LABEL]

if [ $# -lt 1 ]; then
    echo "Usage: $0 <PID> [LABEL]" >&2
    exit 1
fi

PID="$1"
LABEL="${2:-process-$PID}"

if [ ! -d "/proc/$PID" ]; then
    echo "Error: PID $PID not found" >&2
    exit 1
fi

read_status_kb() {
    awk -v key="$1:" '$1 == key { print $2; found=1; exit } END { if (!found) print 0 }' "/proc/$PID/status"
}

read_smaps_kb() {
    awk -v key="$1:" '$1 == key { print $2; found=1; exit } END { if (!found) print 0 }' "/proc/$PID/smaps_rollup"
}

kb_to_mib() {
    awk -v kb="$1" 'BEGIN { printf "%.2f", kb / 1024.0 }'
}

VM_RSS=$(read_status_kb VmRSS)
RSS_ANON=$(read_status_kb RssAnon)
RSS_FILE=$(read_status_kb RssFile)
RSS_SHMEM=$(read_status_kb RssShmem)
THREADS=$(read_status_kb Threads)

PSS=$(read_smaps_kb Pss)
PRIV_DIRTY=$(read_smaps_kb Private_Dirty)
PRIV_CLEAN=$(read_smaps_kb Private_Clean)
SHARED_DIRTY=$(read_smaps_kb Shared_Dirty)
SHARED_CLEAN=$(read_smaps_kb Shared_Clean)

EXE=$(readlink -f "/proc/$PID/exe" 2>/dev/null || echo "unknown")
LDD_COUNT=0
if [ -x "$EXE" ]; then
    LDD_COUNT=$(ldd "$EXE" 2>/dev/null | wc -l || echo 0)
fi

DRM_LINES=$(grep -h '^drm-memory-\|^drm-resident-\|^drm-total-' /proc/$PID/fdinfo/* 2>/dev/null | sort -u | tr '\n' '; ' || true)

echo "### Measurement: $LABEL (PID $PID)"
echo ""
echo "- **Binary**: \`$EXE\` (\`ldd\` libs: $LDD_COUNT, threads: $THREADS)"
echo "- **RSS (VmRSS)**: $(kb_to_mib "$VM_RSS") MiB ($VM_RSS KiB)"
echo "  - RssAnon: $(kb_to_mib "$RSS_ANON") MiB ($RSS_ANON KiB)"
echo "  - RssFile: $(kb_to_mib "$RSS_FILE") MiB ($RSS_FILE KiB)"
echo "  - RssShmem (client wl_shm / shared): $(kb_to_mib "$RSS_SHMEM") MiB ($RSS_SHMEM KiB)"
echo "- **PSS**: $(kb_to_mib "$PSS") MiB ($PSS KiB)"
echo "- **Private Dirty**: $(kb_to_mib "$PRIV_DIRTY") MiB ($PRIV_DIRTY KiB)"
echo "- **Private Clean**: $(kb_to_mib "$PRIV_CLEAN") MiB ($PRIV_CLEAN KiB)"
echo "- **Shared Clean / Dirty**: $(kb_to_mib "$SHARED_CLEAN") / $(kb_to_mib "$SHARED_DIRTY") MiB"
if [ -n "$DRM_LINES" ]; then
    echo "- **DRM fdinfo**: \`$DRM_LINES\`"
else
    echo "- **DRM fdinfo**: none"
fi
echo ""
if command -v pmap >/dev/null 2>&1; then
    echo "Top 10 mappings by RSS (\`pmap -x\`):"
    echo '```'
    pmap -x "$PID" 2>/dev/null | awk 'NR>2 && $1 != "total" && NF>=6 { print }' | sort -k3 -nr | head -10
    echo '```'
    echo ""
fi
