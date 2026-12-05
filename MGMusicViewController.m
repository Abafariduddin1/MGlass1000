#import "MGMusicViewController.h"
#import "MGAudioDSP.h"
#import "MGGlass.h"
#import "MGSettings.h"
#import "MGSongStore.h"
#import "MGOfflineCapture.h"
#import "MGSongPlayer.h"
#import "MGStreamEffects.h"
#import "MGCloudClient.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "MGSongEffects.h"
#include <math.h>

static void MGMusicError(UIViewController *screen, NSString *message) {
    if (!screen.viewIfLoaded.window || screen.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"My Songs" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [screen presentViewController:alert animated:YES completion:nil];
}

@interface MGEQGraphView : UIView
@property (nonatomic) MGDSPSettings dspSettings;
@end

@implementation MGEQGraphView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.tertiarySystemGroupedBackgroundColor;
        self.layer.cornerRadius = 14;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}
- (void)setDspSettings:(MGDSPSettings)dspSettings {
    _dspSettings = MGDSPNormalize(dspSettings);
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGFloat w = CGRectGetWidth(rect), h = CGRectGetHeight(rect);
    CGFloat left = 10, right = w - 10, top = 12, bottom = h - 22;
    CGFloat plotW = MAX(1, right - left), plotH = MAX(1, bottom - top);
    double minDB = -12.0, maxDB = 18.0;
    double (^yForDB)(double) = ^double(double db) {
        double t = (db - minDB) / (maxDB - minDB);
        if (t < 0) t = 0;
        if (t > 1) t = 1;
        return bottom - t * plotH;
    };
    double minFreq = 25.0, maxFreq = 18000.0;
    double logMin = log10(minFreq), logMax = log10(maxFreq);
    double (^xForFreq)(double) = ^double(double freq) {
        return left + (log10(freq) - logMin) / (logMax - logMin) * plotW;
    };

    // Horizontal dB grid lines
    const double dbLines[] = {-12, -6, 0, 6, 12};
    for (size_t i = 0; i < sizeof(dbLines) / sizeof(dbLines[0]); i++) {
        CGFloat y = (CGFloat)yForDB(dbLines[i]);
        BOOL isZero = fabs(dbLines[i]) < 0.01;
        CGContextSetStrokeColorWithColor(ctx, [UIColor.labelColor colorWithAlphaComponent:isZero ? 0.20 : 0.08].CGColor);
        CGContextSetLineWidth(ctx, isZero ? 1.0 : 0.5);
        CGContextMoveToPoint(ctx, left, y);
        CGContextAddLineToPoint(ctx, right, y);
        CGContextStrokePath(ctx);
    }

    // Vertical frequency grid lines and labels
    const double freqs[] = {60, 250, 1000, 4000, 16000};
    NSArray<NSString *> *freqLabels = @[@"60", @"250", @"1k", @"4k", @"16k"];
    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:9 weight:UIFontWeightMedium],
        NSForegroundColorAttributeName: UIColor.tertiaryLabelColor
    };
    for (NSUInteger i = 0; i < freqLabels.count; i++) {
        CGFloat x = (CGFloat)xForFreq(freqs[i]);
        CGContextSetStrokeColorWithColor(ctx, [UIColor.labelColor colorWithAlphaComponent:0.06].CGColor);
        CGContextSetLineWidth(ctx, 0.5);
        CGContextMoveToPoint(ctx, x, top);
        CGContextAddLineToPoint(ctx, x, bottom);
        CGContextStrokePath(ctx);
        CGSize sz = [freqLabels[i] sizeWithAttributes:attrs];
        [freqLabels[i] drawAtPoint:CGPointMake(MIN(right - sz.width, MAX(left, x - sz.width / 2)), bottom + 5) withAttributes:attrs];
    }

    // Compute curve using shared MGAudioDSP
    MGDSP dsp;
    memset(&dsp, 0, sizeof(dsp));
    MGDSPConfigure(&dsp, 48000.0, 1, self.dspSettings);

    NSInteger steps = 96;
    UIBezierPath *curve = [UIBezierPath bezierPath];
    UIBezierPath *fill = [UIBezierPath bezierPath];
    CGFloat zeroY = (CGFloat)yForDB(0.0);
    for (NSInteger i = 0; i <= steps; i++) {
        double frac = (double)i / (double)steps;
        double freq = pow(10.0, logMin + frac * (logMax - logMin));
        double db = MGDSPResponseDB(&dsp, freq);
        CGPoint pt = CGPointMake(left + (CGFloat)frac * plotW, (CGFloat)yForDB(db));
        if (i == 0) {
            [curve moveToPoint:pt];
            [fill moveToPoint:CGPointMake(pt.x, zeroY)];
            [fill addLineToPoint:pt];
        } else {
            [curve addLineToPoint:pt];
            [fill addLineToPoint:pt];
        }
    }
    [fill addLineToPoint:CGPointMake(right, zeroY)];
    [fill closePath];

    UIColor *accent = MGAccentColor();
    CGContextSaveGState(ctx);
    [fill addClip];
    NSArray *colors = @[(id)[accent colorWithAlphaComponent:0.32].CGColor, (id)[accent colorWithAlphaComponent:0.03].CGColor];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(ctx, gradient, CGPointMake(0, top), CGPointMake(0, bottom), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    CGContextRestoreGState(ctx);

    [accent setStroke];
    curve.lineWidth = 2.5;
    curve.lineJoinStyle = kCGLineJoinRound;
    curve.lineCapStyle = kCGLineCapRound;
    [curve stroke];
}
@end

