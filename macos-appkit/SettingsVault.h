#import <Foundation/Foundation.h>

// Settings files sealed on this Mac with the user's password before they leave it.
// PBKDF2-HMAC-SHA256 (600,000 rounds, random salt) derives an AES-256-CBC key and a
// separate HMAC-SHA256 key; the HMAC covers every field (encrypt-then-MAC). The server
// only ever sees this dictionary: version, kdf, iterations, salt, iv, ciphertext, mac,
// all text as base64url. Without the password nobody, including DevCloud, can read it.
extern const NSUInteger SettingsVaultIterations;
extern const NSUInteger SettingsVaultMinimumPasswordLength;

// `entries` from SettingsCollect. Returns nil with `error` when the password is too short.
NSDictionary *SettingsVaultSeal(NSArray<NSDictionary *> *entries, NSString *password, NSError **error);
// Entries (app, path, content), or nil with "wrong password or damaged" in `error`.
NSArray<NSDictionary *> *SettingsVaultOpen(NSDictionary *vault, NSString *password, NSError **error);
// Shape and size only; it can't be read without the password.
BOOL SettingsVaultWellFormed(id vault);

// The password for sealing new backups, kept only in this Mac's Keychain.
NSString *SettingsVaultStoredPassword(void);
BOOL SettingsVaultStorePassword(NSString *password, NSError **error);
void SettingsVaultForgetPassword(void);
