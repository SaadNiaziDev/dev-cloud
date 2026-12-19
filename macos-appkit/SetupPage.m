#import "Pages.h"
#import "CloudAccount.h"
#import "SetupFile.h"
#import "SetupInstaller.h"
#import "SettingsFiles.h"
#import "SettingsVault.h"
#import "SetupEnvironment.h"
#import "SetupPorts.h"

static NSString *const KindTitles[] = {@"Command-line tools", @"Apps", @"VS Code extensions", @"Cursor extensions"};
static NSString *const InstallKinds[] = {@"brew", @"cask", @"vscode", @"cursor"};
static NSString *const LastSetupBackup = @"DevCloudLastSetupBackup";

@implementation SetupPage {
    PageScrollView *_scroll;
    CloudAccount *_account;
    NSString *_backupIdentifier;
    NSDictionary *_backup;
    NSArray<NSDictionary *> *_items;
    NSMutableSet<NSString *> *_skipped;
    NSMutableDictionary<NSString *, NSButton *> *_checkboxes;
    NSMutableDictionary<NSString *, NSTextField *> *_statuses;
    NSTextField *_summary;
    NSTextField *_progress;
    NSButton *_install;
    SetupInstaller *_installer;
    NSString *_error;
    BOOL _loading;
    NSUInteger _version;
    NSArray<NSDictionary *> *_settings;               // decrypted entries, once unlocked
    NSMutableSet<NSString *> *_settingsSkipped;       // paths the user unticked
    NSMutableDictionary<NSString *, NSString *> *_settingsResult;
    BOOL _unlocking;
    SetupEnvironment *_environment;
    SetupPortsInstaller *_ports;
    SetupExtensionsInstaller *_extensions;
    NSSet<NSString *> *_installedPorts;
    BOOL _libraryDefaultsApplied;
    NSDictionary *_recommendations;      // validated cloud advice for this Mac, or nil
    NSString *_recommendationsKey;
    NSDictionary *_plannedItems;
    NSDictionary *_brewPackages;
    BOOL _checkingPlan;
}

- (instancetype)initWithHost:(id<PageHost>)host {
    if ((self = [super initWithHost:host])) {
        _scroll = [[PageScrollView alloc] initWithMaxWidth:760];
        Pin(_scroll, self, NSEdgeInsetsZero);
        _account = CloudAccount.shared;
        _skipped = [NSMutableSet set];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountChanged:) name:CloudAccountDidChangeNotification object:_account];
        [self accountChanged:nil];
    }
    return self;
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

// Opens the newest backup from another Mac, or this Mac's newest, once backups arrive.
- (void)accountChanged:(NSNotification *)notification {
    NSArray *backups = _account.backups;
    if (_backupIdentifier && ![[backups valueForKey:@"identifier"] containsObject:_backupIdentifier]) {
        _backupIdentifier = nil;
        _backup = nil;
    }
    if (!_backupIdentifier && backups.count) {
        NSDictionary *chosen = backups.firstObject;
        for (NSDictionary *backup in backups) if (![backup[@"this_mac"] boolValue]) { chosen = backup; break; }
        NSString *previous = [NSUserDefaults.standardUserDefaults stringForKey:LastSetupBackup];
        for (NSDictionary *backup in backups) if ([backup[@"identifier"] isEqual:previous]) { chosen = backup; break; }
        [self load:chosen[@"identifier"]];
    }
    [self reload];
}

- (void)load:(NSString *)identifier {
    _backupIdentifier = identifier;
    [NSUserDefaults.standardUserDefaults setObject:identifier forKey:LastSetupBackup];
    _backup = nil;
    _plannedItems = nil;
    _recommendations = nil;
    _recommendationsKey = nil;
    _brewPackages = nil;
    _checkingPlan = NO;
    _installer = nil;
    _ports = nil;
    _extensions = nil;
    _error = nil;
    _loading = YES;
    [_skipped removeAllObjects];
    _settings = nil;
    _settingsSkipped = [NSMutableSet set];
    _settingsResult = [NSMutableDictionary dictionary];
    _unlocking = NO;
    _libraryDefaultsApplied = NO;
    _version++;
    [self refreshEnvironment];
    __weak SetupPage *weakSelf = self;
    [_account downloadBackup:identifier completion:^(NSData *data, NSError *error) {
        SetupPage *page = weakSelf;
        if (!page || ![identifier isEqual:page->_backupIdentifier]) return;
        id inventory = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        page->_loading = NO;
        page->_backup = [inventory isKindOfClass:NSDictionary.class] ? inventory : nil;
        page->_error = page->_backup ? nil : (error.localizedDescription ?: @"That backup couldn’t be read.");
        page->_version++;
        [page reload];
    }];
}

- (NSString *)signature {
    ScanModel *model = self.model;
    return [NSString stringWithFormat:@"%lu|%ld|%@|%d|%d|%@", (unsigned long)_version, (long)_account.state,
        [[_account.backups valueForKey:@"identifier"] componentsJoinedByString:@","], model.scanning, model.report != nil, model.lastScanDate];
}

#pragma mark Layout

- (void)rebuild {
    NSMutableArray *sections = [NSMutableArray array];
    [sections addObject:HStack(12, @[Label(@"Set up this Mac", 20, NSFontWeightSemibold, ThemeTextColor()), Spacer(), [self backupPicker]])];
    [sections addObject:WrappingLabel(@"Install the tools, apps and editor extensions from a backup. DevCloud checks this Mac first, then installs only what you select with Homebrew or MacPorts.", 13, ThemeSubColor())];
    if (_error) [sections addObject:WrappingLabel(_error, 13, NSColor.systemOrangeColor)];
    _checkboxes = [NSMutableDictionary dictionary];
    _statuses = [NSMutableDictionary dictionary];
    _summary = nil;
    _progress = nil;
    _install = nil;

    if (!_account.backups.count) {
        [sections addObject:[self card:@"No backups yet"
                                  body:@"On your old Mac, open DevCloud and choose Back Up Now on the Backup page. The backup appears here."
                               actions:@[PushButton(@"Refresh", NO, self, @selector(refresh:)), PushButton(@"Back Up This Mac", YES, self, @selector(showBackup:))]]];
        [_scroll setSections:sections];
        return;
    }
    if (_loading || !_backup) {
        if (_loading) [sections addObject:[self card:@"Loading backup…" body:@"Downloading and checking it against its recorded checksum." actions:@[]]];
        [_scroll setSections:sections];
        return;
    }

    if (!_environment) _environment = SetupEnvironment.current;
    _items = [self withInstalledState:SetupItems(_backup, self.model.report, nil) ?: @[]];
    [self applyLibraryDefaults];
    [self requestRecommendations];
    [sections addObject:[self readySection]];
    [sections addObject:[self summaryPanel]];
    for (NSUInteger index = 0; index < 4; index++) {
        NSView *section = [self sectionFor:InstallKinds[index] title:KindTitles[index]];
        if (section) [sections addObject:section];
    }
    NSView *settings = [self settingsSection];
    if (settings) [sections addObject:settings];
    NSView *signIns = [self signInSection];
    if (signIns) [sections addObject:signIns];
    NSView *manual = [self manualSteps];
    if (manual) [sections addObject:manual];
    [sections addObject:WrappingLabel(@"Package managers install their current versions, which may be newer than your backup. Keys, tokens and password files are never part of a backup.", 12, ThemeFaintColor())];
    [_scroll setSections:sections];
    [self updateSummary];
}

