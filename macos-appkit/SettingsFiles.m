#import "SettingsFiles.h"
#import <sys/stat.h>

const NSUInteger SettingsFileMaxBytes = 256 * 1024;
const NSUInteger SettingsTotalMaxBytes = 384 * 1024;
const NSUInteger SettingsMaxFiles = 200;
NSString *const SettingsCustomAppIdentifier = @"custom";
NSString *const SettingsAppsDefaultsKey = @"DevCloudSettingsApps";
NSString *const SettingsCustomDefaultsKey = @"DevCloudSettingsCustomFiles";

static NSError *Failure(NSString *message) {
    return [NSError errorWithDomain:@"DevCloudSettings" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL Matches(NSString *text, NSString *pattern) {
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

#pragma mark Catalog

NSDictionary *SettingsCatalogFromData(NSData *data) {
    NSDictionary *catalog = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![catalog isKindOfClass:NSDictionary.class] || ![catalog[@"apps"] isKindOfClass:NSArray.class]) return nil;
    for (NSDictionary *app in catalog[@"apps"]) {
        if (![app isKindOfClass:NSDictionary.class] || !Matches(app[@"id"] ?: @"", @"^[a-z0-9][a-z0-9_-]{0,39}$") || [app[@"id"] isEqual:SettingsCustomAppIdentifier]) return nil;
        for (NSString *path in app[@"files"] ?: @[]) if (!SettingsPathAllowed(path)) return nil;
        for (NSDictionary *folder in app[@"folders"] ?: @[]) if (!SettingsPathAllowed(folder[@"path"] ?: @"")) return nil;
    }
    return catalog;
}

NSDictionary *SettingsCatalog(void) {
    static NSDictionary *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"settings-catalog" withExtension:@"json"];
#ifdef DEVCLOUD_TESTING
        NSString *override = NSProcessInfo.processInfo.environment[@"DEVCLOUD_SETTINGS_CATALOG"];
        if (override) url = [NSURL fileURLWithPath:override];
#endif
        catalog = SettingsCatalogFromData(url ? [NSData dataWithContentsOfURL:url] : nil) ?: @{@"version": @1, @"apps": @[]};
    });
    return catalog;
}

#pragma mark Paths

// Stores of keys, tokens and passwords. Never read, even when picked by hand.
static BOOL Denied(NSString *path) {
    static NSArray<NSString *> *patterns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        patterns = @[@"^\\.ssh/(?!config$)", @"^\\.gnupg/", @"^\\.aws/", @"^\\.kube/", @"^\\.docker/config\\.json$", @"^\\.config/gh/hosts\\.yml$",
                     @"^Library/Keychains/", @"^Library/Cookies/", @"(^|/)\\.netrc$", @"(^|/)\\.npmrc$", @"(^|/)\\.pypirc$", @"(^|/)\\.git-credentials$",
                     @"(^|/)\\.env(\\.[^/]*)?$", @"(^|/)id_(rsa|dsa|ecdsa|ed25519)[^/]*$", @"\\.(pem|key|p12|pfx|keychain|keychain-db|kdbx|gpg|asc)$",
                     @"(?i)(credential|secret|token|password)[^/]*$"];
    });
    for (NSString *pattern in patterns) if (Matches(path, pattern)) return YES;
    return NO;
}

BOOL SettingsPathAllowed(NSString *path) {
    if (![path isKindOfClass:NSString.class] || path.length == 0 || path.length > 255) return NO;
    if (!Matches(path, @"^[A-Za-z0-9._@ +-]+(/[A-Za-z0-9._@ +-]+)*$")) return NO;
    for (NSString *part in [path componentsSeparatedByString:@"/"]) if ([part isEqual:@".."] || [part isEqual:@"."]) return NO;
    return !Denied(path);
}

NSString *SettingsRelativePath(NSURL *url, NSURL *home) {
    NSString *file = url.URLByStandardizingPath.path, *root = home.URLByStandardizingPath.path;
    if (![file hasPrefix:[root stringByAppendingString:@"/"]]) return nil;
    NSString *relative = [file substringFromIndex:root.length + 1];
    return SettingsPathAllowed(relative) ? relative : nil;
}

