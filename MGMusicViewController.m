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

@interface MGSongEditor : UIViewController
@property(nonatomic, copy) NSDictionary *song;
@property(nonatomic, copy) NSString *spotifyTrack;
@end
@implementation MGSongEditor {
    UIStackView *_stack;
    UILabel *_titleLabel, *_credits, *_rateValue, *_bassValue, *_eqBadge, *_streamStatus;
    UISlider *_rate, *_bass;
    MGEQGraphView *_graph;
    NSArray<UIButton *> *_quickButtons;
    NSArray<UIButton *> *_eqButtons;
    UIScrollView *_eqScroll;
    UIButton *_play;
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

    // 6. Local Play Button (for local copies)
    _play = [UIButton buttonWithType:UIButtonTypeCustom];
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *playCfg = [UIButtonConfiguration filledButtonConfiguration];
        playCfg.baseBackgroundColor = MGAccentColor();
        playCfg.baseForegroundColor = UIColor.whiteColor;
        playCfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        playCfg.imagePadding = 8;
        playCfg.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *inAttrs) {
            NSMutableDictionary *out = [inAttrs mutableCopy];
            out[NSFontAttributeName] = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
            return out;
        };
        _play.configuration = playCfg;
    } else {
        _play.backgroundColor = MGAccentColor();
        [_play setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        _play.tintColor = UIColor.whiteColor;
        _play.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        _play.layer.cornerRadius = 25;
        _play.layer.cornerCurve = kCACornerCurveContinuous;
    }
    [_play.heightAnchor constraintEqualToConstant:50].active = YES;
    [_play addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    if (isLocal) [_stack addArrangedSubview:_play];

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
    [self displaySong];
    [self refreshStreamStatus];
}
- (void)dealloc {
    [_statusTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    MGStreamEndPreview();
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
    [self refreshStreamStatus];
    __weak typeof(self) weakSelf = self;
    _statusTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(__unused NSTimer *t) {
        [weakSelf refreshStreamStatus];
    }];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_statusTimer invalidate];
    _statusTimer = nil;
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
- (void)playbackChanged:(NSNotification *)notification {
    (void)notification;
    BOOL playing = [MGSongPlayer.shared.songID isEqual:self.song[@"id"]] && MGSongPlayer.shared.playing;
    NSString *title = playing ? @"Pause" : @"Play Local Copy";
    UIImage *icon = [UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill"];
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *cfg = _play.configuration;
        cfg.title = title;
        cfg.image = icon;
        _play.configuration = cfg;
    } else {
        [_play setTitle:title forState:UIControlStateNormal];
        [_play setImage:icon forState:UIControlStateNormal];
    }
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
