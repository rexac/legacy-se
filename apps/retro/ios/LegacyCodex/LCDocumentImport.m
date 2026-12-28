#import "LCDocumentImport.h"

@interface LCLocalDocumentList : UITableViewController
@property(nonatomic,copy) NSArray<NSURL *> *files;
@property(nonatomic,copy) void (^didSelect)(NSURL *);
@end

@implementation LCLocalDocumentList

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择本地文件";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *documents = [[manager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    NSError *error = nil;
    NSArray<NSURL *> *entries = documents
        ? [manager contentsOfDirectoryAtURL:documents
                includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey]
                                    options:NSDirectoryEnumerationSkipsHiddenFiles error:&error] : nil;
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *file in entries) {
        NSDictionary *attributes = [file resourceValuesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] error:nil];
        if ([attributes[NSURLIsRegularFileKey] boolValue] && ![attributes[NSURLIsSymbolicLinkKey] boolValue])
            [files addObject:file];
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];
    self.files = files;
    self.tableView.backgroundView = nil;
    if (!self.files.count) {
        UILabel *message = [UILabel new];
        message.textAlignment = NSTextAlignmentCenter;
        message.numberOfLines = 0;
        message.text = error ? @"无法读取 Retro 文件"
            : @"暂无本地文件。\n请在电脑上的 Finder 或 iTunes 文件共享中将文件添加到 Retro。";
        self.tableView.backgroundView = message;
    }
    [self.tableView reloadData];
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.files.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *identifier = @"LocalDocument";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell)
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    cell.textLabel.text = self.files[indexPath.row].lastPathComponent;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSURL *file = self.files[indexPath.row];
    void (^didSelect)(NSURL *) = self.didSelect;
    [self dismissViewControllerAnimated:YES completion:^{ didSelect(file); }];
}

@end

void LCPresentDocumentImport(UIViewController<UIDocumentPickerDelegate> *presenter,
                             void (^didSelect)(NSURL *file)) {
    if (presenter.presentedViewController || !presenter.view.window)
        return;
    if (@available(iOS 11.0, *)) {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
            initWithDocumentTypes:@[@"public.item"] inMode:UIDocumentPickerModeImport];
        picker.delegate = presenter;
        [presenter presentViewController:picker animated:YES completion:nil];
        return;
    }

    LCLocalDocumentList *files = [[LCLocalDocumentList alloc] initWithStyle:UITableViewStylePlain];
    files.didSelect = didSelect;
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:files];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    [presenter presentViewController:navigation animated:YES completion:nil];
}