@interface MGArtworkTile : UIView
@end
@implementation MGArtworkTile {
    CAGradientLayer *_gradient;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerRadius = 14;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        _gradient = [CAGradientLayer layer];
        UIColor *accent = MGAccentColor();
        _gradient.colors = @[
            (id)[accent colorWithAlphaComponent:0.95].CGColor,
            (id)[accent colorWithAlphaComponent:0.45].CGColor
        ];
        _gradient.startPoint = CGPointMake(0, 0);
        _gradient.endPoint = CGPointMake(1, 1);
        [self.layer addSublayer:_gradient];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
        UIImageView *note = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.note" withConfiguration:cfg]];
        note.tintColor = UIColor.whiteColor;
        note.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:note];
        [NSLayoutConstraint activateConstraints:@[
            [note.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [note.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _gradient.frame = self.bounds;
}
@end

static NSString *MGFormatTime(NSTimeInterval seconds) {
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    NSInteger total = (NSInteger)llround(floor(seconds));
    NSInteger mins = total / 60, secs = total % 60;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)mins, (long)secs];
}

@interface MGSongEditor : UIViewController
@property(nonatomic, copy) NSDictionary *song;
@property(nonatomic, copy) NSString *spotifyTrack;
@property(nonatomic) BOOL followCurrentSong;
@end
@implementation MGSongEditor {
    UIStackView *_stack;
    UILabel *_titleLabel, *_credits, *_rateValue, *_bassValue, *_eqBadge, *_streamStatus;
    UILabel *_elapsedLabel, *_remainingLabel;
    UISlider *_scrubber, *_rate, *_bass;
    UIButton *_play, *_repeatBtn, *_prevBtn, *_nextBtn, *_stopBtn;
    BOOL _scrubbing;
    MGEQGraphView *_graph;
    NSArray<UIButton *> *_quickButtons;
    NSArray<UIButton *> *_eqButtons;
    UIScrollView *_eqScroll;
    NSTimer *_statusTimer;
    NSUInteger _revision;
    NSDictionary *_saved;
}
- (UIView *)makeCard {
    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor.separatorColor colorWithAlphaComponent:0.35].CGColor;
    return card;
}
- (UIButton *)makeChipWithTitle:(NSString *)title tag:(NSInteger)tag action:(SEL)action horizontalPadding:(CGFloat)padH verticalPadding:(CGFloat)padV {
    UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
    chip.tag = tag;
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(padV, padH, padV, padH);
        cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        cfg.title = title;
        cfg.titleLineBreakMode = NSLineBreakByTruncatingTail;
        cfg.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *inAttrs) {
            NSMutableDictionary *out = [inAttrs mutableCopy];
            out[NSFontAttributeName] = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
            return out;
        };
        chip.configuration = cfg;
    } else {
        [chip setTitle:title forState:UIControlStateNormal];
        chip.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        chip.layer.cornerRadius = 16;
        chip.layer.cornerCurve = kCACornerCurveContinuous;
    }
    [chip addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return chip;
}
- (void)styleChip:(UIButton *)chip selected:(BOOL)selected {
    UIColor *accent = MGAccentColor();
    UIColor *bg = selected ? accent : UIColor.tertiarySystemGroupedBackgroundColor;
    UIColor *fg = selected ? UIColor.whiteColor : UIColor.labelColor;
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *cfg = chip.configuration ?: [UIButtonConfiguration plainButtonConfiguration];
        cfg.background.backgroundColor = bg;
        cfg.baseForegroundColor = fg;
        chip.configuration = cfg;
    } else {
        chip.backgroundColor = bg;
        [chip setTitleColor:fg forState:UIControlStateNormal];
    }
}
- (UIView *)makeSliderCardWithIcon:(NSString *)iconName
                             title:(NSString *)title
                        valueLabel:(UILabel *__strong *)valueOut
                            slider:(UISlider *__strong *)sliderOut
                           minimum:(float)min
                           maximum:(float)max
                             ticks:(NSArray<NSString *> *)ticks
                       resetAction:(SEL)resetAction {
    UIView *card = [self makeCard];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:iconName withConfiguration:cfg]];
    icon.tintColor = MGAccentColor();
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [icon.widthAnchor constraintEqualToConstant:22].active = YES;

    UILabel *heading = [UILabel new];
    heading.text = title;
    heading.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    heading.textColor = UIColor.labelColor;

    UILabel *value = [UILabel new];
    value.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
    value.textColor = MGAccentColor();
    *valueOut = value;

    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    [reset setTitle:@"Reset" forState:UIControlStateNormal];
    reset.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    reset.tintColor = UIColor.secondaryLabelColor;
    [reset addTarget:self action:resetAction forControlEvents:UIControlEventTouchUpInside];

    UIView *spacer = [UIView new];
    [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[icon, heading, spacer, value, reset]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 8;

    UISlider *slider = [UISlider new];
    slider.minimumValue = min;
    slider.maximumValue = max;
    slider.minimumTrackTintColor = MGAccentColor();
    slider.accessibilityLabel = title;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(finishSlider:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    *sliderOut = slider;

    UIStackView *tickRow = [UIStackView new];
    tickRow.axis = UILayoutConstraintAxisHorizontal;
    tickRow.distribution = UIStackViewDistributionEqualSpacing;
    for (NSString *t in ticks) {
        UILabel *lbl = [UILabel new];
        lbl.text = t;
        lbl.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
        lbl.textColor = UIColor.tertiaryLabelColor;
        [tickRow addArrangedSubview:lbl];
    }

    UIStackView *inner = [[UIStackView alloc] initWithArrangedSubviews:@[header, slider, tickRow]];
    inner.axis = UILayoutConstraintAxisVertical;
    inner.spacing = 10;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16]
    ]];
    return card;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _saved = self.song;
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.title = @"Audio Effects";
    if (self.song[@"id"] && !self.spotifyTrack) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Edit details" style:UIBarButtonItemStylePlain target:self action:@selector(editDetails)];
    }

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];

    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 14;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:_stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide, *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [_stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [_stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [_stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];

    // 1. Header Card
    UIView *headerCard = [self makeCard];
    MGArtworkTile *art = [MGArtworkTile new];
    art.translatesAutoresizingMaskIntoConstraints = NO;
    [art.widthAnchor constraintEqualToConstant:54].active = YES;
    [art.heightAnchor constraintEqualToConstant:54].active = YES;

    _titleLabel = [UILabel new];
    _titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    _titleLabel.textColor = UIColor.labelColor;
    _titleLabel.numberOfLines = 2;

    _credits = [UILabel new];
    _credits.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    _credits.textColor = UIColor.secondaryLabelColor;
    _credits.numberOfLines = 1;

    UILabel *badge = [UILabel new];
    BOOL isLocal = self.song[@"id"] != nil;
    badge.text = isLocal ? @"  Saved on this iPhone  " : @"  Live on Spotify  ";
    badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    badge.textColor = MGAccentColor();
    badge.backgroundColor = [MGAccentColor() colorWithAlphaComponent:0.15];
    badge.layer.cornerRadius = 9;
    badge.clipsToBounds = YES;
    [badge.heightAnchor constraintEqualToConstant:20].active = YES;

    UIStackView *badgeRow = [[UIStackView alloc] initWithArrangedSubviews:@[badge, [UIView new]]];
    badgeRow.axis = UILayoutConstraintAxisHorizontal;

    UIStackView *meta = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _credits, badgeRow]];
    meta.axis = UILayoutConstraintAxisVertical;
    meta.spacing = 4;

    UIStackView *headerRow = [[UIStackView alloc] initWithArrangedSubviews:@[art, meta]];
    headerRow.axis = UILayoutConstraintAxisHorizontal;
    headerRow.alignment = UIStackViewAlignmentCenter;
    headerRow.spacing = 14;
    headerRow.translatesAutoresizingMaskIntoConstraints = NO;
    [headerCard addSubview:headerRow];
    [NSLayoutConstraint activateConstraints:@[
        [headerRow.topAnchor constraintEqualToAnchor:headerCard.topAnchor constant:14],
        [headerRow.bottomAnchor constraintEqualToAnchor:headerCard.bottomAnchor constant:-14],
        [headerRow.leadingAnchor constraintEqualToAnchor:headerCard.leadingAnchor constant:14],
        [headerRow.trailingAnchor constraintEqualToAnchor:headerCard.trailingAnchor constant:-14]
    ]];
    [_stack addArrangedSubview:headerCard];

    // 2. Quick Speed/Bass Preset Chips
    UIStackView *quickRow = [UIStackView new];
    quickRow.axis = UILayoutConstraintAxisHorizontal;
    quickRow.distribution = UIStackViewDistributionFillEqually;
    quickRow.spacing = 8;
    NSArray<NSString *> *quickTitles = @[@"Original", @"Sped up", @"Slowed", @"Bass +"];
    NSMutableArray<UIButton *> *quickButtons = [NSMutableArray array];
    for (NSUInteger i = 0; i < quickTitles.count; i++) {
        UIButton *chip = [self makeChipWithTitle:quickTitles[i] tag:(NSInteger)i action:@selector(quickPresetTapped:) horizontalPadding:6 verticalPadding:10];
        [quickRow addArrangedSubview:chip];
        [quickButtons addObject:chip];
    }
    _quickButtons = quickButtons;
    [_stack addArrangedSubview:quickRow];

    // 3. Equalizer Card with live frequency curve + 15 preset chips
    UIView *eqCard = [self makeCard];
    UIImageSymbolConfiguration *eqCfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
    UIImageView *eqIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"waveform" withConfiguration:eqCfg]];
    eqIcon.tintColor = MGAccentColor();
    [eqIcon.widthAnchor constraintEqualToConstant:22].active = YES;

    UILabel *eqHeading = [UILabel new];
    eqHeading.text = @"Equalizer";
    eqHeading.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    eqHeading.textColor = UIColor.labelColor;

    _eqBadge = [UILabel new];
    _eqBadge.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    _eqBadge.textColor = MGAccentColor();

    UIView *eqSpacer = [UIView new];
    [eqSpacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *eqHeader = [[UIStackView alloc] initWithArrangedSubviews:@[eqIcon, eqHeading, eqSpacer, _eqBadge]];
    eqHeader.axis = UILayoutConstraintAxisHorizontal;
    eqHeader.alignment = UIStackViewAlignmentCenter;
    eqHeader.spacing = 8;

    _graph = [MGEQGraphView new];
    [_graph.heightAnchor constraintEqualToConstant:128].active = YES;

    _eqScroll = [UIScrollView new];
    _eqScroll.showsHorizontalScrollIndicator = NO;
    UIStackView *eqChipsStack = [UIStackView new];
    eqChipsStack.axis = UILayoutConstraintAxisHorizontal;
    eqChipsStack.spacing = 8;
    eqChipsStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_eqScroll addSubview:eqChipsStack];
    [NSLayoutConstraint activateConstraints:@[
        [eqChipsStack.topAnchor constraintEqualToAnchor:_eqScroll.contentLayoutGuide.topAnchor],
        [eqChipsStack.bottomAnchor constraintEqualToAnchor:_eqScroll.contentLayoutGuide.bottomAnchor],
        [eqChipsStack.leadingAnchor constraintEqualToAnchor:_eqScroll.contentLayoutGuide.leadingAnchor],
        [eqChipsStack.trailingAnchor constraintEqualToAnchor:_eqScroll.contentLayoutGuide.trailingAnchor],
        [eqChipsStack.heightAnchor constraintEqualToAnchor:_eqScroll.frameLayoutGuide.heightAnchor]
    ]];
    NSArray<NSString *> *eqNames = MGEQNames();
    NSMutableArray<UIButton *> *eqButtons = [NSMutableArray arrayWithCapacity:eqNames.count];
    for (NSUInteger i = 0; i < eqNames.count; i++) {
        UIButton *chip = [self makeChipWithTitle:eqNames[i] tag:(NSInteger)i action:@selector(eqChipTapped:) horizontalPadding:14 verticalPadding:8];
        [eqChipsStack addArrangedSubview:chip];
        [eqButtons addObject:chip];
    }
    _eqButtons = eqButtons;
    [_eqScroll.heightAnchor constraintEqualToConstant:36].active = YES;

    UIStackView *eqInner = [[UIStackView alloc] initWithArrangedSubviews:@[eqHeader, _graph, _eqScroll]];
    eqInner.axis = UILayoutConstraintAxisVertical;
    eqInner.spacing = 12;
    eqInner.translatesAutoresizingMaskIntoConstraints = NO;
    [eqCard addSubview:eqInner];
    [NSLayoutConstraint activateConstraints:@[
        [eqInner.topAnchor constraintEqualToAnchor:eqCard.topAnchor constant:16],
        [eqInner.bottomAnchor constraintEqualToAnchor:eqCard.bottomAnchor constant:-16],
        [eqInner.leadingAnchor constraintEqualToAnchor:eqCard.leadingAnchor constant:16],
        [eqInner.trailingAnchor constraintEqualToAnchor:eqCard.trailingAnchor constant:-16]
    ]];
    [_stack addArrangedSubview:eqCard];

    // 4. Speed Card
    UIView *speedCard = [self makeSliderCardWithIcon:@"speedometer"
                                               title:@"Playback Speed"
                                          valueLabel:&_rateValue
                                              slider:&_rate
                                             minimum:0.5f
                                             maximum:2.0f
                                               ticks:@[@"0.5×", @"1.0×", @"1.5×", @"2.0×"]
                                         resetAction:@selector(resetRate)];
    [_stack addArrangedSubview:speedCard];

    // 5. Bass Card
    UIView *bassCard = [self makeSliderCardWithIcon:@"speaker.wave.3.fill"
                                              title:@"Bass Boost"
                                         valueLabel:&_bassValue
                                             slider:&_bass
                                            minimum:0.0f
                                            maximum:12.0f
                                              ticks:@[@"0 dB", @"+4 dB", @"+8 dB", @"+12 dB"]
                                        resetAction:@selector(resetBass)];
    [_stack addArrangedSubview:bassCard];

    // 6. Local Playback Scrubber & Transport Card (for local copies)
    if (isLocal) {
        UIView *playerCard = [self makeCard];

        _scrubber = [UISlider new];
        _scrubber.minimumValue = 0;
        _scrubber.maximumValue = 1;
        _scrubber.minimumTrackTintColor = MGAccentColor();
        _scrubber.accessibilityLabel = @"Playback position";
        [_scrubber addTarget:self action:@selector(scrubberBegin:) forControlEvents:UIControlEventTouchDown];
        [_scrubber addTarget:self action:@selector(scrubberChanged:) forControlEvents:UIControlEventValueChanged];
        [_scrubber addTarget:self action:@selector(scrubberEnd:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

        _elapsedLabel = [UILabel new];
        _elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
        _elapsedLabel.textColor = UIColor.secondaryLabelColor;
        _elapsedLabel.text = @"0:00";

        _remainingLabel = [UILabel new];
        _remainingLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
        _remainingLabel.textColor = UIColor.secondaryLabelColor;
        _remainingLabel.textAlignment = NSTextAlignmentRight;
        _remainingLabel.text = @"-0:00";

        UIStackView *timeRow = [[UIStackView alloc] initWithArrangedSubviews:@[_elapsedLabel, _remainingLabel]];
        timeRow.axis = UILayoutConstraintAxisHorizontal;
        timeRow.distribution = UIStackViewDistributionFillEqually;

        UIButton *(^makeTransport)(NSString *, CGFloat, NSString *, SEL) = ^UIButton *(NSString *sym, CGFloat pt, NSString *label, SEL action) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightSemibold];
            [b setImage:[UIImage systemImageNamed:sym withConfiguration:c] forState:UIControlStateNormal];
            b.tintColor = UIColor.labelColor;
            b.accessibilityLabel = label;
            [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
            [b.widthAnchor constraintEqualToConstant:44].active = YES;
            [b.heightAnchor constraintEqualToConstant:44].active = YES;
            return b;
        };

        _repeatBtn = makeTransport(@"repeat", 16, @"Repeat", @selector(toggleRepeat));
        _prevBtn = makeTransport(@"backward.fill", 20, @"Previous", @selector(previousSong));
        _nextBtn = makeTransport(@"forward.fill", 20, @"Next", @selector(nextSong));
        _stopBtn = makeTransport(@"stop.fill", 16, @"Stop playback", @selector(stopSong));
        _stopBtn.tintColor = UIColor.systemRedColor;

        _play = [UIButton buttonWithType:UIButtonTypeCustom];
        _play.backgroundColor = MGAccentColor();
        _play.tintColor = UIColor.whiteColor;
        _play.layer.cornerRadius = 26;
        _play.layer.cornerCurve = kCACornerCurveContinuous;
        [_play.widthAnchor constraintEqualToConstant:52].active = YES;
        [_play.heightAnchor constraintEqualToConstant:52].active = YES;
        [_play addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];

        UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[_repeatBtn, _prevBtn, _play, _nextBtn, _stopBtn]];
        controls.axis = UILayoutConstraintAxisHorizontal;
        controls.alignment = UIStackViewAlignmentCenter;
        controls.distribution = UIStackViewDistributionEqualCentering;

        UIStackView *pInner = [[UIStackView alloc] initWithArrangedSubviews:@[_scrubber, timeRow, controls]];
        pInner.axis = UILayoutConstraintAxisVertical;
        pInner.spacing = 6;
        [pInner setCustomSpacing:12 afterView:timeRow];
        pInner.translatesAutoresizingMaskIntoConstraints = NO;
        [playerCard addSubview:pInner];
        [NSLayoutConstraint activateConstraints:@[
            [pInner.topAnchor constraintEqualToAnchor:playerCard.topAnchor constant:16],
            [pInner.bottomAnchor constraintEqualToAnchor:playerCard.bottomAnchor constant:-14],
            [pInner.leadingAnchor constraintEqualToAnchor:playerCard.leadingAnchor constant:16],
            [pInner.trailingAnchor constraintEqualToAnchor:playerCard.trailingAnchor constant:-16]
        ]];
        // Place the playback scrubber card right below the song header for instant access.
        [_stack insertArrangedSubview:playerCard atIndex:1];
    }

    // 7. Reset All Button
    UIButton *resetAll = [UIButton buttonWithType:UIButtonTypeSystem];
    [resetAll setTitle:@"Reset all effects" forState:UIControlStateNormal];
    resetAll.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    resetAll.tintColor = UIColor.systemRedColor;
    resetAll.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    resetAll.layer.cornerRadius = 16;
    resetAll.layer.cornerCurve = kCACornerCurveContinuous;
    [resetAll.heightAnchor constraintEqualToConstant:44].active = YES;
    [resetAll addTarget:self action:@selector(resetAllEffects) forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:resetAll];

    // 8. Live Stream Status & Hint
    _streamStatus = [UILabel new];
    _streamStatus.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _streamStatus.textColor = UIColor.secondaryLabelColor;
    _streamStatus.textAlignment = NSTextAlignmentCenter;
    _streamStatus.numberOfLines = 0;
    [_stack addArrangedSubview:_streamStatus];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(playbackChanged:) name:MGSongPlaybackChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appWillEnterForeground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [self displaySong];
    [self refreshStreamStatus];
}
- (void)dealloc {
    [_statusTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    MGStreamEndPreview();
}
- (void)startStatusTimer {
    if (_statusTimer || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    __weak typeof(self) weakSelf = self;
    _statusTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(__unused NSTimer *t) {
        [weakSelf refreshScrubber];
        [weakSelf refreshStreamStatus];
    }];
    _statusTimer.tolerance = 0.05;
}
- (void)stopStatusTimer {
    [_statusTimer invalidate];
    _statusTimer = nil;
}
- (void)appDidEnterBackground:(NSNotification *)note {
    (void)note;
    [self stopStatusTimer];
}
- (void)appWillEnterForeground:(NSNotification *)note {
    (void)note;
    if (self.isViewLoaded && self.view.window) {
        [self refreshStreamStatus];
        [self refreshScrubber];
        [self startStatusTimer];
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
    [self refreshStreamStatus];
    [self refreshScrubber];
    [self startStatusTimer];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopStatusTimer];
    [self commitEffectsIfNeeded];
    MGStreamEndPreview();
}
- (void)refreshStreamStatus {
    NSString *live = MGStreamEffectsStatus();
    NSString *hint = self.song[@"id"]
        ? @"Saved for this song · applies to local playback and live Spotify."
        : @"Saved for this track · applies live during Spotify playback.";
    _streamStatus.text = [NSString stringWithFormat:@"%@\n%@", live, hint];
}
- (void)refreshScrubber {
    if (!_scrubber || _scrubbing) return;
    MGSongPlayer *player = MGSongPlayer.shared;
    BOOL isCurrent = [player.songID isEqual:self.song[@"id"]];
    NSTimeInterval duration = isCurrent ? player.duration : 0;
    NSTimeInterval current = isCurrent ? player.currentTime : 0;
    _scrubber.enabled = isCurrent && duration > 0;
    if (duration > 0) {
        _scrubber.value = (float)(current / duration);
        _elapsedLabel.text = MGFormatTime(current);
        _remainingLabel.text = [@"-" stringByAppendingString:MGFormatTime(MAX(0, duration - current))];
    } else {
        _scrubber.value = 0;
        _elapsedLabel.text = @"0:00";
        _remainingLabel.text = @"-0:00";
    }
    _repeatBtn.tintColor = player.repeat ? MGAccentColor() : UIColor.secondaryLabelColor;
}
- (void)scrubberBegin:(UISlider *)slider {
    (void)slider;
    _scrubbing = YES;
}
- (void)scrubberChanged:(UISlider *)slider {
    NSTimeInterval duration = MGSongPlayer.shared.duration;
    if (duration <= 0) return;
    NSTimeInterval target = (NSTimeInterval)slider.value * duration;
    _elapsedLabel.text = MGFormatTime(target);
    _remainingLabel.text = [@"-" stringByAppendingString:MGFormatTime(MAX(0, duration - target))];
}
- (void)scrubberEnd:(UISlider *)slider {
    _scrubbing = NO;
    NSTimeInterval duration = MGSongPlayer.shared.duration;
    if (duration > 0 && [MGSongPlayer.shared.songID isEqual:self.song[@"id"]]) {
        [MGSongPlayer.shared seekToTime:(NSTimeInterval)slider.value * duration];
    }
    [self refreshScrubber];
}
- (void)toggleRepeat {
    MGSongPlayer.shared.repeat = !MGSongPlayer.shared.repeat;
    [self refreshScrubber];
}
- (void)previousSong {
    if (MGSongPlayer.shared.currentTime > 3.0 && [MGSongPlayer.shared.songID isEqual:self.song[@"id"]]) {
        [MGSongPlayer.shared seekToTime:0];
        return;
    }
    [MGSongPlayer.shared advance:-1 error:NULL];
}
- (void)nextSong { [MGSongPlayer.shared advance:1 error:NULL]; }
- (void)stopSong { [MGSongPlayer.shared stop]; }
- (void)playbackChanged:(NSNotification *)notification {
    (void)notification;
    if (self.followCurrentSong && MGSongPlayer.shared.currentSong &&
        ![MGSongPlayer.shared.currentSong[@"id"] isEqual:self.song[@"id"]]) {
        [self commitEffectsIfNeeded];
        self.song = MGSongPlayer.shared.currentSong;
        _saved = self.song;
        [self displaySong];
        return;
    }
    BOOL playing = [MGSongPlayer.shared.songID isEqual:self.song[@"id"]] && MGSongPlayer.shared.playing;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightBold];
    [_play setImage:[UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    _play.accessibilityLabel = playing ? @"Pause" : @"Play";
    [self refreshScrubber];
}
- (void)displaySong {
    _titleLabel.text = self.song[@"title"] ?: @"Untitled";
    NSMutableArray *credits = [NSMutableArray array];
    for (NSString *key in @[@"artist", @"album"]) if ([self.song[key] length]) [credits addObject:self.song[key]];
    _credits.text = [credits componentsJoinedByString:@" · "];
    _credits.hidden = !credits.count;
    _rate.value = [self.song[@"rate"] floatValue] ?: 1.0f;
    _bass.value = [self.song[@"bass"] floatValue];
    [self displayEffects];
    [self playbackChanged:nil];
}
- (void)displayEffects {
    _rateValue.text = [NSString stringWithFormat:@"%.2f×", _rate.value];
    _bassValue.text = [NSString stringWithFormat:@"+%.1f dB", _bass.value];
    _rate.accessibilityValue = _rateValue.text;
    _bass.accessibilityValue = _bassValue.text;

    int quick = MGMatchingPreset(MGNormalizeEffects(_rate.value, _bass.value));
    for (NSUInteger i = 0; i < _quickButtons.count; i++) {
        [self styleChip:_quickButtons[i] selected:(NSInteger)i == quick];
    }

    int eq = (int)[self.song[@"eq"] integerValue];
    if (eq < 0 || eq >= MGEQPresetCount()) eq = 0;
    _eqBadge.text = [NSString stringWithUTF8String:MGEQPresetName(eq)];
    for (NSUInteger i = 0; i < _eqButtons.count; i++) {
        [self styleChip:_eqButtons[i] selected:(int)i == eq];
    }
    _graph.dspSettings = (MGDSPSettings){_rate.value, _bass.value, eq};
}
- (void)applyLive:(NSDictionary *)song {
    [MGSongPlayer.shared apply:song];
    MGStreamPreview(self.spotifyTrack ?: song[@"captureKey"], song[@"title"], song[@"artist"], song);
}
- (void)saveSong:(NSDictionary *)song {
    self.song = song; NSUInteger revision = ++_revision;
    if (!song[@"id"]) { MGSaveTrackEffects(self.spotifyTrack, song); _saved = song; return; }
    [MGSongStore.shared save:song completion:^(NSError *error) {
        if (!error) { self->_saved = song; MGSaveTrackEffects(self.spotifyTrack ?: song[@"captureKey"], song); return; }
        if (self->_revision == revision) {
            self.song = self->_saved; [self displaySong]; [self applyLive:self.song];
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
    [self displayEffects];
    [self applyLive:[self currentEffects]];
    if (!slider.tracking) [self commitEffectsIfNeeded];
}
- (void)finishSlider:(UISlider *)slider { (void)slider; [self commitEffectsIfNeeded]; }
- (void)quickPresetTapped:(UIButton *)button {
    MGSongEffects effects = MGEffectsForPreset((int)button.tag);
    _rate.value = effects.rate; _bass.value = effects.bass;
    [self displayEffects];
    [self commitEffectsIfNeeded];
    [self applyLive:self.song];
}
- (void)eqChipTapped:(UIButton *)button {
    NSMutableDictionary *song = [[self currentEffects] mutableCopy];
    song[@"eq"] = @(button.tag);
    [self saveSong:song];
    [self displayEffects];
    [self applyLive:song];
    CGRect frame = [button convertRect:button.bounds toView:_eqScroll];
    [_eqScroll scrollRectToVisible:CGRectInset(frame, -16, 0) animated:YES];
}
- (void)resetRate {
    _rate.value = 1.0f;
    [self displayEffects]; [self commitEffectsIfNeeded]; [self applyLive:self.song];
}
- (void)resetBass {
    _bass.value = 0.0f;
    [self displayEffects]; [self commitEffectsIfNeeded]; [self applyLive:self.song];
}
- (void)resetAllEffects {
    _rate.value = 1.0f; _bass.value = 0.0f;
    NSMutableDictionary *song = [[self currentEffects] mutableCopy];
    song[@"eq"] = @0;
    [self saveSong:song];
    [self displayEffects];
    [self applyLive:song];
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

static void MGPresentEffects(UIViewController *presenter, NSDictionary *song, NSString *track, BOOL follow) {
    if (!song || !presenter.viewIfLoaded.window || (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed)) return;
    MGSongEditor *editor=[MGSongEditor new]; editor.song=song; editor.spotifyTrack=track; editor.followCurrentSong=follow;
    editor.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:editor action:@selector(closeEffects)];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:editor];
    [presenter presentViewController:nav animated:YES completion:nil];
}
void MGShowCurrentSongEffects(UIViewController *presenter) {
    MGPresentEffects(presenter,MGSongPlayer.shared.currentSong,MGSongPlayer.shared.currentSong[@"captureKey"],YES);
}
void MGShowSongEffects(UIWindow *window, NSDictionary *song) {
    if (!window || !song) return;
    UIViewController *presenter=window.rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) presenter=presenter.presentedViewController;
    MGPresentEffects(presenter,song,song[@"captureKey"],NO);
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
            while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top=top.presentedViewController;
            MGPresentEffects(top,song,track,NO);
        }]) return;
        MGPresentEffects(presenter,song,track,NO);
    }];
}

