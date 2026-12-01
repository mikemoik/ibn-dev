# ibn-dev

The Ubuntu 24.04 (noble) build environment for C/C++ and Python projects, as
a podman image: the Ubuntu toolchain and libraries (apt, main + universe, GDAL
included), plus the C/C++ libraries apt does not have (CMake 4, onnxruntime,
ACE+TAO, OpenDDS), built
**offline from source** out of the upstream release tarballs in `dist/`. Your
projects are built in the container, installed to the mounted
`~/workspace/opt`, and run on the host against those libraries.

The terminal IDE kide is a separate repo (`kreatos/kide`); its image can be
built on top of this one (see [kide on top](#kide-on-top)).

| Path | Content |
|---|---|
| `podman/Containerfile.ibn-dev` | the image |
| `podman/base.conf`, `podman/conf/` | base image, repo setup, user, pip/uv config ([Another base image](#another-base-image)) |
| `build-dist.sh` | builds the C/C++ libraries from `dist/` (run in the container) |
| `dist/`, `manifest/dist.tsv` | upstream release tarballs kept as shipped, pinned + sha256-checked |
| `dist-env/` | `ibn-dist-env.sh`/`.fish`, installed by `build-dist.sh` |
| `container-shell/` | the shells' hooks: loader, `10-ibn-dev.sh`/`.fish` ([Shell hooks](#shell-hooks-workspacecontainer)) |
| `3party/` | superbuild installing the 3rd-party packages a prod repo ships ([3party/](#3rd-party-packages-your-repos-ship-3party)) |
| `cmake-samples/` | sample library `proj` (GNUInstallDirs, package config, `proj::foo`) and a `consumer` of the installed package |
| `sample-proj/` | sample project split into libraries `libA`, `libB` (uses A), `libC` (uses B): one export set, package `proj` with components, `FILE_SET HEADERS`, `$ORIGIN` RPATH; `consumer/` app using the installed package |
| `devcontainer/` | `ibn-devcontainer`: the image as a VS Code dev container |
| `test/` | `run.sh` (offline UBI9 build), `prodsim/` (the workflow end to end), `cuda/` (GPU check, [System check](#system-check)) |
| `scripts/dist-update.sh` | the only step that downloads: refreshes `dist/` and `VERSIONS` |
| `VERSIONS` | every component with upstream URL and version |
| `.github/workflows/release.yml`, `release-notes/` | release of an OS branch on tag `<os>-v<version>` ([Releases](#releases-per-os-branch-on-request)) |

## The image

Built on top of a base image (`BASE` in `podman/base.conf`, default
`docker.io/library/ubuntu:noble`):

- the Ubuntu packages (apt, main + universe, `--no-install-recommends`):
  gcc/g++ 13, make, cmake 3.28, pkgconf, clangd/clang-format/clang-tidy/lldb
  18, gdb, git, perl, Python 3.12 (noble's system python) with pip, venv,
  numpy and pybind11, opencv 4.6, glew, glfw, GDAL 3.8 with GTiff
  (`libgdal-dev`, `gdal-bin`) + PROJ 9.4 (`libproj-dev`, `proj-bin`) + GEOS
  3.12 (`libgeos-dev`), Qt5 (`qtbase5-dev`) + Qt5 Charts (`libqt5charts5-dev`),
  libtiff (`libtiff-dev`). Not installed on purpose: Eigen, SQLiteCpp, gcem
  (prod repos ship their own, [3party/](#3rd-party-packages-your-repos-ship-3party);
  an apt copy could shadow them)
- the proxy (`PROXY` in `podman/base.conf`), if set, for apt in
  `/etc/apt/apt.conf.d/90ibn-dev-proxy` and for pip as `proxy =` in
  `/etc/pip.conf`
- `build-dist.sh` with `dist/` in `/opt/ibn-dev/dist` (`build-dist.sh` on
  `PATH`), not the built libraries ([Libraries](#libraries-built-into-workspaceibn-dist))
- pip (newest) and uv for Python 3.12, pip-installed by the image's user
  (`IBNDEV_USER`) into its `~/.local`; root installs nothing with pip, it only
  sets up their config and certificate system-wide. Ubuntu's PEP 668 marker
  (`/usr/lib/python3*/EXTERNALLY-MANAGED`) is removed, so `pip install --user`
  works as on RHEL
- `safe.directory = *` for git; bash is the shell

### Build

From the repo root (a checkout or an unpacked tarball; the last argument of
`podman build` is the directory copied into the build), a few minutes, mostly
apt. First the apt lists (required, the standard Ubuntu mirrors are not used):

    cp /etc/apt/sources.list.d/*.list podman/conf/apt/
    podman build --build-arg-file podman/base.conf -t ibn-dev -f podman/Containerfile.ibn-dev .

Not straight from the GitLab URL: the apt lists are local (git-ignored), so
a clone podman makes has none and the build stops.

The `apt-get install` step needs the repos in the apt lists (main +
universe) and the `pip install` step the pip
repo, both through `PROXY` if set, so the build needs internet or a mirror. Offline box: build on a connected machine and carry the image
over (`podman save -o ibn-dev.tar ibn-dev`, then `podman load -i ibn-dev.tar`).

### Run

    podman run --rm -it --http-proxy=false --userns=keep-id:uid=1001,gid=1001 -v "$HOME/workspace:/workspace:Z" ibn-dev

- `-v "$HOME/workspace:/workspace:Z"`: your `~/workspace` (create it once:
  `mkdir -p ~/workspace`) on `/workspace`, the container's working directory.
  `:Z` relabels it for SELinux (harmless where SELinux is off, as on Ubuntu).
- `--userns=keep-id:uid=1001,gid=1001`: the container runs as `IBNDEV_USER`
  (`default`, uid/gid 1001, `podman/base.conf`), not root. With rootless
  podman (your normal user, not `sudo podman`) this maps your host user to
  it, so the files it writes stay yours (podman 4.3+).
- `--http-proxy=false`: the host's proxy variables stay out (the build still
  gets them, so apt and pip can use the proxy; apt and pip also use `PROXY`). As a fallback, the shells'
  hook loader unsets them too.
- Root inside for a one-off (e.g. `apt-get update && apt-get install` to try a package): add
  `--user root` and leave out `--userns=…`. Not kept: the next container
  starts from the image again.

#### GPU (CUDA inference)

Not yet ported on this branch (os/ubu244): the mounts below are the RHEL host's
paths (cuDNN RPMs in `/usr/lib64`); on an Ubuntu host cuDNN's `.deb`s put them in
`/usr/lib/x86_64-linux-gnu` (`dpkg -L libcudnn9-cuda-13`).

The image has no CUDA. onnxruntime (CUDA 13 build) runs on the CPU without
it; for the CUDA provider (`AppendExecutionProvider_CUDA`) the host's GPU,
CUDA 13 and cuDNN 9 go in read-only:

    podman run --rm -it --http-proxy=false --userns=keep-id:uid=1001,gid=1001 \
      --device nvidia.com/gpu=all \
      -v /usr/local/cuda-13/lib64:/opt/host-cuda/lib64:ro \
      -v /usr/lib64/libcudnn.so.9:/opt/host-cudnn/libcudnn.so:ro \
      -v /usr/lib64/libcudnn.so.9:/opt/host-cudnn/libcudnn.so.9:ro \
      -v /usr/lib64/libcudnn_adv.so.9:/opt/host-cudnn/libcudnn_adv.so.9:ro \
      -v /usr/lib64/libcudnn_cnn.so.9:/opt/host-cudnn/libcudnn_cnn.so.9:ro \
      -v /usr/lib64/libcudnn_engines_precompiled.so.9:/opt/host-cudnn/libcudnn_engines_precompiled.so.9:ro \
      -v /usr/lib64/libcudnn_engines_runtime_compiled.so.9:/opt/host-cudnn/libcudnn_engines_runtime_compiled.so.9:ro \
      -v /usr/lib64/libcudnn_graph.so.9:/opt/host-cudnn/libcudnn_graph.so.9:ro \
      -v /usr/lib64/libcudnn_heuristic.so.9:/opt/host-cudnn/libcudnn_heuristic.so.9:ro \
      -v /usr/lib64/libcudnn_ops.so.9:/opt/host-cudnn/libcudnn_ops.so.9:ro \
      -e LD_LIBRARY_PATH=/workspace/ibn-dist/lib:/workspace/ibn-dist/lib64:/workspace/opt/lib64:/workspace/opt/lib:/opt/host-cuda/lib64:/opt/host-cudnn \
      -v "$HOME/workspace:/workspace:Z" ibn-dev

- `--device nvidia.com/gpu=all`: GPU + driver libraries (`libcuda.so.1`)
  via CDI; needs nvidia-container-toolkit and `/etc/cdi/nvidia.yaml` on the
  host (regenerate after a driver update:
  `nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml`).
- `/usr/local/cuda-13`: the active CUDA 13.x (alternatives link); the CUDA
  provider needs `libcudart`, `libcublas`, `libcublasLt`, `libcurand`.
- cuDNN 9 from the host's `libcudnn9-cuda-13` RPMs, one file per library
  (`rpm -ql libcudnn9-cuda-13 | grep '\.so\.9'`; a missing file stops the
  start, a cuDNN update that adds one needs a new line). The provider loads
  it as `libcudnn.so`, hence `libcudnn.so.9` mounted under that name too.
- `LD_LIBRARY_PATH`: the image's value (`ENV` in
  `podman/Containerfile.ibn-dev`) plus the two host dirs; `-e` replaces it,
  so the image's part is repeated.
- On the host itself, outside the container, the same libraries come from
  the system: nothing to mount.
- The dev container template (`devcontainer/devcontainer.json`) does the same.
- Check: `test/cuda/ort_cuda_check.cpp` runs a one-node model on the GPU
  (CPU fallback off) and loads cuDNN; the command is in
  [System check](#system-check).

### Shell hooks: /workspace/.container

The shells' config is not baked into `~/.bashrc` (or a fish `config.fish`);
those only source a loader (`/usr/local/share/container-shell/load.{sh,fish}`,
from `container-shell/`). At every shell start the loader places the hooks
every image layer ships (`/usr/local/share/container-shell/{bash,fish}/`) in
the mounted workspace's `.container/{bash,fish}/` (host:
`~/workspace/.container/`), then sources every `*.sh` (bash) or `*.fish`
(fish) there in name order. This image's hooks are `10-ibn-dev.sh` and
`10-ibn-dev.fish`: `~/.local/bin` (pip, uv) on `PATH`, and `ibn-dist-env.*`
once `build-dist.sh` has installed it. The fish one is for an image with
fish on top (kide, whose hooks are `20-kide.*`).

- The image's hooks are the image's: a changed one is overwritten at the next
  shell start. Your own config goes into files of your own, e.g. `50-my.sh`.
- Each image only ships its own hooks; the number orders them (base images
  low). `container-shell/{sync.sh,load.*}` are the same files in ibn-dev and
  kide: keep them in step.
- `/workspace` not writable: the hooks are sourced straight from the image.
  A root shell places them too, owned by the workspace's owner.

### Libraries: built into /workspace/ibn-dist

Run once in the container (~8–9 min on 24 cores):

    build-dist.sh

It builds the libraries into `/workspace/ibn-dist/{bin,include,lib,lib64,share}`
(its default `PREFIX` is `IBN_DIST_PREFIX=/workspace/ibn-dist`), which is the
host's `~/workspace/ibn-dist`, so the result stays there for every later
container; `rm -rf ~/workspace/ibn-dist` removes it completely. Run it again
after an image update that changes `dist/`.

| What | From | In `PREFIX` |
|---|---|---|
| CMake 4.4.4 | upstream's prebuilt Linux x86_64 tarball | `bin/cmake`, `ctest`, `cpack`: first on `PATH`, ahead of Ubuntu's cmake 3.28 |
| onnxruntime 1.30.0 (CUDA 13) | upstream's prebuilt Linux x64 GPU tarball (`gpu_cuda13`) | `include/onnxruntime`, `lib64`; `find_package(onnxruntime)` → `onnxruntime::onnxruntime`, `pkg-config libonnxruntime`; CUDA provider in `lib64/libonnxruntime_providers_cuda.so` |
| ACE 8.0.8 + TAO 4.0.8 | source, compiled by `build-dist.sh` | `lib/libACE*`, `libTAO*`, `include/{ace,tao,orbsvcs}`, `bin/tao_idl`; TAO_IDL's headers in `share/tao/TAO_IDL/{include,be_include}` |
| OpenDDS 3.34.0 (+ RapidJSON headers) | source, compiled by `build-dist.sh` with OpenDDS's `configure` | `lib/libOpenDDS_*`, `include/dds`, `bin/opendds_idl`; `find_package(OpenDDS)` with `opendds_target_sources()` |

ACE+TAO and OpenDDS compile (release builds, no tests); their libraries
find each other through `$ORIGIN`-relative RPATHs. GDAL, PROJ and GEOS are not
in the dist on Ubuntu (unlike on RHEL9, whose `gdal-libs` has no GTiff and
whose PROJ/GEOS `-devel` packages are CRB only): noble's apt GDAL 3.8 is a full
build with GTiff, and opencv links it (`libgdal.so.34`), so a program loads one
GDAL. Use them with `find_package(GDAL)` → `GDAL::GDAL`, `find_package(PROJ)`,
`find_package(GEOS)`, as installed by apt. `build-dist.sh` removes the build-tree paths OpenDDS leaves in
its installed `share/cmake/OpenDDS/config.cmake`, so the package resolves to
`PREFIX`.

`build-dist.sh` also installs `PREFIX/bin/ibn-dist-env.sh` (bash) and
`ibn-dist-env.fish` (fish). Sourced, they set the environment for building
against the libraries and running what links them: `PREFIX/bin` first on
`PATH`, `CMAKE_PREFIX_PATH=PREFIX:PREFIX/lib64/cmake`,
`CMAKE_LIBRARY_PATH=PREFIX/lib64`, `PKG_CONFIG_PATH`,
`CPLUS_INCLUDE_PATH=PREFIX/include:PREFIX/include/onnxruntime` (so `#include <onnxruntime_cxx_api.h>` also works without onnxruntime's CMake target), `LIBRARY_PATH` and `LD_LIBRARY_PATH`
(`PREFIX/lib`, `lib64`), `ACE_ROOT`, `TAO_ROOT`, `DDS_ROOT`
(`PREFIX/share/{ace,tao,dds}`, for `opendds_idl` or MPC by hand). They find `PREFIX` from their own path, so the same file
works wherever `PREFIX` is seen, and sourcing one twice adds nothing twice.
New shells in the container source it themselves (hook `10-ibn-dev.*`); in
the shell `build-dist.sh` ran in, source it once by hand. On the host:

    . ~/workspace/ibn-dist/bin/ibn-dist-env.sh          # bash
    source ~/workspace/ibn-dist/bin/ibn-dist-env.fish   # fish

The image also sets, for programs not started from a shell:
`PATH` (`/workspace/ibn-dist/bin` first), `PKG_CONFIG_PATH` and
`LD_LIBRARY_PATH=/workspace/ibn-dist/lib:/workspace/ibn-dist/lib64`, so every
program in the container finds the libraries, also binaries built without an
RPATH (an `ld.so.conf.d` entry would not work: the libraries only show up in
the mount at run time, too late for `ldconfig`).

### Your projects: built in the container, run on the host

They install to `IBN_OPT_PREFIX=/workspace/opt` (host: `~/workspace/opt`),
next to `ibn-dist/`. The image sets `CMAKE_INSTALL_PREFIX=/workspace/opt`, which
CMake (>= 3.29) takes as the default install prefix, so a plain

    cmake -B build && cmake --build build && cmake --install build

installs to `/workspace/opt/{bin,lib64,include,…}`. The explicit form,
`cmake -B build -DCMAKE_INSTALL_PREFIX="${IBN_OPT_PREFIX:?not set}"`, is the
same, and also fixes a build dir configured earlier: the prefix is cached in
`CMakeCache.txt` at the first configure. Don't set `CMAKE_INSTALL_PREFIX` in
the CMakeLists or in a preset's `installDir`, because that overrides the
environment.

Other projects then find what was installed there with no hints. The hooks
(`10-ibn-dev.{sh,fish}`) add `/workspace/opt` right after the `ibn-dist`
entries (so it never hides a dist library) and before the system's:

| Variable | `/workspace/opt` entries |
|---|---|
| `PATH` | `bin` |
| `CMAKE_PREFIX_PATH` | `/workspace/opt`, `lib64/cmake` (`find_package`) |
| `CMAKE_LIBRARY_PATH` | `lib64` (`find_library`) |
| `PKG_CONFIG_PATH` | `lib64/pkgconfig`, `lib/pkgconfig` |
| `CPLUS_INCLUDE_PATH` | `include` |
| `LIBRARY_PATH`, `LD_LIBRARY_PATH` | `lib64`, `lib` |

The image's `ENV` also has `PATH`, `PKG_CONFIG_PATH` and `LD_LIBRARY_PATH` with
them, for programs not started from a shell. For `find_package(foo)`, a library
installs a CMake package (`install(TARGETS foo EXPORT fooTargets …)`,
`install(EXPORT fooTargets NAMESPACE foo:: DESTINATION
${CMAKE_INSTALL_LIBDIR}/cmake/foo)` and a `fooConfig.cmake` from
`configure_package_config_file`). Install destinations should be relative
(`GNUInstallDirs`: on Ubuntu `CMAKE_INSTALL_LIBDIR` is `lib` for a prefix
like `/workspace/opt`, the multiarch `lib/x86_64-linux-gnu` only for `/usr`;
the dist itself keeps `lib64` for onnxruntime, as on RHEL). Public headers
go under `include/foo/` and are included as `<foo/bar.h>`, so two projects'
headers cannot collide; install them with
`install(DIRECTORY include/ DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})`, and the
include directory stays `include`.

The host then runs them against the dist libraries. Two conditions:

- **The host must find the libraries.** On the host they are in
  `~/workspace/ibn-dist/lib` and `lib64`, not `/workspace/…`, so link your
  programs with an RPATH relative to the binary:

      set(CMAKE_INSTALL_RPATH "$ORIGIN/../lib64;$ORIGIN/../lib;$ORIGIN/../../ibn-dist/lib64;$ORIGIN/../../ibn-dist/lib")

  ACE, TAO and OpenDDS are already built this way (within `ibn-dist`).
  The alternative is sourcing `ibn-dist-env.sh` on the host, which sets
  `LD_LIBRARY_PATH`.
- **The container must not be newer than the host.** Use a base image
  (`podman/base.conf`) whose Ubuntu release is not newer than the host's (noble
  keeps glibc 2.39 for its whole life; the image's apt packages are as new as
  the build day, so keep the host's updated), because a binary built against a
  newer glibc or libstdc++ may not start on an older host. The apt packages the
  software uses (the runtime libraries of opencv, GDAL/PROJ/GEOS, Qt5, glew,
  glfw, …) must be installed on the host too, from main + universe.

lib64 on Ubuntu: CMake's `Platform/Linux.cmake` turns
`FIND_LIBRARY_USE_LIB64_PATHS` off on every Debian-family system
(`/etc/debian_version`), so `find_package` would skip `PREFIX/lib64/cmake`
and `find_library` `PREFIX/lib64`; no variable turns it back on. The
`lib64/cmake` prefix and `CMAKE_LIBRARY_PATH` entries above (dist and
`/workspace/opt`) restore both, for shells in the container and for the host
after sourcing `ibn-dist-env.*`. A build started outside such a shell needs
`-DCMAKE_PREFIX_PATH=…/lib64/cmake` itself.

Gotcha: `onnxruntime_c_api.h` defines a macro `NO_EXCEPTION`, which breaks
TAO's `CORBA::exception_type` enum (`tao/Exception.h`). Keep onnxruntime and
TAO/OpenDDS headers in separate `.cpp` files (as `test/devlibs` does).

### 3rd-party packages your repos ship: 3party/

A prod repo that ships 3rd-party packages installs them to `/workspace/opt`
first; the project's own build then finds them with `find_package` like every
other library, and the host finds them at run time through the RPATH.
`3party/CMakeLists.txt` is a superbuild (`ExternalProject`, plain CMake, so it
works under Visual Studio too) for the two kinds of packages:

- **with a CMakeLists of their own** (sqlite): configured, built and installed
  with `CMAKE_INSTALL_PREFIX` and `CMAKE_INSTALL_RPATH=$ORIGIN`. Its CMakeLists
  needs `install()` rules, otherwise the install step fails with
  `No rule to make target 'install'`.
- **header-only, already in installed layout** (eigen, gcem): every top-level
  directory they ship is copied unchanged into the prefix (eigen: `include/`
  and `share/`, its config is in `share/eigen3/cmake/`; gcem: `include/` and
  `lib/`). Their `*Targets.cmake` are prefix-relative, so they survive the
  copy; a shipped `*.pc` with an absolute `prefix=` line needs fixing.

Run it before the project's build, as its own configure (the project's
`find_package` runs at configure time, before anything could be built):

    cmake -S 3party -B build-3party
    cmake --build build-3party           # installs: no cmake --install

`THIRDPARTY_DIR` is the directory with `sqlite/`, `eigen/` and `gcem/`
(default: the directory of the CMakeLists, when it is copied into the prod
repo). Run from ibn-dev, pass the prod repo's directory, as an absolute path:
`-DTHIRDPARTY_DIR=$PWD/3rdparty`. The directories to copy are read at
configure time, so after a change in the shipped trees configure a fresh
build dir. The prefix is `CMAKE_INSTALL_PREFIX` from the environment; under
Visual Studio pass it explicitly (`-DCMAKE_INSTALL_PREFIX=C:/…/opt`), build with
`--config Release` and add it to the project's `CMAKE_PREFIX_PATH`.

The project then uses `find_package(SQLite3)` (CMake's `FindSQLite3`, target
`SQLite::SQLite3`; `/workspace/opt` is searched before the system's libsqlite3),
`find_package(Eigen3 CONFIG)` (`Eigen3::Eigen`) and `find_package(gcem CONFIG)`.

### Another base image

The Containerfile names no base image and sets up no repos itself;
`podman/base.conf` and the files in its `CONF_DIR` do, and only they change
for another base (e.g. a company Ubuntu 24.04 image with its own apt mirror):

- `BASE=<image>`, read with `--build-arg-file` (podman ≥ 4.7). Default:
  `docker.io/library/ubuntu:noble`. Without the file,
  `--build-arg BASE=<image>`; with neither, the build stops (no default).
- `CONF_DIR` (default `podman/conf`, relative to the repo root; it has to be
  inside the build context): files copied into the image —
  - `apt/*.list` (required): apt source lists (one-line `deb …` format).
    They go to `/etc/apt/sources.list.d/` and replace the base image's
    sources (`ubuntu.sources`, `sources.list` removed): the standard
    `archive.ubuntu.com` mirrors are never used. No `*.list`: the build
    stops. On prod, after checkout: `cp /etc/apt/sources.list.d/*.list
    podman/conf/apt/` (git-ignored there; `podman/conf/apt/README.md`).
  - `repos.sh`: runs as root before any `apt-get install` (after the apt
    proxy and the `apt/` lists are set). Default: only checks that universe
    is enabled in `/etc/apt/sources.list.d/` (noble's image has main +
    universe). Replace it with whatever the base needs so apt finds every
    package the Containerfile installs (e.g. the company mirror's deb822
    file and signing key), or with an empty script if the base is ready as is.
  - `pip.conf` to `/etc/pip.conf`: `index-url` (the pip package repo) and
    `cert = /etc/ssl/certs/ca-certificates.crt` (the system trust store)
  - `uv.toml` to `/etc/uv/uv.toml`; uv does not read `pip.conf`, so the repo
    goes here too (`[[index]]` with `default = true`), plus
    `system-certs = true`, `python-preference = "only-system"`,
    `python-downloads = "never"` and `link-mode = "copy"` (uv's cache and the
    install target are on different filesystems in the container, so
    hardlinks fail with "Failed to hardlink files")
  - `pip-server.crt`: the pip server's certificate, or the company CA that
    signed it (PEM, `BEGIN CERTIFICATE`; the build stops on anything else or
    on a private key in it). It goes into the system trust store
    (`/usr/local/share/ca-certificates/`, `update-ca-certificates`), so every pip
    and uv call trusts the repo, at build time and at runtime. The repo has
    a self-signed dummy; replace it with the real one on prod.
- `PROXY` (default empty): the proxy apt and pip use, e.g.
  `http://proxy.example.com:3128` (`http://` also for https repos). apt:
  written to `/etc/apt/apt.conf.d/90ibn-dev-proxy` (`Acquire::http::Proxy`
  and `Acquire::https::Proxy`) before `repos.sh`; pip: appended as
  `proxy = …` to `/etc/pip.conf` (takes precedence over
  `https_proxy`/`no_proxy`). Both are kept in the image, so they apply at
  build time and in the container. Empty: neither is written (apt and pip
  use the proxy variables, if set). uv has no proxy setting, only the proxy
  variables, which the shells' hook loader unsets: `PROXY` also goes to
  `/etc/ibn-dev/proxy`, and the `10-ibn-dev` hooks make `uv` a shell function
  that sets `https_proxy`/`http_proxy` from it for uv alone (in bash and fish
  shells; `podman run … ibn-dev uv …` without a shell gets plain uv).
- `PIP_INDEX_URL` (default `https://pypi.org/simple`): the pip package repo.
  `pip.conf` and `uv.toml` are templates; the build replaces
  `@PIP_INDEX_URL@` in both with it (and stops if it is empty). On prod set
  the company repo here, nothing else changes. Then `IBNDEV_USER` runs
  `/usr/bin/python3 -m pip install --user --upgrade pip uv` (the apt
  Python by full path: pip refuses `--user` in a venv, which some base images
  put first on `PATH`).
- `IBNDEV_USER`, `IBNDEV_UID`, `IBNDEV_GID` (default `default`, 1001, 1001): the
  user the image runs as. Every install step runs as root; the last step
  switches to `IBNDEV_USER`. A base image that already has that user (e.g.
  kide) keeps it; set
  `IBNDEV_UID`/`IBNDEV_GID` to its uid/gid then (`podman run --rm <base> id
  default`). Otherwise it is created with them. noble's own `ubuntu` user
  (uid 1000) is left alone. Change the numbers in
  `--userns=keep-id:uid=…,gid=…` too if you change them here.

### kide on top

The kide repo's `podman/Containerfile.kide` adds the terminal IDE (nvim, fish,
tmux, yazi, lazygit, …) on top of any base, this image included; together
they are the complete environment. Build ibn-dev first, then, in the kide
checkout:

    podman build --build-arg-file podman/base.conf --build-arg BASE=localhost/ibn-dev -t kide -f podman/Containerfile.kide .

What the two repos share, and must keep in step:

- `IBNDEV_USER`/`IBNDEV_UID`/`IBNDEV_GID`: the same values in both
  `base.conf` files (kide reuses the user ibn-dev created; its fish becomes
  the login shell)
- `container-shell/{sync.sh,load.sh,load.fish}`: the same files in both
  repos. Otherwise kide knows nothing of ibn-dev: ibn-dev's hooks
  `10-ibn-dev.{sh,fish}` set its environment in kide's fish and bash, next to
  kide's `20-kide.*` ([Shell hooks](#shell-hooks-workspacecontainer))
- this file works on top of kide too: every step may run on a base that
  already has it (the user, the loader lines, `safe.directory`)

## VS Code dev container

`ibn-devcontainer` is this image as a VS Code dev container (Dev Containers
extension with podman): a thin layer adding `~/.vscode-server`, and a
`devcontainer.json` template. See [devcontainer/README.md](devcontainer/README.md).

## Testing

Not yet ported on this branch (os/ubu244): the tests below still build on
UBI9/Rocky and check the RHEL layout (dist GDAL in `lib64`).

- `test/run.sh` builds a clean `registry.access.redhat.com/ubi9/ubi` image
  with only RPMs from its own repos (no CRB/EPEL, like the RHEL hosts), then
  runs `build-dist.sh` in it
  with `--network=none` and a read-only copy of the files git tracks (`git
  add` new files first). `test/devlibs`: the bundled cmake is 4.x and builds
  a project that finds onnxruntime and OpenDDS, generates code from an IDL
  file (tao_idl + opendds_idl) and links both; it runs, and `tao_idl` and
  `opendds_idl` still start once the build directory is gone. GDAL has GTiff,
  links the dist's PROJ/GEOS (UBI has neither) and finds `proj.db`
  (`gdalsrsinfo EPSG:25832`). The RHEL/EPEL packages (opencv etc.) are not in
  the UBI image; the next test covers them and a program using GDAL.
- `test/prodsim/run.sh` tests the workflow with a stand-in for the prod
  software (`test/prodsim`): IDL compiler on TAO's front end, CORBA, DDS,
  GDAL (GeoTIFF), onnxruntime, RapidJSON and an OpenGL viewer. It builds the
  dist libraries and the project in the ibn-dev image into a test workspace,
  then runs the pipeline in `prodsim-host`, a RHEL9 container with only the
  runtime RPMs, and checks the report and a screenshot of the viewer. See
  [test/prodsim/README.md](test/prodsim/README.md).

## Releases (per OS branch, on request)

Each OS branch (`os/rhel9`, `os/rhel10`, `os/ubu244`, …) is released on its
own, only when someone pushes a tag `<os>-v<version>` on it; plain pushes
release nothing. `.github/workflows/release.yml` (on the OS branch: a tag
push runs the workflow file of the tagged commit) then creates the GitHub
release in CI, so a push over SSH is all it needs:

    # optional notes, else the commit subjects since the previous <os>-v* tag
    $EDITOR release-notes/ubu244-v0.1.0.md && git add release-notes && git commit -m 'release notes ubu244-v0.1.0'
    git push origin os/ubu244
    git tag -a ubu244-v0.1.0 -m 'ibn-dev ubu244 0.1.0'
    git push origin ubu244-v0.1.0

The run fails if the tag is not on `os/<os>`. Assets:
`ibn-dev-<os>-<version>.tar.gz` (a `git archive` of the tagged commit,
`dist/` included, unpacking to `ibn-dev-<os>-<version>/`: the offline
tarball to build the image from) and its `.sha256`
(`sha256sum -c ibn-dev-<os>-<version>.tar.gz.sha256`). Don't move a released
tag (deleting it turns its release into a draft; the workflow publishes it
again, but a fix should be a new version).

## Updating the pins (on a connected machine)

1. Edit `manifest/dist.tsv` (version, file, url, sha256).
2. `scripts/dist-update.sh` — the only step that downloads (curl,
   sha256sum); refreshes `dist/` and `VERSIONS`. A tarball over 95 MiB
   (GitHub's limit is 100 MiB per file) lands in `dist/` as
   `FILE.part00`, `FILE.part01`, …; `build-dist.sh` joins them.
3. `test/run.sh` and `test/prodsim/run.sh` (after rebuilding the image) must
   pass before committing.
4. Update the table below for a new component, review `git status`, commit.

## Checksums

Every tarball in `dist/` is pinned by sha256 in `manifest/dist.tsv`.
`build-dist.sh` (offline) and `scripts/dist-update.sh` check those pins
before use. The pins themselves were checked against what upstream
publishes, where it publishes something. To repeat a check by hand, run from
the repo root (the upstream ones need network):

    # pins (offline, what build-dist.sh does first)
    awk -F'\t' '!/^#/ && NF { print $6, $4 }' manifest/dist.tsv | while read -r sha f; do
      if [ -f "dist/$f" ]; then cat "dist/$f"; else cat "dist/$f".part*; fi |
        sha256sum | grep -q "^$sha " && echo "$f: OK" || echo "$f: FAILED"
    done

    # cmake: upstream's SHA-256 list (signed: cmake-4.4.4-SHA-256.txt.asc)
    curl -fsSL https://github.com/Kitware/CMake/releases/download/v4.4.4/cmake-4.4.4-SHA-256.txt |
      grep ' cmake-4.4.4-linux-x86_64.tar.gz$' | (cd dist && sha256sum -c -)

    # onnxruntime: no checksum file; GitHub's asset digest of the release
    # (split in dist/: join the parts)
    curl -fsSL https://api.github.com/repos/microsoft/onnxruntime/releases/tags/v1.30.0 |
      grep -A30 '"name": "onnxruntime-linux-x64-gpu_cuda13-1.30.0.tgz"' | grep -m1 '"digest"'
    cat dist/onnxruntime-linux-x64-gpu_cuda13-1.30.0.tgz.part* | sha256sum

    # ACE+TAO: upstream's md5 (the file names the packager's path, compare the hash)
    curl -fsSL 'https://github.com/DOCGroup/ACE_TAO/releases/download/ACE%2BTAO-8_0_8/ACE%2BTAO-src-8.0.8.tar.bz2.md5'
    md5sum dist/ACE+TAO-src-8.0.8.tar.bz2

    # OpenDDS: upstream's sha256 list
    curl -fsSL https://github.com/OpenDDS/OpenDDS/releases/download/v3.34.0/OpenDDS-3.34.0.sha256 |
      grep ' OpenDDS-3.34.0.tar.gz$' | (cd dist && sha256sum -c -)

    # RapidJSON: GitHub's archive of the pinned commit, no upstream checksum;
    # the pin is the commit id plus the sha256 recorded when it was fetched

For a new pin, run the matching upstream check before committing.

## Moving the repo to an on-prem GitLab

The repo is plain git (no LFS, no submodules; most of its size is `dist/`,
~126 MB, largest file 65 MB). Create an **empty** project in the GitLab
(e.g. `gitlab.example.com/kreatos/ibn-dev`), then push from a clone, or carry
a git bundle over when the GitLab is only reachable from the internal network:

    git clone --mirror https://gitlab.com/kreatos/ibn-dev.git
    git -C ibn-dev.git bundle create "$PWD/ibn-dev.bundle" --branches --tags
    # inside, after copying ibn-dev.bundle over
    git clone --mirror ibn-dev.bundle ibn-dev.git
    git -C ibn-dev.git push git@gitlab.example.com:kreatos/ibn-dev.git --all
    git -C ibn-dev.git push git@gitlab.example.com:kreatos/ibn-dev.git --tags

If a push over HTTPS fails with `413` / `RPC failed`, push over SSH. Build
the image from a clone of the GitLab project; building straight from the URL
only works for a project readable without login.

## Third-party software

Everything in `dist/`, with the pinned upstream version and its license.

| Component | Upstream | Version | License |
|---|---|---|---|
| dist/ace-tao | <https://github.com/DOCGroup/ACE_TAO/releases/download/ACE%2BTAO-8_0_8/ACE%2BTAO-src-8.0.8.tar.bz2> | `8.0.8 (source)` | DOC (`ACE_wrappers/COPYING`) |
| dist/cmake | <https://github.com/Kitware/CMake/releases/download/v4.4.4/cmake-4.4.4-linux-x86_64.tar.gz> | `4.4.4 (prebuilt)` | BSD-3-Clause (`Copyright.txt`; the binary tarball bundles its third-party notices in `doc/cmake`) |
| dist/onnxruntime | <https://github.com/microsoft/onnxruntime/releases/download/v1.30.0/onnxruntime-linux-x64-gpu_cuda13-1.30.0.tgz> | `1.30.0 (prebuilt)` | MIT (`LICENSE`, `ThirdPartyNotices.txt` next to it) |
| dist/opendds | <https://github.com/OpenDDS/OpenDDS/releases/download/v3.34.0/OpenDDS-3.34.0.tar.gz> | `3.34.0 (source)` | LicenseRef-OpenDDS (`LICENSE`: permissive OCI license, no SPDX id) |
| dist/rapidjson | <https://github.com/Tencent/rapidjson/archive/fd3dc29a5c2852df569e1ea81dbde2c412ac5051.tar.gz> | `fd3dc29a5c28` | MIT (`license.txt`; `bin/jsonchecker` is under the JSON license, not used) |

## System check

Run on the prod host, paste the output back.

```bash
# pip repo + its certificate on the host, same config as the image (from the
# repo root; PIP_INDEX_URL and CONF_DIR set in podman/base.conf, the real
# pip-server.crt in CONF_DIR)
. podman/base.conf
sed -n '/-----BEGIN CERTIFICATE-----/,/-----END CERTIFICATE-----/p' "$CONF_DIR/pip-server.crt" \
  | sudo tee /usr/local/share/ca-certificates/pip-server.crt >/dev/null
sudo update-ca-certificates
sed "s|@PIP_INDEX_URL@|$PIP_INDEX_URL|g" "$CONF_DIR/pip.conf" | sudo tee /etc/pip.conf >/dev/null
sudo mkdir -p /etc/uv
sed "s|@PIP_INDEX_URL@|$PIP_INDEX_URL|g" "$CONF_DIR/uv.toml" | sudo tee /etc/uv/uv.toml >/dev/null
sudo chmod 644 /usr/local/share/ca-certificates/pip-server.crt /etc/pip.conf /etc/uv/uv.toml
# check: config, then a download through a fresh venv (pip and uv)
python3 -m pip config list
python3 -m venv /tmp/pipcheck && /tmp/pipcheck/bin/pip download -v --no-deps -d /tmp/pipcheck/dl pip 2>&1 | grep -E 'Looking in|Saved|Error|error'
command -v uv && uv pip install --python /tmp/pipcheck/bin/python -v pip 2>&1 | grep -iE 'index|error|Installed|Audited'
rm -r /tmp/pipcheck
```

```bash
# NVIDIA driver, GPU
nvidia-smi --query-gpu=name,driver_version --format=csv
# CUDA, cuDNN (rpm, runfile/tarball, pip or conda)
rpm -qa | grep -E '^cuda-(cudart|toolkit)|^libcudnn|onnx' | sort
readlink -f /usr/local/cuda
ls -d /usr/local/cuda* /opt/cuda* 2>/dev/null
command -v nvcc && nvcc --version | tail -1
ldconfig -p | grep -E 'libcudart|libcublas\.|libcudnn\.'
find / /home /opt /usr/local /usr -xdev \( -name 'libcudart.so.*' -o -name 'libcudnn.so.*' \) 2>/dev/null | sort -u
# CDI spec, GPU in the container
ls -l /etc/cdi/nvidia.yaml
podman run --rm --device nvidia.com/gpu=all ibn-dev nvidia-smi -L
# onnxruntime (system, tarball or pip/conda)
ldconfig -p | grep onnxruntime
find / /home /opt /usr/local /usr -xdev \( -name 'onnxruntimeConfig.cmake' -o -name 'onnxruntime_cxx_api.h' -o -name 'libonnxruntime.pc' \
  -o -name 'libonnxruntime.so*' -o -name 'libonnxruntime_providers_cuda.so' \) 2>/dev/null | sort -u
pip list 2>/dev/null | grep -iE 'onnx|nvidia'
# onnxruntime's CUDA build in the dist (after build-dist.sh): version + the CUDA provider
grep ^Version ~/workspace/ibn-dist/lib64/pkgconfig/libonnxruntime.pc
ls -l ~/workspace/ibn-dist/lib64/libonnxruntime_providers_cuda.so
# CUDA + cuDNN in the ibn-dev container (from the repo root; needs the image
# and the dist with onnxruntime's CUDA build: build-dist.sh); prints CUDA OK + cuDNN OK
podman run --rm --http-proxy=false --userns=keep-id:uid=1001,gid=1001 \
  --device nvidia.com/gpu=all \
  -v /usr/local/cuda-13/lib64:/opt/host-cuda/lib64:ro \
  -v /usr/lib64/libcudnn.so.9:/opt/host-cudnn/libcudnn.so:ro \
  -v /usr/lib64/libcudnn.so.9:/opt/host-cudnn/libcudnn.so.9:ro \
  -v /usr/lib64/libcudnn_adv.so.9:/opt/host-cudnn/libcudnn_adv.so.9:ro \
  -v /usr/lib64/libcudnn_cnn.so.9:/opt/host-cudnn/libcudnn_cnn.so.9:ro \
  -v /usr/lib64/libcudnn_engines_precompiled.so.9:/opt/host-cudnn/libcudnn_engines_precompiled.so.9:ro \
  -v /usr/lib64/libcudnn_engines_runtime_compiled.so.9:/opt/host-cudnn/libcudnn_engines_runtime_compiled.so.9:ro \
  -v /usr/lib64/libcudnn_graph.so.9:/opt/host-cudnn/libcudnn_graph.so.9:ro \
  -v /usr/lib64/libcudnn_heuristic.so.9:/opt/host-cudnn/libcudnn_heuristic.so.9:ro \
  -v /usr/lib64/libcudnn_ops.so.9:/opt/host-cudnn/libcudnn_ops.so.9:ro \
  -e LD_LIBRARY_PATH=/workspace/ibn-dist/lib:/workspace/ibn-dist/lib64:/workspace/opt/lib64:/workspace/opt/lib:/opt/host-cuda/lib64:/opt/host-cudnn \
  -v "$PWD/test/cuda:/check:ro,Z" -v "$HOME/workspace:/workspace:Z" ibn-dev \
  bash -c '. /workspace/ibn-dist/bin/ibn-dist-env.sh &&
    g++ -std=c++17 /check/ort_cuda_check.cpp -lonnxruntime -ldl -o /tmp/ort_cuda_check && /tmp/ort_cuda_check'
```
