# Repackages Proton's official Linux .deb (with its bundled Electron) for Nix.
# Version and checksum live in sources.json, bumped by .github/workflows/update.yml.
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeShellWrapper,
  wrapGAppsHook3,
  addDriverRunpath,

  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  glib,
  gtk3,
  libdrm,
  libgbm,
  libGL,
  libnotify,
  libayatana-appindicator,
  libpulseaudio,
  libsecret,
  libxkbcommon,
  nspr,
  nss,
  pango,
  pipewire,
  systemd,
  wayland,
  xdg-utils,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxrandr,
  libxshmfence,

  commandLineArgs ? "",
}:

let
  sources = lib.importJSON ./sources.json;

  # Unlisted systems fall back to an arbitrary entry so `name`, `version` and
  # `meta` still evaluate; `meta.platforms` then rejects the package with
  # Nix's usual unsupported-platform error instead of a hard `throw`.
  source = sources.${stdenv.hostPlatform.system} or sources.x86_64-linux;

  # Libraries that are dlopen()ed at runtime rather than linked, so
  # autoPatchelf can't see them: GL, notifications, the tray icon, audio,
  # Chromium's Secret Service backend (libsecret), PipeWire, udev and Wayland.
  runtimeLibs = [
    libGL
    libnotify
    libayatana-appindicator
    libpulseaudio
    libsecret
    pipewire
    (lib.getLib systemd)
    wayland
  ];
in
stdenv.mkDerivation {
  pname = "proton-mail-desktop";
  inherit (source) version;

  src = fetchurl {
    inherit (source) url;
    hash = "sha512:${source.sha512}";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeShellWrapper
    wrapGAppsHook3
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gtk3
    libdrm
    libgbm
    libxkbcommon
    nspr
    nss
    pango
    (lib.getLib systemd)
    (lib.getLib stdenv.cc.cc)
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxshmfence
  ];

  runtimeDependencies = runtimeLibs;

  dontConfigure = true;
  dontBuild = true;
  dontWrapGApps = true;

  unpackPhase = ''
    runHook preUnpack
    # Plain `dpkg-deb -x` fails: it tries to keep chrome-sandbox setuid.
    dpkg-deb --fsys-tarfile $src | tar -x --no-same-permissions --no-same-owner
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib $out/bin
    cp -r usr/lib/proton-mail $out/lib/

    # The setuid sandbox helper cannot be setuid in the Nix store; Chromium
    # falls back to its user-namespace sandbox instead.
    rm $out/lib/proton-mail/chrome-sandbox

    # Desktop entry (also registers the app as a mailto: handler).
    # StartupWMClass is the X11 WM_CLASS, which Electron derives from the app's
    # productName; on Wayland the app id comes from CHROME_DESKTOP (set in the
    # wrapper). Both match the file name.
    install -Dm644 usr/share/applications/proton-mail.desktop \
      $out/share/applications/proton-mail.desktop
    substituteInPlace $out/share/applications/proton-mail.desktop \
      --replace-fail 'Icon=proton-mail' $'Icon=proton-mail\nStartupWMClass=proton-mail'

    # The .deb's /usr/share/pixmaps/proton-mail.png is really an SVG; install
    # it under its real type, plus the app's own 512px PNG.
    install -Dm644 usr/share/pixmaps/proton-mail.png \
      $out/share/icons/hicolor/scalable/apps/proton-mail.svg
    install -Dm644 usr/lib/proton-mail/resources/icon.png \
      $out/share/icons/hicolor/512x512/apps/proton-mail.png

    # Licenses of the bundled Electron and Chromium (the app itself is GPL-3.0).
    install -Dm644 usr/share/doc/proton-mail/copyright \
      $out/share/licenses/proton-mail-desktop/electron-LICENSE
    mv $out/lib/proton-mail/LICENSES.chromium.html $out/share/licenses/proton-mail-desktop/

    runHook postInstall
  '';

  # gappsWrapperArgs is only populated in preFixup, so wrap after it.
  postFixup = ''
    makeShellWrapper "$out/lib/proton-mail/Proton Mail Beta" $out/bin/proton-mail \
      "''${gappsWrapperArgs[@]}" \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}:${addDriverRunpath.driverLink}/lib \
      --suffix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --set-default CHROME_DESKTOP proton-mail.desktop \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}" \
      --add-flags ${lib.escapeShellArg commandLineArgs}
  '';

  meta = {
    description = "Proton Mail and Calendar desktop app, from Proton's official Linux .deb";
    homepage = "https://proton.me/mail";
    downloadPage = "https://proton.me/mail/download";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames sources;
    mainProgram = "proton-mail";
  };
}
