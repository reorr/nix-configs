/* Static /init wrapper: load skip-efi-mounts.so into PID1 so the slow cold
 * pstore/efivarfs mounts are deferred to mount-efi-late.service. */
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    (void)argc;
    setenv("LD_PRELOAD", SKIP_LIB, 1);
    execv(REAL_INIT, argv);
    return 127;
}
