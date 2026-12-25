#import "RNCarPlay.h"
#import "RNCarPlayViewController.h"
#import <React/RCTConvert.h>
#import <React/RCTRootView.h>
#import <React/RCTImageSource.h>
// `RCTModuleRegistry` (and its `moduleForName:`) is declared in RCTBridgeModule.h,
// which RNCarPlay.h already imports — there is no separate RCTModuleRegistry.h.
#import <React/RCTLog.h>

@interface RNCarPlay ()
- (void)cancelRequestsForTemplate:(NSString *)templateId;
- (void)removeSearchTemplate:(NSString *)templateId;
@end

@implementation RNCarPlay
{
    bool hasListeners;
    NSCache<NSString *, UIImage *> *_imageCache;
    BOOL _templatePushInFlight;
    NSUInteger _navigationGeneration;
    NSUInteger _requestSequence;
    NSMutableDictionary<NSString *, NSDictionary *> *_searchRequests;
    NSMutableDictionary<NSString *, NSDictionary *> *_selectionRequests;
    NSMutableSet<NSString *> *_searchTemplateIds;
}

@synthesize interfaceController;
@synthesize window;
@synthesize searchResultBlock;
@synthesize selectedResultBlock;
@synthesize isNowPlayingActive;
// New Architecture (bridgeless): `self.bridge` is nil, so RN modules such as
// the image loader must be resolved through the injected module registry.
@synthesize moduleRegistry = _moduleRegistry;

// Returns the RN image loader in both the old (bridge) and the New
// Architecture (bridgeless) — where `self.bridge` is nil.
- (RCTImageLoader *)rncpImageLoader {
    if (self.bridge) {
        return [self.bridge moduleForClass:[RCTImageLoader class]];
    }
    return [_moduleRegistry moduleForName:"RCTImageLoader"];
}

-(void)startObserving {
    hasListeners = YES;
}

-(void)stopObserving {
    hasListeners = NO;
}

+ (NSDictionary *) getConnectedWindowInformation: (CPWindow *) window {
    return @{
        @"width": @(window.bounds.size.width),
        @"height": @(window.bounds.size.height),
        @"scale": @(window.screen.scale)
    };
}

+ (void) connectWithInterfaceController:(CPInterfaceController*)interfaceController window:(CPWindow*)window {
    RNCPStore * store = [RNCPStore sharedManager];
    store.interfaceController = interfaceController;
    store.window = window;
    [store setConnected:true];
    RNCarPlay *cp = [RNCarPlay allocWithZone:nil];
    // Gate on listeners (works with and without a bridge). If JS has not
    // registered its listeners yet, it will pull the current state on mount via
    // `checkForConnection`, so the connect event is never lost.
    if (cp->hasListeners) {
        [cp sendEventWithName:@"didConnect" body:[self getConnectedWindowInformation:window]];
    }
}

+ (void) disconnect {
    RNCarPlay *cp = [RNCarPlay allocWithZone:nil];
    RNCPStore *store = [RNCPStore sharedManager];
    [store setConnected:false];
    [cp cancelRequestsForTemplate:nil];
    for (NSString *templateId in [cp->_searchTemplateIds copy]) {
        [cp removeSearchTemplate:templateId];
    }
    cp->_navigationGeneration++;
    cp->_templatePushInFlight = NO;
    store.window.rootViewController = nil;

    if (cp->hasListeners) {
        [cp sendEventWithName:@"didDisconnect" body:@{}];
    }
}

RCT_EXPORT_MODULE();

+ (id)allocWithZone:(NSZone *)zone {
    static RNCarPlay *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [super allocWithZone:zone];
        sharedInstance->_searchRequests = [NSMutableDictionary new];
        sharedInstance->_selectionRequests = [NSMutableDictionary new];
        sharedInstance->_searchTemplateIds = [NSMutableSet new];
        sharedInstance->_imageCache = [[NSCache alloc] init];
        sharedInstance->_imageCache.countLimit = 100; // Cache up to 100 images
    });
    return sharedInstance;
}

- (NSArray<NSString *> *)supportedEvents
{
    return @[
        @"didConnect",
        @"didDisconnect",
        @"didPressMenuItem",
        // interface
        @"barButtonPressed",
        @"backButtonPressed",
        @"didAppear",
        @"didDisappear",
        @"willAppear",
        @"willDisappear",
        @"buttonPressed",
        // grid
        @"gridButtonPressed",
        // information
        @"actionButtonPressed",
        // list
        @"didSelectListItem",
        @"didSelectListItemRowImage",
        @"scrollToBottom",
        // search
        @"templateRemoved",
        @"updatedSearchText",
        @"searchButtonPressed",
        @"selectedResult",
        // tabbar
        @"didSelectTemplate",
        // nowplaying
        @"upNextButtonPressed",
        @"albumArtistButtonPressed",
        // poi
        @"didSelectPointOfInterest",
        // map
        @"mapButtonPressed",
        @"didUpdatePanGestureWithTranslation",
        @"didEndPanGestureWithVelocity",
        @"panBeganWithDirection",
        @"panEndedWithDirection",
        @"panWithDirection",
        @"didBeginPanGesture",
        @"didDismissPanningInterface",
        @"willDismissPanningInterface",
        @"didShowPanningInterface",
        @"didDismissNavigationAlert",
        @"willDismissNavigationAlert",
        @"didShowNavigationAlert",
        @"willShowNavigationAlert",
        @"didCancelNavigation",
        @"alertActionPressed",
        @"selectedPreviewForTrip",
        @"startedTrip",
    ];
}

- (dispatch_queue_t)methodQueue
{
    return dispatch_get_main_queue();
}


-(UIImage *)imageWithTint:(UIImage *)image andTintColor:(UIColor *)tintColor {
    UIImage *imageNew = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImageView *imageView = [[UIImageView alloc] initWithImage:imageNew];
    imageView.tintColor = tintColor;
    UIGraphicsBeginImageContextWithOptions(imageView.bounds.size, NO, 0.0);
    [imageView.layer renderInContext:UIGraphicsGetCurrentContext()];
    UIImage *tintedImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return tintedImage;
}

-(UIImage*)dynamicImageWithNormalImage:(UIImage*)normalImage darkImage:(UIImage*)darkImage {
  RNCPStore *store = [RNCPStore sharedManager];
    if (normalImage == nil || darkImage == nil) {
        return normalImage ? : darkImage;
    }
    if (@available(iOS 14.0, *)) {
      UIImageAsset* imageAsset = darkImage.imageAsset;

        // darkImage
        UITraitCollection* darkImageTraitCollection = [UITraitCollection traitCollectionWithTraitsFromCollections:
        @[[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark],
          [UITraitCollection traitCollectionWithDisplayScale:normalImage.scale]]];
        [imageAsset registerImage:normalImage withTraitCollection:darkImageTraitCollection];

        return [imageAsset imageWithTraitCollection: store.interfaceController.carTraitCollection];
    }
    else {
        return normalImage;
   }
}

- (UIImage *)imageWithSize:(UIImage *)image convertToSize:(CGSize)size {
    UIGraphicsImageRendererFormat *renderFormat = [UIGraphicsImageRendererFormat defaultFormat];
    renderFormat.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:renderFormat];
    
    UIImage *resizedImage = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull rendererContext) {
        [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
    return resizedImage;
}

// CarPlay only ever shrinks a now playing image, down to
// CPNowPlayingButtonMaximumImageSize; it never enlarges one, and otherwise uses the
// point size and scale the image arrives with. These buttons used to pass bundle PNGs
// through untouched, and in a car they came out a fraction of the size of Apple
// Music's controls. Every custom button image is drawn here at exactly that box,
// aspect-fit, at the car screen's scale, so its size no longer depends on how the asset
// was exported. An SF Symbol name, when given, replaces the bundled image.
- (UIImage *)nowPlayingButtonImage:(UIImage *)image systemImageName:(NSString *)systemImageName {
    CGSize box = CPNowPlayingButtonMaximumImageSize;
    if (systemImageName.length > 0) {
        UIImageSymbolConfiguration *symbolConfig = [UIImageSymbolConfiguration configurationWithPointSize:box.height weight:UIImageSymbolWeightMedium];
        UIImage *symbol = [UIImage systemImageNamed:systemImageName withConfiguration:symbolConfig];
        if (symbol) {
            // The dark variant CarPlay expects: it recolors the image for the car's theme.
            image = [symbol imageWithTintColor:UIColor.blackColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
    }
    if (!image || image.size.width <= 0 || image.size.height <= 0 || box.width <= 0 || box.height <= 0) {
        return image;
    }

    CGFloat ratio = MIN(box.width / image.size.width, box.height / image.size.height);
    CGSize fitted = CGSizeMake(image.size.width * ratio, image.size.height * ratio);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    RNCPStore *store = [RNCPStore sharedManager];
    CGFloat carScale = store.interfaceController.carTraitCollection.displayScale;
    if (carScale > 0) {
        format.scale = carScale;
    }
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:box format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull rendererContext) {
        [image drawInRect:CGRectMake((box.width - fitted.width) / 2, (box.height - fitted.height) / 2, fitted.width, fitted.height)];
    }];
}

// Helper method to load image asynchronously using React Native's image loader
- (void)loadImageAsync:(id)imageSource completion:(void (^)(UIImage *image))completion {
    if (imageSource == nil || [imageSource isKindOfClass:[NSNull class]]) {
        if (completion) completion(nil);
        return;
    }

    // Check if it's a dictionary with a 'uri' key (React Native image source)
    if ([imageSource isKindOfClass:[NSDictionary class]]) {
        NSDictionary *imageDict = (NSDictionary *)imageSource;
        NSString *uri = imageDict[@"uri"];

        if (uri) {
            // Check cache first
            UIImage *cachedImage = [_imageCache objectForKey:uri];
            if (cachedImage) {
                if (completion) completion(cachedImage);
                return;
            }

            // Use React Native's image loader for proper async loading with caching
            RCTImageLoader *imageLoader = [self rncpImageLoader];
            RCTImageSource *source = [[RCTImageSource alloc] initWithURLRequest:[RCTConvert NSURLRequest:imageSource] size:CGSizeZero scale:1];

            [imageLoader loadImageWithURLRequest:source.request callback:^(NSError *error, UIImage *image) {
        // Image decoding finishes off-main; CarPlay and the result arrays are main-thread owned.
        dispatch_async(dispatch_get_main_queue(), ^{
                if (image) {
                    [self->_imageCache setObject:image forKey:uri];
                }
                if (completion) completion(image);

        });
    }];
            return;
        }
    }

    // Not a URL, use synchronous loading (local assets)
    UIImage *image = [RCTConvert RNCPUIImage:imageSource];
    if (completion) completion(image);
}

// Helper to load multiple images asynchronously
- (void)loadImagesAsync:(NSArray *)imageSources completion:(void (^)(NSArray<UIImage *> *images))completion {
    if (imageSources == nil || imageSources.count == 0) {
        if (completion) completion(@[]);
        return;
    }

    NSMutableArray<UIImage *> *results = [NSMutableArray arrayWithCapacity:imageSources.count];
    for (NSUInteger i = 0; i < imageSources.count; i++) {
        [results addObject:[NSNull null]]; // Placeholder
    }

    __block NSUInteger completedCount = 0;
    NSUInteger totalCount = imageSources.count;

    for (NSUInteger i = 0; i < imageSources.count; i++) {
        id source = imageSources[i];
        [self loadImageAsync:source completion:^(UIImage *image) {
            if (image) {
                results[i] = image;
            }
            completedCount++;
            if (completedCount == totalCount) {
                // Remove NSNull placeholders
                NSMutableArray<UIImage *> *finalResults = [NSMutableArray array];
                for (id obj in results) {
                    if ([obj isKindOfClass:[UIImage class]]) {
                        [finalResults addObject:obj];
                    }
                }
                if (completion) completion(finalResults);
            }
        }];
    }
}

// Helper to load images for NowPlayingButtons - maintains order, returns array with images or NSNull for failed loads
- (void)loadImagesForNowPlayingButtons:(NSArray *)imageSources completion:(void (^)(NSArray *images))completion {
    if (imageSources == nil || imageSources.count == 0) {
        if (completion) completion(@[]);
        return;
    }

    NSMutableArray *results = [NSMutableArray arrayWithCapacity:imageSources.count];
    for (NSUInteger i = 0; i < imageSources.count; i++) {
        [results addObject:[NSNull null]]; // Placeholder
    }

    __block NSUInteger completedCount = 0;
    NSUInteger totalCount = imageSources.count;

    for (NSUInteger i = 0; i < imageSources.count; i++) {
        id source = imageSources[i];
        if ([source isKindOfClass:[NSNull class]]) {
            completedCount++;
            if (completedCount == totalCount && completion) {
                completion([results copy]);
            }
            continue;
        }

        [self loadImageAsync:source completion:^(UIImage *image) {
            if (image) {
                results[i] = image;
            }
            // NSNull remains for failed loads
            completedCount++;
            if (completedCount == totalCount && completion) {
                completion([results copy]);
            }
        }];
    }
}

- (void)updateItemImageWithURL:(CPListItem *)item imgUrl:(NSString *)imgUrlString placeholderImage:(UIImage *)placeholderImage {
    // Check cache first
    UIImage *cachedImage = [_imageCache objectForKey:imgUrlString];
    if (cachedImage) {
        [item setImage:cachedImage];
        return;
    }

    if (placeholderImage != nil) {
        [item setImage:placeholderImage];
    }

    // Use React Native's image loader
    RCTImageLoader *imageLoader = [self rncpImageLoader];
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:imgUrlString]];

    [imageLoader loadImageWithURLRequest:request callback:^(NSError *error, UIImage *image) {
        // Image decoding finishes off-main; CarPlay and the result arrays are main-thread owned.
        dispatch_async(dispatch_get_main_queue(), ^{
        if (image) {
            [self->_imageCache setObject:image forKey:imgUrlString];
            [item setImage:image];
        } else if (error) {
            NSLog(@"Failed to load image from URL: %@ - %@", imgUrlString, error);
        }

        });
    }];
}

