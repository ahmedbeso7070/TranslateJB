#import "RootViewController.h"
#import "SettingsViewController.h"
#import "PackagesViewController.h"
#import "Localization.h"
#import "Appearance.h"
#import "Translator.h"
#import "Processing.h"
#import "Packager.h"
#import "Tweaker.h"
#import "FileKind.h"
#import "Scripts.h"

typedef NS_ENUM(NSInteger, TJSection) {
    TJSectionFiles = 0,
    TJSectionOptions,
    TJSectionStart,
    TJSectionLog,
    TJSectionOutput,
    TJSectionCount
};

@interface RootViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSMutableArray<NSURL *> *files;
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, strong) NSMutableArray<NSString *> *outputs;
@property (nonatomic, assign) BOOL englishOnly;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *fileKinds;
@property (nonatomic, strong) NSMutableArray<NSString *> *fileSizes;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) NSURL *outDirURL;
@property (nonatomic, assign) BOOL makeTweak;
@property (nonatomic, assign) BOOL rootless;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, strong) Translator *translator;
@end

#pragma mark - Start button cell

// A rounded, inset "button" row for the Start section.
@interface TJStartCell : UITableViewCell
@property (nonatomic, strong) UIView *pill;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
- (void)configureWithTitle:(NSString *)title running:(BOOL)running ready:(BOOL)ready tint:(UIColor *)tint;
@end

@implementation TJStartCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.separatorInset = UIEdgeInsetsMake(0, 10000, 0, 0);   // hide the separator

        _pill = [UIView new];
        _pill.translatesAutoresizingMaskIntoConstraints = NO;
        _pill.layer.cornerRadius = 15;
        _pill.layer.cornerCurve = kCACornerCurveContinuous;
        [self.contentView addSubview:_pill];

        _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.fill"]];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped = YES;

        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        _titleLabel.numberOfLines = 0;
        _titleLabel.textAlignment = NSTextAlignmentCenter;

        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_iconView, _spinner, _titleLabel]];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 8;
        [_pill addSubview:row];

        NSLayoutConstraint *h = [_pill.heightAnchor constraintGreaterThanOrEqualToConstant:52];
        [NSLayoutConstraint activateConstraints:@[
            [_pill.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:6],
            [_pill.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
            [_pill.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_pill.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            h,
            [row.centerXAnchor constraintEqualToAnchor:_pill.centerXAnchor],
            [row.topAnchor constraintGreaterThanOrEqualToAnchor:_pill.topAnchor constant:8],
            [row.bottomAnchor constraintLessThanOrEqualToAnchor:_pill.bottomAnchor constant:-8],
            [row.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
            [row.leadingAnchor constraintGreaterThanOrEqualToAnchor:_pill.leadingAnchor constant:12],
            [row.trailingAnchor constraintLessThanOrEqualToAnchor:_pill.trailingAnchor constant:-12],
            [_iconView.widthAnchor constraintEqualToConstant:18],
            [_iconView.heightAnchor constraintEqualToConstant:18],
        ]];
    }
    return self;
}

- (void)configureWithTitle:(NSString *)title running:(BOOL)running ready:(BOOL)ready tint:(UIColor *)tint {
    self.titleLabel.text = title;
    UIColor *fg = ready ? UIColor.whiteColor : UIColor.secondaryLabelColor;
    self.pill.backgroundColor = ready ? tint : UIColor.tertiarySystemFillColor;
    self.titleLabel.textColor = fg;
    self.iconView.tintColor = fg;
    self.iconView.hidden = running;
    self.spinner.color = UIColor.secondaryLabelColor;
    if (running) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    self.pill.alpha = 1;
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [UIView animateWithDuration:(animated ? 0.15 : 0) animations:^{
        self.pill.alpha = highlighted ? 0.7 : 1;
    }];
}

@end

@implementation RootViewController

- (instancetype)initWithStyle:(UITableViewStyle)style {
    if ((self = [super initWithStyle:style])) {
        _files = [NSMutableArray array];
        _fileKinds = [NSMutableArray array];
        _fileSizes = [NSMutableArray array];
        _log = [NSMutableArray array];
        _outputs = [NSMutableArray array];
        _translator = [Translator new];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    self.tableView.separatorColor = UIColor.separatorColor;
    self.view.tintColor = [UIColor colorWithRed:0.10
                                          green:0.70
                                           blue:0.68
                                          alpha:1.0];
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"cell"];
    UIBarButtonItem *gear = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"gearshape"]
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(openSettings)];
    UIBarButtonItem *copyLog = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"doc.on.doc"]
                                                                style:UIBarButtonItemStylePlain
                                                               target:self
                                                               action:@selector(copyWholeLog)];
    UIBarButtonItem *pk = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"shippingbox"]
                                                           style:UIBarButtonItemStylePlain
                                                          target:self
                                                          action:@selector(openPackages)];
    self.navigationItem.rightBarButtonItems = @[gear, pk, copyLog];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(languageChanged)
                                                 name:TJLanguageChangedNotification
                                               object:nil];
    [self applyTexts];
}

