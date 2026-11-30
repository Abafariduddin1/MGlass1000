#import "MGBookDownloads.h"
#import "MGCloudClient.h"

static BOOL MGBookItem(NSDictionary *item) {
    return [@[@"folder",@"pdf",@"epub",@"image"] containsObject:item[@"type"]];
}

@interface MGBookDownloads : UITableViewController
@property(nonatomic,copy) NSArray<NSDictionary *> *items;
@end

@implementation MGBookDownloads {
    NSMutableIndexSet *_selection;
    NSMutableArray<NSDictionary *> *_pending;
    NSMutableSet<NSString *> *_seen;
    NSURLSessionTask *_task;
    UIBarButtonItem *_download;
    NSUInteger _count, _generation;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Download for offline";
    _selection=[NSMutableIndexSet indexSet];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    _download=[[UIBarButtonItem alloc] initWithTitle:@"Download all" style:UIBarButtonItemStyleDone target:self action:@selector(start)];
    self.navigationItem.rightBarButtonItem=_download;
    _download.enabled=self.items.count>0;
}
- (void)close {
    ++_generation; [_task cancel]; _task=nil; _pending=nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)dealloc { [_task cancel]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section; return (NSInteger)self.items.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section; return @"Tap to select volumes, chapters or individual files";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"Volume"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Volume"];
    NSDictionary *item=self.items[indexPath.row];
    cell.textLabel.text=item[@"name"];
    cell.detailTextLabel.text=[MGCloudClient.shared isSavedBookItem:item] ? @"Available offline" : nil;
    cell.accessoryType=[_selection containsIndex:(NSUInteger)indexPath.row] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (_pending) return;
    NSUInteger index=(NSUInteger)indexPath.row;
    if ([_selection containsIndex:index]) [_selection removeIndex:index]; else [_selection addIndex:index];
    _download.title=_selection.count ? [NSString stringWithFormat:@"Download %lu",(unsigned long)_selection.count] : @"Download all";
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)start {
    if (_pending || !self.items.count) return;
    NSArray *items=_selection.count ? [self.items objectsAtIndexes:_selection] : self.items;
    _pending=[items mutableCopy]; _seen=[NSMutableSet set]; _count=0;
    _download.enabled=NO; self.modalInPresentation=YES;
    [self next:++_generation];
}
- (void)next:(NSUInteger)generation {
    NSDictionary *item;
    while (_pending.count) {
        item=_pending.lastObject; [_pending removeLastObject];
        if (![_seen containsObject:item[@"id"]]) break;
        item=nil;
    }
    if (!item) { [self finish:nil]; return; }
    [_seen addObject:item[@"id"]];
    self.navigationItem.prompt=[NSString stringWithFormat:@"%lu saved · %@",(unsigned long)_count,item[@"name"]];
    __weak typeof(self) weakSelf=self;
    if ([item[@"type"] isEqual:@"folder"]) {
        _task=[MGCloudClient.shared listFolder:item[@"id"] resourceKey:item[@"resourceKey"] completion:^(NSArray<NSDictionary *> *items, NSError *error){
            typeof(self) owner=weakSelf; if (!owner || owner->_generation!=generation) return;
            if (error) { [owner finish:error]; return; }
            for (NSDictionary *entry in items.reverseObjectEnumerator)
                if (MGBookItem(entry)) [owner->_pending addObject:entry];
            [owner next:generation];
        }];
    } else {
        _task=[MGCloudClient.shared saveBookItem:item completion:^(NSURL *file,NSError *error){
            typeof(self) owner=weakSelf; if (!owner || owner->_generation!=generation) return;
            if (!file || error) { [owner finish:error ?: [NSError errorWithDomain:@"MangaGlass.Downloads" code:1 userInfo:nil]]; return; }
            owner->_count++; [owner next:generation];
        }];
    }
}
- (void)finish:(NSError *)error {
    _pending=nil; _task=nil; _download.enabled=YES; self.modalInPresentation=NO;
    self.navigationItem.prompt=error ? @"Download interrupted. Tap Download to resume." : [NSString stringWithFormat:@"%lu files available offline",(unsigned long)_count];
    [self.tableView reloadData];
    if (!error) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Download interrupted" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

void MGChooseBookDownloads(UIViewController *presenter, NSArray<NSDictionary *> *items) {
    if (presenter.presentedViewController) return;
    MGBookDownloads *downloads=[[MGBookDownloads alloc] initWithStyle:UITableViewStyleInsetGrouped];
    downloads.items=[items filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *bindings) {
        (void)bindings; return MGBookItem(item);
    }]];
    [presenter presentViewController:[[UINavigationController alloc] initWithRootViewController:downloads] animated:YES completion:nil];
}