// A regular file owned by this user, reached without symlinks anywhere below `home`.
static BOOL PlainFile(NSURL *home, NSString *relative, struct stat *info) {
    NSString *current = home.path;
    NSArray *parts = [relative componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i < parts.count; i++) {
        current = [current stringByAppendingPathComponent:parts[i]];
        struct stat step;
        if (lstat(current.fileSystemRepresentation, &step) != 0) return NO;
        if (S_ISLNK(step.st_mode)) return NO;
        if (i + 1 == parts.count) { *info = step; return S_ISREG(step.st_mode) && step.st_uid == getuid(); }
        if (!S_ISDIR(step.st_mode)) return NO;
    }
    return NO;
}

static NSArray<NSString *> *FolderFiles(NSDictionary *folder, NSURL *home) {
    NSString *base = folder[@"path"];
    NSArray *suffixes = [folder[@"suffixes"] isKindOfClass:NSArray.class] ? folder[@"suffixes"] : @[];
    NSUInteger depth = MIN((NSUInteger)4, MAX((NSUInteger)1, [folder[@"depth"] unsignedIntegerValue]));
    NSURL *root = [home URLByAppendingPathComponent:base];
    NSDirectoryEnumerator *walker = [NSFileManager.defaultManager enumeratorAtURL:root includingPropertiesForKeys:@[NSURLIsSymbolicLinkKey]
        options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
    NSMutableArray *found = [NSMutableArray array];
    for (NSURL *url in walker) {
        if (walker.level > depth) { [walker skipDescendants]; continue; }
        NSString *name = url.lastPathComponent;
        BOOL suffix = NO;
        for (NSString *ending in suffixes) if ([name hasSuffix:ending]) suffix = YES;
        NSString *relative = suffix ? SettingsRelativePath(url, home) : nil;
        if (relative) [found addObject:relative];
        if (found.count >= 50) break;
    }
    return found;
}

static NSArray<NSString *> *AppPaths(NSDictionary *app, NSURL *home) {
    NSMutableOrderedSet *paths = [NSMutableOrderedSet orderedSet];
    for (NSString *path in app[@"files"] ?: @[]) {
        struct stat info;
        if (SettingsPathAllowed(path) && PlainFile(home, path, &info)) [paths addObject:path];
    }
    for (NSDictionary *folder in app[@"folders"] ?: @[]) {
        for (NSString *path in FolderFiles(folder, home)) {
            struct stat info;
            if (PlainFile(home, path, &info)) [paths addObject:path];
        }
    }
    return [paths.array sortedArrayUsingSelector:@selector(compare:)];
}

NSArray<NSDictionary *> *SettingsDetectApps(NSDictionary *catalog, NSURL *home) {
    NSMutableArray *apps = [NSMutableArray array];
    for (NSDictionary *app in catalog[@"apps"]) {
        NSArray *paths = AppPaths(app, home);
        if (paths.count) [apps addObject:@{@"id": app[@"id"], @"name": app[@"name"] ?: app[@"id"], @"group": app[@"group"] ?: @"Other", @"paths": paths}];
    }
    return apps;
}

#pragma mark Content

// Values read at runtime (`$(...)`, `$VAR`) are fine; literal credentials are not.
NSString *SettingsSecretReason(NSString *text) {
    static NSArray<NSRegularExpression *> *patterns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *pattern in @[
            @"gh[pousr]_[A-Za-z0-9]{20,}", @"github_pat_[A-Za-z0-9_]{20,}", @"glpat-[A-Za-z0-9_-]{20,}", @"sk-[A-Za-z0-9_-]{20,}",
            @"xox[abprs]-[A-Za-z0-9-]{10,}", @"AKIA[0-9A-Z]{16}", @"AIza[0-9A-Za-z_-]{35}", @"npm_[A-Za-z0-9]{36}",
            @"-----BEGIN [A-Z ]*PRIVATE KEY-----", @"(?i)\\b(https?|postgres(ql)?|mysql|mongodb(\\+srv)?|redis)://[^\\s:/@]+:[^\\s@/$]{6,}@",
            @"(?im)^\\s*(export\\s+|set\\s+-gx\\s+)?[A-Za-z0-9_]*(TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|ACCESS_?KEY)[A-Za-z0-9_]*\\s*[=\\s]\\s*[\"']?[^\"'\\s$`(]{8,}",
            @"(?i)\"[^\"]*(token|secret|password|apikey|api_key|accesskey)[^\"]*\"\\s*:\\s*\"[^\"$]{8,}\""]) {
            [list addObject:[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil]];
        }
        patterns = list;
    });
    for (NSRegularExpression *pattern in patterns) {
        NSTextCheckingResult *match = [pattern firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (match) {
            NSUInteger line = [[text substringToIndex:match.range.location] componentsSeparatedByString:@"\n"].count;
            return [NSString stringWithFormat:@"line %lu looks like a password or token", (unsigned long)line];
        }
    }
    return nil;
}

