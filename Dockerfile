# Base image: Debian 12 booting systemd as PID 1. FreePBX is not installed at build
# time (no systemd runs during `docker build`); freepbx-firstboot.service installs it
# on the first boot. Use docker/build.sh to produce an image with FreePBX installed.
FROM debian:12

ENV container=docker

# The installer runs on a live system, so remove the Docker image's policy-rc.d
# (lets packages start their services) and dpkg's unsafe-io setting, as on a VM.
# Then mask units that have nothing to do in a container.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        systemd systemd-sysv dbus wget ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && rm -f /usr/sbin/policy-rc.d /etc/dpkg/dpkg.cfg.d/docker-apt-speedup \
 && systemctl mask getty.target console-getty.service systemd-udevd.service \
        systemd-udevd-control.socket systemd-udevd-kernel.socket \
        systemd-remount-fs.service systemd-firstboot.service \
        sys-kernel-debug.mount sys-kernel-tracing.mount sys-kernel-config.mount

COPY sng_freepbx_debian_install.sh /usr/local/sbin/sng_freepbx_debian_install.sh
COPY docker/freepbx-firstboot.sh /usr/local/sbin/freepbx-firstboot
COPY docker/freepbx-image-clean.sh /usr/local/sbin/freepbx-image-clean
COPY docker/freepbx-instance-init.sh /usr/local/sbin/freepbx-instance-init
COPY docker/freepbx-container-config.sh /usr/local/sbin/freepbx-container-config
COPY docker/freepbx-firstboot.service docker/freepbx-host-keys.service \
     docker/freepbx-instance-init.service docker/freepbx-container-config.service \
     /etc/systemd/system/
# Overrides for sandboxing options that fail in a container; they take effect when
# the installer installs these packages.
COPY docker/systemd/ /etc/systemd/system/
RUN chmod 755 /usr/local/sbin/sng_freepbx_debian_install.sh /usr/local/sbin/freepbx-firstboot \
        /usr/local/sbin/freepbx-image-clean /usr/local/sbin/freepbx-instance-init \
        /usr/local/sbin/freepbx-container-config \
 && systemctl enable freepbx-firstboot.service freepbx-host-keys.service freepbx-instance-init.service \
        freepbx-container-config.service

STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
