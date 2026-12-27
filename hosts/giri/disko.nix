{
  # Wipes the whole NVMe — this REPLACES the current Omarchy install:
  #   - old 3G ESP (nvme0n1p1), NTFS (p3) and the LUKS+btrfs (p4) are gone
  #   - a fresh GPT with a 512M ESP (nvme0n1p1) + one LUKS2 partition (nvme0n1p2)
  #   - /boot is the new ESP (Lanzaboote writes the signed UKIs there)
  #   - LUKS2 → btrfs subvolumes: / (ephemeral), /nix, /persist, /home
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
          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = "cryptroot";
              settings = {
                allowDiscards = true;
                crypttabExtraOpts = [ "tpm2-device=auto" ];
              };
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
  };
}
