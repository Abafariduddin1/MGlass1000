#import "MGMusicViewController.h"
#import "MGSongStore.h"
#import "MGOfflineCapture.h"
#import "MGSongPlayer.h"
#import "MGCloudClient.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "MGSongEffects.h"

static void MGMusicError(UIViewController *screen, NSString *message) {
    if (!screen.viewIfLoaded.window || screen.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"My Songs" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [screen presentViewController:alert animated:YES completion:nil];
}

@interface MGSongEditor : UIViewController
@property(nonatomic, copy) NSDictionary *song;
@property(nonatomic, copy) NSString *spotifyTrack;
@end
@implementation MGSongEditor {
    UIStackView *_stack;
    UILabel *_credits, *_rateLabel, *_bassLabel;
    UISlider *_rate, *_bass;
    UISegmentedControl *_presets;
    UIButton *_play, *_eq;
    NSUInteger _revision;
    NSDictionary *_saved;
}
- (UILabel *)label {
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES; label.numberOfLines = 0;
    [_stack addArrangedSubview:label];
    return label;
}
- (UISlider *)slider:(NSString *)label minimum:(float)min maximum:(float)max {
    UISlider *slider = [UISlider new];
    slider.minimumValue = min; slider.maximumValue = max;
    slider.accessibilityLabel = label;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(finishSlider:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_stack addArrangedSubview:slider]; return slider;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _saved = self.song; self.view.backgroundColor = UIColor.systemBackgroundColor;
    if (self.song[@"id"] && !self.spotifyTrack) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Edit details" style:UIBarButtonItemStylePlain target:self action:@selector(editDetails)];
    UIScrollView *scroll = [UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    _stack = [UIStackView new]; _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 18; _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:_stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide, *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16], [_stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [_stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20], [_stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
        [_stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]]];
    _credits = [self label]; _credits.textColor = UIColor.secondaryLabelColor;
    _presets = [[UISegmentedControl alloc] initWithItems:@[@"Original", @"Sped up", @"Slowed", @"Bass +"]];
    [_presets addTarget:self action:@selector(presetChanged) forControlEvents:UIControlEventValueChanged]; [_stack addArrangedSubview:_presets];
    _eq=[UIButton buttonWithType:UIButtonTypeSystem];
    [self rebuildEQMenu]; [_stack addArrangedSubview:_eq];
    _rateLabel = [self label]; _rate = [self slider:@"Playback speed" minimum:.5 maximum:2];
    _bassLabel = [self label]; _bass = [self slider:@"Bass boost" minimum:0 maximum:12];
    _play = [UIButton buttonWithType:UIButtonTypeSystem];
    [_play.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_play addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    if (self.song[@"id"]) [_stack addArrangedSubview:_play];
    else { UILabel *hint=[self label]; hint.text=@"Saved for this track. Effects apply when MangaGlass plays its local copy."; hint.textColor=UIColor.secondaryLabelColor; }
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(playbackChanged:) name:MGSongPlaybackChanged object:nil];
    [self displaySong];
}
- (void)rebuildEQMenu {
    NSArray *names=MGEQNames();
    NSInteger selected=[self.song[@"eq"] integerValue];
    if (selected<0 || (NSUInteger)selected>=names.count) selected=0;
    [_eq setTitle:[@"EQ · " stringByAppendingString:names[selected]] forState:UIControlStateNormal];
    _eq.showsMenuAsPrimaryAction=YES;
    NSMutableArray *actions=[NSMutableArray array];
    __weak typeof(self) weakSelf=self;
    for (NSUInteger i=0;i<names.count;i++) {
        UIAction *action=[UIAction actionWithTitle:names[i] image:nil identifier:nil handler:^(__unused UIAction *a){
            typeof(self) owner=weakSelf; if (!owner) return;
            NSMutableDictionary *song=[[owner currentEffects] mutableCopy];
            song[@"eq"]=@(i); [owner saveSong:song]; [MGSongPlayer.shared apply:song]; [owner rebuildEQMenu];
        }];
        action.state=i==(NSUInteger)selected ? UIMenuElementStateOn : UIMenuElementStateOff; [actions addObject:action];
    }
    _eq.menu=[UIMenu menuWithTitle:@"Equalizer" children:actions];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; [self.navigationController setToolbarHidden:YES animated:animated];
}
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [self commitEffectsIfNeeded]; }
- (void)playbackChanged:(NSNotification *)notification {
    (void)notification;
    BOOL playing = [MGSongPlayer.shared.songID isEqual:self.song[@"id"]] && MGSongPlayer.shared.playing;
    [_play setTitle:playing ? @"Pause" : @"Play" forState:UIControlStateNormal];
}
- (void)displaySong {
    self.title = self.song[@"title"];
    NSMutableArray *credits = [NSMutableArray array];
    for (NSString *key in @[@"artist", @"album"]) if ([self.song[key] length]) [credits addObject:self.song[key]];
    _credits.text = [credits componentsJoinedByString:@"  ·  "]; _credits.hidden = !credits.count;
    _rate.value = [self.song[@"rate"] floatValue]; _bass.value = [self.song[@"bass"] floatValue];
    [self displayEffects]; [self rebuildEQMenu]; [self playbackChanged:nil];
}
- (void)displayEffects {
    _rateLabel.text = [NSString stringWithFormat:@"Speed   %.2f×", _rate.value];
    _bassLabel.text = [NSString stringWithFormat:@"Bass   +%.1f dB", _bass.value];
    _rate.accessibilityValue = _rateLabel.text; _bass.accessibilityValue = _bassLabel.text;
    _presets.selectedSegmentIndex = MGMatchingPreset(MGNormalizeEffects(_rate.value, _bass.value));
}
- (void)saveSong:(NSDictionary *)song {
    self.song = song; NSUInteger revision = ++_revision;
    if (!song[@"id"]) { MGSaveTrackEffects(self.spotifyTrack,song); _saved=song; return; }
    [MGSongStore.shared save:song completion:^(NSError *error) {
        if (!error) { self->_saved = song; MGSaveTrackEffects(self.spotifyTrack,song); return; }
        if (self->_revision == revision) {
            self.song = self->_saved; [self displaySong]; [MGSongPlayer.shared apply:self.song];
            MGMusicError(self, error.localizedDescription);
        }
    }];
}
- (NSDictionary *)currentEffects {
    NSMutableDictionary *song = [self.song mutableCopy];
    MGSongEffects effects = MGNormalizeEffects(_rate.value, _bass.value);
    song[@"rate"] = @(effects.rate); song[@"bass"] = @(effects.bass);
    return song;
}
- (void)commitEffectsIfNeeded {
    NSDictionary *song = [self currentEffects];
    if (![song isEqual:self.song]) [self saveSong:song];
}
- (void)sliderChanged:(UISlider *)slider {
    MGSongEffects effects = MGNormalizeEffects(_rate.value, _bass.value);
    _rate.value = effects.rate; _bass.value = effects.bass;
    [self displayEffects]; [MGSongPlayer.shared apply:[self currentEffects]];
    if (!slider.tracking) [self commitEffectsIfNeeded];
}
- (void)finishSlider:(UISlider *)slider { (void)slider; [self commitEffectsIfNeeded]; }
- (void)presetChanged {
    MGSongEffects effects = MGEffectsForPreset((int)_presets.selectedSegmentIndex);
    _rate.value = effects.rate; _bass.value = effects.bass;
    [self displayEffects]; [self commitEffectsIfNeeded]; [MGSongPlayer.shared apply:self.song];
}
- (void)toggle {
    NSError *error = nil;
    if (![MGSongPlayer.shared toggle:self.song error:&error]) MGMusicError(self, error.localizedDescription ?: @"This song could not be played.");
}
- (void)closeEffects { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)editDetails {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Song details" message:nil preferredStyle:UIAlertControllerStyleAlert];
    NSArray *keys = @[@"title", @"artist", @"album"];
    for (NSString *key in keys) [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = key.capitalizedString; field.accessibilityLabel = field.placeholder;
        field.text = self.song[key]; field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *form = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        NSMutableDictionary *song = [self.song mutableCopy];
        NSArray<UITextField *> *fields = form.textFields;
        for (NSUInteger i = 0; i < keys.count; ++i) {
            NSString *value = [fields[i].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
            if (i || value.length) song[keys[i]] = value;
        }
        [self saveSong:song]; [self displaySong];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

static void MGPresentEffects(UIViewController *presenter, NSDictionary *song, NSString *track) {
    if (!song || !presenter.viewIfLoaded.window || presenter.presentedViewController) return;
    MGSongEditor *editor=[MGSongEditor new]; editor.song=song; editor.spotifyTrack=track;
    editor.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:editor action:@selector(closeEffects)];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:editor];
    [presenter presentViewController:nav animated:YES completion:nil];
}
void MGShowCurrentSongEffects(UIViewController *presenter) {
    MGPresentEffects(presenter,MGSongPlayer.shared.currentSong,nil);
}
void MGShowSongEffects(UIWindow *window, NSDictionary *song) {
    if (!window || !song) return;
    UIViewController *presenter=window.rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) presenter=presenter.presentedViewController;
    MGPresentEffects(presenter,song,song[@"captureKey"]);
}
void MGShowPlaylistTrackEffects(UIWindow *window, NSString *track, NSString *title, NSString *artist) {
    [MGSongStore.shared list:^(NSArray<NSDictionary *> *songs,NSError *error) {
        UIViewController *presenter=window.rootViewController;
        while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) presenter=presenter.presentedViewController;
        if (error) { MGMusicError(presenter,error.localizedDescription); return; }
        NSDictionary *song=MGFindCapturedTrack(songs,track,title,artist);
        if (!song) {
            NSMutableDictionary *settings=[@{@"title":title,@"artist":artist ?: @"",@"rate":@1,@"bass":@0,@"eq":@0} mutableCopy];
            NSDictionary *stored=MGTrackEffectsFor(track,title,artist);
            for (NSString *key in @[@"rate",@"bass",@"eq"]) if (stored[key]) settings[key]=stored[key];
            song=settings;
        }
        id<UIViewControllerTransitionCoordinator> transition=presenter.transitionCoordinator;
        if (transition && [transition animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
            UIViewController *top=window.rootViewController;
            while (top.presentedViewController) top=top.presentedViewController;
            MGPresentEffects(top,song,track);
        }]) return;
        MGPresentEffects(presenter,song,track);
    }];
}

