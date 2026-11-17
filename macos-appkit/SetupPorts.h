#import <Foundation/Foundation.h>
#import "SetupInstaller.h"

// Installing a Homebrew backup on a Mac that uses MacPorts (every Intel Mac, since
// Homebrew's installer is Apple silicon only). Names differ between the two, so each
// formula maps to MacPorts ports to try in order. MacPorts needs administrator rights,
// so the install runs in a visible Terminal window where the user types their password
// for macOS (sudo); DevCloud never sees it and follows progress from a results file.

// Ports to try for a Homebrew formula, best first. Empty when the name isn't safe.
NSArray<NSString *> *SetupPortCandidates(NSString *formula);
// A Homebrew dependency that MacPorts installs on its own when a tool needs it.
BOOL SetupPortIsLibrary(NSString *formula);
// For a Homebrew cask: name, url (the developer's download page) and bundle (app
// file name), or nil when DevCloud has no reviewed link.
NSDictionary<NSString *, NSString *> *SetupAppDownload(NSString *cask);
// Installed port names from `port -q installed` output, lowercased.
NSSet<NSString *> *SetupInstalledPorts(NSString *output);
// The Terminal script for `formulae` (Homebrew names). Values come from the fixed
// mapping or strict name checks, and every value is quoted.
// `candidates` (formula → ports) overrides the built-in mapping, e.g. with cloud recommendations.
// Ready-made packages only unless `buildFromSource`, so nothing compiles for hours unasked.
NSString *SetupPortsScript(NSArray<NSString *> *formulae, NSDictionary<NSString *, NSArray<NSString *> *> *candidates,
                           BOOL buildFromSource, NSString *portPath, NSString *sudoPath, NSString *resultsPath);
// Built-in advice for tools MacPorts handles badly, e.g. MongoDB; nil otherwise.
NSString *SetupPortNote(NSString *formula);
// Checks a cloud recommendations response. Returns candidates (formula → validated ports,
// possibly empty), libraries (set), notes (formula → short text), managerNote, toolsNote,
// recommended ("homebrew"/"macports"), or nil when the response isn't usable.
NSDictionary *SetupParseRecommendations(id payload);
NSDictionary *SetupParsePlan(id payload, NSString *manager);
// Per formula: state (SetupItemState) and port, read from the results file text.
NSDictionary<NSString *, NSDictionary *> *SetupPortsResults(NSString *text, BOOL *finished, BOOL *authenticationFailed);

// Runs SetupPortsScript in Terminal and follows its results file.
@interface SetupPortsInstaller : NSObject
- (instancetype)initWithItems:(NSArray<NSDictionary *> *)items portPath:(NSURL *)port candidates:(NSDictionary<NSString *, NSArray<NSString *> *> *)candidates
               buildFromSource:(BOOL)buildFromSource;
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, readonly) BOOL finished;
@property(nonatomic, readonly) BOOL authenticationFailed;
@property(nonatomic, readonly) NSUInteger total;
@property(nonatomic, copy) void (^onChange)(void);
- (SetupItemState)stateFor:(NSString *)name;
- (NSString *)portFor:(NSString *)name;   // the MacPorts name used, once known
- (NSArray<NSString *> *)missing;         // formulae MacPorts doesn't carry
- (NSArray<NSString *> *)needsBuild;      // no ready-made package; would compile from source
- (BOOL)start:(NSError **)error;
// Stops following progress; Terminal keeps running anything already started.
- (void)stopWaiting;
@end

// Installs VS Code and Cursor extensions with each editor's own command-line tool.
@interface SetupExtensionsInstaller : NSObject
- (instancetype)initWithItems:(NSArray<NSDictionary *> *)items editors:(NSDictionary<NSString *, NSURL *> *)editors;
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, readonly) BOOL finished;
@property(nonatomic, readonly) NSUInteger total;
@property(nonatomic, copy) void (^onChange)(void);
- (SetupItemState)stateFor:(NSString *)name;
- (BOOL)start:(NSError **)error;
- (void)cancel;
@end
