#!/bin/sh
# Repo setup for podman/Containerfile.ibn-dev, run as root before any
# apt-get install (copied from $CONF_DIR, see podman/base.conf; the apt proxy,
# APT_PROXY, is already set up when it runs). Replace it for another base:
# whatever the base image needs so that apt finds every package the
# Containerfile installs (e.g. write the company mirror's deb822 file to
# /etc/apt/sources.list.d/ubuntu.sources, add its signing key), or nothing if
# its repos are already set up.
#
# ubuntu:noble (base.conf's default): main + universe from the Ubuntu mirrors,
# already enabled in the image's /etc/apt/sources.list.d/ubuntu.sources;
# checked here, since most of the toolchain is in universe.
set -eu
grep -qE '^Components:.*\buniverse\b' /etc/apt/sources.list.d/ubuntu.sources \
  || { echo "repos.sh: universe is not enabled in /etc/apt/sources.list.d/ubuntu.sources" >&2; exit 1; }
