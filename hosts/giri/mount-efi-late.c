/* Run after boot: mount the EFI/pstore filesystems skipped for PID1 and
 * preserve systemd's LoaderSystemToken lockdown + pstore archival. */
#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <linux/fs.h>

static int dir_nonempty(const char *path)
{
    DIR *d = opendir(path);
    if (!d)
        return 0;
    int n = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL)
        if (strcmp(de->d_name, ".") != 0 && strcmp(de->d_name, "..") != 0)
            n++;
    closedir(d);
    return n > 0;
}

int main(void)
{
    mkdir("/sys/fs/pstore", 0755);
    mkdir("/sys/firmware/efi/efivars", 0755);
    if (mount("pstore", "/sys/fs/pstore", "pstore",
              MS_NOSUID | MS_NOEXEC | MS_NODEV, NULL) < 0)
        perror("mount pstore");
    if (mount("efivarfs", "/sys/firmware/efi/efivars", "efivarfs",
              MS_NOSUID | MS_NOEXEC | MS_NODEV, NULL) < 0)
        perror("mount efivarfs");

    DIR *d = opendir("/sys/firmware/efi/efivars");
    if (d) {
        struct dirent *de;
        while ((de = readdir(d)) != NULL) {
            if (strncmp(de->d_name, "LoaderSystemToken-", 18) != 0)
                continue;
            char path[PATH_MAX];
            snprintf(path, sizeof(path), "/sys/firmware/efi/efivars/%s", de->d_name);
            int fd = open(path, O_RDONLY | O_CLOEXEC);
            if (fd >= 0) {
                int flags = 0;
                (void)ioctl(fd, FS_IOC_SETFLAGS, &flags);
                (void)fchmod(fd, 0600);
                close(fd);
            }
        }
        closedir(d);
    }

    if (dir_nonempty("/sys/fs/pstore")) {
        mkdir("/var/lib/systemd/pstore", 0755);
        char *argv[] = { (char *)PSTORE_BIN, NULL };
        execv(PSTORE_BIN, argv);
    }
    return 0;
}
