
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

2) Set `hostname` and `extra_hosts` in `docker-compose.yml` to your PBX's name, then start it:

```bash
docker compose up -d
```

   The GUI is on port 80 of the host. The first start of a new container takes a few
   minutes longer: it gives the container its own keys and passwords (see below).

Notes:
- The container uses host networking, because SIP and RTP audio break behind Docker's
  NAT. The PBX takes ports 80, 443, 5060-5061, UDP 10000-20000 and others on the host,
  and fail2ban changes the host's iptables rules. Use a host dedicated to the PBX.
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