- (void)applyTexts {
    self.title = TJString(@"app.title");
    self.tableView.tableHeaderView = [self buildHeader];
    [self.tableView reloadData];
}

- (UIView *)buildHeader {
    CGFloat width = MAX(self.tableView.bounds.size.width, 320);

    UIView *header = [[UIView alloc]
        initWithFrame:CGRectMake(0, 0, width, 300)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 24;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [header addSubview:card];

    UIView *iconHolder = [UIView new];
    iconHolder.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *badge = [UIView new];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.layer.cornerRadius = 20;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.layer.masksToBounds = YES;
    [iconHolder addSubview:badge];

    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = CGRectMake(0, 0, 72, 72);
    gradient.colors = @[
        (id)self.view.tintColor.CGColor,
        (id)UIColor.systemPurpleColor.CGColor
    ];
    gradient.startPoint = CGPointMake(0, 0);
    gradient.endPoint = CGPointMake(1, 1);
    [badge.layer addSublayer:gradient];

    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:@"character.bubble.fill"]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.tintColor = UIColor.whiteColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [badge addSubview:icon];

    UILabel *title = [UILabel new];
    title.text = TJString(@"app.title");
    title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
    title.textAlignment = NSTextAlignmentCenter;
    title.numberOfLines = 0;

    UILabel *subtitle = [UILabel new];
    subtitle.text = TJString(@"hero.subtitle");
    subtitle.font = [UIFont systemFontOfSize:14
                                         weight:UIFontWeightRegular];
    subtitle.textColor = UIColor.secondaryLabelColor;
    subtitle.textAlignment = NSTextAlignmentCenter;
    subtitle.numberOfLines = 0;
    subtitle.preferredMaxLayoutWidth = width - 80;

    UIButton *pickButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [pickButton setTitle:TJString(@"files.pick")
               forState:UIControlStateNormal];
    [pickButton setTitleColor:UIColor.whiteColor
                    forState:UIControlStateNormal];
    pickButton.titleLabel.font =
        [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    pickButton.backgroundColor = self.view.tintColor;
    pickButton.layer.cornerRadius = 15;
    pickButton.layer.cornerCurve = kCACornerCurveContinuous;
    [pickButton addTarget:self
                   action:@selector(pickFiles)
         forControlEvents:UIControlEventTouchUpInside];

    self.progressView = [[UIProgressView alloc]
        initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.hidden = !self.running;
    self.progressView.progressTintColor = self.view.tintColor;

    UIStackView *stack = [[UIStackView alloc]
        initWithArrangedSubviews:@[
            iconHolder, title, subtitle, pickButton, self.progressView
        ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 12;
    [stack setCustomSpacing:20 afterView:subtitle];
    [stack setCustomSpacing:18 afterView:pickButton];
    [card addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:header.topAnchor
                                      constant:12],
        [card.leadingAnchor constraintEqualToAnchor:header.leadingAnchor
                                          constant:16],
        [card.trailingAnchor constraintEqualToAnchor:header.trailingAnchor
                                           constant:-16],

        [stack.topAnchor constraintEqualToAnchor:card.topAnchor
                                       constant:22],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor
                                           constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor
                                            constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor
                                           constant:-22],

        [iconHolder.heightAnchor constraintEqualToConstant:72],
        [badge.widthAnchor constraintEqualToConstant:72],
        [badge.heightAnchor constraintEqualToConstant:72],
        [badge.centerXAnchor constraintEqualToAnchor:iconHolder.centerXAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:iconHolder.centerYAnchor],

        [icon.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:40],
        [icon.heightAnchor constraintEqualToConstant:40],

        [pickButton.heightAnchor constraintEqualToConstant:52]
    ]];

    CGFloat cardHeight =
        [card systemLayoutSizeFittingSize:CGSizeMake(width - 32, 0)
           withHorizontalFittingPriority:UILayoutPriorityRequired
                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;

    header.frame = CGRectMake(0, 0, width, cardHeight + 24);
    return header;
}

- (void)copyWholeLog {
    if (self.log.count == 0) return;
    UIPasteboard.generalPasteboard.string = [self.log componentsJoinedByString:@"\n"];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

- (void)languageChanged {
    [self applyTexts];
}

- (void)reload {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.tableView reloadData];
        if (self.log.count > 0) {
            NSIndexPath *last = [NSIndexPath indexPathForRow:self.log.count - 1 inSection:TJSectionLog];
            [self.tableView scrollToRowAtIndexPath:last atScrollPosition:UITableViewScrollPositionBottom animated:NO];
        }
    });
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return TJSectionCount;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case TJSectionFiles:   return TJString(@"section.files");
        case TJSectionOptions: return TJString(@"section.options");
        case TJSectionLog:     return TJString(@"section.log");
        case TJSectionOutput:  return TJString(@"section.output");
        default:               return nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case TJSectionFiles:   return 1 + self.files.count + (self.files.count ? 1 : 0);
        case TJSectionOptions: return self.makeTweak ? 3 : 2;
        case TJSectionStart:   return 1;
        case TJSectionLog:     return MAX((NSInteger)self.log.count, 1);
        case TJSectionOutput:  return MAX((NSInteger)self.outputs.count, 1);
        default:               return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == TJSectionFiles && indexPath.row >= 1 &&
        indexPath.row <= (NSInteger)self.files.count && (NSUInteger)indexPath.row <= self.fileKinds.count) {
        UITableViewCell *fc = [tableView dequeueReusableCellWithIdentifier:@"file"];
        if (!fc) fc = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"file"];
        NSInteger i = indexPath.row - 1;
        TJKind k = (TJKind)self.fileKinds[i].integerValue;
        fc.textLabel.text = self.files[i].lastPathComponent;
        fc.textLabel.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightMedium];
        fc.detailTextLabel.text = [NSString stringWithFormat:@"%@  ·  %@", TJKindLabel(k),
                                   i < (NSInteger)self.fileSizes.count ? self.fileSizes[i] : @""];
        fc.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        fc.imageView.image = [UIImage systemImageNamed:TJKindSymbol(k)];
        fc.imageView.tintColor = self.view.tintColor;
        fc.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        fc.selectionStyle = UITableViewCellSelectionStyleNone;
        return fc;
    }
    if (indexPath.section == TJSectionOutput && self.outputs.count > 0 && indexPath.row < (NSInteger)self.outputs.count) {
        UITableViewCell *oc = [tableView dequeueReusableCellWithIdentifier:@"out"];
        if (!oc) oc = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"out"];
        oc.textLabel.text = self.outputs[indexPath.row];
        oc.textLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightMedium];
        oc.textLabel.numberOfLines = 0;
        oc.detailTextLabel.text = TJString(@"output.share");
        oc.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        oc.imageView.image = [UIImage systemImageNamed:@"checkmark.seal.fill"];
        oc.imageView.tintColor = UIColor.systemGreenColor;
        oc.accessoryType = UITableViewCellAccessoryNone;
        oc.accessoryView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"]];
        oc.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        return oc;
    }
    if (indexPath.section == TJSectionStart) {
        TJStartCell *sc = [tableView dequeueReusableCellWithIdentifier:@"start"];
        if (!sc) sc = [[TJStartCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"start"];
        BOOL ready = !(self.running || self.files.count == 0);
        [sc configureWithTitle:self.running ? TJString(@"start.running") : TJString(@"start")
                       running:self.running
                         ready:ready
                          tint:self.view.tintColor];
        return sc;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
    cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    cell.textLabel.text = nil;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.numberOfLines = 0;
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.textLabel.textAlignment = NSTextAlignmentNatural;
    cell.imageView.image = nil;
    cell.imageView.tintColor = self.view.tintColor;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    switch (indexPath.section) {
        case TJSectionFiles: {
            if (indexPath.row == 0) {
                cell.textLabel.text = TJString(@"files.pick");
                cell.textLabel.textColor = self.view.tintColor;
                cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
                cell.imageView.image = [UIImage systemImageNamed:@"plus.circle.fill"];
            } else if (indexPath.row <= (NSInteger)self.files.count) {
                cell.textLabel.text = self.files[indexPath.row - 1].lastPathComponent;
                cell.textLabel.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
            } else {
                cell.textLabel.text = TJString(@"files.clear");
                cell.textLabel.textColor = UIColor.systemRedColor;
                cell.imageView.image = [UIImage systemImageNamed:@"trash"];
                cell.imageView.tintColor = UIColor.systemRedColor;
            }
            break;
        }
        case TJSectionOptions: {
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = self.view.tintColor;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            if (indexPath.row == 0) {
                sw.on = self.englishOnly;
                [sw addTarget:self action:@selector(toggleEnglish:) forControlEvents:UIControlEventValueChanged];
                cell.textLabel.text = TJString(@"option.englishOnly");
                cell.imageView.image = [UIImage systemImageNamed:@"textformat.abc"];
            } else if (indexPath.row == 1) {
                sw.on = self.makeTweak;
                [sw addTarget:self action:@selector(toggleTweak:) forControlEvents:UIControlEventValueChanged];
                cell.textLabel.text = TJString(@"option.makeTweak");
                cell.imageView.image = [UIImage systemImageNamed:@"wrench.and.screwdriver.fill"];
            } else {
                sw.on = self.rootless;
                [sw addTarget:self action:@selector(toggleRootless:) forControlEvents:UIControlEventValueChanged];
                cell.textLabel.text = TJString(@"option.rootless");
                cell.imageView.image = [UIImage systemImageNamed:@"folder.fill"];
            }
            cell.accessoryView = sw;
            break;
        }
        case TJSectionStart:
            break;   // handled by TJStartCell above
        case TJSectionLog: {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            if (self.log.count == 0) {
                cell.textLabel.text = TJString(@"log.empty");
                cell.textLabel.textColor = UIColor.secondaryLabelColor;
            } else {
                cell.textLabel.text = self.log[indexPath.row];
                cell.textLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
            }
            break;
        }
        case TJSectionOutput: {
            if (self.outputs.count == 0) {
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                cell.imageView.image = [UIImage systemImageNamed:@"tray"];
                cell.imageView.tintColor = UIColor.tertiaryLabelColor;
                cell.textLabel.text = TJString(@"output.hint");
                cell.textLabel.font = [UIFont systemFontOfSize:13];
                cell.textLabel.textColor = UIColor.secondaryLabelColor;
            } else {
                cell.textLabel.text = self.outputs[indexPath.row];
                cell.textLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
            }
            break;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == TJSectionFiles) {
        if (indexPath.row == 0) {
            [self pickFiles];
        } else if (indexPath.row == (NSInteger)self.files.count + 1) {
            [self clearFiles];
            [self reload];
        }
    } else if (indexPath.section == TJSectionStart) {
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [self startTranslation];
    } else if (indexPath.section == TJSectionOutput && indexPath.row < (NSInteger)self.outputs.count && self.outDirURL) {
        NSURL *u = [self.outDirURL URLByAppendingPathComponent:self.outputs[indexPath.row]];
        UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
        vc.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
        [self presentViewController:vc animated:YES completion:nil];
    }
}

#pragma mark - Actions

- (void)openPackages {
    [self.navigationController pushViewController:[PackagesViewController new] animated:YES];
}

- (void)openSettings {
    [self.navigationController pushViewController:[SettingsViewController new] animated:YES];
}

- (void)toggleEnglish:(UISwitch *)sw {
    self.englishOnly = sw.on;
}

- (void)toggleTweak:(UISwitch *)sw {
    self.makeTweak = sw.on;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:TJSectionOptions]
                  withRowAnimation:UITableViewRowAnimationNone];
}

