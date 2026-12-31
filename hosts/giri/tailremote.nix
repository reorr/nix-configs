{ lib
, stdenv
, fetchFromGitHub
, cmake
, ninja
, pkg-config
, makeWrapper
, wayland-scanner
, wayland-protocols
, openssl
, wayland
, libdrm
, pipewire
, systemd
, libei
# Runtime dependencies loaded via PATH / dlopen.
, curl
, wl-clipboard
, libnotify
, tailscale
, libxkbcommon
, cairo
, pango
, glib
, libgbm
, libva-minimal
, x264
, openh264
, linux-pam
, gtk3
}:

stdenv.mkDerivation rec {
  pname = "tailremote";
  version = "2.6.0";

  src = fetchFromGitHub {
    owner = "LewisOrton";
    repo = "tailremote";
    rev = "802fa091c46cba8fdfdaf42e8d8c26a3a7b77dfe";
    hash = "sha256-OSYNk+pO1dhfK/MhlnbRmESjJ1fP6xHBvxHQdz/e8HE=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    pkg-config
    wayland-scanner
    wayland-protocols
    makeWrapper
  ];

  buildInputs = [
    openssl
    wayland
    libdrm
    pipewire
    systemd
    libei
    linux-pam
  ];

  cmakeDir = "../linux";

  # GCC 16 + nixpkgs binutils lacks the LTO plugin for static archives.
  # NixOS' tailscale wrapper picks its applet from $0, so keep the symlink path
  # (tailscale) instead of the resolved tailscaled target.
  postPatch = ''
    sed -i 's/-flto=auto//g' linux/CMakeLists.txt tailrtc/CMakeLists.txt
    substituteInPlace linux/src/tr_tailscale.c \
      --replace-fail 'snprintf(out, cap, "%s", resolved)' 'snprintf(out, cap, "%s", cand)'
  '';

  cmakeFlags = [
    "-DCMAKE_BUILD_TYPE=Release"
    "-DTAILREMOTE_VERSION=${version}"
    "-DBUILD_TESTING=OFF"
    "-DCMAKE_C_FLAGS=-Wno-format-truncation"
  ];

  postFixup = ''
    wrapProgram $out/bin/tailremote \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [
        curl wayland libxkbcommon cairo pango glib libgbm libva-minimal
        x264 openh264 linux-pam gtk3
      ]}" \
      --prefix PATH : "${lib.makeBinPath [
        curl wl-clipboard libnotify tailscale systemd
      ]}"
  '';

  installPhase = ''
    runHook preInstall

    install -Dm755 ./tailremote $out/bin/tailremote
    install -Dm755 ${src}/linux/packaging/waybar-tailremote.sh \
      $out/share/tailremote/waybar-tailremote.sh
    install -Dm644 ${src}/linux/packaging/tailremote.desktop \
      $out/share/applications/tailremote.desktop
    install -Dm644 ${src}/web/icon.svg \
      $out/share/icons/hicolor/scalable/apps/tailremote.svg

    mkdir -p $out/share/tailremote/web
    cp -a ${src}/web/. $out/share/tailremote/web/

    runHook postInstall
  '';

  meta = {
    description = "Low-latency remote desktop host over Tailscale and LAN";
    homepage = "https://tailremote.com";
    license = lib.licenses.agpl3Only;
    mainProgram = "tailremote";
    platforms = lib.platforms.linux;
  };
}
