{
  # No full-disk encryption: a plain btrfs partition so it can be resized and
  # dual-booted easily. (Secure Boot + Lanzaboote still protect the boot chain;
  # user data can be encrypted separately, e.g. systemd-homed / gocryptfs.)
  #
  # Wipes the whole NVMe — replaces the old Omarchy/LUKS install:
  #   disk-main-ESP   512M vfat   → /boot  (Lanzaboote signed UKIs)
  #   disk-main-root  rest btrfs  → subvols root/nix/persist/home
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "/dev/disk/by-id/nvme-ADATA_SX8200PNP_2N162LA984X1";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "512M";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };
          root = {
            size = "100%";
            content = {
              type = "btrfs";
              extraArgs = [ "-f" ];
              subvolumes = {
                "/root" = { mountpoint = "/"; mountOptions = [ "compress=zstd" "noatime" ]; };
                "/nix" = { mountpoint = "/nix"; mountOptions = [ "compress=zstd" "noatime" ]; };
                "/persist" = { mountpoint = "/persist"; mountOptions = [ "compress=zstd" "noatime" ]; };
                "/home" = { mountpoint = "/home"; mountOptions = [ "compress=zstd" "noatime" ]; };
              };
            };
          };
        };
      };
    };
  };
}