- (void)toggleRootless:(UISwitch *)sw {
    self.rootless = sw.on;
}

#pragma mark - Copy

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
    NSArray<NSString *> *src = nil;
    if (indexPath.section == TJSectionLog) src = self.log;
    else if (indexPath.section == TJSectionOutput) src = self.outputs;
    if (src.count == 0 || indexPath.row >= (NSInteger)src.count) return nil;
    NSString *line = src[indexPath.row];
    NSString *all = [src componentsJoinedByString:@"\n"];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
            UIAction *one = [UIAction actionWithTitle:TJString(@"copy.line")
                                                image:[UIImage systemImageNamed:@"doc.on.doc"]
                                           identifier:nil
                                              handler:^(UIAction *a) { UIPasteboard.generalPasteboard.string = line; }];
            UIAction *every = [UIAction actionWithTitle:TJString(@"copy.all")
                                                  image:[UIImage systemImageNamed:@"doc.on.doc.fill"]
                                             identifier:nil
                                                handler:^(UIAction *a) { UIPasteboard.generalPasteboard.string = all; }];
            return [UIMenu menuWithChildren:@[one, every]];
        }];
}

- (void)pickFiles {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.item"]
                                                               inMode:UIDocumentPickerModeImport];
    picker.allowsMultipleSelection = YES;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self addURLs:urls replace:YES];
}

