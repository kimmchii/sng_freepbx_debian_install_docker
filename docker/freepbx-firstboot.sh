#!/bin/bash
# Runs sng_freepbx_debian_install.sh once, from freepbx-firstboot.service.
#
# Environment (passed to the container with -e):
#   FREEPBX_INSTALL_ARGS            extra installer flags; default "--opensourceonly".
#                                   Set it to an empty string for the full commercial install.
#   ASTVERSION                      Asterisk major version, read by the installer (default 22).
#   FREEPBX_POWEROFF_AFTER_INSTALL  1 = stop the container when the install ends, success or
#                                   not, so docker/build.sh can commit it.
set -uo pipefail

MARKER=/var/lib/freepbx-installed
INSTALLER=/usr/local/sbin/sng_freepbx_debian_install.sh

poweroff_if_requested() {
	if [ "${FREEPBX_POWEROFF_AFTER_INSTALL:-0}" = 1 ]; then
		# The container is about to be committed as an image: remove the keys that
		# belong to this one machine. If this fails, no marker is left behind, so
		# docker/build.sh does not commit.
		if [ -f "$MARKER" ] && ! /usr/local/sbin/freepbx-image-clean; then
			echo "freepbx-firstboot: removing per-machine keys failed; not marking as installed"
			rm -f "$MARKER"
		fi
		systemctl --no-block poweroff
	fi
}
trap poweroff_if_requested EXIT

# The installer stops when `hostname -f` is empty.
if [ -z "$(hostname -f 2>/dev/null)" ]; then
	echo "127.0.1.1 $(hostname)" >> /etc/hosts
fi

if [ -z "${FREEPBX_INSTALL_ARGS+set}" ]; then
	FREEPBX_INSTALL_ARGS="--opensourceonly"
fi
read -r -a args <<< "$FREEPBX_INSTALL_ARGS"

echo "freepbx-firstboot: running installer with: --skipversion ${args[*]}"
/bin/bash "$INSTALLER" --skipversion "${args[@]}"
rc=$?
if [ "$rc" -ne 0 ]; then
	echo "freepbx-firstboot: installer failed with exit code $rc; see /var/log/pbx/"
	exit "$rc"
fi

touch "$MARKER"
echo "freepbx-firstboot: FreePBX installed"
