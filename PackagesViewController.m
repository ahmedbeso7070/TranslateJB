#import "PackagesViewController.h"
#import "EngineStore.h"
#import "Translator.h"
#import "Localization.h"

@interface PackagesViewController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<NSDictionary *> *all, *shown;
@property (nonatomic, strong) Translator *translator;
@property (nonatomic) BOOL busy;
@end

@implementation PackagesViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TJString(@"packages.title");
    self.translator = [Translator new];
    UISearchController *sc = [[UISearchController alloc] initWithSearchResultsController:nil];
    sc.searchResultsUpdater = self;
    sc.obscuresBackgroundDuringPresentation = NO;
    self.navigationItem.searchController = sc;
    self.all = [EngineStore installedPackages];
    self.shown = self.all;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    NSString *q = sc.searchBar.text;
    self.shown = q.length ? [self.all filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR id CONTAINS[cd] %@", q, q]] : self.all;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.shown.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *p = self.shown[ip.row];
    NSDictionary *st = [EngineStore stateForPackage:p[@"id"]];
    c.textLabel.text = p[@"name"];
    c.detailTextLabel.text = st ? [NSString stringWithFormat:@"%@ · %@ · %@", p[@"id"], [st[@"lang"] uppercaseString], st[@"count"]] : p[@"id"];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (st) {
        UISwitch *sw = [UISwitch new];
        sw.on = [st[@"enabled"] boolValue];
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    }
    return c;
}

- (void)toggled:(UISwitch *)sw {
    [EngineStore setEnabled:sw.on package:self.shown[sw.tag][@"id"]];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.busy) return;
    NSDictionary *p = self.shown[ip.row];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:p[@"name"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:TJString(@"packages.translateEn") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self run:p arabic:NO]; }]];
    [a addAction:[UIAlertAction actionWithTitle:TJString(@"packages.translateAr") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self run:p arabic:YES]; }]];
    if ([EngineStore stateForPackage:p[@"id"]])
        [a addAction:[UIAlertAction actionWithTitle:TJString(@"packages.delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            [EngineStore removePackage:p[@"id"]]; [self.tableView reloadData]; }]];
    [a addAction:[UIAlertAction actionWithTitle:TJString(@"cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = [tv cellForRowAtIndexPath:ip];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)run:(NSDictionary *)p arabic:(BOOL)ar {
    self.busy = YES;
    UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [sp startAnimating];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:sp];
    [self.translator resetEngines];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        BOOL ok = [EngineStore translatePackage:p[@"id"] name:p[@"name"] toArabic:ar translator:self.translator log:nil error:&err];
        [self.translator saveCache];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            self.navigationItem.rightBarButtonItem = nil;
            [self.tableView reloadData];
            UIAlertController *a = [UIAlertController alertControllerWithTitle:nil
                message:ok ? TJString(@"packages.done") : (err.localizedDescription ?: @"error") preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
        });
    });
}
@end
