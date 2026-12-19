#import "SetupPorts.h"
#import <AppKit/AppKit.h>

static NSError *Failure(NSString *message) {
    return [NSError errorWithDomain:@"DevCloudSetup" code:3 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL SafeName(NSString *name) {
    return [name isKindOfClass:NSString.class] && name.length > 0 && name.length <= 80 &&
        [name rangeOfString:@"\\A[A-Za-z0-9][A-Za-z0-9._@+-]*\\z" options:NSRegularExpressionSearch].location != NSNotFound;
}

static BOOL SupportedPortName(NSString *name) {
    // The unversioned port installs MariaDB 5.5, even for backups of newer releases.
    return SafeName(name) && ![name.lowercaseString isEqual:@"mariadb"];
}

static NSString *Quote(NSString *value) {
    return [NSString stringWithFormat:@"'%@'", [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

#pragma mark Mapping

NSString *SetupPortNote(NSString *formula) {
    NSDictionary *notes = @{
        @"mariadb": @"Choose a compatible MariaDB version manually. The unversioned MacPorts package installs MariaDB 5.5.",
        @"mongodb-community": @"Install MongoDB from mongodb.com/try/download/community. MacPorts would compile it for hours.",
        @"nvm": @"nvm is a shell script, not a package. Install it from github.com/nvm-sh/nvm.",
    };
    return SafeName(formula) ? notes[formula] : nil;
}

NSArray<NSString *> *SetupPortCandidates(NSString *formula) {
    if (!SafeName(formula)) return @[];
    static NSDictionary<NSString *, NSArray *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"node": @[@"nodejs24", @"nodejs22", @"nodejs20"], @"python": @[@"python313", @"python312"],
            @"openjdk": @[@"openjdk25", @"openjdk21", @"openjdk17"], @"sqlite": @[@"sqlite3"], @"openssl": @[@"openssl3"],
            @"openssl@3": @[@"openssl3"], @"gnupg": @[@"gnupg2"], @"pkgconf": @[@"pkgconfig"], @"pkg-config": @[@"pkgconfig"],
            @"make": @[@"gmake"], @"mongodb-community": @[], @"mongodb-database-tools": @[@"mongo-tools"],
            @"mysql": @[@"mysql8"], @"mariadb": @[], @"imagemagick": @[@"ImageMagick"], @"awscli": @[@"py313-awscli2", @"py312-awscli2", @"awscli"],
        };
    });
    NSArray *mapped = map[formula];
    if (mapped) return mapped;
    if ([formula isEqual:@"nvm"]) return @[];
    // Versioned formulae: python@3.12 → python312, openjdk@17 → openjdk17, postgresql@16 → postgresql16-server.
    NSRegularExpression *versioned = [NSRegularExpression regularExpressionWithPattern:@"^([a-z0-9-]+)@([0-9]+)(?:\\.([0-9]+))?$" options:0 error:nil];
    NSTextCheckingResult *match = [versioned firstMatchInString:formula options:0 range:NSMakeRange(0, formula.length)];
    if (match) {
        NSString *base = [formula substringWithRange:[match rangeAtIndex:1]], *major = [formula substringWithRange:[match rangeAtIndex:2]];
        NSString *minor = [match rangeAtIndex:3].location != NSNotFound ? [formula substringWithRange:[match rangeAtIndex:3]] : @"";
        if ([base isEqual:@"python"]) return @[[NSString stringWithFormat:@"python%@%@", major, minor]];
        if ([base isEqual:@"postgresql"]) return @[[NSString stringWithFormat:@"postgresql%@-server", major], [@"postgresql" stringByAppendingString:major]];
        if ([base isEqual:@"node"]) return @[[@"nodejs" stringByAppendingString:major]];
        if ([base isEqual:@"mariadb"]) return minor.length ? @[[NSString stringWithFormat:@"mariadb-%@.%@", major, minor]] : @[];
        return @[[NSString stringWithFormat:@"%@%@%@", base, major, minor], formula];
    }
    return @[formula];
}

BOOL SetupPortIsLibrary(NSString *formula) {
    static NSSet *libraries;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        libraries = [NSSet setWithArray:@[
            @"ca-certificates", @"gettext", @"icu4c", @"pcre", @"pcre2", @"xz", @"zstd", @"lz4", @"brotli", @"c-ares", @"readline", @"ncurses",
            @"gmp", @"mpdecimal", @"expat", @"glib", @"cairo", @"pango", @"harfbuzz", @"freetype", @"fontconfig", @"pixman", @"fribidi",
            @"graphite2", @"little-cms2", @"jpeg-turbo", @"webp", @"giflib", @"openjpeg", @"dav1d", @"x264", @"x265", @"svt-av1", @"opus",
            @"lame", @"mpg123", @"sdl2-compat", @"sdl3", @"simdjson", @"uvwasi", @"hdrhistogram_c", @"nettle", @"gnutls", @"p11-kit",
            @"unbound", @"npth", @"certifi", @"cffi", @"cryptography", @"pycparser", @"pydantic", @"krb5", @"json-c", @"lzo", @"msgpack",
            @"onigmo", @"xorgproto", @"gdbm", @"mpfr", @"isl", @"berkeley-db", @"oniguruma", @"jasper", @"imath", @"openexr", @"aom",
            @"rav1e", @"snappy", @"theora", @"libvorbis", @"flac", @"leptonica", @"tesseract-lang", @"mecab-ipadic", @"augeas", @"openssl",
            @"openssl@3", @"openssl@4", @"sqlite", @"gpgmepp", @"gpgme", @"pinentry"]];
    });
    NSString *base = [formula componentsSeparatedByString:@"@"].firstObject;
    return [formula hasPrefix:@"lib"] || [libraries containsObject:formula] || [libraries containsObject:base];
}

