#include <errno.h>
#include <linux/keyctl.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef KEYCTL_JOIN_SESSION_KEYRING
#define KEYCTL_JOIN_SESSION_KEYRING 1
#endif

int main(int, char** argv) {
    // KeyUtil searches for a child keyring named "fscrypt" under the process'
    // session keyring. Joining a session named "fscrypt" would not satisfy that
    // lookup, so create a fresh session first and then add the child keyring.
    long session_id =
            syscall(__NR_keyctl, KEYCTL_JOIN_SESSION_KEYRING, (const char*)NULL);
    if (session_id < 0) {
        perror("agate_recovery_keyring_launcher: create session keyring");
        return 1;
    }

    long keyring_id =
            syscall(__NR_add_key, "keyring", "fscrypt", NULL, 0,
                    KEY_SPEC_SESSION_KEYRING);
    if (keyring_id < 0) {
        perror("agate_recovery_keyring_launcher: add fscrypt keyring");
        return 1;
    }

    argv[0] = (char*)"/system/bin/recovery";
    execv(argv[0], argv);
    perror("agate_recovery_keyring_launcher: exec recovery");
    return 127;
}