- (void)updateListRowItemImageWithURL:(CPListImageRowItem *)item imgUrl:(NSString *)imgUrlString index:(int)index placeholderImage:(UIImage *)placeholderImage {
    // Check cache first
    UIImage *cachedImage = [_imageCache objectForKey:imgUrlString];
    if (cachedImage) {
        NSMutableArray* newImages = [item.gridImages mutableCopy];
        @try {
            newImages[index] = cachedImage;
            [item updateImages:newImages];
        }
        @catch (NSException *exception) {
            NSLog(@"Failed to update images array of CPListImageRowItem");
        }
        return;
    }

    if (placeholderImage != nil) {
        NSMutableArray* newImages = [item.gridImages mutableCopy];
        @try {
            newImages[index] = placeholderImage;
            [item updateImages:newImages];
        }
        @catch (NSException *exception) {
            NSLog(@"Failed to update images array of CPListImageRowItem");
        }
    }

    // Use React Native's image loader
    RCTImageLoader *imageLoader = [self rncpImageLoader];
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:imgUrlString]];

    [imageLoader loadImageWithURLRequest:request callback:^(NSError *error, UIImage *image) {
        // Image decoding finishes off-main; CarPlay and the result arrays are main-thread owned.
        dispatch_async(dispatch_get_main_queue(), ^{
        if (image) {
            [self->_imageCache setObject:image forKey:imgUrlString];

            NSMutableArray* newImages = [item.gridImages mutableCopy];
            @try {
                newImages[index] = image;
                [item updateImages:newImages];
            }
            @catch (NSException *exception) {
                NSLog(@"Failed to update images array of CPListImageRowItem");
            }
        } else if (error) {
            NSLog(@"Failed to load image for CPListImageRowItem from URL: %@ - %@", imgUrlString, error);
        }

        });
    }];
}

RCT_EXPORT_METHOD(checkForConnection) {
    RNCPStore *store = [RNCPStore sharedManager];
    if ([store isConnected] && hasListeners) {
        [self sendEventWithName:@"didConnect" body:[RNCarPlay getConnectedWindowInformation: store.window]];
    }
}

