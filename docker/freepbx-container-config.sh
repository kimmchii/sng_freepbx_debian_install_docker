#!/bin/bash
# Applies the container's settings from docker-compose.yml (.env) to FreePBX, on every
# boot. FreePBX is reloaded only when something changed.
#
# Network. On Docker's bridge network Asterisk only knows its container address (172.x)
# and would put it in SIP and SDP, so phones would send audio nowhere. It must advertise
# the host's address instead, and treat only the container's own subnet as local.
#   PBX_EXTERNAL_IP  address phones and trunks reach the host on (FreePBX "External Address")
#   PBX_LOCAL_NETS   extra local networks, comma-separated CIDRs; the container's own
#                    subnet is always added (FreePBX "Local Networks")
#   RTP_START        first RTP port; must match the range docker-compose.yml publishes
#   RTP_END          last RTP port
#   SIP_PORT         UDP port PJSIP listens on. The compose file publishes the same port
#                    number on the host, because Asterisk puts its own port in SIP headers.
#
# UCP (user portal) websocket server. Its ports are given to browsers, so here too the
# container listens on the port the host publishes.
#   UCP_PORT         websocket port (FreePBX NODEJSBINDPORT, default 8001)
#   UCP_TLS_PORT     websocket port with TLS (NODEJSHTTPSBINDPORT, default 8003)
#
# ARI (Asterisk REST Interface, on Asterisk's HTTP server, port 8088).
#   ARI_ENABLED      yes (default) / no. "yes" also makes the HTTP server listen on all
#                    the container's interfaces, so the published port reaches it.
#   ARI_USERNAME     ARI user to create or update (FreePBX "Asterisk REST Interface Users")
#   ARI_PASSWORD     its password; at least 12 characters, no whitespace
#   ARI_READ_ONLY    no (default) / yes. ARI apps that control calls need "no".
#
# A variable that is unset or empty leaves FreePBX's setting as it is.
set -euo pipefail

fail() {
	echo "freepbx-container-config: $*" >&2
	exit 1
}
valid_ip() {
	[[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]
}
valid_cidr() {
	[[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]]
}
valid_port() {
	[[ "$1" =~ ^[0-9]{1,5}$ ]] && [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]
}
yes_no() {
	case "${1,,}" in
		yes|true|1|on) echo 1 ;;
		no|false|0|off) echo 0 ;;
		*) return 1 ;;
	esac
}

if [ -n "${PBX_EXTERNAL_IP:-}" ] && ! valid_ip "$PBX_EXTERNAL_IP"; then
	fail "PBX_EXTERNAL_IP '$PBX_EXTERNAL_IP' is not an IPv4 address"
fi
if [ -n "${RTP_START:-}${RTP_END:-}" ]; then
	if ! valid_port "${RTP_START:-}" || ! valid_port "${RTP_END:-}" || [ "$RTP_START" -ge "$RTP_END" ]; then
		fail "RTP_START/RTP_END must both be set, 1024-65535, start < end"
	fi
fi
for var in SIP_PORT UCP_PORT UCP_TLS_PORT; do
	if [ -n "${!var:-}" ] && ! valid_port "${!var}"; then
		fail "$var must be a port number, 1024-65535"
	fi
done
ari_enabled=$(yes_no "${ARI_ENABLED:-yes}") || fail "ARI_ENABLED must be yes or no"
ari_read_only=$(yes_no "${ARI_READ_ONLY:-no}") || fail "ARI_READ_ONLY must be yes or no"
if [ -n "${ARI_USERNAME:-}${ARI_PASSWORD:-}" ]; then
	[[ "${ARI_USERNAME:-}" =~ ^[A-Za-z0-9_.-]+$ ]] || fail "ARI_USERNAME must be set and use only letters, digits, '_', '.', '-'"
	# 'ari mkpasswd' takes the password as a CLI argument: no whitespace.
	[[ "${ARI_PASSWORD:-}" =~ ^[^[:space:]]{12,}$ ]] || fail "ARI_PASSWORD must be set: at least 12 characters, no whitespace"
fi

# Local networks: the container's own subnet(s), then PBX_LOCAL_NETS.
local_nets=$(ip -o -4 addr show scope global | awk '{print $4}')
if [ -n "${PBX_LOCAL_NETS:-}" ]; then
	local_nets+=$'\n'$(tr ', ' '\n\n' <<< "$PBX_LOCAL_NETS")
