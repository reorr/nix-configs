/* Fast replacement for impermanence's per-directory bash/mkdir/chown/chmod
 * chains during initrd activation. Reads "target user group mode" lines. */
#define _GNU_SOURCE
#include <errno.h>
#include <grp.h>
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static int mkdir_p(const char *path, mode_t mode)
{
    char buf[PATH_MAX];
    size_t len = strlen(path);
    if (len == 0 || len >= sizeof(buf)) {
        fprintf(stderr, "persist-init: bad path: %s\n", path);
        return -1;
    }
    memcpy(buf, path, len + 1);
    for (char *p = buf + 1; *p; p++) {
        if (*p != '/')
            continue;
        *p = '\0';
        if (mkdir(buf, mode) < 0 && errno != EEXIST) {
            perror(buf);
            return -1;
        }
        *p = '/';
    }
    if (mkdir(buf, mode) < 0 && errno != EEXIST) {
        perror(buf);
        return -1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "usage: %s SPECS\n", argv[0]);
        return 2;
    }
    FILE *f = fopen(argv[1], "r");
    if (!f) {
        perror(argv[1]);
        return 1;
    }
    char line[PATH_MAX + 128];
    unsigned lineno = 0;
    while (fgets(line, sizeof(line), f)) {
        lineno++;
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '\0' || *p == '\n' || *p == '#')
            continue;
        char *target = strtok(p, " \t\r\n");
        char *user = strtok(NULL, " \t\r\n");
        char *group = strtok(NULL, " \t\r\n");
        char *mode_s = strtok(NULL, " \t\r\n");
        if (!target || !user || !group || !mode_s || target[0] != '/') {
            fprintf(stderr, "persist-init: bad spec at line %u\n", lineno);
            fclose(f);
            return 1;
        }
        mode_t mode = (mode_t)strtol(mode_s, NULL, 8);
        struct passwd *pw = getpwnam(user);
        struct group *gr = getgrnam(group);
        if (!pw || !gr) {
            fprintf(stderr, "persist-init: unknown owner %s:%s\n", user, group);
            fclose(f);
            return 1;
        }
        char real[PATH_MAX];
        int n = snprintf(real, sizeof(real), "/persist%s", target);
        if (n < 0 || (size_t)n >= sizeof(real)) {
            fprintf(stderr, "persist-init: path too long: %s\n", target);
            fclose(f);
            return 1;
        }

        struct stat st;
        if (lstat(real, &st) < 0) {
            if (errno != ENOENT) {
                perror(real);
                fclose(f);
                return 1;
            }
            if (mkdir_p(real, mode) < 0) {
                fclose(f);
                return 1;
            }
            if (chown(real, pw->pw_uid, gr->gr_gid) < 0) {
                perror(real);
                fclose(f);
                return 1;
            }
            if (chmod(real, mode) < 0) {
                perror(real);
                fclose(f);
                return 1;
            }
            printf("persist-init: created %s (owner %s:%s, mode %04o)\n",
                   real, user, group, (unsigned)mode);
        } else if (!S_ISDIR(st.st_mode)) {
            fprintf(stderr, "persist-init: %s is not a directory\n", real);
            fclose(f);
            return 1;
        }

        if (stat(real, &st) < 0) {
            perror(real);
            fclose(f);
            return 1;
        }
        if (mkdir_p(target, 0755) < 0) {
            fclose(f);
            return 1;
        }
        if (chown(target, st.st_uid, st.st_gid) < 0) {
            perror(target);
            fclose(f);
            return 1;
        }
        if (chmod(target, st.st_mode & 07777) < 0) {
            perror(target);
            fclose(f);
            return 1;
        }
    }
    fclose(f);
    return 0;
}
