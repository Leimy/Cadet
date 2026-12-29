// Apple launch adapter. The login Keychain holds an independent volume
// unlock value, never a Station's private X25519 key. No CLI export.
#import <Security/Security.h>
static BOOL createVolume,fixtureVolume,unlockRequested,unlockSent;
static void volumeUnlock(uint8_t out[32]) {
    if (fixtureVolume) { memset(out,0xa5,32); return; }
    NSDictionary *name=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:@"com.leimy.cadet.station.volume.v1",
        (__bridge id)kSecAttrAccount:@"Local identity Space"};
    NSMutableDictionary *find=[name mutableCopy];
    find[(__bridge id)kSecReturnData]=@YES;
    CFTypeRef found=NULL;
    OSStatus result=SecItemCopyMatching((__bridge CFDictionaryRef)find,&found);
    if (result==errSecItemNotFound && createVolume) {
        arc4random_buf(out,32);
        NSMutableDictionary *item=[name mutableCopy];
        item[(__bridge id)kSecValueData]=[NSData dataWithBytes:out length:32];
        result=SecItemAdd((__bridge CFDictionaryRef)item,NULL);
        if (result==errSecSuccess) return;
    }
    NSData *data=CFBridgingRelease(found);
    if (result!=errSecSuccess || data.length!=32) {
        fprintf(stderr,"Cannot unlock Station identity Space (Keychain status %d).\n",(int)result);
        exit(1);
    }
    memcpy(out,data.bytes,32);
}
