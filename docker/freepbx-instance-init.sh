#!/bin/bash
# Gives each container its own keys and secrets. freepbx17:latest is a snapshot of a
# single install, so without this every container made from it would share the
# install's keys and passwords with each other and with anyone who has the image.
#
#   freepbx-instance-init host-keys  SSH host keys and Apache's snakeoil certificate,
#                                    generated when missing. Runs on every boot, before
#                                    ssh and apache2 (freepbx-host-keys.service).
#   freepbx-instance-init secrets    New random database, AMI, ARI and PHP console
#                                    passwords, and FreePBX's CA, default certificate
#                                    and API OAuth key when missing. Runs once per
#                                    container (freepbx-instance-init.service), before
#                                    freepbx.service.
#
# The secrets step runs again when the container is recreated: /etc/freepbx.conf lives
# in the container, while the database it must match lives in a volume.
set -euo pipefail

KEYS_DIR=/etc/asterisk/keys
MARKER=/var/lib/freepbx-instance-initialized

random_secret() {
	openssl rand -hex 16
}

sql() {
	mysql -N asterisk -e "$1"
}

host_keys() {
	if command -v ssh-keygen >/dev/null; then
		ssh-keygen -A
	fi
	if command -v make-ssl-cert >/dev/null && [ ! -f /etc/ssl/private/ssl-cert-snakeoil.key ]; then
		make-ssl-cert generate-default-snakeoil --force-overwrite
	fi
}

rotate_db_password() {
	local pass
	pass=$(random_secret)
	mysql -e "ALTER USER 'freepbxuser'@'localhost' IDENTIFIED BY '$pass'"
	sed -i "s|^\(\$amp_conf\[\"AMPDBPASS\"\] = \"\).*\(\";\)\$|\1${pass}\2|" /etc/freepbx.conf
	if ! grep -qF "$pass" /etc/freepbx.conf; then
		echo "freepbx-instance-init: could not update AMPDBPASS in /etc/freepbx.conf" >&2
		return 1
	fi
}

rotate_settings() {
	local keyword
	for keyword in AMPMGRPASS FPBX_ARI_PASSWORD PHP_CONSOLE_PASSWORD; do
		fwconsole setting "$keyword" "$(random_secret)" >/dev/null
	done
}

# AMI users that modules add to the manager table: UCP's, and those left by removed
# commercial modules. UCP also reads its secret from the UCPMGRPASS setting.
rotate_manager_users() {
	local name secret ucp_user
	ucp_user=$(sql "SELECT value FROM freepbx_settings WHERE keyword='UCPMGRUSER'")
	for name in $(sql "SELECT name FROM manager"); do
		if [[ ! "$name" =~ ^[A-Za-z0-9_.-]+$ ]]; then
			echo "freepbx-instance-init: skipping AMI user with unexpected name '$name'" >&2
			continue
		fi
		secret=$(random_secret)
		sql "UPDATE manager SET secret='$secret' WHERE name='$name'"
		if [ "$name" = "$ucp_user" ]; then
			fwconsole setting UCPMGRPASS "$secret" >/dev/null
		fi
	done
}

# certman creates a new CA and default certificate when it manages none; the api module
# creates a new OAuth key pair when the files are missing. Both live in the
# /etc/asterisk volume, so they are kept when the container is recreated.
regenerate_freepbx_keys() {
	if [ ! -f "$KEYS_DIR/ca.key" ]; then
		sql "DELETE FROM certman_mapping; DELETE FROM certman_certs; DELETE FROM certman_cas"
		rm -f "$KEYS_DIR"/ca.* "$KEYS_DIR"/default.* "$KEYS_DIR"/integration/*
		fwconsole ma install certman
	fi
	if [ ! -f "$KEYS_DIR/api_oauth.key" ]; then
		fwconsole ma install api
	fi
}

secrets() {
	# Runs before freepbx.service, so Asterisk is not running yet.
	# The database password goes first: in a recreated container /etc/freepbx.conf is the
	# image's copy and does not match the database, so fwconsole cannot work until it does.
	rotate_db_password
	rotate_settings
	rotate_manager_users
	regenerate_freepbx_keys
	# 'fwconsole reload' rewrites the generated config (manager_additional.conf,
	# res_odbc_additional.conf, ...) with the new secrets, and needs a running Asterisk.
	# Start FreePBX just for that, then stop it: freepbx.service starts it for real.
	fwconsole start
	fwconsole reload
	fwconsole stop
	touch "$MARKER"
	echo "freepbx-instance-init: keys and secrets are now unique to this container"
}

case "${1:-}" in
	host-keys) host_keys ;;
	secrets) secrets ;;
	*) echo "usage: $0 host-keys|secrets" >&2; exit 2 ;;
esac
