#!/bin/bash
# Builds an image with FreePBX 17 installed:
#   1. builds freepbx17:base from the Dockerfile (Debian 12 + systemd),
#   2. boots it in a throwaway container, where freepbx-firstboot.service runs the
#      installer (15-30 minutes, needs internet access),
#   3. commits the stopped container as $IMAGE.
# The install runs on Docker's bridge network, so the installer's iptables and
# fail2ban setup cannot touch the host's firewall.
#
# Environment:
#   IMAGE                 resulting image (default freepbx17:latest)
#   FQDN                  hostname used during the install (default pbx.example.local)
#   ASTVERSION            Asterisk major version (installer default: 22)
#   FREEPBX_INSTALL_ARGS  installer flags (default --opensourceonly; "" for the full
#                         commercial install). --skipversion is always added.
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE=${IMAGE:-freepbx17:latest}
BASE_IMAGE=freepbx17:base
FQDN=${FQDN:-pbx.example.local}
BUILDER=freepbx17-build

docker build -t "$BASE_IMAGE" .

if docker container inspect "$BUILDER" >/dev/null 2>&1; then
	echo "Removing old build container"
	docker container rm -f "$BUILDER" >/dev/null
fi

env_args=(-e FREEPBX_POWEROFF_AFTER_INSTALL=1)
[ -n "${ASTVERSION:-}" ] && env_args+=(-e "ASTVERSION=$ASTVERSION")
[ -n "${FREEPBX_INSTALL_ARGS+set}" ] && env_args+=(-e "FREEPBX_INSTALL_ARGS=$FREEPBX_INSTALL_ARGS")

# -t gives systemd a console, so the installer's output shows in `docker logs`.
docker run -d -t --name "$BUILDER" --hostname "$FQDN" \
	--cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
	--tmpfs /run --tmpfs /run/lock \
	--cap-add NET_ADMIN \
	"${env_args[@]}" \
	"$BASE_IMAGE" >/dev/null

echo "Installing FreePBX in container $BUILDER. Following its output; this takes a while."
docker logs -f "$BUILDER" &
logs_pid=$!
docker wait "$BUILDER" >/dev/null
kill "$logs_pid" 2>/dev/null || true
wait "$logs_pid" 2>/dev/null || true

if ! docker cp "$BUILDER:/var/lib/freepbx-installed" - >/dev/null 2>&1; then
	echo
	echo "Install FAILED. The container $BUILDER is kept for inspection:"
	echo "  docker start $BUILDER && docker exec -it $BUILDER bash"
	echo "  logs: /var/log/pbx/freepbx17-install-*.log"
	exit 1
fi

docker commit \
	--change 'ENV FREEPBX_POWEROFF_AFTER_INSTALL=0' \
	--change 'CMD ["/sbin/init"]' \
	"$BUILDER" "$IMAGE" >/dev/null
docker container rm "$BUILDER" >/dev/null
echo
echo "Done: $IMAGE. Start it with: docker compose up -d"
