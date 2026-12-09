ibn-dev for `rhel10` (RHEL10, branch `os/rhel10`). First release.

The RHEL9 image ported to a RHEL10-compatible base:

- Base `docker.io/rockylinux/rockylinux:10` (`podman/base.conf`). The repo
  setup (`podman/conf/repos.sh`) enables only EPEL; CRB stays off, like on the
  prod RHEL10 host.
- Python is RHEL10's default `python3` (3.12): `python3-pip`, `python3-numpy`
  and `python3-devel` replace the `python3.12-*` packages.
  `/usr/bin/python3` replaces `/usr/bin/python3.12` (pip/uv step,
  devcontainer).
- pybind11 is only in CRB on RHEL10, so it is installed with pip
  (`pybind11[global]`) into the user's `~/.local`. `find_package(pybind11)`
  finds it there.
- Qt5 + Qt5 Charts come from EPEL (RHEL10's AppStream only has Qt6).
  opencv, glew and glfw come from EPEL, gdal-libs from AppStream.
- Image-only smoke test on Rocky 10.3: gcc 14.4.1, cmake 3.31.8,
  Python 3.12.16, pybind11 3.1.0, Qt5 5.15.18, OpenCV 4.10.0,
  gdal-libs 3.10.3.

Not yet ported or tested on RHEL10: `build-dist.sh` (the offline dist build),
`test/` (still UBI9), prodsim, and the README and devcontainer README wording
(they still say RHEL9).