NSDictionary<NSString *, NSString *> *SetupAppDownload(NSString *cask) {
    static NSDictionary *apps;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *(^app)(NSString *, NSString *, NSString *) = ^(NSString *name, NSString *url, NSString *bundle) {
            return @{@"name": name, @"url": url, @"bundle": bundle};
        };
        apps = @{
            @"visual-studio-code": app(@"Visual Studio Code", @"https://code.visualstudio.com/download", @"Visual Studio Code.app"),
            @"cursor": app(@"Cursor", @"https://cursor.com/downloads", @"Cursor.app"),
            @"windsurf": app(@"Windsurf", @"https://windsurf.com/download", @"Windsurf.app"),
            @"zed": app(@"Zed", @"https://zed.dev/download", @"Zed.app"),
            @"sublime-text": app(@"Sublime Text", @"https://www.sublimetext.com/download", @"Sublime Text.app"),
            @"iterm2": app(@"iTerm2", @"https://iterm2.com/downloads.html", @"iTerm.app"),
            @"ghostty": app(@"Ghostty", @"https://ghostty.org/download", @"Ghostty.app"),
            @"warp": app(@"Warp", @"https://www.warp.dev/download", @"Warp.app"),
            @"docker": app(@"Docker Desktop", @"https://www.docker.com/products/docker-desktop/", @"Docker.app"),
            @"docker-desktop": app(@"Docker Desktop", @"https://www.docker.com/products/docker-desktop/", @"Docker.app"),
            @"postman": app(@"Postman", @"https://www.postman.com/downloads/", @"Postman.app"),
            @"github": app(@"GitHub Desktop", @"https://desktop.github.com/download/", @"GitHub Desktop.app"),
            @"git-credential-manager": app(@"Git Credential Manager", @"https://github.com/git-ecosystem/git-credential-manager/releases", @"git-credential-manager"),
            @"android-studio": app(@"Android Studio", @"https://developer.android.com/studio", @"Android Studio.app"),
            @"intellij-idea": app(@"IntelliJ IDEA", @"https://www.jetbrains.com/idea/download/", @"IntelliJ IDEA.app"),
            @"intellij-idea-ce": app(@"IntelliJ IDEA CE", @"https://www.jetbrains.com/idea/download/", @"IntelliJ IDEA CE.app"),
            @"pycharm": app(@"PyCharm", @"https://www.jetbrains.com/pycharm/download/", @"PyCharm.app"),
            @"webstorm": app(@"WebStorm", @"https://www.jetbrains.com/webstorm/download/", @"WebStorm.app"),
            @"google-chrome": app(@"Google Chrome", @"https://www.google.com/chrome/", @"Google Chrome.app"),
            @"firefox": app(@"Firefox", @"https://www.mozilla.org/firefox/download/", @"Firefox.app"),
            @"slack": app(@"Slack", @"https://slack.com/downloads/mac", @"Slack.app"),
            @"zoom": app(@"Zoom", @"https://zoom.us/download", @"zoom.us.app"),
            @"figma": app(@"Figma", @"https://www.figma.com/downloads/", @"Figma.app"),
            @"notion": app(@"Notion", @"https://www.notion.com/desktop", @"Notion.app"),
            @"raycast": app(@"Raycast", @"https://www.raycast.com", @"Raycast.app"),
            @"rectangle": app(@"Rectangle", @"https://rectangleapp.com", @"Rectangle.app"),
            @"1password": app(@"1Password", @"https://1password.com/downloads/mac", @"1Password.app"),
            @"tableplus": app(@"TablePlus", @"https://tableplus.com/download", @"TablePlus.app"),
        };
    });
    return SafeName(cask) ? apps[cask] : nil;
}

