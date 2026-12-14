// Exercise the actual Security.framework ACL on a throwaway keychain.
// The login keychain and the user's search list are never queried.
#include "../protection_darwin.h"
#include <stdio.h>

// createLocked saves an item whose access list trusts no app, using the same
// restrictRead rewrite that outbuild profile protect applies.
static OSStatus createLocked(SecKeychainRef ring, const char *service, const char *name, const char *data) {
    CFStringRef label = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    if (!label) return errSecParam;
    SecAccessRef access = NULL;
    OSStatus rc = SecAccessCreate(label, NULL, &access);
    int secure = 0;
    if (rc == errSecSuccess) rc = restrictRead(access, label, 1, &secure);
    if (rc == errSecSuccess) rc = restrictRead(access, label, 0, &secure);
    if (rc == errSecSuccess && !secure) rc = errSecInvalidACL;
    if (rc == errSecSuccess) {
        SecKeychainAttribute attrs[] = {
            { kSecServiceItemAttr, (UInt32)strlen(service), (void *)service },
            { kSecAccountItemAttr, (UInt32)strlen(name), (void *)name }
        };
        SecKeychainAttributeList list = {2, attrs};
        rc = SecKeychainItemCreateFromContent(kSecGenericPasswordItemClass, &list, (UInt32)strlen(data), data, ring, access, NULL);
    }
    if (access) CFRelease(access);
    CFRelease(label);
    return rc;
}

static int readable(SecKeychainRef ring, const char *name, OSStatus *read) {
    UInt32 length = 0;
    void *data = NULL;
    *read = SecKeychainFindGenericPassword(ring, 4, "test", (UInt32)strlen(name), name, &length, &data, NULL);
    if (data) SecKeychainItemFreeContent(NULL, data);
    return *read == errSecSuccess;
}

int main(int argc, char **argv) {
    if (argc != 2 || SecKeychainSetUserInteractionAllowed(false)) return 1;
    SecKeychainRef ring = NULL;
    if (SecKeychainCreate(argv[1], 9, "test-only", false, NULL, &ring)) return 1;
    int ok = 1;
    OSStatus read = 0;
    int secure = 0;

    // A locked item is reported as protected and refuses silent reads.
    OSStatus create = createLocked(ring, "test", "locked", "fake");
    OSStatus check = checkAccess(ring, "test", "locked", 0, &secure);
    if (create || check || !secure || readable(ring, "locked", &read) ||
        (read != errSecAuthFailed && read != errSecInteractionNotAllowed)) {
        fprintf(stderr, "locked: create %d check %d secure %d read %d\n", create, check, secure, read);
        ok = 0;
    }

    // An item saved the ordinary way trusts the app that created it, so it
    // is readable without a prompt and is reported as unprotected. Updating
    // it in place keeps that access list. Protecting an existing item is not
    // exercised here: macOS always asks the person at the Mac to confirm an
    // access change on an existing item, the step profile protect relies on.
    OSStatus add = SecKeychainAddGenericPassword(ring, 4, "test", 4, "open", 4, "fake", NULL);
    OSStatus update = updatePrimary(ring, "test", "open", "next", 4);
    check = checkAccess(ring, "test", "open", 0, &secure);
    if (add || update || check || secure || !readable(ring, "open", &read)) {
        fprintf(stderr, "open: add %d update %d check %d secure %d read %d\n", add, update, check, secure, read);
        ok = 0;
    }

    // A missing item is reported so the caller can create it normally.
    OSStatus missing = updatePrimary(ring, "test", "absent", "fake", 4);
    if (missing != errSecItemNotFound) {
        fprintf(stderr, "absent: update %d\n", missing);
        ok = 0;
    }

    if (SecKeychainDelete(ring)) return 1;
    return !ok;
}
