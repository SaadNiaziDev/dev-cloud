#import "SettingsVault.h"
#import "SettingsFiles.h"
#import <CommonCrypto/CommonCrypto.h>
#import <Security/Security.h>

const NSUInteger SettingsVaultIterations = 600000;
const NSUInteger SettingsVaultMinimumPasswordLength = 10;
static NSString *const KeychainService = @"dev.devcloud.settings-password";
// Base64url of at most SettingsTotalMaxBytes of files, JSON and padding.
static const NSUInteger MaxCiphertextCharacters = 700 * 1024;

static NSError *Failure(NSString *message) {
    return [NSError errorWithDomain:@"DevCloudVault" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSString *Base64URL(NSData *data) {
    NSString *text = [data base64EncodedStringWithOptions:0];
    text = [[text stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [text stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

static NSData *FromBase64URL(id value, NSUInteger maxCharacters) {
    if (![value isKindOfClass:NSString.class] || [value length] > maxCharacters ||
        [value rangeOfString:@"^[A-Za-z0-9_-]*$" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
    NSString *text = [[value stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (text.length % 4) text = [text stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:text options:0];
}

static NSData *Random(NSUInteger length) {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    return SecRandomCopyBytes(kSecRandomDefault, length, data.mutableBytes) == errSecSuccess ? data : nil;
}

// 32 bytes for AES, then 32 for HMAC.
static NSData *DeriveKeys(NSString *password, NSData *salt, NSUInteger rounds) {
    NSData *secret = [password dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *keys = [NSMutableData dataWithLength:64];
    int status = CCKeyDerivationPBKDF(kCCPBKDF2, secret.bytes, secret.length, salt.bytes, salt.length,
                                      kCCPRFHmacAlgSHA256, (unsigned)rounds, keys.mutableBytes, keys.length);
    return status == kCCSuccess ? keys : nil;
}

static NSData *Authenticator(NSData *keys, NSData *salt, NSUInteger rounds, NSData *iv, NSData *ciphertext) {
    NSMutableData *message = [[@"devcloud-settings-v1" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    uint32_t big = CFSwapInt32HostToBig((uint32_t)rounds);
    [message appendData:salt];
    [message appendBytes:&big length:sizeof big];
    [message appendData:iv];
    [message appendData:ciphertext];
    NSMutableData *mac = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, (const uint8_t *)keys.bytes + 32, 32, message.bytes, message.length, mac.mutableBytes);
    return mac;
}

static NSData *Crypt(CCOperation operation, NSData *keys, NSData *iv, NSData *input) {
    NSMutableData *output = [NSMutableData dataWithLength:input.length + kCCBlockSizeAES128];
    size_t moved = 0;
    CCCryptorStatus status = CCCrypt(operation, kCCAlgorithmAES, kCCOptionPKCS7Padding, keys.bytes, kCCKeySizeAES256, iv.bytes,
                                     input.bytes, input.length, output.mutableBytes, output.length, &moved);
    if (status != kCCSuccess) return nil;
    output.length = moved;
    return output;
}

BOOL SettingsVaultWellFormed(id vault) {
    if (![vault isKindOfClass:NSDictionary.class] || [vault count] != 7) return NO;
    NSNumber *rounds = vault[@"iterations"];
    return [vault[@"version"] isEqual:@1] && [vault[@"kdf"] isEqual:@"pbkdf2-sha256"] && [rounds isKindOfClass:NSNumber.class] &&
        rounds.unsignedIntegerValue >= SettingsVaultIterations && rounds.unsignedIntegerValue <= 10000000 &&
        [FromBase64URL(vault[@"salt"], 22) length] == 16 && [FromBase64URL(vault[@"iv"], 22) length] == 16 &&
        [FromBase64URL(vault[@"mac"], 43) length] == 32 && [FromBase64URL(vault[@"ciphertext"], MaxCiphertextCharacters) length] >= 16;
}

NSDictionary *SettingsVaultSeal(NSArray<NSDictionary *> *entries, NSString *password, NSError **error) {
    if (password.length < SettingsVaultMinimumPasswordLength) { if (error) *error = Failure(@"Use a password of at least 10 characters."); return nil; }
    NSArray *valid = SettingsValidatedEntries(entries);
    if (!valid.count) { if (error) *error = Failure(@"There are no settings files to back up."); return nil; }
    NSMutableArray *files = [NSMutableArray array];
    for (NSDictionary *entry in valid) [files addObject:@{@"app": entry[@"app"], @"path": entry[@"path"], @"content": Base64URL(entry[@"content"])}];
    NSData *plaintext = [NSJSONSerialization dataWithJSONObject:@{@"files": files} options:NSJSONWritingSortedKeys error:error];
    NSData *salt = Random(16), *iv = Random(16);
    NSData *keys = salt ? DeriveKeys(password, salt, SettingsVaultIterations) : nil;
    NSData *ciphertext = plaintext && keys && iv ? Crypt(kCCEncrypt, keys, iv, plaintext) : nil;
    if (!ciphertext) { if (error && !*error) *error = Failure(@"Settings couldn’t be encrypted."); return nil; }
    return @{@"version": @1, @"kdf": @"pbkdf2-sha256", @"iterations": @(SettingsVaultIterations), @"salt": Base64URL(salt), @"iv": Base64URL(iv),
             @"ciphertext": Base64URL(ciphertext), @"mac": Base64URL(Authenticator(keys, salt, SettingsVaultIterations, iv, ciphertext))};
}

NSArray<NSDictionary *> *SettingsVaultOpen(NSDictionary *vault, NSString *password, NSError **error) {
    NSError *wrong = Failure(@"Wrong password, or the settings in this backup are damaged.");
    if (!SettingsVaultWellFormed(vault) || !password.length) { if (error) *error = wrong; return nil; }
    NSUInteger rounds = [vault[@"iterations"] unsignedIntegerValue];
    NSData *salt = FromBase64URL(vault[@"salt"], 22), *iv = FromBase64URL(vault[@"iv"], 22);
    NSData *ciphertext = FromBase64URL(vault[@"ciphertext"], MaxCiphertextCharacters), *mac = FromBase64URL(vault[@"mac"], 43);
    NSData *keys = DeriveKeys(password, salt, rounds);
    NSData *expected = keys ? Authenticator(keys, salt, rounds, iv, ciphertext) : nil;
    // Compare every byte so timing doesn't reveal how much matched.
    uint8_t difference = expected.length == mac.length ? 0 : 1;
    for (NSUInteger i = 0; i < MIN(expected.length, mac.length); i++) difference |= ((const uint8_t *)expected.bytes)[i] ^ ((const uint8_t *)mac.bytes)[i];
    NSData *plaintext = difference == 0 ? Crypt(kCCDecrypt, keys, iv, ciphertext) : nil;
    NSDictionary *payload = plaintext ? [NSJSONSerialization JSONObjectWithData:plaintext options:0 error:nil] : nil;
    if (![payload isKindOfClass:NSDictionary.class] || ![payload[@"files"] isKindOfClass:NSArray.class]) { if (error) *error = wrong; return nil; }
    NSMutableArray *entries = [NSMutableArray array];
    for (NSDictionary *file in payload[@"files"]) {
        NSData *content = [file isKindOfClass:NSDictionary.class] ? FromBase64URL(file[@"content"], (SettingsFileMaxBytes * 4 + 2) / 3) : nil;
        if (!content) { if (error) *error = wrong; return nil; }
        [entries addObject:@{@"app": file[@"app"] ?: @"", @"path": file[@"path"] ?: @"", @"content": content}];
    }
    NSArray *valid = SettingsValidatedEntries(entries);
    if (!valid) { if (error) *error = Failure(@"The settings in this backup aren’t safe to restore."); return nil; }
    return valid;
}

#pragma mark Keychain

static NSDictionary *Query(void) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword, (__bridge id)kSecAttrService: KeychainService,
             (__bridge id)kSecAttrAccount: @"settings"};
}

NSString *SettingsVaultStoredPassword(void) {
    NSMutableDictionary *query = [Query() mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

BOOL SettingsVaultStorePassword(NSString *password, NSError **error) {
    if (password.length < SettingsVaultMinimumPasswordLength) { if (error) *error = Failure(@"Use a password of at least 10 characters."); return NO; }
    NSData *data = [password dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) { if (error) *error = Failure(@"This password can’t be stored."); return NO; }
    NSDictionary *values = @{(__bridge id)kSecValueData: data};
    NSDictionary *query = Query();
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)values);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:values];
        item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    if (status != errSecSuccess && error) *error = Failure(@"Keychain didn’t save the settings password.");
    return status == errSecSuccess;
}

void SettingsVaultForgetPassword(void) { SecItemDelete((__bridge CFDictionaryRef)Query()); }