NSSet<NSString *> *SetupInstalledPorts(NSString *output) {
    NSMutableSet *ports = [NSMutableSet set];
    for (NSString *line in [output componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *name = [trimmed componentsSeparatedByString:@" "].firstObject;
        if (SafeName(name) && [trimmed containsString:@"@"] && [trimmed hasSuffix:@"(active)"]) [ports addObject:name.lowercaseString];
    }
    return ports;
}

#pragma mark Script

static NSArray<NSString *> *Candidates(NSString *formula, NSDictionary<NSString *, NSArray<NSString *> *> *overrides) {
    NSArray *chosen = overrides[formula] ?: SetupPortCandidates(formula);
    NSMutableArray *safe = [NSMutableArray array];
    if (!SafeName(formula)) return safe;
    for (NSString *name in chosen) if (SupportedPortName(name)) [safe addObject:name];
    return safe;
}

static NSString *ShortText(id value) {
    if (![value isKindOfClass:NSString.class] || [value length] == 0 || [value length] > 300) return nil;
    return [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound ? value : nil;
}

NSDictionary *SetupParseRecommendations(id payload) {
    if (![payload isKindOfClass:NSDictionary.class] || ![payload[@"version"] isEqual:@1] || ![payload[@"formulae"] isKindOfClass:NSArray.class]) return nil;
    NSMutableDictionary *candidates = [NSMutableDictionary dictionary], *notes = [NSMutableDictionary dictionary];
    NSMutableSet *libraries = [NSMutableSet set];
    for (NSDictionary *entry in payload[@"formulae"]) {
        if (![entry isKindOfClass:NSDictionary.class] || !SafeName(entry[@"name"]) || ![entry[@"candidates"] isKindOfClass:NSArray.class]) continue;
        NSMutableArray *ports = [NSMutableArray array];
        for (NSString *port in entry[@"candidates"]) {
            if (SupportedPortName(port) && ports.count < 8) [ports addObject:port];
        }
        candidates[entry[@"name"]] = ports;
        if ([entry[@"library"] isEqual:@YES]) [libraries addObject:entry[@"name"]];
        if (ShortText(entry[@"note"])) notes[entry[@"name"]] = entry[@"note"];
    }
    NSDictionary *manager = [payload[@"package_manager"] isKindOfClass:NSDictionary.class] ? payload[@"package_manager"] : @{};
    NSDictionary *tools = [payload[@"command_line_tools"] isKindOfClass:NSDictionary.class] ? payload[@"command_line_tools"] : @{};
    NSString *recommended = [@[@"homebrew", @"macports"] containsObject:manager[@"recommended"] ?: @""] ? manager[@"recommended"] : nil;
    NSMutableDictionary *result = [@{@"candidates": candidates, @"libraries": libraries, @"notes": notes} mutableCopy];
    if (recommended) result[@"recommended"] = recommended;
    if (ShortText(manager[@"note"])) result[@"managerNote"] = manager[@"note"];
    if (ShortText(tools[@"note"])) result[@"toolsNote"] = tools[@"note"];
    return result;
}

// An https link that shows where it goes: no credentials, ports or bare addresses.
static NSString *SafeLink(id value) {
    if (![value isKindOfClass:NSString.class] || [value length] > 200) return nil;
    NSURLComponents *url = [NSURLComponents componentsWithString:value];
    if (![url.scheme isEqual:@"https"] || url.user || url.password || url.port || ![url.host containsString:@"."] ||
        [url.host rangeOfString:@"\\A[0-9.]+\\z" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
    return url.string;
}

// The assistant's other options for an item, shown to the user and never installed by DevCloud.
static NSArray<NSDictionary *> *Alternatives(id value) {
    NSMutableArray *options = [NSMutableArray array];
    for (id entry in [value isKindOfClass:NSArray.class] ? value : @[]) {
        if (options.count == 3 || ![entry isKindOfClass:NSDictionary.class]) continue;
        NSString *title = ShortText(entry[@"title"]), *note = ShortText(entry[@"note"]), *link = SafeLink(entry[@"link"]);
        NSMutableArray *names = [NSMutableArray array];
        for (id name in [entry[@"install"] isKindOfClass:NSArray.class] ? entry[@"install"] : @[]) if (SafeName(name) && names.count < 3) [names addObject:name];
        if (!title || !note || (!link && !names.count)) continue;
        NSMutableDictionary *option = [@{@"title": title, @"note": note} mutableCopy];
        if (link) option[@"link"] = link;
        if (names.count) option[@"install"] = names;
        [options addObject:option];
    }
    return options;
}

static NSString *AdviceText(NSString *note, NSString *link, NSArray<NSDictionary *> *alternatives) {
    NSMutableString *text = [NSMutableString stringWithString:note];
    if (link) [text appendFormat:@"%@%@", text.length ? @"\n" : @"", link];
    if (alternatives.count) [text appendString:@"\n\nAlternatives:"];
    for (NSDictionary *option in alternatives) {
        [text appendFormat:@"\n• %@: %@", option[@"title"], option[@"note"]];
        if (option[@"install"]) [text appendFormat:@" (%@)", [option[@"install"] componentsJoinedByString:@", "]];
        if (option[@"link"]) [text appendFormat:@" %@", option[@"link"]];
    }
    return text;
}

NSDictionary *SetupParsePlan(id payload, NSString *manager) {
    if (![payload isKindOfClass:NSDictionary.class] || ![payload[@"version"] isEqual:@2] ||
        ![payload[@"items"] isKindOfClass:NSArray.class] || ![payload[@"package_manager"] isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *packageManager = payload[@"package_manager"];
    if (![packageManager[@"use"] isEqual:manager]) return nil;
    BOOL macPorts = [manager isEqual:@"macports"];
    NSSet *statuses = [NSSet setWithArray:@[@"same", @"newer", @"older", @"current", @"manual", @"unavailable"]];
    NSMutableDictionary *rows = [NSMutableDictionary dictionary];
    for (id entry in payload[@"items"]) {
        if (![entry isKindOfClass:NSDictionary.class] || !SafeName(entry[@"name"]) || ![statuses containsObject:entry[@"status"] ?: NSNull.null] ||
            ![entry[@"install"] isKindOfClass:NSArray.class] || ![entry[@"needs_build"] isKindOfClass:NSNumber.class]) continue;
        NSString *kind = [entry[@"kind"] isEqual:@"formula"] ? @"brew" : ([entry[@"kind"] isEqual:@"cask"] ? @"cask" : nil);
        if (!kind) continue;
        NSMutableArray *candidates = [NSMutableArray array];
        if (![@[@"manual", @"unavailable"] containsObject:entry[@"status"]]) {
            for (id name in entry[@"install"]) {
                if (candidates.count == 8) break;
                if (macPorts ? SupportedPortName(name) : SafeName(name)) [candidates addObject:name];
            }
        }
        NSString *key = [NSString stringWithFormat:@"%@:%@", kind, entry[@"name"]];
        NSString *note = ShortText(entry[@"note"]) ?: @"", *link = SafeLink(entry[@"link"]);
        NSArray *alternatives = Alternatives(entry[@"alternatives"]);
        NSMutableDictionary *row = [@{@"candidates": candidates, @"note": note, @"needsBuild": entry[@"needs_build"], @"status": entry[@"status"],
                                      @"alternatives": alternatives, @"advice": AdviceText(note, link, alternatives)} mutableCopy];
        if (link) row[@"link"] = link;
        rows[key] = row;
    }
    return rows;
}

NSString *SetupPortsScript(NSArray<NSString *> *formulae, NSDictionary<NSString *, NSArray<NSString *> *> *overrides, BOOL buildFromSource, NSString *portPath, NSString *sudoPath, NSString *resultsPath) {
    NSMutableString *script = [NSMutableString stringWithString:@"#!/bin/bash\n"
        "# Written by DevCloud for one MacPorts install. It only installs the ports listed below.\n"];
    [script appendFormat:@"results=%@\nport=%@\nsudo=%@\n", Quote(resultsPath), Quote(portPath), Quote(sudoPath)];
    // -b: use ready-made packages only and fail instead of compiling for hours.
    [script appendString:buildFromSource ? @"flags=(-N)\nbinary_only=0\n" : @"flags=(-N -b)\nbinary_only=1\n"];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *formula in formulae) {
        NSArray *candidates = Candidates(formula, overrides);
        if (!candidates.count) continue;
        NSMutableArray *quoted = [NSMutableArray arrayWithObject:Quote(formula)];
        for (NSString *candidate in candidates) [quoted addObject:Quote(candidate)];
        [lines addObject:[@"install " stringByAppendingString:[quoted componentsJoinedByString:@" "]]];
    }
    [script appendFormat:@"clear\necho \"DevCloud is installing %lu tools with MacPorts.\"\n", (unsigned long)lines.count];
    [script appendString:buildFromSource ? @"echo \"Building from source: this can take hours. Press Control-C to stop.\"\n"
                                          : @"echo \"Using ready-made packages only; anything that would need compiling is skipped and listed in DevCloud.\"\n"];
    [script appendString:@"echo \"macOS will ask for your Mac password (sudo). DevCloud never sees it.\"\necho\n"
        "if ! \"$sudo\" -v; then echo fail-auth >> \"$results\"; echo done >> \"$results\"; echo \"No password given, so nothing was installed.\"; exit 1; fi\n"
        "( while kill -0 \"$$\" 2>/dev/null; do \"$sudo\" -n true; sleep 50; done ) 2>/dev/null &\n"
        "echo \"==> Updating the MacPorts list\"\n"
        "\"$sudo\" \"$port\" -N selfupdate || echo \"Couldn't update the MacPorts list; using the one already on this Mac.\"\n"
        "install() {\n"
        "  local formula=\"$1\"; shift\n"
        "  for name in \"$@\"; do\n"
        "    if \"$port\" -q info --name \"$name\" >/dev/null 2>&1; then\n"
        "      echo \"installing $formula $name\" >> \"$results\"\n"
        "      echo; echo \"==> $name\"\n"
        "      LC_ALL=C \"$sudo\" \"$port\" \"${flags[@]}\" install \"$name\" 2>&1 | /usr/bin/tee \"$results.last\"\n"
        "      local code=${PIPESTATUS[0]} outcome=fail\n"
        "      if [[ $code == 0 ]]; then outcome=ok\n"
        "      elif [[ $binary_only == 1 ]] && /usr/bin/grep -Eq 'Binary-only mode requested with no usable archive sites configured|Failed to fetch archive for .*HTTP[^0-9]*404' \"$results.last\"; then outcome=nobinary; fi\n"
        "      echo \"$outcome $formula $name\" >> \"$results\"\n"
        "      return\n"
        "    fi\n"
        "  done\n"
        "  echo \"missing $formula\" >> \"$results\"\n"
        "  echo \"MacPorts doesn't have $formula, skipped.\"\n"
        "}\n"];
    for (NSString *line in lines) [script appendFormat:@"%@\n", line];
    [script appendString:@"echo done >> \"$results\"\necho\necho \"Finished. Return to DevCloud; you can close this window.\"\n"];
    return script;
}

NSDictionary<NSString *, NSDictionary *> *SetupPortsResults(NSString *text, BOOL *finished, BOOL *authenticationFailed) {
    NSMutableDictionary *results = [NSMutableDictionary dictionary];
    if (finished) *finished = NO;
    if (authenticationFailed) *authenticationFailed = NO;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray *parts = [line componentsSeparatedByString:@" "];
        NSString *word = parts.firstObject;
        if ([word isEqual:@"done"] && finished) *finished = YES;
        else if ([word isEqual:@"fail-auth"] && authenticationFailed) *authenticationFailed = YES;
        if (parts.count < 2 || !SafeName(parts[1])) continue;
        NSString *port = parts.count >= 3 && SafeName(parts[2]) ? parts[2] : @"";
        SetupItemState state;
        if ([word isEqual:@"installing"]) state = SetupItemInstalling;
        else if ([word isEqual:@"ok"]) state = SetupItemDone;
        else if ([word isEqual:@"fail"] || [word isEqual:@"missing"] || [word isEqual:@"nobinary"]) state = SetupItemFailed;
        else continue;
        results[parts[1]] = @{@"state": @(state), @"port": port, @"missing": @([word isEqual:@"missing"]), @"nobinary": @([word isEqual:@"nobinary"])};
    }
    return results;
}

#pragma mark Terminal runner

@implementation SetupPortsInstaller {
    NSArray<NSString *> *_formulae;
    NSDictionary<NSString *, NSArray<NSString *> *> *_candidates;
    BOOL _buildFromSource;
    NSURL *_port;
    NSURL *_directory;
    NSURL *_results;
    NSTimer *_timer;
    NSDictionary<NSString *, NSDictionary *> *_states;
}

- (instancetype)initWithItems:(NSArray<NSDictionary *> *)items portPath:(NSURL *)port candidates:(NSDictionary<NSString *, NSArray<NSString *> *> *)candidates
               buildFromSource:(BOOL)buildFromSource {
    if ((self = [super init])) {
        _buildFromSource = buildFromSource;
        _candidates = [candidates copy] ?: @{};
        NSMutableArray *formulae = [NSMutableArray array];
        for (NSDictionary *item in items) if ([item[@"kind"] isEqual:@"brew"] && Candidates(item[@"name"], _candidates).count) [formulae addObject:item[@"name"]];
        _formulae = formulae;
        _port = port;
        _states = @{};
    }
    return self;
}

- (NSUInteger)total { return _formulae.count; }

- (SetupItemState)stateFor:(NSString *)name {
    NSNumber *state = _states[name][@"state"];
    if (state) return (SetupItemState)state.integerValue;
    return _finished && [_formulae containsObject:name] ? SetupItemFailed : SetupItemWaiting;
}

- (NSString *)portFor:(NSString *)name { NSString *port = _states[name][@"port"]; return port.length ? port : nil; }

- (NSArray<NSString *> *)needsBuild {
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *name in _formulae) if ([_states[name][@"nobinary"] boolValue]) [names addObject:name];
    return names;
}

- (NSArray<NSString *> *)missing {
    NSMutableArray *missing = [NSMutableArray array];
    for (NSString *name in _formulae) if ([_states[name][@"missing"] boolValue]) [missing addObject:name];
    return missing;
}

- (BOOL)start:(NSError **)error {
    if (_running || _finished) { if (error) *error = Failure(@"This install has already run."); return NO; }
    if (!_formulae.count) { if (error) *error = Failure(@"Nothing is selected to install with MacPorts."); return NO; }
    if (!_port) { if (error) *error = Failure(@"Install MacPorts from macports.org, then try again."); return NO; }
    NSFileManager *files = NSFileManager.defaultManager;
    _directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"DevCloud-MacPorts-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    _results = [_directory URLByAppendingPathComponent:@"results"];
    NSURL *script = [_directory URLByAppendingPathComponent:@"DevCloud Install.command"];
    NSString *sudo = @"/usr/bin/sudo";
#ifdef DEVCLOUD_TESTING
    if (NSProcessInfo.processInfo.environment[@"DEVCLOUD_SUDO_PATH"]) sudo = NSProcessInfo.processInfo.environment[@"DEVCLOUD_SUDO_PATH"];
#endif
    NSString *text = SetupPortsScript(_formulae, _candidates, _buildFromSource, _port.path, sudo, _results.path);
    if (![files createDirectoryAtURL:_directory withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions: @0700} error:error] ||
        ![@"" writeToURL:_results atomically:YES encoding:NSUTF8StringEncoding error:error] ||
        ![text writeToURL:script atomically:YES encoding:NSUTF8StringEncoding error:error] ||
        ![files setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:script.path error:error]) {
        [files removeItemAtURL:_directory error:nil];
        return NO;
    }
    BOOL launched;
#ifdef DEVCLOUD_TESTING
    if (NSProcessInfo.processInfo.environment[@"DEVCLOUD_RUN_SCRIPTS_DIRECTLY"]) {
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
        task.arguments = @[script.path];
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        launched = [task launchAndReturnError:error];
    } else
#endif
    {
        // Terminal shows every command and asks for the password itself.
        NSURL *terminal = [NSURL fileURLWithPath:@"/System/Applications/Utilities/Terminal.app"];
        __weak SetupPortsInstaller *weakSelf = self;
        [NSWorkspace.sharedWorkspace openURLs:@[script] withApplicationAtURL:terminal configuration:[NSWorkspaceOpenConfiguration configuration]
                            completionHandler:^(__unused NSRunningApplication *app, NSError *openError) {
            if (openError) dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf stopWaiting]; });
        }];
        launched = YES;
    }
    if (!launched) { [files removeItemAtURL:_directory error:nil]; return NO; }
    _running = YES;
    __weak SetupPortsInstaller *weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *timer) { [weakSelf poll]; }];
    [self changed];
    return YES;
}

