#import <AppKit/AppKit.h>

// Backup page section: choose which apps' settings files go into backups, add single
// files, and set the password that encrypts them. Nothing is chosen by default.
@interface SettingsBackupPanel : NSStackView
- (instancetype)initWithNotice:(void (^)(NSString *title, NSString *detail))notice;
@end
