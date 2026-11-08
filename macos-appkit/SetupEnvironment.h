#import <Foundation/Foundation.h>

// What this Mac can use to install a backup, checked from fixed locations only.
// Homebrew's installer now supports Apple silicon only, so Intel Macs use MacPorts.
typedef NS_ENUM(NSInteger, SetupBackend) { SetupBackendNone, SetupBackendHomebrew, SetupBackendMacPorts };

@interface SetupEnvironment : NSObject
+ (instancetype)current;
// For tests: explicit facts instead of probing.
+ (instancetype)environmentWithAppleSilicon:(BOOL)appleSilicon macOS:(NSString *)version commandLineTools:(BOOL)tools
                                   homebrew:(NSURL *)homebrew macPorts:(NSURL *)macPorts editors:(NSDictionary<NSString *, NSURL *> *)editors;

@property(nonatomic, readonly) BOOL appleSilicon;
@property(nonatomic, copy, readonly) NSString *macOSVersion;
@property(nonatomic, readonly) BOOL commandLineTools;
@property(nonatomic, copy, readonly) NSURL *homebrew;
@property(nonatomic, copy, readonly) NSURL *macPorts;
// Command-line tools inside installed editors, keyed "vscode" and "cursor".
@property(nonatomic, copy, readonly) NSDictionary<NSString *, NSURL *> *editors;
// Homebrew when it's installed (even an older Intel install), else MacPorts, else none.
@property(nonatomic, readonly) SetupBackend backend;
@property(nonatomic, copy, readonly) NSString *backendName;  // "Homebrew", "MacPorts" or nil
// Homebrew's installer works here: Apple silicon on macOS 15 or later.
@property(nonatomic, readonly) BOOL homebrewSupported;

// One-line description of the chip and macOS, e.g. "Intel · macOS 15.7".
- (NSString *)machineDescription;
// What to install next when no package manager is present, and where to get it.
- (NSString *)packageManagerAdvice;
- (NSURL *)packageManagerDownload;
@end

// Opens Apple's own Command Line Tools installer.
BOOL SetupInstallCommandLineTools(NSError **error);
