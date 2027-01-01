# Telegram Desktop for FreeBSD

An unofficial FreeBSD 15 amd64 package of [Telegram Desktop](https://github.com/telegramdesktop/tdesktop), built by GitHub Actions. Telegram does not make or support it, so please do not report FreeBSD problems there.

FreeBSD also has its own package, `telegram-desktop` from the port `net-im/telegram-desktop`. This one exists for versions that the port does not have yet.

## Install

FreeBSD 15.1 or newer is required, with the `latest` package repository. The default one, `quarterly`, lacks the library `libtde2e` and has an older Qt. As root:

```sh
mkdir -p /usr/local/etc/pkg/repos
echo 'FreeBSD-ports: { url: "pkg+https://pkg.FreeBSD.org/${ABI}/latest" }' > /usr/local/etc/pkg/repos/latest.conf
pkg update -f
pkg upgrade
```

`pkg upgrade` moves every installed package to the newer set.

Then, as root, with a package from the [releases](../../../releases):

```sh
pkg install ./telegram-desktop-<version>.pkg
```

The package has the same name as FreeBSD's own, so `pkg upgrade` replaces it once FreeBSD has a newer version. `pkg lock telegram-desktop` prevents that.

The package version is Telegram's own, followed by a revision such as `_1` only when the same version had to be rebuilt.

## Differences from the Linux version

| Area | On FreeBSD |
|---|---|
| Interactive widgets in messages | Off: Telegram's sandbox for them exists only for Linux, Windows and macOS |
| Automatic updates | Off: a new version is a new package |
| Crash reports | Off |
| Camera | Needs `webcamd` |

## How it is built

The [workflow](../.github/workflows/freebsd.yml) cross-compiles on Linux, which takes about two and a half hours:

1. `version.sh` finds Telegram's newest stable release. Beta versions are skipped.
2. `sysroot.py` downloads FreeBSD's base system and libraries, checking checksums and FreeBSD's signature on its package list.
3. `build.sh` does the rest in steps: the source with the port applied, Qt's tools and Telegram's code generators for Linux, the Rust libraries, WebRTC and Telegram itself. WebRTC and the Rust libraries have the commits that Telegram's own Linux build uses.
4. `make-pkg.sh` creates the package. `depends` lists the FreeBSD packages it needs.
5. `check-binary.py` makes sure every library and symbol the program needs exists on FreeBSD.

The source is taken from Telegram's release, so the copy of it in this repository does not need to be kept in sync.

| Trigger | Result |
|---|---|
| Every day | A build when Telegram has a stable release that was not built yet |
| A change in `freebsd/` or the workflow | A build of the newest stable release |
| **Run workflow** in the Actions tab | A build of the newest stable release, or of the one entered |

The package is attached to the run as an artifact, kept for 14 days. It is also published as a release only while `PUBLISH_RELEASES` in the workflow is `"true"` and both secrets below are set, and never twice for the same package version.

## Telegram API ID

Telegram asks every build that is given to others to use [an API ID of its own](https://core.telegram.org/api/obtaining_api_id). The workflow reads it from two repository secrets, under **Settings > Secrets and variables > Actions**:

| Secret | Value from [my.telegram.org](https://my.telegram.org) |
|---|---|
| `TDESKTOP_API_ID` | `api_id`, a number |
| `TDESKTOP_API_HASH` | `api_hash`, 32 characters |

Without them, a build uses the ID that FreeBSD's port publishes. That is for trying the build only, and such a package is never released.

## When a build fails

A build that fails is tried again every day until it works.

| Message | Fix |
|---|---|
| A patch does not fit | Telegram or its WebRTC changed the same lines: update `tdesktop-freebsd.patch` or `tg_owt-freebsd.patch` |
| No Linux build of a code generator | Telegram has a new one: add it to `hosttools/CMakeLists.txt` |
| Not in FreeBSD's package repository | A package was renamed, or is missing for now: update `depends` or `build-depends`, or wait |
| A library or symbol is missing | Telegram uses something new: add its package to `depends`, or extend the patch |
| `base.txz` cannot be downloaded | FreeBSD retired that release: update `RELEASE` and `BASE_SHA256` in `sysroot.py`, and the version in `toolchain.cmake` and `build.sh` |

Telegram uses private parts of Qt, so an installed package can stop starting after FreeBSD moves to a new Qt version. It then needs a rebuild: raise the version's number in `revisions`.

GitHub turns off a scheduled workflow after 60 days without repository activity. **Enable workflow** in the Actions tab turns it on again.

## What the patches change

| Area | Reason |
|---|---|
| D-Bus callbacks, X11 event handler | From the FreeBSD port |
| WebKitGTK library names | From the FreeBSD port: loads the names without a version |
| Compiler options | Options that clang does not know are removed |
| WebRTC and abseil | FreeBSD's abseil is older: missing annotations are defined as empty, and two helper calls are replaced |
| WebRTC headers | Two headers that only Linux has are skipped |

## License

Telegram Desktop is licensed under [GPL-3.0 with the OpenSSL exception](../LEGAL), and so is the port. Each build includes the exact source of the package and the files used to build it.
