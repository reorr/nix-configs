{
  # Non-destructive layout for the existing CF-FV1 NVMe.
  # The disk is NOT repartitioned: the existing GPT is kept so the NTFS "Data"
  # partition (nvme0n1p3, 452.9G) is never touched. Only two existing
  # partitions are reformatted, addressed by their GPT partition labels
  # (set once, in the installer, with:
  #    sgdisk -c 1:disk-main-ESP -c 4:disk-main-root /dev/nvme0n1
  # ):
  #   nvme0n1p1  vfat  3G     PARTLABEL disk-main-ESP   -> /boot (Lanzaboote)
  #   nvme0n1p4  btrfs 498G   PARTLABEL disk-main-root  -> subvols root/nix/persist/home
  #   nvme0n1p3  NTFS  "Data" NOT described here -> disko can never touch it
  #
  # Do NOT add a gpt/partitions block for the real machine: an earlier version
  # recreated a GPT over the whole disk (which would have wiped the NTFS
  # partition). Install with the manual mkfs/mount steps in
  # docs/RUNBOOK-REAL-INSTALL.md (or disko --mode format,mount after labelling).
  disko.devices = {
    disk = {
      esp = {
        type = "disk";
        device = "/dev/disk/by-partlabel/disk-main-ESP";
        content = {
          type = "filesystem";
          format = "vfat";
          mountpoint = "/boot";
          mountOptions = [ "umask=0077" ];
        };
      };
      root = {
        type = "disk";
        device = "/dev/disk/by-partlabel/disk-main-root";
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
}
