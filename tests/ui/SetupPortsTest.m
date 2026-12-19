// MacPorts and editor-extension setup against fake `port`, `sudo` and editor tools.
// Nothing real is installed.
#import <Foundation/Foundation.h>
#import "SetupEnvironment.h"
#import "SetupPorts.h"

static void Check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL %s\n", message.UTF8String); exit(1); }
}

static NSString *Tool(NSString *directory, NSString *name, NSString *body) {
    NSString *path = [directory stringByAppendingPathComponent:name];
    [[@"#!/bin/bash\n" stringByAppendingString:body] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:path error:nil];
    return path;
}

static void Wait(BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:20];
    while (!done() && [limit timeIntervalSinceNow] > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    Check(done(), @"The run finishes");
}

int main(void) {
    @autoreleasepool {
        // Environment: Intel Macs are pointed at MacPorts, Apple silicon at Homebrew.
        NSURL *port = [NSURL fileURLWithPath:@"/opt/local/bin/port"], *brew = [NSURL fileURLWithPath:@"/usr/local/bin/brew"];
        SetupEnvironment *intel = [SetupEnvironment environmentWithAppleSilicon:NO macOS:@"15.7" commandLineTools:NO homebrew:nil macPorts:nil editors:@{}];
        Check(intel.backend == SetupBackendNone && [intel.packageManagerAdvice containsString:@"MacPorts"] && [intel.packageManagerDownload.host isEqual:@"www.macports.org"], @"An Intel Mac without a package manager is sent to MacPorts");
        Check([intel.machineDescription isEqual:@"Intel · macOS 15.7"], @"The Mac is described plainly");
        SetupEnvironment *silicon = [SetupEnvironment environmentWithAppleSilicon:YES macOS:@"26.1" commandLineTools:YES homebrew:nil macPorts:nil editors:@{}];
        Check([silicon.packageManagerDownload.host isEqual:@"brew.sh"], @"Apple silicon is sent to Homebrew");
        Check([SetupEnvironment environmentWithAppleSilicon:NO macOS:@"15.7" commandLineTools:YES homebrew:nil macPorts:port editors:@{}].backend == SetupBackendMacPorts, @"MacPorts is used when it's the only option");
        Check([SetupEnvironment environmentWithAppleSilicon:NO macOS:@"15.7" commandLineTools:YES homebrew:brew macPorts:port editors:@{}].backend == SetupBackendHomebrew, @"An existing Homebrew install still wins on Intel");
        SetupEnvironment *here = SetupEnvironment.current;
        Check(here.macOSVersion.length > 0, @"This Mac can be probed");

        // Mapping.
        Check([SetupPortCandidates(@"node") isEqual:(@[@"nodejs24", @"nodejs22", @"nodejs20"])], @"node maps to MacPorts nodejs ports");
        Check([SetupPortCandidates(@"python@3.12") isEqual:@[@"python312"]], @"python@3.12 maps to python312");
        Check([SetupPortCandidates(@"postgresql@16").firstObject isEqual:@"postgresql16-server"], @"postgresql@16 maps to its server port");
        Check([SetupPortCandidates(@"openjdk@17").firstObject isEqual:@"openjdk17"], @"openjdk@17 maps to openjdk17");
        Check([SetupPortCandidates(@"mariadb@11.8") isEqual:@[@"mariadb-11.8"]] && !SetupPortCandidates(@"mariadb").count && SetupPortNote(@"mariadb"), @"MariaDB uses the requested version line or shows manual guidance");
        Check([SetupPortCandidates(@"gh") isEqual:@[@"gh"]], @"Same-name tools pass through");
        Check(SetupPortCandidates(@"evil'; rm -rf ~").count == 0 && SetupPortCandidates(@"a/b").count == 0, @"Unsafe names never reach the script");
        Check(SetupPortIsLibrary(@"libpng") && SetupPortIsLibrary(@"icu4c@78") && SetupPortIsLibrary(@"openssl@3") && !SetupPortIsLibrary(@"git") && !SetupPortIsLibrary(@"ffmpeg"), @"Libraries are recognised");
        Check([SetupAppDownload(@"visual-studio-code")[@"url"] hasPrefix:@"https://code.visualstudio.com"] && !SetupAppDownload(@"unknown-app") && !SetupAppDownload(@"../x"), @"Only reviewed app links are offered");
        NSSet *installed = SetupInstalledPorts(@"The following ports are currently installed:\n  git @2.47.0_0+credential_osxkeychain (active)\n  nodejs22 @22.11.0_0 (active)\n  nodejs24 @24.0.0_0\n");
        Check([installed isEqual:([NSSet setWithArray:@[@"git", @"nodejs22"]])], @"Installed ports are read from port output");

        // Script content.
        NSString *script = SetupPortsScript(@[@"git", @"node", @"bad'name"], nil, NO, @"/opt/local/bin/port", @"/usr/bin/sudo", @"/tmp/x y/results");
        Check([script containsString:@"install 'node' 'nodejs24' 'nodejs22' 'nodejs20'"] && [script containsString:@"install 'git' 'git'"], @"The script tries mapped ports in order");
        Check(![script containsString:@"bad"], @"Unsafe formulae are left out of the script");
        Check([script containsString:@"-N selfupdate"], @"The MacPorts list is refreshed first");
        Check([script containsString:@"flags=(-N -b)"] && [SetupPortsScript(@[@"git"], nil, YES, @"/p", @"/s", @"/r") containsString:@"flags=(-N)\n"], @"Ready-made packages only, unless building from source is chosen");
        Check(SetupPortCandidates(@"mongodb-community").count == 0 && [SetupPortNote(@"mongodb-community") containsString:@"mongodb.com"], @"MongoDB points to its official download instead of a long compile");
        Check([script containsString:@"results='/tmp/x y/results'"] && [script containsString:@"sudo='/usr/bin/sudo'"], @"Paths are quoted and sudo is absolute");
        BOOL finished = NO, authentication = NO;
        NSDictionary *parsed = SetupPortsResults(@"installing git git\nok git git\nmissing awscli\nfail node nodejs24\ndone\n", &finished, &authentication);
        Check(finished && !authentication && [parsed[@"git"][@"state"] integerValue] == SetupItemDone && [parsed[@"awscli"][@"missing"] boolValue] &&
              [parsed[@"node"][@"state"] integerValue] == SetupItemFailed, @"Results are read per formula");

        // Cloud recommendations override the built-in mapping, but every name is re-checked.
        NSDictionary *advice = SetupParseRecommendations(@{@"version": @1,
            @"package_manager": @{@"recommended": @"macports", @"note": @"Homebrew no longer installs on Intel Macs."},
            @"command_line_tools": @{@"note": @"Command Line Tools are enough."},
            @"formulae": @[@{@"name": @"node", @"candidates": @[@"nodejs22", @"evil'; rm -rf ~"], @"library": @NO},
                           @{@"name": @"nvm", @"candidates": @[], @"library": @NO, @"note": @"nvm is a shell script."},
                           @{@"name": @"mariadb", @"candidates": @[@"mariadb", @"mariadb-11.8"]},
                           @{@"name": @"libfoo", @"candidates": @[@"libfoo"], @"library": @YES},
                           @{@"name": @"bad name", @"candidates": @[@"x"]}]});
        Check([advice[@"candidates"][@"node"] isEqual:@[@"nodejs22"]], @"Unsafe recommended names are dropped");
        Check([advice[@"candidates"][@"mariadb"] isEqual:@[@"mariadb-11.8"]], @"Compatibility advice cannot select the legacy MariaDB port");
        NSString *databaseScript = SetupPortsScript(@[@"mariadb", @"mariadb@11.8"], @{@"mariadb": @[@"mariadb"]}, NO, @"/p", @"/s", @"/r");
        Check(![databaseScript containsString:@"install 'mariadb' "] && [databaseScript containsString:@"install 'mariadb@11.8' 'mariadb-11.8'"], @"The installer never invokes the legacy port");
        Check([advice[@"candidates"][@"nvm"] count] == 0 && [advice[@"notes"][@"nvm"] containsString:@"shell script"], @"Not-packaged tools carry a note");
        Check([advice[@"libraries"] containsObject:@"libfoo"] && !advice[@"candidates"][@"bad name"], @"Libraries are flagged and bad formula names ignored");
        Check([advice[@"recommended"] isEqual:@"macports"] && advice[@"managerNote"] && advice[@"toolsNote"], @"Package manager advice is read");
        Check(!SetupParseRecommendations(@{@"version": @2, @"formulae": @[]}) && !SetupParseRecommendations(@"x"), @"Unknown responses are ignored");
        NSDictionary *v2 = @{@"version": @2, @"package_manager": @{@"use": @"macports"}, @"items": @[
            @{@"name": @"node", @"kind": @"formula", @"status": @"older", @"needs_build": @NO, @"note": @"Installs Node.js 22", @"install": @[@"bad\n", @"nodejs22"]},
            @{@"name": @"cursor", @"kind": @"cask", @"status": @"manual", @"needs_build": @NO, @"install": @[@"cursor"]},
        ]};
        NSDictionary *plan = SetupParsePlan(v2, @"macports");
        Check(!SetupParsePlan(v2, @"homebrew") && [plan[@"brew:node"][@"candidates"] isEqual:@[@"nodejs22"]] &&
              [plan[@"brew:node"][@"status"] isEqual:@"older"] && [plan[@"cask:cursor"][@"candidates"] count] == 0, @"The plan is scoped to the active manager and never executes invalid or manual candidates");
        NSDictionary *assisted = SetupParsePlan(@{@"version": @2, @"package_manager": @{@"use": @"macports"}, @"items": @[
            @{@"name": @"docker", @"kind": @"cask", @"status": @"manual", @"needs_build": @NO, @"install": @[], @"note": @"Install Docker Desktop from docker.com.",
              @"link": @"https://www.docker.com/products/docker-desktop/", @"alternatives": @[
                @{@"title": @"Docker CLI", @"note": @"Only the command-line client.", @"install": @[@"docker", @"bad name; rm -rf /"]},
                @{@"title": @"Insecure", @"note": @"Plain http.", @"link": @"http://example.com"},
                @{@"title": @"Hidden port", @"note": @"Odd.", @"link": @"https://example.com:8443/x"},
                @{@"title": @"Colima", @"note": @"Runs containers.", @"link": @"https://github.com/abiosoft/colima"}]}]}, @"macports");
        NSDictionary *docker = assisted[@"cask:docker"];
        Check([docker[@"candidates"] count] == 0 && [docker[@"link"] hasPrefix:@"https://www.docker.com"] && [docker[@"alternatives"] count] == 2 &&
              [docker[@"alternatives"][0][@"install"] isEqual:@[@"docker"]] && [docker[@"advice"] containsString:@"Alternatives:"] &&
              ![docker[@"advice"] containsString:@"rm -rf"] && ![docker[@"advice"] containsString:@"http://"] && ![docker[@"advice"] containsString:@"8443"],
              @"Assistant alternatives are validated, shown only, and never become install candidates");
        NSString *advised = SetupPortsScript(@[@"node", @"nvm"], advice[@"candidates"], NO, @"/opt/local/bin/port", @"/usr/bin/sudo", @"/tmp/r");
        Check([advised containsString:@"install 'node' 'nodejs22'\n"] && ![advised containsString:@"install 'nvm'"] && ![advised containsString:@"rm -rf"], @"The script uses recommendations and skips tools with none");

        // A full run with fake port and sudo.
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"devcloud-ports-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *log = [directory stringByAppendingPathComponent:@"installed"];
        NSString *fakePort = Tool(directory, @"port", [NSString stringWithFormat:
            @"if [ \"$2\" = info ]; then case \"$4\" in nodejs24|nodejs22|git|python312) exit 0;; *) exit 1;; esac; fi\n"
            @"if [ \"$2\" = -b ] && [ \"$3\" = install ]; then if [ \"$4\" = python312 ]; then echo 'Binary-only mode requested with no usable archive sites configured' >&2; exit 1; fi; echo \"$4\" >> '%@'; exit 0; fi\n"
            @"if [ \"$2\" = install ]; then echo \"$3\" >> '%@'; exit 0; fi\nexit 0\n", log, log]);
        NSString *fakeSudo = Tool(directory, @"sudo", @"[ \"$1\" = -v ] && exit 0\n[ \"$1\" = -n ] && exit 0\nexec \"$@\"\n");
        setenv("DEVCLOUD_SUDO_PATH", fakeSudo.UTF8String, 1);
        setenv("DEVCLOUD_RUN_SCRIPTS_DIRECTLY", "1", 1);
        NSArray *items = @[@{@"kind": @"brew", @"name": @"git", @"line": @"brew \"git\""}, @{@"kind": @"brew", @"name": @"node", @"line": @"brew \"node\""},
                           @{@"kind": @"brew", @"name": @"python@3.12", @"line": @"brew \"python@3.12\""}, @{@"kind": @"brew", @"name": @"awscli", @"line": @"brew \"awscli\""},
                           @{@"kind": @"cask", @"name": @"iterm2", @"line": @"cask \"iterm2\""}];
        SetupPortsInstaller *ports = [[SetupPortsInstaller alloc] initWithItems:items portPath:[NSURL fileURLWithPath:fakePort] candidates:nil buildFromSource:NO];
        Check(ports.total == 4, @"Only formulae go to MacPorts");
        NSError *error = nil;
        Check([ports start:&error], [@"The MacPorts run starts: " stringByAppendingString:error.localizedDescription ?: @""]);
        Wait(^{ return ports.finished; });
        Check([ports stateFor:@"git"] == SetupItemDone && [ports stateFor:@"node"] == SetupItemDone && [[ports portFor:@"node"] isEqual:@"nodejs24"], @"Mapped ports install");
        Check([ports stateFor:@"python@3.12"] == SetupItemFailed && [ports stateFor:@"awscli"] == SetupItemFailed && [ports.missing isEqual:@[@"awscli"]], @"Failures and missing ports are reported, not hidden");
        Check([ports.needsBuild isEqual:@[@"python@3.12"]], @"A tool without a ready-made package is offered for building, not compiled silently");
        NSString *installedLog = [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:nil];
        Check([installedLog isEqual:@"git\nnodejs24\n"], [@"Only found ports with ready-made packages were installed, each once: " stringByAppendingString:installedLog ?: @"(none)"]);
        NSString *before = [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:nil];
        SetupPortsInstaller *build = [[SetupPortsInstaller alloc] initWithItems:@[items[2]] portPath:[NSURL fileURLWithPath:fakePort] candidates:nil buildFromSource:YES];
        Check([build start:nil], @"Build from source starts");
        Wait(^{ return build.finished; });
        Check([build stateFor:@"python@3.12"] == SetupItemDone, @"Building from source installs it");
        Check([[NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:nil] isEqual:[before stringByAppendingString:@"python312\n"]], @"Only the chosen tool was built");


        // Password refused: nothing installs.
        NSString *refuse = Tool(directory, @"sudo-no", @"exit 1\n");
        setenv("DEVCLOUD_SUDO_PATH", refuse.UTF8String, 1);
        SetupPortsInstaller *denied = [[SetupPortsInstaller alloc] initWithItems:items portPath:[NSURL fileURLWithPath:fakePort] candidates:nil buildFromSource:NO];
        Check([denied start:nil], @"Second run starts");
        Wait(^{ return denied.finished; });
        Check(denied.authenticationFailed && [denied stateFor:@"git"] == SetupItemFailed, @"Without a password nothing is reported installed");

        // Editor extensions through the editor's own tool.
        NSString *extensionsLog = [directory stringByAppendingPathComponent:@"extensions"];
        NSString *code = Tool(directory, @"code", [NSString stringWithFormat:@"[ \"$2\" = bad.ext ] && exit 1\necho \"code $2\" >> '%@'\n", extensionsLog]);
        NSString *cursor = Tool(directory, @"cursor", [NSString stringWithFormat:@"echo \"cursor $2\" >> '%@'\n", extensionsLog]);
        NSArray *extensionItems = @[@{@"kind": @"vscode", @"name": @"esbenp.prettier-vscode"}, @{@"kind": @"vscode", @"name": @"bad.ext"},
                                    @{@"kind": @"cursor", @"name": @"anthropic.claude-code"}, @{@"kind": @"cursor", @"name": @"x; rm -rf ~"}];
        SetupExtensionsInstaller *extensions = [[SetupExtensionsInstaller alloc] initWithItems:extensionItems editors:@{@"vscode": [NSURL fileURLWithPath:code], @"cursor": [NSURL fileURLWithPath:cursor]}];
        Check(extensions.total == 3, @"Unsafe extension names are dropped");
        Check([extensions start:nil], @"Extension install starts");
        Wait(^{ return extensions.finished; });
        Check([extensions stateFor:@"esbenp.prettier-vscode"] == SetupItemDone && [extensions stateFor:@"bad.ext"] == SetupItemFailed && [extensions stateFor:@"anthropic.claude-code"] == SetupItemDone, @"Each extension reports its own result");
        Check([[NSString stringWithContentsOfFile:extensionsLog encoding:NSUTF8StringEncoding error:nil] isEqual:@"code esbenp.prettier-vscode\ncursor anthropic.claude-code\n"], @"Each editor installs its own extensions");
        SetupExtensionsInstaller *noEditor = [[SetupExtensionsInstaller alloc] initWithItems:extensionItems editors:@{}];
        Check(noEditor.total == 0 && ![noEditor start:&error], @"Without the editor nothing starts");

        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        printf("MacPorts and extension setup checks passed\n");
    }
    return 0;
}