- (NSView *)backupPicker {
    NSArray *backups = _account.backups;
    if (!backups.count) return Spacer();
    NSPopUpButton *picker = [NSPopUpButton new];
    picker.target = self;
    picker.action = @selector(chooseBackup:);
    picker.accessibilityLabel = @"Backup to set up from";
    for (NSDictionary *backup in backups) {
        NSString *date = [NSDateFormatter localizedStringFromDate:backup[@"created"] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
        NSString *device = [backup[@"this_mac"] boolValue] ? @"This Mac" : ([backup[@"device_name"] isKindOfClass:NSString.class] ? backup[@"device_name"] : @"Another Mac");
        [picker addItemWithTitle:[NSString stringWithFormat:@"%@ · %@", device, date]];
        picker.lastItem.representedObject = backup[@"identifier"];
        if ([backup[@"identifier"] isEqual:_backupIdentifier]) [picker selectItem:picker.lastItem];
    }
    picker.enabled = !self.running;
    return picker;
}

- (NSView *)card:(NSString *)title body:(NSString *)body actions:(NSArray<NSView *> *)actions {
    NSStackView *stack = VStack(10, @[Label(title, 14, NSFontWeightSemibold, ThemeTextColor())]);
    FillWidth(WrappingLabel(body, 13, ThemeSubColor()), stack);
    if (actions.count) FillWidth(HStack(8, [@[Spacer()] arrayByAddingObjectsFromArray:actions]), stack);
    return PaddedPanel(stack, 20);
}

- (NSView *)summaryPanel {
    _summary = Label(@"", 15, NSFontWeightSemibold, ThemeTextColor());
    _progress = WrappingLabel(@"", 12, ThemeSubColor());
    _install = PushButton(@"Install…", YES, self, @selector(install:));
    NSButton *save = PushButton(@"Save Setup File…", NO, self, @selector(saveFile:));
    NSMutableArray *actions = [NSMutableArray arrayWithObjects:save, nil];
    if (self.running) {
        NSProgressIndicator *spinner = [NSProgressIndicator new];
        spinner.style = NSProgressIndicatorStyleSpinning;
        spinner.controlSize = NSControlSizeSmall;
        [spinner startAnimation:nil];
        [actions insertObject:spinner atIndex:0];
        [actions addObject:PushButton(_ports.running ? @"Stop Waiting" : @"Stop", NO, self, @selector(stop:))];
    } else {
        if (_installer.finished) [actions insertObject:PushButton(@"Show Log", NO, self, @selector(showLog:)) atIndex:0];
        NSUInteger builds = [self sourceBuildItems].count;
        if (builds) {
            [actions insertObject:PushButton([NSString stringWithFormat:@"Build %lu from Source…", (unsigned long)builds], NO, self, @selector(buildFromSource:)) atIndex:0];
        }
        [actions addObject:_install];
    }
    NSStackView *row = HStack(10, [@[_summary, Spacer()] arrayByAddingObjectsFromArray:actions]);
    NSStackView *stack = VStack(8, @[]);
    FillWidth(row, stack);
    FillWidth(_progress, stack);
    return PaddedPanel(stack, 20);
}

- (NSArray<NSDictionary *> *)itemsOfKind:(NSString *)kind {
    return [_items filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"kind == %@", kind]];
}

- (NSView *)sectionFor:(NSString *)kind title:(NSString *)title {
    NSArray *items = [self itemsOfKind:kind];
    if (!items.count) return nil;
    if (([kind isEqual:@"vscode"] || [kind isEqual:@"cursor"]) && !_environment.editors[kind]) {
        title = [title stringByAppendingString:[kind isEqual:@"vscode"] ? @" · install VS Code first" : @" · install Cursor first"];
    }
    NSUInteger present = [[items valueForKey:@"installed"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF == YES"]].count;
    NSButton *toggle = LinkButton(@"Select All", self, @selector(toggleSection:));
    toggle.identifier = kind;
    toggle.enabled = !self.running;
    toggle.accessibilityLabel = [@"Select or clear all " stringByAppendingString:title];
    NSString *caption = [NSString stringWithFormat:@"%lu in backup · %lu already on this Mac", (unsigned long)items.count, (unsigned long)present];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *item in items) {
        NSString *line = item[@"line"];
        BOOL installed = [item[@"installed"] boolValue];
        NSTextField *status = Label(@"", 12, NSFontWeightMedium, ThemeFaintColor());
        _statuses[line] = status;
        [self paint:status item:item];
        NSDictionary *download = [kind isEqual:@"cask"] ? SetupAppDownload(item[@"name"]) : nil;
        if ([kind isEqual:@"cask"] && _environment.backend != SetupBackendHomebrew && !installed) {
            // MacPorts doesn't carry Mac apps; send people to the developer's own download.
            NSTextField *name = Label(download[@"name"] ?: item[@"name"], 13, NSFontWeightRegular, ThemeTextColor());
            NSView *action = download ? ({ NSButton *open = PushButton(@"Download…", NO, self, @selector(openDownload:)); open.identifier = download[@"url"];
                                           open.accessibilityLabel = [@"Download " stringByAppendingString:download[@"name"]]; open; })
                                      : Label(@"Install from the developer’s website", 12, NSFontWeightRegular, ThemeFaintColor());
            NSStackView *row = HStack(12, @[name, Spacer(), action]);
            row.edgeInsets = NSEdgeInsetsMake(8, 14, 8, 14);
            [rows addObject:row];
            continue;
        }
        NSButton *box = [NSButton checkboxWithTitle:download[@"name"] ?: item[@"name"] target:self action:@selector(toggleItem:)];
        box.identifier = line;
        box.font = ThemeFont(13, NSFontWeightRegular);
        BOOL possible = [self canInstall:item];
        box.state = !installed && possible && ![_skipped containsObject:line] ? NSControlStateValueOn : NSControlStateValueOff;
        box.enabled = !installed && possible && !self.running && [self stateFor:item] != SetupItemDone;
        if (!installed) _checkboxes[line] = box;
        NSStackView *row = HStack(12, @[box, Spacer(), status]);
        row.edgeInsets = NSEdgeInsetsMake(8, 14, 8, 14);
        [rows addObject:row];
    }
    return SectionWithHeader(SectionHeader(title, caption, toggle), ListPanel(rows));
}

- (NSView *)manualSteps {
    NSArray *steps = [self itemsOfKind:@"step"];
    NSArray *missing = [steps filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"installed == NO"]];
    if (!missing.count) return nil;
    NSMutableArray *commands = [NSMutableArray array];
    for (NSDictionary *item in missing) [commands addObject:[item[@"line"] substringFromIndex:2]];
    NSStackView *body = VStack(6, @[]);
    FillWidth(MonoLabel([commands componentsJoinedByString:@"\n"], 12, ThemeTextColor()), body);
    NSButton *copy = PushButton(@"Copy Commands", NO, self, @selector(copySteps:));
    copy.identifier = [commands componentsJoinedByString:@"\n"];
    return SectionWithHeader(SectionHeader(@"Finish in Terminal", @"Runtime versions, after the installs above", copy), PaddedPanel(body, 14));
}

