
```
 ______             _____  ______   __
|  ____|           |  __ \|  _ \ \ / /
| |__ _ __ ___  ___| |__) | |_) \ V /
|  __| '__/ _ \/ _ \  ___/|  _ < > <
| |  | | |  __/  __/ |    | |_) / . \
|_|  |_|  \___|\___|_|    |____/_/ \_\
Your Open Source Asterisk PBX GUI Solution
```

### What?

[FreePBX](http://www.freepbx.org/ "FreePBX Home Page") is an open source GUI (graphical user interface) that controls and manages [Asterisk©](http://www.asterisk.org/ "Asterisk Home Page") (PBX). FreePBX is licensed under GPL.

This is a FreePBX 17 installation script.

This script is to install FreePBX  on the top of vanilla Debian 12.x OS.

[FreePBX](http://www.freepbx.org/ "FreePBX Home Page") is a completely modular GUI for Asterisk written in PHP and Javascript. Meaning you can easily write any module you can think of and distribute it free of cost to your clients so that they can take advantage of beneficial features in [Asterisk](http://www.asterisk.org/ "Asterisk Home Page")

### Setting up a FreePBX system

[See our WIKI](https://sangomakb.atlassian.net/wiki/spaces/FP/pages/9732130/Install+FreePBX)

### License

[This modules code is licensed as GPLv3+](https://www.gnu.org/licenses/gpl-3.0.txt)

### Contributing

To contribute code or modules back into the [FreePBX](http://www.freepbx.org/ "FreePBX Home Page") ecosystem you must fully read our Code License Agreement. We are not able to look at or accept patches or code of any kind until this document is filled out. To view and sign the contributor license agreement you can visit <https://oss-cla.sangoma.com/freepbx/sng_freepbx_debian_install>. Signing this contributor license agreement once allows you to contribute to all open source projects from Sangoma, including FreePBX. Please take a look at [https://sangomakb.atlassian.net/wiki/spaces/FP/pages/10682663/Code+License+Agreement](https://sangomakb.atlassian.net/wiki/spaces/FP/pages/10682663/Code+License+Agreement) for more information

### Issues

Please file bug reports at <https://github.com/FreePBX/issue-tracker/issues>

### How to execute the script

Steps -

1) ssh to the Debian system as 'root'

2) Download the file using `wget`:

```bash
wget https://github.com/FreePBX/sng_freepbx_debian_install/raw/master/sng_freepbx_debian_install.sh -O /tmp/sng_freepbx_debian_install.sh
```

3) Execute the script:

```bash
bash /tmp/sng_freepbx_debian_install.sh
```

The script will install the necessary dependencies for FreePBX, followed by the FreePBX software itself.

The installation duration may vary depending on your internet bandwidth and system capacity.

You can find detailed installation logs at `/var/log/pbx/freepbx17-install.log`.

### Running FreePBX in Docker

This fork can build a Docker image with FreePBX 17 already installed. The container
runs systemd as PID 1, as the installer expects a full Debian 12 system.

Requirements: an amd64 Linux host with Docker and cgroup v2, internet access during
the build, and about 15-30 minutes for the install.

1) Build the image. This boots a temporary container, runs the installer in it, and
   commits the result as `freepbx17:latest`:

```bash
./docker/build.sh
```

   Options, as environment variables:
   - `FREEPBX_INSTALL_ARGS`: installer flags. Default `--opensourceonly` (no commercial
     modules, no ionCube, no firewall module). Set it to `""` for the full install. Use
     `--opensourceonly` for any image you publish.
   - `ASTVERSION`: Asterisk major version (default `22`).
   - `FQDN`: hostname used during the install (default `pbx.example.local`).
   - `IMAGE`: name of the resulting image (default `freepbx17:latest`).

   If the install fails, the container `freepbx17-build` is kept so you can read
   `/var/log/pbx/freepbx17-install-*.log` in it.

2) Create `.env` from `.env.example` and set `PBX_EXTERNAL_IP` to the host's IP as
   phones reach it (its LAN IP, or its public IP for phones on the internet). Then start it:

```bash
cp .env.example .env    # then edit .env
docker compose up -d
```

   The GUI is on port 80 of the host. The first start of a new container takes a few
   minutes longer: it gives the container its own keys and passwords (see below).
   Create the admin account right away: until then, anyone who reaches port 80 can.

Notes:
- Networking: the container is on Docker's bridge network and publishes ports 80, 443,
  5060/udp (SIP), 8001 and 8003 (UCP), 8088 (ARI, on 127.0.0.1 only) and the RTP range
  (default UDP 10000-10199, about 100 simultaneous calls). Each host port is set in
  `.env` (`HTTP_PORT`, `HTTPS_PORT`, `SIP_PORT`, `UCP_PORT`, `UCP_TLS_PORT`, `ARI_PORT`).
  SIP and UCP then also listen on that port inside the container, because Asterisk puts
  its port in SIP messages and UCP gives its port to browsers: point phones and trunks
  at `SIP_PORT`. A new `SIP_PORT` restarts Asterisk on the next boot. Asterisk is behind Docker's NAT, so on every boot the
  container sets FreePBX's External Address to `PBX_EXTERNAL_IP`, its Local Networks to
  the container's subnet (plus `PBX_LOCAL_NETS`) and its RTP range to `RTP_START`-
  `RTP_END`. Change these in `.env`, not in the GUI: the GUI values are replaced on boot
  (the same goes for the ARI settings below).
  A larger RTP range is possible, but Docker sets up each published port separately.
- ARI (Asterisk REST Interface) is on by default and published on the host's
  127.0.0.1:8088, so only programs on the host can reach it. Set `ARI_USERNAME` and
  `ARI_PASSWORD` in `.env` and the container creates that user (and updates its password
  when you change it), then for example:
  `curl -u user:password http://localhost:8088/ari/asterisk/info`.
  To reach ARI from another machine set `ARI_PUBLISH_ADDR` to the host's LAN IP and
  firewall the port; ARI controls calls, so never expose it to the internet.
- More than one PBX on a host: give each one its own folder with a copy of
  `docker-compose.yml` and its own `.env` (the folder name keeps their volumes
  apart), or use one folder and an env file and project name per PBX:
  `docker compose -p pbx2 --env-file pbx2.env up -d`. Each needs its own
  `PBX_CONTAINER_NAME`, every port above and an RTP range that does not overlap.
- AMI (5038) listens on the container's localhost and is not published.
- Resources: the container is limited to 2 CPU cores and 4 GB of RAM with no swap
  (`PBX_CPUS`, `PBX_MEMORY` in `.env`). The limit covers everything in it: Asterisk,
  MariaDB, Apache and the rest. An idle system uses about 0.8 GB. If the container
  reaches the memory limit, the kernel kills a process in it, usually the largest one.
- systemd needs `cgroup: host` and a writable `/sys/fs/cgroup`. This gives the container
  write access to the host's cgroup tree.
- Configuration, recordings, voicemail, the database and the web root are kept in named
  volumes. Packages (Asterisk, PHP, ...) live in the image: an `apt upgrade` inside the
  container is lost when the container is recreated, so rebuild the image instead.
  Existing volumes are not updated by a rebuilt image.
- DAHDI (`--dahdi`) is not supported, because it needs kernel modules.
- Keys and passwords: the image is a snapshot of one install, so the build deletes the
  keys made for it (SSH host keys, Apache's certificate, FreePBX's CA, default
  certificate and API key), and every new container makes its own and sets new random
  database, AMI, ARI and PHP console passwords. FreePBX's keys are kept in the
  `/etc/asterisk` volume; the passwords are set again when the container is recreated.
  Volumes created from an image built before this change still hold that image's keys:
  recreate them, or regenerate the certificates in the GUI (Certificate Management).