@interface MGCapturePanel : UIViewController
@end
@implementation MGCapturePanel {
    UILabel *_status, *_result;
    UIButton *_toggle;
    NSTimer *_refresh;
}
- (UILabel *)label {
    UILabel *label = [UILabel new];
    label.numberOfLines = 0;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES;
    return label;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Wi-Fi recording";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    _status = [self label]; _result = [self label];
    _result.textColor = UIColor.secondaryLabelColor;
    _toggle = [UIButton buttonWithType:UIButtonTypeSystem];
    [_toggle addTarget:self action:@selector(toggleSession) forControlEvents:UIControlEventTouchUpInside];
    UILabel *hint = [self label];
    hint.text = @"Start a session, approve the iOS prompt, then play a new track from the beginning. Completed songs appear in My Songs. Only app audio is saved, on this iPhone.";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_toggle, _status, _result, hint]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll]; [scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide, *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:16], [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18], [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-36]]];
}
- (void)refresh {
    MGOfflineCapture *capture = MGOfflineCapture.shared;
    _status.text = capture.status;
    _result.text = capture.lastResult; _result.hidden = !_result.text.length;
    [_toggle setTitle:capture.enabled ? @"Stop session" : @"Start Wi-Fi session" forState:UIControlStateNormal];
}
- (void)toggleSession {
    MGOfflineCapture *capture = MGOfflineCapture.shared;
    if (capture.enabled) [capture stop]; else [capture start];
    [self refresh];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; [self refresh];
    _refresh = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) { (void)timer; [self refresh]; }];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated]; [_refresh invalidate]; _refresh = nil;
}
@end

