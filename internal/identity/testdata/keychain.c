// Exercise the actual Security.framework ACL on a throwaway keychain.
// The login keychain and the user's search list are never queried.
#include "../protection_darwin.h"
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 2 || SecKeychainSetUserInteractionAllowed(false)) return 1;
    SecKeychainRef ring = NULL;
    if (SecKeychainCreate(argv[1], 9, "test-only", false, NULL, &ring)) return 1;
    int ok = 1;
    for (int i = 0; i < 2; i++) {
        int secure = 0;
        OSStatus write = writePrimary(ring, "test", "one", i ? "next" : "fake", 4);
        OSStatus check = checkAccess(ring, "test", "one", 0, &secure);
        UInt32 length = 0;
        void *data = NULL;
        OSStatus read = SecKeychainFindGenericPassword(ring, 4, "test", 3, "one", &length, &data, NULL);
        if (data) SecKeychainItemFreeContent(NULL, data);
        if (write || check || !secure || (read != errSecAuthFailed && read != errSecInteractionNotAllowed)) {
            fprintf(stderr, "iteration %d: write %d check %d secure %d read %d\n", i, write, check, secure, read);
            ok = 0;
        }
    }
    // An item saved the ordinary way trusts the app that created it, so it
    // is readable without a prompt and must be reported as unprotected.
    // Protecting an existing item is not exercised here: macOS always asks
    // the person at the Mac to confirm an access change on an existing item,
    // which is the authorization step outbuild profile protect relies on.
    if (SecKeychainAddGenericPassword(ring, 4, "test", 3, "old", 4, "fake", NULL)) {
        fprintf(stderr, "add readable item failed\n");
        ok = 0;
    } else {
        int secure = 1;
        UInt32 length = 0;
        void *data = NULL;
        OSStatus check = checkAccess(ring, "test", "old", 0, &secure);
        OSStatus silent = SecKeychainFindGenericPassword(ring, 4, "test", 3, "old", &length, &data, NULL);
        if (data) SecKeychainItemFreeContent(NULL, data);
        if (check || secure || silent) {
            fprintf(stderr, "readable item: check %d secure %d read %d\n", check, secure, silent);
            ok = 0;
        }
    }
    if (SecKeychainDelete(ring)) return 1;
    return !ok;
}
