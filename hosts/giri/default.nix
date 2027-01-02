{ config, lib, pkgs, zenBrowser, heliumBrowser, llmHarnesses, helixOverlay, wheelpad-go-src, ... }:

let
  # Mandara renders its full M3 palette for Airlock; install it where Airlock's
  # SchemeDiscovery reads per-user dynamic schemes.
  airlock-mandara-sync = pkgs.writeShellApplication {
    name = "airlock-mandara-sync";
    runtimeInputs = with pkgs; [ coreutils jq ];
    text = ''
      src=/home/imo/.local/state/mandara/airlock-scheme.json
      dst=/var/cache/astra-airlock/schemes/dynamic/imo
      [ -r "$src" ] || exit 0

      jq -e '
        def colour: type == "string" and test("^#[0-9a-fA-F]{6}$");
        . as $root
        | ($root.mode == "dark" or $root.mode == "light")
        and ($root.dark | type == "object") and ($root.light | type == "object")
        and ([$root.dark, $root.light]
             | all(.[]; length > 0 and all(to_entries[];
                 (.key | test("^[A-Za-z][A-Za-z0-9]*$")) and (.value | colour))))
        and (["primary", "onPrimary", "surface", "surfaceContainer", "onSurface", "outline"]
             | all(.[]; ($root.dark[.] | colour) and ($root.light[.] | colour)))
      ' "$src" >/dev/null
      mode=$(jq -r '.mode' "$src")

      install -d -m 0755 "$dst"
      tmp_dark=$(mktemp "$dst/.dark.XXXXXX")
      tmp_light=$(mktemp "$dst/.light.XXXXXX")
      tmp_cfg=$(mktemp)
      trap 'rm -f "$tmp_dark" "$tmp_light" "$tmp_cfg"' EXIT
      jq -S '.dark' "$src" > "$tmp_dark"
      jq -S '.light' "$src" > "$tmp_light"
      chmod 0644 "$tmp_dark" "$tmp_light"
      mv -f "$tmp_dark" "$dst/dark.json"
      mv -f "$tmp_light" "$dst/light.json"

      # Keep Airlock's light/dark choice aligned with Mandara's active mode.
      gcfg=/var/cache/astra-airlock/greeter.json
      if [ -e "$gcfg" ] && jq --arg mode "$mode" '
        .settings = ((.settings // {}) + {schemeMode: $mode})
        | .userSettings = ((.userSettings // {}) | with_entries(.value = ((.value // {}) + {schemeMode: $mode})))
      ' "$gcfg" > "$tmp_cfg"; then
        chmod 0644 "$tmp_cfg"
        if [ "$(id -u)" -eq 0 ]; then
          install -o greeter -g greeter -m 0644 "$tmp_cfg" "$gcfg"
        else
          /run/wrappers/bin/sudo -n install -o greeter -g greeter -m 0644 "$tmp_cfg" "$gcfg"
        fi
      fi
    '';
  };

  # Airlock's infinite "press enter" opacity animation redraws the full-screen
  # blurred wallpaper at display refresh rate, keeping the GPU/display out of
  # PSR deep sleep (~9 W at greeter instead of ~3 W).
  airlock-slim = pkgs.airlock.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace modules/GreeterSurface.qml \
        --replace-fail "SequentialAnimation on opacity {" "SequentialAnimation on opacity { running: false;"
    '';
  });

  # Home Manager activation is pure symlink maintenance; skip it on boots where
  # the same persistent-home generation was already activated.
  hmGeneration = config.home-manager.users.imo.home.activationPackage;
  hmActivationNeeded = pkgs.writeShellScript "hm-activation-needed" ''
    if [ "$(cat /home/imo/.local/state/home-manager/boot-activated 2>/dev/null)" = "${hmGeneration}" ]; then
      exit 1
    fi
    exit 0
  '';
  hmActivationMark = pkgs.writeShellScript "hm-activation-mark" ''
    mkdir -p /home/imo/.local/state/home-manager
    printf '%s\n' '${hmGeneration}' > /home/imo/.local/state/home-manager/boot-activated
  '';

  # mikuboot's 30 1080p RGBA frames cost ~5.2MB and ~250MB of decoded pixels.
  # Keep the same animation cycle with 15 720p indexed frames; drop Image.Text
  # (no LUKS/password prompt in initrd) so Plymouth does not pull the entire
  # pango/cairo/glib/font stack into the initrd.
  mikubootLean = pkgs.runCommand "mikuboot-plymouth-lean" {
    nativeBuildInputs = [ pkgs.imagemagick ];
  } ''
    theme=$out/share/plymouth/themes/mikuboot
    src=${pkgs.mikuboot}/share/plymouth/themes/mikuboot
    mkdir -p "$theme"
    cp "$src/mikuboot.plymouth" "$theme/"
    sed -i "s,${pkgs.mikuboot}/share/plymouth/themes/mikuboot,$theme,g" "$theme/mikuboot.plymouth"
    for i in $(seq 1 2 29); do
      out=$((i / 2 + 1))
      magick "$src/frame_$i.png" -resize 1280x720 -alpha off -colors 128 \
        -strip "PNG8:$theme/frame_$out.png"
    done
    cat > "$theme/mikuboot.script" <<'EOF'
// Screen size
screen.w = Window.GetWidth(0);
screen.h = Window.GetHeight(0);
screen.half.w = Window.GetWidth(0) / 2;
screen.half.h = Window.GetHeight(0) / 2;

state.status = "play";
state.time = 0.0;

for (i = 0; i < 15; i++)
  flyingman_image[i] = Image("frame_" + (i+1) + ".png");
flyingman_sprite = Sprite();

flyingman_sprite.SetX(Window.GetX() + (Window.GetWidth(0) / 2 - flyingman_image[0].GetWidth() / 2));
flyingman_sprite.SetY(Window.GetY() + (Window.GetHeight(0) / 2 - flyingman_image[0].GetHeight() / 2));

progress = 0;

fun refresh_callback ()
  {
    flyingman_sprite.SetImage(flyingman_image[Math.Int(progress / 6) % 15]);
    progress++;
  }

Plymouth.SetRefreshFunction (refresh_callback);

fun DisplayQuestionCallback(prompt, entry) {
    state.status = "play";
}
Plymouth.SetDisplayQuestionFunction(DisplayQuestionCallback);

fun DisplayPasswordCallback(nil, bulletCount) {
    state.status = "pause";
}
Plymouth.SetDisplayPasswordFunction(DisplayPasswordCallback);

fun DisplayNormalCallback() {
    state.status = "play";
}
Plymouth.SetDisplayNormalFunction(DisplayNormalCallback);

fun MessageCallback(text) {
    state.status = "play";
}
Plymouth.SetMessageFunction(MessageCallback);
EOF
  '';

  # Only the handful of systemd CLI tools the initrd units actually invoke;
  # avoids copying 5.6MB of systemd-nspawn/repart/bootctl/etc into /bin.
  systemdInitrdBin = pkgs.runCommand "systemd-initrd-bin" { } ''
    mkdir -p $out/bin
    for b in systemctl udevadm systemd-tmpfiles systemd-ask-password systemd-tty-ask-password-agent; do
      ln -s ${config.boot.initrd.systemd.package}/bin/$b $out/bin/$b
    done
  '';

  # Stage-1 module closure: drop non-Tigerlake i915 firmware and decompress
  # the handful of initrd modules so the kernel loads them directly.
  moduleClosureSrc = pkgs.makeModulesClosure {
    rootModules = config.boot.initrd.availableKernelModules ++ config.boot.initrd.kernelModules;
    kernel = config.system.modulesTree;
    firmware = config.hardware.firmware;
    allowMissing = config.boot.initrd.allowMissingModules;
    inherit (config.boot.initrd) extraFirmwarePaths;
  };
  modulesClosureGiri = pkgs.runCommand "linux-${config.boot.kernelPackages.kernel.modDirVersion}-modules-shrunk-giri" {
    nativeBuildInputs = with pkgs; [ xz zstd kmod ];
  } ''
    cp -a ${moduleClosureSrc} $out
    chmod -R u+w $out
    if [ -d $out/lib/firmware/i915 ]; then
      find $out/lib/firmware/i915 -type f ! -name 'tgl_*' -delete
    fi
    find $out/lib/modules -name '*.ko.xz' -print0 | while IFS= read -r -d "" f; do
      xz -dc "$f" > "''${f%.xz}"
      rm "$f"
    done
    find $out/lib/modules -name '*.ko.zst' -print0 | while IFS= read -r -d "" f; do
      zstd -dc "$f" > "''${f%.zst}"
      rm "$f"
    done
    depmod -b $out -a ${config.boot.kernelPackages.kernel.modDirVersion}
  '';

  kernelModulesList = lib.filter (n: n != "") (
    lib.splitString "\n" (lib.removeSuffix "\n" (builtins.readFile ./kernel-modules.txt))
  );

  # Compile a tiny PID1 LD_PRELOAD shim that skips the slow cold
  # pstore/efivarfs mounts; the userspace wrapper forks a helper that mounts
  # them concurrently while systemd initializes.
  skipEfiMounts = pkgs.stdenv.mkDerivation {
    pname = "giri-skip-efi-mounts";
    version = "1";
    dontUnpack = true;
    buildPhase = ''$CC -shared -fPIC -O2 -Wall -o skip-efi-mounts.so ${./skip-efi-mounts.c} -ldl'';
    installPhase = ''install -Dm755 skip-efi-mounts.so $out/lib/skip-efi-mounts.so'';
  };
  initWrapperConfig = pkgs.writeText "giri-init-wrapper-config.h" ''
    #define REAL_INIT "${config.systemd.package}/lib/systemd/systemd"
    #define SKIP_LIB "${skipEfiMounts}/lib/skip-efi-mounts.so"
    #define PSTORE_BIN "${config.systemd.package}/lib/systemd/systemd-pstore"
  '';
  initWrapper = pkgs.pkgsStatic.stdenv.mkDerivation {
    pname = "giri-init-wrapper";
    version = "1";
    dontUnpack = true;
    buildInputs = [ skipEfiMounts ];
    buildPhase = ''$CC -O2 -static -Wall -include ${initWrapperConfig} -o init-wrapper ${./init-wrapper.c}'';
    installPhase = ''install -Dm755 init-wrapper $out/bin/init-wrapper'';
  };
  mountEfiLate = pkgs.pkgsStatic.stdenv.mkDerivation {
    pname = "giri-mount-efi-late";
    version = "1";
    dontUnpack = true;
    buildPhase = ''$CC -O2 -static -Wall -include ${initWrapperConfig} -o mount-efi-late ${./mount-efi-late.c}'';
    installPhase = ''install -Dm755 mount-efi-late $out/bin/mount-efi-late'';
  };
  # Tree used as /run/current-system/systemd so PID1's compiled-in
  # SYSTEMD_BINARY_PATH resolves to our wrapper while keeping full systemd
  # tooling available via symlinks.
  systemdWrapped = pkgs.stdenvNoCC.mkDerivation {
    pname = "giri-systemd-init-wrapper-tree";
    version = "1";
    dontUnpack = true;
    buildCommand = ''
      mkdir -p $out
      cp -rs ${config.systemd.package}/* $out/
      chmod -R u+w $out
      rm -f $out/lib/systemd/systemd
      cp ${initWrapper}/bin/init-wrapper $out/lib/systemd/systemd
      chmod 0755 $out/lib/systemd/systemd
    '';
  };
  airlock-greeter-seed = pkgs.writeText "airlock-greeter.json" (builtins.toJSON {
    lastUser = "imo";
    lavaLampEnabled = false;
    settings = {
      schemeName = "dynamic";
      schemeFlavour = "default";
      schemeMode = "dark";
      lavaLampEnabled = false;
    };
    userSessions.imo = "niri";
    userSettings.imo = {
      schemeName = "dynamic";
      schemeFlavour = "default";
      schemeMode = "dark";
      lavaLampEnabled = false;
    };
  });
in
{
  boot = {
    # Lanzaboote replaces systemd-boot; it signs the UKI with the sbctl keys
    # already enrolled in the firmware (Omarchy's PK/KEK/db).
    loader.systemd-boot.enable = lib.mkForce false;
    loader.efi.canTouchEfiVariables = true;
    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      # see CAVEATS: without this the ESP accumulates a UKI + initrd per gen
      configurationLimit = 3;
    };
    # No menu delay; hold/press a key at boot to open systemd-boot menu.
    loader.timeout = 0;
    # Boot splash (mikuboot plymouth theme)
    plymouth = {
      enable = true;
      theme = "mikuboot";
      themePackages = [ mikubootLean ];
    };
    # Confirmed i915 fix (Omarchy #17471): zero the console fb0 while Plymouth
    # still owns DRM, then retain splash so greetd/cage takes over directly.
    systemd.services.plymouth-quit.serviceConfig = {
      ExecStartPre = "-${pkgs.coreutils}/bin/dd if=/dev/zero of=/dev/fb0 bs=1M count=16";
      ExecStart = lib.mkForce [
        ""
        "-${pkgs.plymouth}/bin/plymouth quit --retain-splash"
      ];
    };
    # Don't hold sysinit.target on plymouth's 93ms root-fs update.
    systemd.services.plymouth-read-write.unitConfig.Before = lib.mkForce [ ];
    initrd.compressorArgs = [ "-19" ];
    # TPM2 early SRK setup without the whole tpm2-tss directory (which pulls
    # curl/FAPI and FIDO2/LUKS is unused here).
    initrd.systemd.tpm2.enable = false;
    initrd.systemd.fido2.enable = false;
    initrd.systemd.additionalUpstreamUnits = [
      "tpm2.target"
      "systemd-tpm2-setup-early.service"
      "systemd-pcrextend.socket"
      "systemd-pcrextend@.service"
    ];
    initrd.systemd.storePaths = [
      "${config.boot.initrd.systemd.package}/lib/systemd/systemd"
      "${skipEfiMounts}/lib/skip-efi-mounts.so"
      "${config.boot.initrd.systemd.package}/lib/systemd/systemd-tpm2-setup"
      "${config.boot.initrd.systemd.package}/lib/systemd/system-generators/systemd-tpm2-generator"
      "${config.boot.initrd.systemd.package}/lib/systemd/systemd-pcrextend"
      "${pkgs.tpm2-tss}/lib/libtss2-esys.so.0"
      "${pkgs.tpm2-tss}/lib/libtss2-mu.so.0"
      "${pkgs.tpm2-tss}/lib/libtss2-rc.so.0"
      "${pkgs.tpm2-tss}/lib/libtss2-sys.so.1"
      "${pkgs.tpm2-tss}/lib/libtss2-tcti-device.so.0"
      "${pkgs.tpm2-tss}/lib/libtss2-tctildr.so.0"
    ];
    # CF-FV1 only 6.18 LTS kernel: keep just this machine's drivers (list in
    # kernel-modules.txt, derived with localmodconfig from the running config)
    # plus KVM host support, and build NVMe/Btrfs/TUN in so the initrd has no
    # module-loading stall before rollback. ZSTD module compression replaces
    # XZ for much faster module loads; no module BTF/Rust keeps the build small.
    kernelPackages = lib.mkForce (pkgs.linuxPackagesFor (pkgs.linuxKernel.kernels.linux_6_18.override {
      autoModules = false;
      ignoreConfigErrors = true;
      structuredExtraConfig = {
        # Built in: needed before rollback/switch-root or early networking.
        BTRFS_FS = lib.mkForce lib.kernel.yes;
        BLK_DEV_NVME = lib.mkForce lib.kernel.yes;
        TUN = lib.mkForce lib.kernel.yes;
        TCG_TPM = lib.mkForce lib.kernel.yes;
        TCG_TIS = lib.mkForce lib.kernel.yes;
        TCG_CRB = lib.mkForce lib.kernel.yes;
        ZSTD_DECOMPRESS = lib.mkForce lib.kernel.yes;

        # Keep vmlinux BTF (systemd bpf-restrict-fs needs it) but no module
        # BTF and no Rust/debug extras; hibernation unused (no disk swap).
        RUST = lib.mkForce lib.kernel.no;
        DEBUG_INFO = lib.mkForce lib.kernel.yes;
        DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT = lib.mkForce lib.kernel.yes;
        DEBUG_INFO_BTF = lib.mkForce lib.kernel.yes;
        DEBUG_INFO_BTF_MODULES = lib.mkForce lib.kernel.no;
        HIBERNATION = lib.mkForce lib.kernel.no;

        # Faster module loading (in-kernel zstd).
        MODULE_COMPRESS_XZ = lib.mkForce lib.kernel.no;
        MODULE_COMPRESS_ZSTD = lib.mkForce lib.kernel.yes;

        # Disable guest/virtualisation and unused common-config modules.
        KVM_AMD = lib.mkForce lib.kernel.no;
        HYPERVISOR_GUEST = lib.mkForce lib.kernel.no;
        X86_SGX = lib.mkForce lib.kernel.no;
        AMD_MEM_ENCRYPT = lib.mkForce lib.kernel.no;
        INTEL_TDX_GUEST = lib.mkForce lib.kernel.no;
        DRM_XE = lib.mkForce lib.kernel.no;
        DRM_I915_GVT_KVMGT = lib.mkForce lib.kernel.no;
        NETCONSOLE = lib.mkForce lib.kernel.no;
        NET_CLS_BPF = lib.mkForce lib.kernel.no;
        NET_ACT_BPF = lib.mkForce lib.kernel.no;
        L2TP_IP = lib.mkForce lib.kernel.no;
        L2TP_ETH = lib.mkForce lib.kernel.no;
        BONDING = lib.mkForce lib.kernel.no;
        TLS = lib.mkForce lib.kernel.no;
        INFINIBAND = lib.mkForce lib.kernel.no;
        INFINIBAND_IPOIB = lib.mkForce lib.kernel.no;
        RTW88 = lib.mkForce lib.kernel.no;
        RTW88_8822BE = lib.mkForce lib.kernel.no;
        RTW88_8822CE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_ACPI = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_APOLLOLAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_CANNONLAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_COFFEELAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_COMETLAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_ELKHARTLAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_GEMINILAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_ICELAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_JASPERLAKE = lib.mkForce lib.kernel.no;
        SND_SOC_SOF_MERRIFIELD = lib.mkForce lib.kernel.no;
        F2FS_FS = lib.mkForce lib.kernel.no;
        SEV_GUEST = lib.mkForce lib.kernel.no;
        NVME_TARGET = lib.mkForce lib.kernel.no;
        CUSE = lib.mkForce lib.kernel.no;
        BT_HCIUART = lib.mkForce lib.kernel.no;
        BT_QCA = lib.mkForce lib.kernel.no;
        IOSCHED_BFQ = lib.mkForce lib.kernel.no;
        NFT_REJECT_NETDEV = lib.mkForce lib.kernel.no;
        CROS_EC = lib.mkForce lib.kernel.no;
        CROS_EC_I2C = lib.mkForce lib.kernel.no;
        CROS_EC_SPI = lib.mkForce lib.kernel.no;
        CROS_EC_LPC = lib.mkForce lib.kernel.no;
        CROS_EC_ISHTP = lib.mkForce lib.kernel.no;
        CROS_KBD_LED_BACKLIGHT = lib.mkForce lib.kernel.no;
        CHROMEOS_LAPTOP = lib.mkForce lib.kernel.no;
        CHROMEOS_PSTORE = lib.mkForce lib.kernel.no;
        CHROMEOS_TBMC = lib.mkForce lib.kernel.no;
        X86_PLATFORM_DRIVERS_DELL = lib.mkForce lib.kernel.no;
        X86_PLATFORM_DRIVERS_HP = lib.mkForce lib.kernel.no;
        DRM_GMA500 = lib.mkForce lib.kernel.no;
        EEEPC_LAPTOP = lib.mkForce lib.kernel.no;
        MEDIA_DIGITAL_TV_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_ANALOG_TV_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_RADIO_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_SDR_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_PLATFORM_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_PCI_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_TEST_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_CEC_SUPPORT = lib.mkForce lib.kernel.no;
        MEDIA_SUBDRV_AUTOSELECT = lib.mkForce lib.kernel.no;
        MEDIA_SUPPORT_FILTER = lib.mkForce lib.kernel.yes;
        VIDEO_CAMERA_SENSOR = lib.mkForce lib.kernel.no;
        VIDEO_CAMERA_LENS = lib.mkForce lib.kernel.no;
        RC_CORE = lib.mkForce lib.kernel.no;
        DVB_CORE = lib.mkForce lib.kernel.no;
      } // lib.genAttrs kernelModulesList (_: lib.mkForce lib.kernel.module);
    }));
    consoleLogLevel = 0;  # kernel messages: emergencies only
    kernelParams = [
      "quiet"                          # suppress kernel + systemd console output
      "rd.systemd.show_status=false"    # no initrd unit status spam
      "systemd.show_status=false"       # no boot unit status spam
      "console=tty0"
      # Measured UKI is active; efivarfs is mounted after boot so tell systemd
      # early instead of letting the measured-os condition read efivars.
      "systemd.tpm2_measured_os=1"
      # Giri's OEM_Rtd3 NVMe ACPI storage D3 path blocks S0ix (needs AMT
      # disabled + I219 WoL g too); simple NVMe suspend lets SLP_S0 assert.
      "nvme.noacpi=1"
      # KFENCE toggles static keys (IPIs to all CPUs) every 100 ms; disable
      # its sampling at boot to cut ~10 wakeups/s + IPI storms when idle.
      "kfence.sample_interval=0"
    ];
    # Trim initrd to this CF-FV1: internal NVMe + TPM + i915 (Plymouth) and
    # basic PS/2/USB input for emergency recovery. btrfs/deps come from the
    # filesystem module; skip NixOS' generic SATA/MMC/HID defaults.
    initrd.includeDefaultModules = false;
    initrd.availableKernelModules = [
      "nvme" "nvme_core"                 # internal NVMe root
      "tpm_tis" "tpm_crb"                 # TPM (pcrphase expects /dev/tpm0)
      "i915"                               # Iris Xe early KMS for Plymouth
      "i8042" "atkbd" "usbhid" "xhci_pci" "xhci_hcd" "hid_generic"
    ];
    # Load i915 before Plymouth starts so Plymouth attaches directly to i915
    # instead of simpledrm (avoids the display handoff / dangling renderer crash).
    initrd.kernelModules = [ "i915" "efivarfs" ];
    # No LVM/Btrfs userspace tools needed in initrd: mount/rollback use kernel
    # btrfs + our static rollback helper. Drop btrfs-progs/lvm2 from /bin.
    initrd.services.lvm.enable = false;
    # Avoid systemd's 5-events/1s mount-monitor rate limit stalling boot mounts.
    initrd.systemd.managerEnvironment.SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST = "1000";
    initrd.systemd.initrdBin = lib.mkForce [
      pkgs.coreutils
      systemdInitrdBin
      pkgs.kmod
      pkgs.bashInteractive
    ];
    # The two impermanence bind mounts share one oneshot instead of separate
    # .mount units queued after the sysroot subvolumes.
    initrd.systemd.mounts = lib.mkForce [
      {
        where = "/sysroot/run";
        what = "/run";
        options = "rbind";
        unitConfig.DefaultDependencies = false;
        requiredBy = [ "initrd-fs.target" ];
        before = [ "initrd-fs.target" ];
      }
    ];
    initrd.systemd.services.persist-bind-mounts = {
      description = "Bind persistent /var/log and /var/lib/nixos into sysroot";
      wantedBy = [ "initrd.target" ];
      before = [ "initrd-nixos-activation.service" ];
      after = [ "sysroot-persist.mount" ];
      requires = [ "sysroot-persist.mount" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "/bin/sh -c 'mkdir -p /sysroot/var/lib/nixos /sysroot/var/log && mount --bind /sysroot/persist/var/lib/nixos /sysroot/var/lib/nixos && mount --bind /sysroot/persist/var/log /sysroot/var/log'";
      };
    };
    # Same PID1 wrapper in the initrd: skip pstore/efivarfs there too.
    initrd.systemd.contents."/init" = lib.mkForce {
      source = "${initWrapper}/bin/init-wrapper";
    };
    initrd.systemd.services.plymouth-start.after = lib.mkAfter [ "systemd-modules-load.service" ];
  };

  system.build.modulesClosure = lib.mkForce modulesClosureGiri;

  # No boot service needs UTMP boot records, ESP random-seed writes, or the
  # userspace TPM NvPCR anchor cleanup; all sit on sysinit or touch /boot.
  systemd.suppressedSystemUnits = [
    "systemd-update-utmp.service"
    "systemd-boot-random-seed.service"
    "systemd-tpm2-setup.service"
  ];

  nixpkgs.config.allowUnfree = true;  # google-chrome, claude-code, ...

  users.users.root.initialPassword = "root";  # diagnostic: emergency shell access

  users.users.imo = {
    isNormalUser = true;
    home = "/home/imo";
    extraGroups = [ "wheel" "networkmanager" "video" "audio" "docker" "input" "rex" ];
    shell = pkgs.zsh;
    # placeholder password — replace with your own via `openssl passwd -6 <pw>`
    hashedPassword = "$6$q4cELhiLqzB6U39M$iG1ffETSYUjMcU47xBxZ5ncOwSSntpTiOtnide8Y1exXVrzH1Wzh.HatFu/jg5GQ6Fq/uHYaeeatA4FCPpsvL/";
  };

  environment.systemPackages =
    (with pkgs; [
      sbctl
      ethtool
      iw
      python3Minimal # giri-power Chrome CDP helper / tooling
      ghostty
      # file manager: answers org.freedesktop.FileManager1 (mandara "Open
      # folder" / "Show in folder") and registers the inode/directory handler
      nautilus
      # gsettings + schemas must be in the *system* profile: NixOS compiles
      # share/glib-2.0/schemas there (environment.systemPackages builder).
      # Mandara's theme.sync_system runs `gsettings set
      # org.gnome.desktop.interface color-scheme` -> portal color-scheme ->
      # GTK4/libadwaita, Qt6, ghostty, browsers
      glib
      gsettings-desktop-schemas
      # default apps
      loupe          # image viewer
      papers         # PDF viewer (GNOME Papers)
      mpv            # video player
      google-chrome
      zed-editor     # IDE
    ])
    ++ [
      zenBrowser       # Zen Browser (flake)
      heliumBrowser    # Helium Browser (flake)
    ]
    # LLM agent harnesses (llm-agents.nix): shared with darwin
    ++ llmHarnesses
    ++ [ airlock-mandara-sync ];

  # Default applications (mimeapps.list in /etc/xdg)
  xdg.mime.defaultApplications = {
    "inode/directory" = "org.gnome.Nautilus.desktop";
    "image/*" = "org.gnome.Loupe.desktop";
    "application/pdf" = "org.gnome.Papers.desktop";
    "video/*" = "mpv.desktop";
    "text/html" = "zen-beta.desktop";
    "x-scheme-handler/http" = "zen-beta.desktop";
    "x-scheme-handler/https" = "zen-beta.desktop";
    "x-scheme-handler/about" = "zen-beta.desktop";
    "x-scheme-handler/unknown" = "zen-beta.desktop";
  };

  time.timeZone = "Asia/Jakarta";

  # SSH with password login
  services.openssh = {
    enable = true;
    startWhenNeeded = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "no";
    };
  };


  networking.hostName = "giri";
  networking.networkmanager.enable = true;
  networking.modemmanager.enable = false;   # no WWAN modem on CF-FV1
  # Boot does not need a network lease; SSH/agents/tailscale come up async.
  systemd.services.NetworkManager-wait-online.wantedBy = lib.mkForce [ ];
  # resolvconf only needs local-fs; don't sit behind basic.target before NM.
  systemd.services.resolvconf = {
    unitConfig.DefaultDependencies = false;
    after = [ "local-fs.target" "systemd-journald.socket" "system.slice" ];
    before = [ "network-pre.target" "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-pre.target" ];
  };
  # tlp-pd starts after multi-user anyway; don't hold graphical.target on it.
  systemd.services.tlp-pd.wantedBy = lib.mkForce [ ];
  systemd.timers.tlp-pd-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "tlp-pd.service"; };
  };
  # Start network stack via timers instead of holding multi-user.target.
  systemd.targets.network.wantedBy = lib.mkForce [ ];
  systemd.services.NetworkManager.wantedBy = lib.mkForce [ ];
  systemd.timers.networkmanager-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "NetworkManager.service"; };
  };
  # Let NetworkManager's D-Bus activation start wpa_supplicant once; the boot
  # timer raced it and caused a SIGTERM + immediate restart.
  systemd.services.wpa_supplicant.wantedBy = lib.mkForce [ ];
  # HM activation is not needed for the greeter; don't hold multi-user on it.
  systemd.services.home-manager-imo.wantedBy = lib.mkForce [ ];
  systemd.timers.home-manager-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "home-manager-imo.service"; };
  };
  systemd.services.home-manager-imo.serviceConfig = {
    ExecCondition = hmActivationNeeded;
    ExecStartPost = hmActivationMark;
  };
  # AccountsService is only needed by the greeter/apps later; don't hold graphical.target.
  systemd.services.accounts-daemon.wantedBy = lib.mkForce [ ];
  systemd.timers.accounts-daemon-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "0s"; Unit = "accounts-daemon.service"; };
  };
  # Upstream orders systemd-user-sessions after network.target, delaying greeter
  # by ~0.7s while NetworkManager starts (Omarchy PR #19888). Mask it and run
  # our early copy before network; greetd/plymouth use fast-user-sessions.
  systemd.services.systemd-user-sessions.enable = false;
  systemd.services.fast-user-sessions = {
    description = "Permit User Sessions (before network)";
    wantedBy = [ "multi-user.target" "greetd.service" ];
    # Don't inherit After=basic.target: the greeter only needs local-fs and
    # tmpfiles, so overlap this with dbus-broker/plymouth instead of waiting.
    unitConfig.DefaultDependencies = false;
    after = [ "systemd-journald.socket" "home.mount" "local-fs.target" "systemd-tmpfiles-setup.service" ];
    before = [ "shutdown.target" "greetd.service" "plymouth-quit.service" "plymouth-quit-wait.service" ];
    conflicts = [ "shutdown.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-user-sessions start";
      ExecStop = "${config.systemd.package}/lib/systemd/systemd-user-sessions stop";
    };
  };
  # nsncd does no caching; start it in parallel with basic instead of making
  # systemd-logind wait ~0.35s through nss-user-lookup.target.
  systemd.services.nscd = {
    unitConfig.DefaultDependencies = false;
    after = [ "local-fs.target" "systemd-journald.socket" "systemd-tmpfiles-setup.service" "system.slice" ];
    before = [ "nss-lookup.target" "nss-user-lookup.target" "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
  };
  networking.resolvconf.extraConfig = "libc_restart=''";
  # Plymouth otherwise waits basic.target (dbus-broker etc); hand off as soon
  # as fast-user-sessions and plymouth-start are ready instead.
  systemd.services.plymouth-quit = {
    unitConfig.DefaultDependencies = lib.mkForce false;
    requires = [ "sysinit.target" "system.slice" ];
    after = lib.mkForce [ "sysinit.target" "system.slice" "systemd-journald.socket" "local-fs.target" "rc-local.service" "plymouth-start.service" "fast-user-sessions.service" ];
    before = [ "multi-user.target" "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
  };
  systemd.services.plymouth-quit-wait = {
    unitConfig.DefaultDependencies = lib.mkForce false;
    requires = [ "sysinit.target" "system.slice" ];
    after = lib.mkForce [ "sysinit.target" "system.slice" "systemd-journald.socket" "local-fs.target" "rc-local.service" "plymouth-start.service" "fast-user-sessions.service" ];
    before = [ "multi-user.target" "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
  };
  # rex is a local terminal server; don't hold multi-user on network-online
  # or on its own startup.
  systemd.services.rex = {
    after = lib.mkForce [ ];
    wants = lib.mkForce [ ];
    wantedBy = lib.mkForce [ ];
  };
  systemd.timers.rex-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "rex.service"; };
  };
  systemd.services.greetd.unitConfig = lib.mkForce {
    Wants = [ "fast-user-sessions.service" ];
    After = [ "fast-user-sessions.service" "getty@tty1.service" "plymouth-quit-wait.service" "suid-sgid-wrappers.service" ];
    Conflicts = [ "getty@tty1.service" ];
  };
  # Wrappers are needed for later auth, not for sysinit; let sysinit pass and
  # order them before greetd instead.
  systemd.services.suid-sgid-wrappers.unitConfig.Before = lib.mkForce [ ];
  # seatd is not needed for boot (the greeter uses the logind libseat
  # backend); start it after sysinit in parallel with basic instead of after
  # basic.target.
  systemd.services.seatd = {
    unitConfig.DefaultDependencies = lib.mkForce false;
    requires = [ "sysinit.target" "system.slice" ];
    after = [ "sysinit.target" "system.slice" "systemd-journald.socket" "local-fs.target" ];
    before = [ "shutdown.target" "multi-user.target" "graphical.target" ];
    conflicts = [ "shutdown.target" ];
  };
  # NM's dispatcher is only useful once NetworkManager (also on a 3s timer)
  # runs; starting it during basic/multi-user adds a ~100-350ms cold start gate.
  systemd.services."NetworkManager-dispatcher".wantedBy = lib.mkForce [ ];
  systemd.timers.networkmanager-dispatcher-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "NetworkManager-dispatcher.service"; };
  };
  # Docker socket activation is not needed until after login; the socket unit
  # can spike 250ms on cold NSS group lookup, so start it from the 3s timers.
  systemd.sockets.docker.wantedBy = lib.mkForce [ ];
  systemd.timers.docker-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "docker.socket"; };
  };
  # PID1 skips the slow cold pstore/efivarfs mounts; mount them after boot.
  systemd.services.mount-efi-late = {
    description = "Mount pstore and efivarfs after boot";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${mountEfiLate}/bin/mount-efi-late";
    };
  };
  systemd.timers.mount-efi-late = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "2s"; AccuracySec = "100ms"; Unit = "mount-efi-late.service"; };
  };
  # Logrotate config check is background work; don't hold multi-user on it.
  systemd.services.logrotate-checkconf.wantedBy = lib.mkForce [ ];
  systemd.timers.logrotate-checkconf-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "logrotate-checkconf.service"; };
  };
  # Start tailscaled early under a local unit so its package unit's
  # NetworkManager/network-online ordering doesn't hold up boot.
  systemd.services.tailscaled = {
    enable = lib.mkForce false;
    wantedBy = lib.mkForce [ ];
  };
  systemd.services.tailscaled-fast = {
    description = "Tailscale node agent (early boot)";
    after = [ "basic.target" "var-lib-tailscale.mount" ];
    path = [
      (dirOf config.security.wrapperDir)
      pkgs.procps
      pkgs.getent
      pkgs.kmod
    ] ++ lib.optional config.networking.resolvconf.enable config.networking.resolvconf.package;
    serviceConfig = {
      Type = "notify";
      ExecStart = "${lib.getExe' config.services.tailscale.package "tailscaled"} --state=/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock --port=41641 --tun tailscale0";
      ExecStopPost = "${lib.getExe' config.services.tailscale.package "tailscaled"} --cleanup";
      Restart = "on-failure";
      RuntimeDirectory = "tailscale";
      RuntimeDirectoryMode = "0755";
      StateDirectory = "tailscale";
      StateDirectoryMode = "0700";
      CacheDirectory = "tailscale";
      CacheDirectoryMode = "0750";
    };
  };
  systemd.timers.tailscaled-boot = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "3s"; AccuracySec = "100ms"; Unit = "tailscaled-fast.service"; };
  };
  # TLP's package unit waits multi-user + NetworkManager; keep it enabled (TLP
  # checks that to decide whether to apply settings) but skip it and run init early.
  systemd.services.tlp.unitConfig.ConditionPathExists = "/nonexistent-tlp-disabled";
  systemd.services.tlp-fast = {
    description = "TLP system startup/shutdown (early)";
    unitConfig.DefaultDependencies = false;
    after = [ "local-fs.target" "sysinit.target" "systemd-journald.socket" "system.slice" ];
    before = [ "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.services.tlp.package}/sbin/tlp init start";
      ExecReload = "${config.services.tlp.package}/sbin/tlp start";
      ExecStop = "${config.services.tlp.package}/sbin/tlp init stop";
    };
  };
  systemd.timers.tlp-boot = {
    wantedBy = [ "timers.target" ];
    # Run after startup has finished; TLP init takes ~1.5s and otherwise
    # extends boot completion while the greeter is already up.
    timerConfig = { OnStartupSec = "4s"; Unit = "tlp-fast.service"; };
  };
  # /boot is off the boot critical path; mount it shortly after startup so
  # rebuilds/updates still see the ESP.
  systemd.timers.boot-mount-late = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnStartupSec = "4s"; Unit = "boot.mount"; };
  };
  systemd.services.zram-swap-late = {
    description = "Activate compressed zram swap after startup";
    unitConfig.DefaultDependencies = false;
    after = [ "local-fs.target" "systemd-journald.socket" "system.slice" ];
    before = [ "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
    path = [ pkgs.kmod pkgs.util-linux pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "zram-swap-late" ''
        set -euo pipefail
        if [ ! -b /dev/zram0 ]; then
          modprobe zram num_devices=1
          for _ in $(seq 1 100); do
            [ -b /dev/zram0 ] && break
            sleep 0.02
          done
        fi
        echo zstd > /sys/block/zram0/comp_algorithm
        mem_kb=
        while read -r key value _; do
          if [ "$key" = "MemTotal:" ]; then mem_kb=$value; break; fi
        done < /proc/meminfo
        echo $(( mem_kb * 1024 * 50 / 100 )) > /sys/block/zram0/disksize
        mkswap /dev/zram0 >/dev/null
        swapon -p 5 --discard /dev/zram0
      '';
    };
  };
  systemd.timers.zram-swap-late = {
    description = "Activate zram swap soon after boot";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnStartupSec = "3s";
      AccuracySec = "100ms";
      Unit = "zram-swap-late.service";
    };
  };

  hardware.graphics.enable = true;
  # Tiger Lake VAAPI needs the iHD driver; without it Chrome/mpv fall back
  # to software decode (and log vaInitialize failed: unknown libva error).
  hardware.graphics.extraPackages = with pkgs; [ intel-media-driver ];
  environment.sessionVariables.LIBVA_DRIVERS_PATH = "/run/opengl-driver/lib/dri";
  hardware.enableRedistributableFirmware = true;   # iwlwifi / i915 / ... firmware
  hardware.bluetooth.enable = true;                # CF-FV1 has bluetooth; /var/lib/bluetooth is persisted
  # dconf D-Bus service: Mandara's theme.sync_system calls `gsettings set
  # org.gnome.desktop.interface color-scheme` (which the XDG Settings portal
  # serves to GTK4/libadwaita, Qt6, browsers, ghostty)
  programs.dconf.enable = true;
  # gsettings CLI looks for compiled schemas in XDG_DATA_DIRS; nixpkgs ships
  # them under share/gsettings-schemas/<name>
  environment.sessionVariables.XDG_DATA_DIRS = [
    "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
  ];
  services.gnome.sushi.enable = true;               # Nautilus previewer (org.gnome.NautilusPreviewer)
  # zram swap is activated by zram-swap-late.timer after startup so the
  # swap setup/activation (~0.25s) is off the sysinit critical path.
  zramSwap.enable = false;

  # wheelpad-go: uinput for the virtual scroll device. imo joins the `input`
  # group (which owns /dev/input/* and /dev/uinput here); `uaccess` can't work
  # from 99-local.rules because it runs after 73-seat-late.rules.
  services.udev.extraRules = ''
    KERNEL=="uinput", SUBSYSTEM=="misc", GROUP="input", MODE="0660", OPTIONS+="static_node=uinput"
    # Touchpad IRQ fires ~every 0.4 s in s2idle; the early tmpfiles write runs
    # before i2c-hid creates the i2c client, so force wakeup off on device add.
    ACTION=="add|change", SUBSYSTEM=="i2c", KERNEL=="i2c-SYNA0103:00", ATTR{power/wakeup}="disabled"
  '';

  # Synaptics touchpad (i2c-SYNA0103:00) fires ~1 wakeup interrupt every 0.4s during
  # s2idle, keeping the SoC out of deep idle and draining ~40% battery over 8h.
  # It never actually wakes the system, so disable it as a wake source (power button
  # and lid still wake). This firmware has no S3, only s2idle (S0).
  # serio0 (i8042 PS/2 keyboard port) also fires (1759 events) — disable it too;
  # the built-in keyboard won't wake the laptop, use the power button.

  # wheelpad-go config: CF-FV1 square Synaptics touchpad (SYNA0103, 771x771).
  environment.etc."wheelpad/config.toml".text = ''
    [device]
    name = "SYNA0103:00 06CB:CE53 Touchpad"

    [wheelpad]
    center_x = 385
    center_y = 385
    deadzone = 285.0
  '';

  # Tailscale — state lives in /persist/var/lib/tailscale (see impermanence.nix)
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "client";
    openFirewall = true;   # udp/41641 for direct connections
  };

  # greetd + Airlock (Material 3 Quickshell greeter under cage). The greeter
  # draws the login screen in its own tiny Wayland session; niri starts from
  # the session picked after login (niri-session).
  services.greetd = {
    enable = true;
    settings.default_session = {
      user = "greeter";
      # Same as the airlock module default, plus redirect: cage/wlroots log
      # to stderr, which greetd connects to tty1 — without this you see
      # console text flash before the greeter draws.
      command = lib.mkForce
        "${lib.escapeShellArgs ([
          (lib.getExe pkgs.cage) "-s" "--" (lib.getExe airlock-slim)
        ] ++ config.services.displayManager.airlock.extraArgs)} >/dev/null 2>&1";
    };
  };
  # Match niri's internal panel scale; wlr-randr applies it inside cage.
  systemd.services.greetd.path = [ pkgs.wlr-randr ];
  services.displayManager.airlock = {
    enable = true;
    package = airlock-slim;
    extraArgs = [ "--output" "eDP-1" "--scale" "1.25" ];
  };
  # Fresh greeter cache starts on Dynamic (Mandara's synced palette); later
  # selections are kept in the persisted /var/cache/astra-airlock.
  systemd.services.airlock-defaults = {
    wantedBy = [ "greetd.service" ];
    before = [ "greetd.service" ];
    # The cache is persisted; skip spawning bash when the seed already exists.
    unitConfig.ConditionPathExists = "!/var/cache/astra-airlock/greeter.json";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      cfg=/var/cache/astra-airlock/greeter.json
      if [ ! -e "$cfg" ]; then
        ${pkgs.coreutils}/bin/install -d -o greeter -g greeter -m 0755 /var/cache/astra-airlock
        ${pkgs.coreutils}/bin/install -o greeter -g greeter -m 0644 ${airlock-greeter-seed} "$cfg"
      fi
    '';
  };
  users.users.greeter.extraGroups = [ "video" "input" ];  # DRM + input for cage
  services.seatd.enable = true;  # libseat seat for cage (greeter has no logind session)
  services.rex.enable = true;    # rex server (terminal workspace manager), CLI for all users
  services.fprintd.enable = true;  # fingerprint auth (Synaptics 06cb:00c6); enroll with `fprintd-enroll`

  # Lid switch: suspend on battery, stay awake on AC. (Docked is irrelevant here.)
  # AC + closed lid = server mode: stay awake for agents, max performance.
  # Battery + open lid = laptop mode: efficient power profile.
  services.logind.lidSwitch = "suspend";
  services.logind.lidSwitchExternalPower = "ignore";

  services.tlp = {
    enable = true;
    pd.enable = true;  # net.hadess.PowerProfiles D-Bus for Mandara widget
    settings = {
      CPU_SCALING_GOVERNOR_ON_AC = "performance";
      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";
      CPU_ENERGY_PERF_POLICY_ON_AC = "performance";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "balance_power";
      CPU_ENERGY_PERF_POLICY_ON_SAV = "power";
      # Unplugged desktop default is power-saver (TLP profile SAV): disable
      # boost and cap at 60% perf. Measured YouTube 1080p + 1-core compile:
      # 10.3 W uncapped -> 8.5 W on battery, VAAPI playback stays smooth.
      TLP_PROFILE_BAT = "SAV";
      CPU_BOOST_ON_SAV = 0;
      CPU_MAX_PERF_ON_SAV = 60;
      WIFI_POWER_SAVE_ON_AC = 0;
      WIFI_POWER_SAVE_ON_BAT = 1;
      RUNTIME_PM_ON_AC = "auto";
      RUNTIME_PM_ON_BAT = "auto";
      USB_AUTOSUSPEND = 1;
      SOUND_POWER_SAVE_ON_AC = 0;
      SOUND_POWER_SAVE_ON_BAT = 1;
      PCIE_ASPM_ON_AC = "default";
      # L1.1/L1.2 on the NVMe/PCIe links is required for package C10/S0ix.
      PCIE_ASPM_ON_BAT = "powersupersave";
      PCIE_ASPM_ON_SAV = "powersupersave";
      # I219-LM needs magic-packet WoL enabled (with no link) to power-gate
      # GbE/CSME handshake on S0ix; TLP defaults to disabling WoL.
      WOL_DISABLE = "N";
      NMI_WATCHDOG = 0;
    };
  };

  # Passwordless sudo for the `wheel` group (imo is a member).
  security.sudo.wheelNeedsPassword = false;
  # NixOS 26.11 made the setuid pkexec wrapper opt-in.
  security.polkit.enablePkexecWrapper = true;

  # Airlock assumes Arch layouts: /usr/share/*-sessions. On NixOS sessions live
  # in the displayManager sessionData store dir — link the session dirs into
  # /usr/share for the greeter. (The user is a normal declarative user now, so
  # no userdb patch is needed.)
  nixpkgs.overlays = [ helixOverlay (import ./overlay.nix { inherit lib wheelpad-go-src; }) ];
  # PID1 execs /run/current-system/systemd/lib/systemd/systemd.
  system.systemBuilderCommands = ''
    rm -f $out/systemd
    ln -s ${systemdWrapped} $out/systemd
  '';
  systemd.tmpfiles.rules = [
    "d /usr/share 0755 root root -"
    "w /sys/bus/i2c/devices/i2c-SYNA0103:00/power/wakeup - - - - disabled"
    "w /sys/bus/serio/devices/serio0/power/wakeup - - - - disabled"
    "L+ /usr/share/wayland-sessions - - - - ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
    "L+ /usr/share/xsessions - - - - ${config.services.displayManager.sessionData.desktops}/share/xsessions"
    # Airlock reads the greeter avatar/wallpaper from its own cache dirs
    # (/var/cache is ephemeral, so link the repo images in at every boot)
    "d /var/cache/astra-airlock/avatars 0755 greeter greeter -"
    "L+ /var/cache/astra-airlock/avatars/imo - - - - ${../../dotfiles/avatar.jpg}"
    "d /var/cache/astra-airlock/wallpapers 0755 greeter greeter -"
    # follow mandara's shared wallpaper (wallpaper.share_with_login=true in
    # mandara's config -> /var/lib/mandara-login/wallpapers/<user>.jpg)
    "L+ /var/cache/astra-airlock/wallpapers/imo - - - - /var/lib/mandara-login/wallpapers/imo.jpg"
  ];

  # Compositor + shell
  programs.niri.enable = true;
  programs.mandara = {
    enable = true;
    binaryCache.enable = true;
  };

  security.rtkit.enable = true;   # pipewire/audio (mandara module enables polkit)

  services.pipewire = {
    enable = true;
    audio.enable = true;
    pulse.enable = true;
  };

  # zsh as login shell (home-manager configures it)
  programs.zsh.enable = true;

  # ghostty config asks for "Maple Mono NF"
  fonts.packages = [ pkgs.maple-mono.NF pkgs.google-sans-flex pkgs.unbounded ];

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    accept-flake-config = true;
    # llm-agents.nix binary cache
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
  system.stateVersion = "25.11";
}
