// Headless regression: creates hidden windows, calls captured local-monitor and
// responder callbacks directly, and never posts input or installs a real monitor.
// clang -fobjc-arc -fblocks -I native -I native/tests \
//   native/tests/macos_shortcut_dispatch.m -framework Cocoa -framework CoreText \
//   -framework QuartzCore -o /path/to/private/shortcut-dispatch
// Exit 0: portable and raw registrations pass. Exit 1: portable binding miss.
#import <Cocoa/Cocoa.h>
#include <assert.h>
static NSEvent *(^captured)(NSEvent *);
static int installs;
@interface NSEvent (TrialCapture)
+ (id)trial_capture:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *))handler;
+ (void)trial_remove:(id)token;
@end
@implementation NSEvent (TrialCapture)
+ (id)trial_capture:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *))handler {
    assert(mask == NSEventMaskKeyDown); captured=[handler copy]; installs++; return @1;
}
+ (void)trial_remove:(id)token { (void)token; captured=nil; }
@end
#define addLocalMonitorForEventsMatchingMask trial_capture
#define removeMonitor trial_remove
#import "macos_window_offscreen_replay.m"
#undef addLocalMonitorForEventsMatchingMask
#undef removeMonitor
@interface TrialTarget : NSObject
@property int count;
- (void)hit:(id)sender;
@end
@implementation TrialTarget
- (void)hit:(id)sender { (void)sender; self.count++; }
@end
static int checks, failures;
static void check(BOOL ok, const char *name) {
    checks++; if (!ok) { failures++; printf("FAIL %s\n",name); }
}
static NSEventModifierFlags flags(int m) {
    return (m&MOXI_MOD_COMMAND?NSEventModifierFlagCommand:0) |
        (m&MOXI_MOD_CONTROL?NSEventModifierFlagControl:0) |
        (m&MOXI_MOD_SHIFT?NSEventModifierFlagShift:0) |
        (m&MOXI_MOD_OPTION?NSEventModifierFlagOption:0);
}
static NSEvent *ev(NSString *chars, NSString *logical, unsigned short code, int m, BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags(m)
        timestamp:0 windowNumber:moxi_window.windowNumber context:nil characters:chars
        charactersIgnoringModifiers:logical isARepeat:repeat keyCode:code];
}
static void drain(void) { while (moxi_window_poll_event()) {} }
static BOOL keyOnce(int key, int m) {
    BOOL ok=moxi_window_poll_event()==MOXI_EVENT_KEY_DOWN && moxi_window_event_key()==key &&
        moxi_window_event_modifiers()==m;
    return ok && moxi_window_poll_event()==0;
}
enum { MultilineKey = 43 };

static int multiline_codepoints(NSString *text) {
    return (int)([text lengthOfBytesUsingEncoding:NSUTF32LittleEndianStringEncoding] / 4);
}

static NSString *multiline_apply_text(NSString *model) {
    int kind;
    while ((kind = moxi_window_poll_event()) != MOXI_EVENT_NONE) {
        BOOL fullValue = kind == MOXI_EVENT_TEXT_INPUT &&
            moxi_window_event_target() == MultilineKey &&
            moxi_window_event_selection_start() == 0 &&
            moxi_window_event_selection_end() == multiline_codepoints(model) &&
            moxi_event_text_value != nil;
        check(fullValue, "multiline TEXT_INPUT replaces the previously delivered model in codepoints");
        if (fullValue) model = [moxi_event_text_value copy];
    }
    return model;
}

static MoxiMultilineTextView *multiline_echo(NSString *model) {
    int end = multiline_codepoints(model);
    moxi_window_begin_frame();
    moxi_window_text_editor_key(MultilineKey);
    moxi_window_set_text_input_at(0, model.UTF8String, 10, 10, 260, 100,
        1, 1, 1, 1, 0, 0, 0, 1, 0, 14, 1, 1, end, end, end, "", 0, 0);
    moxi_window_end_frame();
    return (MoxiMultilineTextView *)moxi_canvas.nativeMultilineEditor;
}