- (void)paint:(NSTextField *)status item:(NSDictionary *)item {
    NSString *text = @"";
    NSColor *color = ThemeFaintColor();
    SetupItemState state = [self stateFor:item];
    if ([item[@"installed"] boolValue]) text = @"On this Mac";
    else if (state != SetupItemWaiting) {
        switch (state) {
            case SetupItemInstalling: text = @"Installing…"; color = NSColor.systemBlueColor; break;
            case SetupItemDone: text = @"Installed"; color = NSColor.systemGreenColor; break;
            case SetupItemFailed:
                text = [_ports.needsBuild containsObject:item[@"name"]] ? @"No ready-made package"
                     : ([_ports.missing containsObject:item[@"name"]] ? @"Not in MacPorts" : @"Not installed");
                color = [_ports.needsBuild containsObject:item[@"name"]] ? NSColor.systemOrangeColor : NSColor.systemRedColor;
                break;
            case SetupItemWaiting: break;
        }
    } else if ([self planFor:item]) {
        NSDictionary *plan = [self planFor:item];
        NSString *package = [plan[@"candidates"] firstObject];
        text = [plan[@"needsBuild"] boolValue] ? @"Manual setup · requires a source build" :
            (package ? [NSString stringWithFormat:@"%@%@", [plan[@"status"] isEqual:@"older"] ? @"Older version · " : @"", package] : @"Manual setup");
        status.toolTip = plan[@"advice"] ?: plan[@"note"];
    } else if ([item[@"kind"] isEqual:@"brew"] && _environment.backend == SetupBackendMacPorts && ![self portsFor:item[@"name"]].count &&
               (_recommendations[@"notes"][item[@"name"]] || SetupPortNote(item[@"name"]))) {
        text = _recommendations[@"notes"][item[@"name"]] ?: SetupPortNote(item[@"name"]);
        status.toolTip = text;
        status.lineBreakMode = NSLineBreakByTruncatingTail;
    } else if ([item[@"kind"] isEqual:@"brew"] && _environment.backend == SetupBackendMacPorts && [self isLibrary:item[@"name"]]) {
        text = @"Installed automatically when needed";
    } else if (![self canInstall:item]) {
        BOOL tool = [item[@"kind"] isEqual:@"brew"] || [item[@"kind"] isEqual:@"cask"];
        text = !tool ? @"" : (!_environment.commandLineTools ? @"Needs Command Line Tools" : (_environment.backend == SetupBackendNone ? @"Needs a package manager" : @""));
    }
    status.stringValue = text;
    status.textColor = color;
}

- (NSArray<NSDictionary *> *)selectedItems {
    NSMutableArray *selected = [NSMutableArray array];
    for (NSDictionary *item in _items) {
        BOOL done = [self stateFor:item] == SetupItemDone;
        if ([self canInstall:item] && ![item[@"installed"] boolValue] && !done && ![_skipped containsObject:item[@"line"]]) [selected addObject:item];
    }
    return selected;
}

- (void)updateSummary {
    NSUInteger count = self.selectedItems.count;
    NSUInteger present = 0, installable = 0;
    for (NSDictionary *item in _items) if (SetupItemInstallable(item) || [item[@"kind"] isEqual:@"cursor"]) { installable++; if ([item[@"installed"] boolValue]) present++; }
    if (_ports.running) {
        _summary.stringValue = [NSString stringWithFormat:@"Installing %lu tools with MacPorts…", (unsigned long)_ports.total];
        _progress.stringValue = @"Follow along in the Terminal window and enter your Mac password there when asked. Each item here updates as it finishes.";
    } else if (_extensions.running && !_installer.running) {
        _summary.stringValue = [NSString stringWithFormat:@"Installing %lu extensions…", (unsigned long)_extensions.total];
        _progress.stringValue = @"Using each editor’s own command-line tool.";
    } else if (_installer.running) {
        _summary.stringValue = [NSString stringWithFormat:@"Installing %lu items…", (unsigned long)_installer.total];
        _progress.stringValue = _installer.lastLine ?: @"Starting Homebrew…";
    } else if (_installer.finished || _ports.finished || _extensions.finished) {
        NSUInteger failed = 0, attempted = 0;
        for (NSDictionary *item in _items) {
            SetupItemState state = [self stateFor:item];
            if (state == SetupItemDone || state == SetupItemFailed) attempted++;
            if (state == SetupItemFailed) failed++;
        }
        NSUInteger installed = attempted - failed;
        if (_ports.authenticationFailed) {
            _summary.stringValue = @"Nothing was installed";
            _progress.stringValue = @"MacPorts needs your Mac password in the Terminal window. Choose Install again and enter it when asked.";
            _install.title = @"Install…";
            _install.enabled = self.selectedItems.count > 0;
            return;
        }
        _summary.stringValue = failed ? [NSString stringWithFormat:@"Installed %lu · %lu couldn’t be installed", (unsigned long)installed, (unsigned long)failed]
                                      : [NSString stringWithFormat:@"Installed %lu items", (unsigned long)installed];
        if (_ports.needsBuild.count) {
            _progress.stringValue = [NSString stringWithFormat:@"%lu %@ no ready-made package for this Mac. Build from Source compiles them, which can take hours; or install them from the developer’s website.",
                                     (unsigned long)_ports.needsBuild.count, _ports.needsBuild.count == 1 ? @"has" : @"have"];
        } else _progress.stringValue = !failed ? @"Your tools are ready. Finish the steps below in Terminal, if any."
            : (_ports.finished ? @"Items marked “Not in MacPorts” have no MacPorts version; install them from the developer’s website. The Terminal window shows why others failed."
                               : @"Show Log has Homebrew’s reason. Apps that need your password can be installed from Terminal with `brew install --cask <name>`.");
    } else {
        _summary.stringValue = count ? [NSString stringWithFormat:@"%lu to install", (unsigned long)count] : @"Nothing selected";
        _progress.stringValue = [NSString stringWithFormat:@"%lu of %lu items from this backup are already on this Mac.", (unsigned long)present, (unsigned long)installable];
        if (_checkingPlan) _progress.stringValue = @"Checking package compatibility for this Mac…";
    }
    _install.title = count ? [NSString stringWithFormat:@"Install %lu…", (unsigned long)count] : @"Install…";
    _install.enabled = count > 0 && !self.running && !self.model.scanning;
}

