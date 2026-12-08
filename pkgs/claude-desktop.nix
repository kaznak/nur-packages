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
# 最新版は dists/stable/main/binary-{amd64,arm64}/Packages の Version / SHA256 で確かめる。
let
  version = "18.35363.2";

  srcs = {
    x86_64-linux = fetchurl {
      url = "https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${version}_amd64.deb";
      hash = "sha256-Uk8SNfPVtJvNc1FWne91xXRBVdgdtPHC0FxC6U9A6kA=";
    };
    aarch64-linux = fetchurl {
      url = "https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${version}_arm64.deb";
      hash = "sha256-eMlL7gpKMF3Mx+rvWPdGxS8tPbljEQXjNdUJppc5Fck=";
    };
  };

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
  inherit version;

  src =
    srcs.${stdenv.hostPlatform.system}
      or (throw "claude-desktop: unsupported system ${stdenv.hostPlatform.system}");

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