@interface MGCapturePanel : UIViewController
@end
@implementation MGCapturePanel {
    UILabel *_modeBadge, *_status, *_result;
    UIButton *_toggle;
    UISwitch *_silentSwitch, *_wifiSwitch, *_replaySwitch, *_fallbackSwitch;
    NSTimer *_refresh;
}
- (UIView *)makeCard {
    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor.separatorColor colorWithAlphaComponent:0.35].CGColor;
    return card;
}
- (UIView *)makeSwitchRow:(NSString *)title subtitle:(NSString *)subtitle outSwitch:(UISwitch *__strong *)outSwitch action:(SEL)action {
    UILabel *t = [UILabel new];
    t.text = title;
    t.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    t.textColor = UIColor.labelColor;
    t.numberOfLines = 0;

    UILabel *sub = [UILabel new];
    sub.text = subtitle;
    sub.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    sub.textColor = UIColor.secondaryLabelColor;
    sub.numberOfLines = 0;

    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[t, sub]];
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 2;

    UISwitch *sw = [UISwitch new];
    sw.onTintColor = MGAccentColor();
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [sw setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    *outSwitch = sw;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[labels, sw]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    return row;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Offline Capture";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide, *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];

    // Status Card
    UIView *statusCard = [self makeCard];
    _modeBadge = [UILabel new];
    _modeBadge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    _modeBadge.textColor = MGAccentColor();
    _modeBadge.backgroundColor = [MGAccentColor() colorWithAlphaComponent:0.15];
    _modeBadge.layer.cornerRadius = 9;
    _modeBadge.clipsToBounds = YES;
    [_modeBadge.heightAnchor constraintEqualToConstant:22].active = YES;

    UIStackView *badgeRow = [[UIStackView alloc] initWithArrangedSubviews:@[_modeBadge, [UIView new]]];
    badgeRow.axis = UILayoutConstraintAxisHorizontal;

    _status = [UILabel new];
    _status.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    _status.textColor = UIColor.labelColor;
    _status.numberOfLines = 0;

    _result = [UILabel new];
    _result.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
    _result.textColor = UIColor.secondaryLabelColor;
    _result.numberOfLines = 0;

    UIStackView *statusInner = [[UIStackView alloc] initWithArrangedSubviews:@[badgeRow, _status, _result]];
    statusInner.axis = UILayoutConstraintAxisVertical;
    statusInner.spacing = 8;
    statusInner.translatesAutoresizingMaskIntoConstraints = NO;
    [statusCard addSubview:statusInner];
    [NSLayoutConstraint activateConstraints:@[
        [statusInner.topAnchor constraintEqualToAnchor:statusCard.topAnchor constant:16],
        [statusInner.bottomAnchor constraintEqualToAnchor:statusCard.bottomAnchor constant:-16],
        [statusInner.leadingAnchor constraintEqualToAnchor:statusCard.leadingAnchor constant:16],
        [statusInner.trailingAnchor constraintEqualToAnchor:statusCard.trailingAnchor constant:-16]
    ]];
    [stack addArrangedSubview:statusCard];

    // Primary Start / Stop Button
    _toggle = [UIButton buttonWithType:UIButtonTypeCustom];
    _toggle.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    [_toggle setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _toggle.layer.cornerRadius = 25;
    _toggle.layer.cornerCurve = kCACornerCurveContinuous;
    [_toggle.heightAnchor constraintEqualToConstant:50].active = YES;
    [_toggle addTarget:self action:@selector(toggleSession) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:_toggle];

    // Options Card
    UIView *optionsCard = [self makeCard];
    UIView *r1 = [self makeSwitchRow:@"Hands-free silent mode"
                            subtitle:@"Mutes speakers while capturing via audio tap so you don't have to listen."
                           outSwitch:&_silentSwitch
                              action:@selector(silentChanged:)];
    UIView *r2 = [self makeSwitchRow:@"Auto-switch to offline"
                            subtitle:@"When Wi-Fi and mobile data drop, smoothly continue the current song from My Songs."
                           outSwitch:&_fallbackSwitch
                              action:@selector(fallbackChanged:)];
    UIView *r3 = [self makeSwitchRow:@"Wi-Fi only capture"
                            subtitle:@"Only capture songs when connected to Wi-Fi."
                           outSwitch:&_wifiSwitch
                              action:@selector(wifiChanged:)];
    UIView *r4 = [self makeSwitchRow:@"Use iOS ReplayKit instead"
                            subtitle:@"Fallback capture using the iOS screen-audio prompt if tap buffers stay at 0."
                           outSwitch:&_replaySwitch
                              action:@selector(replayChanged:)];

    UIStackView *optInner = [[UIStackView alloc] initWithArrangedSubviews:@[r1, r2, r3, r4]];
    optInner.axis = UILayoutConstraintAxisVertical;
    optInner.spacing = 16;
    optInner.translatesAutoresizingMaskIntoConstraints = NO;
    [optionsCard addSubview:optInner];
    [NSLayoutConstraint activateConstraints:@[
        [optInner.topAnchor constraintEqualToAnchor:optionsCard.topAnchor constant:16],
        [optInner.bottomAnchor constraintEqualToAnchor:optionsCard.bottomAnchor constant:-16],
        [optInner.leadingAnchor constraintEqualToAnchor:optionsCard.leadingAnchor constant:16],
        [optInner.trailingAnchor constraintEqualToAnchor:optionsCard.trailingAnchor constant:-16]
    ]];
    [stack addArrangedSubview:optionsCard];

    UILabel *hint = [UILabel new];
    hint.numberOfLines = 0;
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.text = @"Start capture, then play a track or playlist from the beginning in Spotify. Songs missing up to 1.0 second still save cleanly into My Songs.";
    [stack addArrangedSubview:hint];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appWillEnterForeground:) name:UIApplicationWillEnterForegroundNotification object:nil];
}
- (void)dealloc {
    [_refresh invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (void)startRefreshTimer {
    if (_refresh || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    __weak typeof(self) weakSelf = self;
    _refresh = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *timer) { [weakSelf refresh]; }];
    _refresh.tolerance = 0.1;
}
- (void)stopRefreshTimer {
    [_refresh invalidate];
    _refresh = nil;
}
- (void)appDidEnterBackground:(NSNotification *)note {
    (void)note;
    [self stopRefreshTimer];
}
- (void)appWillEnterForeground:(NSNotification *)note {
    (void)note;
    if (self.isViewLoaded && self.view.window) {
        [self refresh];
        [self startRefreshTimer];
    }
}
- (void)silentChanged:(UISwitch *)sw { MGOfflineCapture.shared.silentMode = sw.on; [self refresh]; }
- (void)wifiChanged:(UISwitch *)sw { MGOfflineCapture.shared.wifiOnly = sw.on; [self refresh]; }
- (void)replayChanged:(UISwitch *)sw { MGOfflineCapture.shared.preferReplayKit = sw.on; [self refresh]; }
- (void)fallbackChanged:(UISwitch *)sw { [[MGSettings shared] setValue:@(sw.on) forPreference:@"offlineAutoFallback"]; }
- (void)refresh {
    MGOfflineCapture *capture = MGOfflineCapture.shared;
    _silentSwitch.on = capture.silentMode;
    _wifiSwitch.on = capture.wifiOnly;
    _replaySwitch.on = capture.preferReplayKit;
    _fallbackSwitch.on = [[MGSettings shared] flag:@"offlineAutoFallback"];
    NSString *mode = capture.preferReplayKit ? @"  iOS ReplayKit  " : (capture.silentMode ? @"  Hands-Free Silent Tap  " : @"  Hands-Free Audio Tap  ");
    _modeBadge.text = mode;
    _status.text = capture.status;
    _result.text = capture.lastResult;
    _result.hidden = !_result.text.length;
    _toggle.backgroundColor = capture.enabled ? UIColor.systemRedColor : MGAccentColor();
    [_toggle setTitle:capture.enabled ? @"Stop Capture" : @"Start Hands-Free Capture" forState:UIControlStateNormal];
}
- (void)toggleSession {
    MGOfflineCapture *capture = MGOfflineCapture.shared;
    if (capture.enabled) [capture stop]; else [capture start];
    [self refresh];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    [self startRefreshTimer];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopRefreshTimer];
}
@end