#pragma mark Environment

- (BOOL)running { return _installer.running || _ports.running || _extensions.running; }

- (SetupItemState)stateFor:(NSDictionary *)item {
    NSString *kind = item[@"kind"], *name = item[@"name"];
    if ([kind isEqual:@"vscode"] || [kind isEqual:@"cursor"]) return _extensions ? [_extensions stateFor:name] : SetupItemWaiting;
    if (_ports && [kind isEqual:@"brew"]) return [_ports stateFor:name];
    return _installer ? [_installer stateFor:_brewPackages[item[@"line"]] ?: name] : SetupItemWaiting;
}

- (NSDictionary *)planFor:(NSDictionary *)item {
    return _plannedItems[[NSString stringWithFormat:@"%@:%@", item[@"kind"], item[@"name"]]];
}

- (NSArray<NSString *> *)portsFor:(NSString *)formula {
    NSDictionary *plan = _plannedItems[[@"brew:" stringByAppendingString:formula]];
    if (plan) {
        NSString *candidate = [plan[@"candidates"] firstObject];
        return candidate ? @[candidate] : @[];
    }
    return _recommendations[@"candidates"][formula] ?: SetupPortCandidates(formula);
}

- (BOOL)isLibrary:(NSString *)formula {
    return SetupPortIsLibrary(formula) || [_recommendations[@"libraries"] containsObject:formula];
}

// The cloud decides what fits this Mac's chip and macOS, so rules improve without an app update.
// Offline or on an older server, the app keeps its built-in rules.
- (void)requestRecommendations {
    SetupEnvironment *env = _environment;
    NSString *version = [env.macOSVersion rangeOfString:@"^[0-9]{1,2}(\\.[0-9]{1,2}){0,2}$" options:NSRegularExpressionSearch].location != NSNotFound ? env.macOSVersion : nil;
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%@|%d|%d", _backupIdentifier, (long)env.backend, env.macOSVersion, env.appleSilicon, env.commandLineTools];
    if (!version || !_backupIdentifier || [key isEqual:_recommendationsKey]) return;
    _recommendationsKey = key;
    _plannedItems = nil;
    _recommendations = nil;
    _checkingPlan = env.backend != SetupBackendNone;
    NSMutableArray *formulae = [NSMutableArray array];
    for (NSDictionary *item in _items) if ([item[@"kind"] isEqual:@"brew"] && formulae.count < 2000) [formulae addObject:item[@"name"]];
    NSString *manager = env.backend == SetupBackendHomebrew ? @"homebrew" : (env.backend == SetupBackendMacPorts ? @"macports" : @"none");
    NSString *arch = env.appleSilicon ? @"aarch64" : @"x86_64";
    NSDictionary *request = @{@"architecture": arch, @"os_version": version,
                              @"backend": manager,
                              @"formulae": formulae};
    __weak SetupPage *weakSelf = self;
    void (^receiveLegacy)(NSDictionary *, NSError *) = ^(NSDictionary *payload, NSError *error) {
        SetupPage *page = weakSelf;
        NSDictionary *parsed = SetupParseRecommendations(payload);
        if (!page || ![key isEqual:page->_recommendationsKey]) return;
        page->_checkingPlan = NO;
        page->_recommendations = parsed;
        if (!page.running) page->_libraryDefaultsApplied = NO;
        page->_version++;
        [page reload];
    };
    if ([manager isEqual:@"none"]) { [_account setupRecommendations:request completion:receiveLegacy]; return; }
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *item in _items) {
        NSString *kind = [item[@"kind"] isEqual:@"brew"] ? @"formula" : ([item[@"kind"] isEqual:@"cask"] ? @"cask" : nil);
        if (!kind || items.count >= 600 || [item[@"name"] length] > 80) continue;
        NSMutableDictionary *entry = [@{@"kind": kind, @"name": item[@"name"]} mutableCopy];
        NSString *wanted = item[@"version"];
        if (wanted.length <= 40 && [wanted rangeOfString:@"\\A[0-9A-Za-z][0-9A-Za-z._+-]*\\z" options:NSRegularExpressionSearch].location != NSNotFound && wanted.length) entry[@"version"] = wanted;
        [items addObject:entry];
    }
    NSMutableDictionary *planRequest = [@{@"target": @{@"architecture": arch, @"os_version": version, @"package_manager": manager,
                                                        @"command_line_tools": @(env.commandLineTools)}, @"items": items, @"verify": @YES,
                                        @"assistant": @YES} mutableCopy];
    NSDictionary *source = _backup[@"host"];
    NSString *sourceVersion = source[@"os_version"], *sourceArch = source[@"architecture"];
    if ([sourceVersion isKindOfClass:NSString.class] && [@[@"aarch64", @"x86_64"] containsObject:sourceArch ?: @""] &&
        [sourceVersion rangeOfString:@"\\A[0-9]{1,2}(\\.[0-9]{1,2}){0,2}\\z" options:NSRegularExpressionSearch].location != NSNotFound) {
        planRequest[@"source"] = @{@"architecture": sourceArch, @"os_version": sourceVersion};
    }
    [_account setupPlan:planRequest completion:^(NSDictionary *payload, NSError *error) {
        SetupPage *page = weakSelf;
        if (!page || ![key isEqual:page->_recommendationsKey]) return;
        NSDictionary *plan = SetupParsePlan(payload, manager);
        if (!plan) { [page->_account setupRecommendations:request completion:receiveLegacy]; return; }
        page->_checkingPlan = NO;
        page->_plannedItems = plan;
        page->_version++;
        [page reload];
    }];
}