RCT_EXPORT_METHOD(createTemplate:(NSString *)templateId config:(NSDictionary*)config callback:(id)callback) {
    // Get the shared instance of the RNCPStore class
    RNCPStore *store = [RNCPStore sharedManager];

    // Extract values from the 'config' dictionary
    NSString *type = [RCTConvert NSString:config[@"type"]];
    NSString *title = [RCTConvert NSString:config[@"title"]];
    NSArray *leadingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"leadingNavigationBarButtons"]] templateId:templateId];
    NSArray *trailingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"trailingNavigationBarButtons"]] templateId:templateId];
    
    // Create a new CPTemplate object
    CPTemplate *carPlayTemplate = [[CPTemplate alloc] init];

    if ([type isEqualToString:@"search"]) {
        CPSearchTemplate *searchTemplate = [[CPSearchTemplate alloc] init];
        [_searchTemplateIds addObject:templateId];
        searchTemplate.delegate = self;
        carPlayTemplate = searchTemplate;
    }
    else if ([type isEqualToString:@"grid"]) {
        NSArray *buttons = [self parseGridButtons:[RCTConvert NSArray:config[@"buttons"]] templateId:templateId];
        CPGridTemplate *gridTemplate = [[CPGridTemplate alloc] initWithTitle:title gridButtons:buttons];
        [gridTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
        [gridTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
        carPlayTemplate = gridTemplate;
    }
    else if ([type isEqualToString:@"list"]) {
        NSArray *sections = [self parseSections:[RCTConvert NSArray:config[@"sections"]] templateId:templateId];
        CPListTemplate *listTemplate;
        if (@available(iOS 15.0, *)) {
            if ([config objectForKey:@"assistant"]) {
                NSDictionary *assistant = [config objectForKey:@"assistant"];
                BOOL _enabled = [assistant valueForKey:@"enabled"];
                if (_enabled) {
                    CPAssistantCellConfiguration *conf = [[CPAssistantCellConfiguration alloc] initWithPosition:[RCTConvert CPAssistantCellPosition:[assistant valueForKey:@"position"]] visibility:[RCTConvert CPAssistantCellVisibility:[assistant valueForKey:@"visibility"]] assistantAction:[RCTConvert CPAssistantCellActionType:[assistant valueForKey:@"action"]]];
                    listTemplate = [[CPListTemplate alloc] initWithTitle:title sections:sections assistantCellConfiguration:conf];
                }
            }
        }
        if (listTemplate == nil) {
            // Fallback on earlier versions
            listTemplate = [[CPListTemplate alloc] initWithTitle:title sections:sections];
        }
        [listTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
        [listTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
        if (![RCTConvert BOOL:config[@"backButtonHidden"]]) {
            if (@available(iOS 14.0, *)) {
                CPBarButton *backButton = [[CPBarButton alloc] initWithTitle:@" Back" handler:^(CPBarButton * _Nonnull barButton) {
                    if (hasListeners) {
                        [self sendEventWithName:@"backButtonPressed" body:@{@"templateId":templateId}];
                    }
                    [self popTemplate:false];
                }];
                [listTemplate setBackButton:backButton];
            }
        }
        if (config[@"emptyViewTitleVariants"]) {
            if (@available(iOS 14.0, *)) {
                listTemplate.emptyViewTitleVariants = [RCTConvert NSArray:config[@"emptyViewTitleVariants"]];
            }
        }
        if (config[@"emptyViewSubtitleVariants"]) {
            if (@available(iOS 14.0, *)) {
                listTemplate.emptyViewSubtitleVariants = [RCTConvert NSArray:config[@"emptyViewSubtitleVariants"]];
            }
        }
        listTemplate.delegate = self;
        carPlayTemplate = listTemplate;
    }
    else if ([type isEqualToString:@"map"]) {
        CPMapTemplate *mapTemplate = [[CPMapTemplate alloc] init];

        [self applyConfigForMapTemplate:mapTemplate templateId:templateId config:config];
        [mapTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
        [mapTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
        [mapTemplate setUserInfo:@{ @"templateId": templateId }];
        mapTemplate.mapDelegate = self;

        carPlayTemplate = mapTemplate;
    } else if ([type isEqualToString:@"voicecontrol"]) {
        CPVoiceControlTemplate *voiceTemplate = [[CPVoiceControlTemplate alloc] initWithVoiceControlStates: [self parseVoiceControlStates:config[@"voiceControlStates"]]];
        carPlayTemplate = voiceTemplate;
    } else if ([type isEqualToString:@"nowplaying"]) {
        CPNowPlayingTemplate *nowPlayingTemplate = [CPNowPlayingTemplate sharedTemplate];
        [nowPlayingTemplate setAlbumArtistButtonEnabled:[RCTConvert BOOL:config[@"albumArtistButtonEnabled"]]];
        [nowPlayingTemplate setUpNextTitle:[RCTConvert NSString:config[@"upNextButtonTitle"]]];
        [nowPlayingTemplate setUpNextButtonEnabled:[RCTConvert BOOL:config[@"upNextButtonEnabled"]]];

        NSArray<NSDictionary*> *_buttons = [RCTConvert NSDictionaryArray:config[@"buttons"]];

        // Collect all image sources for image-type buttons
        NSMutableArray *imageSources = [NSMutableArray new];
        for (NSUInteger i = 0; i < _buttons.count; i++) {
            NSDictionary *_button = _buttons[i];
            NSString *buttonType = [RCTConvert NSString:_button[@"type"]];
            if ([buttonType isEqualToString:@"image"]) {
                id imageSource = [_button objectForKey:@"image"];
                [imageSources addObject:imageSource ?: [NSNull null]];
            }
        }

        // Pre-load all images, then create buttons
        [self loadImagesForNowPlayingButtons:imageSources completion:^(NSArray *loadedImages) {
            NSMutableArray<CPNowPlayingButton *> *buttons = [NSMutableArray new];

            NSDictionary *buttonTypeMapping = @{
                @"shuffle": CPNowPlayingShuffleButton.class,
                @"add-to-library": CPNowPlayingAddToLibraryButton.class,
                @"more": CPNowPlayingMoreButton.class,
                @"playback": CPNowPlayingPlaybackRateButton.class,
                @"repeat": CPNowPlayingRepeatButton.class,
                @"image": CPNowPlayingImageButton.class
            };

            NSUInteger imageIndex = 0;
            for (NSUInteger i = 0; i < _buttons.count; i++) {
                NSDictionary *_button = _buttons[i];
                NSString *buttonType = [RCTConvert NSString:_button[@"type"]];
                NSDictionary *body = @{@"templateId":templateId, @"id": _button[@"id"] ?: @"" };
                Class buttonClass = buttonTypeMapping[buttonType];

                if (buttonClass) {
                    CPNowPlayingButton *button;

                    if ([buttonType isEqualToString:@"image"]) {
                        id imageObj = (imageIndex < loadedImages.count) ? loadedImages[imageIndex] : nil;
                        UIImage *image = [self nowPlayingButtonImage:([imageObj isKindOfClass:[UIImage class]]) ? (UIImage *)imageObj : nil
                                     systemImageName:[RCTConvert NSString:_button[@"systemImageName"]]];
                        imageIndex++;

                        if (image) {
                            button = [[CPNowPlayingImageButton alloc] initWithImage:image handler:^(__kindof CPNowPlayingImageButton * _Nonnull) {
                                if (self->hasListeners) {
                                    [self sendEventWithName:@"buttonPressed" body:body];
                                }
                            }];
                        } else {
                            // Fallback: create a minimal placeholder if image failed to load
                            UIImage *placeholder = [UIImage systemImageNamed:@"circle"];
                            button = [[CPNowPlayingImageButton alloc] initWithImage:placeholder handler:^(__kindof CPNowPlayingImageButton * _Nonnull) {
                                if (self->hasListeners) {
                                    [self sendEventWithName:@"buttonPressed" body:body];
                                }
                            }];
                        }
                    } else {
                        button = [[buttonClass alloc] initWithHandler:^(__kindof CPNowPlayingButton * _Nonnull) {
                            if (self->hasListeners) {
                                [self sendEventWithName:@"buttonPressed" body:body];
                            }
                        }];
                    }

                    if ([buttonType isEqualToString:@"image"]) {
                        // Only image buttons draw a custom selected state; the system shuffle and
                        // repeat buttons take theirs from MPRemoteCommandCenter instead.
                        button.selected = [RCTConvert BOOL:_button[@"selected"]];
                    }
                    [buttons addObject:button];
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                [nowPlayingTemplate updateNowPlayingButtons:buttons];
            });
        }];

        carPlayTemplate = nowPlayingTemplate;
    } else if ([type isEqualToString:@"tabbar"]) {
        NSArray<CPTemplate*> *templates = [self parseTemplatesFrom:config];

        // Set tabTitle BEFORE creating TabBarTemplate
        NSArray<NSDictionary*> *tpls = [RCTConvert NSDictionaryArray:config[@"templates"]];
        for (NSUInteger i = 0; i < templates.count && i < tpls.count; i++) {
            NSDictionary *tplConfig = tpls[i];
            CPTemplate *tpl = templates[i];
            if (tplConfig[@"tabTitle"]) {
                tpl.tabTitle = [RCTConvert NSString:tplConfig[@"tabTitle"]];
            }
        }

        CPTabBarTemplate *tabBarTemplate = [[CPTabBarTemplate alloc] initWithTemplates:templates];
        tabBarTemplate.delegate = self;

        carPlayTemplate = tabBarTemplate;
    } else if ([type isEqualToString:@"contact"]) {
        NSString *nm = [RCTConvert NSString:config[@"name"]];
        id imageSource = config[@"image"];
        UIImage *img = [self isImageSourceURL:imageSource] ? nil : [RCTConvert RNCPUIImage:imageSource];
        CPContact *contact = [[CPContact alloc] initWithName:nm image:img ?: [UIImage new]];
        [contact setSubtitle:config[@"subtitle"]];
        [contact setActions:[self parseButtons:config[@"actions"] templateId:templateId]];
        CPContactTemplate *contactTemplate = [[CPContactTemplate alloc] initWithContact:contact];
        carPlayTemplate = contactTemplate;
    } else if ([type isEqualToString:@"actionsheet"]) {
        NSString *title = [RCTConvert NSString:config[@"title"]];
        NSString *message = [RCTConvert NSString:config[@"message"]];
        NSMutableArray<CPAlertAction *> *actions = [NSMutableArray new];
        NSArray<NSDictionary*> *_actions = [RCTConvert NSDictionaryArray:config[@"actions"]];
        for (NSDictionary *_action in _actions) {
            CPAlertAction *action = [[CPAlertAction alloc] initWithTitle:[RCTConvert NSString:_action[@"title"]] style:[RCTConvert CPAlertActionStyle:_action[@"style"]] handler:^(CPAlertAction *a) {
                if (self->hasListeners) {
                    [self sendEventWithName:@"actionButtonPressed" body:@{@"templateId":templateId, @"id": _action[@"id"] }];
                }
            }];
            [actions addObject:action];
        }
        CPActionSheetTemplate *actionSheetTemplate = [[CPActionSheetTemplate alloc] initWithTitle:title message:message actions:actions];
        carPlayTemplate = actionSheetTemplate;
    } else if ([type isEqualToString:@"alert"]) {
        NSMutableArray<CPAlertAction *> *actions = [NSMutableArray new];
        NSArray<NSDictionary*> *_actions = [RCTConvert NSDictionaryArray:config[@"actions"]];
        for (NSDictionary *_action in _actions) {
            CPAlertAction *action = [[CPAlertAction alloc] initWithTitle:[RCTConvert NSString:_action[@"title"]] style:[RCTConvert CPAlertActionStyle:_action[@"style"]] handler:^(CPAlertAction *a) {
                if (self->hasListeners) {
                    [self sendEventWithName:@"actionButtonPressed" body:@{@"templateId":templateId, @"id": _action[@"id"] }];
                }
            }];
            [actions addObject:action];
        }
        NSArray<NSString*>* titleVariants = [RCTConvert NSArray:config[@"titleVariants"]];
        CPAlertTemplate *alertTemplate = [[CPAlertTemplate alloc] initWithTitleVariants:titleVariants actions:actions];
        carPlayTemplate = alertTemplate;
    } else if ([type isEqualToString:@"poi"]) {
        NSString *title = [RCTConvert NSString:config[@"title"]];
        NSMutableArray<__kindof CPPointOfInterest *> * items = [NSMutableArray new];
        NSUInteger selectedIndex = 0;

        NSArray<NSDictionary*> *_items = [RCTConvert NSDictionaryArray:config[@"items"]];
        for (NSDictionary *_item in _items) {
            CPPointOfInterest *poi = [RCTConvert CPPointOfInterest:_item];
            [poi setUserInfo:_item];
            [items addObject:poi];
        }

        CPPointOfInterestTemplate *poiTemplate = [[CPPointOfInterestTemplate alloc] initWithTitle:title pointsOfInterest:items selectedIndex:selectedIndex];
        poiTemplate.pointOfInterestDelegate = self;
        carPlayTemplate = poiTemplate;
    } else if ([type isEqualToString:@"information"]) {
        NSString *title = [RCTConvert NSString:config[@"title"]];
        CPInformationTemplateLayout layout = [RCTConvert BOOL:config[@"leading"]] ? CPInformationTemplateLayoutLeading : CPInformationTemplateLayoutTwoColumn;
        NSMutableArray<__kindof CPInformationItem *> * items = [NSMutableArray new];
        NSMutableArray<__kindof CPTextButton *> * actions = [NSMutableArray new];

        NSArray<NSDictionary*> *_items = [RCTConvert NSDictionaryArray:config[@"items"]];
        for (NSDictionary *_item in _items) {
            [items addObject:[[CPInformationItem alloc] initWithTitle:_item[@"title"] detail:_item[@"detail"]]];
        }

        NSArray<NSDictionary*> *_actions = [RCTConvert NSDictionaryArray:config[@"actions"]];
        for (NSDictionary *_action in _actions) {
            CPTextButton *action = [[CPTextButton alloc] initWithTitle:_action[@"title"] textStyle:CPTextButtonStyleNormal handler:^(__kindof CPTextButton * _Nonnull contactButton) {
                if (self->hasListeners) {
                    [self sendEventWithName:@"actionButtonPressed" body:@{@"templateId":templateId, @"id": _action[@"id"] }];
                }
            }];
            [actions addObject:action];
        }

        CPInformationTemplate *informationTemplate = [[CPInformationTemplate alloc] initWithTitle:title layout:layout items:items actions:actions];
        carPlayTemplate = informationTemplate;
    }

    if (config[@"tabSystemItem"]) {
        carPlayTemplate.tabSystemItem = [RCTConvert NSInteger:config[@"tabSystemItem"]];
    }
    if (config[@"tabSystemImageName"]) {
        carPlayTemplate.tabImage = [UIImage systemImageNamed:[RCTConvert NSString:config[@"tabSystemImageName"]]];
    }
    if (config[@"tabImage"]) {
        id tabImageSource = config[@"tabImage"];
        if ([self isImageSourceURL:tabImageSource]) {
            // Tab images with URLs need to be loaded async, but tabImage setter doesn't update later
            // For now, skip URL-based tab images
        } else {
            carPlayTemplate.tabImage = [RCTConvert RNCPUIImage:tabImageSource];
        }
    }
    if (config[@"tabTitle"]) {
        carPlayTemplate.tabTitle = [RCTConvert NSString:config[@"tabTitle"]];
    }

    // Set userInfo with templateId and optional scrollBottomThreshold for list templates
    NSMutableDictionary *userInfo = [@{ @"templateId": templateId } mutableCopy];
    if ([type isEqualToString:@"list"] && config[@"scrollBottomThreshold"]) {
        userInfo[@"scrollBottomThreshold"] = [RCTConvert NSNumber:config[@"scrollBottomThreshold"]];
    } else if ([type isEqualToString:@"list"]) {
        userInfo[@"scrollBottomThreshold"] = @(5); // default threshold
    }
    [carPlayTemplate setUserInfo:userInfo];
    [store setTemplate:templateId template:carPlayTemplate];
}

RCT_EXPORT_METHOD(createTrip:(NSString*)tripId config:(NSDictionary*)config) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTrip *trip = [self parseTrip:config];
    NSMutableDictionary *userInfo = trip.userInfo;
    if (!userInfo) {
        userInfo = [[NSMutableDictionary alloc] init];
        trip.userInfo = userInfo;
    }

    [userInfo setValue:tripId forKey:@"id"];
    [store setTrip:tripId trip:trip];
}

RCT_EXPORT_METHOD(updateTravelEstimatesForTrip:(NSString*)templateId tripId:(NSString*)tripId travelEstimates:(NSDictionary*)travelEstimates timeRemainingColor:(NSUInteger*)timeRemainingColor) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        CPTrip *trip = [[RNCPStore sharedManager] findTripById:tripId];
        if (trip) {
            CPTravelEstimates *estimates = [self parseTravelEstimates:travelEstimates];
            [mapTemplate updateTravelEstimates:estimates forTrip:trip withTimeRemainingColor:(CPTimeRemainingColor) timeRemainingColor];
        }
    }
}

RCT_REMAP_METHOD(startNavigationSession,
                 templateId:(NSString *)templateId
                 tripId:(NSString *)tripId
                 startNavigationSessionWithResolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        CPTrip *trip = [[RNCPStore sharedManager] findTripById:tripId];
        if (trip) {
            CPNavigationSession *navigationSession = [mapTemplate startNavigationSessionForTrip:trip];
            [store setNavigationSession:tripId navigationSession:navigationSession];
            resolve(@{ @"tripId": tripId, @"navigationSessionId": tripId });
        }
    } else {
        reject(@"template_not_found", @"Template not found in store", nil);
    }
}

RCT_EXPORT_METHOD(updateManeuversNavigationSession:(NSString*)navigationSessionId maneuvers:(NSArray*)maneuvers) {
    CPNavigationSession* navigationSession = [[RNCPStore sharedManager] findNavigationSessionById:navigationSessionId];
    if (navigationSession) {
        NSMutableArray<CPManeuver*>* upcomingManeuvers = [NSMutableArray array];
        for (NSDictionary *maneuver in maneuvers) {
            [upcomingManeuvers addObject:[self parseManeuver:maneuver]];
        }
        [navigationSession setUpcomingManeuvers:upcomingManeuvers];
    }
}

RCT_EXPORT_METHOD(updateTravelEstimatesNavigationSession:(NSString*)navigationSessionId maneuverIndex:(NSUInteger)maneuverIndex travelEstimates:(NSDictionary*)travelEstimates) {
    CPNavigationSession* navigationSession = [[RNCPStore sharedManager] findNavigationSessionById:navigationSessionId];
    if (navigationSession) {
        CPManeuver *maneuver = [[navigationSession upcomingManeuvers] objectAtIndex:maneuverIndex];
        if (maneuver) {
            [navigationSession updateTravelEstimates:[self parseTravelEstimates:travelEstimates] forManeuver:maneuver];
        }
    }
}

RCT_EXPORT_METHOD(pauseNavigationSession:(NSString*)navigationSessionId reason:(NSUInteger*)reason description:(NSString*)description) {
    CPNavigationSession* navigationSession = [[RNCPStore sharedManager] findNavigationSessionById:navigationSessionId];
    if (navigationSession) {
        [navigationSession pauseTripForReason:(CPTripPauseReason) reason description:description];
    } else {
        NSLog(@"Could not find session");
    }
}

RCT_EXPORT_METHOD(cancelNavigationSession:(NSString*)navigationSessionId) {
    CPNavigationSession* navigationSession = [[RNCPStore sharedManager] findNavigationSessionById:navigationSessionId];
    if (navigationSession) {
        [navigationSession cancelTrip];
    } else {
        NSLog(@"Could not cancel. No session found.");
    }
}

RCT_EXPORT_METHOD(finishNavigationSession:(NSString*)navigationSessionId) {
    CPNavigationSession* navigationSession = [[RNCPStore sharedManager] findNavigationSessionById:navigationSessionId];
    if (navigationSession) {
        [navigationSession finishTrip];
    }
}

RCT_EXPORT_METHOD(setRootTemplate:(NSString *)templateId animated:(BOOL)animated) {
    _navigationGeneration++;
    _templatePushInFlight = NO;
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];

    store.interfaceController.delegate = self;

    if (template) {
        [store.interfaceController setRootTemplate:template animated:animated completion:^(BOOL done, NSError * _Nullable err) {
            if (err) {
                NSLog(@"Set root template error: %@", err);
            }
        }];
    } else {
        NSLog(@"Failed to find template %@", templateId);
    }
}

// How many levels, counted from the root, may stay open under `pushed`.
//
// CarPlay terminates an audio app as soon as a sixth level is shown, and it also
// counts a level it opens by itself: the Now Playing button in the navigation bar
// pushes the shared Now Playing template without asking us. Until that template is
// on the stack the fifth level therefore belongs to it, and ours stop at four.
- (NSUInteger)levelsToKeep:(NSArray<CPTemplate *> *)templates underTemplate:(CPTemplate *)pushed {
    Class nowPlaying = [CPNowPlayingTemplate class];
    for (NSUInteger keep = templates.count; keep > 1; keep--) {
        BOOL showsNowPlaying = [pushed isKindOfClass:nowPlaying];
        for (NSUInteger i = 0; i < keep && !showsNowPlaying; i++) {
            showsNowPlaying = [templates[i] isKindOfClass:nowPlaying];
        }
        if (keep < (showsNowPlaying ? 5 : 4)) return keep;
    }
    return MIN(templates.count, (NSUInteger)1);
}

