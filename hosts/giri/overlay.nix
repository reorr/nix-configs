# NixOS-specific patches and packages for giri.
{ lib, wheelpad-go-src }:
final: prev:
{
      # wheelpad-go: Panasonic Let's Note circular-touchpad scroll daemon.
      wheelpad-go = final.buildGoModule {
        pname = "wheelpad-go";
        version = "unstable-2026-12-29";
        src = wheelpad-go-src;
        vendorHash = "sha256-zlM6cciOid/zEJgi5MiJ3/60duZo0KhULfDYw79ahgU=";
      };
      # Google Sans Flex (variable font family, v6.000)
      google-sans-flex = final.stdenvNoCC.mkDerivation {
        pname = "google-sans-flex";
        version = "6.000";
        src = final.fetchzip {
          url = "https://github.com/googlefonts/googlesans-flex/releases/download/v6.000/GoogleSansFlex-v6.000.workspace.zip";
          hash = "sha256-PoraOYnP7W7s1cXt5SBVlPHbngXyBC1IJ2jDizaehdQ=";
          stripRoot = false;
        };
        installPhase = ''
          runHook preInstall
          mkdir -p $out/share/fonts/truetype
          find . -name '*.ttf' -exec cp -t $out/share/fonts/truetype {} +
          runHook postInstall
        '';
      };
      # Unbounded (variable font)
      unbounded = final.stdenvNoCC.mkDerivation {
        pname = "unbounded";
        version = "1.000";
        src = final.fetchurl {
          url = "https://github.com/google/fonts/raw/main/ofl/unbounded/Unbounded%5Bwght%5D.ttf";
          hash = "sha256-MjtRG+OAyNR07wMGhrca7d5QH42c1G2lWLfEBFQ3LD8=";
        };
        dontUnpack = true;
        installPhase = ''
          runHook preInstall
          mkdir -p $out/share/fonts/truetype
          cp $src $out/share/fonts/truetype/Unbounded.ttf
          runHook postInstall
        '';
      };
      # niri-session (the script greetd runs) calls `systemctl --user
      # import-environment` with no args — systemd 260+ warns on stderr, which
      # flashes on tty1 before niri takes over the display. Patch the script
      # without recompiling niri (symlinkJoin keeps the binaries).
      niri = prev.symlinkJoin {
        name = "niri-patched";
        paths = [ prev.niri ];
        postBuild = ''
          rm $out/bin/niri-session
          substitute ${prev.niri}/bin/niri-session $out/bin/niri-session \
            --replace-fail 'systemctl --user import-environment' 'systemctl --user import-environment 2>/dev/null' \
            --replace-fail 'dbus-update-activation-environment --all' 'dbus-update-activation-environment --all 2>/dev/null'
          chmod +x $out/bin/niri-session
        '';
        passthru = { inherit (prev.niri) providedSessions; };
        meta = (prev.niri.meta or { }) // { mainProgram = "niri"; };
      };
}