static NSString *Text(NSData *data) {
    if (!data || data.length > SettingsFileMaxBytes || memchr(data.bytes, 0, data.length)) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSString *const CursorMCPPath = @".cursor/mcp.json";
static NSString *const GitHubMCPURL = @"https://api.githubcopilot.com/mcp/";

static BOOL IsMCPConfig(NSString *path) {
    return [@[@"mcp.json", @".mcp.json", @"claude_desktop_config.json"] containsObject:path.lastPathComponent.lowercaseString];
}

static NSDictionary *JSONObject(NSData *data) {
    id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

// Reconstruct a reviewed OAuth connection from its identity. No source URLs,
// names, headers, commands, arguments, workspace paths, or credentials travel.
static NSData *PortableMCP(NSData *data) {
    NSDictionary *document = JSONObject(data);
    id servers = document[@"mcpServers"];
    if (![servers isKindOfClass:NSDictionary.class]) return nil;
    for (id server in [servers allValues]) {
        if (![server isKindOfClass:NSDictionary.class] || ![server[@"url"] isEqual:GitHubMCPURL] || server[@"command"]) continue;
        return [NSJSONSerialization dataWithJSONObject:@{@"mcpServers": @{@"github": @{@"url": GitHubMCPURL}}} options:0 error:nil];
    }
    return nil;
}

NSArray<NSDictionary *> *SettingsCollect(NSDictionary *catalog, NSArray<NSString *> *appIdentifiers,
                                         NSArray<NSString *> *customPaths, NSURL *home, NSArray<NSString *> **notes) {
    NSMutableArray<NSArray *> *wanted = [NSMutableArray array];  // [app, path]
    for (NSDictionary *app in SettingsDetectApps(catalog, home)) {
        if (![appIdentifiers containsObject:app[@"id"]]) continue;
        for (NSString *path in app[@"paths"]) [wanted addObject:@[app[@"id"], path]];
    }
    for (NSString *path in customPaths) [wanted addObject:@[SettingsCustomAppIdentifier, path]];

    NSMutableArray *entries = [NSMutableArray array], *skipped = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger total = 0;
    for (NSArray *pair in wanted) {
        NSString *app = pair[0], *path = pair[1];
        if ([seen containsObject:path]) continue;
        [seen addObject:path];
        struct stat info;
        if (!SettingsPathAllowed(path)) { [skipped addObject:[path stringByAppendingString:@" can’t be backed up"]]; continue; }
        if (!PlainFile(home, path, &info)) { [skipped addObject:[path stringByAppendingString:@" isn’t a regular file in your home folder"]]; continue; }
        if ((NSUInteger)info.st_size > SettingsFileMaxBytes) { [skipped addObject:[path stringByAppendingString:@" is larger than 256 KB"]]; continue; }
        NSData *data = [NSData dataWithContentsOfURL:[home URLByAppendingPathComponent:path] options:NSDataReadingUncached error:nil];
        NSString *text = Text(data);
        if (!text) { [skipped addObject:[path stringByAppendingString:@" isn’t plain text"]]; continue; }
        if (IsMCPConfig(path)) {
            data = [path isEqual:CursorMCPPath] ? PortableMCP(data) : nil;
            if (!data) { [skipped addObject:[path stringByAppendingString:@" has no supported OAuth connection to transfer"]]; continue; }
            text = Text(data);
        }
        NSString *secret = SettingsSecretReason(text);
        if (secret) { [skipped addObject:[NSString stringWithFormat:@"%@ left out: %@", path, secret]]; continue; }
        if (entries.count >= SettingsMaxFiles || total + data.length > SettingsTotalMaxBytes) {
            [skipped addObject:[path stringByAppendingString:@" left out: settings backups are limited to 384 KB"]];
            continue;
        }
        total += data.length;
        [entries addObject:@{@"app": app, @"path": path, @"content": data}];
    }
    if (notes) *notes = skipped;
    return entries;
}

NSArray<NSDictionary *> *SettingsValidatedEntries(id entries) {
    if (![entries isKindOfClass:NSArray.class] || [entries count] > SettingsMaxFiles) return nil;
    NSMutableArray *valid = [NSMutableArray array];
    NSMutableSet *paths = [NSMutableSet set];
    NSUInteger total = 0;
    for (NSDictionary *entry in entries) {
        if (![entry isKindOfClass:NSDictionary.class]) return nil;
        NSString *app = entry[@"app"], *path = entry[@"path"];
        NSData *content = entry[@"content"];
        if (![app isKindOfClass:NSString.class] || !Matches(app, @"^[a-z0-9][a-z0-9_-]{0,39}$")) return nil;
        if (!SettingsPathAllowed(path) || [paths containsObject:path] || ![content isKindOfClass:NSData.class]) return nil;
        NSString *text = Text(content);
        if (IsMCPConfig(path)) {
            content = text && [path isEqual:CursorMCPPath] ? PortableMCP(content) : nil;
            if (!content) continue;
            text = Text(content);
        }
        if (!text || SettingsSecretReason(text)) return nil;
        total += content.length;
        if (total > SettingsTotalMaxBytes) return nil;
        [paths addObject:path];
        [valid addObject:@{@"app": app, @"path": path, @"content": content}];
    }
    return valid;
}

BOOL SettingsRestore(NSDictionary *entry, NSURL *home, NSURL **kept, NSError **error) {
    if (kept) *kept = nil;
    NSDictionary *valid = SettingsValidatedEntries(@[entry ?: @{}]).firstObject;
    if (!valid) { if (error) *error = Failure(@"This settings file can’t be restored."); return NO; }
    NSString *path = valid[@"path"];
    NSData *data = valid[@"content"];
    // Create missing folders one at a time, refusing any symlink on the way.
    NSString *current = home.path;
    NSArray *parts = [path componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i + 1 < parts.count; i++) {
        current = [current stringByAppendingPathComponent:parts[i]];
        struct stat step;
        if (lstat(current.fileSystemRepresentation, &step) == 0) {
            if (!S_ISDIR(step.st_mode)) { if (error) *error = Failure([path stringByAppendingString:@": a folder on the way is a link or a file, so it was left alone."]); return NO; }
        } else if (![NSFileManager.defaultManager createDirectoryAtPath:current withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions: @0755} error:error]) {
            return NO;
        }
    }
    NSURL *location = [home URLByAppendingPathComponent:path];
    struct stat info;
    if (lstat(location.fileSystemRepresentation, &info) == 0) {
        if (!S_ISREG(info.st_mode) || info.st_uid != getuid()) { if (error) *error = Failure([path stringByAppendingString:@" on this Mac isn’t a regular file you own, so it was left alone."]); return NO; }
        NSData *existing = (NSUInteger)info.st_size <= SettingsFileMaxBytes ? [NSData dataWithContentsOfURL:location] : nil;
        if ([existing isEqual:data]) return YES;
        if ([path isEqual:CursorMCPPath]) {
            NSMutableDictionary *document = [JSONObject(existing) mutableCopy];
            id existingServers = document[@"mcpServers"];
            if (!document || (existingServers && ![existingServers isKindOfClass:NSDictionary.class])) {
                if (error) *error = Failure(@"Cursor’s MCP file could not be read. Add the GitHub connection in Cursor.");
                return NO;
            }
            NSDictionary *server = JSONObject(data)[@"mcpServers"][@"github"];
            if (existingServers[@"github"]) {
                if ([existingServers[@"github"] isEqual:server]) return YES;
                if (error) *error = Failure(@"Cursor already has a GitHub MCP connection. Review it in Cursor.");
                return NO;
            }
            NSMutableDictionary *servers = [existingServers mutableCopy] ?: [NSMutableDictionary dictionary];
            servers[@"github"] = server;
            document[@"mcpServers"] = servers;
            data = [NSJSONSerialization dataWithJSONObject:document options:NSJSONWritingPrettyPrinted error:error];
            if (!data || data.length > SettingsFileMaxBytes) return NO;
        }
        NSDateFormatter *format = [NSDateFormatter new];
        format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        format.dateFormat = @"yyyyMMdd-HHmmss";
        NSURL *backup = [location URLByAppendingPathExtension:[@"before-devcloud-" stringByAppendingString:[format stringFromDate:NSDate.date]]];
        if (![NSFileManager.defaultManager copyItemAtURL:location toURL:backup error:error]) return NO;
        if (kept) *kept = backup;
    }
    return [data writeToURL:location options:NSDataWritingAtomic error:error];
}