RCT_EXPORT_METHOD(pushTemplate:(NSString *)templateId animated:(BOOL)animated) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPInterfaceController *controller = store.interfaceController;
    CPTemplate *template = [store findTemplateById:templateId];
    if (!template || !controller || ![store isConnected]) return;
    NSArray<CPTemplate *> *templates = controller.templates;
    if (_templatePushInFlight || [templates containsObject:template]) return;

    // A completion handler alone does not prevent clientExceededHierarchyDepthLimit
    // from terminating the process. Make room before pushing, and serialize rapid taps.
    _templatePushInFlight = YES;
    NSUInteger generation = _navigationGeneration;
    void (^push)(void) = ^{
        if (generation != self->_navigationGeneration) return;
        if (![store isConnected] || store.interfaceController != controller) {
            self->_templatePushInFlight = NO;
            return;
        }
        NSArray<CPTemplate *> *current = controller.templates;
        if ([self levelsToKeep:current underTemplate:template] < current.count) {
            self->_templatePushInFlight = NO;
            RCTLogWarn(@"CarPlay navigation still at maximum depth after pop");
            return;
        }
        // CarPlay checks the template class against the app's entitlement before
        // pushing and raises NSInvalidArgumentException ("Unsupported object ...
        // passed to pushTemplate:animated:completion:") for a class the category
        // may not use, e.g. CPInformationTemplate in an audio app, or
        // CPSearchTemplate in an audio app before iOS 27. Raised from a void
        // TurboModule method it terminates the app, so drop the push instead.
        @try {
            [controller pushTemplate:template animated:animated completion:^(BOOL done, NSError *error) {
                if (generation == self->_navigationGeneration) self->_templatePushInFlight = NO;
                if (error) RCTLogWarn(@"CarPlay push failed: %@", error);
            }];
        } @catch (NSException *exception) {
            self->_templatePushInFlight = NO;
            RCTLogWarn(@"CarPlay rejected template %@ (%@): %@", templateId, exception.name, exception.reason);
        }
    };
    NSUInteger keep = [self levelsToKeep:templates underTemplate:template];
    if (keep < templates.count) {
        // The driver may close that level with Back in the meantime: the pop then
        // completes with an error and the push is dropped.
        [controller popToTemplate:templates[keep - 1] animated:NO completion:^(BOOL done, NSError *error) {
            if (generation != self->_navigationGeneration) return;
            if (!done || error) {
                self->_templatePushInFlight = NO;
                RCTLogWarn(@"CarPlay could not make room for template: %@", error);
                return;
            }
            push();
        }];
    } else {
        push();
    }
}

RCT_EXPORT_METHOD(popToTemplate:(NSString *)templateId animated:(BOOL)animated) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        [store.interfaceController popToTemplate:template animated:animated completion:^(BOOL done, NSError * _Nullable err) {
            if (err) {
                NSLog(@"Pop to template error: %@", err);
            }
        }];
    } else {
        NSLog(@"Failed to find template %@", templateId);
    }
}

RCT_EXPORT_METHOD(popToRootTemplate:(BOOL)animated) {
    RNCPStore *store = [RNCPStore sharedManager];
    [store.interfaceController popToRootTemplateAnimated:animated completion:^(BOOL done, NSError * _Nullable err) {
        if (err) {
            NSLog(@"Pop to root template error: %@", err);
        }
    }];
}

RCT_EXPORT_METHOD(popTemplate:(BOOL)animated) {
    RNCPStore *store = [RNCPStore sharedManager];
    [store.interfaceController popTemplateAnimated:animated completion:^(BOOL done, NSError * _Nullable err) {
        if (err) {
            NSLog(@"Pop template error: %@", err);
        }
    }];
}

RCT_EXPORT_METHOD(presentTemplate:(NSString *)templateId animated:(BOOL)animated) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        // Check if template is already presented
        if (store.interfaceController.presentedTemplate == template) {
            NSLog(@"Template %@ is already presented, skipping", templateId);
            return;
        }
        [store.interfaceController presentTemplate:template animated:animated completion:^(BOOL done, NSError * _Nullable err) {
            if (err) {
                NSLog(@"Present template error: %@", err);
            }
        }];
    } else {
        NSLog(@"Failed to find template %@", templateId);
    }
}

RCT_EXPORT_METHOD(dismissTemplate:(BOOL)animated) {
    RNCPStore *store = [RNCPStore sharedManager];
    [store.interfaceController dismissTemplateAnimated:animated];
}

RCT_EXPORT_METHOD(updateTemplate:(NSString *)templateId config:(NSDictionary*)config) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    NSString *type = [RCTConvert NSString:config[@"type"]];

    if (!template) {
        NSLog(@"Failed to find template %@", templateId);
        return;
    }

    // Route to specific update methods based on template type
    if ([template isKindOfClass:[CPListTemplate class]]) {
        CPListTemplate *listTemplate = (CPListTemplate *)template;
        if (config[@"leadingNavigationBarButtons"]) {
            NSArray *leadingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"leadingNavigationBarButtons"]] templateId:templateId];
            [listTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
        }
        if (config[@"trailingNavigationBarButtons"]) {
            NSArray *trailingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"trailingNavigationBarButtons"]] templateId:templateId];
            [listTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
        }
        if (config[@"emptyViewTitleVariants"]) {
            listTemplate.emptyViewTitleVariants = [RCTConvert NSArray:config[@"emptyViewTitleVariants"]];
        }
        if (config[@"emptyViewSubtitleVariants"]) {
            listTemplate.emptyViewSubtitleVariants = [RCTConvert NSArray:config[@"emptyViewSubtitleVariants"]];
        }
        if (config[@"sections"]) {
            [listTemplate updateSections:[self parseSections:[RCTConvert NSArray:config[@"sections"]] templateId:templateId]];
        }
    } else if ([template isKindOfClass:[CPGridTemplate class]]) {
        CPGridTemplate *gridTemplate = (CPGridTemplate *)template;
        if (config[@"leadingNavigationBarButtons"]) {
            NSArray *leadingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"leadingNavigationBarButtons"]] templateId:templateId];
            [gridTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
        }
        if (config[@"trailingNavigationBarButtons"]) {
            NSArray *trailingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"trailingNavigationBarButtons"]] templateId:templateId];
            [gridTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
        }
        if (config[@"buttons"]) {
            NSArray *buttons = [self parseGridButtons:[RCTConvert NSArray:config[@"buttons"]] templateId:templateId];
            [gridTemplate updateGridButtons:buttons];
        }
    } else if ([template isKindOfClass:[CPNowPlayingTemplate class]]) {
        CPNowPlayingTemplate *nowPlayingTemplate = (CPNowPlayingTemplate *)template;
        if (config[@"albumArtistButtonEnabled"]) {
            [nowPlayingTemplate setAlbumArtistButtonEnabled:[RCTConvert BOOL:config[@"albumArtistButtonEnabled"]]];
        }
        if (config[@"upNextButtonTitle"]) {
            [nowPlayingTemplate setUpNextTitle:[RCTConvert NSString:config[@"upNextButtonTitle"]]];
        }
        if (config[@"upNextButtonEnabled"]) {
            [nowPlayingTemplate setUpNextButtonEnabled:[RCTConvert BOOL:config[@"upNextButtonEnabled"]]];
        }
        if (config[@"buttons"]) {
            NSArray<NSDictionary*> *_buttons = [RCTConvert NSDictionaryArray:config[@"buttons"]];

            // Collect all image sources for image-type buttons
            NSMutableArray *imageSources = [NSMutableArray new];
            NSMutableArray *imageIndices = [NSMutableArray new]; // Track which buttons need images

            for (NSUInteger i = 0; i < _buttons.count; i++) {
                NSDictionary *_button = _buttons[i];
                NSString *buttonType = [RCTConvert NSString:_button[@"type"]];
                if ([buttonType isEqualToString:@"image"]) {
                    id imageSource = [_button objectForKey:@"image"];
                    [imageSources addObject:imageSource ?: [NSNull null]];
                    [imageIndices addObject:@(i)];
                }
            }

            // Pre-load all images, then create buttons
            [self loadImagesForNowPlayingButtons:imageSources completion:^(NSArray *loadedImages) {
                NSMutableArray<CPNowPlayingButton *> *buttons = [NSMutableArray new];

                NSDictionary *buttonTypeMapping = @{
                    @"shuffle": CPNowPlayingShuffleButton.class,
                    @"add-to-library": CPNowPlayingAddToLibraryButton.class,
                    @"more": CPNowPlayingMoreButton.class,
                    @"playback": CPNowPlayingPlaybackRateButton.class,
                    @"repeat": CPNowPlayingRepeatButton.class,
                    @"image": CPNowPlayingImageButton.class
                };

                NSUInteger imageIndex = 0;
                for (NSUInteger i = 0; i < _buttons.count; i++) {
                    NSDictionary *_button = _buttons[i];
                    NSString *buttonType = [RCTConvert NSString:_button[@"type"]];
                    NSDictionary *body = @{@"templateId":templateId, @"id": _button[@"id"] ?: @"" };
                    Class buttonClass = buttonTypeMapping[buttonType];

                    if (buttonClass) {
                        CPNowPlayingButton *button;

                        if ([buttonType isEqualToString:@"image"]) {
                            id imageObj = (imageIndex < loadedImages.count) ? loadedImages[imageIndex] : nil;
                            UIImage *image = [self nowPlayingButtonImage:([imageObj isKindOfClass:[UIImage class]]) ? (UIImage *)imageObj : nil
                                     systemImageName:[RCTConvert NSString:_button[@"systemImageName"]]];
                            imageIndex++;

                            if (image) {
                                button = [[CPNowPlayingImageButton alloc] initWithImage:image handler:^(__kindof CPNowPlayingImageButton * _Nonnull btn) {
                                    if (self->hasListeners) {
                                        [self sendEventWithName:@"buttonPressed" body:body];
                                    }
                                }];
                            } else {
                                // Fallback: create a minimal placeholder if image failed to load
                                UIImage *placeholder = [UIImage systemImageNamed:@"circle"];
                                button = [[CPNowPlayingImageButton alloc] initWithImage:placeholder handler:^(__kindof CPNowPlayingImageButton * _Nonnull btn) {
                                    if (self->hasListeners) {
                                        [self sendEventWithName:@"buttonPressed" body:body];
                                    }
                                }];
                            }
                        } else {
                            button = [[buttonClass alloc] initWithHandler:^(__kindof CPNowPlayingButton * _Nonnull btn) {
                                if (self->hasListeners) {
                                    [self sendEventWithName:@"buttonPressed" body:body];
                                }
                            }];
                        }

                        if ([buttonType isEqualToString:@"image"]) {
                            // Only image buttons draw a custom selected state; the system shuffle and
                            // repeat buttons take theirs from MPRemoteCommandCenter instead.
                            button.selected = [RCTConvert BOOL:_button[@"selected"]];
                        }
                        [buttons addObject:button];
                    }
                }

                dispatch_async(dispatch_get_main_queue(), ^{
                    [nowPlayingTemplate updateNowPlayingButtons:buttons];
                });
            }];
        }
    } else if ([template isKindOfClass:[CPMapTemplate class]]) {
        CPMapTemplate *mapTemplate = (CPMapTemplate *)template;
        [self applyConfigForMapTemplate:mapTemplate templateId:templateId config:config];
    } else if ([template isKindOfClass:[CPInformationTemplate class]]) {
        CPInformationTemplate *informationTemplate = (CPInformationTemplate *)template;
        if (config[@"items"]) {
            informationTemplate.items = [self parseInformationItems:[RCTConvert NSArray:config[@"items"]]];
        }
        if (config[@"actions"]) {
            informationTemplate.actions = [self parseInformationActions:[RCTConvert NSArray:config[@"actions"]] templateId:templateId];
        }
    }
}

RCT_EXPORT_METHOD(updateListTemplate:(NSString*)templateId config:(NSDictionary*)config) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template && [template isKindOfClass:[CPListTemplate class]]) {
        CPListTemplate *listTemplate = (CPListTemplate *)template;
        if (config[@"leadingNavigationBarButtons"]) {
            NSArray *leadingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"leadingNavigationBarButtons"]] templateId:templateId];
            [listTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
        }
        if (config[@"trailingNavigationBarButtons"]) {
            NSArray *trailingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"trailingNavigationBarButtons"]] templateId:templateId];
            [listTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
        }
        if (config[@"emptyViewTitleVariants"]) {
            listTemplate.emptyViewTitleVariants = [RCTConvert NSArray:config[@"emptyViewTitleVariants"]];
        }
        if (config[@"emptyViewSubtitleVariants"]) {
            NSLog(@"%@", [RCTConvert NSArray:config[@"emptyViewSubtitleVariants"]]);
            listTemplate.emptyViewSubtitleVariants = [RCTConvert NSArray:config[@"emptyViewSubtitleVariants"]];
        }
    }
}

RCT_EXPORT_METHOD(updateTabBarTemplates:(NSString *)templateId templates:(NSDictionary*)config) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPTabBarTemplate *tabBarTemplate = (CPTabBarTemplate*) template;
        [tabBarTemplate updateTemplates:[self parseTemplatesFrom:config]];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}


