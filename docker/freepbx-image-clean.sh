#!/bin/bash
# Run in the build container after a successful install, just before docker/build.sh
# commits it. Deletes the keys the install generated for this one machine, so they
# do not end up in the image; freepbx-instance-init gives each container new ones.
# (Passwords are not deleted here: freepbx-instance-init replaces them in every container.)
set -euo pipefail

KEYS_DIR=/etc/asterisk/keys

# SSH host keys and Apache's snakeoil certificate.
rm -f /etc/ssh/ssh_host_* /etc/ssl/private/ssl-cert-snakeoil.key /etc/ssl/certs/ssl-cert-snakeoil.pem

# FreePBX's CA, default certificate and API OAuth key, and certman's records of them.
mysql asterisk -e "DELETE FROM certman_mapping; DELETE FROM certman_certs; DELETE FROM certman_cas"
rm -f "$KEYS_DIR"/ca.* "$KEYS_DIR"/default.* "$KEYS_DIR"/integration/* "$KEYS_DIR"/api_oauth*.key

# An empty machine-id makes systemd create a new one in each container.
: > /etc/machine-id

echo "freepbx-image-clean: removed per-machine keys before commit"