- (void)poll {
    NSString *text = [NSString stringWithContentsOfURL:_results encoding:NSUTF8StringEncoding error:nil] ?: @"";
    BOOL finished = NO, authentication = NO;
    NSDictionary *states = SetupPortsResults(text, &finished, &authentication);
    BOOL changed = ![states isEqual:_states] || finished;
    _states = states;
    _authenticationFailed = authentication;
    if (finished) [self finish];
    else if (changed) [self changed];
}

- (void)stopWaiting { if (_running) [self finish]; }

- (void)finish {
    [_timer invalidate];
    _timer = nil;
    _running = NO;
    _finished = YES;
    [NSFileManager.defaultManager removeItemAtURL:_directory error:nil];
    [self changed];
}

- (void)changed { if (self.onChange) self.onChange(); }
- (void)dealloc { [_timer invalidate]; }
@end

#pragma mark Editor extensions

@implementation SetupExtensionsInstaller {
    NSMutableArray<NSDictionary *> *_queue;   // name, editor
    NSDictionary<NSString *, NSURL *> *_editors;
    NSMutableDictionary<NSString *, NSNumber *> *_states;
    NSTask *_task;
    BOOL _cancelled;
}

- (instancetype)initWithItems:(NSArray<NSDictionary *> *)items editors:(NSDictionary<NSString *, NSURL *> *)editors {
    if ((self = [super init])) {
        _editors = [editors copy];
        _queue = [NSMutableArray array];
        _states = [NSMutableDictionary dictionary];
        for (NSDictionary *item in items) {
            NSString *editor = [item[@"kind"] isEqual:@"vscode"] ? @"vscode" : ([item[@"kind"] isEqual:@"cursor"] ? @"cursor" : nil);
            if (!editor || !_editors[editor] || !SafeName(item[@"name"])) continue;
            [_queue addObject:@{@"name": item[@"name"], @"editor": editor}];
            _states[item[@"name"]] = @(SetupItemWaiting);
        }
        _total = _queue.count;
    }
    return self;
}