static void multiline_deliver_after_capture(NSEvent *event, NSMenu *menu,
                                       MoxiMultilineTextView *editor) {
    NSEvent *out = captured(event);
    if (out && ![menu performKeyEquivalent:out]) [editor keyDown:out];
}

static void check_multiline_shortcuts(void) {
    moxi_window_bind_unmarked_key('s', MOXI_MOD_COMMAND);
    moxi_window_bind_unmarked_key('s', MOXI_MOD_COMMAND | MOXI_MOD_SHIFT);
    check(installs == 1, "Save bindings share the existing captured monitor");
    NSString *model = @"A😀\nB";
    MoxiMultilineTextView *editor = multiline_echo(model);
    // First-responder changes may queue focus events; no text has been edited.
    drain();
    check(moxi_window.firstResponder == editor && !moxi_canvas.nativeMultilineScroll.hidden,
          "real native wrapped editor owns focus");
    check(!NSApp.active && !moxi_window.visible &&
          NSApp.activationPolicy == NSApplicationActivationPolicyProhibited,
          "multiline shortcut replay remains hidden and inactive");

    // Native edit first, then an intentionally stale frame before its event is
    // consumed. The frame must defer; the event must describe the old model.
    NSString *oldModel = model;
    NSEvent *plain = ev(@"q", @"q", 12, 0, NO);
    NSEvent *out = captured(plain);
    check(out == plain, "unbound wrapped-editor input passes monitor");
    if (out) [editor keyDown:out];
    NSString *edited = [oldModel stringByAppendingString:@"q"];
    check([editor.string isEqualToString:edited], "unbound native multiline key inserts text");
    check(moxi_window_event_queue_depth() > 0, "native multiline edit queues model evidence");
    (void)multiline_echo(oldModel);
    check([editor.string isEqualToString:edited], "stale frame preserves queued native edit");
    model = multiline_apply_text(model);
    check([model isEqualToString:edited], "native multiline model consumes its full-value event");
    (void)multiline_echo(model);
    check([editor.string isEqualToString:model] && !moxi_window_event_queue_depth(),
          "accepted native edit echoes without a second text event");

    TrialTarget *saveTarget = [TrialTarget new];
    NSMenu *saveMenu = [[NSMenu alloc] initWithTitle:@"Save priority"];
    saveMenu.autoenablesItems = NO;
    NSMenuItem *save = [saveMenu addItemWithTitle:@"Save" action:@selector(hit:) keyEquivalent:@"s"];
    save.target = saveTarget;
    NSMenuItem *saveAs = [saveMenu addItemWithTitle:@"Save As" action:@selector(hit:) keyEquivalent:@"S"];
    saveAs.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    saveAs.target = saveTarget;
    int saveModifiers[] = {MOXI_MOD_COMMAND, MOXI_MOD_COMMAND | MOXI_MOD_SHIFT};
    for (int i = 0; i < 2; i++) for (int repeat = 0; repeat < 2; repeat++) {
        // A native selection must also survive the monitor.
        editor.selectedRange = NSMakeRange(1, 2); // One non-BMP codepoint.
        NSString *before = [editor.string copy];
        NSRange selected = editor.selectedRange;
        multiline_deliver_after_capture(ev(i ? @"S" : @"s", i ? @"S" : @"s", 1,
                                     saveModifiers[i], repeat), saveMenu, editor);
        check(keyOnce('s', saveModifiers[i]) && saveTarget.count == 0 &&
              [editor.string isEqualToString:before] && NSEqualRanges(editor.selectedRange, selected),
              "unmarked Save chord captures before menu and native editor exactly once");
    }
    // Neither a hardware S nor an extra modifier may match the two registrations.
    NSEvent *different = ev(@"s", @"q", 1, MOXI_MOD_COMMAND, NO);
    check(captured(different) == different && !moxi_window_event_queue_depth(),
          "Save binding uses logical character instead of hardware code");
    different = ev(@"s", @"s", 1, MOXI_MOD_COMMAND | MOXI_MOD_OPTION, NO);
    check(captured(different) == different && !moxi_window_event_queue_depth(),
          "Save binding requires its exact modifier combination");

    editor.selectedRange = NSMakeRange(editor.string.length, 0);
    NSString *beforeMark = [editor.string copy];
    [editor setMarkedText:@"仮😀" selectedRange:NSMakeRange(3, 0)
        replacementRange:NSMakeRange(NSNotFound, 0)];
    check(editor.hasMarkedText, "native multiline mark is active");
    // Consume whatever TEXT_INPUT notifications AppKit actually emitted. Marked
    // callbacks may expose a preedit full value, rather than portable composition.
    model = multiline_apply_text(model);
    NSString *marked = [editor.string copy];
    NSRange mark = editor.markedRange, selected = editor.selectedRange;
    (void)multiline_echo(model);
    for (int i = 0; i < 2; i++) {
        multiline_deliver_after_capture(ev(i ? @"S" : @"s", @"s", 1,
                                     saveModifiers[i], NO), saveMenu, editor);
        check(!moxi_window_event_queue_depth() && saveTarget.count == 0 && editor.hasMarkedText &&
              [editor.string isEqualToString:marked] && NSEqualRanges(editor.markedRange, mark) &&
              NSEqualRanges(editor.selectedRange, selected),
              "marked Save chord is consumed without key, text, menu action, or composition change");
    }
    plain = ev(@"q", @"q", 12, 0, NO);
    check(captured(plain) == plain && !moxi_window_event_queue_depth(),
          "marked state does not capture unbound input");

    moxi_window_bind_key('j', MOXI_MOD_COMMAND);
    check(!captured(ev(@"j", @"j", 38, MOXI_MOD_COMMAND, NO)) &&
          keyOnce('j', MOXI_MOD_COMMAND) && editor.hasMarkedText,
          "ordinary document bindings stay available during composition");

    // Deterministic NSTextInputClient cancellation, not a physical IME claim.
    // The mark was inserted at the end, so deleting only its range restores the
    // exact prior value. This does not assert platform Escape interpretation.
    [editor insertText:@"" replacementRange:editor.markedRange];
    model = multiline_apply_text(model);
    check(!editor.hasMarkedText && [editor.string isEqualToString:beforeMark] &&
          [model isEqualToString:beforeMark], "synthetic marked cancellation restores native and delivered model");
    (void)multiline_echo(model);
    for (int i = 0; i < 2; i++) {
        multiline_deliver_after_capture(ev(@"s", @"s", 1, saveModifiers[i], NO), saveMenu, editor);
        check(keyOnce('s', saveModifiers[i]) && [editor.string isEqualToString:model],
              "both Save chords resume after cancellation");
    }

    editor.selectedRange = NSMakeRange(editor.string.length, 0);
    [editor setMarkedText:@"候" selectedRange:NSMakeRange(1, 0)
        replacementRange:NSMakeRange(NSNotFound, 0)];
    model = multiline_apply_text(model);
    [editor insertText:@"語😀" replacementRange:editor.markedRange];
    model = multiline_apply_text(model);
    NSString *committed = [beforeMark stringByAppendingString:@"語😀"];
    check(!editor.hasMarkedText && [editor.string isEqualToString:committed] &&
          [model isEqualToString:committed], "native marked commit updates delivered model before Save");
    (void)multiline_echo(model);
    for (int i = 0; i < 2; i++) {
        multiline_deliver_after_capture(ev(@"s", @"s", 1, saveModifiers[i], NO), saveMenu, editor);
        check(keyOnce('s', saveModifiers[i]) && [editor.string isEqualToString:model],
              "both Save chords resume after native marked commit");
    }
    check(!NSApp.active && !moxi_window.visible && !moxi_window_event_dropped_count(),
          "multiline replay remains hidden with no dropped event evidence");
    [moxi_canvas hideNativeTextEditor];
    moxi_active_text_input_index = -1;
    [moxi_window makeFirstResponder:moxi_canvas];
    drain();
}

