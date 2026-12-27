# NixOS-specific patches for packages used by giri.
# Shared by the system config (hosts/giri/default.nix) and giriPkgs in
# flake.nix, so the standalone Home-Manager profile gets the same niri.
{ lib }:
final: prev:
{

      airlock = prev.airlock.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/airlock-userdb.patch ];
      });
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