fi
nets_json="["
for cidr in $local_nets; do
	if ! valid_cidr "$cidr"; then
		echo "freepbx-container-config: ignoring local network '$cidr' (expected a.b.c.d/nn)" >&2
		continue
	fi
	# The network address, not the container's own address within it.
	net=$(python3 -c 'import ipaddress,sys; print(ipaddress.ip_network(sys.argv[1], strict=False).network_address)' "$cidr")
	nets_json+="{\"net\":\"$net\",\"mask\":\"${cidr#*/}\"},"
done
nets_json="${nets_json%,}]"

# Prints one line per setting it changed. Values are passed in the environment.
changes=$(PBX_NETS_JSON="$nets_json" ARI_ENABLED_BOOL="$ari_enabled" ARI_READ_ONLY_BOOL="$ari_read_only" \
	php -d error_reporting=E_ERROR -r '
	include "/etc/freepbx.conf";
	function env($name) { $v = getenv($name); return ($v === false || $v === "") ? null : $v; }

	// SIP settings
	$ss = \FreePBX::Sipsettings();
	$sip = ["localnets" => json_decode(env("PBX_NETS_JSON"), true)];
	if (env("PBX_EXTERNAL_IP") !== null) { $sip["externip"] = env("PBX_EXTERNAL_IP"); }
	if (env("RTP_START") !== null) { $sip["rtpstart"] = env("RTP_START"); $sip["rtpend"] = env("RTP_END"); }
	// The PJSIP UDP transport bound on all addresses (FreePBX "SIP Settings", pjsip tab).
	if (env("SIP_PORT") !== null) { $sip["udpport-0.0.0.0"] = env("SIP_PORT"); }
	foreach ($sip as $key => $value) {
		if ($ss->getConfig($key) != $value) {
			$ss->setConfig($key, $value);
			echo "sip $key\n";
		}
	}

	// Advanced Settings: ARI and the HTTP server it runs on
	$cfg = \FreePBX::Config();
	$want = ["ENABLE_ARI" => (bool)env("ARI_ENABLED_BOOL")];
	if ($want["ENABLE_ARI"]) { $want["HTTPENABLED"] = true; $want["HTTPBINDADDRESS"] = "0.0.0.0"; }
	if (env("UCP_PORT") !== null) { $want["NODEJSBINDPORT"] = env("UCP_PORT"); }
	if (env("UCP_TLS_PORT") !== null) { $want["NODEJSHTTPSBINDPORT"] = env("UCP_TLS_PORT"); }
	foreach ($want as $key => $value) {
		if ($cfg->get($key) != $value) {
			$cfg->update($key, $value);
			echo "setting $key\n";
		}
	}

	// ARI user. Passwords are stored crypt()ed, so check by hashing the wanted one.
	$user = env("ARI_USERNAME");
	$pass = env("ARI_PASSWORD");
	if ($user !== null && $pass !== null) {
		$ari = \FreePBX::Arimanager();
		$ro = (int)env("ARI_READ_ONLY_BOOL");
		$id = $ari->getIdUserByUserName($user);
		if (empty($id)) {
			$ari->addUser($user, $pass, "crypt", $ro);
			echo "ari user $user added\n";
		} else {
			$u = $ari->getUser($id);
			$same = $u["password_format"] === "crypt"
				? hash_equals($u["password"], crypt($pass, $u["password"]))
				: hash_equals((string)$u["password"], $pass);
			if (!$same || (int)$u["read_only"] !== $ro) {
				$ari->editUser($id, $user, $ro, $pass, "crypt");
				echo "ari user $user updated\n";
			}
		}
	}
') || fail "could not apply the settings"

if [ -n "$changes" ]; then
	fwconsole reload
	# The UCP server reads its ports only when it starts.
	if grep -q "^setting NODEJS" <<< "$changes"; then
		fwconsole pm2 --restart=ucp
	fi
	echo "freepbx-container-config: changed: $(tr '\n' ',' <<< "$changes" | sed 's/,$//')"
else
	echo "freepbx-container-config: settings already up to date"
fi

# Asterisk changes a transport's port only when it starts, not on a reload: compare
# the port it listens on with the wanted one.
if [ -n "${SIP_PORT:-}" ]; then
	bound=$(asterisk -rx "pjsip show transport 0.0.0.0-udp" | awk '$1 == "bind" {print $3}')
	if [ "$bound" != "0.0.0.0:$SIP_PORT" ]; then
		echo "freepbx-container-config: SIP is on '$bound', restarting Asterisk to use port $SIP_PORT"
		fwconsole restart
	fi
fi
