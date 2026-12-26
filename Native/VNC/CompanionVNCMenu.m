#import "CompanionVNCMenu.h"
static void *CompanionMenuContentSizeContext = &CompanionMenuContentSizeContext;
@interface CompanionVNCMenu ()
@property(nonatomic, strong, readwrite) UITableView *tableView;
@property BOOL sizeUpdateScheduled;
@property BOOL observingContentSize;
@property CGSize requestedSize;
@end
@implementation CompanionVNCMenu
- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _sections = @[];
        _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    }
    return self;
}
+ (UINavigationController *)navigationControllerForMenu:(CompanionVNCMenu *)menu sourceView:(UIView *)sourceView {
    UINavigationController *navigation = [self navigationControllerForContent:menu sourceView:sourceView];
    NSUInteger rows = 0;
    for (NSDictionary *section in menu.sections) rows += [section[@"items"] count];
    navigation.preferredContentSize = CGSizeMake(360, 16 + rows * 54 + menu.sections.count * 32);
    return navigation;
}
+ (UINavigationController *)navigationControllerForContent:(UIViewController<UIPopoverPresentationControllerDelegate> *)content sourceView:(UIView *)sourceView {
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:content];
    navigation.modalPresentationStyle = UIModalPresentationPopover;
    navigation.overrideUserInterfaceStyle = sourceView.traitCollection.userInterfaceStyle;
    navigation.navigationBar.prefersLargeTitles = NO;
    navigation.popoverPresentationController.sourceView = sourceView;
    navigation.popoverPresentationController.sourceRect = sourceView.bounds;
    // The controls button sits at the lower edge. Point down toward it so all
    // menus grow above it; UIKit still owns fitting and keyboard avoidance.
    navigation.popoverPresentationController.permittedArrowDirections = UIPopoverArrowDirectionDown;
    navigation.popoverPresentationController.delegate = content;
    return navigation;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    // The table begins below the navigation bar, including when the keyboard
    // forces UIKit to reduce a popover's height. Do not combine an underlapping
    // table with estimated automatic top insets during that resize.
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = UIColor.clearColor;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self; self.tableView.delegate = self;
    self.tableView.backgroundColor = UIColor.clearColor;
    [self.view addSubview:self.tableView];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.tableView.contentInset = UIEdgeInsetsZero;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 54;
    self.tableView.estimatedSectionHeaderHeight = 0; self.tableView.estimatedSectionFooterHeight = 0;
    [self.tableView addObserver:self forKeyPath:@"contentSize" options:0 context:CompanionMenuContentSizeContext];
    self.observingContentSize = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStylePlain target:self action:@selector(done)];
    self.navigationItem.rightBarButtonItem.tintColor = UIColor.labelColor;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (self.observingContentSize) [self.tableView removeObserver:self forKeyPath:@"contentSize" context:CompanionMenuContentSizeContext];
}
- (void)keyboardChanged:(NSNotification *)notification { [self scheduleSizeUpdate]; }
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context == CompanionMenuContentSizeContext) { [self scheduleSizeUpdate]; return; }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Navigation transitions can initially measure estimated rows.
    [self.tableView setNeedsLayout]; [self.view setNeedsLayout];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; self.requestedSize = CGSizeZero;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self scheduleSizeUpdate];
}
- (void)scheduleSizeUpdate {
    if (self.sizeUpdateScheduled || self.navigationController.topViewController != self) return;
    // Updating a popover size synchronously here reenters UIKit layout. Only the
    // visible menu may resize it; an outgoing submenu must not fight the new one.
    self.sizeUpdateScheduled = YES;
    __weak CompanionVNCMenu *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        CompanionVNCMenu *menu = weak; if (!menu) return;
        menu.sizeUpdateScheduled = NO;
        if (!menu.view.window || menu.navigationController.topViewController != menu) return;
        [menu.tableView layoutIfNeeded];
        CGFloat end = 0;
        for (NSInteger section = 0; section < menu.sections.count; section++) {
            NSInteger rows = [menu tableView:menu.tableView numberOfRowsInSection:section];
            if (rows) end = MAX(end, CGRectGetMaxY([menu.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:rows-1 inSection:section]]));
        }
        // Measure through the last actual row, excluding the grouped table's
        // trailing filler. Dynamic Type rows still determine the content size.
        UIWindow *window = menu.view.window;
        CGRect available = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
        UIViewController *presenter = menu.navigationController.presentingViewController;
        CGRect keyboard = [presenter.view convertRect:presenter.view.keyboardLayoutGuide.layoutFrame toView:window];
        if (keyboard.size.width >= available.size.width * .8 && CGRectGetMinY(keyboard) > CGRectGetMinY(available)) {
            available.size.height = MAX(0, MIN(CGRectGetMaxY(available), CGRectGetMinY(keyboard)) - CGRectGetMinY(available));
        }
        CGFloat chrome = menu.navigationController.navigationBar.bounds.size.height;
        CGFloat room = MAX(80, available.size.height - chrome - 24);
        CGFloat height = MIN(room, ceil(end) + 12 + menu.view.safeAreaInsets.top + menu.view.safeAreaInsets.bottom);
        CGSize size = CGSizeMake(360, height);
        // UIKit adds navigation chrome to this requested body size. Cache the
        // request, rather than comparing with its larger reported size.
        if (fabs(menu.requestedSize.height - height) > 1 || menu.requestedSize.width != size.width) {
            menu.requestedSize = size;
            menu.navigationController.preferredContentSize = size;
        }
    });
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller { return UIModalPresentationNone; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.sections[section][@"items"] count]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return self.sections[section][@"title"]; }
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (![self.sections[section][@"title"] length]) return CGFLOAT_MIN;
    CGFloat line = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote compatibleWithTraitCollection:self.traitCollection].lineHeight;
    return ceil(line) + (section == 0 ? 16 : 24);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return 8; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    NSDictionary *item = self.sections[path.section][@"items"][path.row];
    if (item[@"choices"]) return [self pickerCellForItem:item];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    UIListContentConfiguration *content = cell.defaultContentConfiguration;
    content.text = item[@"title"]; content.secondaryText = item[@"subtitle"];
    content.image = [UIImage systemImageNamed:item[@"symbol"] ?: @"circle"];
    BOOL disabled = [item[@"disabled"] boolValue];
    UIColor *color = disabled ? UIColor.tertiaryLabelColor : [item[@"destructive"] boolValue] ? UIColor.systemRedColor : UIColor.labelColor;
    content.textProperties.color = color; content.imageProperties.tintColor = disabled ? UIColor.tertiaryLabelColor : [item[@"destructive"] boolValue] ? UIColor.systemRedColor : UIColor.systemBlueColor;
    content.textProperties.numberOfLines = 0; content.secondaryTextProperties.numberOfLines = 0;
    cell.contentConfiguration = content;
    cell.accessoryType = [item[@"selected"] boolValue] ? UITableViewCellAccessoryCheckmark : [item[@"submenu"] boolValue] ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = disabled ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    cell.accessibilityIdentifier = [@"session-menu-" stringByAppendingString:item[@"kind"]];
    if (item[@"toggle"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.on = [item[@"toggle"] boolValue];
        toggle.enabled = !disabled;
        toggle.accessibilityLabel = item[@"title"];
        toggle.accessibilityHint = item[@"subtitle"];
        toggle.accessibilityIdentifier = cell.accessibilityIdentifier;
        __weak CompanionVNCMenu *weak = self;
        [toggle addAction:[UIAction actionWithHandler:^(UIAction *action) {
            UISwitch *sender = action.sender;
            CompanionVNCMenu *menu = weak;
            if (!sender.enabled || !menu.selectionHandler) return;
            NSMutableDictionary *choice = item.mutableCopy;
            choice[@"toggle"] = @(sender.on);
            menu.selectionHandler(choice);
        }] forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.isAccessibilityElement = NO;
        cell.accessibilityElements = @[toggle];
        return cell;
    }
    cell.accessibilityTraits = UIAccessibilityTraitButton | (disabled ? UIAccessibilityTraitNotEnabled : 0) | ([item[@"selected"] boolValue] ? UIAccessibilityTraitSelected : 0);
    return cell;
}
- (UITableViewCell *)pickerCellForItem:(NSDictionary *)item {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIButton *picker = [UIButton buttonWithType:UIButtonTypeSystem];
    NSMutableArray<UIAction *> *actions = [NSMutableArray new];
    NSString *value = @"Choose";
    __weak CompanionVNCMenu *weakSelf = self;
    for (NSDictionary *choice in item[@"choices"]) {
        UIImage *image = choice[@"image"] ?: [UIImage systemImageNamed:choice[@"symbol"]];
        UIAction *action = [UIAction actionWithTitle:choice[@"title"] image:image
            identifier:nil handler:^(UIAction *sender) {
                [weakSelf finishSelection:choice];
            }];
        action.subtitle = choice[@"subtitle"];
        if ([choice[@"selected"] boolValue]) {
            action.state = UIMenuElementStateOn;
            value = choice[@"title"];
        }
        [actions addObject:action];
    }
    picker.menu = [UIMenu menuWithChildren:actions];
    picker.showsMenuAsPrimaryAction = YES;
    picker.enabled = ![item[@"disabled"] boolValue] && actions.count > 0;
    picker.accessibilityLabel = item[@"title"];
    picker.accessibilityValue = value;
    picker.accessibilityIdentifier = [@"session-menu-" stringByAppendingString:item[@"kind"]];
    cell.isAccessibilityElement = NO;
    cell.accessibilityElements = @[picker];

    // The entire row is one control. Let UIKit stack the value below the label
    // on narrow popovers and at accessibility text sizes.
    UIListContentConfiguration *content = UIListContentConfiguration.valueCellConfiguration;
    content.text = item[@"title"];
    content.secondaryText = value;
    content.textProperties.numberOfLines = 0;
    content.secondaryTextProperties.numberOfLines = 0;
    content.textProperties.color = picker.enabled ? UIColor.labelColor : UIColor.tertiaryLabelColor;
    content.secondaryTextProperties.color = picker.enabled ? UIColor.systemBlueColor : UIColor.tertiaryLabelColor;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(10, 0, 10, 0);
    content.axesPreservingSuperviewLayoutMargins = 0;
    UIListContentView *label = [[UIListContentView alloc] initWithConfiguration:content];
    label.userInteractionEnabled = NO;
    UIImageView *indicator = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.up.chevron.down"]];
    indicator.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleFootnote];
    indicator.tintColor = content.secondaryTextProperties.color;
    // When UIKit stacks the value, the text view must absorb the extra width.
    indicator.contentMode = UIViewContentModeScaleAspectFit;
    [indicator setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [indicator setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [cell.contentView addSubview:picker];
    [picker addSubview:label];
    [picker addSubview:indicator];
    picker.translatesAutoresizingMaskIntoConstraints = label.translatesAutoresizingMaskIntoConstraints = indicator.translatesAutoresizingMaskIntoConstraints = NO;
    UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [picker.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
        [picker.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
        [picker.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [picker.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
        [picker.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        [label.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor constant:40],
        [label.topAnchor constraintEqualToAnchor:picker.topAnchor],
        [label.bottomAnchor constraintEqualToAnchor:picker.bottomAnchor],
        [label.trailingAnchor constraintEqualToAnchor:indicator.leadingAnchor constant:-6],
        [indicator.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [indicator.centerYAnchor constraintEqualToAnchor:picker.centerYAnchor]
    ]];
    return cell;
}
- (void)finishSelection:(NSDictionary *)item {
    void (^handler)(NSDictionary *) = self.selectionHandler;
    [self dismissViewControllerAnimated:YES completion:^{ if (handler) handler(item); }];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    NSDictionary *item = self.sections[path.section][@"items"][path.row];
    if (item[@"choices"] || [item[@"disabled"] boolValue]) { [tableView deselectRowAtIndexPath:path animated:NO]; return; }
    if (item[@"toggle"]) {
        [tableView deselectRowAtIndexPath:path animated:NO];
        UISwitch *toggle = (UISwitch *)[tableView cellForRowAtIndexPath:path].accessoryView;
        [toggle setOn:!toggle.on animated:YES];
        [toggle sendActionsForControlEvents:UIControlEventValueChanged];
        return;
    }
    if ([item[@"push"] boolValue]) {
        [tableView deselectRowAtIndexPath:path animated:YES];
        if (self.selectionHandler) self.selectionHandler(item);
        return;
    }
    [self finishSelection:item];
}
@end