- (SetupItemState)stateFor:(NSString *)name { return (SetupItemState)_states[name].integerValue; }

- (BOOL)start:(NSError **)error {
    if (_running || _finished) { if (error) *error = Failure(@"These extensions have already been installed."); return NO; }
    if (!_queue.count) { if (error) *error = Failure(@"Install the editor first, then try again."); return NO; }
    _running = YES;
    [self next];
    return YES;
}

- (void)next {
    if (_cancelled || !_queue.count) {
        for (NSString *name in _states.allKeys) if (_states[name].integerValue == SetupItemWaiting) _states[name] = @(SetupItemFailed);
        _running = NO;
        _finished = YES;
        [self changed];
        return;
    }
    NSDictionary *job = _queue.firstObject;
    [_queue removeObjectAtIndex:0];
    _states[job[@"name"]] = @(SetupItemInstalling);
    [self changed];
    NSTask *task = [NSTask new];
    task.executableURL = _editors[job[@"editor"]];
    task.arguments = @[@"--install-extension", job[@"name"]];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak SetupExtensionsInstaller *weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SetupExtensionsInstaller *installer = weakSelf;
            if (!installer) return;
            installer->_states[job[@"name"]] = @(finished.terminationStatus == 0 ? SetupItemDone : SetupItemFailed);
            installer->_task = nil;
            [installer next];
        });
    };
    if (![task launchAndReturnError:nil]) { _states[job[@"name"]] = @(SetupItemFailed); [self next]; return; }
    _task = task;
}

- (void)cancel { _cancelled = YES; [_task terminate]; }
- (void)changed { if (self.onChange) self.onChange(); }
- (void)dealloc { [_task terminate]; }
@end
