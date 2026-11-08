#import "SetupEnvironment.h"
#import "SetupInstaller.h"
#import <sys/sysctl.h>

static NSURL *Executable(NSArray<NSString *> *paths) {
    for (NSString *path in paths) if ([NSFileManager.defaultManager isExecutableFileAtPath:path]) return [NSURL fileURLWithPath:path];
    return nil;
}

#ifdef DEVCLOUD_TESTING
static NSString *Override(NSString *name) { return NSProcessInfo.processInfo.environment[name]; }
#endif

@implementation SetupEnvironment

+ (instancetype)environmentWithAppleSilicon:(BOOL)appleSilicon macOS:(NSString *)version commandLineTools:(BOOL)tools
                                   homebrew:(NSURL *)homebrew macPorts:(NSURL *)macPorts editors:(NSDictionary *)editors {
    SetupEnvironment *environment = [SetupEnvironment new];
    environment->_appleSilicon = appleSilicon;
    environment->_macOSVersion = [version copy] ?: @"";
    environment->_commandLineTools = tools;
    environment->_homebrew = [homebrew copy];
    environment->_macPorts = [macPorts copy];
    environment->_editors = [editors copy] ?: @{};
    return environment;
}

+ (instancetype)current {
    // Rosetta reports x86_64 for this process; ask the hardware instead.
    int arm = 0;
    size_t size = sizeof arm;
    BOOL appleSilicon = sysctlbyname("hw.optional.arm64", &arm, &size, NULL, 0) == 0 && arm == 1;
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *version = [NSString stringWithFormat:@"%ld.%ld", (long)os.majorVersion, (long)os.minorVersion];
    if (os.patchVersion) version = [version stringByAppendingFormat:@".%ld", (long)os.patchVersion];
    BOOL tools = Executable(@[@"/Library/Developer/CommandLineTools/usr/bin/clang", @"/Applications/Xcode.app/Contents/Developer/usr/bin/clang"]) != nil;
    NSURL *ports = Executable(@[@"/opt/local/bin/port"]);
    NSMutableDictionary *editors = [NSMutableDictionary dictionary];
    for (NSString *home in @[@"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
        NSURL *code = Executable(@[[home stringByAppendingPathComponent:@"Visual Studio Code.app/Contents/Resources/app/bin/code"]]);
        NSURL *cursor = Executable(@[[home stringByAppendingPathComponent:@"Cursor.app/Contents/Resources/app/bin/cursor"]]);
        if (code && !editors[@"vscode"]) editors[@"vscode"] = code;
        if (cursor && !editors[@"cursor"]) editors[@"cursor"] = cursor;
    }
#ifdef DEVCLOUD_TESTING
    if (Override(@"DEVCLOUD_FAKE_ARCH")) appleSilicon = [Override(@"DEVCLOUD_FAKE_ARCH") isEqual:@"arm64"];
    if (Override(@"DEVCLOUD_FAKE_MACOS")) version = Override(@"DEVCLOUD_FAKE_MACOS");
    if (Override(@"DEVCLOUD_FAKE_CLT")) tools = [Override(@"DEVCLOUD_FAKE_CLT") isEqual:@"1"];
    if (Override(@"DEVCLOUD_PORT_PATH")) ports = Executable(@[Override(@"DEVCLOUD_PORT_PATH")]);
    if (Override(@"DEVCLOUD_FAKE_EDITORS")) [editors removeAllObjects];
#endif
    return [self environmentWithAppleSilicon:appleSilicon macOS:version commandLineTools:tools homebrew:SetupInstaller.homebrew macPorts:ports editors:editors];
}

- (SetupBackend)backend {
    if (_homebrew) return SetupBackendHomebrew;
    if (_macPorts) return SetupBackendMacPorts;
    return SetupBackendNone;
}

- (NSString *)backendName {
    switch (self.backend) {
        case SetupBackendHomebrew: return @"Homebrew";
        case SetupBackendMacPorts: return @"MacPorts";
        case SetupBackendNone: return nil;
    }
}

- (BOOL)homebrewSupported { return _appleSilicon && _macOSVersion.integerValue >= 15; }

- (NSString *)machineDescription {
    return [NSString stringWithFormat:@"%@ · macOS %@", _appleSilicon ? @"Apple silicon" : @"Intel", _macOSVersion];
}

- (NSString *)packageManagerAdvice {
    if (self.homebrewSupported) return @"Install Homebrew from brew.sh. DevCloud uses it to install your tools and apps.";
    if (_appleSilicon) return [NSString stringWithFormat:@"Homebrew’s installer needs macOS 15 or later, so DevCloud uses MacPorts here. Download the MacPorts installer for macOS %@, then choose Check Again.", _macOSVersion];
    return [NSString stringWithFormat:@"Homebrew no longer installs on Intel Macs, so DevCloud uses MacPorts here. Download the MacPorts installer for macOS %@, then choose Check Again.", _macOSVersion];
}

- (NSURL *)packageManagerDownload {
    return [NSURL URLWithString:self.homebrewSupported ? @"https://brew.sh" : @"https://www.macports.org/install.php"];
}
@end

BOOL SetupInstallCommandLineTools(NSError **error) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/xcode-select"];
    task.arguments = @[@"--install"];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    return [task launchAndReturnError:error];
}
