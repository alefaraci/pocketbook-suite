#!/bin/sh
# PocKoBook Magic Lens ("Replay" until 2026-12-14): copies the server's code
# (server/magic_lens/), the instructions for the AI (pockobook.koplugin/prompts/replay*.md)
# and the systemd unit into an LXC container ($CT), then restarts the service if it is enabled. Run from a
# computer with ssh access to the host: HOST=... CT=... sh server/deploy/deploy-magic-lens.sh
# In the CT: /opt/magic-lens/magic_lens/, /opt/magic-lens/prompts/,
# /etc/systemd/system/magic-lens.service, all root-owned and readable. Settings and token in
# /etc/magic-lens/ are never touched.
set -eu

# The Proxmox host (an ssh name) and the number of the LXC container the server runs in
HOST=${HOST:?set HOST to the Proxmox host, e.g. HOST=pve CT=105 sh server/deploy/deploy-magic-lens.sh}
CT=${CT:?set CT to the container number}
cd "$(dirname "$0")/../.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM
mkdir "$work/pacco" "$work/pacco/magic_lens" "$work/pacco/prompts"
cp -X server/magic_lens/*.py "$work/pacco/magic_lens/"
cp -X pockobook.koplugin/prompts/replay.md pockobook.koplugin/prompts/replay-update.md \
    "$work/pacco/prompts/"
cp -X server/deploy/magic-lens.service "$work/pacco/"
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -C "$work/pacco" -czf "$work/magic-lens.tgz" \
    magic_lens prompts magic-lens.service

scp -q -o BatchMode=yes "$work/magic-lens.tgz" "$HOST:/tmp/magic-lens-deploy.tgz"
ssh -o BatchMode=yes "$HOST" sh -s <<EOF
set -eu
pct push $CT /tmp/magic-lens-deploy.tgz /tmp/magic-lens-deploy.tgz
rm -f /tmp/magic-lens-deploy.tgz
pct exec $CT -- sh -euc '
    rm -rf /opt/magic-lens/incoming
    mkdir -p /opt/magic-lens/incoming
    tar -C /opt/magic-lens/incoming -xzf /tmp/magic-lens-deploy.tgz
    rm -f /tmp/magic-lens-deploy.tgz
    chown -R root:root /opt/magic-lens/incoming
    chmod -R u=rwX,go=rX /opt/magic-lens/incoming
    install -m 0644 /opt/magic-lens/incoming/magic-lens.service /etc/systemd/system/magic-lens.service
    for d in magic_lens prompts; do
        rm -rf /opt/magic-lens/old-\$d
        if [ -e /opt/magic-lens/\$d ]; then mv /opt/magic-lens/\$d /opt/magic-lens/old-\$d; fi
        mv /opt/magic-lens/incoming/\$d /opt/magic-lens/\$d
        rm -rf /opt/magic-lens/old-\$d
    done
    rm -rf /opt/magic-lens/incoming
    systemctl daemon-reload
    if systemctl is-enabled --quiet magic-lens; then
        systemctl restart magic-lens
        echo "deploy: copied and restarted"
    else
        echo "deploy: copied (service not enabled yet)"
    fi
'
EOF
