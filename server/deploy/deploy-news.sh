#!/bin/sh
# PocKoBook News: copies the server's code (server/news/*.py), the typeface of the tables
# (server/news/fonts/), the instructions for the AI (server/news/prompts/), requirements.txt
# and the systemd unit into an LXC container ($CT), makes the Python environment if it is not there, installs
# the libraries when requirements.txt has changed, then restarts the service if it is enabled.
# Run with ssh access to the Proxmox host: HOST=... CT=... sh server/deploy/deploy-news.sh
# In the CT: /opt/news/news/, /opt/news/prompts/, /opt/news/requirements.txt, /opt/news/venv/,
# /etc/systemd/system/news.service, all root-owned and readable. Settings and token in
# /etc/news/ and the data in /var/lib/news/ are never touched.
set -eu

# The Proxmox host (an ssh name) and the number of the LXC container the server runs in
HOST=${HOST:?set HOST to the Proxmox host, e.g. HOST=pve CT=109 sh server/deploy/deploy-news.sh}
CT=${CT:?set CT to the container number}
cd "$(dirname "$0")/../.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM
mkdir "$work/pacco" "$work/pacco/news" "$work/pacco/news/fonts" "$work/pacco/prompts"
cp -X server/news/*.py "$work/pacco/news/"
cp -X server/news/fonts/GentiumBookPlus-Regular.ttf server/news/fonts/GentiumBookPlus-Bold.ttf \
    server/news/fonts/OFL.txt "$work/pacco/news/fonts/"
cp -X server/news/prompts/*.md "$work/pacco/prompts/"
cp -X server/news/requirements.txt server/deploy/news.service "$work/pacco/"
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -C "$work/pacco" -czf "$work/news.tgz" \
    news prompts requirements.txt news.service

scp -q -o BatchMode=yes "$work/news.tgz" "$HOST:/tmp/news-deploy.tgz"
ssh -o BatchMode=yes "$HOST" sh -s <<EOF
set -eu
pct push $CT /tmp/news-deploy.tgz /tmp/news-deploy.tgz
rm -f /tmp/news-deploy.tgz
pct exec $CT -- sh -euc '
    rm -rf /opt/news/incoming
    mkdir -p /opt/news/incoming
    tar -C /opt/news/incoming -xzf /tmp/news-deploy.tgz
    rm -f /tmp/news-deploy.tgz
    chown -R root:root /opt/news/incoming
    chmod -R u=rwX,go=rX /opt/news/incoming
    # The libraries first: if they cannot be installed, the code that runs stays the old one
    if [ ! -x /opt/news/venv/bin/python ]; then
        rm -rf /opt/news/venv
        python3 -m venv /opt/news/venv
        rm -f /opt/news/requirements.txt
    fi
    if ! cmp -s /opt/news/incoming/requirements.txt /opt/news/requirements.txt; then
        /opt/news/venv/bin/python -m pip install --no-input --quiet \
            --disable-pip-version-check -r /opt/news/incoming/requirements.txt
        install -m 0644 /opt/news/incoming/requirements.txt /opt/news/requirements.txt
        echo "deploy: libraries installed"
    fi
    install -m 0644 /opt/news/incoming/news.service /etc/systemd/system/news.service
    for d in news prompts; do
        rm -rf /opt/news/old-\$d
        if [ -e /opt/news/\$d ]; then mv /opt/news/\$d /opt/news/old-\$d; fi
        mv /opt/news/incoming/\$d /opt/news/\$d
        rm -rf /opt/news/old-\$d
    done
    rm -rf /opt/news/incoming
    systemctl daemon-reload
    if systemctl is-enabled --quiet news; then
        systemctl restart news
        echo "deploy: copied and restarted"
    else
        echo "deploy: copied (service not enabled yet)"
    fi
'
EOF
