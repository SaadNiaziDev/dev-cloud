#import <Foundation/Foundation.h>

// Settings files a backup can carry, chosen by the user per app or one file at a time.
// Paths are relative to the home folder. Each file is plain UTF-8 text of at most
// SettingsFileMaxBytes, read without following symlinks. Credentials are never read:
// a fixed deny list blocks key, token and password stores, and files that look like
// they contain a secret are left out with a reason.
extern const NSUInteger SettingsFileMaxBytes;
extern const NSUInteger SettingsTotalMaxBytes;
extern const NSUInteger SettingsMaxFiles;
extern NSString *const SettingsCustomAppIdentifier;  // "custom": files added with Add File…
extern NSString *const SettingsAppsDefaultsKey;      // chosen catalog app IDs; none by default
extern NSString *const SettingsCustomDefaultsKey;    // relative paths added with Add File…

// The bundled catalog: version and apps (id, name, group, files, folders).
NSDictionary *SettingsCatalog(void);
NSDictionary *SettingsCatalogFromData(NSData *data);

// Apps from `catalog` with at least one readable file under `home`: id, name, group,
// paths (existing relative paths, sorted).
NSArray<NSDictionary *> *SettingsDetectApps(NSDictionary *catalog, NSURL *home);

// A relative path that may be stored: no `..`, no leading `/`, plain characters, not denied.
BOOL SettingsPathAllowed(NSString *relativePath);
// `url` as a path relative to `home`, or nil when it is outside home or not allowed.
NSString *SettingsRelativePath(NSURL *url, NSURL *home);

// A short reason when `text` looks like it holds a credential, else nil.
NSString *SettingsSecretReason(NSString *text);

// Reads the chosen apps' files plus `customPaths` for a backup. Entries: app, path, content
// (NSData). `notes` explains each file left out. Limits: SettingsMaxFiles files and
// SettingsTotalMaxBytes in total.
NSArray<NSDictionary *> *SettingsCollect(NSDictionary *catalog, NSArray<NSString *> *appIdentifiers,
                                         NSArray<NSString *> *customPaths, NSURL *home, NSArray<NSString *> **notes);

// Checks entries decrypted from a backup; nil when any entry is malformed.
NSArray<NSDictionary *> *SettingsValidatedEntries(id entries);

// Writes one entry under `home`. A different existing file is kept beside it as
// `<name>.before-devcloud-<time>` (returned in `kept`). Never writes through a symlink
// or outside `home`.
BOOL SettingsRestore(NSDictionary *entry, NSURL *home, NSURL **kept, NSError **error);