int main(void) { @autoreleasepool {
    moxi_window_open("Trial 22 hidden",320,140,0,0,0,0,0,0);
    assert(!NSApp.active && !moxi_window.visible && NSApp.activationPolicy==NSApplicationActivationPolicyProhibited);
    drain();
    for(int m=0;m<16;m++) moxi_window_bind_key('z',m);
    moxi_window_bind_key('z',MOXI_MOD_COMMAND);
    check(installs==1,"duplicate registration installs one monitor");
    NSString *variants[] = {@"x",@"Z",@"Ω",@"",@"zz"};
    for(int m=0;m<16;m++) for(int repeat=0;repeat<2;repeat++) for(int v=0;v<5;v++) {
        NSEvent *e=ev(variants[v],v%2?@"Z":@"z",(unsigned short)(v*21),m,repeat);
        check(captured(e)==nil && keyOnce('z',m),"logical binding wins disagreement exactly once");
    }
    NSEvent *unbound=ev(@"z",@"q",6,0,NO);
    check(captured(unbound)==unbound && moxi_window_event_queue_depth()==0,"hardware/characters alone cannot match");
    for(int k=0;k<2;k++) {
        int key=k?MOXI_KEY_ESCAPE:MOXI_KEY_ENTER;
        moxi_window_bind_key(key,0);
        unichar c=(unichar)key; NSString *s=[NSString stringWithCharacters:&c length:1];
        check(captured(ev(@"x",s,99,0,NO))==nil && keyOnce(key,0),"registered Enter/Escape");
    }
    check(captured(ev(@"z",@"zz",6,0,NO))!=nil && !moxi_window_event_queue_depth(),"multicharacter logical input passes through");
    check(captured(ev(@"z",@"",6,0,NO))!=nil && !moxi_window_event_queue_depth(),"empty logical input passes through");
    // Actual menu dispatch, called only after the captured local monitor lets an event through.
    TrialTarget *target=[TrialTarget new]; NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Trial"];
    menu.autoenablesItems=NO;
    for(NSString *s in @[@"z",@"q"]) { NSMenuItem *item=[menu addItemWithTitle:s action:@selector(hit:) keyEquivalent:s]; item.target=target; }
    NSEvent *bound=ev(@"z",@"z",6,MOXI_MOD_COMMAND,NO);
    NSEvent *out=captured(bound); if(out) [menu performKeyEquivalent:out];
    check(target.count==0 && keyOnce('z',MOXI_MOD_COMMAND),"bound shortcut consumes before menu exactly once");
    unbound=ev(@"q",@"q",12,MOXI_MOD_COMMAND,NO); out=captured(unbound);
    check(out==unbound && [menu performKeyEquivalent:out] && target.count==1 && !moxi_window_event_queue_depth(),"unbound menu equivalent keeps its route");
    // A real standard AppKit text view, with no window activation or posted input.
    NSTextView *editor=[[NSTextView alloc] initWithFrame:NSMakeRect(0,0,200,40)];
    editor.string=@""; out=captured(ev(@"q",@"q",12,0,NO)); if(out) [editor keyDown:out];
    check([editor.string isEqualToString:@"q"] && !moxi_window_event_queue_depth(),"unbound standard text keyDown inserts text");
    out=captured(ev(@"z",@"z",6,0,NO)); if(out) [editor keyDown:out];
    check([editor.string isEqualToString:@"q"] && keyOnce('z',0),"bound key does not also insert text");
    // A real Moxi single-line field editor receives an unmatched event normally.
    moxi_window_begin_frame();
    moxi_window_text_editor_key(77);
    moxi_window_set_text_input_at(0, "abc",10,10,200,30,1,1,1,1,0,0,0,1,0,14,0,1,2,1,2,"",0,0);
    moxi_window_end_frame(); drain();
    NSTextView *native=(NSTextView *)moxi_window.firstResponder;
    check([native isKindOfClass:NSTextView.class] && (id)native!=(id)moxi_canvas,"Moxi native field owns focus");
    out=captured(ev(@"q",@"q",12,0,NO)); if(out) [native keyDown:out];
    check([native.string isEqualToString:@"aqc"],"unbound Moxi field keyDown inserts at selection");
    check(moxi_window_poll_event()==MOXI_EVENT_TEXT_INPUT && moxi_window_event_target()==77 && moxi_window_poll_event()==0,"Moxi native field emits one normal text event");
    out=captured(ev(@"z",@"z",6,0,NO)); if(out) [native keyDown:out];
    check([native.string isEqualToString:@"aqc"] && keyOnce('z',0),"bound Moxi field event emits one key without text mutation");
    [moxi_canvas hideNativeTextEditor]; moxi_active_text_input_index=-1;
    [moxi_window makeFirstResponder:moxi_canvas]; drain();
    check_multiline_shortcuts();
    NSEvent *windowless=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"z" charactersIgnoringModifiers:@"z" isARepeat:NO keyCode:6];
    check(captured(windowless)==windowless && !moxi_window_event_queue_depth(),"windowless event passes through");
    MoxiWindowState *owner=moxi_current_context(); owner->retired=YES;
    NSEvent *retired=ev(@"z",@"z",6,0,NO);
    check(captured(retired)==retired && !moxi_window_event_queue_depth(),"retired owner passes through"); owner->retired=NO;
    // Existing canvas normalization defines the portable key values.
    unichar special[]={NSLeftArrowFunctionKey,NSRightArrowFunctionKey,NSUpArrowFunctionKey,NSDownArrowFunctionKey,NSHomeFunctionKey,NSEndFunctionKey,NSF2FunctionKey,NSPageUpFunctionKey,NSPageDownFunctionKey,NSF6FunctionKey};
    int portable[]={MOXI_KEY_LEFT,MOXI_KEY_RIGHT,MOXI_KEY_UP,MOXI_KEY_DOWN,MOXI_KEY_HOME,MOXI_KEY_END,MOXI_KEY_F2,MOXI_KEY_PAGE_UP,MOXI_KEY_PAGE_DOWN,MOXI_KEY_F6};
    int specialFailures=0;
    for(int i=0;i<10;i++) {
        NSString *s=[NSString stringWithCharacters:&special[i] length:1];
        moxi_window_bind_key(portable[i],MOXI_MOD_COMMAND);
        for(int r=0;r<2;r++) {
            BOOL ok=captured(ev(@"x",s,6,MOXI_MOD_COMMAND,r))==nil && keyOnce(portable[i],MOXI_MOD_COMMAND);
            if(!ok) specialFailures++; drain();
        }
        NSEvent *plain=ev(s,s,6,0,NO);
        check(captured(plain)==plain && !moxi_window_event_queue_depth(),"unbound special-key modifier combination passes through");
        [moxi_canvas keyDown:plain];
        check(keyOnce(portable[i],0),"canvas normalizes special key control");
    }
    // Raw AppKit registrations retain precedence when both representations exist.
    for(int i=0;i<10;i++) {
        NSString *s=[NSString stringWithCharacters:&special[i] length:1];
        moxi_window_bind_key(special[i],MOXI_MOD_COMMAND);
        for(int repeat=0;repeat<2;repeat++)
            check(captured(ev(@"x",s,99,MOXI_MOD_COMMAND,repeat))==nil && keyOnce(special[i],MOXI_MOD_COMMAND),"explicit raw AppKit binding compatibility");
    }
    printf("SUMMARY checks=%d failures=%d special_binding_failures=%d/20 monitor_installs=%d inactive=%d hidden=%d\n",checks,failures,specialFailures,installs,!NSApp.active,!moxi_window.visible);
    moxi_window_close();
    return failures?2:specialFailures?1:0;
} }