// Releases the security-scoped access taken in addURLs and empties the file lists.
// Must be called on the main thread.
- (void)clearFiles {
    for (NSURL *u in self.files) [u stopAccessingSecurityScopedResource];
    [self.files removeAllObjects];
    [self.fileKinds removeAllObjects];
    [self.fileSizes removeAllObjects];
}

// Also used when another app (Filza, Files, Sileo share sheet) opens a file in TranslateJB.
- (void)addURLs:(NSArray<NSURL *> *)urls replace:(BOOL)replace {
    if (replace) [self clearFiles];
    for (NSURL *u in urls) {
        if ([self.files containsObject:u]) continue;   // check first: no access taken for duplicates
        BOOL scoped = [u startAccessingSecurityScopedResource];
        // Decided from the content, so "postrm" or a Mach-O named "Debs" are accepted.
        NSFileHandle *fh = [NSFileHandle fileHandleForReadingFromURL:u error:nil];
        NSData *head = fh ? [fh readDataOfLength:512] : nil;
        [fh closeFile];
        TJKind pk = TJDetectKind(u.lastPathComponent, head);
        if (head.length && TJKindIsSupported(pk)) {
            [self.files addObject:u];
            [self.fileKinds addObject:@(pk)];
            NSNumber *sz = nil;
            [u getResourceValue:&sz forKey:NSURLFileSizeKey error:nil];
            [self.fileSizes addObject:[NSByteCountFormatter stringFromByteCount:sz.longLongValue
                                                                     countStyle:NSByteCountFormatterCountStyleFile]];
        } else {
            // Rejected: release the access right away and say why in the log.
            if (scoped) [u stopAccessingSecurityScopedResource];
            [self.log addObject:[NSString stringWithFormat:@"[skipped] %@ (%@)", u.lastPathComponent,
                                 head.length ? @"unsupported file type" : @"unreadable or empty"]];
        }
    }
    [self reload];
}