// Whether this Mac has what the item needs: a package manager for tools, the editor for extensions.
- (BOOL)canInstall:(NSDictionary *)item {
    NSString *kind = item[@"kind"];
    if ([kind isEqual:@"vscode"] || [kind isEqual:@"cursor"]) return _environment.editors[kind] != nil;
    if (_checkingPlan) return NO;
    // Package managers build some tools from source, which needs Apple's Command Line Tools.
    if (!_environment.commandLineTools) return NO;
    NSDictionary *planned = [self planFor:item];
    if (planned) return ![planned[@"needsBuild"] boolValue] && [planned[@"candidates"] count] > 0;
    if ([_ports.missing containsObject:item[@"name"]] || [_ports.needsBuild containsObject:item[@"name"]]) return NO;
    if ([kind isEqual:@"cask"]) return _environment.backend == SetupBackendHomebrew;
    if ([kind isEqual:@"brew"]) return _environment.backend == SetupBackendHomebrew ||
        (_environment.backend == SetupBackendMacPorts && [self portsFor:item[@"name"]].count > 0);
    return NO;
}

// On MacPorts, a tool counts as present when one of its MacPorts names is installed; apps count when their app is.
- (NSArray<NSDictionary *> *)withInstalledState:(NSArray<NSDictionary *> *)items {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *item in items) {
        BOOL present = [item[@"installed"] boolValue];
        NSString *package = [[self planFor:item][@"candidates"] firstObject];
        if (package && _environment.backend == SetupBackendHomebrew && self.model.report) {
            NSString *provider = [item[@"kind"] isEqual:@"cask"] ? @"homebrew_cask" : @"homebrew_formula";
            present = NO;
            for (NSDictionary *installed in self.model.report[@"resources"]) {
                if ([installed[@"installation_provider"] isEqual:provider] && [installed[@"provider_package_id"] isEqual:package]) { present = YES; break; }
            }
        } else if (package && _environment.backend == SetupBackendMacPorts && [item[@"kind"] isEqual:@"brew"]) {
            present = [_installedPorts containsObject:package.lowercaseString];
        }
        if (!present && [item[@"kind"] isEqual:@"brew"] && _installedPorts.count) {
            for (NSString *candidate in [self portsFor:item[@"name"]]) if ([_installedPorts containsObject:candidate.lowercaseString]) present = YES;
        }
        NSDictionary *download = [item[@"kind"] isEqual:@"cask"] ? SetupAppDownload(item[@"name"]) : nil;
        if (!present && [download[@"bundle"] hasSuffix:@".app"]) {
            for (NSString *folder in @[@"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
                if ([NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:download[@"bundle"]]]) present = YES;
            }
        }
        NSMutableDictionary *copy = [item mutableCopy];
        copy[@"installed"] = @(present);
        [result addObject:copy];
    }
    return result;
}

// MacPorts installs libraries on its own, so they start unticked there.
- (void)applyLibraryDefaults {
    if (_libraryDefaultsApplied || _environment.backend != SetupBackendMacPorts) return;
    _libraryDefaultsApplied = YES;
    for (NSDictionary *item in _items) if ([item[@"kind"] isEqual:@"brew"] && [self isLibrary:item[@"name"]]) [_skipped addObject:item[@"line"]];
}

- (void)refreshEnvironment {
    SetupEnvironment *probe = SetupEnvironment.current;
    _environment = probe;
    NSURL *port = _environment.macPorts;
    if (!port) { _installedPorts = nil; return; }
    __weak SetupPage *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSTask *task = [NSTask new];
        task.executableURL = port;
        task.arguments = @[@"-q", @"installed"];
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        NSString *output = @"";
        if ([task launchAndReturnError:nil]) {
            NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
            [task waitUntilExit];
            output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        }
        NSSet *installed = SetupInstalledPorts(output);
        dispatch_async(dispatch_get_main_queue(), ^{
            SetupPage *page = weakSelf;
            if (!page || page->_environment != probe) return;
            page->_installedPorts = installed;
            page->_version++;
            [page reload];
        });
    });
}

- (NSView *)readyRow:(NSString *)title detail:(NSString *)detail ok:(BOOL)ok action:(NSView *)action {
    NSImageView *mark = SymbolView(ok ? @"checkmark.circle.fill" : @"exclamationmark.circle.fill", 15, NSFontWeightRegular,
                                   ok ? NSColor.systemGreenColor : NSColor.systemOrangeColor);
    mark.accessibilityLabel = ok ? @"Ready" : @"Needs attention";
    NSStackView *text = VStack(2, @[Label(title, 13, NSFontWeightMedium, ThemeTextColor())]);
    FillWidth(WrappingLabel(detail, 12, ThemeSubColor()), text);
    NSStackView *top = HStack(12, @[mark, text]);
    top.alignment = NSLayoutAttributeTop;
    NSStackView *row = VStack(8, @[]);
    FillWidth(top, row);
    if (action) FillWidth(HStack(8, @[Spacer(), action]), row);
    row.edgeInsets = NSEdgeInsetsMake(10, 14, 10, 14);
    return row;
}

