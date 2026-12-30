// Tiny static helper: reset /root btrfs subvolume from root-blank.
// Replaces btrfs-progs + coreutils + util-linux in initrd (~saves MB).
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/btrfs.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *dev = "/dev/nvme0n1p4";
static const char *mnt = "/btrfs_tmp";

static int fail(const char *what) {
  fprintf(stderr, "rollback: %s: %s\n", what, strerror(errno));
  return 1;
}

int main(void) {
  mkdir(mnt, 0755);
  if (mount(dev, mnt, "btrfs", 0, "subvol=/") < 0)
    return fail("mount");

  int parent = open(mnt, O_RDONLY | O_DIRECTORY);
  if (parent < 0) return fail("open parent");

  // Delete old /root subvolume (ignore ENOENT on first boot).
  struct btrfs_ioctl_vol_args del;
  memset(&del, 0, sizeof(del));
  snprintf(del.name, sizeof(del.name), "root");
  if (ioctl(parent, BTRFS_IOC_SNAP_DESTROY, &del) < 0 && errno != ENOENT)
    return fail("delete root");

  // Snapshot root-blank -> root.
  int src = open("/btrfs_tmp/root-blank", O_RDONLY | O_DIRECTORY);
  if (src < 0) return fail("open root-blank");
  struct btrfs_ioctl_vol_args snap;
  memset(&snap, 0, sizeof(snap));
  snap.fd = src;
  snprintf(snap.name, sizeof(snap.name), "root");
  if (ioctl(parent, BTRFS_IOC_SNAP_CREATE, &snap) < 0)
    return fail("snapshot root");
  close(src);
  close(parent);

  if (umount2(mnt, MNT_DETACH) < 0) return fail("umount");
  return 0;
}