RCT_EXPORT_METHOD(updateListTemplateSections:(NSString *)templateId sections:(NSArray*)sections) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        [listTemplate updateSections:[self parseSections:sections templateId:templateId]];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(updateListTemplateItem:(NSString *)templateId config:(NSDictionary*)config) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        NSInteger sectionIndex = [RCTConvert NSInteger:config[@"sectionIndex"]];
        if (sectionIndex >= listTemplate.sections.count) {
            NSLog(@"Failed to update item at section %d, sections size is %d", index, listTemplate.sections.count);
            return;
        }
        CPListSection *section = listTemplate.sections[sectionIndex];
        NSInteger index = [RCTConvert NSInteger:config[@"itemIndex"]];
        if (index >= section.items.count) {
            NSLog(@"Failed to update item at index %d, section size is %d", index, section.items.count);
            return;
        }
        CPListItem *item = (CPListItem *)section.items[index];
        if (config[@"imgUrl"]) {
            NSString *imgUrlString = [RCTConvert NSString:config[@"imgUrl"]];
            UIImage *placeholderImage = nil;
            id placeholderSource = config[@"placeholderImage"];
            if (placeholderSource != nil && ![self isImageSourceURL:placeholderSource]) {
                placeholderImage = [RCTConvert RNCPUIImage:placeholderSource];
            }
            [self updateItemImageWithURL:item imgUrl:imgUrlString placeholderImage:placeholderImage];
        }
        if (config[@"image"]) {
            id imageSource = config[@"image"];
            if ([self isImageSourceURL:imageSource]) {
                NSString *imgUrlString = [self getURLStringFromImageSource:imageSource];
                [self updateItemImageWithURL:item imgUrl:imgUrlString placeholderImage:nil];
            } else {
                UIImage *image = [RCTConvert RNCPUIImage:imageSource];
                if (image) [item setImage:image];
            }
        }
        if (config[@"text"]) {
            [item setText:[RCTConvert NSString:config[@"text"]]];
        }
        if (config[@"detailText"]) {
            [item setDetailText:[RCTConvert NSString:config[@"detailText"]]];
        }
        if (config[@"isPlaying"]) {
            [item setPlaying:[RCTConvert BOOL:config[@"isPlaying"]]];
        }
        if (@available(iOS 14.0, *) && config[@"playbackProgress"]) {
            [item setPlaybackProgress:[RCTConvert CGFloat:config[@"playbackProgress"]]];
        }
        if (@available(iOS 14.0, *) && config[@"accessoryImage"]) {
            id accessorySource = config[@"accessoryImage"];
            if ([self isImageSourceURL:accessorySource]) {
                [self loadImageAsync:accessorySource completion:^(UIImage *image) {
                    if (image) {
                        [item setAccessoryImage:image];
                    }
                }];
            } else {
                UIImage *image = [RCTConvert RNCPUIImage:accessorySource];
                if (image) [item setAccessoryImage:image];
            }
        }
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(updateInformationTemplateItems:(NSString *)templateId items:(NSArray*)items) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPInformationTemplate *informationTemplate = (CPInformationTemplate*) template;
        informationTemplate.items = [self parseInformationItems:items];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(updateInformationTemplateActions:(NSString *)templateId items:(NSArray*)actions) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPInformationTemplate *informationTemplate = (CPInformationTemplate*) template;
        informationTemplate.actions = [self parseInformationActions:actions templateId:templateId];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(getMaximumListItemCount:(NSString *)templateId
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        resolve(@(CPListTemplate.maximumItemCount));
    } else {
        NSLog(@"Failed to find template %@", template);
        reject(@"template_not_found", @"Template not found in store", nil);
    }
}

RCT_EXPORT_METHOD(getMaximumListItemImageSize:(NSString *)templateId
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        NSDictionary *sizeDict = @{
            @"width": @(CPListItem.maximumImageSize.width),
            @"height": @(CPListItem.maximumImageSize.height)
        };
        resolve(sizeDict);        
    } else {
        NSLog(@"Failed to find template %@", template);
        reject(@"template_not_found", @"Template not found in store", nil);
    }
}

RCT_EXPORT_METHOD(getMaximumListSectionCount:(NSString *)templateId
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        resolve(@(CPListTemplate.maximumSectionCount));
    } else {
        NSLog(@"Failed to find template %@", template);
        reject(@"template_not_found", @"Template not found in store", nil);
    }
}

RCT_EXPORT_METHOD(getMaximumNumberOfGridImages:(NSString *)templateId
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        resolve(@(CPMaximumNumberOfGridImages));
    } else {
        NSLog(@"Failed to find template %@", template);
        reject(@"template_not_found", @"Template not found in store", nil);
    }
}

RCT_EXPORT_METHOD(getMaximumListImageRowItemImageSize:(NSString *)templateId
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    RNCPStore *store = [RNCPStore sharedManager];
    CPTemplate *template = [store findTemplateById:templateId];
    if (template) {
        CPListTemplate *listTemplate = (CPListTemplate*) template;
        NSDictionary *sizeDict = @{
            @"width": @(CPListImageRowItem.maximumImageSize.width),
            @"height": @(CPListImageRowItem.maximumImageSize.height)
        };
        resolve(sizeDict);    
    } else {
        NSLog(@"Failed to find template %@", template);
        reject(@"template_not_found", @"Template not found in store", nil);
    }
}

RCT_EXPORT_METHOD(updateMapTemplateConfig:(NSString *)templateId config:(NSDictionary*)config) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [self applyConfigForMapTemplate:mapTemplate templateId:templateId config:config];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(showPanningInterface:(NSString *)templateId animated:(BOOL)animated) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate showPanningInterfaceAnimated:animated];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(dismissPanningInterface:(NSString *)templateId animated:(BOOL)animated) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate dismissPanningInterfaceAnimated:animated];
    } else {
        NSLog(@"Failed to find template %@", template);
    }
}

RCT_EXPORT_METHOD(enableNowPlaying:(BOOL)enable) {
    if (enable && !isNowPlayingActive) {
        [CPNowPlayingTemplate.sharedTemplate addObserver:self];
    } else if (!enable && isNowPlayingActive) {
        [CPNowPlayingTemplate.sharedTemplate removeObserver:self];
    }
}

RCT_EXPORT_METHOD(hideTripPreviews:(NSString*)templateId) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate hideTripPreviews];
    }
}

RCT_EXPORT_METHOD(showTripPreviews:(NSString*)templateId tripIds:(NSArray*)tripIds tripConfiguration:(NSDictionary*)tripConfiguration) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    NSMutableArray *trips = [[NSMutableArray alloc] init];

    for (NSString *tripId in tripIds) {
        CPTrip *trip = [[RNCPStore sharedManager] findTripById:tripId];
        if (trip) {
            [trips addObject:trip];
        }
    }

    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate showTripPreviews:trips textConfiguration:[self parseTripPreviewTextConfiguration:tripConfiguration]];
    }
}

RCT_EXPORT_METHOD(showRouteChoicesPreviewForTrip:(NSString*)templateId tripId:(NSString*)tripId tripConfiguration:(NSDictionary*)tripConfiguration) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    CPTrip *trip = [[RNCPStore sharedManager] findTripById:tripId];

    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate showRouteChoicesPreviewForTrip:trip textConfiguration:[self parseTripPreviewTextConfiguration:tripConfiguration]];
    }
}

RCT_EXPORT_METHOD(presentNavigationAlert:(NSString*)templateId json:(NSDictionary*)json animated:(BOOL)animated) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate presentNavigationAlert:[self parseNavigationAlert:json templateId:templateId] animated:animated];
    }
}

RCT_EXPORT_METHOD(dismissNavigationAlert:(NSString*)templateId animated:(BOOL)animated) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        [mapTemplate dismissNavigationAlertAnimated:YES completion:^(BOOL completion) {
            [self sendTemplateEventWithName:template name:@"didDismissNavigationAlert"];
        }];
    }
}

RCT_EXPORT_METHOD(activateVoiceControlState:(NSString*)templateId identifier:(NSString*)identifier) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPVoiceControlTemplate *voiceTemplate = (CPVoiceControlTemplate*) template;
        [voiceTemplate activateVoiceControlStateWithIdentifier:identifier];
    }
}

// Requests are stored before emitting to JS and removed before invoking their
// completion. Tokens are process-monotonic, including across reconnects.
- (NSString *)nextRequestId {
    return [NSString stringWithFormat:@"%llu", (unsigned long long)++_requestSequence];
}

- (void)completeSearch:(NSArray *)items templateId:(NSString *)templateId requestId:(NSString *)requestId {
    NSDictionary *request = _searchRequests[requestId];
    if (!request || ![request[@"templateId"] isEqualToString:templateId]) return;
    [_searchRequests removeObjectForKey:requestId];
    SearchResultUpdateBlock completion = request[@"completion"];
    NSArray *rows = [self parseListItems:items ?: @[] startIndex:0 templateId:templateId];
    completion(rows);
}

- (void)completeSelection:(NSString *)templateId requestId:(NSString *)requestId {
    NSDictionary *request = _selectionRequests[requestId];
    if (!request || ![request[@"templateId"] isEqualToString:templateId]) return;
    [_selectionRequests removeObjectForKey:requestId];
    SelectedResultBlock completion = request[@"completion"];
    completion();
}

- (void)cancelSearchesForTemplate:(NSString *)templateId {
    for (NSString *requestId in [_searchRequests allKeys]) {
        NSDictionary *request = _searchRequests[requestId];
        if (!templateId || [request[@"templateId"] isEqualToString:templateId]) {
            [_searchRequests removeObjectForKey:requestId];
            SearchResultUpdateBlock completion = request[@"completion"];
            completion(@[]);
        }
    }
}

- (void)cancelRequestsForTemplate:(NSString *)templateId {
    [self cancelSearchesForTemplate:templateId];
    for (NSString *requestId in [_selectionRequests allKeys]) {
        NSDictionary *request = _selectionRequests[requestId];
        if (!templateId || [request[@"templateId"] isEqualToString:templateId]) {
            [self completeSelection:request[@"templateId"] requestId:requestId];
        }
    }
    // Legacy blocks wrap the same requests; they may now only be no-ops.
    if (!templateId) {
        self.searchResultBlock = nil;
        self.selectedResultBlock = nil;
    }
}

- (void)removeSearchTemplate:(NSString *)templateId {
    [self cancelRequestsForTemplate:templateId];
    [_searchTemplateIds removeObject:templateId];
    [[RNCPStore sharedManager] removeTemplate:templateId];
    if (hasListeners) [self sendEventWithName:@"templateRemoved" body:@{ @"templateId": templateId }];
}

RCT_EXPORT_METHOD(reactToUpdatedSearchTextForRequest:(NSArray *)items templateId:(NSString *)templateId requestId:(NSString *)requestId) {
    [self completeSearch:items templateId:templateId requestId:requestId];
}

RCT_EXPORT_METHOD(reactToSelectedResultForRequest:(NSString *)templateId requestId:(NSString *)requestId) {
    [self completeSelection:templateId requestId:requestId];
}

RCT_EXPORT_METHOD(reactToUpdatedSearchText:(NSArray *)items templateId:(NSString *)templateId) {
    // Up to 2.4.12 the JS wrapper passed (templateId, items), so `items` arrived as
    // an NSString and parseListItems died enumerating it. Accept either order, and
    // answer CarPlay with an empty list rather than leave its search spinner up.
    id first = items, second = templateId;
    if (![first isKindOfClass:[NSArray class]] && [second isKindOfClass:[NSArray class]]) {
        first = templateId;
        second = items;
    }
    NSArray *resultItems = [first isKindOfClass:[NSArray class]] ? first : @[];
    NSString *resultTemplateId = [second isKindOfClass:[NSString class]] ? second : nil;
    NSArray *sectionsItems = [self parseListItems:resultItems startIndex:0 templateId:resultTemplateId];

    if (self.searchResultBlock) {
        self.searchResultBlock(sectionsItems);
        self.searchResultBlock = nil;
    }
}

RCT_EXPORT_METHOD(reactToSelectedResult:(BOOL)status) {
    if (self.selectedResultBlock) {
        self.selectedResultBlock();
        self.selectedResultBlock = nil;
    }
}

RCT_EXPORT_METHOD(updateMapTemplateMapButtons:(NSString*) templateId mapButtons:(NSArray*) mapButtonConfig) {
    CPTemplate *template = [[RNCPStore sharedManager] findTemplateById:templateId];
    if (template) {
        CPMapTemplate *mapTemplate = (CPMapTemplate*) template;
        NSArray *mapButtons = [RCTConvert NSArray:mapButtonConfig];
        NSMutableArray *result = [NSMutableArray array];
        for (NSDictionary *mapButton in mapButtons) {
            NSString *_id = [mapButton objectForKey:@"id"];
            [result addObject:[RCTConvert CPMapButton:mapButton withHandler:^(CPMapButton * _Nonnull mapButton) {
                [self sendTemplateEventWithName:mapTemplate name:@"mapButtonPressed" json:@{ @"id": _id }];
            }]];
        }
        [mapTemplate setMapButtons:result];
    }
}

# pragma parsers

