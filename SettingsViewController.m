#import "SettingsViewController.h"
#import "Localization.h"
#import "Appearance.h"

typedef NS_ENUM(NSInteger, TJSettingsSection) {
    TJSettingsSectionLanguage = 0,
    TJSettingsSectionTheme,
    TJSettingsSectionAccent,
    TJSettingsSectionCount
};

@implementation SettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TJString(@"settings.title");
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"cell"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return TJSettingsSectionCount;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case TJSettingsSectionLanguage: return TJString(@"settings.language");
        case TJSettingsSectionTheme:    return TJString(@"settings.theme");
        case TJSettingsSectionAccent:   return TJString(@"settings.accent");
        default:                        return nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case TJSettingsSectionLanguage: return TJSupportedLanguages().count;
        case TJSettingsSectionTheme:    return TJThemeModes().count;
        case TJSettingsSectionAccent:   return TJAccentNames().count;
        default:                        return 0;
    }
}

// Value for a row, e.g. "ar", "dark", "green".
- (NSString *)valueAt:(NSIndexPath *)ip {
    switch (ip.section) {
        case TJSettingsSectionLanguage: return TJSupportedLanguages()[ip.row];
        case TJSettingsSectionTheme:    return TJThemeModes()[ip.row];
        case TJSettingsSectionAccent:   return TJAccentNames()[ip.row];
        default:                        return @"";
    }
}

- (BOOL)isCurrentAt:(NSIndexPath *)ip {
    NSString *value = [self valueAt:ip];
    switch (ip.section) {
        case TJSettingsSectionLanguage: return [TJCurrentLanguage() isEqualToString:value];
        case TJSettingsSectionTheme:    return [TJThemeMode() isEqualToString:value];
        case TJSettingsSectionAccent:   return [TJAccentName() isEqualToString:value];
        default:                        return NO;
    }
}

- (NSString *)titleAt:(NSIndexPath *)ip {
    NSString *value = [self valueAt:ip];
    switch (ip.section) {
        case TJSettingsSectionLanguage: return TJLanguageDisplayName(value);
        case TJSettingsSectionTheme:    return TJString([@"theme." stringByAppendingString:value]);
        case TJSettingsSectionAccent:   return TJString([@"accent." stringByAppendingString:value]);
        default:                        return @"";
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
    cell.textLabel.text = [self titleAt:indexPath];
    cell.accessoryType = [self isCurrentAt:indexPath]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.textLabel.textColor = (indexPath.section == TJSettingsSectionAccent)
        ? TJAccentColorFor([self valueAt:indexPath]) : UIColor.labelColor;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *value = [self valueAt:indexPath];
    switch (indexPath.section) {
        case TJSettingsSectionLanguage: TJSetLanguage(value); break;
        case TJSettingsSectionTheme:    TJSetThemeMode(value); break;
        case TJSettingsSectionAccent:   TJSetAccentName(value); break;
        default: break;
    }
    TJApplyAppearance(self.view.window);
    self.title = TJString(@"settings.title");
    [tableView reloadData];
}

@end
