#import "LCFolderPicker.h"
@interface LCFolderPicker ()
@property(nonatomic,strong) NSArray *entries;
@property(nonatomic,copy) NSString *parent;
@end
@implementation LCFolderPicker
- (void)viewDidLoad{[super viewDidLoad];self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"使用此文件夹" style:UIBarButtonItemStyleDone target:self action:@selector(selectFolder)];self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]initWithTitle:@"返回" style:UIBarButtonItemStylePlain target:self action:@selector(back)];self.tableView.tableFooterView=[UIView new];BOOL dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];self.tableView.backgroundColor=dark?[UIColor colorWithWhite:.07 alpha:1]:[UIColor colorWithRed:.94 green:.95 blue:.96 alpha:1];self.tableView.separatorColor=dark?[UIColor colorWithWhite:.2 alpha:1]:[UIColor colorWithWhite:.85 alpha:1];[self refresh];}
- (void)refresh{self.title=self.path;self.load(self.path,^(id data,NSError *error){if(error){UIAlertController *a=[UIAlertController alertControllerWithTitle:@"无法读取目录" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];return;}NSMutableArray *entries=[NSMutableArray array];for(NSDictionary *r in data[@"entries"])if([r[@"type"] isEqual:@"directory"])[entries addObject:r];self.entries=entries;self.parent=[data[@"parent"] isKindOfClass:NSString.class]?data[@"parent"]:nil;[self.tableView reloadData];});}
- (void)back{if(self.parent){self.path=self.parent;[self refresh];}else [self.navigationController popViewControllerAnimated:YES];}
- (void)selectFolder{self.choose(self.path);[self.navigationController popViewControllerAnimated:YES];}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return self.entries.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index{UITableViewCell *c=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];BOOL dark=[NSUserDefaults.standardUserDefaults boolForKey:@"nativeDarkTheme"];c.backgroundColor=dark?[UIColor colorWithWhite:.1 alpha:1]:UIColor.whiteColor;c.textLabel.textColor=dark?[UIColor colorWithWhite:.88 alpha:1]:UIColor.darkTextColor;c.textLabel.font=[UIFont systemFontOfSize:13];c.textLabel.text=self.entries[index.row][@"name"];c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return c;}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index{self.path=self.entries[index.row][@"path"];[self refresh];}
@end
