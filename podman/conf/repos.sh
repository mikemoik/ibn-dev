#!/bin/sh
# Repo setup for podman/Containerfile.ibn-dev, run as root before any
# dnf install (copied from $CONF_DIR, see podman/base.conf). Replace it for
# another base: whatever the
# base image needs so that dnf finds every package the Containerfile installs
# (e.g. copy in .repo files), or nothing if its repos are already set up.
#
# Rocky Linux 10 (base.conf's default): EPEL (opencv, glew, glfw, Qt5),
# standing in for the RHEL10 target's own repos. CRB stays off, like on the
# prod host (pybind11 comes from pip instead). gdal-libs is in AppStream;
# GDAL with GTiff is built by build-dist.sh.
set -eu
dnf -y install epel-release