// The new-Mac checklist: what this Mac has, what it needs, and the one next step for each.
- (NSView *)readySection {
    SetupEnvironment *env = _environment;
    NSMutableArray *rows = [NSMutableArray array];
    [rows addObject:[self readyRow:@"This Mac" detail:env.machineDescription ok:YES action:nil]];
    NSButton *tools = env.commandLineTools ? nil : PushButton(@"Install…", NO, self, @selector(installCommandLineTools:));
    [rows addObject:[self readyRow:@"Apple Command Line Tools"
                            detail:env.commandLineTools ? @"Installed. You don’t need the full Xcode app." : @"Needed by Homebrew and MacPorts. Opens Apple’s small installer, not the full Xcode app; it takes a few minutes."
                                ok:env.commandLineTools action:tools]];
    NSButton *download = nil;
    BOOL useHomebrew = _recommendations[@"recommended"] ? [_recommendations[@"recommended"] isEqual:@"homebrew"] : env.homebrewSupported;
    if (env.backend == SetupBackendNone) {
        download = PushButton(useHomebrew ? @"Get Homebrew…" : @"Get MacPorts…", NO, self, @selector(openPackageManager:));
    }
    BOOL unsupportedHomebrew = env.backend == SetupBackendHomebrew && !useHomebrew;
    NSString *managerDetail = env.backend == SetupBackendNone || unsupportedHomebrew ? (_recommendations[@"managerNote"] ?: env.packageManagerAdvice)
        : [NSString stringWithFormat:@"%@ is installed%@", env.backendName,
           env.backend == SetupBackendMacPorts ? @". Tools install from MacPorts; apps link to their developers’ downloads." : @"."];
    [rows addObject:[self readyRow:@"Package manager" detail:managerDetail ok:env.backend != SetupBackendNone && !unsupportedHomebrew action:download]];
    for (NSString *editor in @[@"vscode", @"cursor"]) {
        if (![self itemsOfKind:editor].count) continue;
        BOOL found = env.editors[editor] != nil;
        NSString *name = [editor isEqual:@"vscode"] ? @"VS Code" : @"Cursor";
        [rows addObject:[self readyRow:[name stringByAppendingString:@" extensions"]
                                detail:found ? [NSString stringWithFormat:@"%@ is installed; its extensions install with its own tool.", name]
                                             : [NSString stringWithFormat:@"Install %@ first (see Apps below), then choose Check Again.", name]
                                    ok:found action:nil]];
    }
    NSButton *again = LinkButton(@"Check Again", self, @selector(checkAgain:));
    BOOL ready = env.commandLineTools && env.backend != SetupBackendNone;
    return SectionWithHeader(SectionHeader(@"Ready check", ready ? @"This Mac is ready to install your backup" : @"Finish these first, then choose Check Again", again), ListPanel(rows));
}

- (void)installCommandLineTools:(id)sender {
    NSError *error = nil;
    if (SetupInstallCommandLineTools(&error)) [self.host toast:@"Apple’s installer is opening" detail:@"Follow its steps, then choose Check Again"];
    else [self.host toast:@"Couldn’t open Apple’s installer" detail:@"Run xcode-select --install in Terminal"];
}

- (void)openPackageManager:(id)sender {
    BOOL useHomebrew = _recommendations[@"recommended"] ? [_recommendations[@"recommended"] isEqual:@"homebrew"] : _environment.homebrewSupported;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:useHomebrew ? @"https://brew.sh" : @"https://www.macports.org/install.php"]];
}
- (void)openDownload:(NSButton *)sender {
    NSURL *url = [NSURL URLWithString:sender.identifier];
    if ([url.scheme isEqual:@"https"]) [NSWorkspace.sharedWorkspace openURL:url];
}

#pragma mark Settings files

- (NSView *)signInSection {
    NSSet *tools = [NSSet setWithArray:[_backup[@"resources"] valueForKey:@"canonical_tool_id"] ?: @[]];
    NSMutableArray *rows = [NSMutableArray array];
    NSDictionary *labels = @{@"gh": @"GitHub CLI", @"awscli": @"AWS CLI", @"kubectl": @"Kubernetes", @"docker": @"Docker registries"};
    for (NSString *tool in @[@"gh", @"awscli", @"kubectl", @"docker"]) {
        if ([tools containsObject:tool]) [rows addObject:WrappingLabel(labels[tool], 13, ThemeTextColor())];
    }
    for (NSDictionary *entry in _settings) {
        if ([entry[@"path"] isEqual:@".cursor/mcp.json"]) {
            [rows addObject:WrappingLabel(@"GitHub MCP · authorize in Cursor after restoring the connection", 13, ThemeTextColor())];
            break;
        }
    }
    if (!rows.count) return nil;
    return SectionWithHeader(SectionHeader(@"Sign-ins to check", @"Use your existing account or credential provider", nil), PaddedPanel(VStack(8, rows), 14));
}

- (NSView *)settingsSection {
    if (!SettingsVaultWellFormed(_backup[@"settings_vault"])) return nil;
    if (!_settings) {
        NSButton *unlock = PushButton(_unlocking ? @"Unlocking…" : @"Unlock…", YES, self, @selector(unlockSettings:));
        unlock.enabled = !_unlocking;
        return SectionWithHeader(SectionHeader(@"Settings files", @"Encrypted with the password you set on your old Mac", nil),
            [self card:@"Settings are locked" body:@"Use the password from the Mac that made this backup. If that Mac still has the settings, you can make a new backup with a new password." actions:@[unlock]]);
    }
    NSMutableArray *rows = [NSMutableArray array];
    NSDictionary *names = [self appNames];
    for (NSDictionary *entry in _settings) {
        NSString *path = entry[@"path"];
        NSButton *box = [NSButton checkboxWithTitle:[@"~/" stringByAppendingString:path] target:self action:@selector(toggleSetting:)];
        box.identifier = path;
        box.font = ThemeFont(13, NSFontWeightRegular);
        box.state = [_settingsSkipped containsObject:path] ? NSControlStateValueOff : NSControlStateValueOn;
        box.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [box setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSString *result = _settingsResult[path];
        NSTextField *status = Label(result ?: names[entry[@"app"]] ?: @"Added file", 12, NSFontWeightMedium,
                                    !result ? ThemeFaintColor() : ([result hasPrefix:@"Restored"] ? NSColor.systemGreenColor : NSColor.systemRedColor));
        NSStackView *row = HStack(12, @[box, Spacer(), status]);
        row.edgeInsets = NSEdgeInsetsMake(8, 14, 8, 14);
        [rows addObject:row];
    }
    NSUInteger chosen = _settings.count - _settingsSkipped.count;
    NSButton *restore = PushButton(chosen ? [NSString stringWithFormat:@"Restore %lu…", (unsigned long)chosen] : @"Restore…", NO, self, @selector(restoreSettings:));
    restore.enabled = chosen > 0;
    NSString *caption = [NSString stringWithFormat:@"%lu %@ · files you replace are kept beside the new ones", (unsigned long)_settings.count, _settings.count == 1 ? @"file" : @"files"];
    return SectionWithHeader(SectionHeader(@"Settings files", caption, restore), ListPanel(rows));
}

- (NSDictionary *)appNames {
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (NSDictionary *app in SettingsCatalog()[@"apps"]) names[app[@"id"]] = app[@"name"];
    return names;
}

- (void)unlockSettings:(id)sender {
    NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 280, 24)];
    field.placeholderString = @"Settings password";
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Unlock settings";
    alert.informativeText = @"Enter the settings password you set on the Mac that made this backup.";
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    [alert addButtonWithTitle:@"Unlock"];
    [alert addButtonWithTitle:@"Cancel"];
    NSString *savedPassword = SettingsVaultStoredPassword();
    if (savedPassword.length) [alert addButtonWithTitle:@"Use Saved Password"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn && response != NSAlertThirdButtonReturn) return;
        NSDictionary *vault = self->_backup[@"settings_vault"];
        NSString *password = response == NSAlertThirdButtonReturn ? savedPassword : field.stringValue;
        NSString *identifier = self->_backupIdentifier;
        self->_unlocking = YES;
        self->_version++;
        [self reload];
        __weak SetupPage *weakSelf = self;
        // Key derivation is deliberately slow; keep it off the main thread.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *error = nil;
            NSArray *entries = SettingsVaultOpen(vault, password, &error);
            dispatch_async(dispatch_get_main_queue(), ^{
                SetupPage *page = weakSelf;
                if (!page || ![identifier isEqual:page->_backupIdentifier]) return;
                page->_unlocking = NO;
                page->_settings = entries;
                page->_version++;
                [page reload];
                if (!entries) [page.host toast:@"Couldn’t unlock settings" detail:error.localizedDescription];
            });
        });
    }];
}

