// SPDX-License-Identifier: GPL-3.0-only
#import "PagePicker.h"

static BOOL SelectableFile(NSURL *url) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
    return [attributes[NSFileType] isEqualToString:NSFileTypeRegular];
}

@interface LSPagePicker () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation LSPagePicker {
    yozora_core *_core;
    unsigned _identifier;
    BOOL _multiple;
    NSArray<NSURL *> *_files;
    NSArray<NSString *> *_titles;
    NSMutableIndexSet *_selected;
    NSMutableIndexSet *_disabled;
    UITableView *_table;
}

+ (instancetype)takeRequestFrom:(yozora_core *)core inView:(UIView *)view {
    // This is called on the display link. Reuse the large choice buffer between pages.
    static yozora_choice choice;
    yozora_file_request files;
    BOOL list = yozora_core_take_choice(core, &choice);
    if (!list && !yozora_core_take_files(core, &files)) return nil;
    LSPagePicker *picker = [[self alloc] initWithFrame:view.bounds];
    picker->_core = core;
    picker->_selected = [NSMutableIndexSet indexSet];
    picker->_disabled = [NSMutableIndexSet indexSet];
    if (list) [picker configureChoice:&choice];
    else [picker configureFiles:&files];
    [view endEditing:YES];
    [view addSubview:picker];
    return picker;
}

- (void)configureChoice:(const yozora_choice *)choice {
    _identifier = choice->id;
    _multiple = choice->multiple;
    NSMutableArray *titles = [NSMutableArray array];
    for (int i = 0; i < choice->count; i++) {
        int flags = choice->items[i].flags;
        [titles addObject:[NSString stringWithUTF8String:choice->items[i].text] ?: @""];
        if (flags & (YOZORA_CHOICE_DISABLED | YOZORA_CHOICE_GROUP | YOZORA_CHOICE_SEPARATOR))
            [_disabled addIndex:i];
        if (_multiple ? (flags & YOZORA_CHOICE_SELECTED) : i == choice->selected)
            [_selected addIndex:i];
    }
    _titles = titles;
    [self showTable:@"选择选项"];
}

- (void)configureFiles:(const yozora_file_request *)request {
    _identifier = request->id;
    _multiple = request->multiple;
    _files = @[];
    [self showTable:@"选择上传文件"];
    __weak LSPagePicker *weakPicker = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *folder = [manager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        NSMutableArray<NSURL *> *files = [NSMutableArray array];
        if (folder) {
            NSArray *entries = [manager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
                                                       options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
            for (NSURL *entry in entries)
                if (SelectableFile(entry)) [files addObject:entry];
        }
        [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            LSPagePicker *picker = weakPicker;
            if (!picker || !picker->_core) return;
            picker->_files = files;
            picker->_titles = [files valueForKey:@"lastPathComponent"];
            if (!files.count) {
                UILabel *empty = [UILabel new];
                empty.textAlignment = NSTextAlignmentCenter;
                empty.text = @"当前应用的文稿目录为空";
                picker->_table.backgroundView = empty;
            }
            [picker->_table reloadData];
        });
    });
}

- (void)showTable:(NSString *)title {
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UINavigationItem *item = [[UINavigationItem alloc] initWithTitle:title];
    item.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                        target:self action:@selector(cancel)];
    if (_multiple || _files)
        item.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                             target:self action:@selector(done)];
    UINavigationBar *bar = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 44)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bar.translucent = NO;
    bar.items = @[item];
    [self addSubview:bar];
    CGRect frame = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(44, 0, 0, 0));
    _table = [[UITableView alloc] initWithFrame:frame style:UITableViewStylePlain];
    _table.autoresizingMask = self.autoresizingMask;
    _table.dataSource = self;
    _table.delegate = self;
    [self addSubview:_table];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _titles.count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"Option"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Option"];
    cell.textLabel.text = _titles[index.row];
    cell.textLabel.enabled = ![_disabled containsIndex:index.row];
    cell.userInteractionEnabled = cell.textLabel.enabled;
    cell.accessoryType = [_selected containsIndex:index.row] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:NO];
    if ([_disabled containsIndex:index.row]) return;
    if (!_multiple) [_selected removeAllIndexes];
    if ([_selected containsIndex:index.row]) [_selected removeIndex:index.row];
    else if (!_files || _selected.count < 64) [_selected addIndex:index.row];
    if (!_multiple && !_files) [self done];
    else [table reloadData];
}

- (void)finish:(BOOL)accepted {
    if (!_core) return;
    if (_files) {
        const char *paths[64];
        int count = 0;
        for (NSUInteger i = _selected.firstIndex; accepted && i != NSNotFound && count < 64;
             i = [_selected indexGreaterThanIndex:i]) {
            NSURL *url = _files[i];
            if (SelectableFile(url)) paths[count++] = url.fileSystemRepresentation;
        }
        yozora_core_files_respond(_core, _identifier, paths, count);
    } else if (_multiple) {
        int indexes[YOZORA_CHOICE_MAX];
        int count = accepted ? 0 : -1;
        for (NSUInteger i = _selected.firstIndex; accepted && i != NSNotFound; i = [_selected indexGreaterThanIndex:i])
            indexes[count++] = (int)i;
        yozora_core_choices_respond(_core, _identifier, indexes, count);
    } else {
        int chosen = accepted && _selected.count ? (int)_selected.firstIndex : -1;
        yozora_core_choice_respond(_core, _identifier, chosen);
    }
    _core = NULL;
    [self removeFromSuperview];
}

- (void)cancel { [self finish:NO]; }
- (void)done { [self finish:YES]; }
@end