@interface MGSongCell : UITableViewCell
@property (nonatomic, strong) UIView *artBox;
@property (nonatomic, strong) CAGradientLayer *artGradient;
@property (nonatomic, strong) UIImageView *artIcon;
@property (nonatomic, strong) UILabel *titleLabel, *subtitleLabel;
@property (nonatomic, strong) UIButton *effectsButton;
@property (nonatomic, copy) void (^onEffectsTap)(void);
- (void)configureWithSong:(NSDictionary *)song active:(BOOL)active playing:(BOOL)playing;
@end

@implementation MGSongCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        _artBox = [UIView new];
        _artBox.layer.cornerRadius = 11;
        _artBox.layer.cornerCurve = kCACornerCurveContinuous;
        _artBox.clipsToBounds = YES;
        _artBox.translatesAutoresizingMaskIntoConstraints = NO;
        _artGradient = [CAGradientLayer layer];
        _artGradient.startPoint = CGPointMake(0, 0);
        _artGradient.endPoint = CGPointMake(1, 1);
        [_artBox.layer addSublayer:_artGradient];

        _artIcon = [UIImageView new];
        _artIcon.tintColor = UIColor.whiteColor;
        _artIcon.contentMode = UIViewContentModeScaleAspectFit;
        _artIcon.translatesAutoresizingMaskIntoConstraints = NO;
        [_artBox addSubview:_artIcon];

        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        _subtitleLabel = [UILabel new];
        _subtitleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        _subtitleLabel.textColor = UIColor.secondaryLabelColor;
        _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _subtitleLabel]];
        labels.axis = UILayoutConstraintAxisVertical;
        labels.spacing = 2;
        labels.translatesAutoresizingMaskIntoConstraints = NO;

        _effectsButton = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *ecfg = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
        [_effectsButton setImage:[UIImage systemImageNamed:@"slider.horizontal.3" withConfiguration:ecfg] forState:UIControlStateNormal];
        _effectsButton.tintColor = MGAccentColor();
        _effectsButton.backgroundColor = [MGAccentColor() colorWithAlphaComponent:0.13];
        _effectsButton.layer.cornerRadius = 17;
        _effectsButton.layer.cornerCurve = kCACornerCurveContinuous;
        _effectsButton.accessibilityLabel = @"Audio effects and playback bar";
        _effectsButton.translatesAutoresizingMaskIntoConstraints = NO;
        [_effectsButton addTarget:self action:@selector(effectsPressed) forControlEvents:UIControlEventTouchUpInside];

        [self.contentView addSubview:_artBox];
        [self.contentView addSubview:labels];
        [self.contentView addSubview:_effectsButton];
        [NSLayoutConstraint activateConstraints:@[
            [_artBox.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14],
            [_artBox.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_artBox.widthAnchor constraintEqualToConstant:46],
            [_artBox.heightAnchor constraintEqualToConstant:46],
            [_artBox.topAnchor constraintGreaterThanOrEqualToAnchor:self.contentView.topAnchor constant:9],
            [_artBox.bottomAnchor constraintLessThanOrEqualToAnchor:self.contentView.bottomAnchor constant:-9],
            [_artIcon.centerXAnchor constraintEqualToAnchor:_artBox.centerXAnchor],
            [_artIcon.centerYAnchor constraintEqualToAnchor:_artBox.centerYAnchor],
            [labels.leadingAnchor constraintEqualToAnchor:_artBox.trailingAnchor constant:12],
            [labels.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [labels.trailingAnchor constraintEqualToAnchor:_effectsButton.leadingAnchor constant:-10],
            [_effectsButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14],
            [_effectsButton.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_effectsButton.widthAnchor constraintEqualToConstant:34],
            [_effectsButton.heightAnchor constraintEqualToConstant:34]
        ]];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _artGradient.frame = _artBox.bounds;
}
- (void)effectsPressed { if (self.onEffectsTap) self.onEffectsTap(); }
- (void)configureWithSong:(NSDictionary *)song active:(BOOL)active playing:(BOOL)playing {
    UIColor *accent = MGAccentColor();
    _artGradient.colors = active
        ? @[(id)[accent colorWithAlphaComponent:0.95].CGColor, (id)[accent colorWithAlphaComponent:0.50].CGColor]
        : @[(id)[accent colorWithAlphaComponent:0.42].CGColor, (id)[UIColor.tertiarySystemFillColor colorWithAlphaComponent:0.85].CGColor];
    UIImageSymbolConfiguration *icfg = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    _artIcon.image = [UIImage systemImageNamed:(active && playing) ? @"waveform" : @"music.note" withConfiguration:icfg];

    _titleLabel.text = song[@"title"] ?: @"Untitled";
    _titleLabel.textColor = active ? accent : UIColor.labelColor;

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *artist = song[@"artist"];
    if (artist.length) [parts addObject:artist];
    else if (song[@"captureKey"]) [parts addObject:@"On this iPhone"];

    float rate = [song[@"rate"] floatValue] ?: 1.0f;
    float bass = [song[@"bass"] floatValue];
    int eq = (int)[song[@"eq"] integerValue];
    if (fabsf(rate - 1.0f) >= 0.01f) [parts addObject:[NSString stringWithFormat:@"%.2f×", rate]];
    if (bass >= 0.1f) [parts addObject:[NSString stringWithFormat:@"+%.0f dB", bass]];
    if (eq > 0 && eq < MGEQPresetCount()) [parts addObject:[NSString stringWithUTF8String:MGEQPresetName(eq)]];
    _subtitleLabel.text = parts.count ? [parts componentsJoinedByString:@" · "] : @"Offline copy";
    _effectsButton.tintColor = accent;
    _effectsButton.backgroundColor = [accent colorWithAlphaComponent:0.13];
}
@end