- (void)toggleSetting:(NSButton *)sender {
    if (sender.state == NSControlStateValueOn) [_settingsSkipped removeObject:sender.identifier];
    else [_settingsSkipped addObject:sender.identifier];
    _version++;
    [self reload];
}

- (void)restoreSettings:(id)sender {
    NSMutableArray *chosen = [NSMutableArray array];
    for (NSDictionary *entry in _settings) if (![_settingsSkipped containsObject:entry[@"path"]]) [chosen addObject:entry];
    if (!chosen.count) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Restore %lu settings %@?", (unsigned long)chosen.count, chosen.count == 1 ? @"file" : @"files"];
    alert.informativeText = @"They’re written to the same places in your home folder. Any file they replace is kept beside it, named “.before-devcloud-” with the date. Open a new terminal or restart the app to see changes.";
    [alert addButtonWithTitle:@"Restore"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSURL *home = [NSURL fileURLWithPath:NSHomeDirectory()];
        NSUInteger restored = 0;
        for (NSDictionary *entry in chosen) {
            NSURL *kept = nil;
            NSError *error = nil;
            if (SettingsRestore(entry, home, &kept, &error)) {
                restored++;
                self->_settingsResult[entry[@"path"]] = kept ? @"Restored · old file kept" : @"Restored";
            } else {
                self->_settingsResult[entry[@"path"]] = @"Not restored";
            }
        }
        self->_version++;
        [self reload];
        [self.host toast:restored == chosen.count ? @"Settings restored" : @"Some settings weren’t restored"
                  detail:[NSString stringWithFormat:@"%lu of %lu files", (unsigned long)restored, (unsigned long)chosen.count]];
    }];
}

#pragma mark Actions

- (void)chooseBackup:(NSPopUpButton *)sender {
    NSString *identifier = sender.selectedItem.representedObject;
    if (identifier && ![identifier isEqual:_backupIdentifier]) { [self load:identifier]; [self reload]; }
}

- (void)refresh:(id)sender { [_account refreshBackups]; }
- (void)showBackup:(id)sender { [self.host showPage:PageBackup]; }
- (void)openHomebrew:(id)sender { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://brew.sh"]]; }
- (void)checkAgain:(id)sender {
    if (self.running) return;
    _libraryDefaultsApplied = NO;
    _recommendationsKey = nil;
    _plannedItems = nil;
    _recommendations = nil;
    [self refreshEnvironment];
    [self.model scan];
    _version++;
    [self reload];
}
- (void)saveFile:(id)sender { SaveSetupFile(self.window, self.host, _backup); }

- (void)toggleItem:(NSButton *)sender {
    if (sender.state == NSControlStateValueOn) [_skipped removeObject:sender.identifier];
    else [_skipped addObject:sender.identifier];
    [self updateSummary];
}

- (void)toggleSection:(NSButton *)sender {
    NSArray *lines = [[self itemsOfKind:sender.identifier] valueForKey:@"line"];
    BOOL anySkipped = NO;
    for (NSString *line in lines) if (_checkboxes[line] && [_skipped containsObject:line]) anySkipped = YES;
    for (NSString *line in lines) {
        NSButton *box = _checkboxes[line];
        if (!box) continue;
        if (anySkipped) [_skipped removeObject:line]; else [_skipped addObject:line];
        box.state = anySkipped ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [self updateSummary];
}

- (void)copySteps:(NSButton *)sender {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:sender.identifier forType:NSPasteboardTypeString];
    [self.host toast:@"Commands copied" detail:@"Paste them into Terminal after the installs finish"];
}

- (void)install:(id)sender {
    NSArray *selected = self.selectedItems;
    if (!selected.count || self.running) return;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary *packages = [NSMutableDictionary dictionary];
    NSMutableDictionary *portsByName = [_recommendations[@"candidates"] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSDictionary *item in selected) {
        NSDictionary *plan = [self planFor:item];
        NSString *package = [plan[@"candidates"] firstObject];
        [names addObject:package ?: item[@"name"]];
        if (!package) continue;
        packages[item[@"line"]] = package;
        if ([item[@"kind"] isEqual:@"brew"]) portsByName[item[@"name"]] = @[package];
    }
    NSString *list = [[names subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)6, names.count))] componentsJoinedByString:@", "];
    if (names.count > 6) list = [list stringByAppendingFormat:@" and %lu more", (unsigned long)(names.count - 6)];
    NSAlert *alert = [NSAlert new];
    BOOL ports = _environment.backend == SetupBackendMacPorts;
    alert.messageText = [NSString stringWithFormat:@"Install %lu items%@?", (unsigned long)selected.count, ports ? @" with MacPorts" : (_environment.backend == SetupBackendHomebrew ? @" with Homebrew" : @"")];
    alert.informativeText = ports
        ? [NSString stringWithFormat:@"%@.\n\nA Terminal window opens and runs MacPorts. macOS asks for your Mac password there; DevCloud never sees it. Keep DevCloud open to follow each item. Extensions install with each editor’s own tool.", list]
        : [NSString stringWithFormat:@"%@.\n\nHomebrew installs the available release of each selected package. Apps that need your password may need installing from Terminal afterwards.", list];
    [alert addButtonWithTitle:@"Install"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) [self startInstall:selected packages:packages portsByName:portsByName];
    }];
}

