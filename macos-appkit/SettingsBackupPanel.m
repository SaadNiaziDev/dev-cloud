#import "SettingsBackupPanel.h"
#import "SettingsFiles.h"
#import "SettingsVault.h"
#import "Theme.h"

@implementation SettingsBackupPanel {
    void (^_notice)(NSString *, NSString *);
    NSURL *_home;
}

- (instancetype)initWithNotice:(void (^)(NSString *, NSString *))notice {
    if ((self = [super init])) {
        _notice = [notice copy];
        _home = [NSURL fileURLWithPath:NSHomeDirectory()];
        self.orientation = NSUserInterfaceLayoutOrientationVertical;
        self.alignment = NSLayoutAttributeLeading;
        self.spacing = 12;
        [self rebuild];
    }
    return self;
}

- (NSArray<NSString *> *)chosenApps { return [NSUserDefaults.standardUserDefaults stringArrayForKey:SettingsAppsDefaultsKey] ?: @[]; }
- (NSArray<NSString *> *)customFiles { return [NSUserDefaults.standardUserDefaults stringArrayForKey:SettingsCustomDefaultsKey] ?: @[]; }

- (void)rebuild {
    for (NSView *view in self.arrangedSubviews.copy) [view removeFromSuperview];
    BOOL hasPassword = SettingsVaultStoredPassword() != nil;
    NSButton *password = PushButton(hasPassword ? @"Change Password…" : @"Set Password…", !hasPassword, self, @selector(setPassword:));
    FillWidth(SectionHeader(@"Settings files", @"Encrypted on this Mac with your password before upload", password), self);

    NSArray *apps = SettingsDetectApps(SettingsCatalog(), _home);
    NSArray *chosen = self.chosenApps, *custom = self.customFiles;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *app in apps) {
        NSButton *box = [NSButton checkboxWithTitle:app[@"name"] target:self action:@selector(toggleApp:)];
        box.identifier = app[@"id"];
        box.font = ThemeFont(13, NSFontWeightRegular);
        box.state = [chosen containsObject:app[@"id"]] ? NSControlStateValueOn : NSControlStateValueOff;
        NSUInteger count = [app[@"paths"] count];
        NSTextField *detail = Label([NSString stringWithFormat:@"%@ · %lu %@", app[@"group"], (unsigned long)count, count == 1 ? @"file" : @"files"], 12, NSFontWeightRegular, ThemeFaintColor());
        detail.toolTip = [app[@"paths"] componentsJoinedByString:@"\n"];
        NSStackView *row = HStack(12, @[box, Spacer(), detail]);
        row.edgeInsets = NSEdgeInsetsMake(8, 14, 8, 14);
        [rows addObject:row];
    }
    for (NSString *path in custom) {
        NSButton *remove = PushButton(@"Remove", NO, self, @selector(removeFile:));
        remove.identifier = path;
        remove.accessibilityLabel = [@"Remove " stringByAppendingString:path];
        NSTextField *name = Label([@"~/" stringByAppendingString:path], 13, NSFontWeightRegular, ThemeTextColor());
        name.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSStackView *row = HStack(12, @[name, Spacer(), Label(@"Added file", 12, NSFontWeightRegular, ThemeFaintColor()), remove]);
        row.edgeInsets = NSEdgeInsetsMake(8, 14, 8, 14);
        [rows addObject:row];
    }
    if (rows.count) FillWidth(ListPanel(rows), self);
    else FillWidth(WrappingLabel(@"No settings files from known apps were found. Add any text file from your home folder.", 13, ThemeSubColor()), self);

    NSArray *notes = nil;
    NSArray *entries = chosen.count || custom.count ? SettingsCollect(SettingsCatalog(), chosen, custom, _home, &notes) : @[];
    NSString *status;
    if (!entries.count) status = @"Choose apps to include their settings in your next backup.";
    else if (!hasPassword) status = [NSString stringWithFormat:@"%lu %@ chosen. Set a password to include them in backups.", (unsigned long)entries.count, entries.count == 1 ? @"file" : @"files"];
    else status = [NSString stringWithFormat:@"%lu %@ will be encrypted into your next backup.", (unsigned long)entries.count, entries.count == 1 ? @"file" : @"files"];
    NSButton *add = PushButton(@"Add File…", NO, self, @selector(addFile:));
    NSTextField *statusLabel = WrappingLabel(status, 12, entries.count && !hasPassword ? NSColor.systemOrangeColor : ThemeSubColor());
    [statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    FillWidth(HStack(12, @[statusLabel, Spacer(), add]), self);
    for (NSString *note in notes) FillWidth(WrappingLabel(note, 12, NSColor.systemOrangeColor), self);
    FillWidth(WrappingLabel(@"Keys, tokens and password files are never included, and files that look like they contain one are left out. If you forget the password, these settings can’t be recovered.", 12, ThemeFaintColor()), self);
}