@interface MGMusicViewController () <UIDocumentPickerDelegate, UITableViewDragDelegate, UITableViewDropDelegate>
@end
@implementation MGMusicViewController {
    NSMutableArray<NSDictionary *> *_songs;
    NSURLSessionTask *_task;
    BOOL _busy, _needsReload;
    UILabel *_status, *_headerCount;
    UIBarButtonItem *_add, *_reorderItem;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"My Songs";
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight = 64;
    self.tableView.dragInteractionEnabled = YES;
    self.tableView.dragDelegate = self;
    self.tableView.dropDelegate = self;
    [self.tableView registerClass:MGSongCell.class forCellReuseIdentifier:@"Song"];

    _add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(pick)];
    _add.accessibilityLabel = @"Import a song";
    UIBarButtonItem *record = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"record.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(recordPanel)];
    record.accessibilityLabel = @"Offline capture";
    _reorderItem = [[UIBarButtonItem alloc] initWithTitle:@"Reorder" style:UIBarButtonItemStylePlain target:self action:@selector(toggleReorder)];
    self.navigationItem.rightBarButtonItems = @[_add, record, _reorderItem];

    [self buildHeader];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(captured:) name:MGCapturedSongSaved object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(playbackUpdated:) name:MGSongPlaybackChanged object:nil];
    _status = [UILabel new]; _status.textAlignment = NSTextAlignmentCenter; _status.numberOfLines = 0;
    _status.textColor = UIColor.secondaryLabelColor; self.tableView.backgroundView = _status;
}
- (void)buildHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 102)];
    _headerCount = [UILabel new];
    _headerCount.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    _headerCount.textColor = UIColor.secondaryLabelColor;

    UIButton *playAll = [UIButton buttonWithType:UIButtonTypeCustom];
    UIButton *shuffle = [UIButton buttonWithType:UIButtonTypeCustom];
    UIColor *accent = MGAccentColor();
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *p = [UIButtonConfiguration filledButtonConfiguration];
        p.title = @"Play All";
        p.image = [UIImage systemImageNamed:@"play.fill"];
        p.imagePadding = 8;
        p.baseBackgroundColor = accent;
        p.baseForegroundColor = UIColor.whiteColor;
        p.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        playAll.configuration = p;

        UIButtonConfiguration *s = [UIButtonConfiguration tintedButtonConfiguration];
        s.title = @"Shuffle";
        s.image = [UIImage systemImageNamed:@"shuffle"];
        s.imagePadding = 8;
        s.baseBackgroundColor = accent;
        s.baseForegroundColor = accent;
        s.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        shuffle.configuration = s;
    } else {
        [playAll setTitle:@"Play All" forState:UIControlStateNormal];
        playAll.backgroundColor = accent;
        playAll.layer.cornerRadius = 22;
        [shuffle setTitle:@"Shuffle" forState:UIControlStateNormal];
        shuffle.backgroundColor = [accent colorWithAlphaComponent:0.16];
        [shuffle setTitleColor:accent forState:UIControlStateNormal];
        shuffle.layer.cornerRadius = 22;
    }
    [playAll.heightAnchor constraintEqualToConstant:44].active = YES;
    [shuffle.heightAnchor constraintEqualToConstant:44].active = YES;
    [playAll addTarget:self action:@selector(playAllTapped) forControlEvents:UIControlEventTouchUpInside];
    [shuffle addTarget:self action:@selector(shuffleTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[playAll, shuffle]];
    buttons.axis = UILayoutConstraintAxisHorizontal;
    buttons.distribution = UIStackViewDistributionFillEqually;
    buttons.spacing = 12;

    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[_headerCount, buttons]];
    col.axis = UILayoutConstraintAxisVertical;
    col.spacing = 10;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:col];
    [NSLayoutConstraint activateConstraints:@[
        [col.topAnchor constraintEqualToAnchor:header.topAnchor constant:12],
        [col.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [col.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20]
    ]];
    self.tableView.tableHeaderView = header;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; [self.navigationController setToolbarHidden:YES animated:animated];
    [self.tableView reloadData];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_busy || (_songs && !_needsReload && !self.driveItem)) return;
    _needsReload = NO;
    [self setBusy:YES message:@"Loading songs…"];
    [MGSongStore.shared list:^(NSArray *songs, NSError *error) {
        [self setBusy:NO message:nil];
        if (error) { MGMusicError(self, error.localizedDescription); return; }
        self->_songs = [songs mutableCopy]; [self.tableView reloadData]; [self updateStatus];
        if (self.driveItem && self.navigationController.topViewController == self) {
            NSDictionary *item = self.driveItem; self.driveItem = nil;
            for (NSDictionary *song in songs) if ([song[@"driveID"] isEqual:item[@"id"]]) { [self open:song]; return; }
            [self importDrive:item];
        }
    }];
}
- (void)dealloc { [_task cancel]; [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)playbackUpdated:(NSNotification *)note {
    (void)note;
    if (!self.tableView.hasActiveDrag && !self.tableView.hasActiveDrop) [self.tableView reloadData];
}
- (void)updateStatus {
    _status.text = _songs.count ? nil : @"Tap + to import or tap Record to capture songs for offline play.";
    _headerCount.text = _songs.count
        ? [NSString stringWithFormat:@"%lu offline %@ · hold & drag to reorder",
            (unsigned long)_songs.count, _songs.count == 1 ? @"song" : @"songs"]
        : @"No offline songs yet";
}
- (void)setBusy:(BOOL)busy message:(NSString *)message {
    _busy = busy; _add.enabled = !busy; self.tableView.allowsSelection = !busy;
    self.navigationItem.prompt = busy ? message : nil;
    if (busy) _status.text = nil; else [self updateStatus];
}
- (void)toggleReorder {
    BOOL next = !self.tableView.editing;
    [self.tableView setEditing:next animated:YES];
    _reorderItem.title = next ? @"Done" : @"Reorder";
}
- (void)persistOrder {
    NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithCapacity:_songs.count];
    for (NSDictionary *song in _songs) if (song[@"id"]) [ids addObject:song[@"id"]];
    [MGSongStore.shared saveOrder:ids completion:nil];
}
- (void)playAllTapped {
    if (!_songs.count || _busy) return;
    NSError *error = nil;
    if (![MGSongPlayer.shared playSongs:_songs startingAt:0 shuffled:NO seekTo:0 error:&error])
        MGMusicError(self, error.localizedDescription ?: @"Could not open saved audio.");
}
- (void)shuffleTapped {
    if (!_songs.count || _busy) return;
    NSError *error = nil;
    if (![MGSongPlayer.shared playSongs:_songs startingAt:0 shuffled:YES seekTo:0 error:&error])
        MGMusicError(self, error.localizedDescription ?: @"Could not open saved audio.");
}
- (void)open:(NSDictionary *)song {
    _needsReload = YES;
    MGSongEditor *editor = [MGSongEditor new];
    editor.song = song;
    editor.spotifyTrack = song[@"captureKey"];
    [self.navigationController pushViewController:editor animated:YES];
}
- (void)recordPanel {
    [self.navigationController pushViewController:[MGCapturePanel new] animated:YES];
}
- (void)captured:(NSNotification *)note {
    (void)note;
    [MGSongStore.shared list:^(NSArray *songs, NSError *error) {
        if (error) { self->_needsReload = YES; return; }
        self->_songs = [songs mutableCopy]; [self.tableView reloadData]; [self updateStatus];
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
        if (!self->_songs) self->_songs = [NSMutableArray array];
        [self->_songs addObject:song];
        [self persistOrder];
        [self.tableView reloadData]; [self updateStatus];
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
    MGSongCell *cell = [table dequeueReusableCellWithIdentifier:@"Song" forIndexPath:path];
    NSDictionary *song = _songs[(NSUInteger)path.row];
    BOOL active = [MGSongPlayer.shared.songID isEqual:song[@"id"]];
    [cell configureWithSong:song active:active playing:MGSongPlayer.shared.playing];
    __weak typeof(self) weakSelf = self;
    cell.onEffectsTap = ^{ [weakSelf open:song]; };
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    NSDictionary *song = _songs[(NSUInteger)path.row];
    if ([MGSongPlayer.shared.songID isEqual:song[@"id"]]) {
        [self open:song];
        return;
    }
    NSError *error = nil;
    if (![MGSongPlayer.shared playSongs:_songs startingAt:(NSUInteger)path.row shuffled:NO seekTo:0 error:&error]) {
        MGMusicError(self, error.localizedDescription ?: @"Could not open saved audio.");
    }
}
- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    (void)table; (void)path; return !_busy;
}
- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path {
    (void)table; (void)path; return !_busy;
}
- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)src toIndexPath:(NSIndexPath *)dst {
    (void)table;
    if (src.row == dst.row || (NSUInteger)src.row >= _songs.count || (NSUInteger)dst.row >= _songs.count) return;
    NSDictionary *item = _songs[(NSUInteger)src.row];
    [_songs removeObjectAtIndex:(NSUInteger)src.row];
    [_songs insertObject:item atIndex:(NSUInteger)dst.row];
    [self persistOrder];
}
- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)session;
    if (_busy || (NSUInteger)indexPath.row >= _songs.count) return @[];
    NSString *songID = _songs[(NSUInteger)indexPath.row][@"id"] ?: @"";
    NSItemProvider *provider = [[NSItemProvider alloc] initWithObject:songID];
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:provider];
    item.localObject = _songs[(NSUInteger)indexPath.row];
    return @[item];
}
- (UITableViewDropProposal *)tableView:(UITableView *)tableView dropSessionDidUpdate:(id<UIDropSession>)session withDestinationIndexPath:(NSIndexPath *)destinationIndexPath {
    (void)tableView; (void)destinationIndexPath;
    if (!session.localDragSession) return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
    return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove intent:UITableViewDropIntentInsertAtDestinationIndexPath];
}
- (void)tableView:(UITableView *)tableView performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
    (void)tableView; (void)coordinator;
    // Local single-row moves are handled automatically via moveRowAtIndexPath:toIndexPath:.
}
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete || _busy) return;
    NSDictionary *song = _songs[(NSUInteger)path.row];
    [self setBusy:YES message:@"Removing song…"];
    [MGSongStore.shared remove:song completion:^(NSError *error) {
        [self setBusy:NO message:nil];
        if (error) { MGMusicError(self, error.localizedDescription); return; }
        if (song[@"captureKey"]) [MGOfflineCapture.shared forgetSong:song];
        if ([MGSongPlayer.shared.songID isEqual:song[@"id"]]) [MGSongPlayer.shared stop];
        [self->_songs removeObject:song];
        [self persistOrder];
        [table reloadData]; [self updateStatus];
    }];
}
@end