- (void) applyConfigForMapTemplate:(CPMapTemplate*)mapTemplate templateId:(NSString*)templateId config:(NSDictionary*)config {
    RNCPStore *store = [RNCPStore sharedManager];

    if ([config objectForKey:@"guidanceBackgroundColor"]) {
        [mapTemplate setGuidanceBackgroundColor:[RCTConvert UIColor:config[@"guidanceBackgroundColor"]]];
    }
    else {
      [mapTemplate setGuidanceBackgroundColor:UIColor.systemGray5Color];
    }
    
    if ([config objectForKey:@"tripEstimateStyle"]) {
        [mapTemplate setTripEstimateStyle:[RCTConvert CPTripEstimateStyle:config[@"tripEstimateStyle"]]];
    }
    else {
      [mapTemplate setTripEstimateStyle:CPTripEstimateStyleDark];
    }

    if ([config objectForKey:@"leadingNavigationBarButtons"]){
        NSArray *leadingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"leadingNavigationBarButtons"]] templateId:templateId];
        [mapTemplate setLeadingNavigationBarButtons:leadingNavigationBarButtons];
    }
  
    if ([config objectForKey:@"trailingNavigationBarButtons"]){
        NSArray *trailingNavigationBarButtons = [self parseBarButtons:[RCTConvert NSArray:config[@"trailingNavigationBarButtons"]] templateId:templateId];
        [mapTemplate setTrailingNavigationBarButtons:trailingNavigationBarButtons];
    }

    if ([config objectForKey:@"mapButtons"]) {
        NSArray *mapButtons = [RCTConvert NSArray:config[@"mapButtons"]];
        NSMutableArray *result = [NSMutableArray array];
        for (NSDictionary *mapButton in mapButtons) {
            NSString *_id = [mapButton objectForKey:@"id"];
            [result addObject:[RCTConvert CPMapButton:mapButton withHandler:^(CPMapButton * _Nonnull mapButton) {
                [self sendTemplateEventWithName:mapTemplate name:@"mapButtonPressed" json:@{ @"id": _id }];
            }]];
        }
        [mapTemplate setMapButtons:result];
    }

    if ([config objectForKey:@"automaticallyHidesNavigationBar"]) {
        [mapTemplate setAutomaticallyHidesNavigationBar:[RCTConvert BOOL:config[@"automaticallyHidesNavigationBar"]]];
    }

    if ([config objectForKey:@"hidesButtonsWithNavigationBar"]) {
        [mapTemplate setHidesButtonsWithNavigationBar:[RCTConvert BOOL:config[@"hidesButtonsWithNavigationBar"]]];
    }

    if ([config objectForKey:@"render"]) {
        // `RCTRootView initWithBridge:` requires a bridge and crashes when it is
        // nil, which is always the case on the New Architecture (bridgeless).
        // Guard it so the Map template still connects; the embedded RN render
        // path is only reachable on the old architecture.
        if (self.bridge) {
            RCTRootView *rootView = [[RCTRootView alloc] initWithBridge:self.bridge moduleName:templateId initialProperties:@{}];
            RNCarPlayViewController *viewController = [[RNCarPlayViewController alloc] initWithRootView:rootView];
            store.window.rootViewController = viewController;
        } else {
            RCTLogWarn(@"[RNCarPlay] The Map template 'render' option is not supported on the New Architecture (bridgeless).");
        }
    }
}

- (NSArray<__kindof CPTemplate*>*) parseTemplatesFrom:(NSDictionary*)config {
    RNCPStore *store = [RNCPStore sharedManager];
    NSMutableArray<__kindof CPTemplate*> *templates = [NSMutableArray new];
    NSArray<NSDictionary*> *tpls = [RCTConvert NSDictionaryArray:config[@"templates"]];
    for (NSDictionary *tpl in tpls) {
        CPTemplate *templ = [store findTemplateById:tpl[@"id"]];
        // If template doesn't have tabTitle set, try to set it from config
        if (tpl[@"tabTitle"] && (!templ.tabTitle || [templ.tabTitle length] == 0)) {
            templ.tabTitle = [RCTConvert NSString:tpl[@"tabTitle"]];
        }
        [templates addObject:templ];
    }
    return templates;
}

- (NSArray<CPButton*>*) parseButtons:(NSArray*)buttons templateId:(NSString *)templateId {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *button in buttons) {
        CPButton *_button;
        NSString *_id = [button objectForKey:@"id"];
        NSString *type = [button objectForKey:@"type"];
        if ([type isEqualToString:@"call"]) {
            _button = [[CPContactCallButton alloc] initWithHandler:^(__kindof CPButton * _Nonnull contactButton) {
                if (self->hasListeners) {
                    [self sendEventWithName:@"buttonPressed" body:@{@"id": _id, @"templateId":templateId}];
                }
            }];
        } else if ([type isEqualToString:@"message"]) {
            _button = [[CPContactMessageButton alloc] initWithPhoneOrEmail:[button objectForKey:@"phoneOrEmail"]];
        } else if ([type isEqualToString:@"directions"]) {
            _button = [[CPContactDirectionsButton alloc] initWithHandler:^(__kindof CPButton * _Nonnull contactButton) {
                if (self->hasListeners) {
                    [self sendEventWithName:@"buttonPressed" body:@{@"id": _id, @"templateId":templateId}];
                }
            }];
        }

        BOOL _disabled = [button objectForKey:@"disabled"];
        [_button setEnabled:!_disabled];

        NSString *_title = [button objectForKey:@"title"];
        [_button setTitle:_title];

        [result addObject:_button];
    }
    return result;
}

- (NSArray<CPBarButton*>*) parseBarButtons:(NSArray*)barButtons templateId:(NSString *)templateId {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *barButton in barButtons) {
        CPBarButtonType _type;
        NSString *_id = [barButton objectForKey:@"id"];
        NSString *type = [barButton objectForKey:@"type"];
        if (type && [type isEqualToString:@"image"]) {
            _type = CPBarButtonTypeImage;
        } else {
            _type = CPBarButtonTypeText;
        }
        CPBarButton *_barButton = [[CPBarButton alloc] initWithType:_type handler:^(CPBarButton * _Nonnull barButton) {
            if (self->hasListeners) {
                [self sendEventWithName:@"barButtonPressed" body:@{@"id": _id, @"templateId":templateId}];
            }
        }];
        BOOL _disabled = [barButton objectForKey:@"disabled"];
        [_barButton setEnabled:!_disabled];

        if (_type == CPBarButtonTypeText) {
            NSString *_title = [barButton objectForKey:@"title"];
            [_barButton setTitle:_title];
        } else if (_type == CPBarButtonTypeImage) {
            id imageSource = [barButton objectForKey:@"image"];
            if ([self isImageSourceURL:imageSource]) {
                // Load image asynchronously
                [self loadImageAsync:imageSource completion:^(UIImage *image) {
                    if (image) {
                        [_barButton setImage:image];
                    }
                }];
            } else {
                UIImage *_image = [RCTConvert RNCPUIImage:imageSource];
                [_barButton setImage:_image];
            }
        }
        [result addObject:_barButton];
    }
    return result;
}

- (NSArray<CPListSection*>*)parseSections:(NSArray*)sections templateId:(NSString *)templateId {
    NSMutableArray *result = [NSMutableArray array];
    int index = 0;
    for (NSDictionary *section in sections) {
        NSArray *items = [section objectForKey:@"items"];
        NSString *_sectionIndexTitle = [section objectForKey:@"sectionIndexTitle"];
        NSString *_header = [section objectForKey:@"header"];
        NSArray *_items = [self parseListItems:items startIndex:index templateId:templateId];
        CPListSection *_section = [[CPListSection alloc] initWithItems:_items header:_header sectionIndexTitle:_sectionIndexTitle];
        [result addObject:_section];
        int count = (int) [items count];
        index = index + count;
    }
    return result;
}

// Helper to check if image source is a URL
- (BOOL)isImageSourceURL:(id)imageSource {
    if ([imageSource isKindOfClass:[NSDictionary class]]) {
        NSDictionary *imageDict = (NSDictionary *)imageSource;
        NSString *uri = imageDict[@"uri"];
        if (uri && ([uri hasPrefix:@"http://"] || [uri hasPrefix:@"https://"])) {
            return YES;
        }
    }
    return NO;
}

// Helper to get URL string from image source
- (NSString *)getURLStringFromImageSource:(id)imageSource {
    if ([imageSource isKindOfClass:[NSDictionary class]]) {
        NSDictionary *imageDict = (NSDictionary *)imageSource;
        return imageDict[@"uri"];
    }
    return nil;
}

- (NSArray<CPSelectableListItem>*)parseListItems:(NSArray*)items startIndex:(int)startIndex templateId:(NSString *)templateId {
    NSMutableArray *_items = [NSMutableArray array];
    int listIndex = startIndex;
    for (NSDictionary *item in items) {
        BOOL _showsDisclosureIndicator = [[item objectForKey:@"showsDisclosureIndicator"] isEqualToNumber:[NSNumber numberWithInt:1]];
        NSString *_detailText = [item objectForKey:@"detailText"];
        NSString *_text = [item objectForKey:@"text"];
        NSObject *_imageObj = [item objectForKey:@"image"];

        NSArray *_imageItems = [item objectForKey:@"images"];
        NSArray *_imageUrls = [item objectForKey:@"imgUrls"];

        if (_imageItems == nil && _imageUrls == nil) {
            // Check if image is a URL - if so, use async loading
            BOOL isURL = [self isImageSourceURL:_imageObj];
            UIImage *_image = isURL ? nil : [RCTConvert RNCPUIImage:_imageObj];
            CPListItem *_item;
            if (@available(iOS 14.0, *)) {
                CPListItemAccessoryType accessoryType = _showsDisclosureIndicator ? CPListItemAccessoryTypeDisclosureIndicator : CPListItemAccessoryTypeNone;
                _item = [[CPListItem alloc] initWithText:_text detailText:_detailText image:_image accessoryImage:nil accessoryType:accessoryType];
            } else {
                _item = [[CPListItem alloc] initWithText:_text detailText:_detailText image:_image showsDisclosureIndicator:_showsDisclosureIndicator];
            }
            if ([item objectForKey:@"isPlaying"]) {
                [_item setPlaying:[RCTConvert BOOL:[item objectForKey:@"isPlaying"]]];
            }
            if (item[@"imgUrl"]) {
                NSString *imgUrlString = [RCTConvert NSString:item[@"imgUrl"]];
                UIImage *placeholderImage = nil;
                id placeholderSource = [item objectForKey:@"placeholderImage"];
                if (placeholderSource != nil && ![self isImageSourceURL:placeholderSource]) {
                    placeholderImage = [RCTConvert RNCPUIImage:placeholderSource];
                }
                [self updateItemImageWithURL:_item imgUrl:imgUrlString placeholderImage:placeholderImage];
            } else if (isURL) {
                // Load image asynchronously for URL-based images
                NSString *imgUrlString = [self getURLStringFromImageSource:_imageObj];
                [self updateItemImageWithURL:_item imgUrl:imgUrlString placeholderImage:nil];
            }
            [_item setUserInfo:@{ @"index": @(listIndex) }];
            [_items addObject:_item];
        } else {
            // parse images
            NSMutableArray * _images = [NSMutableArray array];
            
            if (_imageItems != nil) {
                NSArray* slicedArray = [_imageItems subarrayWithRange:NSMakeRange(0, MIN(CPMaximumNumberOfGridImages, _imageItems.count))];

                for (NSObject *imageObj in slicedArray){
                    // Skip URL-based images for initial creation (use placeholder)
                    if ([self isImageSourceURL:imageObj]) {
                        [_images addObject:[[UIImage alloc] init]];
                    } else {
                        UIImage *_image = [RCTConvert RNCPUIImage:imageObj];
                        // Keep image-row indices stable even when artwork is unavailable.
                        [_images addObject:_image ?: [UIImage new]];
                    }
                }
            }
            if (@available(iOS 14.0, *)) {
                
                CPListImageRowItem *_item;
                if (_images.count > 0)
                {
                    _item = [[CPListImageRowItem alloc] initWithText:_text images:_images];
                }
                else
                {
                    // Show only as much images as allowed.
                    NSArray* _slicedArray = [_imageUrls subarrayWithRange:NSMakeRange(0, MIN(CPMaximumNumberOfGridImages, _imageUrls.count))];//
                    
                    // create array with empty UI images, that will be replaced later
                    NSMutableArray *_imagesArray = [NSMutableArray arrayWithCapacity:_slicedArray.count];
                    for (NSUInteger i = 0; i < _slicedArray.count; i++) {
                        [_imagesArray addObject:[[UIImage alloc] init]];
                    }
                    _item = [[CPListImageRowItem alloc] initWithText:_text images:_imagesArray];
                    
                    NSArray *_placeholderImages = [item objectForKey:@"placeholderImages"];
                    int _index = 0;
                    for (NSString* imgUrl in _slicedArray) {
                        UIImage *placeholderImage = nil;
                        if (_placeholderImages != nil && _index < _placeholderImages.count) {
                            id placeholderImageObj = _placeholderImages[_index];
                            // Only load placeholder synchronously if it's not a URL
                            if (placeholderImageObj != nil && placeholderImageObj != [NSNull null] && ![self isImageSourceURL:placeholderImageObj]) {
                                placeholderImage = [RCTConvert RNCPUIImage:placeholderImageObj];
                            }
                        }
                        [self updateListRowItemImageWithURL:_item imgUrl:imgUrl index:_index placeholderImage:placeholderImage];
                        _index++;
                    }
                }
                
                [_item setListImageRowHandler:^(CPListImageRowItem * _Nonnull item, NSInteger index, dispatch_block_t  _Nonnull completionBlock) {
                    // Find the current template
                    RNCPStore *store = [RNCPStore sharedManager];
                    CPTemplate *template = [store findTemplateById:templateId];
                    if (template) {
                        [self sendTemplateEventWithName:template name:@"didSelectListItemRowImage" json:@{ @"index": @(listIndex), @"imageIndex": @(index)}];
                    }
                }];
                    
                [_item setUserInfo:@{ @"index": @(listIndex) }];
                [_items addObject:_item];
            }
            
        }
        listIndex = listIndex + 1;
    }
    return _items;
}


