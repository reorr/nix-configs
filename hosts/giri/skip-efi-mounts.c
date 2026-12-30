/* Intercept PID 1's slow cold pstore/efivarfs mounts; mount-efi-late.service
 * mounts them after boot with the preload inactive (PID != 1). */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <sys/mount.h>
#include <unistd.h>

static int (*real_mount)(const char *, const char *, const char *,
                         unsigned long, const void *);

int mount(const char *source, const char *target, const char *filesystemtype,
          unsigned long mountflags, const void *data)
{
    if (!real_mount)
        real_mount = (int (*)(const char *, const char *, const char *,
                              unsigned long, const void *))dlsym(RTLD_NEXT, "mount");
    if (!real_mount)
        return -1;
    if (getpid() == 1 && filesystemtype &&
        (strcmp(filesystemtype, "pstore") == 0 ||
         strcmp(filesystemtype, "efivarfs") == 0))
        return 0;
    return real_mount(source, target, filesystemtype, mountflags, data);
}
