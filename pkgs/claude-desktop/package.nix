{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  wrapGAppsHook3,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  gdk-pixbuf,
  glib,
  gtk3,
  libdrm,
  libgbm,
  libGL,
  libnotify,
  libpulseaudio,
  libsecret,
  libuuid,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  libxtst,
  libayatana-appindicator,
  libcap_ng,
  libseccomp,
  nspr,
  nss,
  pango,
  pipewire,
  systemd,
  xdg-utils,
}:

# Anthropic が公開している Linux 版 (beta) の .deb を展開して配置する。
# 取得元は公式の apt リポジトリの package pool:
#   https://code.claude.com/docs/en/desktop-linux
# 版と .deb の URL ・ hash は sources.json にあり、update.sh が apt の索引から書き換える。
let
  sources = lib.importJSON ./sources.json;

  # Electron が dlopen するものを含む実行時のライブラリ。
  runtimeLibs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    glib
    gtk3
    libdrm
    libgbm
    libGL
    libnotify
    libpulseaudio
    libsecret
    libuuid
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    libxtst
    libayatana-appindicator
    nspr
    nss
    pango
    pipewire
    systemd
  ];
in

stdenv.mkDerivation {
  pname = "claude-desktop";
  inherit (sources) version;

  src = fetchurl (
    sources.${stdenv.hostPlatform.system}
      or (throw "claude-desktop: unsupported system ${stdenv.hostPlatform.system}")
  );

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
    wrapGAppsHook3
  ];

  # libcap_ng と libseccomp は同梱の virtiofsd（Cowork の VM 用）が使う。
  buildInputs = runtimeLibs ++ [
    libcap_ng
    libseccomp
  ];

  dontWrapGApps = true;

  # postinst が行う apt リポジトリの登録 ・ AppArmor のプロファイル ・ chrome-sandbox の
  # setuid は Nix では行わない。データ部分だけを展開する。
  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile $src | tar x --no-same-permissions --no-same-owner
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib
    cp -r usr/lib/claude-desktop $out/lib/

    mkdir -p $out/bin
    makeWrapper $out/lib/claude-desktop/claude-desktop $out/bin/claude-desktop \
      "''${gappsWrapperArgs[@]}" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibs}" \
      --prefix PATH : "${lib.makeBinPath [ xdg-utils ]}" \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations}}"

    mkdir -p $out/share
    cp -r usr/share/applications usr/share/icons usr/share/pixmaps $out/share/

    runHook postInstall
  '';

  passthru.updateScript = ./update.sh;

  meta = {
    description = "Claude desktop application (repackaged from Anthropic's official Linux .deb)";
    homepage = "https://claude.ai/download";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "claude-desktop";
  };
}
