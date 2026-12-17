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
	echo "freepbx-container-config: changed: $(tr '\n' ',' <<< "$changes" | sed 's/,$//')"
else
	echo "freepbx-container-config: settings already up to date"
fi
