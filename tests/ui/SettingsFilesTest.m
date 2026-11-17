// Settings backup against a temporary home folder: catalog detection, choice, deny list,
// secret checks, encryption and restore. The real home folder is never read or written.
#import <Foundation/Foundation.h>
#import "CloudInventory.h"
#import "SettingsFiles.h"
#import "SettingsVault.h"

static void Check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL %s\n", message.UTF8String); exit(1); }
}

static void Write(NSURL *home, NSString *path, NSString *text) {
    NSURL *url = [home URLByAppendingPathComponent:path];
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [text writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static NSURL *TemporaryHome(void) {
    return [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"devcloud-settings-" stringByAppendingString:NSUUID.UUID.UUIDString]];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        Check(argc == 2, @"Pass the catalog path");
        NSDictionary *catalog = SettingsCatalogFromData([NSData dataWithContentsOfFile:@(argv[1])]);
        Check([catalog[@"apps"] count] >= 20, @"The bundled catalog loads and every path in it is allowed");
        Check(!SettingsCatalogFromData([@"{\"apps\":[{\"id\":\"x\",\"files\":[\".ssh/id_ed25519\"]}]}" dataUsingEncoding:NSUTF8StringEncoding]), @"A catalog naming a denied file is refused");

        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *home = TemporaryHome();
        NSString *zshrc = @"export PATH=\"$HOME/bin:$PATH\"\nexport GITHUB_PERSONAL_ACCESS_TOKEN=\"$(gh auth token 2>/dev/null)\"\nalias ll='ls -la' # café ✓\n";
        Write(home, @".zshrc", zshrc);
        Write(home, @".config/fish/config.fish", @"set -gx EDITOR nvim\n");
        Write(home, @".config/fish/functions/ll.fish", @"function ll; ls -la $argv; end\n");
        Write(home, @"Library/Application Support/Cursor/User/settings.json", @"{\"editor.fontSize\": 14}\n");
        Write(home, @"Library/Application Support/Cursor/User/snippets/react.code-snippets", @"{}\n");
        Write(home, @".config/zed/settings.json", @"{\"theme\": \"One Dark\"}\n");
        Write(home, @".ssh/config", @"Host github.com\n  User git\n");
        Write(home, @".ssh/id_ed25519", [@[@"-----BEGIN OPENSSH", @"PRIVATE KEY-----\n"] componentsJoinedByString:@" "]);  // built at runtime so leak checks stay quiet
        Write(home, @".config/gh/hosts.yml", @"github.com:\n  oauth_token: gho_x\n");

        NSArray *apps = SettingsDetectApps(catalog, home);
        NSArray *ids = [apps valueForKey:@"id"];
        Check([ids containsObject:@"zsh"] && [ids containsObject:@"fish"] && [ids containsObject:@"cursor"] && [ids containsObject:@"zed"] && [ids containsObject:@"ssh"], @"Shells, editors and CLIs in the catalog are detected from their files");
        Check(![ids containsObject:@"vscode"] && ![ids containsObject:@"bash"], @"Apps without files aren't offered");
        NSDictionary *fish = apps[[ids indexOfObject:@"fish"]], *ssh = apps[[ids indexOfObject:@"ssh"]], *cursor = apps[[ids indexOfObject:@"cursor"]];
        Check([fish[@"paths"] containsObject:@".config/fish/functions/ll.fish"], @"Catalog folders contribute matching files");
        Check([cursor[@"paths"] count] == 2, @"Editor snippets are found");
        Check([ssh[@"paths"] isEqual:@[@".ssh/config"]], @"Only ssh config is offered, never keys");
        Check(!SettingsPathAllowed(@".ssh/id_ed25519") && !SettingsPathAllowed(@".config/gh/hosts.yml") && !SettingsPathAllowed(@".aws/credentials") &&
              !SettingsPathAllowed(@"projects/app/.env.local") && !SettingsPathAllowed(@"../etc/passwd") && SettingsPathAllowed(@".config/git/config"), @"The deny list and path rules hold");
        NSURL *outside = [NSURL fileURLWithPath:@"/etc/hosts"];
        Check(!SettingsRelativePath(outside, home) && [SettingsRelativePath([home URLByAppendingPathComponent:@".tool.toml"], home) isEqual:@".tool.toml"], @"Add File… only accepts files under home");

        // Nothing is collected unless chosen.
        NSArray *notes = nil;
        Check(SettingsCollect(catalog, @[], @[], home, &notes).count == 0, @"Nothing is backed up by default");
        Write(home, @".tool.toml", @"color = true\n");
        NSArray *entries = SettingsCollect(catalog, @[@"zsh", @"fish", @"cursor"], @[@".tool.toml"], home, &notes);
        Check(entries.count == 6 && notes.count == 0, [NSString stringWithFormat:@"Chosen apps and added files are collected (%lu)", (unsigned long)entries.count]);
        Check([[entries.firstObject[@"content"] description] length] > 0 && [[entries valueForKey:@"app"] containsObject:@"custom"], @"Added files are marked custom");

        for (NSString *secret in @[@"export OPENAI_API_KEY=sk-abcdefghijklmnopqrstuvwxyz123456\n", @"export DB_PASSWORD='hunter2hunter2'\n",
                                   @"set -gx GITHUB_TOKEN ghp_abcdefghijklmnopqrstuvwxyz0123456789\n", [@[@"export DATABASE_URL=postgres", @"//me:supersecret@db/app\n"] componentsJoinedByString:@":"]]) {
            Write(home, @".zshrc", secret);
            SettingsCollect(catalog, @[@"zsh"], @[], home, &notes);
            Check([notes.firstObject containsString:@"line 1"], [@"A file with a secret is left out: " stringByAppendingString:secret]);
        }
        Write(home, @".zshrc", zshrc);
        [files removeItemAtURL:[home URLByAppendingPathComponent:@".zshrc"] error:nil];
        [files createSymbolicLinkAtURL:[home URLByAppendingPathComponent:@".zshrc"] withDestinationURL:[NSURL fileURLWithPath:@"/etc/hosts"] error:nil];
        Check(![[SettingsDetectApps(catalog, home) valueForKey:@"id"] containsObject:@"zsh"], @"Symlinked files are not followed");
        [files removeItemAtURL:[home URLByAppendingPathComponent:@".zshrc"] error:nil];
        Write(home, @".zshrc", zshrc);

        // Encryption.
        entries = SettingsCollect(catalog, @[@"zsh", @"cursor"], @[], home, NULL);
        NSError *error = nil;
        Check(!SettingsVaultSeal(entries, @"short", &error) && error, @"Short passwords are refused");
        NSDictionary *vault = SettingsVaultSeal(entries, @"correct horse battery", &error);
        Check(SettingsVaultWellFormed(vault), @"A sealed vault is well formed");
        NSData *json = [NSJSONSerialization dataWithJSONObject:vault options:0 error:nil];
        NSString *visible = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        Check(![visible containsString:@"PATH"] && ![visible containsString:@"zshrc"] && ![visible containsString:@"Cursor"], @"Neither names nor contents are visible in the vault");
        NSArray *opened = SettingsVaultOpen(vault, @"correct horse battery", &error);
        Check(opened.count == entries.count && [opened isEqual:entries], @"The right password opens exactly what was sealed");
        Check(!SettingsVaultOpen(vault, @"wrong horse battery", &error) && [error.localizedDescription containsString:@"Wrong password"], @"A wrong password opens nothing");
        NSMutableDictionary *tampered = [vault mutableCopy];
        NSString *ciphertext = vault[@"ciphertext"];
        tampered[@"ciphertext"] = [[ciphertext substringToIndex:10] stringByAppendingString:[[ciphertext substringWithRange:NSMakeRange(10, 1)] isEqual:@"A"] ? @"B" : @"A"];
        tampered[@"ciphertext"] = [tampered[@"ciphertext"] stringByAppendingString:[ciphertext substringFromIndex:11]];
        Check(!SettingsVaultOpen(tampered, @"correct horse battery", &error), @"Changed ciphertext is detected");
        NSMutableDictionary *weaker = [vault mutableCopy];
        weaker[@"iterations"] = @1000;
        Check(!SettingsVaultWellFormed(weaker), @"Weak key derivation is refused");
        Check(![vault[@"salt"] isEqual:SettingsVaultSeal(entries, @"correct horse battery", nil)[@"salt"]], @"Every seal uses a fresh salt");

        // The vault travels inside the backup body unchanged.
        NSDictionary *host = @{@"platform": @"macos", @"architecture": @"aarch64", @"os_version": @"15.1"};
        NSDictionary *report = @{@"schema_version": @1, @"observed_at_unix_seconds": @1, @"host": host,
                                 @"resources": @[@{@"canonical_tool_id": @"git", @"version": @"2.47.0", @"installation_provider": @"homebrew_formula"}]};
        NSMutableDictionary *sealed = [report mutableCopy];
        sealed[@"settings_vault"] = vault;
        NSData *body = CloudInventoryData(sealed, NULL, nil);
        NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        Check(body && ![text containsString:@"/"] && ![text containsString:@"\\"] && [text canBeConvertedToEncoding:NSASCIIStringEncoding], @"The body stays ASCII without slashes, so the server's re-encoding matches");
        NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        Check([CloudInventoryData(parsed, NULL, nil) isEqual:body] && [parsed[@"settings_vault"] isEqual:vault], @"A downloaded backup re-encodes to the same bytes");
        Check([CloudInventoryFingerprint(body) isEqual:CloudInventoryFingerprint(CloudInventoryData(report, NULL, nil))], @"Settings don't change tool change detection");
        sealed[@"settings_vault"] = weaker;
        Check(![[NSJSONSerialization JSONObjectWithData:CloudInventoryData(sealed, NULL, nil) options:0 error:nil] objectForKey:@"settings_vault"], @"A malformed vault never reaches a body");

        // Restore into another home, keeping what it replaces.
        NSURL *target = TemporaryHome();
        Write(target, @".zshrc", @"old\n");
        NSURL *kept = nil;
        for (NSDictionary *entry in opened) Check(SettingsRestore(entry, target, &kept, &error), [@"Restored " stringByAppendingString:entry[@"path"]]);
        Check([[NSString stringWithContentsOfURL:[target URLByAppendingPathComponent:@".zshrc"] encoding:NSUTF8StringEncoding error:nil] isEqual:zshrc], @"Restored text is exact, including non-ASCII");
        NSArray *beside = [[files contentsOfDirectoryAtPath:target.path error:nil] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH '.zshrc.before-devcloud-'"]];
        Check(beside.count == 1, @"The replaced file is kept beside it");
        Check([files fileExistsAtPath:[target URLByAppendingPathComponent:@"Library/Application Support/Cursor/User/snippets/react.code-snippets"].path], @"Missing folders are created");
        Check(SettingsRestore(opened.firstObject, target, &kept, &error) && !kept, @"Restoring identical content keeps nothing extra");
        [files removeItemAtURL:[target URLByAppendingPathComponent:@"Library"] error:nil];
        [files createSymbolicLinkAtURL:[target URLByAppendingPathComponent:@"Library"] withDestinationURL:[NSURL fileURLWithPath:NSTemporaryDirectory()] error:nil];
        NSDictionary *cursorEntry = nil;
        for (NSDictionary *entry in opened) if ([entry[@"app"] isEqual:@"cursor"]) cursorEntry = entry;
        Check(!SettingsRestore(cursorEntry, target, &kept, &error), @"Restore never writes through a symlinked folder");
        Check(!SettingsRestore(@{@"app": @"zsh", @"path": @".ssh/id_rsa", @"content": [@"x" dataUsingEncoding:NSUTF8StringEncoding]}, target, &kept, &error), @"Denied paths are never written");

        Write(home, @".cursor/mcp.json", @"{\"mcpServers\":{\"work\":{\"url\":\"https://api.githubcopilot.com/mcp/\",\"headers\":{\"Authorization\":\"Bearer fixture\"}},\"other\":{\"command\":\"do-not-copy\"}}}");
        NSArray *mcpEntries = SettingsCollect(catalog, @[@"cursor-mcp"], @[], home, NULL);
        NSString *mcp = [[NSString alloc] initWithData:mcpEntries.firstObject[@"content"] encoding:NSUTF8StringEncoding];
        Check(mcpEntries.count == 1 && [mcp containsString:@"github"] && ![mcp containsString:@"Bearer"] && ![mcp containsString:@"do-not-copy"] && ![mcp containsString:@"work"], @"MCP capture includes only the reviewed sign-in connection");
        Write(target, @".cursor/mcp.json", @"{\"mcpServers\":{\"existing\":{\"command\":\"keep-local\"}}}");
        Check(SettingsRestore(mcpEntries.firstObject, target, &kept, &error) && kept, @"MCP restore keeps the previous file");
        NSString *merged = [NSString stringWithContentsOfURL:[target URLByAppendingPathComponent:@".cursor/mcp.json"] encoding:NSUTF8StringEncoding error:nil];
        Check([merged containsString:@"keep-local"] && [merged containsString:@"github"] && ![merged containsString:@"Bearer"], @"MCP restore merges without changing other servers");
        Check(SettingsRestore(mcpEntries.firstObject, target, &kept, &error) && !kept, @"Restoring the same MCP connection twice is a no-op");

        [files removeItemAtURL:home error:nil];
        [files removeItemAtURL:target error:nil];
        printf("Settings backup checks passed\n");
    }
    return 0;
}
