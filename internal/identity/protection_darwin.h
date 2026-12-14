#include <Security/Security.h>
#include <stdlib.h>
#include <string.h>

static OSStatus restrictRead(SecAccessRef access, CFStringRef label, int apply, int *secure) {
    *secure = 0;
    CFArrayRef entries = NULL;
    OSStatus listStatus = SecAccessCopyACLList(access, &entries);
    if (listStatus != errSecSuccess) return listStatus;
    if (!entries) return errSecInvalidACL;
    CFArrayRef none = CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    if (!none) { CFRelease(entries); return errSecAllocate; }
    int count = 0, insecure = 0;
    OSStatus rc = errSecSuccess;
    for (CFIndex i=0; i<CFArrayGetCount(entries); i++) {
        SecACLRef entry = (SecACLRef)CFArrayGetValueAtIndex(entries, i);
        CFArrayRef rights = SecACLCopyAuthorizations(entry);
        if (!rights) { rc = errSecInvalidACL; break; }
        CFRange range = CFRangeMake(0, CFArrayGetCount(rights));
        int reads = CFArrayContainsValue(rights, range, kSecACLAuthorizationDecrypt)
                 || CFArrayContainsValue(rights, range, kSecACLAuthorizationAny);
        CFRelease(rights);
        if (!reads) continue;
        count++;
        CFArrayRef trusted = NULL;
        CFStringRef oldLabel = NULL;
        SecKeychainPromptSelector flags = 0;
        rc = SecACLCopyContents(entry, &trusted, &oldLabel, &flags);
        // macOS 10.13.1 and later ignore promptSelector for trust decisions.
        // The invariant is that no app has implicit access, even /usr/bin/security.
        if (rc == errSecSuccess && (!trusted || CFArrayGetCount(trusted) != 0)) {
            insecure++;
            // NULL permits every app. An empty list trusts no app silently.
            if (apply) rc = SecACLSetContents(entry, none, label, flags | kSecKeychainPromptRequirePassphase);
        }
        if (trusted) CFRelease(trusted);
        if (oldLabel) CFRelease(oldLabel);
        if (rc != errSecSuccess) break;
    }
    CFRelease(none);
    CFRelease(entries);
    if (rc != errSecSuccess) return rc;
    if (!count) return errSecInvalidACL;
    *secure = insecure == 0;
    return errSecSuccess;
}

// Replace the data of an existing item in place. Its access list, including
// any protection added by outbuild profile protect, is kept. A missing item
// returns errSecItemNotFound so the caller can create it the ordinary way.
static OSStatus updatePrimary(SecKeychainRef ring, const char *service, const char *name, const void *bytes, UInt32 size) {
    SecKeychainItemRef item = NULL;
    OSStatus rc = SecKeychainFindGenericPassword(ring, strlen(service),service,strlen(name),name,NULL,NULL,&item);
    if (rc != errSecSuccess) return rc;
    rc = SecKeychainItemModifyAttributesAndData(item,NULL,size,bytes);
    CFRelease(item);
    return rc;
}

static OSStatus checkAccess(SecKeychainRef ring, const char *service, const char *name, int apply, int *secure) {
    SecKeychainItemRef item = NULL;
    OSStatus rc = SecKeychainFindGenericPassword(ring, strlen(service),service,strlen(name),name,NULL,NULL,&item);
    if (rc != errSecSuccess) return rc;
    SecAccessRef access = NULL;
    rc = SecKeychainItemCopyAccess(item,&access);
    if (rc == errSecSuccess) {
        CFStringRef label = CFStringCreateWithCString(NULL,name,kCFStringEncodingUTF8);
        if (!label) rc = errSecParam;
        else {
            rc = restrictRead(access,label,apply,secure);
            CFRelease(label);
            if (rc == errSecSuccess && apply && !*secure) rc = SecKeychainItemSetAccess(item,access);
        }
        CFRelease(access);
    }
    CFRelease(item);
    return rc;
}
