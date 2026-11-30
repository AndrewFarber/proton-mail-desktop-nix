# proton-mail-desktop-nix

[![build](https://github.com/AndrewFarber/proton-mail-desktop-nix/actions/workflows/build.yml/badge.svg)](https://github.com/AndrewFarber/proton-mail-desktop-nix/actions/workflows/build.yml)

Nix flake that packages the Proton Mail desktop app (Mail and Calendar) for
Linux from Proton's official `.deb`. The app is downloaded from `proton.me`
at build time. This repo contains no redistributed binaries.

Supports `x86_64-linux` (Proton publishes no arm64 Linux build). The app is
GPL-3.0 ([source](https://github.com/ProtonMail/WebClients/tree/main/applications/inbox-desktop)),
but this package uses Proton's prebuilt binary.

> [!NOTE]
> This is an unofficial community packaging, not affiliated with or endorsed
> by Proton AG.

## Try it

```sh
nix run github:AndrewFarber/proton-mail-desktop-nix
```

## Use in a NixOS / Home Manager flake

```nix
inputs.proton-mail-desktop.url = "github:AndrewFarber/proton-mail-desktop-nix";
inputs.proton-mail-desktop.inputs.nixpkgs.follows = "nixpkgs";  # optional

# then either
home.packages = [ inputs.proton-mail-desktop.packages.${pkgs.stdenv.hostPlatform.system}.default ];
# or
nixpkgs.overlays = [ inputs.proton-mail-desktop.overlays.default ];  # -> pkgs.proton-mail-desktop
```

`packages` is built against this flake's locked nixpkgs (`nixos-unstable`)
unless you set `follows`. On NixOS, prefer `follows` or the overlay. Then the
app's mesa/libgbm matches the system's graphics drivers in
`/run/opengl-driver`.

Extra Chromium flags:
`pkgs.proton-mail-desktop.override { commandLineArgs = "--some-flag"; }`.

### How this differs from nixpkgs' `protonmail-desktop`

nixpkgs already has `protonmail-desktop`. It takes only `app.asar` from the
`.deb`, patches `process.resourcesPath` inside it, and runs it on nixpkgs'
own `electron`. This flake keeps the Electron build Proton ships and tests
(patched with `autoPatchelfHook`), leaves `app.asar` untouched, and follows
Proton's releases daily, not on the nixpkgs update cadence. Both install the
`proton-mail` command, so install only one of them.

## Default mail app

The desktop entry registers `x-scheme-handler/mailto`. To make Proton Mail
open `mailto:` links, set it as the default handler, e.g. with Home Manager:

```nix
xdg.mimeApps.defaultApplications."x-scheme-handler/mailto" = "proton-mail.desktop";
```

or imperatively: `xdg-mime default proton-mail.desktop x-scheme-handler/mailto`.

## Wayland

Set `NIXOS_OZONE_WL=1` (e.g. `environment.sessionVariables`) to pass the
native Wayland flags, as with other nixpkgs Electron apps. The wrapper also
sets `CHROME_DESKTOP`, so the Wayland app id matches the installed
`proton-mail.desktop` file and its icons.

## How it works

Proton lists its Linux releases in
<https://proton.me/download/mail/linux/version.json>: version, release
category, rollout proportion, and the `.deb`/`.rpm` URLs with SHA-512
checksums.

1. [`sources.json`](sources.json) pins one `.deb` by URL and SHA-512, and
   [`package.nix`](package.nix) fetches it with `fetchurl`.
2. `package.nix` unpacks the `.deb`, patches the bundled Electron app with
   `autoPatchelfHook` against nixpkgs libraries, and wraps it with the
   libraries Chromium `dlopen()`s (GL, libsecret, PulseAudio, PipeWire,
   the tray icon, ...). It installs Proton's desktop entry (the `mailto:`
   handler) and the icons.

## Updates

`.github/workflows/update.yml` runs daily:

1. `.github/update-sources.sh` reads `version.json` and picks the newest
   Stable release that is fully rolled out (`RolloutProportion == 1`). For a
   new version it downloads the `.deb`, checks it against the SHA-512 from the
   manifest, and checks the package name, version and architecture in the
   `.deb`'s control file. It refuses a version older than the one pinned, a
   pinned version whose checksum changed upstream, and URLs other than
   `https://proton.me/download/mail/linux/<version>/ProtonMail-desktop-beta.deb`.
2. If anything changed, the package is built (`build.yml`).
3. Only if the build passes, the new `sources.json` is committed to `main`.
   If `main` moved while the run was building, the commit is skipped (that
   combination was never built), and the next run starts over. The workflow
   only runs from `main`.

`.github/workflows/update-lock.yml` does the same weekly with
`nix flake update nixpkgs` for `flake.lock`, so the nixpkgs libraries the
app links against get security fixes.

To update locally instead: `just update` (Proton Mail) or `just update-lock`
(nixpkgs), then `just build`.

The workflows run with read-only tokens. Only the final commit jobs get
`contents: write`, and every action is pinned to a commit SHA (Dependabot
proposes bumps). Those commit jobs push straight to `main`, so branch
protection on `main` must allow `github-actions[bot]` to push.

## Development

```sh
git clone https://github.com/AndrewFarber/proton-mail-desktop-nix
cd proton-mail-desktop-nix
direnv allow   # or: nix develop
```

The dev shell provides `just`, the lint tools, and `curl`/`jq`/`dpkg` for the
update script. The repo ships an `.envrc` (`use flake`), so with
[direnv](https://direnv.net) and nix-direnv the shell loads automatically on
`cd`. Without direnv, enter it with `nix develop` or prefix commands with
`nix develop -c` (e.g. `nix develop -c just update`).

`just` lists the recipes: `lint`, `fmt`, `check`, `build`, `run`, `update`,
`update-lock`.

## Known limitations

- **No signatures upstream.** Proton signs neither `version.json` nor the
  Linux packages (no `.sig`, no signed apt repo, unsigned RPM). Trust rests
  on TLS to `proton.me` plus the SHA-512 in the manifest. Once pinned, Nix
  enforces the checksum, and the update script refuses downgrades and
  changed checksums.
- **The app can't tell whether it is your default mail app.** On Linux it
  checks for `/usr/share/applications/proton-mail.desktop` before asking
  `xdg-mime`. That path doesn't exist on NixOS, so the check is skipped (an
  error is logged) and the in-app "default email app" status is unknown.
  Setting the default yourself works (see [Default mail app](#default-mail-app)).
- In-app auto-update doesn't apply: Electron's updater doesn't support
  Linux, so the app's update check only logs. Update via this flake.
- `chrome-sandbox` is removed (it can't be setuid in the Nix store). Chromium
  uses the unprivileged user-namespace sandbox instead, so the app won't start
  with `security.allowUserNamespaces = false` (e.g. some hardened profiles).
- The executable inside the package is still named `Proton Mail Beta`, as in
  Proton's `.deb`. The command is `proton-mail`.

## License

The packaging code in this repository (Nix expressions, scripts and
workflows) is released under the [MIT License](LICENSE). It does not cover
Proton Mail itself, which is © Proton AG, licensed under GPL-3.0, and
downloaded from Proton at build time.