- (void)startInstall:(NSArray *)selected packages:(NSDictionary *)packages portsByName:(NSDictionary *)portsByName {
    NSPredicate *extensions = [NSPredicate predicateWithFormat:@"kind IN %@", @[@"vscode", @"cursor"]];
    NSArray *editorItems = [selected filteredArrayUsingPredicate:extensions];
    NSArray *packageItems = [selected filteredArrayUsingPredicate:[NSCompoundPredicate notPredicateWithSubpredicate:extensions]];
    __weak SetupPage *weakSelf = self;
    NSError *error = nil;
    if (packageItems.count && _environment.backend == SetupBackendMacPorts) {
        SetupPortsInstaller *ports = [[SetupPortsInstaller alloc] initWithItems:packageItems portPath:_environment.macPorts candidates:portsByName buildFromSource:NO];
        ports.onChange = ^{ [weakSelf installerChanged:nil]; };
        _ports = ports;
        if (![ports start:&error]) { _ports = nil; [self.host toast:@"Couldn’t start MacPorts" detail:error.localizedDescription]; return; }
    } else if (packageItems.count && _environment.backend == SetupBackendHomebrew) {
        NSMutableArray *brewItems = [NSMutableArray array];
        for (NSDictionary *item in packageItems) {
            NSString *package = packages[item[@"line"]];
            if (!package) { [brewItems addObject:item]; continue; }
            [brewItems addObject:@{@"kind": item[@"kind"], @"name": package,
                                  @"line": [NSString stringWithFormat:@"%@ \"%@\"", item[@"kind"], package]}];
        }
        _brewPackages = packages;
        SetupInstaller *installer = [[SetupInstaller alloc] initWithItems:brewItems];
        installer.onChange = ^{ [weakSelf installerChanged:nil]; };
        _installer = installer;
        if (![installer start:&error]) { _installer = nil; [self.host toast:@"Couldn’t start the install" detail:error.localizedDescription]; return; }
    }
    if (editorItems.count) {
        SetupExtensionsInstaller *installer = [[SetupExtensionsInstaller alloc] initWithItems:editorItems editors:_environment.editors];
        installer.onChange = ^{ [weakSelf installerChanged:nil]; };
        _extensions = installer;
        if (![installer start:&error]) _extensions = nil;
    }
    _version++;
    [self reload];
}

// Output arrives line by line; only labels change until every run ends.
- (void)installerChanged:(id)sender {
    if (!self.running && (_installer.finished || _ports.finished || _extensions.finished)) {
        [self.host toast:@"Setup finished" detail:@"Scanning this Mac again"];
        _version++;
        [self refreshEnvironment];
        [self reload];
        [self.model scan];
        return;
    }
    for (NSDictionary *item in _items) if (_statuses[item[@"line"]]) [self paint:_statuses[item[@"line"]] item:item];
    [self updateSummary];
}

- (NSArray *)sourceBuildItems {
    NSMutableArray *items = [NSMutableArray array];
    if (_environment.backend != SetupBackendMacPorts || !_environment.commandLineTools) return items;
    for (NSDictionary *item in _items) {
        if (![item[@"kind"] isEqual:@"brew"] || [item[@"installed"] boolValue] || [self stateFor:item] == SetupItemDone || [self isLibrary:item[@"name"]] || [_skipped containsObject:item[@"line"]]) continue;
        NSDictionary *plan = [self planFor:item];
        if ([_ports.needsBuild containsObject:item[@"name"]] || ([plan[@"needsBuild"] boolValue] && [plan[@"candidates"] count])) [items addObject:item];
    }
    return items;
}

- (void)buildFromSource:(id)sender {
    NSArray *items = [self sourceBuildItems];
    if (!items.count) return;
    NSMutableDictionary *candidates = [NSMutableDictionary dictionary];
    NSMutableArray *packages = [NSMutableArray array];
    for (NSDictionary *item in items) {
        NSString *package = [_ports portFor:item[@"name"]] ?: [self portsFor:item[@"name"]].firstObject;
        if (!package.length) return;
        candidates[item[@"name"]] = @[package];
        [packages addObject:package];
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Build %lu %@ from source?", (unsigned long)items.count, items.count == 1 ? @"tool" : @"tools"];
    alert.informativeText = [NSString stringWithFormat:@"%@.\n\nMacPorts has no ready-made package for this Mac, so it compiles them. Large tools can take hours and several GB of disk. You can stop with Control-C in Terminal.",
                             [packages componentsJoinedByString:@", "]];
    [alert addButtonWithTitle:@"Build"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        __weak SetupPage *weakSelf = self;
        SetupPortsInstaller *ports = [[SetupPortsInstaller alloc] initWithItems:items portPath:self->_environment.macPorts
                                                                     candidates:candidates buildFromSource:YES];
        ports.onChange = ^{ [weakSelf installerChanged:nil]; };
        NSError *error = nil;
        self->_ports = ports;
        if (![ports start:&error]) { self->_ports = nil; [self.host toast:@"Couldn’t start MacPorts" detail:error.localizedDescription]; }
        self->_version++;
        [self reload];
    }];
}

- (void)stop:(id)sender { [_installer cancel]; [_ports stopWaiting]; [_extensions cancel]; }

- (void)showLog:(id)sender {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Homebrew output";
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 560, 320)];
    scroll.hasVerticalScroller = YES;
    NSTextView *text = [[NSTextView alloc] initWithFrame:scroll.bounds];
    text.editable = NO;
    text.string = _installer.log.length ? _installer.log : @"No output.";
    text.font = ThemeMono(11);
    text.verticallyResizable = YES;
    text.textContainer.containerSize = NSMakeSize(scroll.contentSize.width, CGFLOAT_MAX);
    text.textContainer.widthTracksTextView = YES;
    scroll.documentView = text;
    alert.accessoryView = scroll;
    [alert addButtonWithTitle:@"Done"];
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
    [text scrollToEndOfDocument:nil];
}
@end