@interface MGMusicViewController () <UIDocumentPickerDelegate>
@end
@implementation MGMusicViewController {
    NSArray<NSDictionary *> *_songs;
    NSURLSessionTask *_task;
    BOOL _busy, _needsReload;
    UILabel *_status;
    UIBarButtonItem *_add;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"My Songs";
    _add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(pick)];
    _add.accessibilityLabel = @"Import a song";
    UIBarButtonItem *record = [[UIBarButtonItem alloc] initWithTitle:@"Record" style:UIBarButtonItemStylePlain target:self action:@selector(recordPanel)];
    UIBarButtonItem *queue=[[UIBarButtonItem alloc] initWithTitle:@"Play" style:UIBarButtonItemStylePlain target:self action:@selector(queueMenu:)];
    self.navigationItem.rightBarButtonItems = @[_add, record, queue];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(captured:) name:MGCapturedSongSaved object:nil];
    _status = [UILabel new]; _status.textAlignment = NSTextAlignmentCenter; _status.numberOfLines = 0;
    _status.textColor = UIColor.secondaryLabelColor; self.tableView.backgroundView = _status;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; [self.navigationController setToolbarHidden:YES animated:animated];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_busy || (_songs && !_needsReload && !self.driveItem)) return;
    _needsReload = NO;
    [self setBusy:YES message:@"Loading songs…"];
    [MGSongStore.shared list:^(NSArray *songs, NSError *error) {
        [self setBusy:NO message:nil];
        if (error) { MGMusicError(self, error.localizedDescription); return; }
        self->_songs = songs; [self.tableView reloadData]; [self updateStatus];
        if (self.driveItem && self.navigationController.topViewController == self) {
            NSDictionary *item = self.driveItem; self.driveItem = nil;
            for (NSDictionary *song in songs) if ([song[@"driveID"] isEqual:item[@"id"]]) { [self open:song]; return; }
            [self importDrive:item];
        }
    }];
}
- (void)dealloc { [_task cancel]; }
- (void)updateStatus { _status.text = _songs.count ? nil : @"Tap + to import your first song."; }
- (void)setBusy:(BOOL)busy message:(NSString *)message {
    _busy = busy; _add.enabled = !busy; self.tableView.allowsSelection = !busy;
    self.navigationItem.prompt = busy ? message : nil;
    if (busy) _status.text = nil; else [self updateStatus];
}
- (void)open:(NSDictionary *)song {
    _needsReload = YES;
    MGSongEditor *editor = [MGSongEditor new]; editor.song = song;
    [self.navigationController pushViewController:editor animated:YES];
}
- (void)queueMenu:(UIBarButtonItem *)button {
    if (!_songs.count || _busy) return;
    UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"My Songs" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *title in @[@"Play all",@"Shuffle"]) {
        [menu addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            NSError *error=nil;
            if (![MGSongPlayer.shared playSongs:self->_songs shuffled:[title isEqual:@"Shuffle"] error:&error])
                MGMusicError(self,error.localizedDescription ?: @"Could not open saved audio.");
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.barButtonItem=button;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)recordPanel {
    [self.navigationController pushViewController:[MGCapturePanel new] animated:YES];
}
- (void)captured:(NSNotification *)note {
    (void)note;
    [MGSongStore.shared list:^(NSArray *songs, NSError *error) {
        if (error) { self->_needsReload = YES; return; }
        self->_songs = songs; [self.tableView reloadData]; [self updateStatus];
    }];
}
- (void)pick {
    if (_busy) return;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio] asCopy:NO];
    picker.delegate = self; [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller; NSURL *url = urls.firstObject; if (url) [self importURL:url name:url.lastPathComponent driveID:nil];
}
- (void)importURL:(NSURL *)url name:(NSString *)name driveID:(NSString *)driveID {
    [self setBusy:YES message:@"Importing song…"];
    [MGSongStore.shared importURL:url name:name driveID:driveID completion:^(NSDictionary *song, NSError *error) {
        [self setBusy:NO message:nil];
        if (!song) { MGMusicError(self, error.localizedDescription ?: @"Could not read this audio file."); return; }
        self->_songs = [(self->_songs ?: @[]) arrayByAddingObject:song]; [self.tableView reloadData]; [self updateStatus];
        if (self.navigationController.topViewController == self && self.view.window) [self open:song];
    }];
}
- (void)importDrive:(NSDictionary *)item {
    [self setBusy:YES message:@"Downloading song…"];
    __weak typeof(self) weakSelf = self;
    _task = [MGCloudClient.shared downloadFile:item[@"id"] resourceKey:item[@"resourceKey"] kind:@"audio" completion:^(NSURL *url, NSError *error) {
        typeof(self) owner = weakSelf; if (!owner) return;
        if (error || !url) { [owner setBusy:NO message:nil]; MGMusicError(owner, error.localizedDescription ?: @"Download failed."); return; }
        [owner importURL:url name:item[@"name"] driveID:item[@"id"]];
    }];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    (void)table; (void)section; return MGInstalledBuildDisplay();
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    (void)table; (void)section; return (NSInteger)_songs.count;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"Song"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Song"];
    NSDictionary *song = _songs[path.row]; cell.textLabel.text = song[@"title"];
    cell.detailTextLabel.text = song[@"captureKey"] ? ([song[@"artist"] length] ? [@"On this iPhone · " stringByAppendingString:song[@"artist"]] : @"On this iPhone") : song[@"artist"]; cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES]; [self open:_songs[path.row]];
}
- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    (void)table; (void)path; return !_busy;
}
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete || _busy) return;
    NSDictionary *song = _songs[path.row];
    [self setBusy:YES message:@"Removing song…"];
    [MGSongStore.shared remove:song completion:^(NSError *error) {
        [self setBusy:NO message:nil];
        if (error) { MGMusicError(self, error.localizedDescription); return; }
        if (song[@"captureKey"]) [MGOfflineCapture.shared forgetSong:song];
        if ([MGSongPlayer.shared.songID isEqual:song[@"id"]]) [MGSongPlayer.shared stop];
        NSMutableArray *remaining = [self->_songs mutableCopy]; [remaining removeObject:song]; self->_songs = remaining;
        [table reloadData]; [self updateStatus];
    }];
}
@end