- (NSArray<CPInformationItem*>*)parseInformationItems:(NSArray*)items {
    NSMutableArray *_items = [NSMutableArray array];
    for (NSDictionary *item in items) {
        [_items addObject:[[CPInformationItem alloc] initWithTitle:item[@"title"] detail:item[@"detail"]]];
    }
    
    return _items;
}

- (NSArray<CPTextButton*>*)parseInformationActions:(NSArray*)actions templateId:(NSString *)templateId {
    NSMutableArray *_actions = [NSMutableArray array];
    for (NSDictionary *action in actions) {
        CPTextButton *_action = [[CPTextButton alloc] initWithTitle:action[@"title"] textStyle:CPTextButtonStyleNormal handler:^(__kindof CPTextButton * _Nonnull contactButton) {
            if (self->hasListeners) {
                [self sendEventWithName:@"actionButtonPressed" body:@{@"templateId":templateId, @"id": action[@"id"] }];
            }
        }];
        [_actions addObject:_action];
    }
    
    return _actions;
}

- (NSArray<CPGridButton*>*)parseGridButtons:(NSArray*)buttons templateId:(NSString*)templateId {
    NSMutableArray *result = [NSMutableArray array];
    int index = 0;
    for (NSDictionary *button in buttons) {
        NSString *_id = [button objectForKey:@"id"];
        NSArray<NSString*> *_titleVariants = [button objectForKey:@"titleVariants"];
        id imageSource = [button objectForKey:@"image"];
        UIImage *_image;

        if ([self isImageSourceURL:imageSource]) {
            // CPGridButton doesn't support updating image after creation
            // For URL-based images, we create with placeholder and load async
            _image = [[UIImage alloc] init];
            // Note: In production, images should be bundled locally to avoid this issue
        } else {
            _image = [RCTConvert RNCPUIImage:imageSource] ?: [UIImage new];
        }

        int currentIndex = index; // Capture for block
        CPGridButton *_button = [[CPGridButton alloc] initWithTitleVariants:_titleVariants image:_image handler:^(CPGridButton * _Nonnull barButton) {
            if (self->hasListeners) {
                [self sendEventWithName:@"gridButtonPressed" body:@{@"id": _id, @"templateId":templateId, @"index": @(currentIndex) }];
            }
        }];
        BOOL _disabled = [button objectForKey:@"disabled"];
        [_button setEnabled:!_disabled];
        [result addObject:_button];
        index = index + 1;
    }
    return result;
}

- (CPTravelEstimates*)parseTravelEstimates: (NSDictionary*)json {
    NSString *units = [RCTConvert NSString:json[@"distanceUnits"]];
    double value = [RCTConvert double:json[@"distanceRemaining"]];

    NSUnit *unit = [NSUnitLength kilometers];
    if (units && [units isEqualToString: @"meters"]) {
        unit = [NSUnitLength meters];
    }
    else if (units && [units isEqualToString: @"miles"]) {
        unit = [NSUnitLength miles];
    }
    else if (units && [units isEqualToString: @"feet"]) {
        unit = [NSUnitLength feet];
    }
    else if (units && [units isEqualToString: @"yards"]) {
        unit = [NSUnitLength yards];
    }

    NSMeasurement *distance = [[NSMeasurement alloc] initWithDoubleValue:value unit:unit];
    double time = [RCTConvert double:json[@"timeRemaining"]];

    return [[CPTravelEstimates alloc] initWithDistanceRemaining:distance timeRemaining:time];
}

- (CPManeuver*)parseManeuver:(NSDictionary*)json {
    CPManeuver* maneuver = [[CPManeuver alloc] init];

    if ([json objectForKey:@"junctionImage"]) {
        id junctionSource = json[@"junctionImage"];
        if (![self isImageSourceURL:junctionSource]) {
            UIImage *junctionImage = [RCTConvert RNCPUIImage:junctionSource];
            if (junctionImage) {
                [maneuver setJunctionImage:[self imageWithTint:junctionImage andTintColor:[UIColor whiteColor]]];
            }
        }
    }

    if ([json objectForKey:@"initialTravelEstimates"]) {
        CPTravelEstimates* travelEstimates = [self parseTravelEstimates:json[@"initialTravelEstimates"]];
        [maneuver setInitialTravelEstimates:travelEstimates];
    }

    if ([json objectForKey:@"symbolImage"]) {
        id symbolSource = json[@"symbolImage"];
        if ([self isImageSourceURL:symbolSource]) {
            return maneuver; // Skip URL-based symbol images for now
        }
        UIImage *symbolImage = [RCTConvert RNCPUIImage:symbolSource];

        if (symbolImage && [json objectForKey:@"symbolImageSize"]) {
            NSDictionary *size = [RCTConvert NSDictionary:json[@"symbolImageSize"]];
            double width = [RCTConvert double:size[@"width"]];
            double height = [RCTConvert double:size[@"height"]];
            symbolImage = [self imageWithSize:symbolImage convertToSize:CGSizeMake(width, height)];
        }

        BOOL shouldTint = [RCTConvert BOOL:json[@"tintSymbolImage"]];
        if (symbolImage && [json objectForKey:@"tintSymbolImage"]) {
            UIColor *tintColor = [RCTConvert UIColor:json[@"tintSymbolImage"]];
            UIImage *darkImage = symbolImage;
            UIImage *lightImage = [self imageWithTint:symbolImage andTintColor:tintColor];
            symbolImage = [self dynamicImageWithNormalImage:lightImage darkImage:darkImage];
        }


        [maneuver setSymbolImage:symbolImage];
    }

    if ([json objectForKey:@"instructionVariants"]) {
        [maneuver setInstructionVariants:[RCTConvert NSStringArray:json[@"instructionVariants"]]];
    }

    return maneuver;
}

- (CPTripPreviewTextConfiguration*)parseTripPreviewTextConfiguration:(NSDictionary*)json {
    return [[CPTripPreviewTextConfiguration alloc] initWithStartButtonTitle:[RCTConvert NSString:json[@"startButtonTitle"]] additionalRoutesButtonTitle:[RCTConvert NSString:json[@"additionalRoutesButtonTitle"]] overviewButtonTitle:[RCTConvert NSString:json[@"overviewButtonTitle"]]];
}

- (CPTrip*)parseTrip:(NSDictionary*)config {
    if ([config objectForKey:@"config"]) {
        config = [config objectForKey:@"config"];
    }
    MKMapItem *origin = [RCTConvert MKMapItem:config[@"origin"]];
    MKMapItem *destination = [RCTConvert MKMapItem:config[@"destination"]];
    NSMutableArray *routeChoices = [NSMutableArray array];
    if ([config objectForKey:@"routeChoices"]) {
        NSInteger index = 0;
        for (NSDictionary *routeChoice in [RCTConvert NSArray:config[@"routeChoices"]]) {
            CPRouteChoice *cpRouteChoice = [RCTConvert CPRouteChoice:routeChoice];
            NSMutableDictionary *userInfo = cpRouteChoice.userInfo;
            if (!userInfo) {
                userInfo = [[NSMutableDictionary alloc] init];
                cpRouteChoice.userInfo = userInfo;
            }
            [userInfo setValue:[NSNumber numberWithInteger:index] forKey:@"index"];
            [routeChoices addObject:cpRouteChoice];
            index++;
        }
    }
    return [[CPTrip alloc] initWithOrigin:origin destination:destination routeChoices:routeChoices];
}

- (CPNavigationAlert*)parseNavigationAlert:(NSDictionary*)json templateId:(NSString*)templateId {
    CPImageSet *imageSet = nil;
    id lightSource = json[@"lightImage"];
    id darkSource = json[@"darkImage"];
    if (lightSource && darkSource && ![self isImageSourceURL:lightSource] && ![self isImageSourceURL:darkSource]) {
        UIImage *lightImage = [RCTConvert RNCPUIImage:lightSource];
        UIImage *darkImage = [RCTConvert RNCPUIImage:darkSource];
        if (lightImage && darkImage) {
            imageSet = [[CPImageSet alloc] initWithLightContentImage:lightImage darkContentImage:darkImage];
        }
    }
    CPAlertAction *secondaryAction = [json objectForKey:@"secondaryAction"] ? [self parseAlertAction:json[@"secondaryAction"] body:@{ @"templateId": templateId, @"secondary": @(YES) }] : nil;

    return [[CPNavigationAlert alloc] initWithTitleVariants:[RCTConvert NSStringArray:json[@"titleVariants"]] subtitleVariants:[RCTConvert NSStringArray:json[@"subtitleVariants"]] imageSet:imageSet primaryAction:[self parseAlertAction:json[@"primaryAction"] body:@{ @"templateId": templateId, @"primary": @(YES) }] secondaryAction:secondaryAction duration:[RCTConvert double:json[@"duration"]]];
}

- (CPAlertAction*)parseAlertAction:(NSDictionary*)json body:(NSDictionary*)body {
    return [[CPAlertAction alloc] initWithTitle:[RCTConvert NSString:json[@"title"]] style:(CPAlertActionStyle) [RCTConvert NSUInteger:json[@"style"]] handler:^(CPAlertAction * _Nonnull action) {
        if (self->hasListeners) {
            [self sendEventWithName:@"alertActionPressed" body:body];
        }
    }];
}

- (NSArray<CPVoiceControlState*>*)parseVoiceControlStates:(NSArray<NSDictionary*>*)items {
    NSMutableArray<CPVoiceControlState*>* res = [NSMutableArray array];
    for (NSDictionary *item in items) {
        [res addObject:[self parseVoiceControlState:item]];
    }
    return res;
}

- (CPVoiceControlState*)parseVoiceControlState:(NSDictionary*)json {
    id imageSource = json[@"image"];
    UIImage *image = nil;
    if (imageSource && ![self isImageSourceURL:imageSource]) {
        image = [RCTConvert RNCPUIImage:imageSource];
    }
    return [[CPVoiceControlState alloc] initWithIdentifier:[RCTConvert NSString:json[@"identifier"]] titleVariants:[RCTConvert NSStringArray:json[@"titleVariants"]] image:image repeats:[RCTConvert BOOL:json[@"repeats"]]];
}

- (NSString*)panDirectionToString:(CPPanDirection)panDirection {
    switch (panDirection) {
        case CPPanDirectionUp: return @"up";
        case CPPanDirectionRight: return @"right";
        case CPPanDirectionDown: return @"down";
        case CPPanDirectionLeft: return @"left";
        case CPPanDirectionNone: return @"none";
    }
}

- (NSDictionary*)navigationAlertToJson:(CPNavigationAlert*)navigationAlert dismissalContext:(CPNavigationAlertDismissalContext)dismissalContext {
    NSString *dismissalCtx = @"none";
    if (dismissalContext) {
        switch (dismissalContext) {
            case CPNavigationAlertDismissalContextTimeout:
                dismissalCtx = @"timeout";
                break;
            case CPNavigationAlertDismissalContextSystemDismissed:
                dismissalCtx = @"system";
                break;
            case CPNavigationAlertDismissalContextUserDismissed:
                dismissalCtx = @"user";
                break;
        }
    }

    return @{
        @"todo": @(YES),
        @"reason": dismissalCtx
    };
}
- (NSDictionary*)navigationAlertToJson:(CPNavigationAlert*)navigationAlert {
    return @{ @"todo": @(YES) };
    //    NSMutableDictionary *res = [[NSMutableDictionary alloc] init];
    //    return @{
    //                            };
}

- (void)sendTemplateEventWithName:(CPTemplate *)template name:(NSString*)name {
    [self sendTemplateEventWithName:template name:name json:@{}];
}

- (void)sendTemplateEventWithName:(CPTemplate *)template name:(NSString*)name json:(NSDictionary*)json {
    // CPTemplate.userInfo is declared `id`, and CPInterfaceControllerDelegate reports
    // appear/disappear for EVERY template on the stack — including ones we never created
    // (the system now-playing template, CarPlay's own alerts). Those carry no userInfo of
    // ours, so -objectForKey: returns nil (or userInfo isn't even a dictionary), and
    // -setObject:nil forKey: throws NSInvalidArgumentException. That was a live crash in
    // -templateWillDisappear:animated:.
    id userInfo = [template userInfo];
    NSString *templateId = [userInfo isKindOfClass:[NSDictionary class]]
        ? [(NSDictionary *)userInfo objectForKey:@"templateId"]
        : nil;
    // Without a templateId the event cannot be routed: every JS handler matches on
    // `e.templateId === this.id`, so an event without one is dropped there anyway.
    if (templateId == nil) {
        return;
    }
    NSMutableDictionary *body = [[NSMutableDictionary alloc] initWithDictionary:json];
    [body setObject:templateId forKey:@"templateId"];
    if (hasListeners) {
        [self sendEventWithName:name body:body];
    }
}


