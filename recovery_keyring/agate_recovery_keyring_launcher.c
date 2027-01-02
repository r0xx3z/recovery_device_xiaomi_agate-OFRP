#include <errno.h>
#include <linux/keyctl.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef KEYCTL_JOIN_SESSION_KEYRING
#define KEYCTL_JOIN_SESSION_KEYRING 1
#endif

int main(int, char** argv) {
    long keyring_id =
            syscall(__NR_keyctl, KEYCTL_JOIN_SESSION_KEYRING, "fscrypt");
    if (keyring_id < 0) {
        perror("agate_recovery_keyring_launcher: keyctl join fscrypt");
        return 1;
    }

    argv[0] = (char*)"/system/bin/recovery";
    execv(argv[0], argv);
    perror("agate_recovery_keyring_launcher: exec recovery");
    return 127;
}