// Called from the background worker. The arrays are only touched on the main
// thread (UIKit reads them while building cells), so the write is hopped there.
- (void)appendLog:(NSString *)line {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.log addObject:line];
        [self reload];
    });
}

- (void)appendOutput:(NSString *)name {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.outputs addObject:name];
    });
}

// Always resolves self.progressView on the main thread at execution time, so a header
// rebuilt meanwhile (e.g. language change) is never missed.
- (void)setProgress:(float)p animated:(BOOL)animated {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.progressView.hidden = NO;
        [self.progressView setProgress:p animated:animated];
    });
}

- (void)startTranslation {
    if (self.running || self.files.count == 0) return;
    self.running = YES;
    [self.log removeAllObjects];
    [self.outputs removeAllObjects];
    [self reload];

    NSArray<NSURL *> *list = [self.files copy];
    BOOL en = self.englishOnly;
    BOOL makeTweak = self.makeTweak;
    BOOL rootless = self.rootless;
    Translator *t = self.translator;
    [t resetEngines];
    t.cancelled = NO;
    __weak typeof(self) weakSelf = self;
    t.onEngineSwitch = ^(NSString *name) {
        [weakSelf appendLog:[NSString stringWithFormat:@"  [info] daily limit reached, switching to %@", name]];
    };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *dirErr = nil;
        NSURL *docs = [[NSFileManager defaultManager] URLForDirectory:NSDocumentDirectory
                                                             inDomain:NSUserDomainMask
                                                    appropriateForURL:nil
                                                               create:YES
                                                                error:&dirErr];
        NSURL *outDir = [docs URLByAppendingPathComponent:@"Translated" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:outDir withIntermediateDirectories:YES attributes:nil error:nil];

        // outDirURL is read on the main thread (share sheet), so it is written there too.
        dispatch_async(dispatch_get_main_queue(), ^{
            self.outDirURL = outDir;
        });
        [self setProgress:0 animated:NO];
        for (NSUInteger i = 0; i < list.count; i++) {
            NSURL *src = list[i];
            float frac = (float)i / (float)list.count;
            [self setProgress:frac animated:YES];
            [self appendLog:[NSString stringWithFormat:@"[%lu/%lu] %@", (unsigned long)(i + 1),
                             (unsigned long)list.count, src.lastPathComponent]];
            NSError *err = nil;
            NSData *data = [NSData dataWithContentsOfURL:src options:0 error:&err];
            if (!data) {
                [self appendLog:[NSString stringWithFormat:@"  [error] %@", err.localizedDescription]];
                continue;
            }
            NSString *ext = src.pathExtension;
            NSString *stem = src.URLByDeletingPathExtension.lastPathComponent;
            TJKind kind = TJDetectKind(src.lastPathComponent, data);
            BOOL isBinary = (kind == TJKindMachO);
            void (^logLine)(NSString *) = ^(NSString *line) { [self appendLog:line]; };
            NSData *result = nil;
            BOOL missedMode = [src.lastPathComponent hasSuffix:@".missed.txt"];
            if (missedMode) {
                NSString *installedTo = nil;
                result = [Tweaker extraMapFromMissedData:data fileName:src.lastPathComponent translator:t
                                                toArabic:!en log:logLine installedPath:&installedTo error:&err];
                [self appendLog:installedTo ? [NSString stringWithFormat:@"  installed next to the tweak: %@", installedTo]
                                            : @"  copy the .extra.plist next to the tweak's .dylib to use it"];
                kind = TJKindUnknown;
            }
            BOOL tweakMode = !missedMode && makeTweak && (kind == TJKindDeb || kind == TJKindIpa || kind == TJKindMachO);
            if (tweakMode) {
                result = [Tweaker tweakDebForData:data kind:kind fileName:src.lastPathComponent
                                       translator:t toArabic:!en layout:(rootless ? 1 : 0)
                                              log:logLine error:&err];
                kind = TJKindUnknown;   // skip the patch switch below
            }
            switch (kind) {
                case TJKindDeb:     result = [Packager translateDeb:data translator:t toArabic:!en log:logLine error:&err]; break;
                case TJKindIpa:     result = [Packager translateIpa:data translator:t toArabic:!en log:logLine error:&err]; break;
                case TJKindMachO:   result = [Packager translateDylib:data translator:t log:logLine error:&err]; break;
                case TJKindStrings: result = [Processing processStringsData:data translator:t toArabic:!en error:&err]; break;
                case TJKindPlist:   result = [Processing processPlistData:data translator:t toArabic:!en error:&err]; break;
                case TJKindScript:  result = [Scripts processScriptData:data translator:t toArabic:!en error:&err]; break;
                case TJKindControl: result = [Scripts processControlData:data translator:t toArabic:!en error:&err]; break;
                case TJKindText:    result = [Scripts processTextData:data translator:t toArabic:!en error:&err]; break;
                default:
                    if (tweakMode || missedMode) break;
                    err = [NSError errorWithDomain:@"TranslateJB" code:3
                                          userInfo:@{NSLocalizedDescriptionKey: @"unsupported file type"}];
                    break;
            }
            if (t.quotaExceeded) {
                [self appendLog:@"  [warning] every free translation engine (MyMemory, Google, Google 2) is used up: the remaining text was left in Chinese. Try again later."];
            }
            if (!result) {
                [self appendLog:[NSString stringWithFormat:@"  [error] %@", err.localizedDescription]];
                continue;
            }
            // binaries are English-only (see Packager.h)
            NSString *suffix = tweakMode ? (en ? @"_tweak_en" : @"_tweak_ar") : ((en || isBinary) ? @"_en" : @"_ar");
            if (tweakMode) ext = @"deb";
            if (missedMode) { stem = [src.lastPathComponent substringToIndex:src.lastPathComponent.length - 11]; suffix = @".extra"; ext = @"plist"; }
            NSString *name = ext.length ? [NSString stringWithFormat:@"%@%@.%@", stem, suffix, ext]
                                        : [NSString stringWithFormat:@"%@%@", stem, suffix];
            NSURL *out = [outDir URLByAppendingPathComponent:name];
            if ([result writeToURL:out options:NSDataWritingAtomic error:&err]) {
                [self appendOutput:name];
                [self appendLog:[NSString stringWithFormat:@"  done: %@", name]];
            } else {
                [self appendLog:[NSString stringWithFormat:@"  [error] %@", err.localizedDescription]];
            }
        }

        [t saveCache];
        [self appendLog:@"Finished."];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.progressView setProgress:1 animated:YES];
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                self.progressView.hidden = YES;
            });
            self.running = NO;
            [self reload];
        });
    });
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    for (NSURL *u in _files) [u stopAccessingSecurityScopedResource];
}

@end