- (void)save:(NSArray *)values key:(NSString *)key {
    [NSUserDefaults.standardUserDefaults setObject:values forKey:key];
    [self rebuild];
}

- (void)toggleApp:(NSButton *)sender {
    NSMutableArray *chosen = [self.chosenApps mutableCopy];
    [chosen removeObject:sender.identifier];
    if (sender.state == NSControlStateValueOn) [chosen addObject:sender.identifier];
    [self save:chosen key:SettingsAppsDefaultsKey];
}

- (void)removeFile:(NSButton *)sender {
    NSMutableArray *custom = [self.customFiles mutableCopy];
    [custom removeObject:sender.identifier];
    [self save:custom key:SettingsCustomDefaultsKey];
}

- (void)addFile:(id)sender {
    NSOpenPanel *panel = NSOpenPanel.openPanel;
    panel.directoryURL = _home;
    panel.showsHiddenFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = YES;
    panel.message = @"Choose text settings files from your home folder. Keys and password files can’t be added.";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) return;
        NSMutableArray *custom = [self.customFiles mutableCopy];
        NSUInteger refused = 0;
        for (NSURL *url in panel.URLs) {
            NSString *relative = SettingsRelativePath(url, self->_home);
            if (!relative) { refused++; continue; }
            if (![custom containsObject:relative]) [custom addObject:relative];
        }
        [self save:custom key:SettingsCustomDefaultsKey];
        if (refused) self->_notice(@"Some files weren’t added", @"Only files in your home folder that aren’t keys or password stores can be added");
    }];
}

- (void)setPassword:(id)sender {
    NSSecureTextField *first = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 30, 300, 24)];
    NSSecureTextField *second = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
    first.placeholderString = @"Password (10 or more characters)";
    second.placeholderString = @"Repeat password";
    NSView *fields = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 54)];
    [fields addSubview:first];
    [fields addSubview:second];
    NSAlert *alert = [NSAlert new];
    alert.messageText = SettingsVaultStoredPassword() ? @"Change settings password" : @"Set a settings password";
    alert.informativeText = @"Settings files are encrypted with this password before they leave this Mac. You’ll need it to restore them on a new Mac. DevCloud can’t reset it. The new password applies to backups made from now on.";
    alert.accessoryView = fields;
    [alert addButtonWithTitle:@"Save Password"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.window.initialFirstResponder = first;
    first.nextKeyView = second;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSError *error = nil;
        if (![first.stringValue isEqual:second.stringValue]) { self->_notice(@"Passwords don’t match", @"Nothing was changed"); return; }
        if (!SettingsVaultStorePassword(first.stringValue, &error)) { self->_notice(@"Password not saved", error.localizedDescription); return; }
        self->_notice(@"Settings password saved", @"Kept in this Mac’s Keychain; never sent to DevCloud");
        [self rebuild];
    }];
}
@end