# pragma MapTemplate

- (void)mapTemplate:(CPMapTemplate *)mapTemplate selectedPreviewForTrip:(CPTrip *)trip usingRouteChoice:(CPRouteChoice *)routeChoice {
    NSDictionary *userInfo = trip.userInfo;
    NSString *tripId = [userInfo valueForKey:@"id"];

    NSDictionary *routeUserInfo = routeChoice.userInfo;
    NSString *routeIndex = [routeUserInfo valueForKey:@"index"];
    [self sendTemplateEventWithName:mapTemplate name:@"selectedPreviewForTrip" json:@{ @"tripId": tripId, @"routeIndex": routeIndex}];
}

- (void)mapTemplate:(CPMapTemplate *)mapTemplate startedTrip:(CPTrip *)trip usingRouteChoice:(CPRouteChoice *)routeChoice {
    NSDictionary *userInfo = trip.userInfo;
    NSString *tripId = [userInfo valueForKey:@"id"];

    NSDictionary *routeUserInfo = routeChoice.userInfo;
    NSString *routeIndex = [routeUserInfo valueForKey:@"index"];

    [self sendTemplateEventWithName:mapTemplate name:@"startedTrip" json:@{ @"tripId": tripId, @"routeIndex": routeIndex}];
}

- (void)mapTemplateDidCancelNavigation:(CPMapTemplate *)mapTemplate {
    [self sendTemplateEventWithName:mapTemplate name:@"didCancelNavigation"];
}

//- (BOOL)mapTemplate:(CPMapTemplate *)mapTemplate shouldShowNotificationForManeuver:(CPManeuver *)maneuver {
//    // @todo
//}
//- (BOOL)mapTemplate:(CPMapTemplate *)mapTemplate shouldUpdateNotificationForManeuver:(CPManeuver *)maneuver withTravelEstimates:(CPTravelEstimates *)travelEstimates {
//    // @todo
//}
//- (BOOL)mapTemplate:(CPMapTemplate *)mapTemplate shouldShowNotificationForNavigationAlert:(CPNavigationAlert *)navigationAlert {
//    // @todo
//}

- (void)mapTemplate:(CPMapTemplate *)mapTemplate willShowNavigationAlert:(CPNavigationAlert *)navigationAlert {
    [self sendTemplateEventWithName:mapTemplate name:@"willShowNavigationAlert" json:[self navigationAlertToJson:navigationAlert]];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate didShowNavigationAlert:(CPNavigationAlert *)navigationAlert {
    [self sendTemplateEventWithName:mapTemplate name:@"didShowNavigationAlert" json:[self navigationAlertToJson:navigationAlert]];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate willDismissNavigationAlert:(CPNavigationAlert *)navigationAlert dismissalContext:(CPNavigationAlertDismissalContext)dismissalContext {
    [self sendTemplateEventWithName:mapTemplate name:@"willDismissNavigationAlert" json:[self navigationAlertToJson:navigationAlert dismissalContext:dismissalContext]];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate didDismissNavigationAlert:(CPNavigationAlert *)navigationAlert dismissalContext:(CPNavigationAlertDismissalContext)dismissalContext {
    [self sendTemplateEventWithName:mapTemplate name:@"didDismissNavigationAlert" json:[self navigationAlertToJson:navigationAlert dismissalContext:dismissalContext]];
}

- (void)mapTemplateDidShowPanningInterface:(CPMapTemplate *)mapTemplate {
    [self sendTemplateEventWithName:mapTemplate name:@"didShowPanningInterface"];
}
- (void)mapTemplateWillDismissPanningInterface:(CPMapTemplate *)mapTemplate {
    [self sendTemplateEventWithName:mapTemplate name:@"willDismissPanningInterface"];
}
- (void)mapTemplateDidDismissPanningInterface:(CPMapTemplate *)mapTemplate {
    [self sendTemplateEventWithName:mapTemplate name:@"didDismissPanningInterface"];
}
- (void)mapTemplateDidBeginPanGesture:(CPMapTemplate *)mapTemplate {
    [self sendTemplateEventWithName:mapTemplate name:@"didBeginPanGesture"];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate panWithDirection:(CPPanDirection)direction {
    [self sendTemplateEventWithName:mapTemplate name:@"panWithDirection" json:@{ @"direction": [self panDirectionToString:direction] }];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate panBeganWithDirection:(CPPanDirection)direction {
    [self sendTemplateEventWithName:mapTemplate name:@"panBeganWithDirection" json:@{ @"direction": [self panDirectionToString:direction] }];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate panEndedWithDirection:(CPPanDirection)direction {
    [self sendTemplateEventWithName:mapTemplate name:@"panEndedWithDirection" json:@{ @"direction": [self panDirectionToString:direction] }];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate didEndPanGestureWithVelocity:(CGPoint)velocity {
    [self sendTemplateEventWithName:mapTemplate name:@"didEndPanGestureWithVelocity" json:@{ @"velocity": @{ @"x": @(velocity.x), @"y": @(velocity.y) }}];
}
- (void)mapTemplate:(CPMapTemplate *)mapTemplate didUpdatePanGestureWithTranslation:(CGPoint)translation velocity:(CGPoint)velocity {
    [self sendTemplateEventWithName:mapTemplate name:@"didUpdatePanGestureWithTranslation" json:@{ @"translation": @{ @"x": @(translation.x), @"y": @(translation.y) }, @"velocity": @{ @"x": @(velocity.x), @"y": @(velocity.y) }}];
}



# pragma SearchTemplate

- (void)searchTemplate:(CPSearchTemplate *)searchTemplate selectedResult:(CPListItem *)item completionHandler:(void (^)(void))completionHandler {
    NSNumber* index = [self listItemIndex:item];
    if (!index) {
        completionHandler();
        return;
    }
    NSString *templateId = searchTemplate.userInfo[@"templateId"];
    if (!templateId) { completionHandler(); return; }
    NSString *requestId = [self nextRequestId];
    _selectionRequests[requestId] = @{ @"templateId": templateId, @"completion": [completionHandler copy] };
    self.selectedResultBlock = ^{ [self completeSelection:templateId requestId:requestId]; };
    [self sendTemplateEventWithName:searchTemplate name:@"selectedResult" json:@{ @"index": index, @"requestId": requestId }];
}

- (void)searchTemplateSearchButtonPressed:(CPSearchTemplate *)searchTemplate {
    [self sendTemplateEventWithName:searchTemplate name:@"searchButtonPressed"];
}

- (void)searchTemplate:(CPSearchTemplate *)searchTemplate updatedSearchText:(NSString *)searchText completionHandler:(void (^)(NSArray<CPListItem *> * _Nonnull))completionHandler {
    NSString *templateId = searchTemplate.userInfo[@"templateId"];
    if (!templateId) { completionHandler(@[]); return; }
    [self cancelSearchesForTemplate:templateId];
    NSString *requestId = [self nextRequestId];
    _searchRequests[requestId] = @{ @"templateId": templateId, @"completion": [completionHandler copy] };
    self.searchResultBlock = ^(NSArray *rows) {
        NSDictionary *request = self->_searchRequests[requestId];
        if (!request) return;
        [self->_searchRequests removeObjectForKey:requestId];
        SearchResultUpdateBlock completion = request[@"completion"];
        completion(rows);
    };
    [self sendTemplateEventWithName:searchTemplate name:@"updatedSearchText" json:@{ @"searchText": searchText, @"requestId": requestId }];
}

# pragma ListTemplate

// The row index parseListItems stored in userInfo. A row that reaches the
// delegate without it (not built by parseListItems, or userInfo replaced) has
// nothing to report: building @{ @"index": nil } raised NSInvalidArgumentException.
- (NSNumber *)listItemIndex:(CPListItem *)item {
    id userInfo = item.userInfo;
    id index = [userInfo isKindOfClass:[NSDictionary class]] ? [(NSDictionary *)userInfo objectForKey:@"index"] : nil;
    return [index isKindOfClass:[NSNumber class]] ? index : nil;
}

- (void)listTemplate:(CPListTemplate *)listTemplate didSelectListItem:(CPListItem *)item completionHandler:(void (^)(void))completionHandler {
    NSNumber* index = [self listItemIndex:item];
    if (!index) {
        completionHandler();
        return;
    }
    NSString *selectionTemplateId = listTemplate.userInfo[@"templateId"];
    if (!selectionTemplateId) { completionHandler(); return; }
    NSString *requestId = [self nextRequestId];
    _selectionRequests[requestId] = @{ @"templateId": selectionTemplateId, @"completion": [completionHandler copy] };
    self.selectedResultBlock = ^{ [self completeSelection:selectionTemplateId requestId:requestId]; };
    [self sendTemplateEventWithName:listTemplate name:@"didSelectListItem" json:@{ @"index": index, @"requestId": requestId }];
    
    // Check if we should trigger scroll to bottom callback for infinite scroll
    NSDictionary *templateUserInfo = [listTemplate userInfo];
    NSNumber *scrollBottomThreshold = [templateUserInfo objectForKey:@"scrollBottomThreshold"];
    
    if (scrollBottomThreshold) {
        // Calculate total number of items across all sections
        NSInteger totalItems = 0;
        for (CPListSection *section in listTemplate.sections) {
            totalItems += section.items.count;
        }
        
        // Get the current index
        NSInteger currentIndex = [index integerValue];
        
        // Calculate remaining items
        NSInteger remainingItems = totalItems - currentIndex - 1;
        
        // If we're within the threshold from the end, fire the event
        if (remainingItems <= [scrollBottomThreshold integerValue]) {
            NSString *templateId = [templateUserInfo objectForKey:@"templateId"];
            if (self->hasListeners && templateId) {
                [self sendEventWithName:@"scrollToBottom" body:@{
                    @"templateId": templateId,
                    @"remainingItems": @(remainingItems)
                }];
            }
        }
    }
}

# pragma TabBarTemplate
- (void)tabBarTemplate:(CPTabBarTemplate *)tabBarTemplate didSelectTemplate:(__kindof CPTemplate *)selectedTemplate {
    NSString* selectedTemplateId = [[selectedTemplate userInfo] objectForKey:@"templateId"];
    [self sendTemplateEventWithName:tabBarTemplate name:@"didSelectTemplate" json:@{@"selectedTemplateId":selectedTemplateId}];
}

# pragma PointOfInterest
-(void)pointOfInterestTemplate:(CPPointOfInterestTemplate *)pointOfInterestTemplate didChangeMapRegion:(MKCoordinateRegion)region {
    // noop
}

-(void)pointOfInterestTemplate:(CPPointOfInterestTemplate *)pointOfInterestTemplate didSelectPointOfInterest:(CPPointOfInterest *)pointOfInterest {
    [self sendTemplateEventWithName:pointOfInterestTemplate name:@"didSelectPointOfInterest" json:[pointOfInterest userInfo]];
}

# pragma InterfaceController

- (void)templateDidAppear:(CPTemplate *)aTemplate animated:(BOOL)animated {
    [self sendTemplateEventWithName:aTemplate name:@"didAppear" json:@{ @"animated": @(animated) }];
}

- (void)templateDidDisappear:(CPTemplate *)aTemplate animated:(BOOL)animated {
    [self sendTemplateEventWithName:aTemplate name:@"didDisappear" json:@{ @"animated": @(animated) }];
    NSString *templateId = aTemplate.userInfo[@"templateId"];
    if (!templateId) return;
    [self cancelRequestsForTemplate:templateId];
    RNCPStore *store = [RNCPStore sharedManager];
    if ([aTemplate isKindOfClass:[CPSearchTemplate class]] &&
        ![store.interfaceController.templates containsObject:aTemplate] &&
        store.interfaceController.presentedTemplate != aTemplate) {
        [self removeSearchTemplate:templateId];
    }
}

- (void)templateWillAppear:(CPTemplate *)aTemplate animated:(BOOL)animated {
    [self sendTemplateEventWithName:aTemplate name:@"willAppear" json:@{ @"animated": @(animated) }];
}

- (void)templateWillDisappear:(CPTemplate *)aTemplate animated:(BOOL)animated {
    [self sendTemplateEventWithName:aTemplate name:@"willDisappear" json:@{ @"animated": @(animated) }];
}

# pragma NowPlaying

- (void)nowPlayingTemplateUpNextButtonTapped:(CPNowPlayingTemplate *)nowPlayingTemplate {
    [self sendTemplateEventWithName:nowPlayingTemplate name:@"upNextButtonPressed"];
}

- (void)nowPlayingTemplateAlbumArtistButtonTapped:(CPNowPlayingTemplate *)nowPlayingTemplate {
    [self sendTemplateEventWithName:nowPlayingTemplate name:@"albumArtistButtonPressed"];
}

@end
